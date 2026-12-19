"""Keep the Run header fixed while the command writes to a scrolling region."""

import codecs
from collections import deque
import errno
import fcntl
import os
import re
import select
import signal
import struct
import subprocess
import sys
import termios
import textwrap
import time
import tty
import unicodedata

RESET = "\033[0m"
RESTORE = RESET + "\033[r\033[H"
SGR = re.compile(r"\033\[[0-9;:]*m")
TITLE = "\033[1;38;5;80m"
KEY = "\033[1;38;5;117m"
LIVE = "\033[1;38;5;84m"
HISTORY = "\033[1;38;5;221m"
MUTED = "\033[38;5;246m"
RULE = "\033[38;5;239m"
ERROR = "\033[1;38;5;203m"
LOG_PREFIX = re.compile(r"(?:\d\d:\d\d:\d\d  )?[A-Z]{2,6} +│ |\[\d+/\d+\] |  - ")
WORD = re.compile(r"[^\s\033]+")
FILTER_KEY = b"\x06"  # Ctrl+F leaves ordinary text input available to the child.
ISSUE = re.compile(
    r"^(?:\[?\d\d:\d\d:\d\d\]?\s+)?"
    r"(?:\[\s*(WARN(?:ING)?|ERROR|FATAL)\s*\]|"
    r"(WARN(?:ING)?|ERROR|FATAL)\b(?:\s*[:│]|\s+|$)|"
    r"✗ FAILED\b|Failed items and reasons:)",
    re.IGNORECASE,
)
PROMPT = re.compile(
    r"(?:\?|\[(?:y/n|n/y|yes/no)\]|\([yn]/[yn]\)|"
    r"\b(?:password|passphrase|username|token|pin)\b[^:\n]*:)\s*$",
    re.IGNORECASE,
)


class IssueFilter:
    """Count and select logical messages before wrapping, even across PTY reads."""

    def __init__(self):
        self.pending = ""
        self.continued = False
        self.passing = False
        self.warnings = 0
        self.errors = 0

    @property
    def counts(self):
        return self.warnings, self.errors

    def starts_issue(self, plain, partial=False):
        match = ISSUE.match(plain.lstrip())
        if not match:
            return False
        # A read can end at "Error" in a line such as "Errors: 0".
        if partial and match.end(2) == len(match.string):
            return False
        # Command results and the failure summary belong in the filtered
        # view, but aren't additional log messages.
        level = match[1] or match[2]
        if level:
            if level.upper().startswith("WARN"):
                self.warnings += 1
            else:
                self.errors += 1
        return True

    def feed(self, text):
        lines = (self.pending + text).split("\n")
        self.pending = lines.pop()
        out = []
        for line in lines:
            plain = SGR.sub("", line).rstrip("\r")
            if not self.passing:
                self.continued = bool(self.starts_issue(plain) or
                                      (self.continued and plain.strip() and plain[0].isspace()))
            if self.passing or self.continued:
                out.append(line + "\n")
            self.passing = False

        # Don't block an interactive command waiting for an answer without
        # a newline. A partial diagnostic also goes through immediately.
        if self.pending:
            plain = SGR.sub("", self.pending)
            if not self.passing:
                if self.starts_issue(plain, partial=True):
                    self.continued = self.passing = True
                elif PROMPT.search(plain):
                    self.continued = False
                    self.passing = True
            if self.passing:
                out.append(self.pending)
                self.pending = ""
        return "".join(out)


def history_line(line):
    """Give recorded command boundaries and failures a consistent emphasis."""
    if os.environ.get("NO_COLOR"):
        return SGR.sub("", line)
    if re.match(r"^\[\d+/\d+\] ", line):
        return KEY + line + RESET
    if line.startswith("✓ OK  "):
        return LIVE + line + RESET
    if line.startswith("✗ FAILED  ") or line == "Failed items and reasons:":
        return ERROR + line + RESET
    # A viewport can start or end anywhere in a colored command's output.
    return line + RESET if "\033" in line else line


class LogPanel:
    def __init__(self, limit, header, command):
        self.limit = limit
        self.header = [line.lstrip() for line in header.splitlines()]
        self.command = command
        self.column = 0
        self.indent = 0
        self.escape = ""
        self.history = deque(maxlen=200)
        self.current = []
        self.top = None
        self.interactive = False
        self.issues = IssueFilter()
        self.filtered = False

    def divider(self):
        color, label = TITLE, "Execution log"
        if self.interactive:
            color, label = (LIVE, "● Live") if self.top is None else (HISTORY, "○ History")
        selectable = self.interactive or not self.command
        warnings, errors = self.issues.counts
        warn_color = HISTORY if warnings else MUTED
        error_color = ERROR if errors else MUTED
        counts = f"{warn_color}WARN {warnings}{RESET}  {error_color}ERROR {errors}{RESET}"
        if self.width < 50:
            counts = f"{warn_color}W{warnings}{RESET} {error_color}E{errors}{RESET}"
        room = self.width - len(SGR.sub("", counts))
        if room < 0:
            return MUTED + SGR.sub("", counts)[:self.width] + RESET

        # Shorten the hints first, keeping both counts in view on narrow screens.
        key = f" {KEY}[Ctrl+F]{RESET}" if selectable and room >= 10 else ""
        available = room - len(SGR.sub("", key)) - 2
        if selectable:
            mode = "Warnings + errors" if self.filtered else "All logs"
            short = "Warn+Err" if self.filtered else "All"
            labels = (f"{label} · {mode}", f"{label} · {short}", short)
        else:
            labels = (label, "Log")
        label = next((item for item in labels if len(item) <= available), "")
        left = f"{color}{label}{RESET}  " if label else ""
        room -= len(SGR.sub("", left))
        hint = key
        if key and room >= (31 if self.interactive else 17):
            hint += f"{MUTED} Filter{RESET}"
        if self.interactive and room >= 17:
            hint += f"  {KEY}[↑/↓]{RESET}"
            if room >= 24:
                hint += f"{MUTED} Scroll{RESET}"
        gap = room - len(SGR.sub("", hint))
        rule = " " + "─" * (gap - 1) if gap else ""
        return f"{left}{counts}{RULE}{rule}{RESET}{hint}"

    def divider_row(self):
        if self.first <= 1:
            return ""
        return f"\033[{self.first-1};1H{self.margin}{self.divider()}"

    def review_footer(self, start, end, total):
        count = f"{start + 1 if total else 0}–{end} / {total}"
        hint = f"{KEY}[↑/↓]{RESET}{MUTED} Scroll   {KEY}Press Enter{RESET}{MUTED} to finish"
        if len(SGR.sub("", hint)) + len(count) + 2 > self.width:
            hint = f"{KEY}[↑/↓]{RESET}{MUTED} Scroll  {KEY}[Enter]{RESET}{MUTED} Exit"
        if len(SGR.sub("", hint)) > self.width:
            compact = "[↑/↓]  [Enter]" if self.width >= 14 else "↑/↓ Enter"
            hint = KEY + (compact if self.width >= 9 else "↵")
        gap = self.width - len(SGR.sub("", hint)) - len(count)
        if gap >= 2:
            hint += " " * gap + RESET + MUTED + count
        return hint + RESET

    def layout(self):
        cols, rows = os.get_terminal_size()
        cols, rows = max(1, cols), max(1, rows)
        self.width = max(1, min(self.limit, cols - 4))
        self.margin = " " * ((cols - self.width) // 2)
        # Reserve room for logs even on a short screen or a long package list.
        header = self.header[:]
        if rows < 10:
            header = [header[1], header[-1]]
        header = header[:max(0, rows - 4)]
        room = max(0, rows - len(header) - max(3, rows // 2))
        if room:
            header += textwrap.wrap(self.command, self.width, max_lines=room,
                                    placeholder="…" if self.width < 4 else " ...")
        if rows >= 4:
            header.append("")  # Paint the divider after loading the log.
        self.height = rows - len(header)
        self.rows = rows
        self.first = len(header) + 1
        out = [RESTORE, "\033[2J"]
        for index, line in enumerate(header, 1):
            plain = SGR.sub("", line)
            if len(plain) > self.width:
                line = plain[:self.width]
            out.append(f"\033[{index};1H{self.margin}{line}\n")
        return "".join(out)

    def resize(self, log=None, reload=False):
        old_width = getattr(self, "width", None)
        frame = self.layout()
        if log and (reload or self.top is not None or self.filtered or
                    (old_width and old_width != self.width)):
            self.load(log)
        out = [frame]
        if self.height >= 2:
            out.append(f"\033[{self.first};{self.rows}r")
        sys.stdout.write("".join(out))
        self.paint()
        return struct.pack("HHHH", self.height, self.width, 0, 0)

    def load(self, log):
        # Include earlier commands on demand. Keep a partial UTF-8 character
        # for the live decoder, which will finish it on the next read.
        self.history = []
        self.issues = IssueFilter()  # Rebuild totals from scratch on replay.
        self.column = 0
        self.indent = 0
        self.current.clear()
        self.escape = ""
        log.seek(0)
        decoder = codecs.getincrementaldecoder("utf-8")("replace")
        while True:
            block = log.read(65536)
            if not block:
                break
            self.write(decoder.decode(block), live=False)

    def toggle_filter(self):
        self.filtered = not self.filtered
        self.top = None

    def bottom(self):
        extra = int(not self.filtered or bool(self.current))
        return max(0, len(self.history) + extra - self.height)

    def scroll(self, keys, log):
        if self.top is None and not any(key.endswith(b"A") for key in keys):
            return
        if log and not isinstance(self.history, list):
            self.load(log)
        bottom = self.bottom()
        start = bottom if self.top is None else self.top
        for key in keys:
            start = min(bottom, max(0, start + (-1 if key.endswith(b"A") else 1)))
        self.top = start if start < bottom else None
        self.paint()

    def paint(self):
        bottom = self.bottom()
        if self.top is not None and self.top >= bottom:
            self.top = None
        start = bottom if self.top is None else self.top
        out = [RESET, self.divider_row()]
        lines = self.history if isinstance(self.history, list) else list(self.history)
        visible = lines[start:start + self.height]
        if self.top is None and (self.current or not self.filtered):
            visible.append("".join(self.current))
        if self.filtered and not visible:
            visible = [self.empty_message()]
        for row, line in enumerate(visible, self.first):
            out.append(f"\033[{row};1H\033[2K{self.margin if line else ''}{history_line(line)}")
        sys.stdout.write("".join(out))
        sys.stdout.flush()

    def empty_message(self):
        return MUTED + "No warnings or errors"[:self.width] + RESET

    def write(self, text, live=True):
        previous = self.issues.counts
        selected = self.issues.feed(text)
        if live and previous != self.issues.counts and (self.top is not None or not self.filtered):
            # Preserve the child's cursor and style, including an unfinished
            # progress line or prompt. Only the divider changes in History.
            sys.stdout.write("\0337" + self.divider_row() + "\0338")
            sys.stdout.flush()
        if self.filtered:
            text = selected
            if not text:
                return
        # Keep incomplete escapes and prompts across reads. Only styling and
        # line erasure are safe; child cursor/screen controls can erase the header.
        out = []
        for index, char in enumerate(text):
            if self.escape or char == "\033":
                self.escape += char
                if self.escape.startswith("\033["):
                    complete = len(self.escape) > 2 and "@" <= char <= "~"
                elif self.escape.startswith("\033]"):
                    complete = self.escape.endswith(("\a", "\033\\"))
                else:
                    complete = len(self.escape) > 1
                if complete or len(self.escape) > 4096:
                    if SGR.fullmatch(self.escape):
                        out.append(self.escape)
                        self.current.append(self.escape)
                    elif live and self.escape in ("\033[K", "\033[0K", "\033[1K", "\033[2K"):
                        out.append(self.escape)
                    self.escape = ""
                continue
            if char == "\r":
                out.append(char)
                self.column = 0
                self.indent = 0
                continue
            if char == "\b":
                if self.column:
                    self.column -= 1
                    out.append(char)
                    self.current.append(char)
                continue
            if char == "\t":
                char = " " * min(8 - self.column % 8, max(1, self.width - self.column))
            elif char != "\n" and ord(char) < 32:
                continue
            width = 2 if unicodedata.east_asian_width(char[0]) in "WF" else len(char)
            if unicodedata.combining(char[0]) or char == "\u200d":
                width = 0
            # Prefer whole words in structured messages without delaying
            # prompts or changing the spacing of raw command output.
            wrap_word = False
            if char == " " and self.column:
                word = WORD.match(text, index + 1, index + 1 + self.width)
                if word and self.column + 1 + len(word[0]) > self.width:
                    wrap_word = self.indent or LOG_PREFIX.match(SGR.sub("", "".join(self.current)))
            if char == "\n" or wrap_word or self.column + width > self.width:
                line = "".join(self.current)
                self.history.append(line)
                self.current.clear()
                out.append("\n")
                self.column = 0
                if char == "\n":
                    self.indent = 0
                    continue
                # Align wrapped messages with the text after the log prefix.
                # Leave ordinary subprocess output at its original margin.
                if not self.indent:
                    prefix = LOG_PREFIX.match(SGR.sub("", line))
                    if prefix:
                        self.indent = min(prefix.end(), self.width // 2)
                if self.indent:
                    padding = " " * self.indent
                    out.extend((self.margin, padding))
                    self.current.append(padding)
                    self.column = self.indent
                    if char == " ":
                        continue
            if not self.column:
                out.append(self.margin)
                if self.current:
                    self.current[:] = [part for part in self.current if SGR.fullmatch(part)][-1:]
            out.append(char)
            self.current.append(char)
            self.column += width
        if live and self.top is None:
            if self.filtered:
                self.paint()
            else:
                sys.stdout.write("".join(out))
                sys.stdout.flush()


def restore_view(panel, path):
    try:
        with open(path + ".scroll") as state:
            mode, position, warnings, errors = state.read().split()
        panel.issues.warnings = int(warnings)
        panel.issues.errors = int(errors)
        if mode == "issues":
            panel.toggle_filter()
        panel.top = None if position == "live" else int(position)
    except (FileNotFoundError, ValueError):
        pass


def child_terminal():
    # Give /dev/tty prompts the same terminal as the child's normal stdin.
    os.setsid()
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)


def run(limit, header, args, reader, log):
    panel = LogPanel(limit, header, " ".join(args))
    panel.interactive = bool(log and os.isatty(0))
    saved = termios.tcgetattr(0) if panel.interactive else None
    if saved:
        restore_view(panel, log.name)
    master, slave = os.openpty()
    attrs = termios.tcgetattr(slave)
    attrs[1] &= ~termios.OPOST
    if saved:
        # Never mix terminal-echoed keystrokes into the recorded output,
        # even if input arrives just as a password prompt disables echo.
        attrs[3] &= ~termios.ECHO
    termios.tcsetattr(slave, termios.TCSANOW, attrs)

    def resize():
        fcntl.ioctl(master, termios.TIOCSWINSZ, panel.resize(log))

    child = None
    pending = b""
    arrows = re.compile(rb"\033[\[O][AB]")
    inputs = [reader, master]
    try:
        resize()
        if saved:
            tty.setcbreak(0)
            inputs.append(0)
        child = subprocess.Popen(args, stdout=slave, stderr=slave,
                                 stdin=slave if saved else None,
                                 preexec_fn=child_terminal if saved else None)
        os.close(slave)
        decoder = codecs.getincrementaldecoder("utf-8")("replace")
        ended_line = True
        while True:
            timeout = max(0, deadline - time.monotonic()) if pending else None
            ready, _, _ = select.select(inputs, [], [], timeout)
            if reader in ready:
                os.read(reader, 4096)
                resize()
            if 0 in ready:
                data = os.read(0, 1024)
                if not data:
                    inputs.remove(0)
                    data = b"\x04"
                data = pending + data
                # Hold only a possible prefix of a split cursor-key sequence.
                match = re.search(rb"\033[\[O]?\Z", data)
                pending = match[0] if match else b""
                if pending:
                    deadline = time.monotonic() + 0.1
                    data = data[:-len(pending)]
                if FILTER_KEY in data:
                    if data.count(FILTER_KEY) % 2:
                        panel.toggle_filter()
                        panel.resize(log, reload=True)
                    data = data.replace(FILTER_KEY, b"")
                keys = arrows.findall(data)
                if keys:
                    panel.scroll(keys, log)
                other = arrows.sub(b"", data)
                if other:
                    os.write(master, other)
            elif pending and time.monotonic() >= deadline:
                os.write(master, pending)
                pending = b""
            if master not in ready:
                continue
            try:
                data = os.read(master, 16384)
            except OSError as error:
                if error.errno != errno.EIO:  # Linux signals PTY EOF with EIO.
                    raise
                break
            if not data:
                break
            panel.write(decoder.decode(data))
            if log:
                log.write(data)
                ended_line = data.endswith(b"\n")
        tail = decoder.decode(b"", final=True)
        if log and not ended_line:
            log.write(b"\n")
            tail += "\n"
        panel.write(tail)
        status = child.wait()
        return status if status >= 0 else 128 - status
    finally:
        if saved:
            termios.tcsetattr(0, termios.TCSADRAIN, saved)
        sys.stdout.write(RESTORE)
        sys.stdout.flush()
        os.close(master)
        if child is not None and child.poll() is None:
            child.terminate()
        if saved:
            # The launcher starts a fresh renderer for each command.
            try:
                os.unlink(log.name + ".scroll")
            except FileNotFoundError:
                pass
            if panel.top is not None or panel.filtered or any(panel.issues.counts):
                with open(log.name + ".scroll", "x") as state:
                    mode = "issues" if panel.filtered else "all"
                    position = "live" if panel.top is None else str(panel.top)
                    state.write(f"{mode} {position} {panel.issues.warnings} {panel.issues.errors}")


def review(limit, header, path, reader):
    panel = LogPanel(limit, header, "")
    saved = termios.tcgetattr(0)
    offset = 0
    restore_view(panel, path)
    start_at = panel.top
    pending = b""
    width = None
    redraw = True
    try:
        tty.setcbreak(0)
        while True:
            frame = panel.layout() if redraw else ""
            redraw = False
            if width != panel.width:
                # Reflow from the original recording on resize or filtering.
                width = panel.width
                with open(path, "rb") as log:
                    panel.load(log)
                if panel.current:
                    panel.history.append("".join(panel.current))
                while panel.history and not panel.history[-1]:
                    panel.history.pop()
            lines = panel.history
            height = max(1, panel.height - 1)
            if start_at is not None:
                offset = len(lines) - height - start_at
                start_at = None
            offset = min(max(0, offset), max(0, len(lines) - height))
            end = len(lines) - offset
            start = max(0, end - height)
            out = [frame]
            if frame:
                out.append(panel.divider_row())
            if panel.filtered and not lines:
                out.append(f"\033[{panel.first};1H{panel.margin}{history_line(panel.empty_message())}")
            for row, line in enumerate(lines[start:end], panel.first):
                out.append(f"\033[{row};1H\033[2K{panel.margin}{history_line(line)}")
            if panel.height > 1:
                hint = panel.review_footer(start, end, len(lines))
                out.append(f"\033[{panel.rows};1H\033[2K{panel.margin}{hint}")
            sys.stdout.write("".join(out))
            sys.stdout.flush()
            ready, _, _ = select.select([reader, 0], [], [])
            if reader in ready:
                os.read(reader, 4096)
                redraw = True
            if 0 in ready:
                data = os.read(0, 4096)
                if not data or b"\r" in data or b"\n" in data:
                    break
                if data.count(FILTER_KEY) % 2:
                    panel.toggle_filter()
                    offset = 0
                    width = None
                    redraw = True
                data = pending + data
                for key in re.findall(rb"\033[\[O][AB]|[jk]", data):
                    offset += 1 if key in (b"k", b"\033[A", b"\033OA") else -1
                    offset = min(max(0, offset), max(0, len(lines) - height))
                pending = data[-2:] if data.endswith((b"\033[", b"\033O")) else (
                    b"\033" if data.endswith(b"\033") else b"")
    finally:
        termios.tcsetattr(0, termios.TCSADRAIN, saved)
        sys.stdout.write(RESET + "\r\n")
        sys.stdout.flush()


def main(limit, header, path, args):
    reader, writer = os.pipe()
    os.set_blocking(writer, False)
    previous = signal.set_wakeup_fd(writer)
    signal.signal(signal.SIGWINCH, lambda *_: None)

    def stop(signum, _frame):
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGHUP, stop)
    try:
        if not args:
            return review(limit, header, path, reader)
        if path:
            with open(path, "a+b") as log:
                return run(limit, header, args, reader, log)
        return run(limit, header, args, reader, None)
    finally:
        signal.signal(signal.SIGWINCH, signal.SIG_DFL)
        signal.set_wakeup_fd(previous)
        os.close(reader)
        os.close(writer)


if __name__ == "__main__":
    try:
        sys.exit(main(int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4:]))
    except KeyboardInterrupt:
        sys.exit(130)
