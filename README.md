<h1 align="center">
  我的配置集合
</h1>

<h4 align="center">
  <a href="https://github.com/leisurelicht/.licht-config#zsh">Zsh</a>
  ·
  <a href="https://github.com/leisurelicht/.licht-config#tmux">Tmux</a>
  ·
  <a href="https://github.com/leisurelicht/.licht-config#vim--neovim">Vim&Neovim</a>
</h4>

<div align="center"><p>
    <a href="https://github.com/leisurelicht/.licht-config/pulse">
      <img alt="Last commit" src="https://img.shields.io/github/last-commit/leisurelicht/.licht-config?style=flat-square&logo=starship&color=8bd5ca&logoColor=D9E0EE&labelColor=302D41"/>
    </a>
    <a href="https://github.com/leisurelicht/.licht-config/blob/main/LICENSE">
      <img alt="License" src="https://img.shields.io/github/license/leisurelicht/.licht-config?style=flat-square&logo=starship&color=ee999f&logoColor=D9E0EE&labelColor=302D41" />
    </a>
    <a href="https://github.com/leisurelicht/.licht-config/issues">
      <img alt="Issues" src="https://img.shields.io/github/issues/leisurelicht/.licht-config?style=flat-square&logo=bilibili&color=F5E0DC&logoColor=D9E0EE&labelColor=302D41" />
    </a>
    <a href="https://github.com/leisurelicht/.licht-config">
      <img alt="Repo Size" src="https://img.shields.io/github/repo-size/leisurelicht/.licht-config?color=%23DDB6F2&label=SIZE&logo=codesandbox&style=flat-square&logoColor=D9E0EE&labelColor=302D41" />
    </a>
</div>

## What this repository does

- Manage shell, terminal, editor, and app configuration in one repo.
- Primarily for macOS, with partial Linux support.
- Includes:
  - Zsh configuration
  - Tmux configuration
  - Vim configuration
  - Neovim configuration based on [LazyVim](https://github.com/LazyVim/LazyVim)
  - Ghostty configuration
  - Personal Codex instructions, prompts and skills
  - Install and uninstall scripts
  - Install scripts under `scripts/` and shared app install lists under `apps/`

> Note: the Neovim configuration under `configs/vi/nvim` is no longer actively maintained in this repository.

## Maintenance status

- Active: `configs/zsh`, `configs/tmux`, `configs/vi/vim`, `configs/ghostty`, `configs/codex`, `apps/`, `scripts/`, `scripts/install.sh`, `scripts/uninstall.sh`
- Frozen: `configs/vi/nvim` (submodule)

## File structure

```text
.
├── backups
├── apps // shared app install lists
├── scripts // script implementations and shared shell libs
├── LICENSE
├── README.md
└── configs // tmux, vim, neovim, zsh, ghostty and codex configuration
```

## Quick Start

```bash
git clone --depth=1 https://github.com/leisurelicht/.licht-config.git
cd .licht-config
git submodule update --init --recursive

# start TUI launcher (recommended)
./launcher.sh

# or run scripts directly
./scripts/install.sh --conf zsh
./scripts/install.sh --apps base
```

## Usage

### Clone repository

```bash
git clone --depth=1 https://github.com/leisurelicht/.licht-config.git
cd .licht-config
git submodule update --init --recursive
```

### Launcher (recommended)

```bash
./launcher.sh
```

Choose `Install` or `Uninstall`, then select `Apps only`, `Environment only` or `All`. In the Launcher, `All` opens both selection screens with the defaults below. Press Space to toggle a component and `b` to change Base mode. Review the commands before confirming.

| Screen | Component | Selected by default | Installs |
| --- | --- | --- | --- |
| Apps | `base` | Yes | Common CLI tools and applications |
| Apps | `claude` | No | Claude Code, Dippy with a Bash hook, and RTK setup for Claude |
| Apps | `codex` | No | Codex CLI and desktop app, RTK setup for Codex, and personal config links |
| Environment | `zsh`, `tmux`, `vim` | Yes | Shell, multiplexer and editor configuration with dependencies |
| Environment | `neovim` | No | Neovim configuration and dependencies |
| Environment | `ghostty` | No | Ghostty configuration and the macOS cask |

### Command line

Base mode (`all`, `formula` or `cask`) filters only the Base list and defaults to `all`. For example, `--apps all formula` includes Base formulae and both complete assistant modules.

| Command | Scope |
| --- | --- |
| `./scripts/install.sh --apps base formula` | Base formulae only |
| `./scripts/install.sh --apps base cask` | Base casks only |
| `./scripts/install.sh --apps claude` | Claude module |
| `./scripts/install.sh --apps codex` | Codex module, including personal links |
| `./scripts/install.sh --apps all` | All three Apps modules, including both assistants |
| `./scripts/install.sh --conf codex` | Personal Codex links only |
| `./scripts/install.sh --conf all` | All Environment components plus the Codex links |
| `./scripts/install.sh all` | All apps and configurations, including optional components |

Use `./scripts/install.sh --dry-run --apps all` to preview the app installers. To uninstall a component, use the same arguments with `./scripts/uninstall.sh`.

Install continues after individual Homebrew failures. [The shared reporter](scripts/lib/failures.sh) combines package, tap, post-install and configuration errors into one report. The final screen counts top-level commands and lists failed packages with the failing step and diagnostic. A failed run exits with status 1. Uninstall stops on the first failed command.

### Assistant hooks

Base includes the RTK formula and leaves assistant settings alone. Selecting Claude or Codex ensures RTK is available even when Base is unchecked. [The hook helper](scripts/lib/hooks.py) requires Python 3.8+. It runs `rtk init` in a temporary home and imports just the generated Bash hook. This keeps RTK from writing through personal instruction links.

| Hook | Settings file | Backup directory |
| --- | --- | --- |
| RTK for Claude | `~/.claude/settings.json` | `backups/rtk-claude/<home-id>/` |
| RTK for Codex | `~/.codex/hooks.json` | `backups/rtk-codex/<home-id>/` |
| Dippy for Claude | `~/.claude/settings.json` | `backups/dippy/<home-id>/` |

Keep the backups until uninstall. Uninstall restores unchanged settings or removes only managed entries when other settings changed. It keeps the shared RTK package. Invalid JSON and symlinked settings require manual review.

### Claude

Selecting `claude` installs Claude Code and enables Dippy to approve matching Bash commands automatically through a `PreToolUse` hook. If you had already configured Dippy, uninstall leaves your hook and its package in place.

### Codex

Edit [configs/codex](configs/codex/) to version personal instructions, prompts and skills. Choose `codex` in Apps for a full installation. To manage just the links and backups on an existing setup, run the following commands from this checkout.

```bash
./scripts/install.sh --dry-run --conf codex
./scripts/install.sh --conf codex
./scripts/uninstall.sh --conf codex
```

| Source | Home link |
| --- | --- |
| `configs/codex/{AGENTS,RTK,prompts}.md` | Same filenames in `~/.codex/` |
| `configs/codex/commands/commit.md` | `~/.codex/commands/commit.md` and `~/.agents/commands/commit.md` |
| `configs/codex/skills/{git-commit,cpw}` | Individual directories in `~/.agents/skills/` |
| `configs/codex/skills/review-verification-protocol` | `~/.codex/skills/review-verification-protocol` |

Existing files and skill directories move to the ignored `backups/codex/` and `backups/agents/` trees. Reinstalling preserves the first backup. Uninstall restores it only when the link still points to this checkout.

The [link list](scripts/lib/codex.sh) leaves credentials, `config.toml`, history, memory and third-party skills on each machine. Keep project instructions in their own repositories. [Prompt examples](configs/codex/prompts.md) are for manual use.

### Zsh

#### Usage

- install

  ```bash
  ./scripts/install.sh --conf zsh
  ```

  - change terminal font to Hack Nerd Font
  - if you're using iTerm2, you can refer to the following configuration.

  ![image](https://user-images.githubusercontent.com/8042345/246595065-19313c00-7f70-4cf8-ba12-ba9b2a56ddb4.png)

- uninstall

  ```bash
  ./scripts/uninstall.sh --conf zsh
  ```

#### File structure

```text
└── configs/zsh
   ├── aliasrc // command aliasrc
   ├── export_env // environment
   ├── fzf.zsh // fzf configuration file
   ├── p10k.zsh // p10k configuration file
   └── zshrc // zsh configuration file
```

----

### Tmux

#### Preview

![image](https://user-images.githubusercontent.com/8042345/237138258-77ff0ece-31fe-4113-9cfe-cb742fe44685.png)

#### Usage

- install

  1. run install script

  ```bash
  ./scripts/install.sh --conf tmux
  ```

  2. run tmux and install tmux plugins

  ```bash
  tmux
  <C-b>I
  ```

  3. only install mini tmux config

  ```bash
  curl -o ~/.tmux.conf https://raw.githubusercontent.com/leisurelicht/.licht-config/master/configs/tmux/mini.conf
  ```


- uninstall

  ```bash
  ./scripts/uninstall.sh --conf tmux
  ```

#### File structure

  ```text
  configs/tmux
  ├── mini.conf // minimal tmux configuration
  └── tmux.conf // main tmux configuration
  ```

#### Common key mapping

- **C = Ctrl = Control**
- **pk = Prefix Key = \<Ctrl-b\>**

|  *  |     key     |                                                      description |
| :-: |    :--:     |                                                              --: |
| --> |   session   |                                                                  |
|     |    pk-d     |                                        detach the current client |
|     |    pk-w     |                                      choose a window from a list |
|     |    pk-r     |                                        reload tmux configuration |
|     |    pk-I     |                                             install tmux plugins |
|     |    pk-i     |                                              display window info |
| --> |   window    |                                                                  |
|     |     C-d     |                                        quit but not close client |
|     |    pk-c     |                                              create a new window |
|     |    pk-&     |                                          kill the current window |
|     |    pk-n     |                                           select the next window |
|     |    pk-p     |                                       select the previous window |
|     |    pk-f     |                                                search for a pane |
|     |  pk-number  |                                select a window based on a number |
|     |    pk-'     |                                select a window based on a number |
|     |    pk-,     |                                        rename the current window |
|     |    pk->     |                                              scroll preview left |
|     |    pk-<     |                                             scroll preview right |
| --> |    pane     |                                                                  |
|     |     C-d     |                                           close the current pane |
|     |    pk-x     |                                             kill the active pane |
|     |    pk-\\    |                                       create a pane horizontally |
|     |    pk-%     |                                       create a pane horizontally |
|     |  pk-&#124;  |                      create a pane horizontally on the far right |
|     |    pk-"     |                                         create a pane vertically |
|     |    pk--     |                                         create a pane vertically |
|     |    pk-_     |                      create a pane vertically on the very bottom |
|     |    pk-;     |                               move to the previously active pane |
|     |    pk-q     |                                    show the number for each pane |
|     |    pk-z     |                                             zoom the active pane |
|     |    pk-h     |                                 move the cursor to the left pane |
|     |    pk-l     |                                move the cursor to the right pane |
|     |    pk-j     |                                move the cursor to the below pane |
|     |    pk-k     |                                move the cursor to the above pane |
|     |    pk-H     |                                resize the current pane left by 5 |
|     |    pk-L     |                               resize the current pane right by 5 |
|     |    pk-J     |                                resize the current pane down by 5 |
|     |    pk-K     |                                  resize the current pane up by 5 |
|     |    pk-!     |                            move the current pane to a new window |
|     |    pk-o     |                      move to the next pane in the current window |
|     |    pk-{     |                         swap the active pane with the pane above |
|     |    pk-}     |                         swap the active pane with the pane below |
|     |  pk-Alt+o   |                              rotate through the panes in reverse |
|     |  pk-Ctrl+o  |                           rotate through the panes in clockwise  |
| --> |    Other    |                                                                  |
|     |    pk-t     |                                         show time in full screen |

----

### Vim && Neovim

> Note: `configs/vi/nvim` is kept for existing setups, but it is no longer actively updated in this repository.

#### Usage

- install

  1. install full version

  ```bash
  ./scripts/install.sh --conf vim
  ./scripts/install.sh --conf neovim
  ```

  2. only install mini vim

  ```bash
  curl -o ~/.vimrc https://raw.githubusercontent.com/leisurelicht/.licht-config/master/configs/vi/vim/mini
  ```

- uninstall

  ```bash
  ./scripts/uninstall.sh --conf vim
  ./scripts/uninstall.sh --conf neovim
  ```

#### File structure

```text
configs/vi
├── nvim
│  ├── ftplugin
│  ├── init.lua
│  ├── lazy-lock.json
│  ├── lua
│  └── plugin
└── vim
   ├── autoload
   ├── config
   ├── custom
   ├── extends
   ├── mini
   └── vimrc
```

### Ghostty

Select `ghostty` in Environment to link `configs/ghostty` to `~/.config/ghostty`. On macOS the installer also installs the Ghostty cask if needed. Uninstall restores the previous configuration and removes the cask only when this checkout installed it.

```bash
./scripts/install.sh --conf ghostty
./scripts/uninstall.sh --conf ghostty
```

### Helper scripts

[The Homebrew installer](scripts/brew.sh) reads the [Base](apps/base_lists.sh), [Claude](apps/claude_lists.sh) and [Codex](apps/codex_lists.sh) package lists. Use the main installer for complete module setup.

```bash
./scripts/brew.sh formula base
./scripts/for_claude.sh  # compatibility shortcut
./scripts/check.sh
```
