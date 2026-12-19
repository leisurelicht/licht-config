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


class LogPanel:
    def __init__(self, limit, header, command):
        self.limit = limit
        self.header = [line.lstrip() for line in header.splitlines()]
        self.command = command
        self.column = 0
        self.escape = ""
        self.history = deque(maxlen=200)
        self.current = []
        self.top = None
        self.interactive = False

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
            header.append("\033[38;5;81m" + "─" * self.width + RESET)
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

    def resize(self, log=None):
        old_width = getattr(self, "width", None)
        frame = self.layout()
        if self.top is not None or (old_width and old_width != self.width and log):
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
        self.column = 0
        self.current.clear()
        self.escape = ""
        log.seek(0)
        decoder = codecs.getincrementaldecoder("utf-8")("replace")
        while True:
            block = log.read(65536)
            if not block:
                break
            self.write(decoder.decode(block), live=False)

    def scroll(self, keys, log):
        if self.top is None and not any(key.endswith(b"A") for key in keys):
            return
        if log and not isinstance(self.history, list):
            self.load(log)
        bottom = max(0, len(self.history) + 1 - self.height)
        start = bottom if self.top is None else self.top
        for key in keys:
            start = min(bottom, max(0, start + (-1 if key.endswith(b"A") else 1)))
        self.top = start if start < bottom else None
        self.paint()

    def paint(self):
        bottom = max(0, len(self.history) + 1 - self.height)
        if self.top is not None and self.top >= bottom:
            self.top = None
        start = bottom if self.top is None else self.top
        out = [RESET]
        if self.interactive and self.first > 1:
            mode = "Live" if self.top is None else "History"
            label = f"─ [↑/↓] Scroll · {mode} "
            rule = label[:self.width].ljust(self.width, "─")
            out.append(f"\033[{self.first-1};1H{self.margin}\033[38;5;81m{rule}{RESET}")
        lines = self.history if isinstance(self.history, list) else list(self.history)
        visible = lines[start:start + self.height]
        if self.top is None:
            visible.append("".join(self.current))
        for row, line in enumerate(visible, self.first):
            out.append(f"\033[{row};1H\033[2K{self.margin if line else ''}{line}")
        sys.stdout.write("".join(out))
        sys.stdout.flush()

    def write(self, text, live=True):
        # Keep incomplete escapes and prompts across reads. Only styling and
        # line erasure are safe; child cursor/screen controls can erase the header.
        out = []
        for char in text:
            if self.escape or char == "\033":
                self.escape += char
                if self.escape.startswith("\033["):
                    complete = len(self.escape) > 2 and "@" <= char <= "~"
                elif self.escape.startswith("\033]"):
                    complete = self.escape.endswith(("\a", "\033\\"))
                else:
                    complete = len(self.escape) > 1
                if complete or len(self.escape) > 4096:
                    if live and (SGR.fullmatch(self.escape) or self.escape in (
                            "\033[K", "\033[0K", "\033[1K", "\033[2K")):
                        out.append(self.escape)
                        self.current.append(self.escape)
                    self.escape = ""
                continue
            if char == "\r":
                out.append(char)
                self.column = 0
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
            if char == "\n" or self.column + width > self.width:
                self.history.append("".join(self.current))
                self.current.clear()
                out.append("\n")
                self.column = 0
                if char == "\n":
                    continue
            if not self.column:
                out.append(self.margin)
                if self.current:
                    self.current[:] = [part for part in self.current if SGR.fullmatch(part)][-1:]
            out.append(char)
            self.current.append(char)
            self.column += width
        if live and self.top is None:
            sys.stdout.write("".join(out))
            sys.stdout.flush()


def saved_position(path):
    try:
        with open(path + ".scroll") as state:
            return int(state.read())
    except (FileNotFoundError, ValueError):
        return None


def child_terminal():
    # Give /dev/tty prompts the same terminal as the child's normal stdin.
    os.setsid()
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)


def run(limit, header, args, reader, log):
    panel = LogPanel(limit, header, " ".join(args))
    panel.interactive = bool(log and os.isatty(0))
    saved = termios.tcgetattr(0) if panel.interactive else None
    if saved:
        panel.top = saved_position(log.name)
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
        panel.write(decoder.decode(b"", final=True))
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
            if panel.top is not None:
                with open(log.name + ".scroll", "x") as state:
                    state.write(str(panel.top))


def review(limit, header, path, reader):
    panel = LogPanel(limit, header, "")
    saved = termios.tcgetattr(0)
    offset = 0
    start_at = saved_position(path)
    pending = b""
    width = None
    redraw = True
    try:
        tty.setcbreak(0)
        while True:
            frame = panel.layout() if redraw else ""
            redraw = False
            if width != panel.width:
                # Reuse live wrapping and escape filtering. Only re-read the
                # recording on width changes, never on a scroll keystroke.
                width = panel.width
                panel.history = []
                panel.current.clear()
                panel.escape = ""
                panel.column = 0
                with open(path, encoding="utf-8", errors="replace", newline="") as log:
                    for line in log:
                        panel.write(line, live=False)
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
            for row, line in enumerate(lines[start:end], panel.first):
                out.append(f"\033[{row};1H\033[2K{panel.margin}{line}")
            if panel.height > 1:
                hint = f"[↑/↓] Scroll   Press Enter to finish   {start + 1}-{end}/{len(lines)}"
                if len(hint) > width:
                    hint = "↑/↓ Scroll  Enter Exit"
                out.append(f"\033[{panel.rows};1H\033[2K{panel.margin}\033[38;5;81m{hint[:width]}{RESET}")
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
