#!/usr/bin/env bash

# A standalone desktop app satisfies installation, never Homebrew removal.
chatgpt_app_path() {
	local app
	for app in "${LICHT_APPLICATIONS_DIR:-/Applications}/ChatGPT.app" "$HOME/Applications/ChatGPT.app"; do
		if [[ -f $app/Contents/Info.plist && -x $app/Contents/MacOS/ChatGPT ]]; then
			printf '%s\n' "$app"
			return 0
		fi
	done
	return 1
}

# Each assistant owns its own links and backups. Leave shared parents intact.
for_each_agent_link() {
	local action=$1 root=$2 module=$3 instructions skills skill
	local source_dir="$root/configs/agents"
	: "${HOME:?Set HOME before managing agent links}"
	case "$module" in
	claude) instructions=.claude/CLAUDE.md skills=.claude/skills ;;
	chatgpt) instructions=.codex/AGENTS.md skills=.agents/skills ;;
	*) return 1 ;;
	esac
	"$action" "$source_dir/AGENTS.md" "$HOME/$instructions" "$root/backups/${instructions#.}.bak" || return 1
	for skill in commit cpw review-verification-protocol; do
		"$action" "$source_dir/skills/$skill" "$HOME/$skills/$skill" "$root/backups/${skills#.}/$skill.bak" || return 1
	done
}

agent_link_matches() {
	local source_path=$1 target_path=$2
	[[ -L "$target_path" && $(readlink "$target_path") == "$source_path" ]]
}
