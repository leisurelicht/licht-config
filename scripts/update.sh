#!/usr/bin/env bash
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
: "${HOME:?Set HOME before updating configurations}"
dry_run=0
case ${1:-} in
--dry-run) dry_run=1 ;;
-h|--help) echo "Usage: ./scripts/update.sh [--dry-run]"; exit 0 ;;
"") ;;
*) echo "Usage: ./scripts/update.sh [--dry-run]" >&2; exit 1 ;;
esac
(( $# <= 1 )) || exit 1

fail() {
	echo "Error: $*" >&2
	exit 1
}

# Allow the same checkout under different path casing on macOS. Never
# follow an unrelated link merely because it resolves to the same file.
managed() {
	local source=$1 target=$2 dest suffix
	[[ -L $target ]] || return 1
	dest=$(readlink "$target") || return 1
	suffix=${source#"$root"}
	[[ $dest == /* && $dest == *"$suffix" && ${dest%"$suffix"} -ef $root ]]
}

detect_agent() {
	if managed "$1" "$2"; then enabled=1; fi
}

sync_link() {
	local source=$1 target=$2 path
	path="~/${target#"$HOME"/}"
	if managed "$source" "$target"; then
		[[ -e $source ]] || fail "Missing source for $path"
		echo "Linked  $path"
	elif [[ -e $target || -L $target || -L ${target%/*} ]]; then
		echo "Skip unmanaged  $path"
	else
		[[ -e $source ]] || fail "Missing source for $path"
		echo "Add link  $path"
		if ((!dry_run)); then
			mkdir -p "${target%/*}" || fail "Cannot create parent for $path"
			ln -s "$source" "$target"
		fi
	fi
}

sync_fzf() {
	local target="$HOME/.fzf.zsh" source="$root/configs/zsh/fzf.zsh"
	[[ -f $target && ! -L $target ]] || return 0
	grep -Fxq '# Fzf Custom Config' "$target" || return 0
	python3 - "$source" "$target" "$dry_run" <<'PY'
import os
from pathlib import Path
import shutil
import sys
import tempfile

source, target = map(Path, sys.argv[1:3])
def block(lines, path):
    markers = (b"# Fzf Custom Config", b"# End Fzf Custom Config")
    start, end = (
        [i for i, line in enumerate(lines) if line.rstrip(b"\r\n") == marker]
        for marker in markers
    )
    if len(start) != 1 or len(end) != 1 or start[0] >= end[0]:
        sys.exit(f"Error: invalid fzf markers in {path}")
    return slice(start[0], end[0] + 1)

original = target.read_bytes()
lines = original.splitlines(keepends=True)
src = source.read_bytes().splitlines(keepends=True)
lines[block(lines, target)] = src[block(src, source)]
updated = b"".join(lines)
if updated == original:
    print("Current  ~/.fzf.zsh")
else:
    print("Refresh managed block  ~/.fzf.zsh")
    if sys.argv[3] == "0":
        with tempfile.TemporaryDirectory(dir=target.parent) as folder:
            tmp = Path(folder) / target.name
            tmp.write_bytes(updated)
            shutil.copymode(target, tmp)
            if target.is_symlink() or target.read_bytes() != original:
                sys.exit("Error: ~/.fzf.zsh changed during update")
            os.replace(tmp, target)
PY
}

sync_configs() {
	# Load mappings from the updated checkout.
	# shellcheck source=lib/environment.sh
	source "$root/scripts/lib/environment.sh"
	# shellcheck source=lib/agents.sh
	source "$root/scripts/lib/agents.sh"
	local name source module enabled
	local zshrc p10k
	zshrc=$(environment_link_source "$root" .zshrc)
	p10k=$(environment_link_source "$root" .p10k.zsh)
	if managed "$zshrc" "$HOME/.zshrc" || managed "$p10k" "$HOME/.p10k.zsh"; then
		sync_link "$zshrc" "$HOME/.zshrc"
		sync_link "$p10k" "$HOME/.p10k.zsh"
		if managed "$zshrc" "$HOME/.zshrc"; then sync_fzf; fi
	fi
	for name in .tmux.conf .vimrc .config/nvim .config/ghostty; do
		source=$(environment_link_source "$root" "$name")
		if managed "$source" "$HOME/$name"; then
			sync_link "$source" "$HOME/$name"
		fi
	done
	for module in claude chatgpt; do
		enabled=0
		for_each_agent_link detect_agent "$root" "$module"
		if ((enabled)); then for_each_agent_link sync_link "$root" "$module"; fi
	done
}

main() {
	local upstream changes blocked=0
	upstream=$(git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null) ||
		fail "No upstream configured for the current branch."
	echo "Fast-forward from $upstream"
	changes=$(git status --porcelain --untracked-files=normal --ignore-submodules=dirty)
	if [[ -n $changes ]]; then
		if ((!dry_run)); then fail "Working tree is not clean. Commit or stash changes first."; fi
		echo "Blocked: commit or stash local changes first."
		blocked=1
	fi
	if ((!dry_run)); then
		git -c submodule.recurse=false -c merge.autoStash=false pull --ff-only --no-rebase --no-recurse-submodules
	fi
	sync_configs
	return "$blocked"
}

# Parse the whole entry point before Git can replace this script.
main; exit "$?"
