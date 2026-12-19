#!/bin/bash

set -e

mode=${1:-all}
module=${2:-base}

script_dir=$(
	cd "$(dirname "${0}")" || exit
	pwd
)
# shellcheck source=lib/log.sh
source "${script_dir}/lib/log.sh"
# shellcheck source=lib/environment.sh
source "$script_dir/lib/environment.sh" || exit 1
case "$module" in
base)
	# shellcheck source=../apps/base_lists.sh
	source "$script_dir/../apps/base_lists.sh"
	BREW_ITEMS=("${BASE_BREW_ITEMS[@]}")
	;;
claude)
	# shellcheck source=../apps/claude_lists.sh
	source "$script_dir/../apps/claude_lists.sh"
	BREW_ITEMS=("${CLAUDE_BREW_ITEMS[@]}")
	;;
chatgpt)
	# shellcheck source=../apps/chatgpt_lists.sh
	source "$script_dir/../apps/chatgpt_lists.sh"
	# shellcheck source=lib/chatgpt.sh
	source "$script_dir/lib/chatgpt.sh"
	BREW_ITEMS=("${CHATGPT_BREW_ITEMS[@]}")
	;;
*) echo "Unknown app module: $module" >&2; exit 1 ;;
esac

init_log_style
# shellcheck source=lib/failures.sh
source "${script_dir}/lib/failures.sh"
start_report

if ! command -v brew >/dev/null 2>&1; then
	record_failure Homebrew "Homebrew is not installed"
	log_info "Install it from: https://brew.sh"
	exit 1
fi

is_valid_brew_mode() {
	local mode_name=$1
	[[ "${mode_name}" == "all" || "${mode_name}" == "formula" || "${mode_name}" == "cask" ]]
}

if ! is_valid_brew_mode "${mode}"; then
	log_error "Unknown mode: ${mode}"
	log_info "Usage: ./scripts/brew.sh [all|formula|cask] [base|claude|chatgpt]"
	exit 1
fi

parse_brew_item() {
	local item=$1
	local rest

	# Check for post-install command (separated by :::)
	if [[ "${item}" == *":::"* ]]; then
		BREW_ITEM_POST_CMD="${item#*:::}"
		item="${item%%:::*}"
	else
		BREW_ITEM_POST_CMD=""
	fi

	BREW_ITEM_TYPE=${item%%:*}
	rest=${item#*:}
	if [[ "${rest}" == "${item}" ]]; then
		return 1
	fi

	BREW_ITEM_NAME=${rest%%:*}
	if [[ "${rest}" == *:* ]]; then
		BREW_ITEM_TAP="${rest#*:}"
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

ensure_brew_tap() {
	local tap_name=$1

	if [[ -z "${tap_name}" ]]; then
		return 0
	fi

	if brew tap | grep -Fxq "${tap_name}"; then
		return 0
	fi

	log_step "Tapping ${tap_name}"
	run_item "$BREW_ITEM_NAME (tap $tap_name)" brew tap "$tap_name"
}

is_item_enabled_for_mode() {
	local mode_name=$1
	local item_type=$2

	case "${mode_name}" in
	all) return 0 ;;
	formula) [[ "${item_type}" == "formula" ]] ;;
	cask) [[ "${item_type}" == "cask" ]] ;;
	*) return 1 ;;
	esac
}

is_item_installed() {
	local item_type=$1
	local item_name=$2

	if [[ "${item_type}" == "formula" ]]; then
		brew list --formula "${item_name}" >/dev/null 2>&1
	else
		brew list --cask "${item_name}" >/dev/null 2>&1
	fi
}

trust_package() {
	log_step "Trusting $BREW_ITEM_TYPE $BREW_ITEM_TAP/$BREW_ITEM_NAME"
	run_item "$BREW_ITEM_NAME (trust)" brew trust "--$BREW_ITEM_TYPE" "$BREW_ITEM_TAP/$BREW_ITEM_NAME"
}

is_cask_deprecated() {
	local item_name=$1 info
	# A warning about deprecated cask syntax says nothing about the app.
	# When metadata is unavailable, let brew install decide.
	command -v python3 >/dev/null 2>&1 || return 1
	info=$(brew info --cask --json=v2 "$item_name" 2>/dev/null) || return 1
	[[ -n "$info" ]] || return 1
	CASK_DEPRECATED_REASON=$(python3 -c '
import json, sys
cask = json.load(sys.stdin)["casks"][0]
if cask.get("deprecated") is not True:
    sys.exit(1)
print(cask.get("deprecation_reason") or "")
' <<<"$info" 2>/dev/null)
}

install_item() {
	local item_type=$1
	local item_name=$2

	if [[ "${item_type}" == "formula" ]]; then
		brew install "${item_name}"
	else
		brew install --cask "${item_name}"
	fi
}

# Reconcile hooks even if Homebrew already has the dependency.
configure_hook() {
	case "$module:$1" in
	claude:dippy) run_item "Dippy hook" python3 "$script_dir/lib/hooks.py" install dippy ;;
	claude:rtk|chatgpt:rtk) run_item "RTK ($module)" python3 "$script_dir/lib/hooks.py" install "$module" ;;
	esac
}

# Resolve the entire selection against the managed list before installing anything.
if (( $# > 2 )); then
	[[ $# == 3 && $3 =~ ^(formula|cask):[a-zA-Z0-9@+._-]+(,(formula|cask):[a-zA-Z0-9@+._-]+)*$ ]] || {
		log_error "Invalid $module selection"
		exit 1
	}
	IFS=, read -r -a requested <<< "$3"
	selected=()
	for item in "${BREW_ITEMS[@]}"; do
		parse_brew_item "$item" || continue
		is_item_enabled_for_mode "$mode" "$BREW_ITEM_TYPE" || continue
		if [[ ,$3, == *",$BREW_ITEM_TYPE:$BREW_ITEM_NAME,"* ]]; then
			selected+=("$item")
		fi
	done
	if (( ${#selected[@]} != ${#requested[@]} )); then
		log_error "Unknown, duplicate or out-of-mode $module package"
		exit 1
	fi
	BREW_ITEMS=("${selected[@]}")
fi

target_count=0
for item in "${BREW_ITEMS[@]}"; do
	if ! parse_brew_item "${item}"; then
		record_failure "$item" "Invalid brew item format"
		continue
	fi
	if is_item_enabled_for_mode "${mode}" "${BREW_ITEM_TYPE}"; then
		target_count=$((target_count + 1))
	fi
done

log_info "Processing ${target_count} ${module} item(s)..."
unset untrusted_items formula_inventory cask_inventory
for item in "${BREW_ITEMS[@]}"; do
	if ! parse_brew_item "${item}"; then
		continue
	fi
	if ! is_item_enabled_for_mode "${mode}" "${BREW_ITEM_TYPE}"; then
		continue
	fi

	target="$BREW_ITEM_TAP/$BREW_ITEM_NAME"
	installed=0
	if managed_brew_target "$BREW_ITEM_TYPE" "$target"; then
		# Named lookups can reject untrusted casks, even installed ones.
		if [[ $BREW_ITEM_TYPE == formula ]]; then
			if [[ -z ${formula_inventory+x} ]]; then
				formula_inventory=$(brew list --formula -1 2>/dev/null) || formula_inventory='?'
			fi
			inventory=$formula_inventory
		else
			if [[ -z ${cask_inventory+x} ]]; then
				cask_inventory=$(brew list --cask -1 2>/dev/null) || cask_inventory='?'
			fi
			inventory=$cask_inventory
		fi
		if [[ $inventory == '?' ]]; then
			record_failure "$BREW_ITEM_NAME (inventory)" "Cannot verify Homebrew installation status"
			continue
		fi
		if [[ $'\n'$inventory$'\n' == *$'\n'"$BREW_ITEM_NAME"$'\n'* ]]; then installed=1; fi
	elif is_item_installed "$BREW_ITEM_TYPE" "$BREW_ITEM_NAME"; then
		installed=1
	fi
	if ((installed)); then
		if [[ -n $BREW_ITEM_TAP && -z ${untrusted_items+x} ]]; then
			untrusted_items=$(brew_untrusted_items) || untrusted_items=""
		fi
		if [[ -n $BREW_ITEM_TAP ]] && brew_item_needs_trust "$BREW_ITEM_TYPE" "$target"; then
			trust_package || :
			continue
		fi
		log_ok "${BREW_ITEM_NAME} already installed"
		configure_hook "$BREW_ITEM_NAME" || :
		continue
	fi

	if [[ $module:$BREW_ITEM_TYPE:$BREW_ITEM_NAME == chatgpt:cask:chatgpt ]] && app_path=$(chatgpt_app_path); then
		log_ok "Keeping existing $app_path (outside Homebrew)"
		continue
	fi

	if [[ "${BREW_ITEM_TYPE}" == "cask" ]]; then
		if is_cask_deprecated "${BREW_ITEM_NAME}"; then
			log_warn "${BREW_ITEM_NAME} is deprecated, skipping installation"
			if [[ -n "$CASK_DEPRECATED_REASON" ]]; then log_warn "  Reason: ${CASK_DEPRECATED_REASON}"; fi
			continue
		fi
	fi

	if ! ensure_brew_tap "${BREW_ITEM_TAP}"; then
		continue
	fi

	if managed_brew_target "$BREW_ITEM_TYPE" "$target"; then
		trust_package || continue
	fi

	log_step "Installing ${BREW_ITEM_TYPE} ${BREW_ITEM_NAME}"
	label=$BREW_ITEM_TYPE
	case "$module" in
	claude) label="Claude $label" ;;
	chatgpt) label="ChatGPT $label" ;;
	esac
	if ! run_item "$BREW_ITEM_NAME ($label)" install_item "$BREW_ITEM_TYPE" "$BREW_ITEM_NAME"; then
		continue
	fi

	configure_hook "$BREW_ITEM_NAME" || :

	# Run post-install command if specified
	if [[ -n "${BREW_ITEM_POST_CMD}" ]]; then
		# Support multiple commands separated by ;;
		while IFS= read -r cmd; do
			if [[ -z "${cmd}" ]]; then
				continue
			fi
			log_step "Running post-install: ${cmd}"
			run_item "$BREW_ITEM_NAME (post-install: $cmd)" bash -c "$cmd" </dev/null || continue
		done <<< "${BREW_ITEM_POST_CMD//;;/$'\n'}"
	fi
done

if [[ $install_status -eq 0 ]]; then log_ok "Done"; fi
exit "$install_status"
