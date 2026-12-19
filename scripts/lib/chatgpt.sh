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

# Keep both command aliases on one source. Link only personal skills, never
# the parent directories shared with Codex, plugins or other skill managers.
for_each_chatgpt_link() {
	local action=$1 root=$2 source_name home_name
	: "${HOME:?Set HOME before managing Codex links}"
	while read -r source_name home_name; do
		"${action}" "${root}/configs/chatgpt/${source_name}" \
			"${HOME}/${home_name}" "${root}/backups/${home_name#.}.bak" || return 1
	done <<'LINKS'
AGENTS.md .codex/AGENTS.md
RTK.md .codex/RTK.md
prompts.md .codex/prompts.md
commands/commit.md .codex/commands/commit.md
commands/commit.md .agents/commands/commit.md
skills/git-commit .agents/skills/git-commit
skills/cpw .agents/skills/cpw
skills/review-verification-protocol .codex/skills/review-verification-protocol
LINKS
}

chatgpt_link_matches() {
	local source_path=$1 target_path=$2 root=$3 destination legacy
	[[ -L "$target_path" ]] || return 1
	destination=$(readlink "$target_path") || return 1
	[[ $destination == "$source_path" ]] && return 0

	# Accept only this checkout's original spelling while its alias is intact.
	legacy="$root/configs/codex"
	[[ $destination == "$legacy/${source_path#"$root/configs/chatgpt/"}" &&
		-L $legacy && $(readlink "$legacy") == chatgpt ]]
}
