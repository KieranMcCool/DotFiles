-- Popup tools mirroring the tmux popups (prefix+D/C/G/S): <leader>D/C/G/S in nvim.
--
--   require("myconfig.popups").open({ "dev-lazydocker" }, { title = "containers", env = { "DEV_CONTAINER_ENGINE" } })
--
-- Inside tmux the command runs in a tmux display-popup (bin/tmux-popup), exactly like the
-- prefix binding, so it looks and behaves the same from nvim and from a shell pane. Outside
-- tmux it runs in a centred floating terminal that closes when the command exits.
-- Either way it starts in nvim's cwd and you land back where you were.
--
-- opts:
--   title   popup / float title (default: the command's basename)
--   env     list of variable NAMES to forward from nvim's environment (tmux popups otherwise
--           see the tmux server's environment, not nvim's)
--   cwd     working directory (default: vim.fn.getcwd())
--   width, height   fraction of the screen (default 0.9)
--
-- Building blocks (resolve / in_tmux / tmux_popup / float_term) are exported so more
-- helpers can be layered on top without duplicating the tmux-vs-float logic. M.run runs a
-- helper script in the background without a popup (e.g. <leader>S -> bin/dev-sql).
--
-- float_term / open return a handle { buf, win, job, close = fn } for a float (nil for a tmux
-- popup or on failure). handle.close() stops the job and closes the float right away, back in
-- the previous window, without the deferred refocus of the normal exit path (myconfig.git uses
-- it to close lazygit before opening a diff).
local M = {}

local function notify_error(msg)
  vim.notify(msg, vim.log.levels.ERROR, { title = "popups" })
end

--- Absolute path of executable NAME: $PATH first, then ~/.bin (install.sh links bin/* there).
---@return string|nil
function M.resolve(name)
  if name:find("/") then
    return vim.fn.executable(name) == 1 and name or nil
  end
  local path = vim.fn.exepath(name)
  if path ~= "" then
    return path
  end
  local home_bin = vim.fs.joinpath(vim.env.HOME or "", ".bin", name)
  if vim.fn.executable(home_bin) == 1 then
    return home_bin
  end
  return nil
end

function M.in_tmux()
  return (vim.env.TMUX or "") ~= ""
end

local function forwarded_env(names)
  local out = {}
  for _, name in ipairs(names or {}) do
    local value = vim.env[name]
    if value ~= nil and value ~= "" then
      out[#out + 1] = name .. "=" .. value
    end
  end
  return out
end

--- Run argv (already resolved) in a tmux display-popup. Asynchronous: `tmux display-popup`
--- from a command client blocks until the popup closes.
function M.tmux_popup(argv, opts)
  local popup = M.resolve("tmux-popup")
  if not popup then
    notify_error("tmux-popup not found: run ./install.sh install")
    return
  end
  local cmd = { popup, "-d", opts.cwd, "-T", opts.title }
  if opts.width then
    vim.list_extend(cmd, { "-w", math.floor(opts.width * 100) .. "%" })
  end
  if opts.height then
    vim.list_extend(cmd, { "-h", math.floor(opts.height * 100) .. "%" })
  end
  for _, kv in ipairs(forwarded_env(opts.env)) do
    vim.list_extend(cmd, { "-e", kv })
  end
  cmd[#cmd + 1] = "--"
  vim.list_extend(cmd, argv)
  vim.system(cmd, { text = true }, function(res)
    if res.code ~= 0 then
      local err = vim.trim(res.stderr or "")
      vim.schedule(function()
        notify_error(("%s popup failed (exit %d)%s"):format(opts.title, res.code, err ~= "" and ": " .. err or ""))
      end)
    end
  end)
end

--- Run argv in a centred floating terminal; the float and its buffer go away when argv exits.
---@return { buf: integer, win: integer, job: integer, close: fun() }|nil
function M.float_term(argv, opts)
  local prev_win = vim.api.nvim_get_current_win()
  local width = math.max(20, math.floor(vim.o.columns * (opts.width or 0.9)))
  local height = math.max(5, math.floor((vim.o.lines - vim.o.cmdheight) * (opts.height or 0.9)))
  local buf = vim.api.nvim_create_buf(false, true)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = "rounded",
    title = " " .. opts.title .. " ",
    title_pos = "center",
  })
  local closed = false
  local function close()
    if closed then
      return
    end
    closed = true
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    if vim.api.nvim_win_is_valid(prev_win) then
      vim.api.nvim_set_current_win(prev_win)
    end
  end
  local job_opts = {
    cwd = opts.cwd,
    on_exit = function()
      vim.schedule(close)
    end,
  }
  local ok, job
  if vim.fn.has("nvim-0.11") == 1 then
    job_opts.term = true
    ok, job = pcall(vim.fn.jobstart, argv, job_opts)
  else
    ok, job = pcall(vim.fn.termopen, argv, job_opts)
  end
  if not ok or job <= 0 then
    vim.api.nvim_win_close(win, true)
    notify_error(("could not start %s: %s"):format(argv[1], ok and job or tostring(job)))
    return
  end
  -- The global terminal-mode <Esc> (-> normal mode, keymaps.lua) would swallow Esc here; the
  -- popup tools need it (fzf quits on Esc, lazygit cancels with it). <C-\><C-n> still leaves.
  vim.keymap.set("t", "<Esc>", "<Esc>", { buffer = buf, nowait = true, desc = "Send Esc to the popup tool" })
  vim.cmd.startinsert()
  return {
    buf = buf,
    win = win,
    job = job,
    close = function()
      if not closed then
        pcall(vim.fn.jobstop, job)
        close()
      end
    end,
  }
end

--- Run CMD (argv list; CMD[1] is looked up with M.resolve) in the background, without a
--- popup; a non-zero exit is reported with vim.notify (stderr included).
--- opts: title (for messages; default: basename), cwd, on_exit(res) (scheduled).
function M.run(cmd, opts)
  opts = opts or {}
  local title = opts.title or vim.fs.basename(cmd[1])
  local exe = M.resolve(cmd[1])
  if not exe then
    notify_error(("%s not found: run ./install.sh install"):format(cmd[1]))
    return
  end
  local argv = vim.list_extend({ exe }, cmd, 2)
  local ok, err = pcall(vim.system, argv, { text = true, cwd = opts.cwd }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        local msg = vim.trim(res.stderr or "")
        notify_error(("%s failed (exit %d)%s"):format(title, res.code, msg ~= "" and ": " .. msg or ""))
      end
      if opts.on_exit then
        opts.on_exit(res)
      end
    end)
  end)
  if not ok then
    notify_error(("could not start %s: %s"):format(title, err))
  end
end

--- Open CMD (argv list; CMD[1] is looked up with M.resolve) as a popup. See the header for opts.
function M.open(cmd, opts)
  opts = vim.tbl_extend("force", {}, opts or {})
  local exe = M.resolve(cmd[1])
  if not exe then
    notify_error(("%s not found: run ./install.sh install"):format(cmd[1]))
    return
  end
  local argv = vim.list_extend({ exe }, cmd, 2)
  opts.title = opts.title or vim.fs.basename(cmd[1])
  opts.cwd = opts.cwd or vim.fn.getcwd()
  if M.in_tmux() then
    M.tmux_popup(argv, opts)
  else
    return M.float_term(argv, opts)
  end
end

return M
