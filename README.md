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
  - Shared Claude and Codex instructions and skills
  - Install, update and uninstall scripts
  - Install scripts under `scripts/` and shared app install lists under `apps/`

> Note: the Neovim configuration under `configs/vi/nvim` is no longer actively maintained in this repository.

## Maintenance status

- Active: `configs/zsh`, `configs/tmux`, `configs/vi/vim`, `configs/ghostty`, `configs/agents`, `apps/`, `scripts/`, `scripts/install.sh`, `scripts/update.sh`, `scripts/uninstall.sh`
- Frozen: `configs/vi/nvim` (submodule)

## File structure

```text
.
├── backups
├── apps // shared app install lists
├── scripts // script implementations and shared shell libs
├── LICENSE
├── README.md
└── configs // tmux, vim, neovim, zsh, ghostty and shared agent configuration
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

On macOS, Base includes `im-select` as a formula. Vim and Neovim also install it if missing, even when Base is skipped. The interactive Launcher uses it when available to switch to the ABC keyboard layout at startup. If the command fails, it tries U.S.

Choose [Update](#update-configurations) to refresh enabled configurations. For `Install` or `Uninstall`, select `Apps only`, `Environment only` or `All`. In the Launcher, `All` opens both selection screens with the defaults below. Press Space to toggle a component and `b` to change Base mode. Selecting a module expands its package list. Deselecting it collapses the list and preserves your picks for this session. The Apps screen checks Homebrew and local installs when opened (● Homebrew, ◐ external, ○ missing, ? unknown). Claude and ChatGPT share RTK. Preview groups selected packages by module, counts shared RTK once and lists selected Environment configurations by name. Use ↑/↓ to page through long lists, `c` to inspect commands and configuration paths, ← to edit, or Enter to continue to confirmation.

For installation or removal, highlight Base, Claude or ChatGPT and press `p` to enable that module and edit its grid. Use arrows to move, Space to toggle a package, `a` to select or clear all selectable packages in that module, and Enter to return. Mode changes preserve picks. Only visible selections are processed, and an empty selection skips the module.

- Install preselects missing packages and installed packages marked `! Trust only` in enabled modules. For the latter, confirmation runs only the individual `brew trust` command. Press `c` in Preview to review the exact commands. Module rows show how many packages need trust within the current filter, even when collapsed. This count includes unchecked packages. Enable Claude to include Dippy.
- Base, Claude and ChatGPT mark packages as `External` when Homebrew has no record but a matching executable is on `PATH` or a known app bundle exists in `/Applications` or `~/Applications`. This includes system commands. Claude Code and Codex use the CLI commands `claude` and `codex`. Homebrew records take precedence.
- Install leaves external packages unchecked. Selecting one manually, using Select All or running the CLI keeps the existing copy without tapping, trusting or reinstalling. Selected RTK and Dippy integrations can still configure hooks. On macOS, Environment also reuses external commands shared with Base, including `im-select` for Vim and Neovim.
- Uninstall starts with **nothing checked**. Base, Claude and ChatGPT show read-only items with `[-]`. `Protected` identifies `im-select` in Base and RTK in Claude and ChatGPT. External items are also read-only during removal.
- Space and Select All skip read-only items. Only removable items count toward the selection total and only checked packages appear in the uninstall preview and command. Uninstall checks full Homebrew lists so a rejected lookup by name cannot silently skip a package. An inventory or removal error stops the uninstall and reports failure.
- Module and full uninstalls keep RTK and `im-select` so assistant hooks and editor integrations can still use them. If an explicit CLI selection includes either package, the uninstaller rejects the entire selection before removing anything.
- Direct CLI calls without a package list still apply to the entire mode. For example, `./scripts/uninstall.sh --apps base all formula:wget,cask:obsidian` limits removal to those two packages.

| 快捷键 | 操作 |
| ------- | ----- |
| `Space` | 勾选或取消 |

Environment uses [this checkout’s symlinks](scripts/lib/environment.sh) to determine configuration status, independently of Homebrew. Install preselects missing configurations (○), including Neovim and Ghostty. Installed (●), partial Zsh (◐) and existing personal or third-party configurations (◇) start unchecked. Uninstall shows only configurations with managed links and starts unchecked. With Apps selected, you can continue without choosing an Environment item.

| Screen | Component | Selected by default | Installs |
| --- | --- | --- | --- |
| Apps | Base | Yes | Common CLI tools and applications |
| Apps | Claude | No | Claude Code, Dippy with a Bash hook, and RTK setup for Claude |
| Apps | ChatGPT | No | Codex CLI, ChatGPT desktop app and RTK setup for Codex |
| Environment | `zsh`, `tmux`, `vim` | If missing on install | Shell, multiplexer and editor configuration with dependencies |
| Environment | `neovim` | If missing on install | Neovim configuration and dependencies |
| Environment | `ghostty` | If missing on install | Ghostty configuration and the macOS cask |

### Update configurations

Choose **Update** in the Launcher. Preview lists the configured upstream and current local targets without fetching. Confirm to fast-forward the current branch and sync the enabled configurations. The CLI equivalents are:

```bash
./scripts/update.sh --dry-run
./scripts/update.sh
```

Use a clean checkout with an upstream. Commit or stash local changes first. If the branches diverge, Git stops before syncing. The pull updates the entire checkout, including scripts, without updating submodules. Use a trusted upstream.

- Existing links pick up new content directly. Restart the relevant shell or app to reload it.
- A managed link enables its group. Missing Zsh or assistant links are filled in for enabled groups. Existing personal files and other links are preserved.
- With a managed `~/.zshrc`, Python 3 refreshes only the marked block in a regular `~/.fzf.zsh`. Fix malformed markers before retrying. A sync failure leaves any completed fast-forward in place.
- Update leaves Homebrew, plugins, hooks and install backups alone.

### Command line

The `chatgpt` module includes the ChatGPT desktop app and Codex CLI. Use `./scripts/install.sh --apps chatgpt all cask:codex` for just the CLI.

Base mode (`all`, `formula` or `cask`) filters only the Base list and defaults to `all`. For example, `--apps all formula` includes Base formulae and both complete assistant modules.

| Command | Scope |
| --- | --- |
| `./scripts/install.sh --apps base all formula:wget,cask:obsidian` | Only the listed Base packages |
| `./scripts/install.sh --apps base formula` | Base formulae only |
| `./scripts/install.sh --apps base cask` | Base casks only |
| `./scripts/install.sh --apps claude all formula:dippy` | Dippy and its Claude hook only |
| `./scripts/install.sh --apps chatgpt all cask:chatgpt` | ChatGPT only |
| `./scripts/install.sh --apps claude` | Claude module, including personal links |
| `./scripts/install.sh --apps chatgpt` | ChatGPT module, including personal links |
| `./scripts/install.sh --apps all` | All three Apps modules, including both assistants |
| `./scripts/install.sh --conf claude` | Personal Claude links only |
| `./scripts/install.sh --conf agents` | Personal links for both assistants |
| `./scripts/install.sh --conf chatgpt` | Personal Codex links only |
| `./scripts/install.sh --conf all` | All Environment components plus Claude and Codex links |
| `./scripts/install.sh all` | All apps and configurations, including optional components |

Use `./scripts/install.sh --dry-run --apps all` to preview the app installers. To uninstall a component, use the same arguments with `./scripts/uninstall.sh`.

The Launcher [Run panel](scripts/lib/run_output.py) keeps progress, command counts and the current command above a scrolling log area. Resizing the terminal recenters the panel and redraws recent logs without restarting the command. During execution, press ↑ to browse earlier output (`History`) while commands keep running. Press ↓ to reach the bottom and resume following new output (`Live`). Other input goes to the command with terminal echo disabled. After the run finishes, use ↑/↓ to scroll through all commands and their output. Press Enter to exit and delete the temporary log. Redirected output, dumb terminals and systems without Python 3 use the original command output.

The log divider shows live `WARN` and `ERROR` totals across all commands, even while you browse history or filter the log. Each message counts once, regardless of line wrapping. Command status markers and the final failure report do not increase the totals.

Press `Ctrl+F` during execution or on the finished screen to switch between `All logs` and `Warnings + errors`. The filter follows you across commands and keeps the full log available. It includes warning and error messages, their continuation lines and the failure report. Common interactive prompts stay visible during execution. Switch back to `All logs` for unlabelled tool output.

The Run history groups output by command and shows elapsed time and the exit code for failures. Set `LOG_SHOW_TIME=0` to hide timestamps, `LOG_THEME=minimal` for compact labels, or `NO_COLOR=1` for plain log text.

Install continues after individual Homebrew failures. [The shared reporter](scripts/lib/failures.sh) combines package, tap, post-install and configuration errors into one report. The final screen counts top-level commands and lists failed packages with the failing step and diagnostic. A failed run exits with status 1. Uninstall stops on the first failed command.

### Assistant hooks

Only Claude and ChatGPT include the RTK formula. Base leaves assistant settings alone. Selecting RTK in Claude or ChatGPT configures its hook for that assistant. Selecting Dippy manages its Claude hook. Package selections (including the Launcher grid) leave personal links and unrelated hooks alone. Use `--conf claude` or `--conf chatgpt` for links, or omit the package list for full module setup or removal. [The hook helper](scripts/lib/hooks.py) requires Python 3.8+. It runs `rtk init` in a temporary home and imports just the generated Bash hook. This keeps RTK from writing through personal instruction links.

| Hook | Settings file | Backup directory |
| --- | --- | --- |
| RTK for Claude | `~/.claude/settings.json` | `backups/rtk-claude/<home-id>/` |
| RTK for Codex | `~/.codex/hooks.json` | `backups/rtk-codex/<home-id>/` |
| Dippy for Claude | `~/.claude/settings.json` | `backups/dippy/<home-id>/` |

Keep the backups until uninstall. Uninstall restores unchanged settings or removes only managed entries when other settings changed. It keeps the shared RTK package. Invalid JSON and symlinked settings require manual review.

### Claude

Selecting `claude` installs Claude Code and enables Dippy to approve matching Bash commands automatically through a `PreToolUse` hook. If you had already configured Dippy, uninstall leaves your hook and its package in place.

### Shared Claude and Codex configuration

Edit [configs/agents](configs/agents/) once to update both assistants. Full `--apps claude` and `--apps chatgpt` installations each link their own instructions and skills. Uninstalling one leaves the other assistant's links intact.

Use `--conf agents` to manage both sets of links without changing apps or hooks. Substitute `claude` or `chatgpt` to target just one assistant.

```bash
./scripts/install.sh --dry-run --conf agents
./scripts/install.sh --conf agents
./scripts/uninstall.sh --conf agents
```

| Source | Home link |
| --- | --- |
| `configs/agents/AGENTS.md` | `~/.claude/CLAUDE.md` and `~/.codex/AGENTS.md` |
| `configs/agents/skills/{commit,cpw,review-verification-protocol}` | Individual directories in `~/.claude/skills/` and `~/.agents/skills/` |

For Git commits, invoke `/commit` in Claude Code or `$commit` in Codex.

Existing files and skill directories move to the ignored `backups/claude/` tree for Claude and `backups/codex/` or `backups/agents/` for Codex. Reinstalling preserves the first backup. Uninstall restores it only when the link still points to this checkout.

The [link list](scripts/lib/agents.sh) leaves credentials, `config.toml`, history, memory and third-party skills on each machine. Keep project instructions in their own repositories.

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

[The Homebrew installer](scripts/brew.sh) reads the [Base](apps/base_lists.sh), [Claude](apps/claude_lists.sh) and [ChatGPT](apps/chatgpt_lists.sh) package lists. Use the main installer for complete module setup.

The installers grant [Homebrew trust](https://docs.brew.sh/Tap-Trust) only for these individual items.

| Component | Type | Package |
| --- | --- | --- |
| Base | Cask | `alexstrnik/browserino/browserino` |
| Base | Cask | `wxtsky/tap/codeisland` |
| Base | Cask | `lihaoyun6/tap/quickrecorder` |
| Claude | Formula | `ldayton/dippy/dippy` |
| Base, Vim and Neovim on macOS | Formula | `daipeihust/tap/im-select` |

The Apps installer checks the installed inventory against the read-only output of `brew untrust` without arguments. For installed packages explicitly listed as untrusted, it grants trust without reinstalling, upgrading or configuring hooks. If the trust query fails, the Launcher warns and disables affected installed packages with a `?` mark, even during Select All. The CLI reports these packages as failures, skips their hooks and continues with other packages. Missing packages receive trust before installation. Dry runs and uninstall leave trust unchanged. If a trust request fails, the installer skips that package, reports the error and continues with the remaining items.

```bash
./scripts/brew.sh formula base
./scripts/for_claude.sh  # compatibility shortcut
./scripts/check.sh
```
