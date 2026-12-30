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
	bash -n "${repo_root}/scripts/lib/agents.sh"
	bash -n "${repo_root}/scripts/lib/environment.sh"
	bash -n "${repo_root}/scripts/lib/failures.sh"
	bash -n "${repo_root}/scripts/lib/log.sh"
	bash -n "${repo_root}/scripts/install.sh"
	bash -n "${repo_root}/scripts/uninstall.sh"
	bash -n "${repo_root}/scripts/update.sh"
	bash -n "${repo_root}/scripts/brew.sh"
	bash -n "${repo_root}/scripts/for_claude.sh"
	bash -n "${repo_root}/apps/base_lists.sh"
	bash -n "${repo_root}/apps/claude_lists.sh"
	bash -n "${repo_root}/apps/chatgpt_lists.sh"
}

mock_chatgpt_app() {
	local contents="$1/ChatGPT.app/Contents"
	mkdir -p "$contents/MacOS"
	touch "$contents/Info.plist" "$contents/MacOS/ChatGPT"
	chmod +x "$contents/MacOS/ChatGPT"
}

check_launcher_choices() (
	log_step "Launcher defaults and optional modules"
	local scratch defaults
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/licht-launcher.XXXXXXXX")
	trap 'rm -rf "$scratch"' EXIT
	cd "$scratch" || exit 1
	scratch=$PWD
	export HOME="$scratch" LICHT_APPLICATIONS_DIR="$scratch/System Applications"
	mkdir -p scripts/lib apps
	cp "$repo_root"/apps/*_lists.sh apps/
	cp "$repo_root"/scripts/lib/{environment,agents}.sh scripts/lib/
	touch scripts/install.sh scripts/uninstall.sh scripts/lib/failures.sh
	chmod +x scripts/install.sh scripts/uninstall.sh
	# Simulate the launcher growing on disk while the Apps menu is open.
	# Bash must not read the new tail after q returns from the menu.
	echo 'brew() { printf "exit 99\n" >>quit.sh; }' >quit.sh
	sed '/^if .* -t 0 /,/^fi$/d' "$repo_root/launcher.sh" >>quit.sh
	bash quit.sh <<< $'\n\njq' >screen || fail "Quitting Apps read a modified launcher"
	grep -q '^exit 99$' quit.sh || fail "Apps did not exercise the in-flight update"
	# Drive the real menus, stopping at preview. EOF exits the menu without confirming.
	sed -e '/^if .* -t 0 /,/^fi$/d' -e '/^main_loop;/d' \
		"$repo_root/launcher.sh" >launcher.sh
	cat >>launcher.sh <<'LAUNCH'
uname() { echo "${MOCK_OS:-Darwin}"; }
# Probe only fixture executables, independent of the host PATH.
type() { PATH="$HOME/bin" builtin type "$@"; }
brew() {
	echo "$*" >>queries
	case ${BREW_STATE:-mixed} in
	empty) return 0 ;;
	protected) printf 'rtk\nim-select\n'; return 0 ;;
	unknown) return 1 ;;
	readonly)
		case "$*" in
		"list --formula -1") printf 'rtk\nim-select\ndippy\n' ;;
		"list --cask -1") printf 'codex\n' ;;
		esac
		return 0 ;;
	repair|trust_error)
		case "$*" in
		"list --formula -1") printf 'im-select\ndippy\nrtk\n' ;;
		"list --cask -1") printf 'codeisland\nquickrecorder\nbrowserino\nclaude-code\n' ;;
		untrust)
			[[ $BREW_STATE != trust_error ]] || return 1
			printf 'Untrusted formulae:\n  daipeihust/tap/im-select\n  ldayton/dippy/dippy\nUntrusted casks:\n  wxtsky/tap/codeisland\n  lihaoyun6/tap/quickrecorder\n  other/tap/browserino\n' ;;
		esac
		return 0 ;;
	esac
	case "$*" in
	untrust) return 0 ;;
	"list --formula -1") printf 'mycli\nother-git\ndippy\n' ;;
	"list --cask -1") printf 'google-chrome\nchatgpt\n' ;;
	*) return 1 ;;
	esac
}
print_preview() { print_preview_summary >summary; print_preview_commands >details; printf '%s\n' "${COMMANDS[@]}" >&3; exit 0; }
main_loop 3>&1 >screen
LAUNCH
	defaults=$'./scripts/install.sh --conf zsh\n./scripts/install.sh --conf tmux\n./scripts/install.sh --conf vim\n./scripts/install.sh --conf neovim\n./scripts/install.sh --conf ghostty'
	[[ $(COLUMNS=102 LINES=36 BREW_STATE=empty bash launcher.sh <<< $'\n\n\n') == $'./scripts/install.sh --apps base all\n'"$defaults" ]] || fail "Wrong Launcher defaults"
	grep -q 'Environment  ·  5' summary && grep -q '+.* Zsh .* Tmux .* Vim' summary && grep -q '+.* Neovim .* Ghostty' summary || fail "Missing environment names in mixed preview"
	if grep -Eq 'claude-code|chatgpt|rtk|/3 selected' screen; then fail "Inactive module grids should be collapsed"; fi
	grep -Eq '^ {37}[^ ]*\[B\].*\[all\]' screen || fail "Wide Base filter not centered"
	# Tall screens add space between modules, never between a label and its description.
	grep -q '] Claude .*Claude Code and shell integrations' screen || fail "Wrapped Claude description"
	grep -q '] ChatGPT .*ChatGPT desktop app and Codex CLI' screen || fail "Wrapped ChatGPT description"
	grep -Eq '^ {26}[^ ]*● Installed.*Trust only.*Unknown' screen || fail "Apps legend not centered"
	grep -Eq '^ {25}[^ ]*● Installed.*Other config' screen || fail "Environment legend not centered"
	[[ $(bash launcher.sh <<< $'\nj\nbpa\nj j ') == $'./scripts/install.sh --apps base formula\n./scripts/install.sh --apps claude all cask:claude-code,formula:rtk\n./scripts/install.sh --apps chatgpt all cask:codex,formula:rtk' ]] || fail "Base mode affected optional apps"
	grep -q 'Packages selected  19' summary && grep -q 'Shared RTK counted once' summary || fail "Wrong shared package count"
	grep -q '+.* im-select' summary || fail "Missing im-select in macOS Base preview"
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
	[[ $(wc -l <queries) -eq 6 ]] || fail "Launcher repeated Homebrew queries"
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
	[[ $picks == *formula:im-select,* ]] || fail "Missing im-select in macOS Base defaults"
	[[ $(MOCK_OS=Linux bash launcher.sh <<< $'\nj\n') == "${picks/formula:im-select,/}" ]] || fail "Unexpected Linux Base packages"
	picks=$(BREW_STATE=repair bash launcher.sh <<< $'\nj\nj ')
	[[ $picks == *'brew trust --formula daipeihust/tap/im-select'* && $picks == *'brew trust --cask wxtsky/tap/codeisland'* &&
		$picks == *'brew trust --cask lihaoyun6/tap/quickrecorder'* && $picks == *'brew trust --formula ldayton/dippy/dippy'* ]] || fail "Missing trust-only commands"
	if grep -Eq 'install.sh .*(:im-select|:codeisland|:quickrecorder|:dippy)|browserino' details; then fail "Trust-only package scheduled for installation"; fi
	grep -q '!.*quickrecorder' summary && ! grep -q 'settings.json' summary || fail "Wrong trust-only preview"
	[[ $(BREW_STATE=repair bash launcher.sh <<< $'\nj\n j ') == 'brew trust --formula ldayton/dippy/dippy' ]] || fail "Dippy repair should only trust"
	[[ $(BREW_STATE=repair bash launcher.sh <<< $'\nj\n jpl \n\nq') == '' ]] || fail "Could not deselect Dippy trust"
	picks=$(BREW_STATE=repair bash launcher.sh <<< $'\nj\n')
	[[ $picks != *dippy* && $picks == *'brew trust --cask lihaoyun6/tap/quickrecorder'* ]] || fail "Wrong default trust selection"
	grep -q '] Base .*3 need trust' screen && grep -q '] Claude .*1 needs trust' screen || fail "Missing module trust counts"
	picks=$(BREW_STATE=trust_error bash launcher.sh <<< $'\nj\np a\n')
	grep -q 'Trust check failed' screen && grep -q '?.* quickrecorder' screen || fail "Missing trust warning"
	[[ $picks == *google-chrome* && $picks != *quickrecorder* && $picks != *im-select* && $picks != *'brew trust'* ]] || fail "Selected unknown trust status"
	picks=$(BREW_STATE=repair bash launcher.sh <<< $'\nj\nb')
	grep -q '] Base .*1 needs trust' screen || fail "Unfiltered trust count"
	[[ $picks == *'brew trust --formula daipeihust/tap/im-select'* && $picks != *'trust --cask'* ]] || fail "Formula filter leaked cask trust"
	[[ $(BREW_STATE=repair bash launcher.sh <<< $'j\nj\npa\n') == './scripts/uninstall.sh --apps base all cask:browserino,cask:codeisland,cask:quickrecorder' ]] || fail "Uninstall changed trust"
	[[ $(BREW_STATE=unknown bash launcher.sh <<< $'\n\n\n') == "$defaults" ]] || fail "Unknown status should skip Base and allow Environment"
	[[ $(bash launcher.sh <<< $'\nj\npaajjjjjj \n') == './scripts/install.sh --apps base all cask:google-chrome' ]] || fail "Wrong cross-group navigation"
	# Every Base mode has the same visible width, independent of ANSI colors.
	COLUMNS=40 LINES=40 bash launcher.sh <<< $'\nj\nbbq' >/dev/null
	for label in all formula cask; do
		grep -Eq "^ {6}[^ ]*\\[B\\].*\\[$label\\]" screen || fail "Base $label filter not centered"
	done
	# Down follows the visible column count after a resize.
	[[ $(COLUMNS=64 LINES=20 bash launcher.sh <<< $'\nj\npaaj \n') == './scripts/install.sh --apps base all formula:git' ]] || fail "Wrong two-column navigation"
	[[ $(COLUMNS=40 LINES=16 bash launcher.sh <<< $'\nj\npaaj \n') == './scripts/install.sh --apps base all formula:wget' ]] || fail "Wrong single-column navigation"
	grep -q '↓.*○' screen && grep -q 'Toggle' screen || fail "Missing scroll indicator or picker shortcuts"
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
		if [[ $state == protected ]]; then
			grep -Fq 'im-select (Protected)' screen || fail "Missing shared im-select"
			if grep -q rtk screen; then fail "RTK listed in Base uninstall"; fi
		elif grep -Eq 'im-select|rtk' screen; then
			fail "Unconfirmed formulas shown"
		fi
	done

	mock_chatgpt_app "$LICHT_APPLICATIONS_DIR"
	[[ $(BREW_STATE=empty bash launcher.sh <<< $'\nj\n jj ') == './scripts/install.sh --apps chatgpt all cask:codex,formula:rtk' ]] || fail "Preselected standalone ChatGPT"
	grep -q '\[ \].*chatgpt (External)' screen || fail "Missing standalone ChatGPT status"
	BREW_STATE=empty bash launcher.sh <<< $'\nj\n jjpl \n' >/dev/null
	grep -q '✓.* chatgpt (External)' summary || fail "Preview missed standalone ChatGPT"
	BREW_STATE=empty bash launcher.sh <<< $'j\nj\njj q' >/dev/null
	grep -q '\[-\].*chatgpt (External)' screen || fail "Missing read-only standalone ChatGPT"
	[[ $(bash launcher.sh <<< $'j\nj\njjpa\n') == './scripts/uninstall.sh --apps chatgpt all cask:chatgpt' ]] || fail "Standalone probe masked a Homebrew record"
	mkdir -p bin
	touch bin/claude
	chmod +x bin/claude
	mock_chatgpt_app "$HOME/Applications"
	mv Applications/ChatGPT.app "Applications/Google Chrome.app"
	touch bin/uv bin/im-select bin/codex
	chmod +x bin/uv bin/im-select bin/codex
	picks=$(BREW_STATE=empty LINES=70 bash launcher.sh <<< $'\nj\nj j ')
	for label in google-chrome claude-code chatgpt uv im-select codex; do
		grep -q "\[ \].*$label (External)" screen || fail "Missing external $label"
		[[ $picks != *":$label"* ]] || fail "Preselected external $label"
	done
	[[ $picks == *formula:mycli* && $picks == *formula:dippy* && $picks == *formula:rtk* ]] || fail "External items hid missing packages"
	BREW_STATE=repair bash launcher.sh <<< $'\nj\n' >/dev/null
	grep -q 'trust --formula daipeihust/tap/im-select' details || fail "External probe masked trust repair"
	[[ $(BREW_STATE=readonly bash launcher.sh <<< $'j\nj\np a\njpa\njpa\n') == $'./scripts/uninstall.sh --apps claude all formula:dippy\n./scripts/uninstall.sh --apps chatgpt all cask:codex' ]] || fail "Select all included read-only items"
	for label in 'google-chrome (External)' 'claude-code (External)' 'chatgpt (External)' 'im-select (Protected)' 'rtk (Protected)'; do
		grep -Fq "$label" screen || fail "Missing read-only label $label"
	done
	grep -q 'ChatGPT .*1/1 selected' screen || fail "Read-only items counted as removable"
	if grep -Eq 'rtk|google-chrome|im-select|claude-code|cask:chatgpt' details; then fail "Read-only items leaked into preview"; fi
	[[ $(BREW_STATE=readonly COLUMNS=40 bash launcher.sh <<< $'j\nj\njjpl l \n\nq') == '' ]] || fail "Space selected a read-only item"
	[[ $(BREW_STATE=readonly bash launcher.sh <<< $'j\nj\njjpaa\n\nq') == '' ]] || fail "Read-only rows prevented clearing all"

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
	cp "$repo_root"/scripts/lib/{agents,log}.sh scripts/lib/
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
	if FAIL_TRUST=1 scripts/install.sh --apps base formula formula:im-select >out 2>&1; then fail "Ignored Base im-select trust failure"; fi
	grep -q 'im-select (trust): Error: trust failed' out && [[ ! -e im-select-installed ]] || fail "Base installed im-select without trust"
	rm calls
	mv rtk mock-rtk
	scripts/install.sh --apps base >out
	mv mock-rtk rtk
	if grep -Eq 'claude|chatgpt|dippy|ghostty|^rtk init' calls; then fail "Base included an optional component"; fi
	if grep -qx 'install rtk' calls; then fail "Base installed RTK"; fi
	if scripts/install.sh --apps base all formula:rtk >out 2>&1; then fail "Base accepted RTK"; fi
	[[ -e im-select-installed ]] || fail "Base missed im-select"
	scripts/install.sh --conf vim >out
	scripts/install.sh --apps base formula formula:im-select >out
	[[ $(grep -E '^(tap daipeihust/tap|trust .*im-select|install im-select)$' calls) == $'tap daipeihust/tap\ntrust --formula daipeihust/tap/im-select\ninstall im-select' ]] ||
		fail "Base and Vim should trust and install im-select only once"
	local action module
	for action in install uninstall; do
		if "scripts/$action.sh" --apps brew all >out 2>&1; then fail "$action accepted obsolete brew module"; fi
		grep -q 'Unknown apps parameter: brew' out || fail "Unexpected $action diagnostic"
	done
	[[ ! -e .claude && ! -e .codex ]] || fail "Base created assistant settings"
	touch wget-installed
	local invalid
	for invalid in '' 'formula:wget,cask:unknown' 'formula:wget,formula:wget' 'formula:wget,formula:rtk' \
		'formula:im-select' 'formula:wget,formula:im-select'; do
		if scripts/uninstall.sh --apps base all "$invalid" >out 2>&1; then fail "Accepted invalid uninstall list"; fi
		[[ -e wget-installed && -e google-chrome-installed && -e im-select-installed ]] || fail "Partial removal on invalid selection"
	done
	scripts/uninstall.sh --apps base all formula:wget >out
	[[ ! -e wget-installed && -e google-chrome-installed ]] || fail "Wrong individual removal"
	touch wget-installed
	scripts/uninstall.sh --apps base formula >out
	[[ ! -e wget-installed && -e im-select-installed && -e google-chrome-installed ]] || fail "Wrong Base formula removal"
	scripts/uninstall.sh --apps base cask >out
	[[ ! -e google-chrome-installed ]] || fail "Base uninstall did not remove cask"
	rm calls
	scripts/install.sh --apps base cask >out
	grep -q '^install --cask google-chrome$' calls || fail "Missing Base cask"
	if grep -q '^install [^-]' calls; then fail "Base cask installed a formula"; fi
	scripts/uninstall.sh --apps base >out
	[[ ! -e google-chrome-installed && -e im-select-installed ]] || fail "Base removal should keep im-select"
	rm calls

	mkdir -p .codex
	echo 'original instructions' >.codex/AGENTS.md
	echo '{"hooks":{"Stop":[]}}' >original-hooks
	cp original-hooks .codex/hooks.json
	mock_chatgpt_app "$HOME/Applications"
	scripts/install.sh --apps chatgpt all cask:chatgpt >out
	grep -Fq "Keeping existing $HOME/Applications/ChatGPT.app" out || fail "Missed standalone ChatGPT"
	scripts/uninstall.sh --apps chatgpt all cask:chatgpt >out
	[[ ! -s calls && -x Applications/ChatGPT.app/Contents/MacOS/ChatGPT ]] || fail "Managed standalone ChatGPT through Homebrew"
	mv Applications/ChatGPT.app/Contents/MacOS/ChatGPT incomplete-app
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
	cmp configs/agents/AGENTS.md "$repo_root/configs/agents/AGENTS.md" || fail "Codex init overwrote repo instructions"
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

	mv rtk mock-rtk
	scripts/install.sh --apps all formula >out
	[[ $(grep -cx 'install rtk' calls) == 1 ]] || fail "Assistants should install RTK once"
	for module in claude chatgpt; do
		if scripts/uninstall.sh --apps "$module" all formula:rtk >out 2>&1; then fail "$module accepted RTK removal"; fi
	done
	grep -q '^install --cask claude-code$' calls && grep -q '^install --cask chatgpt$' calls || fail "Base filter affected assistants"
	if grep -Eq 'google-chrome|ghostty' calls; then fail "Apps included unwanted casks"; fi
	grep -q 'rtk hook claude' .claude/settings.json && grep -q 'rtk hook codex' .codex/hooks.json || fail "Missing RTK integration"
	scripts/uninstall.sh --apps claude all formula:dippy >out
	[[ ! -e installed ]] && grep -q 'rtk hook claude' .claude/settings.json || fail "Dippy removal affected RTK"
	scripts/install.sh --apps claude all formula:dippy >out
	[[ -e installed ]] && grep -q dippy .claude/settings.json || fail "Dippy selection omitted hook"
	[[ -L .claude/CLAUDE.md && -L .codex/AGENTS.md ]] || fail "Package selection lost agent links"
	scripts/uninstall.sh --apps all formula >out
	[[ ! -L .claude/CLAUDE.md && ! -L .claude/skills/cpw ]] || fail "Claude links remain"
	[[ ! -e .claude/settings.json && ! -L .codex/AGENTS.md ]] || fail "App settings remain"
	echo '{ "theme": "dark" }' >claude-original
	cp claude-original .claude/settings.json
	scripts/install.sh --apps claude all formula:rtk >out
	scripts/install.sh --apps claude all formula:dippy >out
	scripts/uninstall.sh --apps claude >out
	cmp claude-original .claude/settings.json || fail "Out-of-order removal lost original settings"
	mv .claude/settings.json claude-restored
	if grep -Eq '^uninstall (rtk|im-select)$' calls; then fail "Removed a shared formula"; fi
	# Start the standalone editor dependency checks with im-select missing.
	rm calls im-select-installed
}

check_run_output() (
	log_step "Centered live Run output in a pseudo-terminal"
	local scratch
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/licht-run.XXXXXXXX")
	trap 'rm -rf "$scratch"' EXIT
	cd "$scratch" || exit 1
	export HOME="$PWD"
	mkdir -p scripts/lib
	cp "$repo_root"/scripts/lib/{environment.sh,failures.sh,log.sh,run_output.py} scripts/lib/
	touch scripts/install.sh scripts/uninstall.sh
	chmod +x scripts/install.sh scripts/uninstall.sh
	sed '/^main_loop;/d' "$repo_root/launcher.sh" >launcher.sh
	cat >>launcher.sh <<'LAUNCH'
im-select() { :; }
if [[ ${1:-} == menu ]]; then
	main_loop
	exit $?
fi
ACTION=install
if [[ ${1:-} == history ]]; then
	COMMANDS=("bash first.sh" "bash last.sh")
	STEP=6
	main_loop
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
if [[ -n $TEST_FILTER ]]; then
	echo "Info: error count 0"
	read -r answer
	[[ $answer == fF ]] || exit 6
	echo "Warning: earlier diagnostic"
fi
for ((i = 1; i <= 250; i++)); do echo "first line $i"; done
read -r answer
[[ $answer == next ]] || exit 2
SAMPLE
	cat >last.sh <<'SAMPLE'
source scripts/lib/log.sh
init_log_style
echo second-ready
if [[ -n $TEST_FILTER ]]; then printf 'Continue? '; fi
read -r answer
[[ $answer == jk ]] || exit 3
if [[ -n $TEST_FILTER ]]; then
	printf '\n[ WARN  ] compact warning\n'
	printf 'fatal: tool failed\n' >&2
else
	log_warn "warning while paused"
fi
echo background-message
read -r answer
[[ $answer == yes ]] || exit 4
log_section "Sample section"
log_warn "$(printf '%056d' 0)continuation"
log_error "last-message"
exit 17
SAMPLE
	python3 - <<'PY'
import fcntl, os, pty, re, select, struct, subprocess, termios
from scripts.lib.run_output import IssueFilter, LogPanel, SGR

warning = "17:15:20  WARN    │ retrying\n                    more details\n"
messages = "17:15:19  INFO    │ starting\n" + warning + "Info: error count 0\nErrors: 0\nWarnings: 0\n"
for chunk in (1, 2, 8, len(messages)):
    issues = IssueFilter()
    assert "".join(issues.feed(messages[i:i + chunk])
                   for i in range(0, len(messages), chunk)) == warning
    assert issues.counts == (1, 0)
    for char in "\033[31m[ERROR]\033[0m broken\n✗ FAILED  ·  exit 1\nFailed items and reasons:\n  - item\n":
        issues.feed(char)
    assert issues.counts == (1, 1)

panel = LogPanel(76, "", "test")
panel.interactive = True
panel.issues.warnings, panel.issues.errors = 123, 45
for panel.width in range(1, 77):
    divider = SGR.sub("", panel.divider())
    assert len(divider) == panel.width
    if panel.width >= 12:
        assert "123" in divider and "45" in divider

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
env = dict(os.environ, TERM="xterm-256color", TMPDIR=os.getcwd(),
           LOG_THEME="fancy", LOG_SHOW_TIME="1", NO_COLOR="")
# Check stdout and stderr separately. Redirected errors must stay plain.
example = r"""source scripts/lib/log.sh
init_log_style
log_step 'Test 100% \path'
log_error 'Sample failure'
"""
for options in ({"LOG_SHOW_TIME": "0"}, {"NO_COLOR": "1"}, {"LOG_THEME": "minimal"}):
    proc = subprocess.run(["bash", "-c", example], env={**env, **options},
                          stdout=slave, stderr=subprocess.PIPE, check=True)
    assert select.select([master], [], [], 5)[0]
    output = os.read(master, 4096)
    assert b"Sample failure" in proc.stderr and b"\033" not in proc.stderr
    assert b"Test 100% \\path" in output and b"[]" not in output + proc.stderr
    if "NO_COLOR" in options:
        assert b"\033" not in output
    if "LOG_THEME" in options:
        assert b"[ STEP  ]" in output
    if "LOG_SHOW_TIME" in options:
        assert re.sub(rb"\033\[[0-9;]*m", b"", output).startswith(b"STEP")

enter_screen = b"\033[?1049h"
leave_screen = b"\033[?1049l"
proc = subprocess.Popen(["bash", "launcher.sh", "menu"], env=env,
                        stdin=slave, stdout=slave, stderr=slave)
try:
    data = b""
    while b"Choose Action" not in data:
        assert select.select([master], [], [], 5)[0], data[-150:]
        data += os.read(master, 16384)
    os.write(master, b"q")
    while leave_screen not in data:
        assert select.select([master], [], [], 5)[0], data[-150:]
        data += os.read(master, 16384)
    assert proc.wait(timeout=5) == 0
    assert data.startswith(enter_screen) and data.endswith(leave_screen)
finally:
    if proc.poll() is None:
        proc.kill()
        proc.wait()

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

def check_counts(frame, warnings, errors):
    plain = SGR.sub("", frame.decode())
    counts = re.findall(r"WARN (\d+)  ERROR (\d+)", plain)
    assert counts and counts[-1] == (str(warnings), str(errors)), plain[-400:]

try:
    assert b"Live" in scroll(token=b"first line 250")
    os.write(master, b"\033[")
    paused = scroll(b"A" + b"\033[A" * 300, b"History")
    assert b"first line 1" in paused and b"second-ready" not in paused
    following = scroll(b"next\n", b"History")
    assert b"Current [2/2]" in following and b"first line 1" in following
    update = scroll(b"jk\n", b"WARN 1")
    check_counts(update, 1, 0)
    assert b"History" in update and b"warning while paused" not in update
    assert b"background-message" not in update and b"first line" not in update
    assert b"first line 1" in scroll(b"\033[B", b"History")
    latest = scroll(b"\033[B" * 300, b"Live")
    assert b"background-message" in latest and b"second-ready" in latest
    assert b"warning while paused" in latest and b"jk" not in latest
    screen = scroll(b"yes\n")
    check_counts(screen, 2, 1)
    assert b"success=1 failed=1" in screen and b"last-message" in screen, screen[-500:]
    assert b"Sample section" in screen and b"\033[1;38;5;221mWARN" in screen
    assert b"\033[1;38;5;203mERROR" in screen and b" " * 32 + b"continuation" in screen
    assert re.search(r"✓ OK  ·  \d+s", screen.decode())
    assert re.search(r"✗ FAILED  ·  exit 17  ·  \d+s", screen.decode())
    assert b"Failed items and reasons" in screen and b"[1/2] bash first.sh" not in screen
    top = scroll(b"\033[A" * 300)
    assert b"[1/2] bash first.sh" in top and b"first line 1" in top, top[:300]
    assert b"[1/2] bash first.sh" not in scroll(b"\033[B")
    assert b"[1/2] bash first.sh" in scroll(b"\033[A")
    assert b"last-message" in scroll(b"\033[B" * 300)
    os.write(master, b"\n")
    assert proc.wait(timeout=5) == 1
    assert select.select([master], [], [], 5)[0]
    assert os.read(master, 16384).endswith(leave_screen)
    assert not any(name.startswith("licht-run.") for name in os.listdir("."))

    proc = subprocess.Popen(["bash", "launcher.sh", "history"], env=dict(env, TEST_FILTER="1"),
                            stdin=slave, stdout=slave, stderr=slave)
    toggle = b"\x06"
    assert b"[Ctrl+F]" in scroll(token=b"error count 0")
    empty = scroll(toggle, b"No warnings or errors")
    check_counts(empty, 0, 0)
    assert b"error count 0" not in empty
    check_counts(scroll(b"fF\n", b"earlier diagnostic"), 1, 0)
    assert b"first line 250" in scroll(toggle, b"All logs")
    filtered = scroll(toggle, b"Warnings + errors")
    check_counts(filtered, 1, 0)
    assert b"earlier diagnostic" in filtered and b"first line" not in filtered
    following = scroll(b"next\n", b"Continue?")
    check_counts(following, 1, 0)
    assert b"Warnings + errors" in following and b"second-ready" not in following
    live = scroll(b"jk\n", b"tool failed")
    check_counts(live, 2, 1)
    assert b"compact warning" in live and b"background-message" not in live
    errors = scroll(b"yes\n")
    check_counts(errors, 3, 2)
    assert b"Warnings + errors" in errors and b"last-message" in errors
    assert b"continuation" in errors and b"Sample section" not in errors
    assert b"FAILED" in errors and b"Command failed (exit 17)" in errors
    all_logs = scroll(toggle)
    check_counts(all_logs, 3, 2)
    assert b"background-message" in all_logs
    assert b"background-message" not in scroll(toggle)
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
	cp -R "$repo_root/configs/agents" "$repo_root/configs/ghostty" configs/
	export MOCK_HOME="$HOME" LOG_THEME=minimal LICHT_APPLICATIONS_DIR="$scratch/System Applications"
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
	untrust)
		[[ -z ${FAIL_UNTRUST:-} ]] || exit 1
		if [[ -f untrusted ]]; then cat untrusted; fi
		exit 0 ;;
	"list --cask -1")
		[[ -z ${FAIL_INVENTORY:-} ]] || exit 1
		for name in google-chrome codex chatgpt ghostty; do
			[[ ! -f $name-installed ]] || echo "$name"
		done
		[[ ! -f quickrecorder-installed ]] || echo quickrecorder
		[[ ! -f codeisland-installed ]] || echo codeisland
		exit 0 ;;
	"list --formula -1")
		[[ ! -f wget-installed ]] || echo wget
		[[ ! -f im-select-installed ]] || echo im-select
		[[ ! -f installed ]] || echo dippy
		exit 0 ;;
	"list --formula -1 git") exit 0 ;;
	"info --cask browserino"|"info --cask --json=v2 browserino")
		echo 'Warning: Calling string comparison format for `depends_on macos:` is deprecated!' >&2
		case "${BROWSERINO_STATUS:-active}" in
		deprecated) echo '{"casks":[{"deprecated":true,"deprecation_reason":"discontinued"}]}' ;;
		no_reason) echo '{"casks":[{"deprecated":true,"deprecation_reason":null}]}' ;;
		unavailable) echo '{"casks":[{"deprecated":true}]}'; exit 1 ;;
		*) echo '{"casks":[{"deprecated":false}]}' ;;
		esac
		;;
	"trust --cask alexstrnik/browserino/browserino"|"trust --cask wxtsky/tap/codeisland"|"trust --cask lihaoyun6/tap/quickrecorder"|\
	"trust --formula ldayton/dippy/dippy"|"trust --formula daipeihust/tap/im-select")
		if [[ -n ${FAIL_TRUST:-} ]]; then echo 'Error: trust failed' >&2; exit 1; fi
		;;
	trust*) echo "Error: unexpected trust request: $*" >&2; exit 1 ;;
	"tap bad/source") echo 'fatal: tap unavailable' >&2; exit 2 ;;
	"tap daipeihust/tap")
		if [[ -n ${FAIL_IM_SELECT_TAP:-} ]]; then echo 'fatal: tap unavailable' >&2; exit 2; fi
		;;
	"list --formula im-select"|"list --formula -1 im-select") test -f im-select-installed; exit $? ;;
	"install im-select") touch im-select-installed ;;
	"uninstall im-select") rm -f im-select-installed ;;
	"list --cask codeisland") test -f codeisland-installed; exit $? ;;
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
	"uninstall --cask quickrecorder")
		[[ -z ${FAIL_REMOVE:-} ]] || exit 1
		rm -f quickrecorder-installed ;;
	"uninstall --cask ghostty") rm -f ghostty-installed ;;
	"list --formula wget") test -f wget-installed; exit $? ;;
	"uninstall wget") rm -f wget-installed ;;
	"list --formula dippy") test -f installed; exit $? ;;
	"install rtk") mv mock-rtk rtk || exit 1 ;;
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
	# An explicit selection must keep independent apps and CLI binaries too.
	mock_chatgpt_app "$LICHT_APPLICATIONS_DIR"
	mv "$LICHT_APPLICATIONS_DIR/ChatGPT.app" "$LICHT_APPLICATIONS_DIR/QuickRecorder.app"
	for name in im-select codex claude uv; do cp vim "$name"; done
	scripts/install.sh --apps base all formula:im-select,cask:quickrecorder,formula:uv >out
	scripts/install.sh --apps claude all cask:claude-code >>out
	scripts/install.sh --apps chatgpt all cask:codex >>out
	[[ $(grep -c '(External)' out) == 5 && ! -s calls ]] || fail "Reinstalled or trusted an external package"
	scripts/install.sh --dry-run --conf vim >out
	grep -Fq "Keeping existing $HOME/im-select (External)" out || fail "Editor missed external im-select"
	if grep -Eq 'brew (install|trust).*im-select' out; then fail "Editor would reinstall external im-select"; fi
	mv "$LICHT_APPLICATIONS_DIR/QuickRecorder.app" saved-recorder
	rm im-select codex claude uv
	scripts/brew.sh cask base >out
	[[ $(grep -E '^(trust|install) --cask .*browserino$' calls) == $'trust --cask alexstrnik/browserino/browserino\ninstall --cask browserino' ]] ||
		fail "Expected Browserino cask trust before install"
	[[ $(grep -E '^(tap wxtsky/tap|(trust|install) --cask .*codeisland)$' calls) == $'tap wxtsky/tap\ntrust --cask wxtsky/tap/codeisland\ninstall --cask codeisland' ]] ||
		fail "Expected CodeIsland tap and cask trust before install"
	[[ $(grep -E '^(tap lihaoyun6/tap|(trust|install) --cask .*quickrecorder)$' calls) == $'tap lihaoyun6/tap\ntrust --cask lihaoyun6/tap/quickrecorder\ninstall --cask quickrecorder' ]] ||
		fail "Expected QuickRecorder tap and cask trust before install"
	rm calls
	BROWSERINO_STATUS=deprecated scripts/brew.sh cask base cask:browserino >out 2>&1
	grep -q 'Reason: discontinued' out || fail "Missing cask deprecation reason"
	BROWSERINO_STATUS=no_reason scripts/brew.sh cask base cask:browserino >out 2>&1
	grep -q 'browserino is deprecated' out || fail "Ignored deprecation without a reason"
	if grep -Eq '^(trust|install) ' calls; then fail "Trusted or installed a deprecated cask"; fi
	BROWSERINO_STATUS=unavailable scripts/brew.sh cask base cask:browserino >out
	grep -qx 'install --cask browserino' calls || fail "Failed info query blocked installation"
	rm calls
	if FAIL_TRUST=1 scripts/brew.sh cask base >out 2>&1; then fail "Ignored trust failure"; fi
	grep -q 'browserino (trust): Error: trust failed' out && grep -q 'codeisland (trust): Error: trust failed' out || fail "Missing cask trust failure"
	if grep -Eq '^install --cask (browserino|codeisland)$' calls; then fail "Installed after trust failure"; fi
	grep -qx 'install --cask masscode' calls || fail "Trust failure blocked unrelated casks"
	rm calls
	touch codeisland-installed
	scripts/install.sh --apps base all cask:codeisland >out
	[[ ! -s calls ]] || fail "Changed trust for installed CodeIsland"
	touch quickrecorder-installed im-select-installed installed
	printf 'Untrusted formulae:\n  daipeihust/tap/im-select\n  ldayton/dippy/dippy\nUntrusted casks:\n  wxtsky/tap/codeisland\n  lihaoyun6/tap/quickrecorder\n' >untrusted
	scripts/install.sh --apps base all formula:im-select,cask:codeisland,cask:quickrecorder >out
	scripts/install.sh --apps claude all formula:dippy >out
	[[ $(cat calls) == $'trust --formula daipeihust/tap/im-select\ntrust --cask wxtsky/tap/codeisland\ntrust --cask lihaoyun6/tap/quickrecorder\ntrust --formula ldayton/dippy/dippy' ]] ||
		fail "Trust repair performed extra operations"
	[[ ! -e .claude ]] || fail "Trust repair changed Claude settings"
	rm calls
	if FAIL_TRUST=1 scripts/install.sh --apps base all cask:quickrecorder >out 2>&1; then fail "Ignored QuickRecorder trust failure"; fi
	grep -q 'quickrecorder (trust): Error: trust failed' out && [[ ! -s calls ]] || fail "Retried installation after failed trust"
	if FAIL_UNTRUST=1 scripts/install.sh --apps claude all formula:dippy >out 2>&1; then fail "Ignored unknown Dippy trust"; fi
	grep -q 'Cannot verify Homebrew trust status' out && [[ ! -e .claude && ! -s calls ]] || fail "Unknown trust changed Dippy"
	if FAIL_UNTRUST=1 scripts/install.sh --apps base all cask:quickrecorder,cask:masscode >out 2>&1; then fail "Ignored trust lookup failure"; fi
	[[ $(grep -E '^(install|trust|tap) ' calls) == 'install --cask masscode' ]] || fail "Trust lookup blocked unrelated packages"
	: >calls
	rm untrusted
	scripts/install.sh --apps base all cask:quickrecorder >out
	[[ ! -s calls ]] || fail "Reinstalled or retrusted QuickRecorder"
	if FAIL_INVENTORY=1 scripts/uninstall.sh --apps base all cask:quickrecorder >out 2>&1; then fail "Ignored inventory failure"; fi
	grep -q 'Cannot verify Homebrew installation status' out && [[ -e quickrecorder-installed ]] || fail "Unsafe removal"
	if FAIL_REMOVE=1 scripts/uninstall.sh --apps base all cask:quickrecorder >out 2>&1; then fail "Ignored removal failure"; fi
	grep -q 'Cannot uninstall quickrecorder' out || fail "Missing removal diagnostic"
	scripts/uninstall.sh --apps base all cask:quickrecorder >out
	[[ ! -e quickrecorder-installed && $(cat calls) == 'uninstall --cask quickrecorder' ]] || fail "Wrong QuickRecorder removal"
	rm calls im-select-installed installed codeisland-installed
	check_modules
	log_step "Dippy hook lifecycle in temporary HOME"
	local settings="$HOME/.claude/settings.json"
	scripts/install.sh --dry-run --apps claude >out
	[[ ! -e "$settings" && ! -e installed && ! -s calls ]] || fail "Dry run changed Dippy"
	if FAIL_TRUST=1 scripts/install.sh --apps claude all formula:dippy >out 2>&1; then fail "Ignored Dippy trust failure"; fi
	grep -q 'dippy (trust): Error: trust failed' out || fail "Missing Dippy trust failure"
	[[ ! -e "$settings" && ! -e installed ]] || fail "Installed Dippy or its hook after trust failure"
	rm calls
	scripts/install.sh --apps claude >out
	[[ -L .claude/CLAUDE.md && -L .claude/skills/cpw && ! -L .codex/AGENTS.md ]] || fail "Incorrect Claude module links"
	cp "$settings" generated
	scripts/install.sh --apps claude >out
	[[ $(grep -E '^(tap ldayton/dippy|trust .*|install dippy)$' calls) == $'tap ldayton/dippy\ntrust --formula ldayton/dippy/dippy\ninstall dippy' ]] ||
		fail "Expected Dippy trust once before installation"
	cmp generated "$settings" || fail "Repeated install changed settings"
	grep -q '"command": "dippy"' "$settings" || fail "Missing Dippy hook"
	scripts/uninstall.sh --apps claude >out
	[[ ! -L .claude/CLAUDE.md && ! -L .claude/skills/cpw ]] || fail "Claude removal left links"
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
	echo 'BASE_BREW_ITEMS=("cask:failed-cask:alexstrnik/failed-cask" "formula:present" "formula:failed-formula" "formula:tool:bad/source" "formula:mock-post:::false;;echo later" "formula:mock-last")' >apps/base_lists.sh
	echo 'CLAUDE_BREW_ITEMS=("formula:broken" "cask:failed-claude" "formula:next")' >apps/claude_lists.sh

	scripts/install.sh --dry-run --apps all >out 2>&1 || fail "Dry run failed"
	[[ ! -s calls ]] || fail "Dry run executed Homebrew installs"

	# Exercise the final launcher step without a terminal or interactive menus.
	sed -e '/^if .* -t 0 /,/^fi$/d' -e '/^main_loop;/d' "$repo_root/launcher.sh" >launcher.sh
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
	grep -q '^later$' out && grep -q '^install mock-last$' calls && grep -q '^install next$' calls || fail "Skipped remaining installs"
	if grep -Eq '^install (present|tool)$' calls; then fail "Installed a skipped item"; fi
	[[ $(grep -c '^Failed items and reasons:' out) == 1 ]] || fail "Duplicate launcher report"
	[[ $(grep -c '^  - ' out) == 6 ]] || fail "Unexpected number of failure entries"
	summary=$(sed -n '/^Failed items and reasons:/,$p' out)
	[[ $summary == *"failed-cask (cask): Error: untrusted tap"* &&
		$summary == *"failed-formula (formula): Error: formula unavailable"* &&
		$summary == *"failed-claude (Claude cask): Error: download failed"* &&
		$summary == *"tool (tap bad/source): fatal: tap unavailable"* &&
		$summary == *"mock-post (post-install: false)"* &&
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

	rm calls
	result=0
	FAIL_IM_SELECT_TAP=1 scripts/install.sh --conf vim >out 2>&1 || result=$?
	[[ $result == 1 ]] && grep -q 'im-select (tap daipeihust/tap)' out || fail "Missing config tap failure"
	grep -q '^install curl$' calls || fail "Skipped dependency after tap failure"
	if grep -Eq '^(trust .*|install im-select)$' calls; then fail "Used a failed tap"; fi
	rm calls
	scripts/install.sh --dry-run --conf neovim >out
	grep -q 'brew trust --formula daipeihust/tap/im-select' out || fail "Missing im-select trust preview"
	if grep -Eq '^(trust|tap|install) ' calls; then fail "Dry run changed Homebrew"; fi
	if FAIL_TRUST=1 scripts/install.sh --conf vim >out 2>&1; then fail "Ignored im-select trust failure"; fi
	grep -q 'im-select (trust): Error: trust failed' out || fail "Missing im-select trust failure"
	if grep -qx 'install im-select' calls; then fail "Installed im-select after trust failure"; fi
	grep -qx 'install curl' calls || fail "Trust failure blocked remaining dependencies"
	rm calls
	scripts/install.sh --conf vim >out
	scripts/install.sh --conf vim >out
	[[ $(grep -E '^(tap daipeihust/tap|trust .*|install im-select)$' calls) == $'tap daipeihust/tap\ntrust --formula daipeihust/tap/im-select\ninstall im-select' ]] ||
		fail "Expected im-select trust once before installation"

	result=0
	scripts/install.sh --conf zsh >out 2>&1 || result=$?
	[[ $result == 1 ]] || fail "Download failures were ignored"
	[[ $(grep -Ec '^  - (g|NVM|zinit): Error: offline' out) == 3 ]] || fail "Missing download failures"

	# Use real Vim, when available, with a local stand-in for vim-plug.
	mv vim vim.mock
	if command -v vim >/dev/null; then
		printf '#!/bin/bash\necho daipeihust/tap\n' >brew
		mkdir -p configs/vi/vim
		cat >configs/vi/vim/vimrc <<'VIM'
command! -nargs=* PlugInstall call writefile([<q-args>], "vim-args")
colorscheme missing-until-installed
VIM
		scripts/install.sh --dry-run --conf vim >out
		[[ ! -e vim-args ]] || fail "Vim dry run installed plugins"
		scripts/install.sh --conf vim >out 2>&1 || fail "Vim first install failed"
		grep -qx -- '--sync' vim-args || fail "Did not wait for Vim plugins"
		if grep -q $'\033' out; then fail "Vim emitted terminal control codes"; fi
		echo 'command! -nargs=* PlugInstall call setline(1, ["x ale:", "    download failed"])' >configs/vi/vim/vimrc
		if scripts/install.sh --conf vim >out 2>&1; then fail "Ignored vim-plug errors"; fi
		grep -q '^  - vim (plugins): Error: ale: download failed' out || fail "Missing vim-plug failure"
		: >configs/vi/vim/vimrc
		if scripts/install.sh --conf vim >out 2>&1; then fail "Ignored missing vim-plug"; fi
		grep -q 'Error: vim-plug did not load' out || fail "Missing vim-plug diagnostic"
	fi
)

check_agent_links() (
	log_step "Shared Claude and Codex links in a temporary home"
	local scratch repo
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/licht-agents.XXXXXXXX")
	trap 'rm -rf "${scratch}"' EXIT
	scratch=$(cd "$scratch" && pwd)
	repo="${scratch}/test repo"
	export HOME="${scratch}/test home"
	export LOG_THEME=minimal
	mkdir -p "${repo}/configs" "${HOME}/.codex" "${HOME}/.agents/skills/cpw"
	cp -R "${repo_root}/scripts" "${repo_root}/apps" "${repo}/"
	cp -R "${repo_root}/configs/agents" "${repo}/configs/"
	printf 'original\n' >"${HOME}/.codex/AGENTS.md"
	printf 'local skill\n' >"${HOME}/.agents/skills/cpw/SKILL.md"

	mkdir -p "$HOME/.claude/skills/cpw" "$HOME/.claude/skills/unrelated"
	echo 'claude original' >"$HOME/.claude/CLAUDE.md"
	echo 'claude skill' >"$HOME/.claude/skills/cpw/SKILL.md"
	"${repo}/scripts/install.sh" --dry-run --conf agents >/dev/null
	[[ ! -L "$HOME/.claude/CLAUDE.md" && ! -L "$HOME/.claude/skills/cpw" ]] || fail "Dry run changed Claude"
	[[ ! -L "${HOME}/.codex/AGENTS.md" && ! -e "${repo}/backups" ]] || fail "Dry run changed files."
	"${repo}/scripts/install.sh" --conf chatgpt >/dev/null
	"${repo}/scripts/install.sh" --conf chatgpt >/dev/null
	[[ "${HOME}/.codex/AGENTS.md" -ef "${repo}/configs/agents/AGENTS.md" ]] || fail "Instructions were not linked."
	[[ ! -L "$HOME/.claude/CLAUDE.md" ]] || fail "Codex changed Claude"
	"$repo/scripts/install.sh" --conf claude >/dev/null
	"$repo/scripts/install.sh" --conf agents >/dev/null
	[[ $(readlink "$HOME/.claude/CLAUDE.md") == "$repo/configs/agents/AGENTS.md" ]] || fail "Claude instructions not linked"
	local skill
	for skill in commit cpw review-verification-protocol; do
		grep -Fxq "name: $skill" "$repo/configs/agents/skills/$skill/SKILL.md" || fail "Skill name does not match directory: $skill"
		[[ $(readlink "$HOME/.claude/skills/$skill") == "$repo/configs/agents/skills/$skill" ]] || fail "Incorrect Claude skill link for $skill"
		[[ $(readlink "$HOME/.agents/skills/$skill") == "$repo/configs/agents/skills/$skill" ]] || fail "Incorrect skill link for $skill"
	done
	[[ ! -e "$HOME/.codex/skills" && ! -e "$HOME/.agents/commands" && ! -e "$HOME/.codex/commands" ]] || fail "Unexpected Codex skill or command directory"

	[[ $(cat "$repo/backups/codex/AGENTS.md.bak") == original ]] || fail "Original backup overwritten"
	[[ $(cat "$repo/backups/agents/skills/cpw.bak/SKILL.md") == "local skill" ]] || fail "Skill backup overwritten"

	"${repo}/scripts/uninstall.sh" --conf chatgpt >/dev/null
	[[ "$(<"${HOME}/.codex/AGENTS.md")" == original ]] || fail "Instructions were not restored."
	[[ "$(<"${HOME}/.agents/skills/cpw/SKILL.md")" == "local skill" ]] || fail "Skill was not restored."
	for skill in commit review-verification-protocol; do
		[[ ! -L "$HOME/.agents/skills/$skill" && ! -e "$HOME/.agents/skills/$skill" ]] || fail "Skill remains after uninstall: $skill"
	done

	[[ -L "$HOME/.claude/CLAUDE.md" && -L "$HOME/.claude/skills/cpw" ]] || fail "Codex removal changed Claude"
	"$repo/scripts/install.sh" --conf chatgpt >/dev/null
	"$repo/scripts/uninstall.sh" --conf claude >/dev/null
	[[ -L "$HOME/.codex/AGENTS.md" && -L "$HOME/.agents/skills/cpw" ]] || fail "Claude removal changed Codex"
	[[ $(cat "$HOME/.claude/CLAUDE.md") == 'claude original' && $(cat "$HOME/.claude/skills/cpw/SKILL.md") == 'claude skill' ]] || fail "Claude backups not restored"
	[[ -d "$HOME/.claude/skills/unrelated" && ! -L "$HOME/.claude/skills/commit" ]] || fail "Unexpected Claude skill state"

	# A link replaced by another tool belongs to that tool.
	"${repo}/scripts/install.sh" --conf agents >/dev/null
	unlink "$HOME/.agents/skills/commit"
	ln -s other-skill "$HOME/.agents/skills/commit"
	"${repo}/scripts/uninstall.sh" --conf agents >/dev/null
	[[ ! -L "$HOME/.claude/CLAUDE.md" && ! -L "$HOME/.codex/AGENTS.md" ]] || fail "Combined uninstall left links"
	[[ $(readlink "$HOME/.agents/skills/commit") == other-skill ]] || fail "Foreign link was removed."
)

check_config_update() (
	log_step "Launcher update with a local Git upstream and temporary home"
	local scratch repo upstream before
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/licht-update.XXXXXXXX")
	trap 'rm -rf "$scratch"' EXIT
	cd "$scratch"
	repo="$PWD/test repo"
	upstream="$PWD/upstream"
	export HOME="$PWD/test home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
	export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.org GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.org
	mkdir -p "$HOME/.codex" "$HOME/.agents/skills" "$upstream/configs/zsh" bin
	printf '#!/bin/bash\ntouch "$HOME/brew-called"\nexit 1\n' >bin/brew
	chmod +x bin/brew
	export PATH="$PWD/bin:$PATH"
	cp -R "$repo_root/scripts" "$upstream/"
	cp -R "$repo_root/configs/agents" "$upstream/configs/"
	sed '/^if .* -t 0 /,/^fi$/d' "$repo_root/launcher.sh" >"$upstream/launcher.sh"
	echo initial >"$upstream/configs/zsh/zshrc"
	echo theme >"$upstream/configs/zsh/p10k.zsh"
	printf '# Fzf Custom Config\nold\n# End Fzf Custom Config\n' >"$upstream/configs/zsh/fzf.zsh"
	git init -q "$upstream"
	git -C "$upstream" add .
	git -C "$upstream" commit -qm initial
	git clone -q "$upstream" "$repo"
	ln -s "$repo/configs/zsh/zshrc" "$HOME/.zshrc"
	ln -s "$repo/configs/agents/AGENTS.md" "$HOME/.codex/AGENTS.md"
	ln -s elsewhere "$HOME/.agents/skills/cpw"
	echo personal >"$HOME/.agents/skills/commit"
	printf 'before\n# Fzf Custom Config\nold\n# End Fzf Custom Config\nafter\n' >"$HOME/.fzf.zsh"
	echo updated >"$upstream/configs/zsh/zshrc"
	printf '# Fzf Custom Config\nnew\n# End Fzf Custom Config\n' >"$upstream/configs/zsh/fzf.zsh"
	git -C "$upstream" commit -qam updated
	before=$(git -C "$repo" rev-parse HEAD)
	bash "$repo/launcher.sh" <<< $'jj\nc\n\033[D\033[Dq' >screen
	grep -Fq './scripts/update.sh' screen && grep -q 'Fast-forward and sync' screen || fail "Missing update preview or confirmation"
	[[ $(git -C "$repo" rev-parse HEAD) == "$before" && ! -L "$HOME/.agents/skills/review-verification-protocol" ]] || fail "Preview changed files"
	touch "$repo/local-work"
	if "$repo/scripts/update.sh" >out 2>&1; then fail "Updated dirty checkout"; fi
	grep -q 'not clean' out || fail "Missing dirty checkout diagnostic"
	bash "$repo/launcher.sh" <<< $'jj\n\n\nq' >screen
	grep -q 'Blocked:' screen && ! grep -q 'Confirm and run' screen || fail "Dirty checkout reached confirmation"
	rm "$repo/local-work"
	bash "$repo/launcher.sh" <<< $'jj\n\n\n' >screen 2>&1 || { tail -30 screen; fail "Launcher update failed"; }
	[[ $(cat "$HOME/.zshrc") == updated && -L "$HOME/.zshrc" && -L "$HOME/.p10k.zsh" ]] || fail "No fast-forward"
	[[ $(cat "$HOME/.fzf.zsh") == $'before\n# Fzf Custom Config\nnew\n# End Fzf Custom Config\nafter' ]] || fail "Incorrect fzf update"
	[[ -L "$HOME/.agents/skills/review-verification-protocol" && ! -e "$HOME/.claude" && ! -e "$HOME/.tmux.conf" ]] || fail "Wrong update scope"
	[[ $(readlink "$HOME/.agents/skills/cpw") == elsewhere && $(cat "$HOME/.agents/skills/commit") == personal ]] || fail "Replaced foreign config"
	"$repo/scripts/update.sh" >out
	grep -q 'Current .*fzf' out && [[ ! -e "$HOME/brew-called" ]] || fail "Update not idempotent or called brew"
	echo '# Fzf Custom Config' >>"$HOME/.fzf.zsh"
	cp "$HOME/.fzf.zsh" malformed
	if "$repo/scripts/update.sh" --dry-run >out 2>&1; then fail "Accepted duplicate fzf markers"; fi
	cmp malformed "$HOME/.fzf.zsh" || fail "Changed malformed fzf block"
	mv "$HOME/.fzf.zsh" saved-fzf
	git -C "$repo" commit --allow-empty -qm local
	git -C "$upstream" commit --allow-empty -qm remote
	before=$(git -C "$repo" rev-parse HEAD)
	if "$repo/scripts/update.sh" >out 2>&1; then fail "Merged divergent branches"; fi
	[[ $(git -C "$repo" rev-parse HEAD) == "$before" ]] || fail "Replaced local history"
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
check_agent_links
check_config_update
check_launcher_choices
check_run_output
check_install_failures

log_ok "All checks passed"
