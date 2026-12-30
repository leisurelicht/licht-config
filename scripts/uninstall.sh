#!/usr/bin/env bash

script_dir=$(
	cd "$(dirname "${0}")" || exit
	pwd
)
# shellcheck source=lib/log.sh
source "${script_dir}/lib/log.sh"
# shellcheck source=lib/environment.sh
source "$script_dir/lib/environment.sh" || exit 1
# shellcheck source=lib/agents.sh
source "${script_dir}/lib/agents.sh"

repo_root=$(
	cd "${script_dir}/.." || exit
	pwd
)
# shellcheck source=../apps/base_lists.sh
source "${repo_root}/apps/base_lists.sh" || exit 1
# shellcheck source=../apps/claude_lists.sh
source "${repo_root}/apps/claude_lists.sh" || exit 1
# shellcheck source=../apps/chatgpt_lists.sh
source "${repo_root}/apps/chatgpt_lists.sh" || exit 1

fail() {
	log_error "$1"
	exit 1
}

print_error_banner() {
	local message=$1
	local width=60
	local line

	line=$(printf '%*s' "${width}" '' | tr ' ' '=')
	printf '%s\n' "${line}" >&2
	printf '%*s\n' "$(((${width} + ${#message}) / 2))" "${message}" >&2
	printf '%s\n\n' "${line}" >&2
}

fzf_config_start="# Fzf Custom Config"
fzf_config_end="# End Fzf Custom Config"

config_path="${repo_root}"

print_usage() {
	cat <<'EOF'
Usage:
  ./scripts/uninstall.sh --apps <all|base|claude|chatgpt> [base_mode]
  ./scripts/uninstall.sh --apps <base|claude|chatgpt> all <type:name,...>
      Remove selected app modules. Keep RTK and im-select installed.
      Explicit selections containing either package are rejected before removal.

  ./scripts/uninstall.sh --conf <all|zsh|tmux|vim|neovim|ghostty|claude|chatgpt|agents>
      Remove managed links and restore backups. Ghostty also removes the
      Homebrew cask if this checkout installed it for this user.

  ./scripts/uninstall.sh all
      Uninstall all apps (if `brew` exists) + all configs.

  ./scripts/uninstall.sh --apps base [base_mode]
      Uninstall eligible packages listed in `apps/base_lists.sh`.

  ./scripts/uninstall.sh --apps claude
      Uninstall Claude Code, remove managed RTK and Dippy hooks and uninstall unused Dippy. Restore previous files.

  ./scripts/uninstall.sh --apps chatgpt
      Uninstall Codex CLI and ChatGPT, remove the managed RTK hook and restore previous files.
      Use --conf claude or --conf chatgpt to restore links alone, --conf agents for both.

Options:
  base_mode   all (default) | formula | cask, applies only to base
  -h, --help  Show this help.

Examples:
  ./scripts/uninstall.sh --conf zsh
  ./scripts/uninstall.sh --apps base cask
  ./scripts/uninstall.sh --apps chatgpt all cask:chatgpt
  ./scripts/uninstall.sh --apps base all formula:wget,cask:obsidian
  ./scripts/uninstall.sh --apps claude
EOF
}

has() {
	command -v "$1" >/dev/null 2>&1
}

is_valid_brew_mode() {
	local mode_name=$1
	[[ "${mode_name}" == "all" || "${mode_name}" == "formula" || "${mode_name}" == "cask" ]]
}

parse_brew_item() {
	local item=${1%%:::*}
	local rest

	BREW_ITEM_TYPE=${item%%:*}
	rest=${item#*:}
	if [[ "${rest}" == "${item}" ]]; then
		return 1
	fi

	BREW_ITEM_NAME=${rest%%:*}
	if [[ "${rest}" == *:* ]]; then
		BREW_ITEM_TAP=${rest#*:}
	else
		BREW_ITEM_TAP=""
	fi

	if [[ -z "${BREW_ITEM_TYPE}" || -z "${BREW_ITEM_NAME}" ]]; then
		return 1
	fi

	if [[ "${BREW_ITEM_TYPE}" != "formula" && "${BREW_ITEM_TYPE}" != "cask" ]]; then
		return 1
	fi

	return 0
}

parse_flags() {
	local arg
	local positional=()

	for arg in "$@"; do
		case "${arg}" in
		-h|--help)
			print_usage
			exit 0
			;;
		--apps|--conf)
			positional+=("${arg}")
			;;
		--*)
			print_error_banner "ERROR: Unknown option: ${arg}"
			print_usage
			exit 1
			;;
		*)
			positional+=("${arg}")
			;;
		esac
	done

	# shellcheck disable=SC2124
	ARGS=("${positional[@]}")
}

uninstall_brew_items() {
	local module=$1 mode=$2 item installed
	unset formula_inventory cask_inventory
	shift 2
	for item in "$@"; do
		parse_brew_item "$item" || fail "Invalid $module brew item format: $item"
		[[ $mode == all || $mode == "$BREW_ITEM_TYPE" ]] || continue

		if is_protected_brew_item "$BREW_ITEM_TYPE" "$BREW_ITEM_NAME"; then
			log_info "Keep shared ${BREW_ITEM_NAME/rtk/RTK}"
			continue
		fi
		installed=0
		if brew_inventory_contains "$BREW_ITEM_TYPE" "$BREW_ITEM_NAME"; then
			installed=1
		elif [[ $? == 2 ]]; then
			fail "Cannot verify Homebrew installation status for $BREW_ITEM_NAME"
		fi
		if [[ $module == claude && $BREW_ITEM_NAME == dippy ]]; then
			python3 "$script_dir/lib/hooks.py" uninstall dippy || {
				if [[ $? == 10 ]]; then continue; fi
				fail "Cannot safely remove the Dippy hook"
			}
		fi

		if ((installed)); then
			log_step "Uninstall brew $BREW_ITEM_TYPE [ $BREW_ITEM_NAME ]"
			if [[ $BREW_ITEM_TYPE == formula ]]; then
				brew uninstall "$BREW_ITEM_NAME" || fail "Cannot uninstall $BREW_ITEM_NAME"
			else
				brew uninstall --cask "$BREW_ITEM_NAME" || fail "Cannot uninstall $BREW_ITEM_NAME"
			fi
		fi

		if [[ $module == claude && -n $BREW_ITEM_TAP ]] && brew tap | grep -Fxq "$BREW_ITEM_TAP"; then
			log_step "Remove brew tap [ $BREW_ITEM_TAP ]"
			brew untap "$BREW_ITEM_TAP" || log_warn "Keeping tap $BREW_ITEM_TAP"
		fi
	done
}

uninstall_apps() {
	local app=${1:-} mode=${2:-all}
	case "$app" in
	"") print_usage; exit 0 ;;
	base|all) ;;
	claude|chatgpt) [[ $# -eq 1 || ( $# -eq 3 && $2 == all ) ]] || fail "Use all followed by an explicit package list" ;;
	*) fail "Unknown apps parameter: $app" ;;
	esac

	# Validate the entire explicit selection before removing any package.
	is_valid_brew_mode "$mode" || fail "Unknown base mode: $mode"
	has brew || fail "[ brew ] is not installed."
	local item requested selected=() available
	if (( $# > 2 )); then
		[[ $app != all && $# == 3 && $3 =~ ^(formula|cask):[a-zA-Z0-9@+._-]+(,(formula|cask):[a-zA-Z0-9@+._-]+)*$ ]] || fail "Invalid package selection"
		IFS=, read -r -a requested <<< "$3"
		case $app in
		base) available=("${BASE_BREW_ITEMS[@]}") ;;
		claude) available=("${CLAUDE_BREW_ITEMS[@]}") ;;
		chatgpt) available=("${CHATGPT_BREW_ITEMS[@]}") ;;
		esac
		for item in "${available[@]}"; do
			parse_brew_item "$item" || fail "Invalid $app item: $item"
			[[ $mode == all || $mode == "$BREW_ITEM_TYPE" ]] || continue
			is_protected_brew_item "$BREW_ITEM_TYPE" "$BREW_ITEM_NAME" && continue
			if [[ ,$3, == *",$BREW_ITEM_TYPE:$BREW_ITEM_NAME,"* ]]; then
				selected+=("$item")
			fi
		done
		(( ${#selected[@]} == ${#requested[@]} )) || fail "Invalid or protected $app package"
		uninstall_brew_items "$app" "$mode" "${selected[@]}"
		return
	fi
	if [[ $app == base || $app == all ]]; then
		uninstall_brew_items base "$mode" "${BASE_BREW_ITEMS[@]}"
	fi
	if [[ $app == claude || $app == all ]]; then
		python3 "$script_dir/lib/hooks.py" uninstall claude || fail "Cannot safely remove the Claude RTK hook"
		uninstall_brew_items claude all "${CLAUDE_BREW_ITEMS[@]}"
	fi
	if [[ $app == chatgpt || $app == all ]]; then
		python3 "$script_dir/lib/hooks.py" uninstall chatgpt || fail "Cannot safely remove the Codex RTK hook"
		uninstall_brew_items chatgpt all "${CHATGPT_BREW_ITEMS[@]}"
	fi
}

remove_fzf_custom_config() {
	local target_file=$1
	local tmp_file
	local start_line
	local end_line

	if [[ ! -f "${target_file}" ]]; then
		return
	fi

	start_line=$(grep -nFx "${fzf_config_start}" "${target_file}" | head -n 1 | cut -d: -f1)
	if [[ -z "${start_line}" ]]; then
		return
	fi

	end_line=$(grep -nFx "${fzf_config_end}" "${target_file}" | tail -n 1 | cut -d: -f1)
	if [[ -n "${end_line}" && ${end_line} -ge ${start_line} ]]; then
		tmp_file=$(mktemp)
		sed "${start_line},${end_line}d" "${target_file}" >"${tmp_file}"
		mv "${tmp_file}" "${target_file}"
	else
		sed -i.bak "${start_line},\$d" "${target_file}"
		rm -f "${target_file}.bak"
	fi
}

first_existing_backup_path() {
	local primary_path=$1
	local legacy_path=$2

	if [[ -e "${primary_path}" || -L "${primary_path}" ]]; then
		echo "${primary_path}"
	elif [[ -n "${legacy_path}" && ( -e "${legacy_path}" || -L "${legacy_path}" ) ]]; then
		echo "${legacy_path}"
	fi
}

remove_path() {
	local target_path=$1
	local description=$2
	shift 2

	if ! rm "$@" "${target_path}" >/dev/null 2>&1; then
		fail "Failed to remove ${description} [ ${target_path} ]."
	fi
}

move_path() {
	local source_path=$1
	local target_path=$2
	local description=$3

	if ! mv "${source_path}" "${target_path}" >/dev/null 2>&1; then
		fail "Failed to move ${description} from [ ${source_path} ] to [ ${target_path} ]."
	fi
}

uninstall_agent_link() {
	local source_path=$1 target_path=$2 backup_path=$3
	if ! agent_link_matches "${source_path}" "${target_path}"; then
		log_info "Skip unmanaged or absent path [ ${target_path} ]."
		return 0
	fi
	log_step "Unlink [ ${target_path} ]."
	remove_path "${target_path}" "Agent symlink"
	if [[ -e "${backup_path}" || -L "${backup_path}" ]]; then
		move_path "${backup_path}" "${target_path}" "Agent backup"
	fi
}

init_log_style
SCRIPT_START_SECONDS=${SECONDS}
parse_flags "$@"
set -- "${ARGS[@]}"

orig_primary=${1:-}
primary=${1:-}
secondary=${2:-}

if [[ -z "${primary}" ]]; then
	print_usage
	exit 1
fi

if [[ "${primary}" == "--apps" ]]; then
	shift
	primary="apps"
	secondary=${1:-}
	set -- "apps" "$@"
elif [[ "${primary}" == "--conf" ]]; then
	shift
	primary="conf"
	secondary=${1:-}
	set -- "conf" "$@"
fi

if [[ "${orig_primary}" == "apps" ]]; then
	print_error_banner "ERROR: Use --apps (legacy 'apps' is not supported)"
	print_usage
	exit 1
fi
if [[ "${orig_primary}" == "conf" ]]; then
	print_error_banner "ERROR: Use --conf (legacy 'conf' is not supported)"
	print_usage
	exit 1
fi

case "${primary}" in
all)
	log_section "Uninstall apps + all configs"
	if has brew; then
		uninstall_apps all
	else
		log_warn "[ brew ] is not installed, skip apps uninstall."
	fi
	set -- all
	;;
conf)
	if [[ -z "${secondary}" ]]; then
		print_usage
		exit 0
	fi
	set -- "${secondary}"
	;;
apps)
	log_section "Uninstall apps: ${secondary:-all}"
	shift
	uninstall_apps "$@"
	if [[ $# -gt 2 || $secondary == base ]]; then
		log_ok "Uninstall completed in $((SECONDS - SCRIPT_START_SECONDS))s"
		exit 0
	fi
	if [[ $secondary == all ]]; then
		set -- agents
	else
		set -- "$secondary"
	fi
	;;
*)
	log_error "Unknown parameter: ${primary}"
	print_usage
	exit 1
	;;
esac

commands=("all" "zsh" "tmux" "vim" "neovim" "ghostty" "claude" "chatgpt" "agents")
command_found=0
for command in "${commands[@]}"; do
	if [[ "${command}" == "${1}" ]]; then
		command_found=1
		break
	fi
done

if [[ ${command_found} -ne 1 ]]; then
	log_error "Unknown parameter: ${1}"
	print_usage
	exit 1
fi

for module in claude chatgpt; do
	if [[ $1 == "$module" || $1 == agents || $1 == all ]]; then
		log_section "Uninstall config: $module"
		for_each_agent_link uninstall_agent_link "$config_path" "$module" || exit 1
	fi
done

if [[ "${1}" == "all" || "${1}" == "tmux" ]]; then
	log_section "Uninstall config: tmux"
	if environment_link_matches "$config_path" .tmux.conf; then
		log_info "Remove tmux config file"
		remove_path ~/.tmux.conf "tmux config file"

		if [[ -f "${config_path}/backups/tmux.conf.bak" ]]; then
			log_step "Move backup tmux config file"
			if [[ ! -f ~/.tmux.conf ]]; then
				move_path "${config_path}/backups/tmux.conf.bak" ~/.tmux.conf "tmux backup"
			fi
		fi

		log_step "Delete tmux plugin"
		remove_path ~/.tmux "tmux plugin directory" -rf

		log_ok "Uninstall tmux config success"
	else
		log_warn "No tmux"
		if [[ "${1}" == "tmux" ]]; then
			exit 0
		fi
	fi
fi

if [[ "${1}" == "all" || "${1}" == "vim" ]]; then
	log_section "Uninstall config: vim"
	if environment_link_matches "$config_path" .vimrc; then
		log_info "Uninstall vim"
	else
		log_warn "No vim"
		if [[ "${1}" == "vim" ]]; then
			exit 0
		fi
	fi

	if environment_link_matches "$config_path" .vimrc; then
		log_info "Remove vimrc"
		remove_path ~/.vimrc "vim config file"

		if [[ -f "${config_path}/backups/vimrc.bak" ]]; then
			log_step "Move vimrc file back"
			if [[ ! -f ~/.vimrc ]]; then
				move_path "${config_path}"/backups/vimrc.bak ~/.vimrc "vim backup"
			fi
		fi

		log_step "Delete vim plugin"
		remove_path ~/.vim "vim plugin directory" -rf

		log_ok "Uninstall vim config success"
	fi
fi

if [[ "${1}" == "all" || "${1}" == "neovim" ]]; then
	log_section "Uninstall config: neovim"
	nvim_backup_path=$(first_existing_backup_path "${config_path}/backups/nvim.bak" "${config_path}/backups/nvim_bak")

	if environment_link_matches "$config_path" .config/nvim; then
		log_info "Uninstall neovim"
	else
		log_warn "No neovim"
		if [[ "${1}" == "neovim" ]]; then
			exit 0
		fi
	fi

	if environment_link_matches "$config_path" .config/nvim; then
		log_info "Remove nvim config"
		remove_path ~/.config/nvim "neovim config directory" -r

		if [[ -n "${nvim_backup_path}" && -d "${nvim_backup_path}" ]]; then
			log_step "Move nvim folder back"
			if [[ ! -d ~/.config/nvim ]]; then
				move_path "${nvim_backup_path}" ~/.config/nvim "neovim backup"
			fi
		fi

		log_step "Delete neovim plugin"
		remove_path ~/.local/share/nvim "neovim data directory" -rf

		log_ok "Uninstall neovim config success"
	fi
fi

if [[ "${1}" == "all" || "${1}" == "zsh" ]]; then
	log_section "Uninstall config: zsh"
	if environment_link_matches "$config_path" .zshrc; then
		log_info "Remove zshrc"
		remove_path ~/.zshrc "zsh config file"

		if [[ -f "${config_path}/backups/zshrc.bak" ]]; then
			log_step "Move zshrc file back"
			if [[ ! -f ~/.zshrc ]]; then
				move_path "${config_path}/backups/zshrc.bak" ~/.zshrc "zsh backup"
			fi
		fi

		log_info "Remove fzf plugin"
		if [[ -f "${config_path}/backups/fzf.zsh.bak" ]]; then
			move_path "${config_path}/backups/fzf.zsh.bak" ~/.fzf.zsh "fzf backup"
		else
			remove_fzf_custom_config ~/.fzf.zsh
		fi

		log_ok "Uninstall zsh config success"
	fi
	if environment_link_matches "$config_path" .p10k.zsh; then
		remove_path ~/.p10k.zsh "p10k config file"
		if [[ -f "$config_path/backups/p10k.zsh.bak" && ! -e ~/.p10k.zsh && ! -L ~/.p10k.zsh ]]; then
			move_path "$config_path/backups/p10k.zsh.bak" ~/.p10k.zsh "p10k backup"
		fi
	fi
fi

if [[ "${1}" == "all" || "${1}" == "ghostty" ]]; then
	log_section "Uninstall config: ghostty"
	marker="$config_path/backups/ghostty.cask-installed"
	if [[ -f $marker && ! -L $marker && $(<"$marker") == "$HOME" && $(uname -s) == Darwin ]] && has brew; then
		uninstall_brew_items ghostty all cask:ghostty
		remove_path "$marker" "Ghostty cask marker"
	fi

	target="$HOME/.config/ghostty"
	if environment_link_matches "$config_path" .config/ghostty; then
		remove_path "$target" "Ghostty symlink"
		ghostty_backup_path=$(first_existing_backup_path "$config_path/backups/ghostty.bak" "$config_path/backups/ghostty_bak")
		if [[ -n $ghostty_backup_path ]]; then
			move_path "$ghostty_backup_path" "$target" "Ghostty backup"
		fi
	else
		log_info "Skip unmanaged or absent path [ $target ]."
	fi
fi

log_ok "Uninstall completed in $((SECONDS - SCRIPT_START_SECONDS))s"
