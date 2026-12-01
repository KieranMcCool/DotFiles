# DotFiles: a terminal-native dev workspace (tmux + nvim)

Shell, tmux and nvim configuration that replaces a VSCode workflow (coding agent, a few
terminals, Source Control, Run and Debug, MSSQL, Containers) with tmux + nvim: one tmux session
per project with the agent, shells and a main nvim; popups for containers, compose services, git
and SQL; VSCode-style debugging from the same `.vscode/launch.json` for Python, .NET (also in
containers) and JavaScript/Chrome; sessions that survive reboots. It runs on Fedora, Ubuntu, Arch
and Alpine, natively and on WSL2. The dotfiles only configure and check: **you install the
tools** (`dotfiles-doctor` tells you what is missing and how to install it on your distro).

**Keys: [docs/cheatsheet.md](docs/cheatsheet.md)** (also `<leader>?` in nvim, `prefix ?` in tmux).

**Guide with screenshots: [docs/workflow.html](docs/workflow.html)** (one self-contained page:
open it in a browser).

The long-form documentation lives in the header comment of each script or module; this README
summarises and ends every section with **Details:** pointing at them.

## Contents

- [Quick start](#quick-start)
- [First-time setup checklist](#first-time-setup-checklist)
- [The workflow](#the-workflow): [dev sessions](#dev-sessions-dev-dev-nvim) ·
  [tmux](#tmux-basics) · [nested tmux](#nested-tmux-over-ssh-f12) ·
  [persistence](#session-persistence) · [containers](#containers-prefix-d--leaderd) ·
  [compose menu](#compose-menu-prefix-c--leaderc) · [git](#git-prefix-g--leaderg) ·
  [SQL](#sql-scratch-prefix-s--leaders) · [debugging](#debugging) ·
  [agents](#coding-agents-claude-code--codex) · [clipboard](#clipboard)
- [Docker vs podman](#docker-vs-podman)
- [WSL2](#wsl2)
- [Configuration reference](#configuration-reference)
- [Repository layout](#repository-layout) · [Extending](#extending)
- [Troubleshooting](#troubleshooting)
- [Not yet verified on real hardware](#not-yet-verified-on-real-hardware)

## Quick start

```sh
git clone <this repo> ~/Documents/repos/DotFiles && cd ~/Documents/repos/DotFiles
./install.sh install      # run from the repo root: it links $PWD/...
./install.sh deps         # install the tools (sudo for packages); --dry-run to preview
dotfiles-doctor           # or ./install.sh doctor; --all-hints for every distro
dev                       # fzf picker over your git repos, or: dev ~/path/to/repo
```

`./install.sh install` symlinks `~/.bashrc`, `~/.bash_aliases`, `~/.zshrc`, `~/.tmux.conf`,
`~/.config/nvim` -> `nvim/`, every `bin/*` into `~/.bin/`, `~/.claude/scripts` and the Claude
skills/agents, installs the crontab and creates the untracked `*_private` rc files
(`bash/.bashrc_private`, ...) for machine-local settings. `./install.sh cleanup` removes the links.
Run `install` again whenever new scripts appear in `bin/`.

`./install.sh deps` (= `dotfiles-deps [system|user|all] [--groups core,editor,git,python,sql,containers,agents]
[--dry-run]`) installs the workflow's tools on fedora, ubuntu/debian, arch/manjaro and alpine: distro
packages (`system`, via sudo), GitHub release binaries where a distro lacks a tool or ships it too old
(nvim, tree-sitter, lazygit, lazydocker, go-sqlcmd), then per user (`user`, no sudo) the debugpy venv,
Claude Code, the plugins pinned in `nvim/lazy-lock.json`, the treesitter parsers and the Mason packages
(waits for them, `nvim/lua/myconfig/bootstrap.lua`). .NET, Chrome and Codex stay manual (doctor hints).
The `Dockerfile.*` images use it, so `bin/ephemeral-env.sh <distro>` starts a complete workspace on
docker or podman (picked like `dev-lazydocker`; `DEV_CONTAINER_ENGINE=docker|podman` forces one).
Container tools inside it have no engine: the host's engine socket isn't mounted.

`dotfiles-doctor` is read-only (never installs or starts anything). Exit 1 only when a **required**
tool (git, tmux >= 3.3, nvim >= 0.12, fzf, ripgrep) is missing or too old; optional tools are
grouped by workflow, each MISS with an install hint for your distro (and WSL notes on WSL).

## First-time setup checklist

- [ ] `./install.sh install`, then open a new shell (`~/.bin` and `~/.dotnet/tools` go on PATH; zsh
      sources the bashrc).
- [ ] `./install.sh deps` (or `--groups core,editor,...` for a subset), then `dotfiles-doctor`; install
      whatever else the workflows you use need.
- [ ] tmux: in an already running server `tmux source ~/.tmux.conf` once (after that `prefix r`).
- [ ] nvim: `:Lazy sync` (or `:Lazy restore` to pin `nvim/lazy-lock.json`); Mason installs ts_ls,
      html, lua_ls and pyright; nvim-treesitter builds parsers (needs the tree-sitter CLI >= 0.25 and
      a C compiler); `fd` for faster find_files. Check with `:checkhealth`.
- [ ] Git popup: lazygit (>= 0.43) and delta. Optional: plain `git` through delta too (commands in the
      header of `git/delta.gitconfig`).
- [ ] Containers: lazydocker; docker or podman. Podman: `systemctl --user enable --now podman.socket`
      (otherwise it is started per popup).
- [ ] SQL: psql and/or go-sqlcmd;
      `cp sql/connections.example.lua sql/connections_private.lua && chmod 600 sql/connections_private.lua`;
      Postgres passwords in `~/.pgpass`. Windows/Kerberos auth: mssql-tools18 + krb5 + `/etc/krb5.conf`
      (see the example file). Optional: `:MasonUninstall sqlls` (no longer used).
- [ ] Python: `python3 -m venv ~/.virtualenvs/debugpy && ~/.virtualenvs/debugpy/bin/pip install debugpy`
      (or point `DEBUGPY_PYTHON` at a python that has it).
- [ ] .NET: SDK 10+; `dotnet tool install -g EasyDotnet`;
      `dotnet tool install -g roslyn-language-server --prerelease`; new shell. Optional:
      `:MasonUninstall csharp-language-server` (replaced by Roslyn). Containers: run
      `dev-dncdbg-setup` once (needs network + docker/podman, ~2-3 minutes).
- [ ] JS/Chrome: node; `:MasonInstall js-debug-adapter` (or `VSCODE_JS_DEBUG_PATH`); google-chrome or
      chromium on PATH (or `CHROME_PATH`).
- [ ] Agents: Claude Code (`curl -fsSL https://claude.ai/install.sh | bash`) and/or Codex
      (`npm install -g @openai/codex`). On WSL2 install them inside the distro.
- [ ] Copy the example launch.json files you need into projects' `.vscode/`:
      `nvim/examples/python/launch.json`, `nvim/examples/dotnet/launch.json`.

## The workflow

### Dev sessions (`dev`, `dev-nvim`)

`dev [DIR]` opens a project as a tmux session, or returns to it if it already exists (attach
outside tmux, switch-client inside). No DIR: fzf picker over git repos found two levels deep under
`DEV_REPO_ROOTS`.

```
window 1 "work"                              window 2 "editor"
+---------------------------+-------------+  +-----------------------------------------+
|                           |  shell      |  | main nvim                               |
|  agent (claude / codex)   +-------------+  | --listen $XDG_RUNTIME_DIR/              |
|  ~65%                     |  shell      |  |          nvim-<session>.sock            |
+---------------------------+-------------+  +-----------------------------------------+
```

- `dev -d DIR` creates without attaching; `dev --no-agent DIR` leaves the agent pane a shell;
  `DEV_AGENT_CMD=codex dev` (or empty for none) picks the agent; `DEV_FZF_OPTS` tunes the picker.
- Session name = directory basename (`my.app` -> `my_app`); a clash with another project's session
  becomes `<name>-<parent dir>`. Renaming a session (`prefix $`) keeps working.
- `dev-nvim FILE[:LINE[:COL]]` opens files in the session's main nvim from any pane (starting it if
  you quit it) and switches to window 2; `dev-nvim --cmd 'EXCMD'` runs a command there. Tools use
  `dev-nvim` instead of the socket path (it owns the convention and the 107-byte socket limit).
- The agent pane is a shell with the agent typed into it, so quitting the agent leaves a shell.

**Details:** headers of `bin/dev`, `bin/dev-nvim`; "Dev sessions" block in `tmux/tmux.conf`.

### tmux basics

Prefix `C-Space` (fallback `C-a`), splits `prefix |` / `prefix -`, panes `prefix h/j/k/l` and
`C-h/j/k/l` straight across nvim splits and tmux panes (vim-tmux-navigator; in a shell `C-l` no
longer clears the screen). Copy mode `prefix Escape` with vi keys; copies go to the system
clipboard via OSC52. Machine-local settings: `~/.tmux.local.conf` (sourced last).

Popups (`prefix D/C/G/S`) run with the **tmux server's environment**, not your shell's: variables
they should see go in `~/.tmux.local.conf` as `set-environment -g NAME VALUE` (or live:
`tmux setenv -g NAME VALUE`). nvim's `<leader>D/C/G/S` forward nvim's own values.

**Details:** header of `tmux/tmux.conf`, `bin/tmux-popup`.

### Nested tmux over SSH (F12)

`F12` turns the local tmux off for the current session: every key, including the prefix and
`C-h/j/k/l`, goes to the program in the pane, i.e. to a tmux on the remote host. The local status
bar shows **KEYS OFF**; `F12` again turns it back on. A tmux started over SSH puts its status bar on
top, the local one stays at the bottom. F12 itself can't be sent through to the inner tmux; if your
terminal steals F12, rebind both tables (`root` and `off`) in `~/.tmux.local.conf`.

**Details:** "Nested tmux toggle" block in `tmux/tmux.conf`.

### Session persistence

Sessions are saved continuously (on structural changes and every 5 minutes while attached) and
restored when the tmux server starts: windows, layouts, cwds, the session's nvims (which reopen their
files) and agents (`claude --continue`, `codex resume --last`). Not restored: scrollback and programs
running in plain shells (servers, ssh, ...), which come back as shells in their cwd.

- After a reboot start with `tmux`, `dev` or `tmux start \; attach`: plain `tmux attach` does not
  start a server, so nothing would be restored.
- `dev-persist status` (snapshot, age, sessions), `dev-persist restore [--dry-run] [--file F]`,
  `dev-persist clear` (next start restores nothing). Files: `~/.local/state/dev-persist/` (snapshot
  `<server>.tsv` + `.prev`, log of automatic restores), nvim sessions in
  `~/.local/state/nvim/dev-sessions/`.
- A session closed just before the server died comes back (the snapshot is never written empty):
  `dev-persist clear`, or close it while others still run.
- nvim: closing every file window before `:qa` deletes its session (next start is clean);
  `DEV_NVIM_SESSION=0` turns nvim sessions off.
- Off: `set -g @dev_persist off` in `~/.tmux.local.conf`; skip one start: `DEV_PERSIST_NO_RESTORE=1 tmux`;
  restored agent command: `DEV_AGENT_RESTORE_CMD` (empty = shell).

**Details:** header of `bin/dev-persist`, `nvim/lua/myconfig/session.lua`.

### Containers (`prefix D` / `<leader>D`)

lazydocker in a popup, in the pane's directory (so it sees the compose project there), on the
engine `dev-container-engine` picks: docker if its daemon answers, else podman (see
[Docker vs podman](#docker-vs-podman)). lazydocker reads the repo's `lazydocker/<engine>/config.yml`,
not `~/.config/lazydocker` (use `DEV_LAZYDOCKER_CONFIG_DIR` for your own). `c` on a container or
service opens the compose menu. Under podman lazydocker's Services panel may stay empty or partial:
use the compose menu.

**Details:** headers of `bin/dev-lazydocker`, `bin/dev-container-engine`, `lazydocker/podman/config.yml`.

### Compose menu (`prefix C` / `<leader>C`)

fzf over the services of the current project's compose file (found from the pane's directory up
to the git root; `compose.override.*`, `.env`, `COMPOSE_FILE`, `COMPOSE_PROFILES` apply as for a plain
`docker compose` there). State and inactive profiles are shown, the preview shows ps + recent logs.
`Tab` multi-select, `alt-a` all, `Enter` picks an action (up/down/restart/stop/logs/exec, up-all,
down-all), shortcuts `alt-u/d/r/s/l/e`, `ctrl-r` reload, `Esc` quit. Works the same under docker and
podman. From a shell: `dev-compose up web`, `dev-compose logs api`, `dev-compose --print`,
`--services`, `-f FILE`, `--profile P`. Compose command: `docker compose` / `docker-compose` /
`podman compose` / `podman-compose`, override with `DEV_COMPOSE_CMD`. Note: `prefix C` replaces
tmux's customize-mode (still `prefix :` + `customize-mode`).

**Details:** header of `bin/dev-compose`.

### Git (`prefix G` / `<leader>G`)

lazygit in a popup for the pane's (nvim: the buffer's) repo, diffs rendered by delta with the
repo's `git/delta.gitconfig` (your `~/.gitconfig` is untouched). In the files panel `V` opens that
file's diff in diffview in the session's main nvim and `e` edits it there (both close the popup);
`Enter` stages hunks/lines, `d` / `x` discard, `|` cycles inline / side-by-side. In nvim:
`<leader>gd` working-tree diff, `<leader>gh` file history, `<leader>gH` repo history, `<leader>gq`
or `q` closes. Your `~/.config/lazygit/config.yml` is merged first, but lists such as
`customCommands` are replaced by the repo's: put personal custom commands in `lazygit/config.yml`.

**Details:** headers of `bin/dev-lazygit`, `lazygit/config.yml`, `git/delta.gitconfig`,
`nvim/lua/myconfig/plugins/git.lua`.

### SQL scratch (`prefix S` / `<leader>S`)

A new query file `$SQL_SCRATCH_DIR/<repo>/<yyyymmdd-hhmmss>_Query.sql` (default
`~/Documents/sql-scratch`) opens in a new tab of the session's SQL nvim in window `sql` (its own
nvim, started on demand). Files autosave; empty ones are deleted. `<leader>qr` runs the buffer (or
the visual selection), `<leader>qp` the paragraph, `<leader>qc` picks the connection,
`<leader>qf` / `<leader>qg` find / grep past queries, `<leader>qu` the dadbod-ui drawer;
`:SqlNew`, `:SqlConnect`, `:SqlFind`, `:SqlGrep`. Completion is schema-aware (vim-dadbod-completion;
there is no SQL LSP).

Connections: `sql/connections_private.lua` (or `$SQL_CONNECTIONS_FILE`), a Lua list of
`{ name, url (string or function), projects = { "<repo>" }, krb5_principal }`. A scratch buffer binds
to the connection listing its repo, else the only one, else you pick.

| URL (SQL Server) | Auth | Client (picked by the `sql/bin/sqlcmd` shim) |
|---|---|---|
| user in the URL | SQL auth | first sqlcmd on PATH (`$SQLCMD_GO`) |
| no user, no `authentication=` | Windows/Kerberos (`-E`) | ODBC sqlcmd, mssql-tools18 (`$SQLCMD_ODBC`) |
| `authentication=ActiveDirectory...` | Microsoft Entra | go-sqlcmd; `az login` for ActiveDirectoryDefault |

Kerberos: `:SqlKinit [principal]` (principal: argument, else the connection's `krb5_principal`, else
`$SQL_KRB5_PRINCIPAL`), `:SqlKlist` (ticket + SPN check for the buffer's server). Disable the shim with
`vim.g.sql_sqlcmd_shim = false`. The SQL nvim sees the tmux server's environment
(`KRB5CCNAME` / `KRB5_CONFIG` must be set before tmux starts, or `tmux setenv -g`).

**Details:** headers of `bin/dev-sql`, `nvim/lua/myconfig/sql.lua`, `sql/connections.example.lua`
(krb5.conf, Entra, WSL2), `sql/bin/sqlcmd`.

### Debugging

VSCode keys (`F5` start/continue, `Shift-F5` stop, `Ctrl-Shift-F5` restart, `F9` breakpoint,
`F10`/`F11`/`Shift-F11` step) plus `<leader>d...` (cheatsheet). nvim-dap + dap-ui (opens and closes
by itself; `<leader>dU` toggles that, `<leader>du` the panels, `<leader>dr` the REPL/console tray).

- **`.vscode/launch.json` is the source of truth**, re-read on every start. Start nvim at the
  project root (its cwd is `${workspaceFolder}`). Supported: comments/trailing commas,
  promptString/pickString inputs, `${env:X}`, `${file}`, `${command:pickProcess}`, `linux` blocks,
  `presentation`. Not supported: `command` inputs, `preLaunchTask` / `postDebugTask` (warns; build
  first).
- **Compounds**: listed as "NAME (compound)", start all configurations as concurrent sessions
  (mixed languages are fine). `Shift-F5` stops the whole compound only with `"stopAll": true`;
  `<leader>dT` always does; `<leader>ds` switches sessions; `<leader>dl` re-runs the last one.
- **F-keys in terminals**: inside tmux Shift-F5 / Ctrl-Shift-F5 / Shift-F11 arrive as F17 / F41 /
  F23 (mapped too). Windows Terminal takes F11 and Alt+Enter, GNOME Terminal F10/F11: unbind them
  or use `<leader>do` / `<leader>di`.

#### Python

F5 offers "Python: current file", "... (args)", "Python: attach to debugpy (host:port)" plus
launch.json; python buffers add `<leader>dn` (nearest test), `<leader>dN` (test class), `<leader>df`
(file); pytest/django/unittest detected. The adapter needs a python with debugpy
(`DEBUGPY_PYTHON`, `~/.virtualenvs/debugpy`, Mason's, `python3`); your program runs in the project
venv (`$VIRTUAL_ENV`, conda, `.venv`/`venv` walking up, ...) and needs no debugpy. Container:
`python -m debugpy --listen 0.0.0.0:5678` inside, publish `-p 127.0.0.1:5678:5678`, attach with
Local root = mounted host dir, Remote root = mount point.
**Details:** `nvim/lua/myconfig/dap_python.lua`, `nvim/examples/python/launch.json`.

#### .NET

easy-dotnet + Roslyn + dncdbg: `<leader>nd` debug a launchSettings profile, `<leader>na` attach,
`<leader>nb` build, `<leader>no` test runner, `<leader>nt`/`<leader>nT` run/debug a test,
`:Dotnet` palette; launch.json `coreclr` configs run on the same dncdbg (`DNCDBG_PATH` overrides).
`Shift-F5` kills a locally attached process, `<leader>nx` detaches instead. Known dncdbg 1.3.0 bug:
evaluating an unqualified static call (`Environment.GetEnvironmentVariable(...)`) ends the session;
fully qualify it (`System.Environment...`). The release dncdbg needs glibc >= 2.38 (Ubuntu 24.04+,
Debian 13; not Ubuntu 22.04 / Debian 12).
**Details:** `nvim/lua/myconfig/dotnet.lua`.

#### .NET in containers

1. Once: `dev-dncdbg-setup` (release builds for glibc >= 2.38 and alpine, plus a compat build for
   .NET 8/9 Debian 12 images, built in a container) into `~/.local/share/dncdbg`.
2. Optional: start the compose project with `dev-compose-debug` (= `compose up -d` plus a temporary
   overlay mounting the builds read-only at `/dbg`; `-s SERVICE`, `-- up -d --build`, any compose
   command). Without it nvim copies the debugger into the container on first attach.
3. `<leader>nc` (or F5 -> ".NET: attach to container"): pick the container (docker and podman), the
   .NET process is found, source paths are mapped from the bind mounts. `Shift-F5` **detaches**
   (the app keeps running); after a `dotnet watch` restart use `<leader>dl`.

Debug a **Debug** build (the compose dev stage): on Release images attach works but breakpoints do
not bind. VSCode's docker `pipeTransport` launch.json recipe works as-is
(`nvim/examples/dotnet/launch.json`).
**Details:** `nvim/lua/myconfig/dotnet_container.lua`, headers of `bin/dev-compose-debug`,
`bin/dev-dncdbg-setup`.

#### JavaScript / Chrome

vscode-js-debug: launch.json `chrome` / `node` (`pwa-*`) configs work unchanged, plus "Chrome:
launch (dedicated profile)" (asks for the URL; `DAP_CHROME_URL`), "Chrome: attach" (`DAP_CHROME_ADDRESS`
/ `DAP_CHROME_PORT`) and "Node: launch current file". Chrome always runs with a dedicated profile per
config (never your main one). Dev server in a container: `webRoot` = the host directory mounted in
it. A breakpoint in a lazily loaded route chunk is missed on the very first page load: press
Ctrl-Shift-F5 once the page is up. On WSL2 the browser is Windows Chrome (see [WSL2](#wsl2)).
**Details:** `nvim/lua/myconfig/dap_js.lua`.

### Coding agents (Claude Code / Codex)

The agent runs in the agent pane; nvim talks to it with the same keys for both agents:
`<leader>as` (visual: the selection; nvim-tree: file under the cursor or marked files),
`<leader>ab` (current file), `<leader>af` (focus the agent pane).

- **Claude Code** (claudecode.nvim): the main nvim runs the IDE server and `dev` sets
  `CLAUDE_CODE_AUTO_CONNECT_IDE=true` in the session, so claude connects by itself. Proposed edits
  open as a diff tab: `:w` / `<leader>aa` accept, `:q` / `<leader>ad` reject. After restarting the
  main nvim run `/ide` in claude. Other nvims: `:ClaudeCodeStart` or `NVIM_AGENT_BRIDGE=1`. A session
  created before this setup: `tmux set-environment -t =NAME CLAUDE_CODE_AUTO_CONNECT_IDE true` and
  restart claude.
- **Codex** (`DEV_AGENT_CMD=codex dev`): `<leader>as` / `<leader>ab` paste the reference (+ code) into
  codex's input as a bracketed paste, without submitting; type the question and Enter. Edits reload
  in nvim when you switch back. A paste while codex shows an approval prompt is dropped by codex.
  `vim.g.agent_bridge = "claude" | "paste"` forces a transport, `vim.g.agent_paste_code = false`
  sends only `path:lines`. A pre-existing session: `tmux set -t =NAME: @dev_agent codex`.

**Details:** `nvim/lua/myconfig/plugins/claude.lua`, `nvim/lua/myconfig/agent_paste.lua`,
`nvim/lua/myconfig/agent.lua`.

### Clipboard

Yanks go to the system clipboard. On a local desktop nvim uses wl-copy/xclip; over SSH, on WSL2,
without a native tool or with `NVIM_CLIPBOARD=osc52` it sends OSC52 to the terminal (through tmux).
The terminal must support OSC52 writes (Windows Terminal, alacritty, kitty, wezterm, foot, iTerm2;
**not** GNOME Terminal/VTE). `p` pastes nvim's own last yank (OSC52 reads hang in many terminals):
paste outside text with the terminal's paste key. A tmux started on the desktop and attached over SSH
keeps the desktop's `WAYLAND_DISPLAY`: set `NVIM_CLIPBOARD=osc52` there.

**Details:** `nvim/lua/myconfig/clipboard.lua`.

## Docker vs podman

| | docker | podman |
|---|---|---|
| Detection (`dev-container-engine`) | chosen when the CLI exists, is not the podman-docker shim, and `docker info` answers | chosen otherwise when installed; `DEV_CONTAINER_ENGINE=docker\|podman` forces either |
| API socket for lazydocker | the daemon's | `$XDG_RUNTIME_DIR/podman/podman.sock`: started per popup if missing (`systemctl --user start podman.socket`, else a temporary `podman system service`); permanent: `systemctl --user enable --now podman.socket` |
| `docker` calls inside lazydocker | docker | `lazydocker/podman-bin/docker` shim -> podman |
| Compose command | `docker compose`, else `docker-compose` | `podman compose`, else `podman-compose` (`DEV_COMPOSE_CMD` overrides) |
| lazydocker Services panel | works | empty/partial: use the compose menu (`prefix C`) |
| SELinux | `:z` on the `/dbg` overlay; ignored without SELinux support | rootless; `:z` relabels the dncdbg dir (`:Z`/`:z` on your own mounts) |
| .NET attach | `docker exec --user <uid of the app>` | same with `podman exec` |

`DEV_CONTAINER_ENGINE` is honoured by every wrapper (`dev-lazydocker`, `dev-compose`,
`dev-compose-debug`, `dev-dncdbg-setup`) and by nvim; for tmux popups set it with
`set-environment -g` (popups ignore your shell's value). `dev-container-engine --explain` shows the
decision; `dotfiles-doctor` shows it plus the podman.socket state.

## WSL2

Everything runs inside the distro as on native Linux. Caveats, with where they are documented:

- **Install every tool inside WSL** (node, claude, codex, dotnet, debuggers, sqlcmd, ...): Windows
  binaries leak in through `/mnt/c` on PATH and don't work; `dotfiles-doctor` flags them.
- **Keep repos on the Linux filesystem** (`~/...`), not `/mnt/c`: git, LSPs and file watching are slow
  or broken there.
- **systemd** (`[boot] systemd=true` in `/etc/wsl.conf`, then `wsl --shutdown`) for podman.socket and
  `XDG_RUNTIME_DIR`; without it nvim sockets fall back to `${TMPDIR:-/tmp}/nvim-dev-<uid>/`.
- **Containers**: Docker Desktop needs WSL integration for the distro; podman inside the distro works
  best with systemd. A Windows-side Podman Desktop machine is not auto-detected (export `DOCKER_HOST`,
  set `DEV_CONTAINER_ENGINE=docker`) and can't see distro paths (skip `dev-compose-debug`; nvim's copy
  fallback works). Docker Desktop ignores `:z`.
- **Keys**: Windows Terminal sends `C-Space` (as NUL) and supports OSC52; it takes F11 and Alt+Enter
  (unbind them). See the cheatsheet's WSL2 section.
- **Clipboard**: OSC52 is forced on WSL (no win32yank needed).
- **.NET**: dncdbg needs glibc >= 2.38 (Ubuntu 24.04+, not 22.04); attach only sees processes started
  in the same distro.
- **Chrome debugging**: js-debug stays in Linux and launches **Windows** Chrome/Edge with a profile in
  `%LOCALAPPDATA%\nvim-dap\chrome-profile\`. Use **mirrored networking** (`networkingMode=mirrored`
  in `%UserProfile%\.wslconfig`, then `wsl --shutdown`). NAT works through a Windows portproxy bound
  to the WSL gateway address (never `0.0.0.0`); nvim and `dotfiles-doctor` print the exact elevated
  PowerShell commands and flag a stale proxy. The dev server must listen on 127.0.0.1 or 0.0.0.0
  (not only `[::1]`). Details: WSL2 section of `nvim/lua/myconfig/dap_js.lua`.
- **SQL**: a SQL Server on the Windows host isn't `localhost` under NAT (mirrored, or the host IP).
  Kerberos: no domain join needed, `kinit` inside the distro; KDC and SQL FQDN must resolve (VPN:
  mirrored + `dnsTunneling=true`); clock skew after sleep (`sudo hwclock -s` or `wsl --shutdown`);
  Entra: `az login --use-device-code`. `SQL_SCRATCH_DIR` may point at `/mnt/c/...` to share queries.
- **Persistence**: `wsl --shutdown` counts as a reboot.
- Alpine: `apk add procps` (the `C-h/j/k/l` nvim detection uses `ps -t`).

## Configuration reference

Where to set things: shell rc / `~/.bashrc_private` for shells; `set-environment -g NAME VALUE` in
`~/.tmux.local.conf` for anything tmux popups or tmux-started nvims (main, SQL) must see.

| Name | Used by | Default / purpose |
|---|---|---|
| `DEV_REPO_ROOTS` | dev | `~/Documents/repos:~/repos:~/src:~/code:~/projects`; picker search roots |
| `DEV_AGENT_CMD` | dev | `claude` if installed; `codex`, or empty for no agent |
| `DEV_FZF_OPTS` | dev | extra fzf options for the picker |
| `DEV_SESSION`, `DEV_ROOT`, `DEV_NVIM_SOCKET` | set by dev | session env for tools (read-only) |
| `DEV_NVIM_SESSION` | nvim | `0` disables nvim session save/restore |
| `DEV_PERSIST_DIR` | dev-persist | `~/.local/state/dev-persist` |
| `DEV_PERSIST_NO_RESTORE` | tmux start | `1` = skip the automatic restore once |
| `DEV_AGENT_RESTORE_CMD` | dev-persist | command for restored agent panes (empty = shell) |
| `@dev_persist` (tmux option) | tmux.conf | `on`; `off` disables saving and restoring |
| `CLAUDE_CODE_AUTO_CONNECT_IDE` | claude | set to `true` in dev sessions |
| `NVIM_AGENT_BRIDGE` | nvim | `1` = run the Claude IDE server in this nvim too |
| `NVIM_CLIPBOARD` | nvim | `osc52` forces OSC52 copy |
| `DEV_CONTAINER_ENGINE` | container wrappers, nvim | `docker` / `podman`; default auto |
| `DEV_LAZYDOCKER_CONFIG_DIR` | dev-lazydocker | lazydocker config dir instead of `lazydocker/<engine>` |
| `DEV_COMPOSE_CMD` | dev-compose, dev-compose-debug | compose command (word-split) |
| `COMPOSE_FILE`, `COMPOSE_PROFILES` | dev-compose (+ `<leader>C` forwards them) | as for compose |
| `DNCDBG_CONTAINER_DIR` | dev-dncdbg-setup, dev-compose-debug, nvim | `~/.local/share/dncdbg` |
| `DNCDBG_VERSION` | dev-dncdbg-setup | `1.3.0` |
| `DNCDBG_PATH` | nvim, doctor | dncdbg binary for local .NET debugging |
| `DEBUGPY_PYTHON` | nvim, doctor | python with debugpy for the adapter |
| `VSCODE_JS_DEBUG_PATH` | nvim, doctor | js-debug instead of Mason's |
| `CHROME_PATH` | nvim, doctor | browser binary (on WSL2 a Windows `.exe`) |
| `DAP_CHROME_URL`, `DAP_CHROME_ADDRESS`, `DAP_CHROME_PORT` | nvim | Chrome launch URL / attach address / port (`9222`) |
| `DAP_CHROME_WSL*` | nvim (WSL2) | `DAP_CHROME_WSL=linux` keeps Linux Chrome; mode/host/ports/timeout: `dap_js.lua` |
| `SQL_SCRATCH_DIR` | dev-sql, nvim | `~/Documents/sql-scratch` |
| `SQL_CONNECTIONS_FILE` | nvim | `<repo>/sql/connections_private.lua` |
| `SQL_KRB5_PRINCIPAL` | nvim | default principal for `:SqlKinit` |
| `SQLCMD_ODBC`, `SQLCMD_GO`, `SQLCMD_KERBEROS_CLIENT` | sqlcmd shim | explicit clients; `-E` client (`odbc`) |
| `KRB5CCNAME`, `KRB5_CONFIG` | SQL nvim | Kerberos cache/config (tmux env) |
| `LG_CONFIG_FILE` | dev-lazygit | your lazygit config(s), merged before the repo's |
| `vim.g.dap_ui_auto` | nvim | dap-ui auto open/close (`<leader>dU`) |
| `vim.g.sql_scratch_autosave` | nvim | `false` = no autosave / empty-file cleanup |
| `vim.g.sql_sqlcmd_shim` | nvim | `false` = no sqlcmd shim |
| `vim.g.agent_bridge` | nvim | `"claude"` / `"paste"` forces the agent transport |
| `vim.g.agent_paste_agents` | nvim | `{ "codex" }`: agents that get pastes |
| `vim.g.agent_paste_code` | nvim | `false` = paste only `path:lines` |
| `vim.g.claude_diff_focus`, `vim.g.claude_diff_return` | nvim | `false` = don't jump to nvim / back to claude on diffs |

## Repository layout

| Path | What |
|---|---|
| `install.sh` | `install` / `cleanup` / `doctor` |
| `bin/` | `dev*`, `tmux-popup`, `dotfiles-doctor`, `dotfiles-deps` (+ older helpers: `Curl2*`, `*2bib`, `archive-folder*`, `md2x.sh`, `ephemeral-env.sh`); all linked into `~/.bin` |
| `lib/dev-container.sh` | shared helpers of the container wrappers (sourced, not linked) |
| `tmux/tmux.conf` | tmux config |
| `nvim/` | nvim config: `init.lua`, `lua/myconfig/*.lua` (modules), `lua/myconfig/plugins/<area>.lua` (lazy.nvim specs, auto-imported), `examples/` (launch.json), `lazy-lock.json` |
| `lazygit/`, `git/delta.gitconfig` | git popup config |
| `lazydocker/` | per-engine lazydocker configs + podman `docker` shim |
| `sql/` | connections example, `bin/sqlcmd` shim |
| `bash/`, `zsh/`, `cron/` | shell rc files, crontab |
| `claude/` | Claude Code skills, agents, ticket scripts |
| `docs/` | `cheatsheet.md`, `check-cheatsheet`, `workflow.html` (illustrated guide) |
| `Dockerfile.*` | distro images (alpine, fedora, manjaro, ubuntu) for `bin/ephemeral-env.sh` (docker or podman); deps via `bin/dotfiles-deps` |

## Extending

- New tool: a row in `TOOLS` + `HINT[...]` in `bin/dotfiles-doctor` (header explains).
- New popup: a `bind` with `bin/tmux-popup` in `tmux/tmux.conf` + `require("myconfig.popups").open()`
  in nvim.
- New debug adapter: see the EXTENSION CONTRACT in `nvim/lua/myconfig/dap.lua`.
- New plugin area: `nvim/lua/myconfig/plugins/<area>.lua` returning lazy.nvim specs.
- New or changed keys: update `docs/cheatsheet.md` and run `docs/check-cheatsheet` (one backtick
  span per key; exit 1 lists keys missing from the sheet and sheet keys bound nowhere).

## Troubleshooting

First steps: `dotfiles-doctor`, `:checkhealth`, `:Lazy`, `:Mason`, `:DapShowLog`, `dev-persist status`.

| Symptom | Fix |
|---|---|
| The prefix does nothing | terminal/SSH swallows `C-Space`: use `C-a`; old server: `tmux source ~/.tmux.conf` |
| `prefix D/G` popup missing or "command not found" | `./install.sh install` (links `~/.bin/dev-*`), `prefix r` |
| Popup ignores `DEV_CONTAINER_ENGINE` from your shell | `tmux setenv -g DEV_CONTAINER_ENGINE podman` (or `~/.tmux.local.conf`) |
| podman: lazydocker shows no compose services | use `prefix C`; socket errors: `systemctl --user enable --now podman.socket` |
| Shift-F5 / F11 do nothing | the terminal binds them, or check what arrives (tmux: F17/F23); use `<leader>dt` / `<leader>di` |
| `dev-nvim`: socket accepts but does not answer | the main nvim waits at a prompt: answer it in window 2 |
| Claude doesn't see nvim | `/ide` in claude (after restarting nvim, or when two nvims serve the same tree) |
| Codex paste refused / lost | codex must be running and not at an approval prompt |
| nvim reopens old files after `:qa` | close all file windows before `:qa`, or `DEV_NVIM_SESSION=0` |
| A closed session came back after reboot | `dev-persist clear` (or close it while other sessions run) |
| Nothing restored after reboot | you ran `tmux attach`: use `tmux`, `dev` or `tmux start \; attach` |
| `GLIBC_2.38 not found` (dncdbg) | newer distro (Ubuntu 24.04+); containers: `dev-dncdbg-setup` compat build |
| .NET container breakpoints never bind | Release build: debug a Debug build |
| Kerberos "Login failed for user ''" | go-sqlcmd ran instead of the ODBC sqlcmd: install mssql-tools18, `:SqlKlist` |
| Chrome breakpoint in a lazy route not hit on first load | `Ctrl-Shift-F5` once the page is up |
| `~/.claude/skills` is a whole-dir symlink into the repo | older setup: install.sh then writes links inside the repo; replace it with a real directory |

## Not yet verified on real hardware

Everything was tested on a Fedora machine with isolated tmux servers and nvim instances; these were
simulated, stubbed or not reachable there. Please tick them off:

- [ ] **Reboot** (#18): a real reboot restores sessions, nvims and agents (only `kill-server` was
      tested).
- [ ] **WSL2 overall**: `dev`, popups, persistence after `wsl --shutdown`, OSC52 clipboard and
      `C-Space` in Windows Terminal (#2, #3, #5), podman/Docker Desktop and .NET container attach on
      WSL2 (#6, #11).
- [ ] **WSL2 Chrome** (#19, tested with a fake WSL environment): (1) `dotfiles-doctor` shows
      `chrome OK <ver> (Windows chrome.exe)` and the right networking mode; (2) mirrored: F5 opens a
      **visible** Windows Chrome with profile `%LOCALAPPDATA%\nvim-dap\chrome-profile\<name>`, a
      breakpoint hits, Shift-F5 closes it; (3) NAT: F5 prints the netsh / `New-NetFirewallRule`
      commands; after running them (elevated) F5 attaches and hits, Shift-F5 closes Chrome; after a
      Windows reboot doctor flags the stale portproxy; (4) a second concurrent launch gets port 9223
      and profile `<name>-2`; (5) a WSL dev server is reachable from Windows Chrome at localhost;
      (6) doctor with `appendWindowsPath=false` and on an old WSL without `wslinfo`.
- [ ] **Kerberos / Entra** (#20): against a real AD + SQL Server: `:SqlKinit`, `:SqlKlist`, a query,
      and `select auth_scheme from sys.dm_exec_connections where session_id = @@SPID` -> `KERBEROS`;
      Entra with `az login` against Azure SQL.
- [ ] **Codex** (#21, tested with a fake): `DEV_AGENT_CMD=codex dev`, `<leader>as` on a selection
      once; restore after reboot (`codex resume --last`).
- [ ] **Visible Chrome on native Linux** (#15, tests ran headless): F5 opens a window with the
      dedicated profile.
- [ ] **Real lazygit / lazydocker / delta popups** (#6, #7, #22 used stubs or scratch binaries):
      `prefix G` with `V` / `e` hand-offs and delta, `prefix D` on docker and on podman, `c` -> compose
      menu from lazydocker.
- [ ] **.NET Release images** (#11, documented limitation, not a bug to verify): attach works but
      breakpoints don't bind; expect that.
- [ ] **shellcheck / distro smoke**: shellcheck (warning level) now runs clean over all workflow
      scripts except pre-existing benign warnings in `bin/dev` and `bin/dev-persist`; the Alpine /
      Ubuntu container smoke of the WSL-related doctor code (#19) was not run.
