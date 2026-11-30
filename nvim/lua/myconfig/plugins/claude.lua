-- Claude Code bridge: claudecode.nvim (coder/claudecode.nvim) with terminal provider "none".
--
-- Claude keeps running in the dev session's agent pane (bin/dev, window 1); this nvim only runs
-- the IDE server (WebSocket on 127.0.0.1 + lock file in ~/.claude/ide, or $CLAUDE_CONFIG_DIR/ide)
-- that Claude connects to. Claude then sees nvim's current selection, gets @-mentions sent from
-- here, and shows its proposed edits as diffs in nvim.
--
-- Which nvim: the server starts automatically only in the session's main nvim (listening on
-- $DEV_NVIM_SOCKET: started by `dev` / `dev-nvim`, or restarted by `dev-persist` after a
-- reboot), or in any nvim with NVIM_AGENT_BRIDGE=1. Other nvims (a shell pane, git's commit
-- editor, popups) write no lock file; run :ClaudeCodeStart there to use them by hand.
--
-- Connecting: bin/dev puts CLAUDE_CODE_AUTO_CONNECT_IDE=true in the session environment, so a
-- `claude` started in any pane of the session (also dev-persist's `claude --continue`) connects
-- on its own: it waits up to 30 s for a lock file whose workspace folder contains its cwd, and
-- the main nvim and claude both start in the project root. Otherwise run /ide in claude and
-- pick "Neovim". After restarting the main nvim (:qa, then dev-nvim) Claude does not reconnect
-- by itself (the server gets a new port and token): run /ide. If two nvims serve the same tree
-- (a :ClaudeCodeStart in a second nvim, nested project roots) auto-connect skips them: /ide.
--
-- Keys (<leader>a = agent):
--   x  <leader>as  send the selection as @file#Lx-y, then focus the agent pane
--   n  <leader>as  in nvim-tree: add the file under the cursor (or marked files)
--   n  <leader>ab  add the current file
--   n  <leader>af  focus the agent pane
--   n  <leader>aa / <leader>ad  accept / reject the proposed diff (same as :w / :q in it)
-- Sending while Claude isn't connected queues the mention for ~10 s (start claude or run /ide).
-- as/ab go by what runs in the agent pane: Claude -> claudecode (above); Codex -> the selection /
-- file path is pasted into codex's input (myconfig/agent_paste.lua, also vim.g.agent_bridge).
--
-- Diffs: a proposed edit opens in a new tab (current | proposed). :w (or <leader>aa) accepts,
-- :q (or <leader>ad) rejects; you can edit the proposal before accepting. When a diff opens,
-- tmux switches to this nvim's window; when the last one closes it goes back to the agent pane.
-- Turn off with vim.g.claude_diff_focus = false / vim.g.claude_diff_return = false.
--
-- WSL2: works the same (nvim, claude and ~/.claude/ide all live inside the distro; 127.0.0.1 is
-- the distro's). Caveats: install claude inside WSL (dotfiles-doctor says so); claude also scans
-- %USERPROFILE%\.claude\ide via one powershell.exe call (slow first detection, harmless error
-- without interop; setting USERPROFILE skips the call); a Windows VS Code with the Claude
-- extension open on the same /mnt/c folder is a second candidate (use /ide); keep repos in ~.
local agent = require("myconfig.agent")
local bridge = require("myconfig.agent_paste")
local main = agent.is_main_nvim()

-- Run a claudecode send command, then make sure the agent pane gets focus. A send to a
-- connected Claude fires ClaudeCodeSendComplete (focus happens there, once).
local function send_and_focus(cmd)
  local cc = require("claudecode")
  if not cc.state.server then
    vim.notify("Claude bridge not running here (:ClaudeCodeStart)", vim.log.levels.WARN)
    return
  end
  local connected = cc.is_claude_connected()
  vim.cmd(cmd)
  if not connected then
    vim.notify("Claude not connected: mention queued ~10 s (start claude, or /ide)", vim.log.levels.WARN)
    agent.focus_agent()
  end
end

-- Send through claudecode or paste into a codex-like agent, by what runs in the agent pane.
local function dispatch(claude_cmd, paste_fn)
  local route = bridge.route()
  if route == "paste" then
    paste_fn()
  elseif route == "claude" then
    send_and_focus(claude_cmd)
  end
end

local function setup_autocmds()
  local group = vim.api.nvim_create_augroup("myconfig_claude", { clear = true })

  -- One focus per send, even when a multi-file send fires the event once per file.
  local focus_pending = false
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "ClaudeCodeSendComplete",
    callback = function()
      if focus_pending then
        return
      end
      focus_pending = true
      vim.schedule(function()
        focus_pending = false
        agent.focus_agent({ quiet = true })
      end)
    end,
  })

  -- Diffs: show nvim while one is open, go back to Claude after the last one closes. The
  -- handlers only start async tmux commands (no nvim window changes).
  local open_diffs, jumped = 0, false
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "ClaudeCodeDiffOpened",
    callback = function()
      open_diffs = open_diffs + 1
      if vim.g.claude_diff_focus ~= false and agent.focus_editor() then
        jumped = true
      end
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "ClaudeCodeDiffClosed",
    callback = function(ev)
      open_diffs = math.max(0, open_diffs - 1)
      local reason = type(ev.data) == "table" and ev.data.reason or ""
      -- Deferred: a diff "replaced by new diff" closes and reopens right away.
      vim.defer_fn(function()
        if open_diffs > 0 or not jumped then
          return
        end
        jumped = false
        if reason ~= "shutdown" and vim.g.claude_diff_return ~= false then
          agent.focus_agent({ quiet = true })
        end
      end, 200)
    end,
  })
end

return {
  {
    "coder/claudecode.nvim",
    -- Main nvim: load (and start the server) right after startup; elsewhere on first use.
    event = main and "VeryLazy" or nil,
    cmd = {
      "ClaudeCode",
      "ClaudeCodeFocus",
      "ClaudeCodeStart",
      "ClaudeCodeStop",
      "ClaudeCodeStatus",
      "ClaudeCodeSend",
      "ClaudeCodeAdd",
      "ClaudeCodeTreeAdd",
      "ClaudeCodeDiffAccept",
      "ClaudeCodeDiffDeny",
      "ClaudeCodeCloseAllDiffs",
    },
    keys = {
      {
        "<leader>as",
        function()
          dispatch("ClaudeCodeSend", bridge.send_selection)
        end,
        mode = "x",
        desc = "Agent: send selection (Claude/Codex)",
      },
      {
        "<leader>as",
        function()
          dispatch("ClaudeCodeTreeAdd", bridge.send_tree)
        end,
        ft = "NvimTree",
        desc = "Agent: send file(s) (Claude/Codex)",
      },
      {
        "<leader>ab",
        function()
          dispatch("ClaudeCodeAdd %", bridge.send_buffer)
        end,
        desc = "Agent: send current file (Claude/Codex)",
      },
      {
        "<leader>af",
        function()
          agent.focus_agent()
        end,
        desc = "Agent: focus agent pane",
      },
      { "<leader>aa", "<cmd>ClaudeCodeDiffAccept<cr>", desc = "Agent: accept diff" },
      { "<leader>ad", "<cmd>ClaudeCodeDiffDeny<cr>", desc = "Agent: reject diff" },
    },
    opts = {
      auto_start = main,
      log_level = "warn", -- no "server started on port N" message on every start
      track_selection = true,
      terminal = { provider = "none" }, -- claude runs in the tmux agent pane (bin/dev)
      diff_opts = {
        layout = "vertical",
        open_in_new_tab = true,
        on_new_file_reject = "close_window",
      },
    },
    config = function(_, opts)
      require("claudecode").setup(opts)
      setup_autocmds()
    end,
  },
}
