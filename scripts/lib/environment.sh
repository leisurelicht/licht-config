#!/usr/bin/env bash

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
