#!/usr/bin/env bash

# Keep both command aliases on one source. Link only personal skills, never
# the parent directories shared with Codex, plugins or other skill managers.
for_each_codex_link() {
	local action=$1 root=$2 source_name home_name
	: "${HOME:?Set HOME before managing Codex links}"
	while read -r source_name home_name; do
		"${action}" "${root}/configs/codex/${source_name}" \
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

codex_link_matches() {
	[[ -L "$2" && "$(readlink "$2")" == "$1" ]]
}
