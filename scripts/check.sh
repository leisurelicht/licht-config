#!/bin/bash

set -e

script_dir=$(
	cd "$(dirname "${0}")" || exit
	pwd
)
# shellcheck source=lib/log.sh
source "${script_dir}/lib/log.sh"

repo_root=$(
	cd "${script_dir}/.." || exit
	pwd
)

fail() {
	log_error "$1"
	exit 1
}

check_shell_syntax() {
	log_step "Shell syntax"
	bash -n "${repo_root}/launcher.sh"
	bash -n "${repo_root}/scripts/check.sh"
	bash -n "${repo_root}/scripts/lib/chatgpt.sh"
	bash -n "${repo_root}/scripts/lib/environment.sh"
	bash -n "${repo_root}/scripts/lib/failures.sh"
	bash -n "${repo_root}/scripts/install.sh"
	bash -n "${repo_root}/scripts/uninstall.sh"
	bash -n "${repo_root}/scripts/brew.sh"
	bash -n "${repo_root}/scripts/for_claude.sh"
	bash -n "${repo_root}/apps/base_lists.sh"
	bash -n "${repo_root}/apps/claude_lists.sh"
	bash -n "${repo_root}/apps/chatgpt_lists.sh"
}

check_launcher_choices() (
	log_step "Launcher defaults and optional modules"
	local scratch defaults
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/licht-launcher.XXXXXXXX")
	trap 'rm -rf "$scratch"' EXIT
	cd "$scratch" || exit 1
	scratch=$PWD
	export HOME="$scratch"
	mkdir -p scripts/lib apps
	cp "$repo_root"/apps/*_lists.sh apps/
	cp "$repo_root/scripts/lib/environment.sh" scripts/lib/
	touch scripts/install.sh scripts/uninstall.sh scripts/lib/failures.sh
	chmod +x scripts/install.sh scripts/uninstall.sh
	# Drive the real menus, stopping at preview. EOF exits the menu without confirming.
	sed -e '/^if .* -t 0 /,/^fi$/d' -e '/^main_loop$/d' \
		"$repo_root/launcher.sh" >launcher.sh
	cat >>launcher.sh <<'LAUNCH'
brew() {
	echo "$*" >>queries
	case ${BREW_STATE:-mixed} in
	empty) return 0 ;;
	protected) echo rtk; return 0 ;;
	unknown) return 1 ;;
	esac
	case "$*" in
	"list --formula -1") printf 'mycli\nother-git\ndippy\n' ;;
	"list --cask -1") printf 'google-chrome\nchatgpt\n' ;;
	*) return 1 ;;
	esac
}
print_preview() { print_preview_summary >summary; print_preview_commands >details; printf '%s\n' "${COMMANDS[@]}" >&3; exit 0; }
main_loop 3>&1 >screen
LAUNCH
	defaults=$'./scripts/install.sh --conf zsh\n./scripts/install.sh --conf tmux\n./scripts/install.sh --conf vim\n./scripts/install.sh --conf neovim\n./scripts/install.sh --conf ghostty'
	[[ $(BREW_STATE=empty bash launcher.sh <<< $'\n\n\n') == $'./scripts/install.sh --apps base all\n'"$defaults" ]] || fail "Wrong Launcher defaults"
	grep -q 'Environment  ·  5' summary && grep -q '+.* Zsh .* Tmux .* Vim' summary && grep -q '+.* Neovim .* Ghostty' summary || fail "Missing environment names in mixed preview"
	if grep -Eq 'claude-code|chatgpt|rtk \(shared\)|/3 selected' screen; then fail "Inactive module grids should be collapsed"; fi
	[[ $(bash launcher.sh <<< $'\nj\nbpa\nj j ') == $'./scripts/install.sh --apps base formula\n./scripts/install.sh --apps claude all cask:claude-code,formula:rtk\n./scripts/install.sh --apps chatgpt all cask:codex,formula:rtk' ]] || fail "Base mode affected optional apps"
	grep -q 'Packages selected  18' summary && grep -q 'Shared RTK counted once' summary || fail "Wrong shared package count"
	grep -q '✓.* mycli' summary && grep -q '+.* claude-code' summary || fail "Missing package states in preview"
	if grep -Eq 'google-chrome|chatgpt|dippy' summary; then fail "Preview included unselected packages"; fi
	local label description
	for label in Base Claude ChatGPT; do
		grep -q "] $label " screen || fail "Missing Apps label $label"
		grep -q "── $label " summary || fail "Missing Preview label $label"
	done
	for description in "Common CLI tools and applications" "Claude Code and shell integrations" "ChatGPT desktop app and Codex CLI"; do
		grep -Eq "$description.*[0-9]+/[0-9]+ selected" screen || fail "Missing inline count for $description"
	done
	[[ $(wc -l <queries) -eq 4 ]] || fail "Launcher repeated Homebrew queries"
	grep -q '○.* git' screen || fail "Expected exact package matching"
	grep -q '●.* mycli' screen || fail "Missing Base formula preview"
	grep -q '●.* google-chrome' screen || fail "Missing Base cask preview"
	[[ $(grep -c 'google-chrome' screen) == 1 ]] || fail "Formula mode still lists casks"
	grep -q '○.* claude-code .*●.* dippy .*○.* rtk (shared)' screen || fail "Missing Claude package statuses"
	grep -q '○.* codex .*●.* chatgpt .*○.* rtk (shared)' screen || fail "Missing ChatGPT package statuses"
	[[ $(bash launcher.sh <<< $'\nj\n jjp \n  ') == './scripts/install.sh --apps chatgpt all formula:rtk' ]] || fail "Collapse lost ChatGPT picks"
	[[ $(bash launcher.sh <<< $'j\nj\njp \n  ') == './scripts/uninstall.sh --apps claude all formula:dippy' ]] || fail "Collapse lost Claude picks"
	local picks
	picks=$(bash launcher.sh <<< $'\nj\n')
	[[ $picks == './scripts/install.sh --apps base all formula:wget,'* && $picks == *cask:itsycal* && $picks != *mycli* && $picks != *google-chrome* ]] || fail "Expected only missing Base packages"
	[[ $(BREW_STATE=unknown bash launcher.sh <<< $'\n\n\n') == "$defaults" ]] || fail "Unknown status should skip Base and allow Environment"
	[[ $(bash launcher.sh <<< $'\nj\npaajjjjjj \n') == './scripts/install.sh --apps base all cask:google-chrome' ]] || fail "Wrong cross-group navigation"
	[[ $(bash launcher.sh <<< $'\nj\npaa l \n') == './scripts/install.sh --apps base all formula:mycli,formula:wget' ]] || fail "Wrong individual picks"
	[[ $(bash launcher.sh <<< $'\nj\npaa\nj ') == './scripts/install.sh --apps claude all cask:claude-code,formula:rtk' ]] || fail "Empty picks enabled Base"
	[[ $(bash launcher.sh <<< $'\nj\nbbpaa \n') == './scripts/install.sh --apps base cask cask:google-chrome' ]] || fail "Wrong cask pick"
	[[ $(bash launcher.sh <<< $'\nj\n jj ') == './scripts/install.sh --apps chatgpt all cask:codex,formula:rtk' ]] || fail "Cannot select only ChatGPT"
	[[ $(bash launcher.sh <<< $'\njj\n') == "$defaults" ]] || fail "Missing environment defaults"
	[[ $(bash launcher.sh <<< $'\njj\njjj j ') == "${defaults%%$'\n./scripts/install.sh --conf neovim'*}" ]] || fail "Cannot deselect directory configs"
	[[ $(bash launcher.sh <<< $'j\nj\njp \n') == './scripts/uninstall.sh --apps claude all formula:dippy' ]] || fail "Uninstall selected Base by default"
	grep -q '0/2 selected' screen || fail "Expected two unchecked installed packages"
	if grep -Eq 'wget|itsycal' screen; then fail "Uninstall showed missing packages"; fi
	[[ $(bash launcher.sh <<< $'j\nj\np \n') == './scripts/uninstall.sh --apps base all formula:mycli' ]] || fail "Wrong individual uninstall"
	[[ $(bash launcher.sh <<< $'j\nj\npa\n') == './scripts/uninstall.sh --apps base all formula:mycli,cask:google-chrome' ]] || fail "Uninstall lost explicit selection"
	[[ $(bash launcher.sh <<< $'j\nj\nbbp \n') == './scripts/uninstall.sh --apps base cask cask:google-chrome' ]] || fail "Wrong Base uninstall mode"
	[[ $(bash launcher.sh <<< $'\nj\n jpl l \n') == './scripts/install.sh --apps claude all cask:claude-code,formula:dippy' ]] || fail "Wrong Claude picks"
	[[ $(bash launcher.sh <<< $'\nj\n jjpaa l \n') == './scripts/install.sh --apps chatgpt all cask:codex,cask:chatgpt' ]] || fail "Wrong ChatGPT picks"
	[[ $(bash launcher.sh <<< $'j\nj\njjp \n') == './scripts/uninstall.sh --apps chatgpt all cask:chatgpt' ]] || fail "Wrong ChatGPT removal"
	grep -q 'Packages selected  1' summary && grep -q '−.* chatgpt' summary || fail "Missing individual removal preview"
	if grep -Ei 'base|claude|rtk|hooks.json' summary; then fail "Removal preview included unrelated modules"; fi
	local state
	for state in empty protected unknown; do
		[[ $(BREW_STATE=$state bash launcher.sh <<< $'j\nj\npjq') == '' ]] || fail "Unexpected uninstall with $state inventory"
		grep -q '0/0 selected' screen || fail "Expected empty $state inventory"
	done

	[[ $(bash launcher.sh <<< $'j\njj\nj k q') == "" ]] || fail "Empty uninstall generated commands"
	grep -q 'No managed configurations' screen || fail "Missing empty uninstall message"
	mkdir -p configs/zsh configs/tmux configs/ghostty .config
	touch configs/zsh/{zshrc,p10k.zsh} configs/tmux/tmux.conf .vimrc
	ln -s "$scratch/configs/zsh/p10k.zsh" .p10k.zsh
	ln -s "$scratch/configs/tmux/tmux.conf" .tmux.conf
	ln -s "$scratch/configs/ghostty" .config/ghostty
	ln -s "$scratch/another-checkout" .config/nvim
	[[ $(bash launcher.sh <<< $'\njj\nq') == "" ]] || fail "Unexpected environment operation"
	for label in Zsh Tmux Vim Neovim Ghostty; do
		grep -q " $label .*~/" screen || fail "Missing Environment label $label"
	done
	grep -q '0/5 selected' screen && grep -q '◐.* Zsh' screen || fail "Wrong partial/foreign defaults"
	[[ $(bash launcher.sh <<< $'j\njj\nk ') == './scripts/uninstall.sh --conf ghostty' ]] || fail "Filtered uninstall selected wrong item"
	grep -q '0/3 selected' screen || fail "Uninstall must start unchecked"
	if grep -Eq ' ~/.vimrc| ~/.config/nvim' screen; then fail "Offered unmanaged configs for removal"; fi
	[[ $(bash launcher.sh <<< $'j\njj\n ') == './scripts/uninstall.sh --conf zsh' ]] || fail "Missing managed p10k"
	grep -q 'Environment  ·  1' summary && grep -q '−.* Zsh' summary || fail "Missing Zsh removal preview"
	if grep -Eq 'Tmux|Ghostty|configs/' summary; then fail "Unexpected configuration in summary"; fi
	grep -q 'p10k.zsh' details && ! grep -q 'zshrc' details || fail "Incorrect partial preview"
	[[ $(bash launcher.sh <<< $'j\n\np \n\n') == './scripts/uninstall.sh --apps base all formula:mycli' ]] || fail "Cannot skip Environment in All"
	if grep -q 'Environment' summary; then fail "Empty Environment preview"; fi
	cp "$repo_root/scripts/uninstall.sh" scripts/
	cp "$repo_root"/scripts/lib/{chatgpt,log}.sh scripts/lib/
	ln -s elsewhere .zshrc
	scripts/uninstall.sh --conf zsh >/dev/null
	[[ -L .zshrc && ! -L .p10k.zsh ]] || fail "Partial removal affected foreign zshrc"
	scripts/uninstall.sh --conf neovim >/dev/null
	[[ -L .config/nvim ]] || fail "Removed foreign directory link"
)

# Run against the real module lists inside the mock Homebrew fixture.
check_modules() {
	log_step "Base, optional assistants and Ghostty"
	scripts/install.sh --apps base all formula:wget,cask:obsidian >out
	grep -qx 'install wget' calls && grep -qx 'install --cask obsidian' calls || fail "Missing selected packages"
	[[ $(grep -c '^install ' calls) == 2 ]] || fail "Unexpected extra installs"
	rm calls
	if scripts/install.sh --apps base formula formula:wget,cask:obsidian >out 2>&1; then fail "Accepted mismatched picks"; fi
	if grep -q '^install ' calls 2>/dev/null; then fail "Installed invalid selection"; fi
	scripts/install.sh --apps base >out
	if grep -Eq 'claude|chatgpt|dippy|ghostty|^rtk init' calls; then fail "Base included an optional component"; fi
	grep -q '^install rtk$' calls || fail "Base missed shared RTK"
	local action
	for action in install uninstall; do
		if "scripts/$action.sh" --apps brew all >out 2>&1; then fail "$action accepted obsolete brew module"; fi
		grep -q 'Unknown apps parameter: brew' out || fail "Unexpected $action diagnostic"
	done
	[[ ! -e .claude && ! -e .codex ]] || fail "Base created assistant settings"
	touch wget-installed
	local invalid
	for invalid in '' 'formula:wget,cask:unknown' 'formula:wget,formula:wget' 'formula:wget,formula:rtk'; do
		if scripts/uninstall.sh --apps base all "$invalid" >out 2>&1; then fail "Accepted invalid uninstall list"; fi
		[[ -e wget-installed && -e google-chrome-installed ]] || fail "Partial removal on invalid selection"
	done
	scripts/uninstall.sh --apps base all formula:wget >out
	[[ ! -e wget-installed && -e google-chrome-installed ]] || fail "Wrong individual removal"
	scripts/uninstall.sh --apps base cask >out
	[[ ! -e google-chrome-installed ]] || fail "Base uninstall did not remove cask"
	rm calls
	scripts/install.sh --apps base cask >out
	grep -q '^install --cask google-chrome$' calls || fail "Missing Base cask"
	if grep -q '^install [^-]' calls; then fail "Base cask installed a formula"; fi
	rm calls

	mkdir -p .codex
	echo 'original instructions' >.codex/AGENTS.md
	echo '{"hooks":{"Stop":[]}}' >original-hooks
	cp original-hooks .codex/hooks.json
	scripts/install.sh --apps chatgpt all cask:chatgpt >out
	[[ -e chatgpt-installed && ! -e codex-installed && ! -L .codex/AGENTS.md ]] || fail "ChatGPT changed Codex setup"
	cmp original-hooks .codex/hooks.json || fail "ChatGPT changed hooks"
	if scripts/uninstall.sh --apps chatgpt all cask:chatgpt,formula:dippy >out 2>&1; then fail "Accepted cross-module picks"; fi
	[[ -e chatgpt-installed ]] || fail "Partial removal on invalid assistant list"
	scripts/uninstall.sh --apps chatgpt all cask:chatgpt >out
	[[ ! -e chatgpt-installed ]] || fail "ChatGPT removal failed"
	rm calls
	scripts/install.sh --apps chatgpt >out
	grep -q '^install --cask codex$' calls && grep -q '^install --cask chatgpt$' calls || fail "Missing ChatGPT packages"
	grep -q 'rtk hook codex' .codex/hooks.json && [[ -L .codex/AGENTS.md && ! -e .claude ]] || fail "Wrong Codex setup"
	scripts/install.sh --apps chatgpt >out
	scripts/uninstall.sh --apps chatgpt all cask:chatgpt >out
	[[ -e codex-installed && ! -e chatgpt-installed && -L .codex/AGENTS.md ]] || fail "ChatGPT removal affected CLI or links"
	grep -q 'rtk hook codex' .codex/hooks.json || fail "ChatGPT removal stripped RTK"
	[[ $(grep -c '^rtk init -g --codex$' calls) == 1 ]] || fail "Repeated Codex RTK init"
	cmp configs/chatgpt/AGENTS.md "$repo_root/configs/chatgpt/AGENTS.md" || fail "Codex init overwrote repo instructions"
	scripts/uninstall.sh --apps chatgpt >out
	cmp original-hooks .codex/hooks.json || fail "Codex hooks not restored"
	[[ ! -e codex-installed && ! -e chatgpt-installed ]] || fail "ChatGPT packages remain"
	[[ $(cat .codex/AGENTS.md) == "original instructions" ]] || fail "ChatGPT module uninstall lost instructions"
	rm calls

	mkdir -p .config/ghostty
	touch .config/ghostty/original
	if FAIL_GHOSTTY=1 scripts/install.sh --conf ghostty >out 2>&1; then fail "Missed Ghostty failure"; fi
	grep -q 'ghostty (cask): Error: cask unavailable' out || fail "Missing Ghostty diagnostic"
	[[ -f .config/ghostty/original && ! -L .config/ghostty ]] || fail "Changed settings after Ghostty failure"
	scripts/install.sh --dry-run --conf ghostty >out
	[[ ! -L .config/ghostty && ! -e ghostty-installed ]] || fail "Ghostty dry run changed files"
	scripts/install.sh --conf ghostty >out
	scripts/install.sh --conf ghostty >out
	[[ -L .config/ghostty && -f ghostty-installed && $(grep -c '^install --cask ghostty$' calls) == 1 ]] || fail "Ghostty install failed"
	scripts/uninstall.sh --conf ghostty >out
	[[ -e .config/ghostty/original && ! -e ghostty-installed ]] || fail "Ghostty not restored"
	touch ghostty-installed
	scripts/install.sh --conf ghostty >out
	scripts/uninstall.sh --conf ghostty >out
	[[ -e ghostty-installed ]] || fail "Removed existing Ghostty"
	rm calls ghostty-installed
	mv .codex/hooks.json .codex/.unmanaged-hooks
	ln -s .unmanaged-hooks .codex/hooks.json
	if scripts/install.sh --apps chatgpt >out 2>&1; then fail "Accepted symlinked hooks"; fi
	grep -q 'RTK (chatgpt): Hook error' out || fail "Hook failure not reported"
	cmp original-hooks .codex/hooks.json && [[ -L .codex/hooks.json ]] || fail "Replaced unmanaged hooks"
	scripts/uninstall.sh --apps chatgpt >out
	unlink .codex/hooks.json
	mv .codex/.unmanaged-hooks .codex/hooks.json
	rm calls

	scripts/install.sh --apps all formula >out
	grep -q '^install --cask claude-code$' calls && grep -q '^install --cask chatgpt$' calls || fail "Base filter affected assistants"
	if grep -Eq 'google-chrome|ghostty' calls; then fail "Apps included unwanted casks"; fi
	grep -q 'rtk hook claude' .claude/settings.json && grep -q 'rtk hook codex' .codex/hooks.json || fail "Missing RTK integration"
	scripts/uninstall.sh --apps claude all formula:dippy >out
	[[ ! -e installed ]] && grep -q 'rtk hook claude' .claude/settings.json || fail "Dippy removal affected RTK"
	scripts/install.sh --apps claude all formula:dippy >out
	[[ -e installed ]] && grep -q dippy .claude/settings.json || fail "Dippy selection omitted hook"
	scripts/uninstall.sh --apps all formula >out
	[[ ! -e .claude/settings.json && ! -L .codex/AGENTS.md ]] || fail "App settings remain"
	echo '{ "theme": "dark" }' >claude-original
	cp claude-original .claude/settings.json
	scripts/install.sh --apps claude all formula:rtk >out
	scripts/install.sh --apps claude all formula:dippy >out
	scripts/uninstall.sh --apps claude >out
	cmp claude-original .claude/settings.json || fail "Out-of-order removal lost original settings"
	mv .claude/settings.json claude-restored
	if grep -q '^uninstall rtk$' calls; then fail "Removed shared RTK"; fi
	rm calls
}

check_run_output() (
	log_step "Centered live Run output in a pseudo-terminal"
	local scratch
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/licht-run.XXXXXXXX")
	trap 'rm -rf "$scratch"' EXIT
	cd "$scratch" || exit 1
	export HOME="$PWD"
	mkdir -p scripts/lib
	cp "$repo_root"/scripts/lib/{environment.sh,failures.sh,run_output.py} scripts/lib/
	touch scripts/install.sh scripts/uninstall.sh
	chmod +x scripts/install.sh scripts/uninstall.sh
	sed '/^main_loop$/d' "$repo_root/launcher.sh" >launcher.sh
	cat >>launcher.sh <<'LAUNCH'
ACTION=install
if [[ ${1:-} == history ]]; then
	COMMANDS=("bash first.sh" "bash last.sh")
	run_commands
	exit $?
fi
draw_run_screen 0 1 0 0 "bash sample.sh"
execute_command "bash sample.sh"
LAUNCH
	cat >sample.sh <<'SAMPLE'
[[ -t 0 && -t 1 && -t 2 ]] || exit 2
for ((i = 1; i <= 100; i++)); do printf 'log %d\n' "$i"; done
printf '\033[2J\033[H'
printf '\033[32mLive output\033[0m\n'
printf '%076d尾\n' 0
printf '10%%\r50%%\n' >&2
printf 'Continue? '
read -r answer
[[ $answer == yes ]] || exit 3
printf '\nSample error\n' >&2
exit 17
SAMPLE
	cat >first.sh <<'SAMPLE'
for ((i = 1; i <= 250; i++)); do echo "first line $i"; done
read -r answer
[[ $answer == next ]] || exit 2
SAMPLE
	cat >last.sh <<'SAMPLE'
echo second-ready
read -r answer
[[ $answer == jk ]] || exit 3
echo background-message
read -r answer
[[ $answer == yes ]] || exit 4
echo last-message >&2
exit 17
SAMPLE
	python3 - <<'PY'
import fcntl, os, pty, re, select, struct, subprocess, termios

for columns in (80, 120, 159):
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 40, columns, 0, 0))
    proc = subprocess.Popen(["bash", "launcher.sh"], env=dict(os.environ, TERM="xterm-256color"), stdin=slave, stdout=slave, stderr=slave)
    try:
        data = b""
        for token in (b"Continue? ", b"Sample error"):
            while token not in data:
                assert select.select([master], [], [], 5)[0], data[-300:]
                data += os.read(master, 16384)
            if token == b"Continue? ":
                os.write(master, b"yes\n")
        assert proc.wait(timeout=5) == 17, (proc.returncode, data[-400:])
        while select.select([master], [], [], 0.1)[0]:
            chunk = os.read(master, 16384)
            if not chunk:
                break
            data += chunk
        region = re.search(rb"\033\[(\d+);40r", data)
        assert region and int(region[1]) == 7, data[:500]
        assert b"Current [1/1]" in data[:region.start()]
        restore = b"\033[0m\033[r\033[H"
        assert data.endswith(restore), data[-150:]
        logs = data[region.end():-len(restore)]
        assert b"log 1\r\n" in logs and b"log 100\r\n" in logs
        assert b"\033[2J" not in logs and b"\033[H" not in logs
        assert b"\033[32m" in data and b"Live output\033[0m" in data
        lines = re.sub(r"\033\[[0-9;]*[a-zA-Z]", "", data.decode()).splitlines()
        for text in ("Install 6/6 · Running", "Command summary:", "Current [1/1]",
                     "Live output", "0" * 76, "尾", "10%", "50%", "Continue?", "Sample error"):
            assert any(line.startswith(" " * ((columns - 76) // 2) + text) for line in lines), (text, lines[-10:])
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        os.close(slave)
        os.close(master)

master, slave = pty.openpty()
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
env = dict(os.environ, TERM="xterm-256color", TMPDIR=os.getcwd())
proc = subprocess.Popen(["bash", "launcher.sh", "history"], env=env,
                        stdin=slave, stdout=slave, stderr=slave)

def scroll(keys=b"", token=b"Press Enter"):
    if keys:
        os.write(master, keys)
    buf = b""
    while token not in buf or select.select([master], [], [], 0.1)[0]:
        assert select.select([master], [], [], 5)[0], buf[-300:]
        buf += os.read(master, 16384)
    return buf.split(b"\033[2J")[-1]

try:
    assert b"Live" in scroll(token=b"first line 250")
    os.write(master, b"\033[")
    paused = scroll(b"A" + b"\033[A" * 300, b"History")
    assert b"first line 1" in paused and b"second-ready" not in paused
    following = scroll(b"next\n", b"History")
    assert b"Current [2/2]" in following and b"first line 1" in following
    os.write(master, b"jk\n")
    assert not select.select([master], [], [], 0.25)[0]
    assert b"first line 1" in scroll(b"\033[B", b"History")
    latest = scroll(b"\033[B" * 300, b"Live")
    assert b"background-message" in latest and b"second-ready" in latest
    assert b"jk" not in latest
    screen = scroll(b"yes\n")
    assert b"success=1 failed=1" in screen and b"last-message" in screen, screen[-500:]
    assert b"Failed items and reasons" in screen and b"[1/2] bash first.sh" not in screen
    top = scroll(b"\033[A" * 300)
    assert b"[1/2] bash first.sh" in top and b"first line 1" in top, top[:300]
    assert b"[1/2] bash first.sh" not in scroll(b"\033[B")
    assert b"[1/2] bash first.sh" in scroll(b"\033[A")
    assert b"last-message" in scroll(b"\033[B" * 300)
    os.write(master, b"\n")
    assert proc.wait(timeout=5) == 1
    assert not any(name.startswith("licht-run.") for name in os.listdir("."))
finally:
    if proc.poll() is None:
        proc.kill()
        proc.wait()
    os.close(slave)
    os.close(master)

PY
)

check_install_failures() (
	log_step "Install failure reporting with mock Homebrew"
	local scratch result summary
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/licht-install.XXXXXXXX")
	trap 'rm -rf "$scratch"' EXIT
	unset LICHT_FAILURES
	export HOME="$scratch" PATH="$scratch:/usr/bin:/bin" TMPDIR="$scratch"
	cp -R "$repo_root/scripts" "$repo_root/apps" "$scratch/"
	cd "$scratch" || exit 1
	mkdir configs
	cp -R "$repo_root/configs/chatgpt" "$repo_root/configs/ghostty" configs/
	export MOCK_HOME="$HOME" LOG_THEME=minimal
	cat >rtk <<'MOCK'
#!/bin/bash
set -e
echo "rtk $*" >>"$MOCK_HOME/calls"
[[ $HOME != "$MOCK_HOME" ]] || exit 1
case "$*" in
	"init -g --auto-patch") agent=claude; file=.claude/settings.json ;;
	"init -g --codex") agent=codex; file=.codex/hooks.json ;;
	*) exit 2 ;;
esac
mkdir -p "$HOME/.$agent"
echo generated >"$HOME/.$agent/AGENTS.md"
echo '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"rtk hook '"$agent"'"}]}]}}' >"$HOME/$file"
MOCK
	cat >brew <<'MOCK'
#!/bin/bash
case "$*" in
	"list --formula -1 git") exit 0 ;;
	"trust --cask alexstrnik/browserino/browserino")
		if [[ -n ${FAIL_TRUST:-} ]]; then echo 'Error: trust failed' >&2; exit 1; fi
		;;
	"tap bad/source"|"tap daipeihust/tap") echo 'fatal: tap unavailable' >&2; exit 2 ;;
	"install --cask failed-cask") echo 'Error: untrusted tap' >&2; echo 'See help'; exit 3 ;;
	"install broken") exit 4 ;;
	"install failed-formula") echo 'Error: formula unavailable' >&2; exit 5 ;;
	"install --cask failed-claude") echo 'Error: download failed' >&2; exit 6 ;;
	"list --cask ghostty") test -f ghostty-installed; exit $? ;;
	"install --cask ghostty")
		if [[ -n ${FAIL_GHOSTTY:-} ]]; then echo 'Error: cask unavailable' >&2; exit 1; fi
		touch ghostty-installed
		;;
	"list --cask google-chrome"|"list --cask codex"|"list --cask chatgpt") test -f "$3-installed"; exit $? ;;
	"install --cask google-chrome"|"install --cask codex"|"install --cask chatgpt") touch "$3-installed" ;;
	"uninstall --cask google-chrome"|"uninstall --cask codex"|"uninstall --cask chatgpt") rm -f "$3-installed" ;;
	"uninstall --cask ghostty") rm -f ghostty-installed ;;
	"list --formula wget") test -f wget-installed; exit $? ;;
	"uninstall wget") rm -f wget-installed ;;
	"list --formula dippy") test -f installed; exit $? ;;
	"install dippy") touch installed ;;
	"uninstall dippy") rm -f installed ;;
	"list --formula present") exit 0 ;;
	list*) exit 1 ;;
esac
echo "$*" >>"$HOME/calls"
MOCK
	# Keep platform checks and downloads inside the fixture on both OSes.
	printf '#!/bin/bash\necho Darwin\n' >uname
	printf '#!/bin/bash\necho "Error: offline" >&2\nexit 7\n' >curl
	printf '#!/bin/bash\nexit 0\n' >vim
	cp vim zsh
	chmod +x brew rtk uname curl vim zsh
	export SHELL=/bin/zsh XDG_DATA_HOME="$scratch/data"
	scripts/brew.sh cask base >out
	[[ $(grep -E '^(trust|install) --cask .*browserino$' calls) == $'trust --cask alexstrnik/browserino/browserino\ninstall --cask browserino' ]] ||
		fail "Expected Browserino cask trust before install"
	rm calls
	if FAIL_TRUST=1 scripts/brew.sh cask base >out 2>&1; then fail "Ignored trust failure"; fi
	grep -q 'trust failed' out || fail "Missing trust failure reason"
	if grep -qx 'install --cask browserino' calls; then fail "Installed after trust failure"; fi
	rm calls
	check_modules
	log_step "Dippy hook lifecycle in temporary HOME"
	local settings="$HOME/.claude/settings.json"
	scripts/install.sh --dry-run --apps claude >out
	[[ ! -e "$settings" && ! -e installed ]] || fail "Dry run changed Dippy"
	scripts/install.sh --apps claude >out
	cp "$settings" generated
	scripts/install.sh --apps claude >out
	cmp generated "$settings" || fail "Repeated install changed settings"
	grep -q '"command": "dippy"' "$settings" || fail "Missing Dippy hook"
	scripts/uninstall.sh --apps claude >out
	[[ ! -e "$settings" && ! -e installed ]] || fail "Dippy cleanup failed"
	echo '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"other"}]}]}}' >original
	cp original "$settings"
	scripts/for_claude.sh >out
	scripts/uninstall.sh --apps claude >out
	cmp original "$settings" || fail "Original settings not restored"
	scripts/for_claude.sh >out
	sed '1a\
  "theme": "dark",
' "$settings" >edited
	cp edited "$settings"
	scripts/uninstall.sh --apps claude >out
	grep -q dark "$settings" && grep -q other "$settings" || fail "Lost user edits"
	if grep -q dippy "$settings"; then fail "Managed hook remains"; fi
	cp generated "$settings"
	scripts/for_claude.sh >out
	scripts/uninstall.sh --apps claude >out
	cmp generated "$settings" && [[ -e installed ]] || fail "Removed user hook or dependency"
	echo '{bad' >"$settings"
	if scripts/for_claude.sh >out 2>&1; then fail "Accepted invalid JSON"; fi
	[[ $(cat "$settings") == '{bad' ]] || fail "Changed invalid JSON"
	rm -f calls
	echo 'BASE_BREW_ITEMS=("cask:failed-cask:alexstrnik/failed-cask" "formula:present" "formula:failed-formula" "formula:tool:bad/source" "formula:rtk:::false;;echo later" "formula:last")' >apps/base_lists.sh
	echo 'CLAUDE_BREW_ITEMS=("formula:broken" "cask:failed-claude" "formula:next")' >apps/claude_lists.sh

	scripts/install.sh --dry-run --apps all >out 2>&1 || fail "Dry run failed"
	[[ ! -s calls ]] || fail "Dry run executed Homebrew installs"

	# Exercise the final launcher step without a terminal or interactive menus.
	sed -e '/^if .* -t 0 /,/^fi$/d' -e '/^main_loop$/d' "$repo_root/launcher.sh" >launcher.sh
	cat >>launcher.sh <<'LAUNCH'
STEP=6
ACTION=install
COMMANDS=("./scripts/install.sh --apps base all" "./scripts/install.sh --apps claude" "true")
main_loop
LAUNCH
	result=0
	bash launcher.sh >out 2>&1 <<< "" || result=$?
	[[ $result == 1 ]] || fail "Expected launcher exit 1, got $result"
	grep -q 'success=1 failed=2' out || fail "Wrong command summary"
	grep -q '^later$' out && grep -q '^install last$' calls && grep -q '^install next$' calls || fail "Skipped remaining installs"
	if grep -Eq '^install (present|tool)$' calls; then fail "Installed a skipped item"; fi
	[[ $(grep -c '^Failed items and reasons:' out) == 1 ]] || fail "Duplicate launcher report"
	[[ $(grep -c '^  - ' out) == 6 ]] || fail "Unexpected number of failure entries"
	summary=$(sed -n '/^Failed items and reasons:/,$p' out)
	[[ $summary == *"failed-cask (cask): Error: untrusted tap"* &&
		$summary == *"failed-formula (formula): Error: formula unavailable"* &&
		$summary == *"failed-claude (Claude cask): Error: download failed"* &&
		$summary == *"tool (tap bad/source): fatal: tap unavailable"* &&
		$summary == *"rtk (post-install: false)"* &&
		$summary == *"broken (Claude formula): Command failed (exit 4)"* ]] || fail "Incomplete summary: $summary"
	result=0
	scripts/install.sh --apps all >out 2>&1 || result=$?
	[[ $result == 1 ]] || fail "Expected direct install exit 1, got $result"
	[[ $(grep -c '^Failed items and reasons:' out) == 1 ]] || fail "Expected one combined report"
	echo 'BASE_BREW_ITEMS=("formula:ok")' >apps/base_lists.sh
	echo 'CLAUDE_BREW_ITEMS=()' >apps/claude_lists.sh
	bash launcher.sh >out 2>&1 <<< "" || fail "Clean run failed"
	grep -q 'All commands succeeded' out || fail "Missing success message"
	if grep -Eq 'Failed items and reasons|Finished with errors|\[ERROR\]' out; then
		fail "Unexpected failure on clean run"
	fi

	result=0
	scripts/install.sh --conf vim >out 2>&1 || result=$?
	[[ $result == 1 ]] && grep -q 'im-select (tap daipeihust/tap)' out || fail "Missing config tap failure"
	grep -q '^install curl$' calls || fail "Skipped dependency after tap failure"
	if grep -q '^install im-select$' calls; then fail "Used a failed tap"; fi

	result=0
	scripts/install.sh --conf zsh >out 2>&1 || result=$?
	[[ $result == 1 ]] || fail "Download failures were ignored"
	[[ $(grep -Ec '^  - (g|NVM|zinit): Error: offline' out) == 3 ]] || fail "Missing download failures"
)

check_chatgpt_links() (
	log_step "Codex install and restore in a temporary home"
	local scratch repo
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/licht-codex.XXXXXXXX")
	trap 'rm -rf "${scratch}"' EXIT
	scratch=$(cd "$scratch" && pwd)
	repo="${scratch}/test repo"
	export HOME="${scratch}/test home"
	export LOG_THEME=minimal
	mkdir -p "${repo}/configs" "${HOME}/.codex" "${HOME}/.agents/skills/cpw"
	cp -R "${repo_root}/scripts" "${repo_root}/apps" "${repo}/"
	cp -R "${repo_root}/configs/chatgpt" "${repo}/configs/"
	[[ -L "$repo_root/configs/codex" && $(readlink "$repo_root/configs/codex") == chatgpt ]] || fail "Missing ChatGPT compatibility link"
	ln -s chatgpt "$repo/configs/codex"
	printf 'original\n' >"${HOME}/.codex/AGENTS.md"
	printf 'local skill\n' >"${HOME}/.agents/skills/cpw/SKILL.md"

	"${repo}/scripts/install.sh" --dry-run --conf chatgpt >/dev/null
	[[ ! -L "${HOME}/.codex/AGENTS.md" && ! -e "${repo}/backups" ]] || fail "Dry run changed files."
	"${repo}/scripts/install.sh" --conf chatgpt >/dev/null
	"${repo}/scripts/install.sh" --conf chatgpt >/dev/null
	[[ "${HOME}/.codex/AGENTS.md" -ef "${repo}/configs/chatgpt/AGENTS.md" ]] || fail "Instructions were not linked."
	[[ "${HOME}/.agents/skills/cpw" -ef "${repo}/configs/chatgpt/skills/cpw" ]] || fail "Skill was not linked."
	[[ "${HOME}/.codex/commands/commit.md" -ef "${HOME}/.agents/commands/commit.md" ]] || fail "Command aliases differ."

	# Simulate a previous installation with file and directory backups in place.
	local relative target
	for relative in AGENTS.md skills/cpw; do
		case $relative in
		AGENTS.md) target="$HOME/.codex/$relative" ;;
		skills/cpw) target="$HOME/.agents/$relative" ;;
		esac
		[[ $(readlink "$target") == "$repo/configs/chatgpt/$relative" ]] || fail "New install used old source"
		unlink "$target"
		ln -s "$repo/configs/codex/$relative" "$target"
		[[ "$target" -ef "$repo/configs/chatgpt/$relative" ]] || fail "Legacy link broken"
	done
	"$repo/scripts/install.sh" --conf chatgpt >/dev/null
	[[ $(readlink "$HOME/.codex/AGENTS.md") == "$repo/configs/codex/AGENTS.md" ]] || fail "Legacy link replaced"
	[[ $(cat "$repo/backups/codex/AGENTS.md.bak") == original ]] || fail "Original backup overwritten"
	[[ $(cat "$repo/backups/agents/skills/cpw.bak/SKILL.md") == "local skill" ]] || fail "Skill backup overwritten"

	# A link replaced by another tool belongs to that tool.
	unlink "${HOME}/.codex/prompts.md"
	ln -s other-prompts "${HOME}/.codex/prompts.md"
	"${repo}/scripts/uninstall.sh" --conf chatgpt >/dev/null
	[[ "$(readlink "${HOME}/.codex/prompts.md")" == other-prompts ]] || fail "Foreign link was removed."
	[[ "$(<"${HOME}/.codex/AGENTS.md")" == original ]] || fail "Instructions were not restored."
	[[ "$(<"${HOME}/.agents/skills/cpw/SKILL.md")" == "local skill" ]] || fail "Skill was not restored."
	[[ ! -L "${HOME}/.codex/commands/commit.md" && ! -L "${HOME}/.agents/commands/commit.md" ]] || fail "Command links remain."
)

check_submodule_status() {
	log_step "Submodule status"
	if ! git -C "${repo_root}" submodule status >/dev/null; then
		fail "git submodule status failed"
	fi
}

check_stale_paths() {
	log_step "Stale path references"
	if rg -n 'installed/|brew_install\.sh|brew_cask_install\.sh|\\bbak/|back-up/|\\bconfig/' \
		"${repo_root}/README.md" \
		"${repo_root}/AGENTS.md" >/dev/null; then
		fail "Found stale path references in README.md or AGENTS.md"
	fi
}

init_log_style
log_info "Run repo checks"
check_shell_syntax
check_submodule_status
check_stale_paths
check_chatgpt_links
check_launcher_choices
check_run_output
check_install_failures

log_ok "All checks passed"
