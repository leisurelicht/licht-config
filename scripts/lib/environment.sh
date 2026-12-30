#!/usr/bin/env bash

# Only these exact packages may receive trust from the installer.
managed_brew_target() {
	case "$1:$2" in
	cask:alexstrnik/browserino/browserino|cask:wxtsky/tap/codeisland|cask:lihaoyun6/tap/quickrecorder|\
	formula:ldayton/dippy/dippy|formula:daipeihust/tap/im-select) return 0 ;;
	*) return 1 ;;
	esac
}

# Named lookups may reject installed, untrusted casks. Cache each full list
# for one batch and distinguish an unavailable inventory (2) from absence (1).
brew_inventory_contains() {
	local inventory
	if [[ $1 == formula ]]; then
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
	[[ $inventory != '?' ]] || return 2
	[[ $'\n'$inventory$'\n' == *$'\n'"$2"$'\n'* ]]
}

# With no arguments, brew untrust only lists entries. Ignore whole taps and
# commands, and never infer missing trust from a failed lookup.
brew_untrusted_items() {
	local output
	output=$(brew untrust 2>/dev/null) || return 1
	awk '/^Untrusted / { kind = "" }
		/^Untrusted formulae:/ { kind = "formula" }
		/^Untrusted casks:/ { kind = "cask" }
		kind && NF == 1 { print kind ":" $1 }' <<<"$output"
}

brew_item_needs_trust() {
	managed_brew_target "$1" "$2" && [[ $'\n'$untrusted_items$'\n' == *$'\n'"$1:$2"$'\n'* ]]
}

# Only probe known package names absent from the Homebrew inventory.
external_package_path() {
	local bundle dir binary
	case "$1:$2" in
	formula:*|cask:codex) type -P "$2"; return ;;
	cask:claude-code) type -P claude; return ;;
	cask:chatgpt) chatgpt_app_path; return ;;
	cask:google-chrome) bundle="Google Chrome" ;;
	cask:itsycal) bundle=Itsycal ;;
	cask:browserino) bundle=Browserino ;;
	cask:thor) bundle=Thor ;;
	cask:iterm2) bundle=iTerm ;;
	cask:spotify) bundle=Spotify ;;
	cask:obsidian) bundle=Obsidian ;;
	cask:geph) bundle=Geph ;;
	cask:visual-studio-code) bundle="Visual Studio Code" ;;
	cask:codeisland) bundle=CodeIsland ;;
	cask:quickrecorder) bundle=QuickRecorder ;;
	cask:masscode) bundle=massCode ;;
	*) return 1 ;;
	esac
	for dir in "${LICHT_APPLICATIONS_DIR:-/Applications}" "$HOME/Applications"; do
		dir="$dir/$bundle.app/Contents"
		[[ -f $dir/Info.plist ]] || continue
		for binary in "$dir"/MacOS/*; do
			if [[ -f $binary && -x $binary ]]; then
				printf '%s\n' "${dir%/Contents}"
				return 0
			fi
		done
	done
	return 1
}

# The launcher and uninstaller both keep dependencies shared across modules.
is_protected_brew_item() {
	[[ $1 == formula && ( $2 == rtk || $2 == im-select ) ]]
}

environment_link_source() {
	local root=$1 target=$2 source_path
	case $target in
	.zshrc) source_path=zsh/zshrc ;;
	.p10k.zsh) source_path=zsh/p10k.zsh ;;
	.tmux.conf) source_path=tmux/tmux.conf ;;
	.vimrc) source_path=vi/vim/vimrc ;;
	.config/nvim) source_path=vi/nvim ;;
	.config/ghostty) source_path=ghostty ;;
	*) return 1 ;;
	esac
	printf '%s\n' "$root/configs/$source_path"
}

# Match only links created by this checkout. Zsh has two independent targets.
environment_link_matches() {
	local source_path
	source_path=$(environment_link_source "$1" "$2") || return 1
	[[ -L $HOME/$2 && $(readlink "$HOME/$2") == "$source_path" ]]
}
