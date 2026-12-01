# Keymap cheatsheet (tmux + nvim)

Every custom key of the dev workspace. Workflow docs: [README](../README.md).

- **prefix** = `C-Space` (fallback `C-a`; press it twice to send it through to the program).
- **nvim leader** = Space. nvim keys are written in nvim notation (`<leader>dd`, `<S-F5>` =
  Shift-F5, `<C-S-F5>` = Ctrl-Shift-F5).
- In nvim, `<leader>?` opens this file and `<leader>fk` searches every mapped key with its
  description (buffer-local ones too). In tmux, `prefix ?` lists the keys with notes.
- The sources are the truth: `docs/check-cheatsheet` diffs this file against `tmux/tmux.conf`
  and the nvim config.

## tmux

| Keys | Action | Notes |
|------|--------|-------|
| `prefix C-Space` `prefix C-a` | send a literal C-Space / C-a | `C-a` `C-a` = readline line start |
| `prefix \|` | split left/right | keeps the pane's cwd |
| `prefix -` | split top/bottom | keeps the pane's cwd |
| `prefix c` | new window | keeps the pane's cwd |
| `prefix h` `prefix j` `prefix k` `prefix l` | select pane | wraps at the edges |
| `prefix H` `prefix J` `prefix K` `prefix L` | resize pane by 5 | repeatable (hold the key) |
| `prefix C-h` `prefix C-l` | previous / next window | repeatable |
| `C-h` `C-j` `C-k` `C-l` | move between nvim splits and tmux panes | vim-tmux-navigator; in a shell `C-l` no longer clears (use `clear`) |
| `prefix 1` `prefix 2` | window 1 (agent + shells) / 2 (main nvim) | in a `dev` session |
| `prefix Escape` | copy mode | vi keys, see below |
| `prefix p` | paste the tmux buffer | system paste = the terminal's paste key |
| `prefix r` | reload `~/.tmux.conf` | |
| `F12` | turn this tmux's keys off / on | nested tmux over SSH; status bar shows KEYS OFF; per session |
| `prefix D` | containers popup (lazydocker) | docker or podman |
| `prefix C` | compose services menu (dev-compose) | replaces tmux's customize-mode (`prefix :` then `customize-mode`) |
| `prefix G` | git popup (lazygit + delta) | lazygit keys below |
| `prefix S` | new SQL scratch query | window `sql`, not a popup |
| `prefix ?` | list keys (with notes) | tmux default |

Copy mode (vi): `v` begin selection, `C-v` rectangle toggle, `y` or `Enter` copy (to the system
clipboard via OSC52) and leave, mouse drag copies on release, `C-h` `C-j` `C-k` `C-l` still move
between panes. Defaults replaced by this config: `prefix "` / `prefix %` (splits: use `|` / `-`),
`prefix D` (choose-client), `prefix C` (customize-mode), `prefix p` (previous window: use
`prefix C-h`).

## Dev session commands (shell)

| Command | Action |
|---------|--------|
| `dev` / `dev DIR` | open or return to the project's dev session (no DIR: fzf picker over git repos) |
| `dev -d DIR` | create the session without attaching |
| `dev --no-agent DIR` | no agent in the agent pane |
| `DEV_AGENT_CMD=codex dev` | Codex instead of Claude in the agent pane |
| `dev-nvim FILE:LINE:COL` | open a file in the session's main nvim (starts it if needed) |
| `dev-nvim --cmd 'DiffviewOpen'` | run an Ex command in the main nvim |
| `dev-persist status` | saved sessions (snapshot file, age) |
| `dev-persist restore --dry-run` | what a restore would bring back (`restore` does it) |
| `dev-persist clear` | next tmux start restores nothing |
| `dev-compose` | the compose menu in a shell (`dev-compose up web`, `logs`, `--print`, ...) |
| `dev-compose-debug` | `compose up -d` with the .NET debugger mounted at /dbg |
| `dev-dncdbg-setup` | once: fetch/build the dncdbg builds for container attach |
| `dev-container-engine --explain` | which engine (docker/podman) the wrappers use and why |
| `dotfiles-doctor` | check installed tools, print install hints (`--all-hints`) |

## nvim: files, search, buffers, terminal

| Keys | Action | Notes |
|------|--------|-------|
| `<C-b>` | open + focus the file tree | nvim-tree |
| `<C-q>` `<leader>bc` | close the file tree | |
| `<C-p>` `<leader>ff` | find files | Telescope |
| `<C-S-p>` | command palette | terminal-dependent key; else `:Telescope commands` |
| `<leader>fg` | live grep | needs ripgrep |
| `<leader>fb` | buffers | |
| `<leader>fh` | help tags | |
| `<leader>fk` | search keymaps | every mapped key with its description |
| `<leader>?` | this cheatsheet | read-only tab, `:q` closes |
| `<Tab>` `<S-Tab>` | next / previous buffer | normal mode |
| `<leader>bd` | delete buffer | |
| `<C-t>` | toggle terminal | normal and terminal mode (toggleterm) |
| `<Esc>` | terminal: back to normal mode | terminal mode |
| `<leader>tf` `<leader>th` `<leader>tv` | floating / horizontal / vertical terminal | |
| `<leader>ts` | terminal in a split | |
| `<C-h>` `<C-j>` `<C-k>` `<C-l>` | move between splits (and on into tmux panes) | |

nvim-tree defaults worth knowing: `a` create, `r` rename, `d` delete, `m` mark (for `<leader>as`),
`H` toggle dotfiles, `I` toggle git-ignored, `g?` help.

## nvim: LSP and completion

| Keys | Action | Notes |
|------|--------|-------|
| `gd` | go to definition | |
| `gD` | go to declaration | |
| `<leader>ca` | code action | nvim default: `gra` |
| `<leader>rn` | rename | nvim default: `grn` |
| `<leader>lf` | format buffer | |
| `K` | hover | nvim default |
| `grr` `gri` | references / implementation | nvim defaults |
| `[d` `]d` | previous / next diagnostic | nvim defaults |
| `<C-s>` | signature help | insert mode, nvim default |
| `<Tab>` | completion menu open: confirm (first item if none selected); else accept the Copilot suggestion; else a normal Tab | insert mode; nvim-cmp falls back to copilot.vim's map |

## nvim: popups and git

| Keys | Action | Notes |
|------|--------|-------|
| `<leader>D` | containers popup (lazydocker) | = `prefix D` |
| `<leader>C` | compose services menu | = `prefix C` |
| `<leader>G` | lazygit for the buffer's repo | = `prefix G` |
| `<leader>S` | new SQL scratch query | = `prefix S` |
| `<leader>gd` | diff of the working tree (diffview) | |
| `<leader>gq` | close the diff view | also `q` inside it |
| `<leader>gh` | history of the current file | |
| `<leader>gH` | history of the repo | |

Inside lazygit (popup): `V` = the file's diff in diffview in the main nvim, `e` = edit it in the
main nvim (both close the popup), `Enter` stage hunks/lines, `d` / `x` discard, `|` cycle delta
inline / side-by-side. Inside lazydocker: `c` on a container or service = compose menu.

Compose menu (fzf): `Tab` select several, `alt-a` toggle all, `Enter` pick an action, shortcuts
`alt-u` up, `alt-d` down, `alt-r` restart, `alt-s` stop, `alt-l` logs, `alt-e` exec, `ctrl-r`
reload, `Esc` quit.

## Debugging (all languages)

| Keys | Action | Notes |
|------|--------|-------|
| `<F5>` | start (config picker) / continue | launch.json + built-in configs |
| `<S-F5>` | stop | whole compound with `stopAll`; .NET container sessions detach |
| `<C-S-F5>` | restart | focused session; reloads the page for Chrome |
| `<F6>` | pause | |
| `<F9>` | toggle breakpoint | |
| `<F10>` | step over | |
| `<F11>` | step into | |
| `<S-F11>` | step out | |
| `<leader>dd` | pick a config and start a new session | |
| `<leader>dl` | run last config (or compound) | |
| `<leader>dt` | terminate | same as `<S-F5>` |
| `<leader>dT` | stop the compound / all sessions | |
| `<leader>ds` | pick the focused session | dap-ui follows it |
| `<leader>dR` `<leader>dP` | restart / pause | |
| `<leader>do` `<leader>di` `<leader>dO` | step over / into / out | when the F-keys are taken by the terminal |
| `<leader>dC` | run to cursor | |
| `<leader>db` | toggle breakpoint | |
| `<leader>dc` | conditional breakpoint | prompts |
| `<leader>dh` | hit-count breakpoint | prompts |
| `<leader>dp` | log point (`{expr}` interpolated) | prompts |
| `<leader>dB` | clear all breakpoints | |
| `<leader>dq` | breakpoints to quickfix | |
| `<leader>de` | evaluate word / selection | normal and visual |
| `<leader>du` | toggle dap-ui | |
| `<leader>dU` | toggle dap-ui auto open/close | |
| `<leader>dr` | toggle REPL/console tray | |
| `<leader>dj` `<leader>dk` | stack frame down / up | |

Terminal notes: inside tmux Shift-F5 arrives as `<F17>`, Ctrl-Shift-F5 as `<F41>`, Shift-F11 as
`<F23>`; both forms are mapped. Windows Terminal takes F11 (fullscreen) and GNOME Terminal F10/F11:
unbind them there or use `<leader>do` / `<leader>di`. Compounds show up in the picker as
"NAME (compound)" and start all their sessions at once; `:DapTerminate` and `<C-S-F5>` act on the
focused session only.

## Per language

**Python** (python buffers)

| Keys | Action |
|------|--------|
| `<leader>dn` | debug the nearest test |
| `<leader>dN` | debug the test class |
| `<leader>df` | debug the current file |

`<F5>` adds "Python: current file", "... (args)" and "Python: attach to debugpy (host:port)".

**.NET** (keys under leader n; `:Dotnet` = full command palette)

| Keys | Action | Notes |
|------|--------|-------|
| `<leader>nd` | debug: pick project + launch profile | `<F5>` ".NET: launch profile" too |
| `<leader>nD` | debug the default project/profile | |
| `<leader>na` | attach to a running local process | |
| `<leader>nc` | attach to a process in a container | `<S-F5>` detaches; any buffer |
| `<leader>nx` | detach (leave the process running) | `<S-F5>` kills a locally attached process |
| `<leader>nr` `<leader>nR` | run (pick / default profile) | |
| `<leader>ns` | stop apps started by easy-dotnet | |
| `<leader>nb` `<leader>nB` | build project / solution (quickfix) | |
| `<leader>no` | toggle the test runner | |
| `<leader>nn` | `:Dotnet` command palette | |
| `<leader>nt` `<leader>nT` | run / debug the test under the cursor | test files and runner |
| `<leader>nf` | run all tests in the file | test files |
| `<leader>nA` | run all tests | runner |
| `<leader>np` | peek output / stack trace | |
| `<leader>ne` | build errors | |
| `<leader>ng` | go to file | runner |

Test runner window: `o` expand, `E` expand node, `W` collapse, `<C-r>` refresh, `<C-c>` cancel,
`]f` / `[f` next / previous failure, `q` close.

**JavaScript / Chrome**: `<F5>` -> launch.json `chrome` / `node` configs, or "Chrome: launch
(dedicated profile)", "Chrome: attach (remote debugging port)", "Node: launch current file". A
breakpoint in a lazy route chunk is missed on the very first page load: press `<C-S-F5>` once the
page is up (js-debug reloads it).

## SQL

| Keys | Action | Notes |
|------|--------|-------|
| `<leader>S` | new scratch query | = `prefix S` |
| `<leader>qr` | run the buffer (visual: the selection) | SQL buffers |
| `<leader>qp` | run the paragraph | SQL buffers |
| `<leader>qc` | choose the connection | SQL buffers |
| `<leader>qf` | find past queries | |
| `<leader>qg` | grep past queries | |
| `<leader>qu` | toggle the DB drawer (dadbod-ui) | |

Commands: `:SqlNew`, `:SqlConnect [name]`, `:SqlFind`, `:SqlGrep`, `:SqlKinit [principal]`
(Kerberos ticket), `:SqlKlist` (ticket + SPN check).

## Coding agents (Claude Code / Codex)

| Keys | Action | Claude | Codex |
|------|--------|--------|-------|
| `<leader>as` | visual: send the selection; in nvim-tree: the file under the cursor / marked files | @-mention | pasted into the input (not submitted) |
| `<leader>ab` | send the current file | @-mention | path pasted |
| `<leader>af` | focus the agent pane | yes | yes |
| `<leader>aa` | accept the proposed diff (or `:w` in it) | yes | no |
| `<leader>ad` | reject the proposed diff (or `:q` in it) | yes | no |

Claude: proposed edits open as a diff tab in the main nvim; after restarting the main nvim run
`/ide` in claude. Codex: type the question and press Enter in its pane; its edits reload in nvim
when you switch back.

## WSL2 key caveats

- Windows Terminal sends `C-Space` as NUL (works); if a terminal or SSH hop swallows it, use `C-a`.
- Windows Terminal binds F11 (fullscreen) and Alt+Enter: unbind them in its settings
  (`{ "command": "unbound", "keys": "f11" }` in "actions") or use `<leader>di`.
- If the terminal steals `F12`, rebind the nested toggle in `~/.tmux.local.conf`.

## VSCode -> this setup

| VSCode | Here | Notes |
|--------|------|-------|
| Ctrl-P (quick open) | `<C-p>` | |
| Ctrl-Shift-P (commands) | `<C-S-p>` | or `:Telescope commands` |
| Ctrl-B (explorer) | `<C-b>` | `<C-q>` closes |
| Ctrl-Shift-F (search) | `<leader>fg` | |
| Ctrl-backtick (terminal) | `<C-t>` | or the dev session's shells (`prefix 1`) |
| Ctrl-Tab (next editor) | `<Tab>` | |
| F12 (go to definition) | `gd` | F12 is the tmux nested toggle |
| Shift-F12 (references) | `grr` | |
| F2 (rename) | `<leader>rn` | or `grn` |
| Ctrl-. (quick fix) | `<leader>ca` | |
| Shift-Alt-F (format) | `<leader>lf` | |
| hover | `K` | |
| F8 (next problem) | `]d` | `[d` previous |
| Keyboard shortcuts | `<leader>fk` | |
| Source Control view | `prefix G` | lazygit; `<leader>gd` diffview |
| Timeline / file history | `<leader>gh` | |
| Run and Debug | `<F5>` | same `.vscode/launch.json` (incl. compounds) |
| Debug console | `<leader>dr` | |
| Containers view | `prefix D` | `prefix C` for compose services |
| Dev Containers attach + debug (.NET) | `<leader>nc` | |
| MSSQL / SQLTools | `prefix S` | vim-dadbod |
| Test Explorer (.NET) | `<leader>no` | |
| Claude Code extension | `<leader>as` | agent pane in window 1 |
| Copilot | copilot.vim | `<Tab>` accepts |
| Split editor | `:vsplit` | move with `<C-h>` `<C-l>` |
| Remote-WSL | run everything inside WSL | |
| Remote-SSH | ssh + tmux on the remote | `F12` toggles the local tmux off |
| Restore workspace | `dev-persist` | automatic, see README |
