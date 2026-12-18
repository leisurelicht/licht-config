#!/bin/bash

set -e

script_dir=$(
	cd "$(dirname "${0}")" || exit
	pwd
)
# shellcheck source=lib/log.sh
source "${script_dir}/lib/log.sh"

repo_root=$(
	cd "${script_dir}/.." || exit
	pwd
)

fail() {
	log_error "$1"
	exit 1
}

check_shell_syntax() {
	log_step "Shell syntax"
	bash -n "${repo_root}/launcher.sh"
	bash -n "${repo_root}/scripts/check.sh"
	bash -n "${repo_root}/scripts/lib/codex.sh"
	bash -n "${repo_root}/scripts/install.sh"
	bash -n "${repo_root}/scripts/uninstall.sh"
	bash -n "${repo_root}/scripts/brew.sh"
	bash -n "${repo_root}/scripts/for_claude.sh"
	bash -n "${repo_root}/apps/brew_lists.sh"
	bash -n "${repo_root}/apps/for_claude_lists.sh"
}

check_codex_links() (
	log_step "Codex install and restore in a temporary home"
	local scratch repo
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/licht-codex.XXXXXXXX")
	trap 'rm -rf "${scratch}"' EXIT
	repo="${scratch}/test repo"
	export HOME="${scratch}/test home"
	export LOG_THEME=minimal
	mkdir -p "${repo}/configs" "${HOME}/.codex" "${HOME}/.agents/skills/cpw"
	cp -R "${repo_root}/scripts" "${repo_root}/apps" "${repo}/"
	cp -R "${repo_root}/configs/codex" "${repo}/configs/"
	printf 'original\n' >"${HOME}/.codex/AGENTS.md"
	printf 'local skill\n' >"${HOME}/.agents/skills/cpw/SKILL.md"

	"${repo}/scripts/install.sh" --dry-run --conf codex >/dev/null
	[[ ! -L "${HOME}/.codex/AGENTS.md" && ! -e "${repo}/backups" ]] || fail "Dry run changed files."
	"${repo}/scripts/install.sh" --conf codex >/dev/null
	"${repo}/scripts/install.sh" --conf codex >/dev/null
	[[ "${HOME}/.codex/AGENTS.md" -ef "${repo}/configs/codex/AGENTS.md" ]] || fail "Instructions were not linked."
	[[ "${HOME}/.agents/skills/cpw" -ef "${repo}/configs/codex/skills/cpw" ]] || fail "Skill was not linked."
	[[ "${HOME}/.codex/commands/commit.md" -ef "${HOME}/.agents/commands/commit.md" ]] || fail "Command aliases differ."

	# A link replaced by another tool belongs to that tool.
	unlink "${HOME}/.codex/prompts.md"
	ln -s other-prompts "${HOME}/.codex/prompts.md"
	"${repo}/scripts/uninstall.sh" --conf codex >/dev/null
	[[ "$(readlink "${HOME}/.codex/prompts.md")" == other-prompts ]] || fail "Foreign link was removed."
	[[ "$(<"${HOME}/.codex/AGENTS.md")" == original ]] || fail "Instructions were not restored."
	[[ "$(<"${HOME}/.agents/skills/cpw/SKILL.md")" == "local skill" ]] || fail "Skill was not restored."
	[[ ! -L "${HOME}/.codex/commands/commit.md" && ! -L "${HOME}/.agents/commands/commit.md" ]] || fail "Command links remain."
)

check_submodule_status() {
	log_step "Submodule status"
	if ! git -C "${repo_root}" submodule status >/dev/null; then
		fail "git submodule status failed"
	fi
}

check_stale_paths() {
	log_step "Stale path references"
	if rg -n 'installed/|brew_install\.sh|brew_cask_install\.sh|\\bbak/|back-up/|\\bconfig/' \
		"${repo_root}/README.md" \
		"${repo_root}/AGENTS.md" >/dev/null; then
		fail "Found stale path references in README.md or AGENTS.md"
	fi
}

init_log_style
log_info "Run repo checks"
check_shell_syntax
check_submodule_status
check_stale_paths
check_codex_links

log_ok "All checks passed"
