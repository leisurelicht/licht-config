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
Apps: Base, Claude, ChatGPT
Environment: zsh, tmux, vim, neovim, ghostty
Keys:
  Up/Down or j/k: move
  Space: toggle (multi-select)
  p: edit highlighted module picks (arrows, Space, a for all/none, Enter to return)
  b: cycle Base mode (all, formula, cask)
  c: toggle Preview commands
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

# shellcheck source=scripts/lib/environment.sh
source "$script_dir/scripts/lib/environment.sh" || exit 1
APP_LABELS=(Base Claude ChatGPT)
ENV_NAMES=(zsh tmux vim neovim ghostty)
ENV_LABELS=(Zsh Tmux Vim Neovim Ghostty)

reset_components() {
	PACKAGE_DISABLED=()
	BASE_MODE="all"
	APP_BASE=1
	APP_CLAUDE=0
	APP_CHATGPT=0
	ENV_PICKS=()
	ENV_SELECTED=0
	APP_SELECTED=0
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

# A resize during rendering queues another frame. While blocked in read, wake
# the menu loop immediately. Keep read in the foreground shell so WINCH reaches it.
RESIZED=0
trap 'RESIZED=1' WINCH

read_key() {
	local rest
	trap 'trap "RESIZED=1" WINCH; return 2' WINCH
	if ((RESIZED)); then
		trap 'RESIZED=1' WINCH
		return 2
	fi
	if [[ ${1:-} == finish ]]; then
		IFS= read -r key || key=""
	elif ! IFS= read -rsn1 key; then
		key=q
	elif [[ $key == $'\x1b' ]]; then
		IFS= read -rsn2 rest || true
		key+="$rest"
	fi
	trap 'RESIZED=1' WINCH
}

# The banner, borders and three-column grids share an 80-column canvas.
begin_frame() {
	RESIZED=0
	FRAME=""
	if [[ -t 0 ]]; then
		read -r FRAME_ROWS FRAME_COLS <<< "$(stty size 2>/dev/null)"
	else
		FRAME_ROWS=0 FRAME_COLS=0
	fi
	if ((FRAME_ROWS <= 0)); then FRAME_ROWS=${LINES:-24}; fi
	if ((FRAME_COLS <= 0)); then FRAME_COLS=${COLUMNS:-80}; fi
	FRAME_WIDTH=80
	if ((FRAME_COLS < FRAME_WIDTH)); then FRAME_WIDTH=$FRAME_COLS; fi
	printf -v FRAME_MARGIN '%*s' "$(((FRAME_COLS - FRAME_WIDTH) / 2))" ''
}

frame_printf() {
	local part
	printf -v part "$@"
	FRAME+=$part
}

# Keep the banner and OS frame separate from the narrower menu body.
begin_content() {
	FRAME_PREFIX=$FRAME
	FRAME=""
}

center_content() {
	local line width=0 pad indent body=$FRAME
	# Ignore SGR codes and unused padding in the last grid column. The
	# two-column gutter is common to the title, rows and selection arrow.
	while IFS= read -r line; do
		if ((${#line} > width)); then width=${#line}; fi
	done < <(printf '%s' "$body" | LC_ALL=C sed $'s/\033\\[[0-9;]*m//g;s/ *$//')
	pad=$(((FRAME_COLS - width - 2) / 2 - ${#FRAME_MARGIN}))
	FRAME=$FRAME_PREFIX
	CONTENT_MARGIN=$FRAME_MARGIN
	if ((pad <= 0)); then
		FRAME+=$body
		return
	fi
	printf -v indent '%*s' "$pad" ''
	CONTENT_MARGIN+=$indent
	while IFS= read -r line; do
		FRAME+="$indent$line"$'\n'
	done <<< "${body%$'\n'}"
}

print_centered_help() {
	local text=$1 pad
	pad=$(((FRAME_WIDTH - ${#text}) / 2))
	if ((pad < 0)); then pad=0; fi
	frame_printf "%*s%b%s%b\n" "$pad" "" "$C_ACCENT" "$text" "$C_RESET"
}

# Position the block once, preserving indentation and ANSI colors within it.
show_frame() {
	local top reserve=${1:-0} line block="" height=0
	while IFS= read -r line; do
		block+="$FRAME_MARGIN$line"$'\n'
		height=$((height + 1))
	done <<< "${FRAME%$'\n'}"
	top=$(((FRAME_ROWS - height - reserve) / 2))
	if ((top < 0)); then top=0; fi
	printf '\033[2J\033[%d;1H%s' "$((top + 1))" "$block"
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
	if ((FRAME_ROWS < 30 || FRAME_WIDTH < 80)); then return 0; fi
	local banner
	IFS= read -r -d '' banner <<'BANNER' || true

  ██╗     ██╗ ██████╗██╗  ██╗████████╗      ██████╗ ██████╗ ███╗   ██╗███████╗
  ██║     ██║██╔════╝██║  ██║╚══██╔══╝     ██╔════╝██╔═══██╗████╗  ██║██╔════╝
  ██║     ██║██║     ███████║   ██║        ██║     ██║   ██║██╔██╗ ██║█████╗
  ██║     ██║██║     ██╔══██║   ██║        ██║     ██║   ██║██║╚██╗██║██╔══╝
  ███████╗██║╚██████╗██║  ██║   ██║        ╚██████╗╚██████╔╝██║ ╚████║██║
  ╚══════╝╚═╝ ╚═════╝╚═╝  ╚═╝   ╚═╝         ╚═════╝ ╚═════╝ ╚═╝  ╚═══╝╚═╝
BANNER
	frame_printf "%b%s%b\n" "$C_BG" "$banner" "$C_RESET"
}

print_workflow() {
	local current_step=$1
	local labels=("Action" "Scope" "Components" "Preview" "Confirm" "Run")
	local i bullet color

	frame_printf "%*sWorkflow\n" "$MENU_INDENT" ""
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
		frame_printf "%*s%b%s%b %d. %s\n" "$MENU_INDENT" "" "${color}" "${bullet}" "${C_RESET}" "${i}" "${labels[$((i - 1))]}"
	done
	frame_printf "\n"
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
	frame_printf "  %b[%s%s]%b %3d%% (%d/%d)\n" "${C_ACCENT}" "${bar_filled}" "${bar_empty}" "${C_RESET}" "${percent}" "${done}" "${total}"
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

	frame_printf "%b╭──────────────────────────────────────────────────────────────────────────────╮%b\n" "${C_DIM}" "${C_RESET}"
	frame_printf "%b│%*s%-*s│%b\n" "${C_DIM}" "${pad}" "" "$((content_width - pad))" "${os_line_plain}" "${C_RESET}"
	frame_printf "%b├──────────────────────────────────────────────────────────────────────────────┤%b\n" "${C_DIM}" "${C_RESET}"
	# Center the block using plain labels so color escapes do not affect its width.
	local width=$((${#title} + 3 + ${#subtitle})) option
	shift 3
	for option in "$@"; do
		if ((${#option} + 2 > width)); then width=$((${#option} + 2)); fi
	done
	MENU_INDENT=$(((FRAME_WIDTH - width) / 2))
	if ((current_step >= 3)); then
		begin_content
		MENU_INDENT=2
	elif ((MENU_INDENT < 0)); then
		MENU_INDENT=0
	fi
	frame_printf "%*s%b%s%b · %s\n\n" "$MENU_INDENT" "" "${mode_color}" "${title}" "${C_RESET}" "${subtitle}"
	if ((FRAME_ROWS >= 20)) && [[ $subtitle != "Select Apps" || $FRAME_ROWS -ge 35 ]]; then
		print_workflow "${current_step}"
	fi
}

print_frame_footer() {
	local help=$1
	local content_width=76
	local pad=0
	if [[ ${#help} -lt ${content_width} ]]; then
		pad=$(((content_width - ${#help}) / 2))
	fi
	frame_printf "\n  %*s%b%s%b\n" "${pad}" "" "${C_DIM}" "${help}" "${C_RESET}"
	frame_printf "%b╰──────────────────────────────────────────────────────────────────────────────╯%b\n" "${C_DIM}" "${C_RESET}"
}

print_choices() {
	local selected=$1 option i=0
	shift
	for option in "$@"; do
		if ((i == selected)); then
			frame_printf "%*s%b>%b %b%s%b\n" "$MENU_INDENT" "" "$C_ACCENT" "$C_RESET" "$C_TITLE" "$option" "$C_RESET"
		else
			frame_printf "%*s  %s\n" "$MENU_INDENT" "" "$option"
		fi
		i=$((i + 1))
	done
}

menu_single() {
	local title=$1
	local subtitle=$2
	local step_no=$3
	shift 3
	local options=("$@")
	local idx=0
	local key

	MENU_BACK=0
	MENU_QUIT=0

	while true; do
		begin_frame
		print_banner
		print_frame_header "${title}" "${subtitle}" "${step_no}" "${options[@]}"

		print_choices "$idx" "${options[@]}"
		print_frame_footer "[←/→] Move  [↑/↓] Navigate  [Enter] Confirm  [Q] Quit"
		show_frame
		read_key || continue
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

# Use the same Homebrew snapshot for all three modules.
package_status() {
	local kind=$1 name=$2 installed=$installed_formula
	if [[ $kind == cask ]]; then installed=$installed_cask; fi
	if [[ $installed == '?' ]]; then
		package_mark='?' package_color=$C_WARN
	elif [[ $'\n'$installed$'\n' == *$'\n'"$name"$'\n'* ]]; then
		package_mark='●' package_color=$C_OK
	else
		package_mark='○' package_color=$C_DIM
	fi
}

# Stable indices keep each module's choices independent, including shared RTK.
collect_packages() {
	local module=$1 offset=$2
	shift 2
	local item kind name id
	grid_ids=()
	module_picks[module]=""
	module_count[module]=0
	formula_count=0
	for item in "$@"; do
		id=$offset
		offset=$((offset + 1))
		kind=${item%%:*}
		if [[ $module == 0 && $BASE_MODE != all && $BASE_MODE != "$kind" ]]; then continue; fi
		name=${item#*:}
		name=${name%%:*}
		package_status "$kind" "$name"
		if [[ $ACTION == uninstall && ( $package_mark != '●' || $name == rtk ) ]]; then continue; fi
		if [[ -z ${PACKAGE_DISABLED[id]:-} ]]; then
			PACKAGE_DISABLED[id]=1
			if [[ $package_mark == '○' ]]; then PACKAGE_DISABLED[id]=0; fi
		fi
		grid_ids+=("$id")
		grid_names[id]=$name
		grid_marks[id]=$package_mark
		grid_colors[id]=$package_color
		if [[ $module == 0 && $kind == formula ]]; then formula_count=$((formula_count + 1)); fi
		if [[ ${PACKAGE_DISABLED[id]} == 0 ]]; then
			module_picks[module]+="${module_picks[module]:+,}$kind:$name"
			module_count[module]=$((module_count[module] + 1))
		fi
	done
	module_total[module]=${#grid_ids[@]}
	if ((idx == module)); then
		edit_ids=()
		if ((${#grid_ids[@]})); then edit_ids=("${grid_ids[@]}"); fi
		edit_formula_count=$formula_count
	fi
}

print_package_legend() {
	if [[ $ACTION == install ]]; then
		frame_printf "  %b● Installed%b    ○ Missing    %b? Unknown%b\n" "$C_OK" "$C_RESET" "$C_WARN" "$C_RESET"
	elif [[ $installed_formula == '?' || $installed_cask == '?' ]]; then
		frame_printf "  %bHomebrew lookup incomplete. Only confirmed installs are shown.%b\n" "$C_WARN" "$C_RESET"
	else
		frame_printf "  %b● Installed%b    Only checked packages will be removed.\n" "$C_OK" "$C_RESET"
	fi
}

print_package_grid() {
	local module=$1
	local i id name mark color mode col=0 box field_width
	if ((module == 0)); then
		frame_printf "        %b[b]%b" "$C_TITLE" "$C_RESET"
		for mode in all formula cask; do
			if [[ $mode == "$BASE_MODE" ]]; then
				frame_printf "  %b[%s]%b" "$C_ACCENT" "$mode" "$C_RESET"
			else
				frame_printf "  %b%s%b" "$C_DIM" "$mode" "$C_RESET"
			fi
		done
		frame_printf '\n'
	fi
	if ((${#grid_ids[@]} == 0)); then
		frame_printf "        No packages to show.\n"
		return
	fi
	for i in "${!grid_ids[@]}"; do
		if ((module == 0 && (i == 0 || i == formula_count))); then
			if ((col)); then frame_printf '\n'; fi
			col=0
			if ((i < formula_count)); then
				frame_printf "        %b── Formula ─────────────────────────────────────────────────────────%b\n" "$C_TITLE" "$C_RESET"
			else
				frame_printf "        %b── Cask ────────────────────────────────────────────────────────────%b\n" "$C_TITLE" "$C_RESET"
			fi
		fi
		id=${grid_ids[i]}
		name=${grid_names[id]}
		if [[ $module != 0 && $name == rtk ]]; then name+=" (shared)"; fi
		mark=${grid_marks[id]}
		color=${grid_colors[id]}
		if ((col == 0)); then frame_printf '        '; fi
		box='[✓]'
		if [[ ${PACKAGE_DISABLED[id]:-0} == 1 ]]; then box='[ ]'; fi
		field_width=17
		if ((col == 2)); then field_width=0; fi
		if ((idx == module && cursor == i)); then
			frame_printf '\033[7m%s %s %-*s%b' "$box" "$mark" "$field_width" "$name" "$C_RESET"
		else
			frame_printf "%b%s%b %b%s%b %-*s" "$C_ACCENT" "$box" "$C_RESET" "$color" "$mark" "$C_RESET" "$field_width" "$name"
		fi
		col=$(((col + 1) % 3))
		if ((col == 0)); then frame_printf '\n'; fi
	done
	if ((col)); then frame_printf '\n'; fi
}

edit_package_key() {
	local key=$1 id=${edit_ids[cursor]} total=${#edit_ids[@]} disable=0
	# Account for the empty cells at the end of the Formula grid.
	local gap=$(((3 - edit_formula_count % 3) % 3)) cell=$cursor
	if ((cursor >= edit_formula_count)); then cell=$((cell + gap)); fi
	case "$key" in
	$'\x1b[D'|h) cursor=$(((cursor + total - 1) % total)) ;;
	$'\x1b[C'|l) cursor=$(((cursor + 1) % total)) ;;
	$'\x1b[A'|k|$'\x1b[B'|j)
		if [[ $key == k || $key == $'\x1b[A' ]]; then
			((cell >= 3)) || return 0
			cell=$((cell - 3))
		else
			(((cell / 3 + 1) * 3 < total + gap)) || return 0
			cell=$((cell + 3))
		fi
		cursor=$cell
		if ((cell >= edit_formula_count + gap)); then
			cursor=$((cell - gap))
		elif ((cell >= edit_formula_count)); then
			cursor=$((edit_formula_count - 1))
		fi
		if ((cursor >= total)); then cursor=$((total - 1)); fi
		;;
	" ") PACKAGE_DISABLED[id]=$((1 - ${PACKAGE_DISABLED[id]:-0})) ;;
	a|A)
		if ((module_count[idx] == total)); then disable=1; fi
		for id in "${edit_ids[@]}"; do PACKAGE_DISABLED[id]=$disable; done
		;;
	""|p|P) cursor=-1 ;;
	esac
}

print_component_header() {
	if ((FRAME_ROWS >= 44)); then print_banner; fi
	if ((FRAME_ROWS >= 28)); then
		print_frame_header "$(action_label) 3/6" "Select $1" 3
	else
		begin_content
		frame_printf "  %b%-55s%b03 / 06\n" "$C_TITLE" "$(action_label)  /  $1" "$C_RESET"
	fi
}

menu_apps_multi() {
	# shellcheck source=apps/base_lists.sh
	source "${script_dir}/apps/base_lists.sh" || exit 1
	# shellcheck source=apps/claude_lists.sh
	source "${script_dir}/apps/claude_lists.sh" || exit 1
	# shellcheck source=apps/chatgpt_lists.sh
	source "${script_dir}/apps/chatgpt_lists.sh" || exit 1
	local idx=0 cursor=-1 help package_mark package_color
	# Keep this snapshot for Preview without another Homebrew query.
	installed_formula=$(brew list --formula -1 2>/dev/null) || installed_formula='?'
	installed_cask=$(brew list --cask -1 2>/dev/null) || installed_cask='?'
	local options=("${APP_LABELS[@]}")
	local descriptions=("Common CLI tools and applications" "Claude Code and shell integrations" "ChatGPT desktop app and Codex CLI")
	local grid_ids grid_names grid_marks grid_colors edit_ids edit_formula_count formula_count
	local key i checked

	MENU_BACK=0
	MENU_QUIT=0

	while true; do
		begin_frame
		print_component_header Apps
		print_package_legend
		for ((i = 0; i < ${#options[@]}; i++)); do
			case $i in
			0) collect_packages 0 0 "${BASE_BREW_ITEMS[@]}" ;;
			1) collect_packages 1 "${#BASE_BREW_ITEMS[@]}" "${CLAUDE_BREW_ITEMS[@]}" ;;
			2) collect_packages 2 "$((${#BASE_BREW_ITEMS[@]} + ${#CLAUDE_BREW_ITEMS[@]}))" "${CHATGPT_BREW_ITEMS[@]}" ;;
			esac
			checked="[ ]"
			if [[ ${i} -eq 0 && ${APP_BASE} -eq 1 ]]; then checked="[x]"; fi
			if [[ ${i} -eq 1 && ${APP_CLAUDE} -eq 1 ]]; then checked="[x]"; fi
			if [[ ${i} -eq 2 && ${APP_CHATGPT} -eq 1 ]]; then checked="[x]"; fi
			if [[ ${idx} -eq ${i} && $cursor == -1 ]]; then
				frame_printf "  %b>%b %s %b%-12s%b " "$C_ACCENT" "$C_RESET" "$checked" "$C_TITLE" "${options[i]}" "$C_RESET"
			else
				frame_printf "    %s %-12s " "$checked" "${options[i]}"
			fi
			if [[ $checked != "[x]" ]]; then
				frame_printf '%s\n' "${descriptions[i]}"
				continue
			fi
			frame_printf "%-34s  %b%d/%d selected%b\n" "${descriptions[i]}" "$C_ACCENT" "${module_count[i]}" "${module_total[i]}" "$C_RESET"
			print_package_grid "$i"
		done

		APP_SELECTED=$((APP_BASE * module_count[0] + APP_CLAUDE * module_count[1] + APP_CHATGPT * module_count[2]))
		help="[←/→] Back/Next  [↑/↓] Move  [Space] Module  [P] Pick  [Enter] Next  [Q] Quit"
		if ((cursor >= 0)); then
			help="[Arrows] Move   [Space] Toggle   [A] All/None   [Enter] Done   [Q] Quit"
		elif [[ $SCOPE == apps ]] && ((!APP_SELECTED)); then
			help="[P] Pick packages   [Space] Toggle app   [↑/↓] Move   [Q] Quit"
		fi
		if ((!APP_BASE || !APP_CLAUDE || !APP_CHATGPT)); then frame_printf '\n'; fi
		center_content
		print_centered_help "$help"
		show_frame
		read_key || continue
		if ((cursor >= 0)) && [[ $key != q && $key != Q ]]; then
			edit_package_key "$key"
			continue
		fi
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
			2) APP_CHATGPT=$((1 - APP_CHATGPT)) ;;
			esac
			;;
		p|P)
			if ((module_total[idx])); then
				case $idx in
				0) APP_BASE=1 ;;
				1) APP_CLAUDE=1 ;;
				2) APP_CHATGPT=1 ;;
				esac
				cursor=0
			fi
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
			if [[ $SCOPE == apps ]] && ((!APP_SELECTED)); then
				continue
			fi
			return 0
			;;
		$'\x1b[D')
			MENU_BACK=1
			return 0
			;;
		$'\x1b[C')
			if [[ $SCOPE == apps ]] && ((!APP_SELECTED)); then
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
	local targets=(.zshrc .tmux.conf .vimrc .config/nvim .config/ghostty)
	local visible=() marks=() colors=()
	local idx=0 i row key target managed other total checked label desc help
	MENU_BACK=0
	MENU_QUIT=0

	for i in "${!ENV_NAMES[@]}"; do
		managed=0 other=0
		local paths=("${targets[i]}")
		if ((i == 0)); then paths+=(.p10k.zsh); fi
		for target in "${paths[@]}"; do
			if environment_link_matches "$script_dir" "$target"; then
				managed=$((managed + 1))
			elif [[ -e $HOME/$target || -L $HOME/$target ]]; then
				other=1
			fi
		done
		if ((managed == ${#paths[@]})); then
			marks[i]='●' colors[i]=$C_OK
		elif ((managed)); then
			marks[i]='◐' colors[i]=$C_WARN
		elif ((other)); then
			marks[i]='◇' colors[i]=$C_WARN
		else
			marks[i]='○' colors[i]=$C_DIM
		fi
		if [[ $ACTION == uninstall && $managed == 0 ]]; then
			ENV_PICKS[i]=0
			continue
		fi
		visible+=("$i")
		if [[ -z ${ENV_PICKS[i]:-} ]]; then
			ENV_PICKS[i]=0
			if [[ $ACTION == install && ${marks[i]} == '○' ]]; then ENV_PICKS[i]=1; fi
		fi
	done

	total=${#visible[@]}
	while true; do
		begin_frame
		print_component_header Environment
		if [[ $ACTION == install ]]; then
			frame_printf "  %b● Installed%b    ○ Missing    %b◐ Partial    ◇ Other config%b\n" "$C_OK" "$C_RESET" "$C_WARN" "$C_RESET"
		else
			frame_printf "  %b● Installed%b    %b◐ Partial%b    Only managed links are listed.\n" "$C_OK" "$C_RESET" "$C_WARN" "$C_RESET"
		fi
		ENV_SELECTED=0
		for i in "${!ENV_PICKS[@]}"; do ENV_SELECTED=$((ENV_SELECTED + ENV_PICKS[i])); done
		frame_printf "\n  %bConfigurations   %d/%d selected%b\n" "$C_ACCENT" "$ENV_SELECTED" "$total" "$C_RESET"
		if ((!total)); then frame_printf "    No managed configurations found.\n"; fi
		for ((row = 0; row < total; row++)); do
			i=${visible[row]}
			checked="[ ]"
			if ((ENV_PICKS[i])); then checked="[✓]"; fi
			label=${ENV_LABELS[i]}
			desc="~/${targets[i]}"
			if ((i == 0)); then desc+=" and ~/.p10k.zsh"; fi
			if ((i == 4)); then desc+="  ·  Ghostty app on macOS"; fi
			if ((row == idx)); then
				frame_printf "  %b>%b " "$C_ACCENT" "$C_RESET"
			else
				frame_printf "    "
			fi
			frame_printf "%b%s%b %b%s%b %-12s %s\n" "$C_ACCENT" "$checked" "$C_RESET" "${colors[i]}" "${marks[i]}" "$C_RESET" "$label" "$desc"
		done
		help="[←] Back  [↑/↓] Move  [Space] Toggle  [Enter/→] Next  [Q] Quit"
		if ((!ENV_SELECTED && !APP_SELECTED)); then
			help="[←] Back  [↑/↓] Move  [Space] Select a configuration  [Q] Quit"
			if ((!total)); then help="[←] Back  [Q] Quit"; fi
		fi
		center_content
		frame_printf "\n"
		print_centered_help "$help"
		show_frame
		read_key || continue
		case "$key" in
		$'\x1b[A'|k) if ((total)); then idx=$(((idx + total - 1) % total)); fi ;;
		$'\x1b[B'|j) if ((total)); then idx=$(((idx + 1) % total)); fi ;;
		" ")
			((total)) || continue
			i=${visible[idx]}
			ENV_PICKS[i]=$((1 - ENV_PICKS[i]))
			;;
		""|$'\x1b[C')
			if ((ENV_SELECTED || APP_SELECTED)); then return 0; fi
			;;
		$'\x1b[D') MENU_BACK=1; return 0 ;;
		q|Q) MENU_QUIT=1; return 0 ;;
		esac
	done
}

build_commands() {
	local script="./scripts/${ACTION}.sh"
	COMMANDS=()

	if [[ "${SCOPE}" == "all" || "${SCOPE}" == "apps" ]]; then
		if ((APP_BASE && module_count[0])); then
			local command="$script --apps base $BASE_MODE"
			if [[ $ACTION == uninstall || ${module_count[0]} -lt ${module_total[0]} ]]; then
				command+=" ${module_picks[0]}"
			fi
			COMMANDS+=("$command")
		fi
		if ((APP_CLAUDE && module_count[1])); then COMMANDS+=("$script --apps claude all ${module_picks[1]}"); fi
		if ((APP_CHATGPT && module_count[2])); then COMMANDS+=("$script --apps chatgpt all ${module_picks[2]}"); fi
	fi

	# Explicit environment commands leave Codex CLI links untouched.
	if [[ "${SCOPE}" == "all" || "${SCOPE}" == "conf" ]]; then
		local i
		for i in "${!ENV_NAMES[@]}"; do
			if ((ENV_PICKS[i])); then COMMANDS+=("$script --conf ${ENV_NAMES[i]}"); fi
		done
	fi
}

print_preview_packages() {
	local enabled=("$APP_BASE" "$APP_CLAUDE" "$APP_CHATGPT")
	local module item name kind symbol color package_mark package_color col
	local items seen=, total=0 shared=0 spacing="\n"
	for module in 0 1 2; do
		((enabled[module] && module_count[module])) || continue
		IFS=, read -r -a items <<< "${module_picks[module]}"
		for item in "${items[@]}"; do
			if [[ $seen == *",$item,"* ]]; then
				shared=1
				continue
			fi
			seen+="$item,"
			total=$((total + 1))
		done
	done
	((total)) || return 0
	if ((total > 18)); then spacing=""; fi
	printf "  %bPackages selected  %d%b" "$C_ACCENT" "$total" "$C_RESET"
	if ((shared)); then printf "    Shared RTK counted once"; fi
	printf '\n'
	if [[ $ACTION == install ]]; then
		printf "  %b+ Install%b    %b✓ Already installed%b    %b? Unknown%b\n" "$C_OK" "$C_RESET" "$C_DIM" "$C_RESET" "$C_WARN" "$C_RESET"
	fi
	for module in 0 1 2; do
		((enabled[module] && module_count[module])) || continue
		IFS=, read -r -a items <<< "${module_picks[module]}"
		printf "%b  %b── %s  ·  %d ─────────────────────────────────────────────────────%b\n" "$spacing" "$C_TITLE" "${APP_LABELS[module]}" "${#items[@]}" "$C_RESET"
		col=0
		for item in "${items[@]}"; do
			kind=${item%%:*}
			name=${item#*:}
			if [[ $ACTION == uninstall ]]; then
				symbol='−' color=$C_ERROR
			else
				package_status "$kind" "$name"
				case $package_mark in
				●) symbol='✓' color=$C_DIM ;;
				○) symbol='+' color=$C_OK ;;
				*) symbol='?' color=$C_WARN ;;
				esac
			fi
			if [[ $name == rtk && $shared == 1 ]]; then name+=" (shared)"; fi
			printf "    %b%s%b %-*s" "$color" "$symbol" "$C_RESET" "$((col == 2 ? 0 : 19))" "$name"
			col=$(((col + 1) % 3))
			if ((col == 0)); then printf '\n'; fi
		done
		if ((col)); then printf '\n'; fi
	done
}

print_preview_environment() {
	local i col=0 symbol='+' color=$C_OK
	if [[ $ACTION == uninstall ]]; then symbol='−' color=$C_ERROR; fi
	printf "  %b── Environment  ·  %d ─────────────────────────────────────────────%b\n" "$C_TITLE" "$ENV_SELECTED" "$C_RESET"
	for i in "${!ENV_LABELS[@]}"; do
		((ENV_PICKS[i])) || continue
		printf "    %b%s%b %-*s" "$color" "$symbol" "$C_RESET" "$((col == 2 ? 0 : 19))" "${ENV_LABELS[i]}"
		col=$(((col + 1) % 3))
		if ((col == 0)); then printf '\n'; fi
	done
	if ((col)); then printf '\n'; fi
}

print_preview_summary() {
	if [[ $SCOPE != conf ]]; then print_preview_packages; fi
	if ((ENV_SELECTED)); then print_preview_environment; fi
	local hooks=()
	if [[ $SCOPE != conf ]]; then
		if ((APP_CLAUDE)) && [[ ,${module_picks[1]}, == *,formula:dippy,* ]]; then hooks+=("Dippy · ~/.claude/settings.json"); fi
		if ((APP_CLAUDE)) && [[ ,${module_picks[1]}, == *,formula:rtk,* ]]; then hooks+=("RTK · ~/.claude/settings.json"); fi
		if ((APP_CHATGPT)) && [[ ,${module_picks[2]}, == *,formula:rtk,* ]]; then hooks+=("RTK · ~/.codex/hooks.json"); fi
	fi
	if ((${#hooks[@]})); then
		printf "  %b── Managed settings ───────────────────────────────────────────────%b\n" "$C_TITLE" "$C_RESET"
		printf "  - %s\n" "${hooks[@]}"
	fi
}

print_preview_commands() {
	printf '  %s\n' "${COMMANDS[@]}"
	if ((ENV_SELECTED)); then
		printf '\n  Environment paths\n'
		if [[ ${ENV_PICKS[0]} -eq 1 ]]; then
			if [[ $ACTION == install ]] || environment_link_matches "$script_dir" .zshrc; then printf "  - configs/zsh/zshrc -> ~/.zshrc\n"; fi
			if [[ $ACTION == install ]] || environment_link_matches "$script_dir" .p10k.zsh; then printf "  - configs/zsh/p10k.zsh -> ~/.p10k.zsh\n"; fi
		fi
		if [[ ${ENV_PICKS[1]} -eq 1 ]]; then printf "  - configs/tmux/tmux.conf -> ~/.tmux.conf\n"; fi
		if [[ ${ENV_PICKS[2]} -eq 1 ]]; then printf "  - configs/vi/vim/vimrc -> ~/.vimrc\n"; fi
		if [[ ${ENV_PICKS[3]} -eq 1 ]]; then printf "  - configs/vi/nvim -> ~/.config/nvim\n"; fi
		if [[ ${ENV_PICKS[4]} -eq 1 ]]; then printf "  - configs/ghostty -> ~/.config/ghostty\n"; fi
	fi
}

print_preview() {
	local lines=() line body key help page=0 pages size i commands=0 toggle color=$C_OK
	if [[ $ACTION == uninstall ]]; then color=$C_ERROR; fi
	while true; do
		begin_frame
		size=$((FRAME_ROWS - 5))
		if ((size < 1)); then size=1; fi
		if ((commands)); then
			toggle=Summary
			body=$(print_preview_commands | fold -w "$FRAME_WIDTH")
		else
			toggle=Commands
			body=$(print_preview_summary)
		fi
		lines=()
		while IFS= read -r line; do lines+=("$line"); done <<< "$body"
		pages=$(((${#lines[@]} + size - 1) / size))
		if ((page >= pages)); then page=$((pages - 1)); fi
		begin_content
		frame_printf "  %b%s%b  /  Preview                                      04 / 06\n\n" "$color" "$(action_label)" "$C_RESET"
		for ((i = page * size; i < (page + 1) * size && i < ${#lines[@]}; i++)); do
			frame_printf '%s\n' "${lines[i]}"
		done
		center_content
		help="[←] Edit  [C] $toggle  [Enter/→] Continue  [Q] Quit"
		if ((pages > 1)); then help="[↑/↓] $((page + 1))/$pages  $help"; fi
		frame_printf "\n"
		print_centered_help "$help"
		show_frame
		read_key || continue
		case $key in
		$'\x1b[A'|k) if ((page > 0)); then page=$((page - 1)); fi ;;
		$'\x1b[B'|j) if ((page + 1 < pages)); then page=$((page + 1)); fi ;;
		c|C) commands=$((1 - commands)); page=0 ;;
		$'\x1b[D') STEP=3; return ;;
		""|$'\x1b[C') STEP=5; return ;;
		q|Q) MENU_QUIT=1; return ;;
		esac
	done
}

confirm_screen() {
	local idx=0
	local options=("Confirm and run" "Back to edit" "Quit")
	local key

	MENU_BACK=0
	MENU_QUIT=0

	while true; do
		begin_frame
		print_banner
		print_frame_header "$(action_label) 5/6" "Confirm" 5

		if [[ "${ACTION}" == "uninstall" ]]; then
			frame_printf "  %bWarning:%b Uninstall removes managed links and restores available backups.\n\n" "${C_WARN}" "${C_RESET}"
		else
			frame_printf "  Installer backs up existing files into %bbackups/%b when needed.\n\n" "${C_ACCENT}" "${C_RESET}"
		fi

		print_choices "$idx" "${options[@]}"
		center_content
		print_frame_footer "[←/→] Move  [↑/↓] Navigate  [Enter] Confirm  [Q] Quit"
		show_frame
		read_key || continue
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

RUN_LOG_WIDTH=76

draw_run_screen() {
	local done_count=$1
	local total_count=$2
	local success_count=$3
	local fail_count=$4
	local current_cmd=${5:-} line
	local width reserve=0

	begin_frame
	RUN_HEADER=""
	if [[ ( -n $current_cmd || -n ${RUN_LOG:-} ) && -t 1 && -t 2 && ${TERM:-} != dumb ]] && command -v python3 >/dev/null 2>&1; then
		# The terminal renderer owns the active screen, including resize redraws.
		frame_printf "%b%s 6/6 · %s%b\n" "$C_TITLE" "$(action_label)" "${6:-Running}" "$C_RESET"
		render_progress "$done_count" "$total_count"
		frame_printf "%bCommand summary:%b success=%d failed=%d\n" "$C_ACCENT" "$C_RESET" "$success_count" "$fail_count"
		if [[ -n $current_cmd ]]; then
			frame_printf "%bCurrent [%d/%d]%b" "$C_TITLE" "$((done_count + 1))" "$total_count" "$C_RESET"
		elif ((fail_count)); then
			frame_printf "%bFinished with errors.%b" "$C_ERROR" "$C_RESET"
		else
			frame_printf "%bDone.%b All commands succeeded." "$C_OK" "$C_RESET"
		fi
		RUN_HEADER=$FRAME
		return 0
	fi
	if ((FRAME_ROWS >= 34)); then print_banner; fi
	print_frame_header "$(action_label) 6/6" "${6:-Running}" 6
	render_progress "$done_count" "$total_count"
	frame_printf "\n  %bCommand summary:%b success=%d failed=%d\n" "$C_ACCENT" "$C_RESET" "$success_count" "$fail_count"
	width=$((FRAME_COLS > 4 ? FRAME_COLS - 4 : 1))
	if ((width > RUN_LOG_WIDTH)); then width=$RUN_LOG_WIDTH; fi
	if [[ -n $current_cmd ]]; then
		frame_printf "\n  %bCurrent [%d/%d]%b\n" "$C_TITLE" "$((done_count + 1))" "$total_count" "$C_RESET"
		while IFS= read -r line; do
			frame_printf "  %s\n" "$line"
		done < <(printf '%s\n' "$current_cmd" | fold -w "$width")
		local rule
		printf -v rule '%*s' "$width" ''
		frame_printf "  %b%s%b\n" "$C_DIM" "${rule// /─}" "$C_RESET"
		reserve=4
	elif ((fail_count)); then
		frame_printf "  %bFinished with errors.%b\n" "$C_ERROR" "$C_RESET"
		# Keep redirected diagnostics on stderr in their original format.
		if [[ -t 2 ]]; then
			while IFS= read -r line; do
				frame_printf "  %s\n" "$line"
			done < <(show_failures 2>&1 | fold -w "$width")
		fi
	else
		frame_printf "  %bDone.%b All commands succeeded.\n" "$C_OK" "$C_RESET"
	fi
	center_content
	if [[ -z $current_cmd ]]; then
		frame_printf "\n"
		print_centered_help "Press Enter to finish..."
	fi
	show_frame "$reserve"
}

# shellcheck source=scripts/lib/failures.sh
source "${script_dir}/scripts/lib/failures.sh"

execute_command() {
	local -a args
	read -r -a args <<< "$1"
	if [[ -n ${RUN_HEADER:-} ]]; then
		args=(python3 "$script_dir/scripts/lib/run_output.py" "$RUN_LOG_WIDTH" "$RUN_HEADER" "${RUN_LOG:-}" "${args[@]}")
	fi
	(cd "${script_dir}" && "${args[@]}")
}

run_commands() {
	unset LICHT_FAILURES
	start_report
	RUN_LOG=""
	trap 'rm -f "$LICHT_FAILURES"; if [[ -n $RUN_LOG ]]; then rm -f "$RUN_LOG" "$RUN_LOG.scroll"; fi' EXIT
	if [[ -t 0 && -t 1 && -t 2 && ${TERM:-} != dumb ]] && command -v python3 >/dev/null 2>&1; then
		RUN_LOG=$(mktemp "${TMPDIR:-/tmp}/licht-run.XXXXXXXX") || RUN_LOG=""
	fi
	local i
	local success_count=0
	local fail_count=0
	local done_count=0

	for ((i = 0; i < ${#COMMANDS[@]}; i++)); do
		draw_run_screen "${done_count}" "${#COMMANDS[@]}" "${success_count}" "${fail_count}" "${COMMANDS[i]}"
		if [[ -n $RUN_LOG ]]; then
			printf '[%d/%d] %s\n' "$((i + 1))" "${#COMMANDS[@]}" "${COMMANDS[i]}" >>"$RUN_LOG"
		fi
		if run_component "${COMMANDS[i]}" execute_command "${COMMANDS[i]}"; then
			success_count=$((success_count + 1))
			done_count=$((done_count + 1))
			[[ -z $RUN_LOG ]] || printf '\nOK\n\n' >>"$RUN_LOG"
			[[ -n $RUN_HEADER ]] || printf "%s  %bOK%b\n\n" "$CONTENT_MARGIN" "${C_OK}" "${C_RESET}"
		else
			fail_count=$((fail_count + 1))
			done_count=$((done_count + 1))
			[[ -z $RUN_LOG ]] || printf '\nFAILED\n\n' >>"$RUN_LOG"
			[[ -n $RUN_HEADER ]] || printf "%s  %bFAILED%b\n\n" "$CONTENT_MARGIN" "${C_ERROR}" "${C_RESET}"
			if [[ "$ACTION" != install ]]; then break; fi
		fi
	done

	if [[ -n $RUN_LOG ]]; then
		if ((fail_count)); then show_failures 2>>"$RUN_LOG"; fi
		draw_run_screen "$done_count" "${#COMMANDS[@]}" "$success_count" "$fail_count" "" "Finished"
		python3 "$script_dir/scripts/lib/run_output.py" "$RUN_LOG_WIDTH" "$RUN_HEADER" "$RUN_LOG" || return $?
		((fail_count == 0))
		return $?
	fi
	local key
	while true; do
		draw_run_screen "$done_count" "${#COMMANDS[@]}" "$success_count" "$fail_count" "" "Finished"
		read_key finish && break
	done
	if ((fail_count)) && [[ ! -t 2 ]]; then show_failures; fi
	((fail_count == 0))
}

main_loop() {
	if [[ $OSTYPE == darwin* && -t 0 && -t 1 ]] && command -v im-select >/dev/null 2>&1; then
		im-select com.apple.keylayout.ABC >/dev/null 2>&1 || im-select com.apple.keylayout.US >/dev/null 2>&1 || :
	fi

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
			if [[ $MENU_QUIT == 1 ]]; then return 0; fi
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
