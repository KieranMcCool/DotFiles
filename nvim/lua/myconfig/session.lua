-- Per-project sessions for the nvims of `dev` sessions (bin/dev-nvim; #18).
--
-- The session's main nvim (window `editor`) saves its tabs, windows and files with
-- :mksession and reloads them when it starts again: after a reboot (bin/dev-persist
-- restarts it), after :qa, after a crash. Tool nvims of `dev-nvim --role X` (e.g. the
-- SQL nvim) save the same way but reload only when bin/dev-persist restarts them.
--
-- Only nvims started by dev-nvim / dev-persist take part ($DEV_NVIM_ROLE set, listening on
-- their --listen socket, not nested in an nvim :terminal); a plain `nvim` is unaffected.
-- Opt out with DEV_NVIM_SESSION=0. Files: stdpath("state")/dev-sessions/<root with / as
-- %>[@role].vim, root = $DEV_ROOT (the dev project), else nvim's starting directory.
-- Closing every file window before quitting deletes the session (next start is clean).
-- File trees, terminals, help, dap-ui, diffview and floats are not saved; nvim-tree is
-- reopened if it was open.
local M = {}

local active, loading, warned = false, false, false
local session_file
local timer

local function role()
  local r = vim.env.DEV_NVIM_ROLE
  return (r and r ~= "") and r or "editor"
end

function M.enabled()
  if vim.env.DEV_NVIM_SESSION == "0" then
    return false
  end
  local r, sn = vim.env.DEV_NVIM_ROLE, vim.v.servername
  if not r or r == "" or not sn or sn == "" or (vim.env.NVIM or "") ~= "" then
    return false
  end
  local argv = vim.v.argv
  for i = 1, #argv - 1 do
    if argv[i] == "--listen" and argv[i + 1] == sn then
      return true
    end
  end
  return false
end

function M.file()
  if not session_file then
    local root = vim.env.DEV_ROOT
    if not root or root == "" then
      root = vim.fn.getcwd()
    end
    local name = root:gsub("/", "%%")
    if role() ~= "editor" then
      name = name .. "@" .. role()
    end
    local dir = vim.fn.stdpath("state") .. "/dev-sessions"
    vim.fn.mkdir(dir, "p")
    session_file = dir .. "/" .. name .. ".vim"
  end
  return session_file
end

local function warn(msg)
  if not warned then
    warned = true
    vim.notify("session: " .. msg, vim.log.levels.WARN)
  end
end

local function is_file_win(w)
  local b = vim.api.nvim_win_get_buf(w)
  return vim.api.nvim_win_get_config(w).relative == ""
    and vim.bo[b].buftype == ""
    and vim.api.nvim_buf_get_name(b) ~= ""
end

function M.save()
  if not active or loading then
    return
  end
  local ok, err = pcall(function()
    local file = M.file()
    local any = false
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if is_file_win(w) then
        any = true
        break
      end
    end
    if not any then
      os.remove(file)
      return
    end
    local tree = 0
    local okt, api = pcall(require, "nvim-tree.api")
    if okt and api.tree.is_visible() then
      tree = 1
    end
    local tmp = file .. ".tmp"
    local saved = vim.o.sessionoptions
    vim.o.sessionoptions = "buffers,curdir,folds,tabpages,winsize"
    local okm, e = pcall(vim.cmd, "mksession! " .. vim.fn.fnameescape(tmp))
    vim.o.sessionoptions = saved
    if not okm then
      error(e, 0)
    end
    local f = assert(io.open(tmp, "a"))
    f:write(("let g:DevTreeOpen = %d\n"):format(tree))
    f:close()
    assert(os.rename(tmp, file))
  end)
  if not ok then
    warn("could not save: " .. tostring(err))
  end
end

local function save_later()
  if not timer then
    timer = vim.uv.new_timer()
  end
  timer:stop()
  timer:start(2000, 0, vim.schedule_wrap(M.save))
end

-- Reload the session (called from the VimEnter handler in autocmds.lua). Only when nvim was
-- started without files and nothing is open yet. Returns true if a session was loaded.
function M.load()
  if not active then
    return false
  end
  local restarted = vim.env.DEV_PERSIST_RESTORED == "1"
  vim.env.DEV_PERSIST_RESTORED = nil -- not for programs started from this nvim
  if role() ~= "editor" and not restarted then
    return false
  end
  if vim.fn.argc() > 0 then
    return false
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[b].buflisted and vim.api.nvim_buf_get_name(b) ~= "" then
      return false
    end
  end
  local file = M.file()
  if vim.fn.filereadable(file) == 0 then
    return false
  end
  loading = true
  vim.g.DevTreeOpen = nil
  local ok, err = pcall(vim.cmd, "silent! source " .. vim.fn.fnameescape(file))
  loading = false
  if not ok then
    warn("could not load " .. file .. ": " .. tostring(err))
    return false
  end
  -- Query results of vim-dadbod live in temp files that are gone after a reboot.
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(b):match("%.dbout$") then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if is_file_win(w) then
      return true
    end
  end
  return false
end

function M.setup()
  if not M.enabled() then
    return
  end
  active = true
  M.file() -- fix the root now, before a session or the user changes the directory
  local group = vim.api.nvim_create_augroup("myconfig_session", { clear = true })
  -- VimLeavePre also runs when tmux kills the pane (SIGHUP) or on SIGTERM (shutdown).
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      if timer then
        timer:stop()
      end
      M.save()
    end,
  })
  -- Debounced saves keep the file current for crashes and power loss.
  vim.api.nvim_create_autocmd(
    { "BufEnter", "BufWritePost", "WinClosed", "TabNew", "TabClosed", "FocusLost" },
    { group = group, callback = save_later }
  )
end

return M
