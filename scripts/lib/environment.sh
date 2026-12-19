#!/usr/bin/env bash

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
