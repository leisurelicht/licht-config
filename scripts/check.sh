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
	bash -n "${repo_root}/scripts/lib/codex.sh"
	bash -n "${repo_root}/scripts/lib/failures.sh"
	bash -n "${repo_root}/scripts/install.sh"
	bash -n "${repo_root}/scripts/uninstall.sh"
	bash -n "${repo_root}/scripts/brew.sh"
	bash -n "${repo_root}/scripts/for_claude.sh"
	bash -n "${repo_root}/apps/base_lists.sh"
	bash -n "${repo_root}/apps/claude_lists.sh"
	bash -n "${repo_root}/apps/codex_lists.sh"
}

check_launcher_choices() (
	log_step "Launcher defaults and optional modules"
	local scratch defaults
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/licht-launcher.XXXXXXXX")
	trap 'rm -rf "$scratch"' EXIT
	cd "$scratch" || exit 1
	export HOME="$scratch"
	mkdir -p scripts/lib
	touch scripts/install.sh scripts/uninstall.sh scripts/lib/failures.sh
	chmod +x scripts/install.sh scripts/uninstall.sh
	# Drive the real menus, stopping at preview. Exhausted test input must fail.
	sed -e '/^if .* -t 0 /,/^fi$/d' -e '/^main_loop$/d' \
		-e 's/key=$(read_key) || continue/key=$(read_key) || exit 1/' "$repo_root/launcher.sh" >launcher.sh
	cat >>launcher.sh <<'LAUNCH'
print_preview() { printf '%s\n' "${COMMANDS[@]}" >&3; exit 0; }
main_loop 3>&1 >/dev/null
LAUNCH
	defaults=$'./scripts/install.sh --conf zsh\n./scripts/install.sh --conf tmux\n./scripts/install.sh --conf vim'
	[[ $(bash launcher.sh <<< $'\n\n\n') == $'./scripts/install.sh --apps base all\n'"$defaults" ]] || fail "Wrong Launcher defaults"
	[[ $(bash launcher.sh <<< $'\nj\nbj j ') == $'./scripts/install.sh --apps base formula\n./scripts/install.sh --apps claude\n./scripts/install.sh --apps codex' ]] || fail "Base mode affected optional apps"
	[[ $(bash launcher.sh <<< $'\nj\n jj ') == './scripts/install.sh --apps codex' ]] || fail "Cannot select only Codex"
	[[ $(bash launcher.sh <<< $'\njj\njjj j ') == "$defaults"$'\n./scripts/install.sh --conf neovim\n./scripts/install.sh --conf ghostty' ]] || fail "Environment must not include Codex"
	[[ $(bash launcher.sh <<< $'j\nj\nbb') == './scripts/uninstall.sh --apps base cask' ]] || fail "Wrong Base uninstall mode"
)

# Run against the real module lists inside the mock Homebrew fixture.
check_modules() {
	log_step "Base, optional assistants and Ghostty"
	scripts/install.sh --apps base >out
	if grep -Eq 'claude|codex|dippy|ghostty|^rtk init' calls; then fail "Base included an optional component"; fi
	grep -q '^install rtk$' calls || fail "Base missed shared RTK"
	local action
	for action in install uninstall; do
		if "scripts/$action.sh" --apps brew all >out 2>&1; then fail "$action accepted obsolete brew module"; fi
		grep -q 'Unknown apps parameter: brew' out || fail "Unexpected $action diagnostic"
	done
	[[ ! -e .claude && ! -e .codex ]] || fail "Base created assistant settings"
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
	scripts/install.sh --apps codex >out
	grep -q '^install --cask codex$' calls && grep -q '^install --cask codex-app$' calls || fail "Missing Codex packages"
	grep -q 'rtk hook codex' .codex/hooks.json && [[ -L .codex/AGENTS.md && ! -e .claude ]] || fail "Wrong Codex setup"
	scripts/install.sh --apps codex >out
	[[ $(grep -c '^rtk init -g --codex$' calls) == 1 ]] || fail "Repeated Codex RTK init"
	cmp configs/codex/AGENTS.md "$repo_root/configs/codex/AGENTS.md" || fail "Codex init overwrote repo instructions"
	scripts/uninstall.sh --apps codex >out
	cmp original-hooks .codex/hooks.json || fail "Codex hooks not restored"
	[[ ! -e codex-installed && ! -e codex-app-installed ]] || fail "Codex packages remain"
	[[ $(cat .codex/AGENTS.md) == "original instructions" ]] || fail "Codex app uninstall lost instructions"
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
	if scripts/install.sh --apps codex >out 2>&1; then fail "Accepted symlinked hooks"; fi
	grep -q 'RTK (codex): Hook error' out || fail "Hook failure not reported"
	cmp original-hooks .codex/hooks.json && [[ -L .codex/hooks.json ]] || fail "Replaced unmanaged hooks"
	scripts/uninstall.sh --apps codex >out
	unlink .codex/hooks.json
	mv .codex/.unmanaged-hooks .codex/hooks.json
	rm calls

	scripts/install.sh --apps all formula >out
	grep -q '^install --cask claude-code$' calls && grep -q '^install --cask codex-app$' calls || fail "Base filter affected assistants"
	if grep -Eq 'google-chrome|ghostty' calls; then fail "Apps included unwanted casks"; fi
	grep -q 'rtk hook claude' .claude/settings.json && grep -q 'rtk hook codex' .codex/hooks.json || fail "Missing RTK integration"
	scripts/uninstall.sh --apps all formula >out
	[[ ! -e .claude/settings.json && ! -L .codex/AGENTS.md ]] || fail "App settings remain"
	if grep -q '^uninstall rtk$' calls; then fail "Removed shared RTK"; fi
	rm calls
}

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
	cp -R "$repo_root/configs/codex" "$repo_root/configs/ghostty" configs/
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
	"list --cask google-chrome"|"list --cask codex"|"list --cask codex-app") test -f "$3-installed"; exit $? ;;
	"install --cask google-chrome"|"install --cask codex"|"install --cask codex-app") touch "$3-installed" ;;
	"uninstall --cask google-chrome"|"uninstall --cask codex"|"uninstall --cask codex-app") rm -f "$3-installed" ;;
	"uninstall --cask ghostty") rm -f ghostty-installed ;;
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

check_codex_links() (
	log_step "Codex install and restore in a temporary home"
	local scratch repo
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/licht-codex.XXXXXXXX")
	trap 'rm -rf "${scratch}"' EXIT
	repo="${scratch}/test repo"
	export HOME="${scratch}/test home"
	export LOG_THEME=minimal
	mkdir -p "${repo}/configs" "${HOME}/.codex" "${HOME}/.agents/skills/cpw"
	cp -R "${repo_root}/scripts" "${repo_root}/apps" "${repo}/"
	cp -R "${repo_root}/configs/codex" "${repo}/configs/"
	printf 'original\n' >"${HOME}/.codex/AGENTS.md"
	printf 'local skill\n' >"${HOME}/.agents/skills/cpw/SKILL.md"

	"${repo}/scripts/install.sh" --dry-run --conf codex >/dev/null
	[[ ! -L "${HOME}/.codex/AGENTS.md" && ! -e "${repo}/backups" ]] || fail "Dry run changed files."
	"${repo}/scripts/install.sh" --conf codex >/dev/null
	"${repo}/scripts/install.sh" --conf codex >/dev/null
	[[ "${HOME}/.codex/AGENTS.md" -ef "${repo}/configs/codex/AGENTS.md" ]] || fail "Instructions were not linked."
	[[ "${HOME}/.agents/skills/cpw" -ef "${repo}/configs/codex/skills/cpw" ]] || fail "Skill was not linked."
	[[ "${HOME}/.codex/commands/commit.md" -ef "${HOME}/.agents/commands/commit.md" ]] || fail "Command aliases differ."

	# A link replaced by another tool belongs to that tool.
	unlink "${HOME}/.codex/prompts.md"
	ln -s other-prompts "${HOME}/.codex/prompts.md"
	"${repo}/scripts/uninstall.sh" --conf codex >/dev/null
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
check_codex_links
check_launcher_choices
check_install_failures

log_ok "All checks passed"
