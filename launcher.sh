#!/usr/bin/env bash

set -u

script_dir=$(
	cd "$(dirname "${0}")" || exit
	pwd
)

install_script="${script_dir}/scripts/install.sh"
uninstall_script="${script_dir}/scripts/uninstall.sh"

if [[ ! -x "${install_script}" || ! -x "${uninstall_script}" ]]; then
	echo "Missing scripts/install.sh or scripts/uninstall.sh in ${script_dir}" >&2
	exit 1
fi

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
	cat <<'USAGE'
Usage:
  ./launcher.sh

Interactive TUI launcher for install/uninstall workflows.
Apps: base, claude, codex
Environment: zsh, tmux, vim, neovim, ghostty
Keys:
  Up/Down or j/k: move
  Space: toggle (multi-select)
  b: cycle Base mode (all, formula, cask)
  Left: back
  Right: next
  Enter: continue/confirm
  q: quit
USAGE
	exit 0
fi

if [[ ! -t 0 || ! -t 1 ]]; then
	echo "launcher.sh requires an interactive terminal." >&2
	echo "Use scripts/install.sh or scripts/uninstall.sh in non-interactive mode." >&2
	exit 1
fi

C_RESET='\033[0m'
C_BG='\033[48;5;234m'
C_TITLE='\033[38;5;81m'
C_ACCENT='\033[38;5;159m'
C_WARN='\033[38;5;214m'
C_ERROR='\033[38;5;203m'
C_DIM='\033[38;5;244m'
C_OK='\033[38;5;120m'

STEP=1
ACTION=""
SCOPE=""

reset_components() {
	BASE_MODE="all"
	APP_BASE=1
	APP_CLAUDE=0
	APP_CODEX=0
	CFG_ZSH=1
	CFG_TMUX=1
	CFG_VIM=1
	CFG_NEOVIM=0
	CFG_GHOSTTY=0
}
reset_components

MENU_RESULT=0
MENU_BACK=0
MENU_QUIT=0
OS_DISPLAY=""

action_label() {
	if [[ "${ACTION}" == "uninstall" ]]; then
		printf '%s' "Uninstall"
	else
		printf '%s' "Install"
	fi
}

read_key() {
	local key rest
	IFS= read -rsn1 key || return 1
	if [[ "${key}" == $'\x1b' ]]; then
		IFS= read -rsn2 rest || true
		key+="${rest}"
	fi
	printf '%s' "${key}"
}

clear_screen() {
	printf '\033c'
}

detect_os_display() {
	local os_name
	local os_kernel

	os_name=$(uname -s 2>/dev/null || echo "Unknown")
	os_kernel=$(uname -r 2>/dev/null || echo "")

	case "${os_name}" in
	Darwin)
		if command -v sw_vers >/dev/null 2>&1; then
			printf 'macOS %s (Darwin %s)' "$(sw_vers -productVersion 2>/dev/null)" "${os_kernel}"
		else
			printf 'macOS (Darwin %s)' "${os_kernel}"
		fi
		;;
	Linux)
		printf 'Linux %s' "${os_kernel}"
		;;
	*)
		printf '%s %s' "${os_name}" "${os_kernel}"
		;;
	esac
}

print_banner() {
	printf "%b" "${C_BG}"
	cat <<'BANNER'

  ██╗     ██╗ ██████╗██╗  ██╗████████╗      ██████╗ ██████╗ ███╗   ██╗███████╗
  ██║     ██║██╔════╝██║  ██║╚══██╔══╝     ██╔════╝██╔═══██╗████╗  ██║██╔════╝
  ██║     ██║██║     ███████║   ██║        ██║     ██║   ██║██╔██╗ ██║█████╗
  ██║     ██║██║     ██╔══██║   ██║        ██║     ██║   ██║██║╚██╗██║██╔══╝
  ███████╗██║╚██████╗██║  ██║   ██║        ╚██████╗╚██████╔╝██║ ╚████║██║
  ╚══════╝╚═╝ ╚═════╝╚═╝  ╚═╝   ╚═╝         ╚═════╝ ╚═════╝ ╚═╝  ╚═══╝╚═╝
BANNER
	printf "%b\n" "${C_RESET}"
}

print_workflow() {
	local current_step=$1
	local labels=("Action" "Scope" "Components" "Preview" "Confirm" "Run")
	local i bullet color

	printf "  Workflow\n"
	for ((i = 1; i <= 6; i++)); do
		bullet="○"
		color="${C_DIM}"
		if [[ ${i} -lt ${current_step} ]]; then
			bullet="●"
			color="${C_OK}"
		elif [[ ${i} -eq ${current_step} ]]; then
			bullet="●"
			color="${C_ACCENT}"
		fi
		printf "  %b%s%b %d. %s\n" "${color}" "${bullet}" "${C_RESET}" "${i}" "${labels[$((i - 1))]}"
	done
	printf "\n"
}

render_progress() {
	local done=$1
	local total=$2
	local width=34
	local filled=0
	local empty=0
	local percent=0
	local bar_filled bar_empty

	if [[ ${total} -gt 0 ]]; then
		filled=$((done * width / total))
		percent=$((done * 100 / total))
	fi
	empty=$((width - filled))
	bar_filled=$(printf '%*s' "${filled}" '' | tr ' ' '█')
	bar_empty=$(printf '%*s' "${empty}" '' | tr ' ' '░')
	printf "  %b[%s%s]%b %3d%% (%d/%d)\n" "${C_ACCENT}" "${bar_filled}" "${bar_empty}" "${C_RESET}" "${percent}" "${done}" "${total}"
}

print_frame_header() {
	local title=$1
	local subtitle=$2
	local current_step=$3
	local mode_color="${C_ACCENT}"
	local os_line_plain
	local content_width=78
	local pad=0

	if [[ "${ACTION}" == "uninstall" ]]; then
		mode_color="${C_WARN}"
	fi
	os_line_plain="OS: ${OS_DISPLAY}"
	if [[ ${#os_line_plain} -lt ${content_width} ]]; then
		pad=$(((content_width - ${#os_line_plain}) / 2))
	fi

	printf "%b╭──────────────────────────────────────────────────────────────────────────────╮%b\n" "${C_DIM}" "${C_RESET}"
	printf "%b│%*s%-*s│%b\n" "${C_DIM}" "${pad}" "" "$((content_width - pad))" "${os_line_plain}" "${C_RESET}"
	printf "%b├──────────────────────────────────────────────────────────────────────────────┤%b\n" "${C_DIM}" "${C_RESET}"
	printf "  %b%s%b · %s\n\n" "${mode_color}" "${title}" "${C_RESET}" "${subtitle}"
	print_workflow "${current_step}"
}

print_frame_footer() {
	local help=$1
	local content_width=76
	local pad=0
	if [[ ${#help} -lt ${content_width} ]]; then
		pad=$(((content_width - ${#help}) / 2))
	fi
	printf "\n  %*s%b%s%b\n" "${pad}" "" "${C_DIM}" "${help}" "${C_RESET}"
	printf "%b╰──────────────────────────────────────────────────────────────────────────────╯%b\n" "${C_DIM}" "${C_RESET}"
}

menu_single() {
	local title=$1
	local subtitle=$2
	local step_no=$3
	shift 3
	local options=("$@")
	local idx=0
	local i key

	MENU_BACK=0
	MENU_QUIT=0

	while true; do
		clear_screen
		print_banner
		print_frame_header "${title}" "${subtitle}" "${step_no}"

		for ((i = 0; i < ${#options[@]}; i++)); do
			if [[ ${i} -eq ${idx} ]]; then
				printf "  %b>%b %b%s%b\n" "${C_ACCENT}" "${C_RESET}" "${C_TITLE}" "${options[i]}" "${C_RESET}"
			else
				printf "    %s\n" "${options[i]}"
			fi
		done

		print_frame_footer "[←/→] Move  [↑/↓] Navigate  [Enter] Confirm  [Q] Quit"
		key=$(read_key) || continue
		case "${key}" in
		$'\x1b[A'|k)
			idx=$((idx - 1))
			if [[ ${idx} -lt 0 ]]; then idx=$((${#options[@]} - 1)); fi
			;;
		$'\x1b[B'|j)
			idx=$((idx + 1))
			if [[ ${idx} -ge ${#options[@]} ]]; then idx=0; fi
			;;
		""|$'\n'|$'\r')
			MENU_RESULT=${idx}
			return 0
			;;
		$'\x1b[D')
			MENU_BACK=1
			return 0
			;;
		$'\x1b[C')
			MENU_RESULT=${idx}
			return 0
			;;
		q|Q)
			MENU_QUIT=1
			return 0
			;;
		esac
	done
}

menu_apps_multi() {
	local idx=0
	local options=("base" "claude" "codex")
	local desc=("Common CLI tools and applications" "Claude Code, Dippy Bash hook and RTK" "Codex CLI, app, RTK and personal configs")
	local key i checked

	MENU_BACK=0
	MENU_QUIT=0

	while true; do
		clear_screen
		print_banner
		print_frame_header "$(action_label) 3/6" "Select Apps" 3

		for ((i = 0; i < ${#options[@]}; i++)); do
			checked="[ ]"
			if [[ ${i} -eq 0 && ${APP_BASE} -eq 1 ]]; then checked="[x]"; fi
			if [[ ${i} -eq 1 && ${APP_CLAUDE} -eq 1 ]]; then checked="[x]"; fi
			if [[ ${i} -eq 2 && ${APP_CODEX} -eq 1 ]]; then checked="[x]"; fi
			if [[ ${idx} -eq ${i} ]]; then
				printf "  %b>%b %s %b%-12s%b %s\n" "${C_ACCENT}" "${C_RESET}" "${checked}" "${C_TITLE}" "${options[i]}" "${C_RESET}" "${desc[i]}"
			else
				printf "    %s %-12s %s\n" "${checked}" "${options[i]}" "${desc[i]}"
			fi
		done

		if [[ ${APP_BASE} -eq 1 ]]; then
			mode_all="all"
			mode_formula="formula"
			mode_cask="cask"
			case "${BASE_MODE}" in
			all)
				mode_all=$(printf "%b[%s]%b" "${C_ACCENT}" " all " "${C_RESET}")
				;;
			formula)
				mode_formula=$(printf "%b[%s]%b" "${C_ACCENT}" " formula " "${C_RESET}")
				;;
			cask)
				mode_cask=$(printf "%b[%s]%b" "${C_ACCENT}" " cask " "${C_RESET}")
				;;
			esac
			printf "\n  Base mode  %s  %s  %s   ·   press %b%s%b\n" \
				"${mode_all}" "${mode_formula}" "${mode_cask}" "${C_TITLE}" "b" "${C_RESET}"
		fi

		print_frame_footer "[←/→] Move  [↑/↓] Navigate  [Space] Toggle  [Enter] Confirm  [Q] Quit"
		key=$(read_key) || continue
		case "${key}" in
		$'\x1b[A'|k)
			idx=$((idx - 1)); if [[ ${idx} -lt 0 ]]; then idx=$((${#options[@]} - 1)); fi
			;;
		$'\x1b[B'|j)
			idx=$((idx + 1)); if [[ ${idx} -ge ${#options[@]} ]]; then idx=0; fi
			;;
		" ")
			case ${idx} in
			0) APP_BASE=$((1 - APP_BASE)) ;;
			1) APP_CLAUDE=$((1 - APP_CLAUDE)) ;;
			2) APP_CODEX=$((1 - APP_CODEX)) ;;
			esac
			;;
		b|B)
			if [[ ${APP_BASE} -eq 1 ]]; then
				if [[ "${BASE_MODE}" == "all" ]]; then
					BASE_MODE="formula"
				elif [[ "${BASE_MODE}" == "formula" ]]; then
					BASE_MODE="cask"
				else
					BASE_MODE="all"
				fi
			fi
			;;
		""|$'\n'|$'\r')
			if ((APP_BASE + APP_CLAUDE + APP_CODEX == 0)); then
				continue
			fi
			return 0
			;;
		$'\x1b[D')
			MENU_BACK=1
			return 0
			;;
		$'\x1b[C')
			if ((APP_BASE + APP_CLAUDE + APP_CODEX == 0)); then
				continue
			fi
			return 0
			;;
		q|Q)
			MENU_QUIT=1
			return 0
			;;
		esac
	done
}

menu_environment_multi() {
	local idx=0
	local options=("zsh" "tmux" "vim" "neovim" "ghostty")
	# Display home-relative paths without expanding the tilde.
	# shellcheck disable=SC2088
	local desc=("~/.zshrc and ~/.p10k.zsh" "~/.tmux.conf" "~/.vimrc" "~/.config/nvim" "Ghostty app and ~/.config/ghostty")
	local key i checked selected_total

	MENU_BACK=0
	MENU_QUIT=0

	while true; do
		clear_screen
		print_banner
		print_frame_header "$(action_label) 3/6" "Select Environment" 3

		for ((i = 0; i < ${#options[@]}; i++)); do
			checked="[ ]"
			case ${i} in
			0) [[ ${CFG_ZSH} -eq 1 ]] && checked="[x]" ;;
			1) [[ ${CFG_TMUX} -eq 1 ]] && checked="[x]" ;;
			2) [[ ${CFG_VIM} -eq 1 ]] && checked="[x]" ;;
			3) [[ ${CFG_NEOVIM} -eq 1 ]] && checked="[x]" ;;
			4) [[ ${CFG_GHOSTTY} -eq 1 ]] && checked="[x]" ;;
			esac
			if [[ ${idx} -eq ${i} ]]; then
				printf "  %b>%b %s %b%-8s%b %s\n" "${C_ACCENT}" "${C_RESET}" "${checked}" "${C_TITLE}" "${options[i]}" "${C_RESET}" "${desc[i]}"
			else
				printf "    %s %-8s %s\n" "${checked}" "${options[i]}" "${desc[i]}"
			fi
		done

		selected_total=$((CFG_ZSH + CFG_TMUX + CFG_VIM + CFG_NEOVIM + CFG_GHOSTTY))
		printf "\n  Selected: %b%s%b\n" "${C_ACCENT}" "${selected_total}" "${C_RESET}"

		print_frame_footer "[←/→] Move  [↑/↓] Navigate  [Space] Toggle  [Enter] Confirm  [Q] Quit"
		key=$(read_key) || continue
		case "${key}" in
		$'\x1b[A'|k)
			idx=$((idx - 1)); if [[ ${idx} -lt 0 ]]; then idx=$((${#options[@]} - 1)); fi
			;;
		$'\x1b[B'|j)
			idx=$((idx + 1)); if [[ ${idx} -ge ${#options[@]} ]]; then idx=0; fi
			;;
		" ")
			case ${idx} in
			0) if [[ ${CFG_ZSH} -eq 1 ]]; then CFG_ZSH=0; else CFG_ZSH=1; fi ;;
			1) if [[ ${CFG_TMUX} -eq 1 ]]; then CFG_TMUX=0; else CFG_TMUX=1; fi ;;
			2) if [[ ${CFG_VIM} -eq 1 ]]; then CFG_VIM=0; else CFG_VIM=1; fi ;;
			3) if [[ ${CFG_NEOVIM} -eq 1 ]]; then CFG_NEOVIM=0; else CFG_NEOVIM=1; fi ;;
			4) if [[ ${CFG_GHOSTTY} -eq 1 ]]; then CFG_GHOSTTY=0; else CFG_GHOSTTY=1; fi ;;
			esac
			;;
		""|$'\n'|$'\r')
			if [[ ${selected_total} -eq 0 ]]; then
				continue
			fi
			return 0
			;;
		$'\x1b[D')
			MENU_BACK=1
			return 0
			;;
		$'\x1b[C')
			if [[ ${selected_total} -eq 0 ]]; then
				continue
			fi
			return 0
			;;
		q|Q)
			MENU_QUIT=1
			return 0
			;;
		esac
	done
}

build_commands() {
	local script="./scripts/${ACTION}.sh"
	COMMANDS=()

	if [[ "${SCOPE}" == "all" || "${SCOPE}" == "apps" ]]; then
		if [[ ${APP_BASE} -eq 1 ]]; then COMMANDS+=("$script --apps base ${BASE_MODE}"); fi
		if [[ ${APP_CLAUDE} -eq 1 ]]; then COMMANDS+=("$script --apps claude"); fi
		if [[ ${APP_CODEX} -eq 1 ]]; then COMMANDS+=("$script --apps codex"); fi
	fi

	# --conf all also includes Codex, which is selected separately under Apps.
	if [[ "${SCOPE}" == "all" || "${SCOPE}" == "conf" ]]; then
		if [[ ${CFG_ZSH} -eq 1 ]]; then COMMANDS+=("$script --conf zsh"); fi
		if [[ ${CFG_TMUX} -eq 1 ]]; then COMMANDS+=("$script --conf tmux"); fi
		if [[ ${CFG_VIM} -eq 1 ]]; then COMMANDS+=("$script --conf vim"); fi
		if [[ ${CFG_NEOVIM} -eq 1 ]]; then COMMANDS+=("$script --conf neovim"); fi
		if [[ ${CFG_GHOSTTY} -eq 1 ]]; then COMMANDS+=("$script --conf ghostty"); fi
	fi
}

print_preview() {
	local i
	clear_screen
	print_banner
	print_frame_header "$(action_label) 4/6" "Preview Commands" 4
	printf "  Planned commands:\n\n"
	for ((i = 0; i < ${#COMMANDS[@]}; i++)); do
		printf "  %b-%b %s\n" "${C_ACCENT}" "${C_RESET}" "${COMMANDS[i]}"
	done

	if [[ "$SCOPE" != apps || $APP_CLAUDE -eq 1 || $APP_CODEX -eq 1 ]]; then
		printf "\n  Managed settings:\n\n"
	fi
	if [[ "$SCOPE" != conf ]]; then
		if [[ $APP_CLAUDE -eq 1 ]]; then printf "  - Dippy and RTK Bash hooks in ~/.claude/settings.json\n"; fi
		if [[ $APP_CODEX -eq 1 ]]; then
			printf "  - configs/codex -> personal files in ~/.codex and ~/.agents\n"
			printf "  - RTK Bash hook in ~/.codex/hooks.json\n"
		fi
	fi
	if [[ "$SCOPE" != apps ]]; then
		if [[ $CFG_ZSH -eq 1 ]]; then
			printf "  - configs/zsh/zshrc -> ~/.zshrc\n"
			printf "  - configs/zsh/p10k.zsh -> ~/.p10k.zsh\n"
		fi
		if [[ $CFG_TMUX -eq 1 ]]; then printf "  - configs/tmux/tmux.conf -> ~/.tmux.conf\n"; fi
		if [[ $CFG_VIM -eq 1 ]]; then printf "  - configs/vi/vim/vimrc -> ~/.vimrc\n"; fi
		if [[ $CFG_NEOVIM -eq 1 ]]; then printf "  - configs/vi/nvim -> ~/.config/nvim\n"; fi
		if [[ $CFG_GHOSTTY -eq 1 ]]; then printf "  - configs/ghostty -> ~/.config/ghostty\n"; fi
	fi

	print_frame_footer "[←/→] Move  [Enter] Confirm  [Q] Quit"
}

confirm_screen() {
	local idx=0
	local options=("Confirm and run" "Back to edit" "Quit")
	local key i

	MENU_BACK=0
	MENU_QUIT=0

	while true; do
		clear_screen
		print_banner
		print_frame_header "$(action_label) 5/6" "Confirm" 5

		if [[ "${ACTION}" == "uninstall" ]]; then
			printf "  %bWarning:%b uninstall removes managed symlinks and restores backups when found.\n\n" "${C_WARN}" "${C_RESET}"
		else
			printf "  Installer backs up existing files into %bbackups/%b when needed.\n\n" "${C_ACCENT}" "${C_RESET}"
		fi

		for ((i = 0; i < ${#options[@]}; i++)); do
			if [[ ${idx} -eq ${i} ]]; then
				printf "  %b>%b %b%s%b\n" "${C_ACCENT}" "${C_RESET}" "${C_TITLE}" "${options[i]}" "${C_RESET}"
			else
				printf "    %s\n" "${options[i]}"
			fi
		done

		print_frame_footer "[←/→] Move  [↑/↓] Navigate  [Enter] Confirm  [Q] Quit"
		key=$(read_key) || continue
		case "${key}" in
		$'\x1b[A'|k)
			idx=$((idx - 1)); if [[ ${idx} -lt 0 ]]; then idx=$((${#options[@]} - 1)); fi
			;;
		$'\x1b[B'|j)
			idx=$((idx + 1)); if [[ ${idx} -ge ${#options[@]} ]]; then idx=0; fi
			;;
		""|$'\n'|$'\r')
			MENU_RESULT=${idx}
			return 0
			;;
		$'\x1b[D')
			MENU_BACK=1
			return 0
			;;
		$'\x1b[C')
			MENU_RESULT=${idx}
			return 0
			;;
		q|Q)
			MENU_QUIT=1
			return 0
			;;
		esac
	done
}

draw_run_screen() {
	local done_count=$1
	local total_count=$2
	local success_count=$3
	local fail_count=$4
	local current_cmd=${5:-}

	clear_screen
	print_banner
	print_frame_header "$(action_label) 6/6" "${6:-Running}" 6
	render_progress "${done_count}" "${total_count}"
	printf "\n"
	printf "  %bCommand summary:%b success=%d failed=%d\n" "${C_ACCENT}" "${C_RESET}" "${success_count}" "${fail_count}"
	if [[ -z "$current_cmd" ]]; then return 0; fi
	printf "\n  %bCurrent:%b %s\n\n" "${C_TITLE}" "${C_RESET}" "${current_cmd}"
}

wait_finish_prompt() {
	printf "\n  Press Enter to finish..."
	read -r
}

# shellcheck source=scripts/lib/failures.sh
source "${script_dir}/scripts/lib/failures.sh"

execute_command() {
	(cd "${script_dir}" && eval "$1")
}

run_commands() {
	unset LICHT_FAILURES
	start_report
	trap 'rm -f "$LICHT_FAILURES"' EXIT
	local i
	local success_count=0
	local fail_count=0
	local done_count=0

	for ((i = 0; i < ${#COMMANDS[@]}; i++)); do
		draw_run_screen "${done_count}" "${#COMMANDS[@]}" "${success_count}" "${fail_count}" "${COMMANDS[i]}"
		printf "  %b[%d/%d]%b %s\n" "${C_ACCENT}" "$((i + 1))" "${#COMMANDS[@]}" "${C_RESET}" "${COMMANDS[i]}"
		if run_component "${COMMANDS[i]}" execute_command "${COMMANDS[i]}"; then
			success_count=$((success_count + 1))
			done_count=$((done_count + 1))
			printf "  %bOK%b\n\n" "${C_OK}" "${C_RESET}"
		else
			fail_count=$((fail_count + 1))
			done_count=$((done_count + 1))
			printf "  %bFAILED%b\n\n" "${C_ERROR}" "${C_RESET}"
			if [[ "$ACTION" != install ]]; then break; fi
		fi
	done

	draw_run_screen "${done_count}" "${#COMMANDS[@]}" "${success_count}" "${fail_count}" "" "Finished"
	if [[ $fail_count -gt 0 ]]; then
		printf "  %bFinished with errors.%b\n" "$C_ERROR" "$C_RESET"
		show_failures
		wait_finish_prompt
		return 1
	fi
	printf "  %bDone.%b All commands succeeded.\n" "${C_OK}" "${C_RESET}"
	wait_finish_prompt
	return 0
}

main_loop() {
	while true; do
		case ${STEP} in
		1)
			menu_single "Welcome" "Choose Action" 1 "Install" "Uninstall" "Exit"
			if [[ ${MENU_QUIT} -eq 1 ]]; then return 0; fi
			if [[ ${MENU_RESULT} -eq 0 ]]; then
				ACTION="install"
			elif [[ ${MENU_RESULT} -eq 1 ]]; then
				ACTION="uninstall"
			else
				return 0
			fi
			STEP=2
			;;
		2)
			menu_single "$(action_label) 2/6" "Select Scope" 2 "All" "Apps only" "Environment only"
			if [[ ${MENU_QUIT} -eq 1 ]]; then return 0; fi
			if [[ ${MENU_BACK} -eq 1 ]]; then STEP=1; continue; fi
			case ${MENU_RESULT} in
			0) SCOPE="all" ;;
			1) SCOPE="apps" ;;
			2) SCOPE="conf" ;;
			esac
			reset_components
			STEP=3
			;;
		3)
			if [[ "${SCOPE}" == "all" || "${SCOPE}" == "apps" ]]; then
				menu_apps_multi
				if [[ ${MENU_QUIT} -eq 1 ]]; then return 0; fi
				if [[ ${MENU_BACK} -eq 1 ]]; then STEP=2; continue; fi
			fi
			if [[ "${SCOPE}" == "all" || "${SCOPE}" == "conf" ]]; then
				menu_environment_multi
				if [[ ${MENU_QUIT} -eq 1 ]]; then return 0; fi
				if [[ ${MENU_BACK} -eq 1 ]]; then
					if [[ "${SCOPE}" == "all" || "${SCOPE}" == "apps" ]]; then
						continue
					fi
					STEP=2
					continue
				fi
			fi
			build_commands
			if [[ ${#COMMANDS[@]} -eq 0 ]]; then
				STEP=3
			else
				STEP=4
			fi
			;;
			4)
				print_preview
				case "$(read_key)" in
				$'\x1b[D') STEP=3 ;;
				$'\x1b[C') STEP=5 ;;
				q|Q) return 0 ;;
				*) STEP=5 ;;
				esac
			;;
		5)
			confirm_screen
			if [[ ${MENU_QUIT} -eq 1 ]]; then return 0; fi
			if [[ ${MENU_BACK} -eq 1 ]]; then STEP=4; continue; fi
			case ${MENU_RESULT} in
			0) STEP=6 ;;
			1) STEP=3 ;;
			2) return 0 ;;
			esac
			;;
		6)
			run_commands
			return $?
			;;
		esac
	done
}

OS_DISPLAY=$(detect_os_display)
main_loop
