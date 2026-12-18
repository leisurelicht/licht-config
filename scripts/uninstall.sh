#!/usr/bin/env bash

script_dir=$(
	cd "$(dirname "${0}")" || exit
	pwd
)
# shellcheck source=lib/log.sh
source "${script_dir}/lib/log.sh"
# shellcheck source=lib/codex.sh
source "${script_dir}/lib/codex.sh"

repo_root=$(
	cd "${script_dir}/.." || exit
	pwd
)
# shellcheck source=../apps/brew_lists.sh
source "${repo_root}/apps/brew_lists.sh"
# shellcheck source=../apps/for_claude_lists.sh
source "${repo_root}/apps/for_claude_lists.sh"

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
  ./scripts/uninstall.sh --apps <brew|claude> [args...]
      Uninstall apps.

  ./scripts/uninstall.sh --conf <all|zsh|tmux|vim|neovim|ghostty|codex>
      Remove managed symlinks and restore backups.

  ./scripts/uninstall.sh all
      Uninstall all apps (if `brew` exists) + all configs.

  ./scripts/uninstall.sh --conf codex
      Remove this checkout's Codex symlinks and restore the previous files.

  ./scripts/uninstall.sh --apps brew <brew_mode>
      Uninstall Homebrew formulae/casks listed in `apps/brew_lists.sh`.

  ./scripts/uninstall.sh --apps claude
      Uninstall `dippy` and untap `ldayton/dippy`.

Options:
  brew_mode  all | formula | cask
  -h, --help  Show this help.

Examples:
  ./scripts/uninstall.sh --conf zsh
  ./scripts/uninstall.sh --apps brew cask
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
	local item=$1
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

uninstall_apps() {
	local app=${1:-}
	local brew_mode=${2:-}

	if [[ -z "${app}" ]]; then
		print_usage
		exit 0
	fi

	if ! has brew; then
		log_error "[ brew ] is not installed."
		exit 1
	fi

	case "${app}" in
	brew)
		if [[ -z "${brew_mode}" ]]; then
			print_usage
			exit 0
		fi

		if ! is_valid_brew_mode "${brew_mode}"; then
			log_error "Unknown brew mode: ${brew_mode}"
			print_usage
			exit 1
		fi

		for item in "${BREW_ITEMS[@]}"; do
			if ! parse_brew_item "${item}"; then
				log_error "Invalid brew item format: ${item}"
				exit 1
			fi

			if [[ "${brew_mode}" == "formula" && "${BREW_ITEM_TYPE}" != "formula" ]]; then
				continue
			fi
			if [[ "${brew_mode}" == "cask" && "${BREW_ITEM_TYPE}" != "cask" ]]; then
				continue
			fi

			if [[ "${BREW_ITEM_TYPE}" == "formula" ]]; then
				if brew list --formula "${BREW_ITEM_NAME}" >/dev/null 2>&1; then
					log_step "Uninstall brew formula [ ${BREW_ITEM_NAME} ]"
					brew uninstall "${BREW_ITEM_NAME}" >/dev/null 2>&1 || true
				fi
			else
				if brew list --cask "${BREW_ITEM_NAME}" >/dev/null 2>&1; then
					log_step "Uninstall brew cask [ ${BREW_ITEM_NAME} ]"
					brew uninstall --cask "${BREW_ITEM_NAME}" >/dev/null 2>&1 || true
				fi
			fi
		done
		;;
	claude)
		for item in "${CLAUDE_BREW_ITEMS[@]}"; do
			if ! parse_brew_item "${item}"; then
				log_error "Invalid Claude brew item format: ${item}"
				exit 1
			fi

			if [[ "${BREW_ITEM_TYPE}" == "formula" ]]; then
				if brew list --formula "${BREW_ITEM_NAME}" >/dev/null 2>&1; then
					log_step "Uninstall brew formula [ ${BREW_ITEM_NAME} ]"
					brew uninstall "${BREW_ITEM_NAME}" >/dev/null 2>&1 || true
				fi
			else
				if brew list --cask "${BREW_ITEM_NAME}" >/dev/null 2>&1; then
					log_step "Uninstall brew cask [ ${BREW_ITEM_NAME} ]"
					brew uninstall --cask "${BREW_ITEM_NAME}" >/dev/null 2>&1 || true
				fi
			fi

			if [[ -n "${BREW_ITEM_TAP}" ]] && brew tap | grep -Fxq "${BREW_ITEM_TAP}"; then
				log_step "Remove brew tap [ ${BREW_ITEM_TAP} ]"
				brew untap "${BREW_ITEM_TAP}" >/dev/null 2>&1 || true
			fi
		done
		;;
	*)
		log_error "Unknown apps parameter: ${app}"
		print_usage
		exit 1
		;;
	esac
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

	if [[ -e "${primary_path}" ]]; then
		echo "${primary_path}"
	elif [[ -n "${legacy_path}" && -e "${legacy_path}" ]]; then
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

uninstall_codex_link() {
	local source_path=$1 target_path=$2 backup_path=$3
	if ! codex_link_matches "${source_path}" "${target_path}"; then
		log_info "Skip unmanaged or absent path [ ${target_path} ]."
		return 0
	fi
	log_step "Unlink [ ${target_path} ]."
	remove_path "${target_path}" "Codex symlink"
	if [[ -e "${backup_path}" || -L "${backup_path}" ]]; then
		move_path "${backup_path}" "${target_path}" "Codex backup"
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
		uninstall_apps "brew" "all"
		uninstall_apps "claude"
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
	uninstall_apps "${secondary}" "${3:-}"
	log_ok "Uninstall completed in $((SECONDS - SCRIPT_START_SECONDS))s"
	exit 0
	;;
*)
	log_error "Unknown parameter: ${primary}"
	print_usage
	exit 1
	;;
esac

commands=("all" "zsh" "tmux" "vim" "neovim" "ghostty" "codex")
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

if [[ "${1}" == "all" || "${1}" == "codex" ]]; then
	log_section "Uninstall config: codex"
	for_each_codex_link uninstall_codex_link "${config_path}" || exit 1
fi

if [[ "${1}" == "all" || "${1}" == "tmux" ]]; then
	log_section "Uninstall config: tmux"
	if [ -h ~/.tmux.conf ]; then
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
	if [ -h ~/.vimrc ]; then
		log_info "Uninstall vim"
	else
		log_warn "No vim"
		if [[ "${1}" == "vim" ]]; then
			exit 0
		fi
	fi

	if [ -h ~/.vimrc ]; then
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

	if [ -h ~/.config/nvim ]; then
		log_info "Uninstall neovim"
	else
		log_warn "No neovim"
		if [[ "${1}" == "neovim" ]]; then
			exit 0
		fi
	fi

	if [ -h ~/.config/nvim ]; then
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
	if [ -h ~/.zshrc ]; then
		log_info "Uninstall zsh"
	else
		log_warn "No zsh"
		if [[ "${1}" == "zsh" ]]; then
			exit 0
		fi
	fi

	if [ -h ~/.zshrc ]; then
		log_info "Remove zshrc"
		remove_path ~/.zshrc "zsh config file"

		if [[ -f "${config_path}/backups/zshrc.bak" ]]; then
			log_step "Move zshrc file back"
			if [[ ! -f ~/.zshrc ]]; then
				move_path "${config_path}/backups/zshrc.bak" ~/.zshrc "zsh backup"
			fi
		fi

		log_info "Remove P10k config"
		if [ -h ~/.p10k.zsh ]; then
			remove_path ~/.p10k.zsh "p10k config file"
		fi
		if [[ -f "${config_path}/backups/p10k.zsh.bak" ]]; then
			log_step "Move P10k config file back"
			if [[ ! -f ~/.p10k.zsh ]]; then
				move_path "${config_path}/backups/p10k.zsh.bak" ~/.p10k.zsh "p10k backup"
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
fi

if [[ "${1}" == "all" || "${1}" == "ghostty" ]]; then
	log_section "Uninstall config: ghostty"
	ghostty_backup_path=$(first_existing_backup_path "${config_path}/backups/ghostty.bak" "${config_path}/backups/ghostty_bak")

	if [ -h ~/.config/ghostty ]; then
		log_info "Uninstall ghostty"
	else
		log_warn "No ghostty"
		if [[ "${1}" == "ghostty" ]]; then
			exit 0
		fi
	fi

	if [ -h ~/.config/ghostty ]; then
		log_info "Remove ghostty config"
		remove_path ~/.config/ghostty "ghostty config directory" -r

		if [[ -n "${ghostty_backup_path}" && -d "${ghostty_backup_path}" ]]; then
			log_step "Move ghostty folder back"
			if [[ ! -d ~/.config/ghostty ]]; then
				move_path "${ghostty_backup_path}" ~/.config/ghostty "ghostty backup"
			fi
		fi

		log_ok "Uninstall ghostty config success"
	fi
fi

log_ok "Uninstall completed in $((SECONDS - SCRIPT_START_SECONDS))s"
