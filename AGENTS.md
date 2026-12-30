# AGENTS.md

## Project Overview

Personal dotfiles repository for managing shell, terminal, editor, and app configuration across macOS and Linux systems.

This repo is primarily a symlink-based config installer:
- source files live in `configs/`
- install script implementations live in `scripts/`
- shared app install lists live in `apps/`
- user files are linked into `$HOME`
- previous user files are moved into `backups/`

## Current Layout

```text
.
├── apps/
│   ├── base_lists.sh
│   ├── claude_lists.sh
│   └── chatgpt_lists.sh
├── scripts/
│   ├── brew.sh
│   ├── install.sh
│   ├── update.sh
│   ├── uninstall.sh
│   ├── check.sh
│   ├── for_claude.sh
│   └── lib/
│       ├── agents.sh
│       ├── environment.sh
│       ├── failures.sh
│       ├── hooks.py
│       ├── log.sh
│       └── run_output.py
├── configs/
│   ├── agents/       # shared Claude and Codex instructions and skills
│   ├── ghostty/
│   ├── tmux/
│   ├── vi/
│   │   ├── vim/
│   │   └── nvim/      # git submodule
│   └── zsh/
├── backups/
├── README.md
└── .gitmodules
```

## Commands

### Main entry points

```bash
./launcher.sh
./scripts/update.sh [--dry-run]
./scripts/install.sh all
./scripts/install.sh --apps <base|all> [all|formula|cask]
./scripts/install.sh --apps <claude|chatgpt>
./scripts/install.sh --conf <all|zsh|tmux|vim|neovim|ghostty|claude|chatgpt|agents>
./scripts/uninstall.sh all
./scripts/uninstall.sh --apps <base|all> [all|formula|cask]
./scripts/uninstall.sh --apps <claude|chatgpt>
./scripts/uninstall.sh --conf <all|zsh|tmux|vim|neovim|ghostty|claude|chatgpt|agents>
```

The optional mode filters only Base, even with `--apps all`. Only Claude and ChatGPT install RTK and initialize their respective hooks. Keep RTK and `im-select` on uninstall. Use `is_protected_brew_item` in `scripts/lib/environment.sh` for the Launcher, explicit selection validation and bulk removal. For installation, use `external_package_path` in `scripts/lib/environment.sh` after checking Homebrew. Leave external packages unchecked and reuse them even on explicit selection. In the Launcher uninstall grid, show protected dependencies and detected external installations as read-only. Exclude them from selection counts, Select All, previews and commands.

The Launcher defaults to `base` in Apps. Keep `claude` and `chatgpt` opt-in. Environment preselects missing configurations only. Uninstall lists only configurations with managed links and starts unchecked. Keep the link checks in `scripts/lib/environment.sh` consistent with the installer. Keep both assistants out of Environment and explicit package selections. Full app modules manage their own links. Use `--conf claude` or `--conf chatgpt` for individual links and `--conf agents` or `--conf all` for both sets. On macOS only remove the Ghostty cask if this checkout installed it.

Launcher Update uses `scripts/update.sh`. Preview stays offline. Require a clean working tree and a fast-forward pull without submodule recursion. Sync only enabled configurations, preserve foreign paths and backups, and skip app, plugin and hook installation. Test with a temporary HOME and a local Git upstream.

### Helper scripts

```bash
./scripts/brew.sh [all|formula|cask] [base|claude|chatgpt]
./scripts/check.sh
./scripts/for_claude.sh # compatibility shortcut
```

### Validation

```bash

bash -n launcher.sh
bash -n scripts/install.sh
bash -n scripts/uninstall.sh
bash -n scripts/update.sh
bash -n scripts/check.sh
bash -n scripts/lib/agents.sh
bash -n scripts/lib/environment.sh
bash -n scripts/lib/failures.sh
for file in scripts/brew.sh scripts/for_claude.sh apps/*_lists.sh; do bash -n "$file" || exit 1; done
./scripts/check.sh

# Optional, if installed
shellcheck -x -P SCRIPTDIR launcher.sh scripts/*.sh scripts/lib/*.sh apps/*.sh
shfmt -d launcher.sh scripts/*.sh scripts/lib/*.sh apps/*.sh
```

### Submodule setup

```bash
git submodule update --init --recursive
```

## Source To Target Mapping

These mappings are the core contract of the repo. When changing paths, update them consistently everywhere.

| Repo source | Home target |
| --- | --- |
| `configs/zsh/zshrc` | `~/.zshrc` |
| `configs/zsh/p10k.zsh` | `~/.p10k.zsh` |
| `configs/tmux/tmux.conf` | `~/.tmux.conf` |
| `configs/vi/vim/vimrc` | `~/.vimrc` |
| `configs/vi/nvim` | `~/.config/nvim` |
| `configs/ghostty` | `~/.config/ghostty` |
| `configs/agents/AGENTS.md` | `~/.claude/CLAUDE.md` and `~/.codex/AGENTS.md` |
| `configs/agents/skills/{commit,cpw,review-verification-protocol}` | Individual directories in `~/.claude/skills/` and `~/.agents/skills/` |

Preserve backup paths derived from the home targets.

Keep the shared Claude and Codex link list in `scripts/lib/agents.sh`. Link only the listed instruction file and individual skills. Credentials, runtime configuration, third-party packages, memories and sessions stay outside Git. Use `./scripts/check.sh` to test installation and restoration against a temporary home directory.

Backup location:
- repo backup directory: `backups/`

## High-Frequency Change Areas

Manage RTK and Dippy Bash hooks via `scripts/lib/hooks.py` (Python 3.8+). Run RTK initialization in a temporary home and merge only its generated Bash hook into `~/.claude/settings.json` or `~/.codex/hooks.json`. Protect linked instructions from writes. Preserve existing hooks, back up changes per home under `backups/{rtk-claude,rtk-codex,dippy}/`, and remove only managed entries on uninstall. Test with a temporary HOME and repo copy.

Keep live terminal log formatting in `scripts/lib/run_output.py`. Preserve command exit codes, interactive stdin and redirected output.

Use `scripts/lib/failures.sh` for batch install errors. Only the outermost caller prints the report. Test with mock Homebrew in `./scripts/check.sh`.

### 1. Config path changes

If you move or rename anything under `configs/`, check all of:
- `launcher.sh`
- `scripts/install.sh`
- `scripts/update.sh`
- `scripts/uninstall.sh`
- `README.md`
- `AGENTS.md`
- `.gitmodules` when `configs/vi/nvim` is involved

### 2. Neovim submodule changes

`configs/vi/nvim` is a git submodule.

The Neovim configuration is no longer actively updated in this repo.
Treat it as frozen unless the user explicitly asks for a submodule-related change.

If its path changes, you must update both:
- `.gitmodules`
- the git index gitlink entry

Useful checks:

```bash
git ls-files --stage | grep nvim
git submodule status
```

### 3. Backup behavior changes

If install/uninstall backup paths change, update both scripts and the documentation together.

### 4. Helper script changes

If files under `apps/` or `scripts/` are renamed or added, update:
- `README.md`
- `AGENTS.md`
- lint commands if needed

## Working Rules

### Shell style

- Use tabs for indentation in shell scripts.
- Keep shebangs as `#!/bin/bash` or `#!/usr/bin/env bash`.
- Preserve current script style unless there is a good reason to normalize more broadly.
- Prefer narrow edits over style churn.

### File handling

- Treat this repo as user-owned configuration.
- Do not remove or overwrite unrelated user changes.
- Keep backup behavior intact unless the task explicitly changes backup semantics.

### Repo-specific behavior

- `scripts/install.sh` should be rerunnable without mutating repo-owned config directories.
- `scripts/uninstall.sh` should only remove managed symlinks and restore backups conservatively.
- `ghostty`, `nvim`, and other directory symlinks need careful handling on macOS because `ln` can follow directory symlinks.

## Do Not Touch By Default

- Do not review or edit `configs/vi/nvim/` contents unless the user explicitly asks.
- Do not proactively modernize, refactor, or update the Neovim configuration.
- Do not change submodule contents when the task is only about path/layout/doc updates.
- Do not modify files under `$HOME` as part of a repo-only change unless the user explicitly asks to run install/uninstall behavior.
- Do not convert shell indentation away from tabs unless the file is already being reformatted intentionally.

## Done Criteria

For any path/layout/script change, the work is not complete until all relevant items below are true:

1. `bash -n scripts/install.sh` and `bash -n scripts/uninstall.sh` pass.
2. No docs still reference removed paths or old directory names.
3. If `configs/vi/nvim` was touched or moved:
   - `.gitmodules` is correct
   - `git submodule status` works
   - `git ls-files --stage` shows the correct gitlink path
4. If helper scripts changed, their paths in docs match the repo.

## Common Tasks

### Add a new managed config

1. Add files under `configs/<name>/`.
2. Update `scripts/install.sh` symlink and backup logic.
3. Update `scripts/uninstall.sh` restore logic.
4. Update `README.md` and `AGENTS.md`.

### Move a config directory

1. Move the files.
2. Update all path references in scripts and docs.
3. If a submodule is involved, update `.gitmodules` and the git index.
4. Run the validation commands.

### Add a brew package or app

Add `type:name[:tap]` entries to the relevant list and preserve the order of unrelated entries.

| Apps module | Source | Array |
| --- | --- | --- |
| Base | `apps/base_lists.sh` | `BASE_BREW_ITEMS` |
| Claude | `apps/claude_lists.sh` | `CLAUDE_BREW_ITEMS` |
| ChatGPT | `apps/chatgpt_lists.sh` | `CHATGPT_BREW_ITEMS` |

Keep the Ghostty cask with the Environment setup in `scripts/install.sh`.

Keep automatic single-package trust limited to the exact targets in `scripts/lib/environment.sh`. Use `brew untrust` without arguments for read-only discovery. Within enabled modules, preselect installed packages that need trust and run only their individual trust commands. Test with mock Homebrew, including installed casks that reject named lookups.

### Review this repo

Focus on:
- broken path migrations
- submodule consistency
- symlink idempotency
- backup/restore regressions
- stale documentation after layout changes
