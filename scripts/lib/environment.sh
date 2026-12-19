#!/usr/bin/env bash

# Only these exact packages may receive trust from the installer.
managed_brew_target() {
	case "$1:$2" in
	cask:alexstrnik/browserino/browserino|cask:wxtsky/tap/codeisland|cask:lihaoyun6/tap/quickrecorder|\
	formula:ldayton/dippy/dippy|formula:daipeihust/tap/im-select) return 0 ;;
	*) return 1 ;;
	esac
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

# The launcher and uninstaller both keep dependencies shared across modules.
is_protected_brew_item() {
	[[ $1 == formula && ( $2 == rtk || $2 == im-select ) ]]
}

# Match only links created by this checkout. Zsh has two independent targets.
environment_link_matches() {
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
	[[ -L $HOME/$target && $(readlink "$HOME/$target") == "$root/configs/$source_path" ]]
}
