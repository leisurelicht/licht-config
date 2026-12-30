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

Interactive TUI launcher for install, uninstall and configuration updates.
Update: fast-forward the current branch and sync enabled configurations.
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
	echo "Use scripts/install.sh, scripts/uninstall.sh or scripts/update.sh in non-interactive mode." >&2
	exit 1
fi

C_RESET='\033[0m'
C_RULE='\033[38;5;239m'
C_FOCUS=$'\033[1;38;5;159;48;5;23m'
C_KEY='\033[1;38;5;117m'
C_TITLE='\033[1;38;5;80m'
C_ACCENT='\033[38;5;80m'
C_WARN='\033[1;38;5;221m'
C_ERROR='\033[1;38;5;203m'
C_DIM='\033[38;5;246m'
C_OK='\033[38;5;84m'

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
ALT_SCREEN=0

restore_screen() {
	if ((ALT_SCREEN)); then
		printf '\033[0m\033[?1049l'
		ALT_SCREEN=0
	fi
}

action_label() {
	if [[ "${ACTION}" == "uninstall" ]]; then
		printf '%s' "Uninstall"
	elif [[ $ACTION == update ]]; then
		printf '%s' "Update"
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

# Keep the content stable as selections and their counters change.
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
	HEADER_ROWS=0
	FOOTER_ROWS=0
	if ((FRAME_COLS < FRAME_WIDTH)); then FRAME_WIDTH=$FRAME_COLS; fi
	BODY_WIDTH=$((FRAME_WIDTH - 4))
	if ((BODY_WIDTH < 1)); then BODY_WIDTH=1; fi
	GRID_COLS=3
	if ((BODY_WIDTH < 76)); then GRID_COLS=2; fi
	if ((BODY_WIDTH < 52)); then GRID_COLS=1; fi
	printf -v FRAME_MARGIN '%*s' "$(((FRAME_COLS - FRAME_WIDTH) / 2))" ''
}

frame_printf() {
	local part
	printf -v part "$@"
	FRAME+=$part
}

# A page has its own centered content column inside the shared navigation.
begin_content() {
	FRAME_PREFIX=$FRAME
	FRAME=""
	printf -v BODY_INDENT '%*s' "$(((FRAME_WIDTH - BODY_WIDTH - 4) / 2))" ''
	CONTENT_MARGIN="$FRAME_MARGIN$BODY_INDENT"
}

center_content() {
	local line body=$FRAME
	FRAME=$FRAME_PREFIX
	while IFS= read -r line; do
		FRAME+="$BODY_INDENT$line"$'\n'
	done <<< "${body%$'\n'}"
}

mark_header() {
	local header=$FRAME_PREFIX$FRAME
	header=${header//[!$'\n']/}
	HEADER_ROWS=${#header}
}

# Split long shortcut strips between actions, never inside a key label.
print_centered_help() {
	local text=$1 pad key left="" limit=$FRAME_WIDTH
	if ((${#text} > FRAME_WIDTH && ${#text} < 2 * FRAME_WIDTH)); then
		limit=$((${#text} / 2 + 7))
		if ((limit > FRAME_WIDTH)); then limit=$FRAME_WIDTH; fi
	fi
	while ((${#text} > limit)) && [[ $text == *"  ["* ]]; do
		left="  [${text##*  \[}$left"
		text=${text%  \[*}
		text=${text% }
	done
	pad=$(((FRAME_WIDTH - ${#text}) / 2))
	if ((pad < 0)); then pad=0; fi
	frame_printf "%*s%b" "$pad" "" "$C_DIM"
	while [[ $text == *'['*']'* ]]; do
		frame_printf "%s" "${text%%\[*}"
		text=${text#*\[}
		key=${text%%\]*}
		frame_printf "%b[%s]%b%b" "$C_KEY" "$key" "$C_RESET" "$C_DIM"
		text=${text#*\]}
	done
	frame_printf "%s%b\n" "$text" "$C_RESET"
	FOOTER_ROWS=$((FOOTER_ROWS + 1))
	if [[ -n $left ]]; then print_centered_help "${left#  }"; fi
}

# On small screens, scroll the list around the focused row and pin the
# heading and shortcuts. Never let the last newline scroll the screen.
show_frame() {
	local top reserve=${1:-0} line block="" height=0 focus=0 i
	local lines=() first=$HEADER_ROWS end count
	while IFS= read -r line; do
		if [[ $line == *"$C_FOCUS"* ]]; then focus=$height; fi
		lines+=("$line")
		height=$((height + 1))
	done <<< "${FRAME%$'\n'}"
	end=$((height - FOOTER_ROWS))
	count=$((FRAME_ROWS - HEADER_ROWS - FOOTER_ROWS))
	if ((height > FRAME_ROWS && count > 0 && STEP == 3)); then
		first=$((focus - count / 2))
		if ((first < HEADER_ROWS)); then first=$HEADER_ROWS; fi
		if ((first > end - count)); then first=$((end - count)); fi
		if ((first > HEADER_ROWS)); then
			printf -v line ' %b↑%b' "$C_KEY" "$C_RESET"
			lines[first]="$line${lines[first]#  }"
		fi
		if ((first + count < end)); then
			local last=$((first + count - 1))
			printf -v line ' %b↓%b' "$C_KEY" "$C_RESET"
			lines[last]="$line${lines[last]#  }"
		fi
		height=$FRAME_ROWS
	else
		count=$height
	fi
	for i in "${!lines[@]}"; do
		if ((i >= HEADER_ROWS && i < end && (i < first || i >= first + count))); then continue; fi
		block+="$FRAME_MARGIN${lines[i]}"$'\n'
	done
	top=$(((FRAME_ROWS - height - reserve) / 2))
	if ((top < 0)); then top=0; fi
	if ((height >= FRAME_ROWS && !reserve)); then block=${block%$'\n'}; fi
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
	local line i=0 colors=(159 122 80 74 69)
	if ((STEP == 1 && FRAME_ROWS >= 22 && FRAME_WIDTH >= 58)); then
		while IFS= read -r line; do
			frame_printf "%*s\033[38;5;%dm%s%b\n" "$(((FRAME_WIDTH - 53) / 2))" "" "${colors[i]}" "$line" "$C_RESET"
			i=$((i + 1))
		done <<'BANNER'
█     ███  ████ █   █ █████    ████  ███  █   █ █████
█      █  █     █   █   █     █     █   █ ██  █ █
█      █  █     █████   █     █     █   █ █ █ █ ████
█      █  █     █   █   █     █     █   █ █  ██ █
█████ ███  ████ █   █   █      ████  ███  █   █ █
BANNER
		frame_printf "\n%*s%b%s%b\n\n" "$(((FRAME_WIDTH - ${#OS_DISPLAY}) / 2))" "" "$C_DIM" "$OS_DISPLAY" "$C_RESET"
	elif ((FRAME_ROWS >= 18 && FRAME_WIDTH >= 54)); then
		frame_printf "  %b◆ LICHT CONF%b%*s%b%s%b\n\n" "$C_TITLE" "$C_RESET" "$((FRAME_WIDTH - 16 - ${#OS_DISPLAY}))" "" "$C_DIM" "$OS_DISPLAY" "$C_RESET"
	fi
}

print_workflow() {
	local current=$1 i color marker
	local labels=(Action Scope Components Preview Confirm Run)
	if [[ $ACTION == update ]]; then labels=(Action Source Inventory Preview Confirm Run); fi
	frame_printf "%*s" "$(((FRAME_WIDTH - 72) / 2))" ""
	for ((i=1; i<=6; i++)); do
		if ((i > 1)); then frame_printf "%b──%b" "$C_RULE" "$C_RESET"; fi
		marker=$i
		color=$C_DIM
		if ((i < current)); then
			marker="✓"
			color=$C_OK
		elif ((i == current)); then
			color=$C_TITLE
		fi
		frame_printf "%b %s %s %b" "$color" "$marker" "${labels[i-1]}" "$C_RESET"
	done
	frame_printf "\n\n"
}

render_progress() {
	local done=$1
	local total=$2
	local width=34
	if ((FRAME_WIDTH < 52)); then width=18; fi
	local filled=0
	local empty=0
	local percent=0
	local bar_filled bar_empty

	if [[ ${total} -gt 0 ]]; then
		filled=$((done * width / total))
		percent=$((done * 100 / total))
	fi
	empty=$((width - filled))
	printf -v bar_filled '%*s' "$filled" ''
	printf -v bar_empty '%*s' "$empty" ''
	frame_printf "  %b%s%b%s%b  %b%3d%%%b  (%d/%d)\n" "$C_OK" "${bar_filled// /━}" "$C_RULE" "${bar_empty// /─}" "$C_RESET" "$C_KEY" "$percent" "$C_RESET" "$done" "$total"
}

print_frame_header() {
	local title=${1% */6} subtitle=$2 current=$3 color=$C_TITLE
	local width=54 step="" rule compact=0
	case $subtitle in
	Apps) width=76; if ((FRAME_ROWS < 28)); then compact=1; fi ;;
	Environment) width=62 ;;
	Preview) width=68; if ((FRAME_ROWS < 26)); then compact=1; fi ;;
	Confirm) width=54 ;;
	Running|Finished) width=76 ;;
	esac
	if ((BODY_WIDTH > width)); then BODY_WIDTH=$width; fi
	if [[ $ACTION == uninstall && $current != 1 ]]; then color=$C_WARN; fi
	if ((FRAME_WIDTH >= 72 && FRAME_ROWS >= 18 && !compact)); then
		print_workflow "$current"
	elif ((BODY_WIDTH >= 36)); then
		printf -v step '  %02d / 06' "$current"
	fi
	begin_content
	frame_printf "  %b%s%b  %b/%b  %b%s%b" "$color" "$title" "$C_RESET" "$C_RULE" "$C_RESET" "$C_KEY" "$subtitle" "$C_RESET"
	width=$((BODY_WIDTH - ${#title} - ${#subtitle} - 7 - ${#step}))
	if ((width > 0)); then
		printf -v rule '%*s' "$width" ""
		frame_printf "  %b%s%b%s%b" "$C_RULE" "${rule// /─}" "$C_DIM" "$step" "$C_RESET"
	fi
	frame_printf "\n"
	if ((!compact && FRAME_ROWS >= 14)); then frame_printf "\n"; fi
}

print_frame_footer() {
	local rule
	printf -v rule '%*s' "$((FRAME_WIDTH - 4))" ""
	frame_printf "  %b%s%b\n" "$C_RULE" "${rule// /─}" "$C_RESET"
	FOOTER_ROWS=1
	print_centered_help "$1"
}

print_choices() {
	local selected=$1 option i=0 hint style pointer
	local hints=()
	case $STEP in
	1) hints=("Set up apps and configurations" "Remove selected items" "Sync enabled configurations" "Close the launcher") ;;
	2) hints=("Apps and environment" "Choose software packages" "Choose configuration files") ;;
	5) hints=("Run ${#COMMANDS[@]} commands" "Review your selections" "Exit without changes")
		if ((${#COMMANDS[@]} == 1)); then hints[0]="Run 1 command"; fi ;;
	esac
	shift
	for option in "$@"; do
		hint=${hints[i]:-}
		if ((BODY_WIDTH < 52)); then hint=""; fi
		style="" pointer=" "
		if ((i == selected)); then style=$C_FOCUS pointer="›"; fi
		frame_printf "  %b%s %-18s%b  %b%s%b\n" "$style" "$pointer" "$option" "$C_RESET" "$C_DIM" "$hint" "$C_RESET"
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
		print_frame_header "$title" "$subtitle" "$step_no"

		print_choices "$idx" "${options[@]}"
		center_content
		frame_printf "\n"
		if ((step_no == 1)); then
			print_frame_footer "[↑/↓] Move  [Enter] Select  [Q] Quit"
		else
			print_frame_footer "[←] Back  [↑/↓] Move  [Enter] Select  [Q] Quit"
		fi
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
	elif [[ $external_items == *",$kind:$name,"* ]]; then
		package_mark='◐' package_color=$C_DIM
	else
		package_mark='○' package_color=$C_DIM
	fi
}

# Snapshot external installs once for the grid and Preview.
collect_external_packages() {
	local item kind name package_mark package_color
	external_items=,
	for item in "$@"; do
		kind=${item%%:*}
		name=${item#*:}
		name=${name%%:*}
		package_status "$kind" "$name"
		if [[ $package_mark == '○' ]] && external_package_path "$kind" "$name" >/dev/null; then
			external_items+="$kind:$name,"
		fi
	done
}

# Stable indices keep each module's choices independent, including shared RTK.
collect_packages() {
	local module=$1 offset=$2
	shift 2
	local item kind name id target reason
	grid_ids=()
	module_picks[module]=""
	module_packages[module]=""
	module_trust[module]=""
	module_count[module]=0
	module_total[module]=0
	trust_count=0
	formula_count=0
	for item in "$@"; do
		id=$offset
		offset=$((offset + 1))
		kind=${item%%:*}
		if [[ $module == 0 && $BASE_MODE != all && $BASE_MODE != "$kind" ]]; then continue; fi
		name=${item#*:}
		name=${name%%:*}
		package_status "$kind" "$name"
		reason=""
		if [[ $ACTION == uninstall ]]; then
			if [[ $package_mark == '◐' ]]; then
				reason=External
			elif [[ $package_mark != '●' ]]; then
				continue
			elif is_protected_brew_item "$kind" "$name"; then
				reason=Protected
			fi
		elif [[ $package_mark == '●' && $item == *:*:* ]]; then
			target=${item%%:::*}
			target=${target#*:*:}/$name
			if [[ $untrusted_items == '?' ]] && managed_brew_target "$kind" "$target"; then
				package_mark='?' package_color=$C_WARN
			elif brew_item_needs_trust "$kind" "$target"; then
				trust_count=$((trust_count + 1))
				package_mark='!' package_color=$C_WARN
			fi
		fi
		grid_reason[id]=$reason
		if [[ -z $reason ]]; then module_total[module]=$((module_total[module] + 1)); fi
		if [[ -n $reason || $package_mark == '?' ]]; then
			PACKAGE_DISABLED[id]=1
		elif [[ -z ${PACKAGE_DISABLED[id]:-} ]]; then
			PACKAGE_DISABLED[id]=1
			if [[ $package_mark == '○' || $package_mark == '!' ]]; then PACKAGE_DISABLED[id]=0; fi
		fi
		grid_ids+=("$id")
		grid_names[id]=$name
		grid_marks[id]=$package_mark
		grid_colors[id]=$package_color
		if [[ $module == 0 && $kind == formula ]]; then formula_count=$((formula_count + 1)); fi
		if [[ ${PACKAGE_DISABLED[id]} == 0 ]]; then
			module_picks[module]+="${module_picks[module]:+,}$kind:$name"
			if [[ $package_mark == '!' ]]; then
				module_trust[module]+="${module_trust[module]:+,}$kind:$target"
			else
				module_packages[module]+="${module_packages[module]:+,}$kind:$name"
			fi
			module_count[module]=$((module_count[module] + 1))
		fi
	done
	if ((idx == module)); then
		edit_ids=()
		if ((${#grid_ids[@]})); then edit_ids=("${grid_ids[@]}"); fi
		edit_formula_count=$formula_count
	fi
}

# Center each legend line by its visible labels, ignoring color codes.
print_status_legend() {
	local line="" width=0
	while (($#)); do
		if ((width && width + 3 + ${#2} > BODY_WIDTH)); then
			frame_printf "%*s%b\n" "$(((FRAME_COLS - width) / 2 - ${#CONTENT_MARGIN}))" "" "$line"
			line="" width=0
		fi
		if ((width)); then line+="   "; width=$((width + 3)); fi
		line+="$1$2$C_RESET"
		width=$((width + ${#2}))
		shift 2
	done
	frame_printf "%*s%b\n" "$(((FRAME_COLS - width) / 2 - ${#CONTENT_MARGIN}))" "" "$line"
}

print_package_legend() {
	if [[ $ACTION == install ]]; then
		local legend=("$C_OK" "● Installed" "$C_DIM" "○ Missing" "$C_WARN" "! Trust only" "$C_WARN" "? Unknown")
		if [[ $external_items != , ]]; then legend+=("$C_DIM" "◐ External"); fi
		print_status_legend "${legend[@]}"
	elif [[ $installed_formula == '?' || $installed_cask == '?' ]]; then
		print_status_legend "$C_WARN" "Only confirmed installs are shown."
	else
		print_status_legend "$C_OK" "● Installed" "$C_DIM" "[-] Read-only"
	fi
}

# Section lines end at the same edge regardless of label length.
section_heading() {
	local label=$1 inset=${2:-0} width rule
	width=$((BODY_WIDTH - inset - ${#label} - 4))
	if ((width < 0)); then width=0; fi
	printf -v rule '%*s' "$width" ""
	printf "%*s%b── %s %b%s%b\n" "$((2 + inset))" "" "$C_ACCENT" "$label" "$C_RULE" "${rule// /─}" "$C_RESET"
}

print_package_grid() {
	local module=$1
	local i id name mark color mode col=0 box field_width style
	local cell=$(((BODY_WIDTH - 4) / GRID_COLS))
	if ((module == 0)); then
		local modes=("$C_KEY" "[B]")
		for mode in all formula cask; do
			if [[ $mode == "$BASE_MODE" ]]; then
				modes+=("$C_TITLE" "[$mode]")
			else
				modes+=("$C_DIM" "$mode")
			fi
		done
		print_status_legend "${modes[@]}"
	fi
	if ((${#grid_ids[@]} == 0)); then
		frame_printf "      %bNo packages to show.%b\n" "$C_DIM" "$C_RESET"
		return
	fi
	for i in "${!grid_ids[@]}"; do
		if ((module == 0 && (i == 0 || i == formula_count))); then
			if ((col)); then frame_printf '\n'; fi
			col=0
			if ((i < formula_count)); then
				frame_printf "%s\n" "$(section_heading Formula 4)"
			else
				frame_printf "%s\n" "$(section_heading Cask 4)"
			fi
		fi
		id=${grid_ids[i]}
		name=${grid_names[id]}
		mark=${grid_marks[id]}
		if [[ $ACTION == install && $mark == '◐' ]]; then
			name+=" (External)"
		elif [[ $ACTION == install && $module != 0 && $name == rtk ]]; then
			name+=" (shared)"
		fi
		color=${grid_colors[id]}
		if ((col == 0)); then frame_printf '      '; fi
		box='[✓]' style=$C_ACCENT
		if [[ ${PACKAGE_DISABLED[id]:-0} == 1 ]]; then box='[ ]' style=$C_DIM; fi
		if [[ -n ${grid_reason[id]} ]]; then
			box='[-]' mark=' ' color=$C_DIM
			name+=" (${grid_reason[id]})"
		fi
		field_width=$((cell - 6))
		if ((col == GRID_COLS - 1)); then field_width=0; fi
		if ((idx == module && cursor == i)); then
			frame_printf "%b%s %s %-*s%b" "$C_FOCUS" "$box" "$mark" "$field_width" "$name" "$C_RESET"
		else
			frame_printf "%b%s%b %b%s%b %-*s" "$style" "$box" "$C_RESET" "$color" "$mark" "$C_RESET" "$field_width" "$name"
		fi
		col=$(((col + 1) % GRID_COLS))
		if ((col == 0)); then frame_printf '\n'; fi
	done
	if ((col)); then frame_printf '\n'; fi
}

edit_package_key() {
	local key=$1 id=${edit_ids[cursor]} total=${#edit_ids[@]} disable=0
	# Account for the empty cells at the end of the Formula grid.
	local gap=$(((GRID_COLS - edit_formula_count % GRID_COLS) % GRID_COLS)) cell=$cursor
	if ((cursor >= edit_formula_count)); then cell=$((cell + gap)); fi
	case "$key" in
	$'\x1b[D'|h) cursor=$(((cursor + total - 1) % total)) ;;
	$'\x1b[C'|l) cursor=$(((cursor + 1) % total)) ;;
	$'\x1b[A'|k|$'\x1b[B'|j)
		if [[ $key == k || $key == $'\x1b[A' ]]; then
			((cell >= GRID_COLS)) || return 0
			cell=$((cell - GRID_COLS))
		else
			(((cell / GRID_COLS + 1) * GRID_COLS < total + gap)) || return 0
			cell=$((cell + GRID_COLS))
		fi
		cursor=$cell
		if ((cell >= edit_formula_count + gap)); then
			cursor=$((cell - gap))
		elif ((cell >= edit_formula_count)); then
			cursor=$((edit_formula_count - 1))
		fi
		if ((cursor >= total)); then cursor=$((total - 1)); fi
		;;
	" ")
		if [[ -z ${grid_reason[id]} && ${grid_marks[id]} != '?' ]]; then
			PACKAGE_DISABLED[id]=$((1 - ${PACKAGE_DISABLED[id]:-0}))
		fi
		;;
	a|A)
		disable=1
		for id in "${edit_ids[@]}"; do
			if [[ -z ${grid_reason[id]} && ${grid_marks[id]} != '?' && ${PACKAGE_DISABLED[id]} == 1 ]]; then disable=0; break; fi
		done
		for id in "${edit_ids[@]}"; do
			[[ -z ${grid_reason[id]} && ${grid_marks[id]} != '?' ]] || continue
			PACKAGE_DISABLED[id]=$disable
		done
		;;
	""|p|P) cursor=-1 ;;
	esac
}

print_component_header() {
	if [[ $1 == Environment ]] || ((FRAME_ROWS >= 31)); then print_banner; fi
	print_frame_header "$(action_label)" "$1" 3
}

menu_apps_multi() {
	# shellcheck source=apps/base_lists.sh
	source "${script_dir}/apps/base_lists.sh" || exit 1
	# shellcheck source=apps/claude_lists.sh
	source "${script_dir}/apps/claude_lists.sh" || exit 1
	# shellcheck source=apps/chatgpt_lists.sh
	source "${script_dir}/apps/chatgpt_lists.sh" || exit 1
	# shellcheck source=scripts/lib/agents.sh
	source "$script_dir/scripts/lib/agents.sh" || exit 1
	local idx=0 cursor=-1 help package_mark package_color
	# Keep this snapshot for Preview without another Homebrew query.
	installed_formula=$(brew list --formula -1 2>/dev/null) || installed_formula='?'
	installed_cask=$(brew list --cask -1 2>/dev/null) || installed_cask='?'
	untrusted_items=""
	if [[ $ACTION == install ]]; then
		untrusted_items=$(brew_untrusted_items) || untrusted_items='?'
	fi
	collect_external_packages "${BASE_BREW_ITEMS[@]}" "${CLAUDE_BREW_ITEMS[@]}" "${CHATGPT_BREW_ITEMS[@]}"
	local options=("${APP_LABELS[@]}")
	local short=("CLI tools and apps" "Claude Code and shell" "ChatGPT and Codex CLI")
	local descriptions=("Common CLI tools and applications" "Claude Code and shell integrations" "ChatGPT desktop app and Codex CLI")
	local grid_ids grid_names grid_marks grid_colors grid_reason edit_ids edit_formula_count formula_count
	local key i checked style pointer count desc trust_count

	MENU_BACK=0
	MENU_QUIT=0

	while true; do
		begin_frame
		# Leave room for External and Protected labels.
		if [[ $ACTION == uninstall || $external_items != , ]]; then
			GRID_COLS=1
			if ((BODY_WIDTH >= 76)); then GRID_COLS=2; fi
		fi
		print_component_header Apps
		print_package_legend
		if [[ $untrusted_items == '?' ]]; then
			print_status_legend "$C_WARN" "Trust check failed. Skipping ? items."
		fi
		if ((FRAME_ROWS >= 23)); then frame_printf "\n"; fi
		mark_header
		for ((i = 0; i < ${#options[@]}; i++)); do
			case $i in
			0) collect_packages 0 0 "${BASE_BREW_ITEMS[@]}" ;;
			1) collect_packages 1 "${#BASE_BREW_ITEMS[@]}" "${CLAUDE_BREW_ITEMS[@]}" ;;
			2) collect_packages 2 "$((${#BASE_BREW_ITEMS[@]} + ${#CLAUDE_BREW_ITEMS[@]}))" "${CHATGPT_BREW_ITEMS[@]}" ;;
			esac
			checked="[ ]" style="" pointer=" "
			if (( (i == 0 && APP_BASE) || (i == 1 && APP_CLAUDE) || (i == 2 && APP_CHATGPT) )); then
				checked="[✓]" style=$C_TITLE
			fi
			if ((idx == i && cursor == -1)); then style=$C_FOCUS pointer="›"; fi
			if ((i && FRAME_ROWS >= 32)); then frame_printf "\n"; fi
			frame_printf "  %b%s %s %-10s%b" "$style" "$pointer" "$checked" "${options[i]}" "$C_RESET"
			desc=${descriptions[i]}
			if ((BODY_WIDTH < 68)); then desc=${short[i]}; fi
			if ((BODY_WIDTH < 54)); then desc=""; fi
			if ((trust_count)); then
				desc="$trust_count need trust"
				if ((trust_count == 1)); then desc="1 needs trust"; fi
				if ((BODY_WIDTH < 46)); then desc="! $trust_count"; fi
			fi
			if [[ $checked == "[ ]" ]]; then
				frame_printf ' %b%s%b\n' "$C_DIM" "$desc" "$C_RESET"
				continue
			fi
			count="${module_count[i]}/${module_total[i]} selected"
			if ((BODY_WIDTH < 32 || (trust_count && BODY_WIDTH < 36))); then count=${count% selected}; fi
			frame_printf " %b%-*s%b%b%s%b\n" "$C_DIM" "$((BODY_WIDTH - 17 - ${#count}))" "$desc" "$C_RESET" "$C_ACCENT" "$count" "$C_RESET"
			print_package_grid "$i"
		done

		APP_SELECTED=$((APP_BASE * module_count[0] + APP_CLAUDE * module_count[1] + APP_CHATGPT * module_count[2]))
		help="[←] Back  [↑/↓] Move  [Space] Module  [P] Pick  [Enter/→] Next  [Q] Quit"
		if ((cursor >= 0)); then
			help="[Arrows] Move   [Space] Toggle   [A] All/None   [Enter] Done   [Q] Quit"
		elif [[ $SCOPE == apps ]] && ((!APP_SELECTED)); then
			help="[P] Pick packages   [Space] Toggle app   [↑/↓] Move   [Q] Quit"
		fi
		center_content
		print_frame_footer "$help"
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
			if ((${#edit_ids[@]})); then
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
	local idx=0 i row key target managed other total checked label desc help style pointer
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
			print_status_legend "$C_OK" "● Installed" "$C_DIM" "○ Missing" "$C_WARN" "◐ Partial   ◇ Other config"
		else
			print_status_legend "$C_OK" "● Installed" "$C_WARN" "◐ Partial"
		fi
		mark_header
		ENV_SELECTED=0
		for i in "${!ENV_PICKS[@]}"; do ENV_SELECTED=$((ENV_SELECTED + ENV_PICKS[i])); done
		frame_printf "\n  %bConfigurations%b%*s%b%d/%d selected%b\n" "$C_TITLE" "$C_RESET" "$((BODY_WIDTH - 26))" "" "$C_ACCENT" "$ENV_SELECTED" "$total" "$C_RESET"
		if ((!total)); then frame_printf "    %bNo managed configurations found.%b\n" "$C_DIM" "$C_RESET"; fi
		for ((row = 0; row < total; row++)); do
			i=${visible[row]}
			checked="[ ]" style=$C_DIM pointer=" "
			if ((ENV_PICKS[i])); then checked="[✓]" style=$C_ACCENT; fi
			if ((row == idx)); then style=$C_FOCUS pointer="›"; fi
			label=${ENV_LABELS[i]}
			desc="~/${targets[i]}"
			if ((i == 0 && BODY_WIDTH >= 44)); then desc+=" and ~/.p10k.zsh"; fi
			if ((i == 4 && BODY_WIDTH >= 62)); then desc+="  ·  Ghostty app on macOS"; fi
			if ((BODY_WIDTH < 36)); then desc=""; fi
			frame_printf "  %b%s %s%b %b%s%b %-10s %b %s%b\n" "$style" "$pointer" "$checked" "$C_RESET" "${colors[i]}" "${marks[i]}" "$C_RESET" "$label" "$C_DIM" "$desc" "$C_RESET"
		done
		help="[←] Back  [↑/↓] Move  [Space] Toggle  [Enter/→] Next  [Q] Quit"
		if ((!ENV_SELECTED && !APP_SELECTED)); then
			help="[←] Back  [↑/↓] Move  [Space] Toggle  [Q] Quit"
			if ((!total)); then help="[←] Back  [Q] Quit"; fi
		fi
		center_content
		if ((FRAME_ROWS >= 20)); then frame_printf "\n"; fi
		print_frame_footer "$help"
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
		local enabled=("$APP_BASE" "$APP_CLAUDE" "$APP_CHATGPT") names=(base claude chatgpt)
		local modes=("$BASE_MODE" all all) module command item targets
		for module in 0 1 2; do
			((enabled[module] && module_count[module])) || continue
			# A trust-only selection must never fall through to installation or hook setup.
			if [[ -n ${module_trust[module]} ]]; then
				IFS=, read -r -a targets <<< "${module_trust[module]}"
				for item in "${targets[@]}"; do
					COMMANDS+=("brew trust --${item%%:*} ${item#*:}")
				done
			fi
			[[ -n ${module_packages[module]} ]] || continue
			command="$script --apps ${names[module]} ${modes[module]}"
			if [[ $ACTION == uninstall || $module != 0 || -n ${module_trust[module]} || ${module_count[module]} -lt ${module_total[module]} ]]; then
				command+=" ${module_packages[module]}"
			fi
			COMMANDS+=("$command")
		done
	fi

	# Explicit environment commands leave Codex CLI links untouched.
	if [[ "${SCOPE}" == "all" || "${SCOPE}" == "conf" ]]; then
		local i
		for i in "${!ENV_NAMES[@]}"; do
			if ((ENV_PICKS[i])); then COMMANDS+=("$script --conf ${ENV_NAMES[i]}"); fi
		done
	fi
}

preview_cell() {
	local symbol=$1 color=$2 name=$3 field_width
	field_width=$(((BODY_WIDTH - 2) / GRID_COLS - 2))
	if ((col == GRID_COLS - 1)); then field_width=0; fi
	printf "    %b%s%b %-*s" "$color" "$symbol" "$C_RESET" "$field_width" "$name"
	col=$(((col + 1) % GRID_COLS))
	if ((col == 0)); then printf '\n'; fi
}

print_preview_packages() {
	local enabled=("$APP_BASE" "$APP_CLAUDE" "$APP_CHATGPT")
	local module item name kind symbol color package_mark package_color col
	local GRID_COLS=$GRID_COLS
	if [[ $ACTION == install && $external_items != , ]]; then
		GRID_COLS=1
		if ((BODY_WIDTH >= 76)); then GRID_COLS=2; fi
	fi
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
	if ((FRAME_ROWS < 32)); then spacing=""; fi
	printf "  %bPackages selected  %d%b" "$C_ACCENT" "$total" "$C_RESET"
	if ((shared)); then
		if ((BODY_WIDTH < 49)); then printf '\n  '; else printf '    '; fi
		printf "%bShared RTK counted once%b" "$C_DIM" "$C_RESET"
	fi
	printf '\n'
	if [[ $ACTION == install ]]; then
		if ((BODY_WIDTH < 60)); then
			printf "  %b+ Add%b  %b✓ Installed%b\n  %b! Trust only%b  %b? Unknown%b\n" "$C_OK" "$C_RESET" "$C_DIM" "$C_RESET" "$C_WARN" "$C_RESET" "$C_WARN" "$C_RESET"
		else
			printf "  %b+ Install%b   %b✓ Already installed%b   %b! Trust only%b   %b? Unknown%b\n" "$C_OK" "$C_RESET" "$C_DIM" "$C_RESET" "$C_WARN" "$C_RESET" "$C_WARN" "$C_RESET"
		fi
	fi
	for module in 0 1 2; do
		((enabled[module] && module_count[module])) || continue
		IFS=, read -r -a items <<< "${module_picks[module]}"
		printf "%b" "$spacing"
		section_heading "${APP_LABELS[module]}  ·  ${#items[@]}"
		col=0
		for item in "${items[@]}"; do
			kind=${item%%:*}
			name=${item#*:}
			if [[ $ACTION == uninstall ]]; then
				symbol='−' color=$C_ERROR
			elif [[ ,${module_trust[module]}, == *"/$name,"* ]]; then
				symbol='!' color=$C_WARN
			else
				package_status "$kind" "$name"
				case $package_mark in
				●) symbol='✓' color=$C_DIM ;;
				◐) symbol='✓' color=$C_DIM name+=" (External)" ;;
				○) symbol='+' color=$C_OK ;;
				*) symbol='?' color=$C_WARN ;;
				esac
			fi
			if [[ $name == rtk && $shared == 1 ]]; then name+=" (shared)"; fi
			preview_cell "$symbol" "$color" "$name"
		done
		if ((col)); then printf '\n'; fi
	done
}

print_preview_environment() {
	local i col=0 symbol='+' color=$C_OK
	if [[ $ACTION == uninstall ]]; then symbol='−' color=$C_ERROR; fi
	section_heading "Environment  ·  $ENV_SELECTED"
	for i in "${!ENV_LABELS[@]}"; do
		((ENV_PICKS[i])) || continue
		preview_cell "$symbol" "$color" "${ENV_LABELS[i]}"
	done
	if ((col)); then printf '\n'; fi
}

print_preview_summary() {
	if [[ $ACTION == update ]]; then
		local line
		section_heading "Configuration update"
		while IFS= read -r line; do preview_line "$line"; done <<< "$UPDATE_PREVIEW"
		return
	fi
	if [[ $SCOPE != conf ]]; then print_preview_packages; fi
	if ((ENV_SELECTED)); then
		if ((FRAME_ROWS >= 32 && APP_SELECTED)); then printf '\n'; fi
		print_preview_environment
	fi
	local hooks=()
	if [[ $SCOPE != conf ]]; then
		if ((APP_CLAUDE)) && [[ ,${module_packages[1]}, == *,formula:dippy,* ]]; then hooks+=("Dippy · ~/.claude/settings.json"); fi
		if ((APP_CLAUDE)) && [[ ,${module_picks[1]}, == *,formula:rtk,* ]]; then hooks+=("RTK · ~/.claude/settings.json"); fi
		if ((APP_CHATGPT)) && [[ ,${module_picks[2]}, == *,formula:rtk,* ]]; then hooks+=("RTK · ~/.codex/hooks.json"); fi
	fi
	if ((${#hooks[@]})); then
		if ((FRAME_ROWS >= 32)); then printf '\n'; fi
		section_heading "Managed settings"
		printf "    %s\n" "${hooks[@]}"
	fi
}

# Prefer breaks between packages, keeping continuation lines under the command.
preview_line() {
	local line=$1 width=$((BODY_WIDTH - 2)) part
	if ((width < 1)); then width=1; fi
	if [[ ${2:-} == command ]]; then
		printf "  %b$ %b" "$C_ACCENT" "$C_RESET"
	else
		printf "    "
	fi
	while ((${#line} > width)); do
		part=${line:0:width}
		if [[ $part == *,* ]]; then
			part="${part%,*},"
		elif [[ $part == *" "* ]]; then
			part=${part% *}
		fi
		printf '%s\n    ' "$part"
		line=${line:${#part}}
		line=${line# }
	done
	printf '%s\n' "$line"
}

print_preview_commands() {
	local command
	section_heading "Commands  ·  ${#COMMANDS[@]}"
	for command in "${COMMANDS[@]}"; do preview_line "$command" command; done
	if ((ENV_SELECTED)); then
		section_heading "Environment paths"
		if [[ ${ENV_PICKS[0]} -eq 1 ]]; then
			if [[ $ACTION == install ]] || environment_link_matches "$script_dir" .zshrc; then preview_line "configs/zsh/zshrc -> ~/.zshrc"; fi
			if [[ $ACTION == install ]] || environment_link_matches "$script_dir" .p10k.zsh; then preview_line "configs/zsh/p10k.zsh -> ~/.p10k.zsh"; fi
		fi
		if [[ ${ENV_PICKS[1]} -eq 1 ]]; then preview_line "configs/tmux/tmux.conf -> ~/.tmux.conf"; fi
		if [[ ${ENV_PICKS[2]} -eq 1 ]]; then preview_line "configs/vi/vim/vimrc -> ~/.vimrc"; fi
		if [[ ${ENV_PICKS[3]} -eq 1 ]]; then preview_line "configs/vi/nvim -> ~/.config/nvim"; fi
		if [[ ${ENV_PICKS[4]} -eq 1 ]]; then preview_line "configs/ghostty -> ~/.config/ghostty"; fi
	fi
}

# Measure the shortcut strip using the same wrapping as the displayed footer.
preview_capacity() {
	local FRAME="" FOOTER_ROWS=0
	print_frame_footer "$1"
	size=$((FRAME_ROWS - HEADER_ROWS - FOOTER_ROWS))
	if ((size < 1)); then size=1; fi
}

print_preview() {
	local lines=() line body key help page=0 pages size i commands=0 toggle
	local starts end
	while true; do
		begin_frame
		print_frame_header "$(action_label)" Preview 4
		if ((commands)); then
			toggle=Summary
			body=$(print_preview_commands)
		else
			toggle=Commands
			body=$(print_preview_summary)
		fi
		lines=()
		while IFS= read -r line; do lines+=("$line"); done <<< "$body"
		mark_header
		help="[←] Edit  [C] $toggle  [Enter/→] Continue  [Q] Quit"
		if [[ $ACTION == update ]]; then
			help="[←] Back  [C] $toggle  [Enter/→] Continue  [Q] Quit"
			if ((UPDATE_BLOCKED)); then help="[←] Back  [Q] Quit"; fi
		fi
		preview_capacity "$help"
		if ((${#lines[@]} > size)); then preview_capacity "[↑/↓] 1/2  $help"; fi
		# Keep group headings with their first item.
		starts=(0)
		i=0
		while ((i + size < ${#lines[@]})); do
			end=$((i + size))
			if ((size > 1)) && [[ ${lines[end-1]} == *"── "* ]]; then end=$((end - 1)); fi
			i=$end
			starts+=("$i")
		done
		pages=${#starts[@]}
		starts+=("${#lines[@]}")
		if ((page >= pages)); then page=$((pages - 1)); fi
		for ((i = starts[page]; i < starts[page+1]; i++)); do
			frame_printf '%s\n' "${lines[i]}"
		done
		center_content
		if ((pages > 1)); then help="[↑/↓] $((page + 1))/$pages  $help"; fi
		print_frame_footer "$help"
		show_frame
		read_key || continue
		if [[ $ACTION == update && $UPDATE_BLOCKED == 1 ]]; then
			case $key in c|C|""|$'\x1b[C') continue ;; esac
		fi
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
	if [[ $ACTION == update ]]; then options[1]="Back to preview"; fi
	local key

	MENU_BACK=0
	MENU_QUIT=0

	while true; do
		begin_frame
		print_banner
		print_frame_header "$(action_label) 5/6" "Confirm" 5

		if [[ $ACTION == update ]]; then
			frame_printf "  %bFast-forward and sync enabled configs%b\n" "$C_TITLE" "$C_RESET"
			frame_printf "  %bNo software or plugin upgrades.%b\n\n" "$C_DIM" "$C_RESET"
		elif [[ $ACTION == uninstall ]]; then
			frame_printf "  %bRemove selected items%b\n" "$C_WARN" "$C_RESET"
			frame_printf "  %bManaged links will be removed.%b\n" "$C_DIM" "$C_RESET"
			frame_printf "  %bAvailable backups will be restored.%b\n\n" "$C_DIM" "$C_RESET"
		else
			frame_printf "  %bReady to install%b\n" "$C_TITLE" "$C_RESET"
			if ((BODY_WIDTH >= 50)); then
				frame_printf "  %bExisting files are backed up in %bbackups/%b%b as needed.%b\n\n" "$C_DIM" "$C_KEY" "$C_RESET" "$C_DIM" "$C_RESET"
			else
				frame_printf "  %bBackup folder  %bbackups/%b\n\n" "$C_DIM" "$C_KEY" "$C_RESET"
			fi
		fi
		print_choices "$idx" "${options[@]}"
		center_content
		frame_printf "\n"
		print_frame_footer "[←] Back  [↑/↓] Move  [Enter] Confirm  [Q] Quit"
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
		local run_color=$C_TITLE
		if [[ $ACTION == uninstall ]]; then run_color=$C_WARN; fi
		frame_printf "%b%s 6/6 · %s%b\n" "$run_color" "$(action_label)" "${6:-Running}" "$C_RESET"
		render_progress "$done_count" "$total_count"
		local summary_color=$C_OK
		if ((fail_count)); then summary_color=$C_ERROR; fi
		frame_printf "%bCommand summary:%b %bsuccess=%d failed=%d%b\n" "$C_DIM" "$C_RESET" "$summary_color" "$success_count" "$fail_count" "$C_RESET"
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
	trap 'restore_screen; rm -f "$LICHT_FAILURES"; if [[ -n $RUN_LOG ]]; then rm -f "$RUN_LOG" "$RUN_LOG.scroll"; fi' EXIT
	if [[ -t 0 && -t 1 && -t 2 && ${TERM:-} != dumb ]] && command -v python3 >/dev/null 2>&1; then
		RUN_LOG=$(mktemp "${TMPDIR:-/tmp}/licht-run.XXXXXXXX") || RUN_LOG=""
	fi
	local i started status
	local success_count=0
	local fail_count=0
	local done_count=0

	for ((i = 0; i < ${#COMMANDS[@]}; i++)); do
		draw_run_screen "${done_count}" "${#COMMANDS[@]}" "${success_count}" "${fail_count}" "${COMMANDS[i]}"
		if [[ -n $RUN_LOG ]]; then
			printf '[%d/%d] %s\n' "$((i + 1))" "${#COMMANDS[@]}" "${COMMANDS[i]}" >>"$RUN_LOG"
		fi
		started=$SECONDS
		if run_component "${COMMANDS[i]}" execute_command "${COMMANDS[i]}"; then
			success_count=$((success_count + 1))
			done_count=$((done_count + 1))
			[[ -z $RUN_LOG ]] || printf '✓ OK  ·  %ds\n\n' "$((SECONDS - started))" >>"$RUN_LOG"
			[[ -n $RUN_HEADER ]] || printf "%s  %bOK%b\n\n" "$CONTENT_MARGIN" "${C_OK}" "${C_RESET}"
		else
			status=$?
			fail_count=$((fail_count + 1))
			done_count=$((done_count + 1))
			[[ -z $RUN_LOG ]] || printf '✗ FAILED  ·  exit %d  ·  %ds\n\n' "$status" "$((SECONDS - started))" >>"$RUN_LOG"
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
	# Keep the caller's screen and scrollback intact across all menu redraws.
	if [[ -t 0 && -t 1 && ${TERM:-} != dumb ]]; then
		trap restore_screen EXIT
		ALT_SCREEN=1
		printf '\033[?1049h'
	fi
	if [[ $OSTYPE == darwin* && -t 0 && -t 1 ]] && command -v im-select >/dev/null 2>&1; then
		im-select com.apple.keylayout.ABC >/dev/null 2>&1 || im-select com.apple.keylayout.US >/dev/null 2>&1 || :
	fi

	while true; do
		case ${STEP} in
		1)
			ACTION=""
			menu_single "Welcome" "Choose Action" 1 "Install" "Uninstall" "Update" "Exit"
			if [[ ${MENU_QUIT} -eq 1 ]]; then return 0; fi
			if [[ ${MENU_RESULT} -eq 0 ]]; then
				ACTION="install"
			elif [[ ${MENU_RESULT} -eq 1 ]]; then
				ACTION="uninstall"
			elif [[ $MENU_RESULT == 2 ]]; then
				ACTION=update
				reset_components
				COMMANDS=("./scripts/update.sh")
				UPDATE_BLOCKED=0
				UPDATE_PREVIEW=$("$script_dir/scripts/update.sh" --dry-run 2>&1) || UPDATE_BLOCKED=1
				STEP=4
				continue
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
			if [[ $ACTION == update && $STEP == 3 ]]; then STEP=1; fi
			if [[ $MENU_QUIT == 1 ]]; then return 0; fi
			;;
		5)
			confirm_screen
			if [[ ${MENU_QUIT} -eq 1 ]]; then return 0; fi
			if [[ ${MENU_BACK} -eq 1 ]]; then STEP=4; continue; fi
			case ${MENU_RESULT} in
			0) STEP=6 ;;
			1) if [[ $ACTION == update ]]; then STEP=4; else STEP=3; fi ;;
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
# Parse the exit with the call so Bash never reads a changed file after the menu.
main_loop; exit "$?"
