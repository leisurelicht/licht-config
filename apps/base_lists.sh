#!/bin/bash

# Format: "<type>:<brew-name>[:<tap>]:::<post-install-cmd>"
# - type: "formula" or "cask"
# - brew-name: package name for brew install
# - tap: optional tap source
# - post-install-cmd: optional shell command(s) to run after installation
#   Multiple commands separated by ;;
#
# Examples:
# "formula:mycli"                         # basic install
# "formula:im-select:daipeihust/tap"      # with custom tap
# Shared packages in this list must not initialize assistant settings.
BASE_BREW_ITEMS=(
	"formula:mycli"
	"formula:wget"
	"formula:git"
	"formula:tig"
	"formula:cloc"
	"formula:ctop"
	"formula:gibo"
	"formula:bat"
	"formula:lazygit"
	"formula:zoxide"
	"formula:trash"
	"formula:htop"
	"formula:bottom"
	"formula:nmap"
	"formula:uv"
	"formula:rtk"
)
# The im-select formula only ships macOS binaries.
if [[ $(uname -s) == Darwin ]]; then
	BASE_BREW_ITEMS+=("formula:im-select:daipeihust/tap")
fi
BASE_BREW_ITEMS+=(
	"cask:google-chrome"
	"cask:itsycal"
	"cask:browserino:alexstrnik/browserino"
	"cask:thor"
	"cask:iterm2"
	"cask:spotify"
	"cask:obsidian"
	"cask:geph"
	"cask:visual-studio-code"
	"cask:codeisland:wxtsky/tap"
	"cask:quickrecorder:lihaoyun6/tap"
	"cask:masscode"
)
