-- SQL scratch workspace (ticket #8): scratch query files, connections and running queries
-- with vim-dadbod. File naming and the per-session SQL nvim live in bin/dev-sql.
--
--   <leader>S   new scratch query (inside tmux: in the session's `sql` window, see dev-sql;
--               in that window or outside tmux: a new tab here)
--   <leader>qf  find past queries        <leader>qg  grep past queries
--   <leader>qu  toggle the dadbod-ui drawer
--   SQL buffers: <leader>qr run buffer (visual: the selection), <leader>qp run paragraph,
--                <leader>qc choose the connection
--   :SqlNew :SqlConnect [name] :SqlFind :SqlGrep
--   :SqlKinit [principal] :SqlKlist   Windows/Kerberos auth for SQL Server (myconfig/sqlauth.lua,
--                                     setup: sql/connections.example.lua)
--
-- Scratch files: $SQL_SCRATCH_DIR (default ~/Documents/sql-scratch)/<repo>/<ts>_Query.sql.
-- They are saved automatically while you type, and files left empty are deleted when their
-- buffer goes away (opt out: vim.g.sql_scratch_autosave = false).
--
-- Connections: $SQL_CONNECTIONS_FILE, else <dotfiles>/sql/connections_private.lua
-- (gitignored; template: sql/connections.example.lua). A Lua file returning a list of
-- { name = "...", url = "..." | function() return "..." end, projects = { "<repo>", ... },
--   krb5_principal = "user@REALM" (optional, for :SqlKinit) }.
-- A scratch buffer is bound to the connection listing its repo in `projects`, else to the
-- only connection if there is exactly one; otherwise you pick one on the first run.
local M = {}

local SQL_FTS = { "sql", "mysql", "plsql" }
local uv = vim.uv or vim.loop

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "sql" })
end

--- True in the SQL nvim that dev-sql starts (dev-nvim --role sql).
function M.is_instance()
  return vim.env.DEV_NVIM_ROLE == "sql"
end

--- Scratch root directory (not required to exist).
function M.root()
  local r = vim.env.SQL_SCRATCH_DIR
  if not r or r == "" then
    r = vim.fs.joinpath(vim.env.HOME or "~", "Documents", "sql-scratch")
  end
  r = vim.fs.normalize(r)
  return uv.fs_realpath(r) or r
end

--- Scratch folder name (`<repo>` / `_no-repo`) of PATH, or nil if PATH is not a scratch query.
function M.scratch_folder(path)
  if not path or path == "" or not path:match("%.sql$") then
    return nil
  end
  local root = M.root()
  path = vim.fs.normalize(path)
  for _, r in ipairs({ root, vim.fs.normalize(vim.env.SQL_SCRATCH_DIR or "") }) do
    if r ~= "" and path:sub(1, #r + 1) == r .. "/" then
      return path:sub(#r + 2):match("^([^/]+)/")
    end
  end
  return nil
end

local function is_sql_ft(ft)
  return vim.tbl_contains(SQL_FTS, ft)
end

-- Connections ------------------------------------------------------------------------

--- The dotfiles checkout: ~/.config/nvim is a symlink to <dotfiles>/nvim.
function M.dotfiles_dir()
  return vim.fs.dirname(vim.fn.resolve(vim.fn.stdpath("config")))
end

function M.connections_file()
  local f = vim.env.SQL_CONNECTIONS_FILE
  if f and f ~= "" then
    return vim.fs.normalize(f)
  end
  -- Kept outside nvim/ on purpose: nvim/Dockerfile copies that directory into an image.
  return vim.fs.joinpath(M.dotfiles_dir(), "sql", "connections_private.lua")
end

local connections, loaded_stamp
local warned_mode = false

--- Load the connections file (again when it changed; force = always) and publish it to
--- dadbod-ui (g:dbs).
function M.load(force)
  local file = M.connections_file()
  local st = uv.fs_stat(file)
  local stamp = st and ("%s:%d.%d:%d"):format(file, st.mtime.sec, st.mtime.nsec, st.size) or file
  if connections and stamp == loaded_stamp and not force then
    return connections
  end
  connections, loaded_stamp = {}, stamp
  if st then
    if bit.band(st.mode, 63) ~= 0 and not warned_mode then
      warned_mode = true
      notify(("%s is readable by other users: chmod 600 it"):format(file), vim.log.levels.WARN)
    end
    local ok, res = pcall(dofile, file)
    if not ok or type(res) ~= "table" then
      notify(("cannot load %s: %s"):format(file, ok and "it must return a list" or res), vim.log.levels.WARN)
      res = {}
    end
    for i, c in ipairs(res) do
      if type(c) == "table" and type(c.name) == "string"
        and (type(c.url) == "string" or type(c.url) == "function") then
        connections[#connections + 1] = c
      else
        notify(("%s: entry %d needs name and url (string or function)"):format(file, i), vim.log.levels.WARN)
      end
    end
  end
  local dbs = {}
  for _, c in ipairs(connections) do
    dbs[#dbs + 1] = { name = c.name, url = c.url }
  end
  vim.g.dbs = dbs
  return connections
end

function M.names()
  return vim.tbl_map(function(c)
    return c.name
  end, M.load())
end

local function resolve_url(c)
  if type(c.url) == "string" then
    return c.url
  end
  local ok, url = pcall(c.url)
  if ok and type(url) == "string" and url ~= "" then
    return url
  end
  notify(("connection %s: url function failed: %s"):format(c.name, ok and "returned no string" or url),
    vim.log.levels.ERROR)
  return nil
end

--- Bind connection C to buffer BUF (b:db, b:db_name) and refresh completion.
function M.bind(buf, c)
  local url = resolve_url(c)
  if not url then
    return false
  end
  vim.b[buf].db = url
  vim.b[buf].db_name = c.name
  -- Windows/Kerberos connections: warn and skip the completion fetch without a ticket
  -- (:SqlKinit fetches it afterwards).
  local auth_ok = require("myconfig.sqlauth").check(c, url)
  -- Schema for completion (connects synchronously; fails if the server is down).
  if auth_ok and #vim.api.nvim_get_runtime_file("autoload/vim_dadbod_completion.vim", false) > 0 then
    local ok, err = pcall(vim.fn["vim_dadbod_completion#fetch"], buf)
    if not ok then
      err = tostring(err):match("DB exec error: ([^\n]*)") or tostring(err)
      notify(("%s: no completion (cannot connect): %s"):format(c.name, err), vim.log.levels.WARN)
    end
  end
  vim.cmd.redrawstatus()
  return true
end

local function has_db()
  for _, d in ipairs({ vim.b.db, vim.w.db, vim.t.db, vim.g.db, vim.env.DATABASE_URL }) do
    if d ~= nil and d ~= "" then
      return true
    end
  end
  return false
end

--- Choose the connection for the current buffer (NAME, else a picker); then call CB.
function M.connect(name, cb)
  local buf = vim.api.nvim_get_current_buf()
  local list = M.load()
  if #list == 0 then
    notify(("no connections: create %s (see sql/connections.example.lua)"):format(M.connections_file()),
      vim.log.levels.WARN)
    return
  end
  local function done(c)
    if c and M.bind(buf, c) and cb then
      cb()
    end
  end
  if name and name ~= "" then
    for _, c in ipairs(list) do
      if c.name == name then
        return done(c)
      end
    end
    return notify("unknown connection: " .. name, vim.log.levels.ERROR)
  end
  vim.ui.select(list, {
    prompt = "SQL connection",
    format_item = function(c)
      return c.name
    end,
  }, done)
end

local function with_db(fn)
  if has_db() then
    require("myconfig.sqlauth").check_buffer() -- warns only; the .dbout shows the real error
    fn()
  else
    M.connect(nil, fn)
  end
end

local function auto_bind(buf)
  if vim.b[buf].db then
    return
  end
  local folder = M.scratch_folder(vim.api.nvim_buf_get_name(buf))
  if not folder then
    return
  end
  local list = M.load()
  for _, c in ipairs(list) do
    if type(c.projects) == "table" and vim.tbl_contains(c.projects, folder) then
      return M.bind(buf, c)
    end
  end
  if #list == 1 then
    M.bind(buf, list[1])
  end
end

-- Running ----------------------------------------------------------------------------

function M.run_buffer()
  with_db(function()
    vim.cmd("%DB")
  end)
end

-- Expr-mapping helper: run operator MOTION (visual: the selection) with db#op_exec().
local function op_expr(motion)
  return function()
    if has_db() then
      vim.schedule(function()
        require("myconfig.sqlauth").check_buffer()
      end)
      return vim.fn["db#op_exec"]() .. motion
    end
    local visual = motion == ""
    vim.schedule(function()
      M.connect(nil, function()
        local keys = (visual and "gv" or "") .. vim.fn["db#op_exec"]() .. motion
        vim.api.nvim_feedkeys(keys, "n", false)
      end)
    end)
    return visual and "<Esc>" or ""
  end
end

-- Files ------------------------------------------------------------------------------

--- Open PATH: in the current window if this tab is just an empty unnamed buffer, else in a
--- new tab. Called by dev-sql through the SQL nvim's socket; errors are reported there.
function M.open_scratch(path)
  vim.cmd.stopinsert()
  local wins = vim.tbl_filter(function(w)
    return vim.api.nvim_win_get_config(w).relative == ""
  end, vim.api.nvim_tabpage_list_wins(0))
  local reuse = false
  if #wins == 1 then
    local b = vim.api.nvim_win_get_buf(wins[1])
    reuse = vim.api.nvim_buf_get_name(b) == "" and vim.bo[b].buftype == "" and not vim.bo[b].modified
      and vim.api.nvim_buf_line_count(b) == 1 and vim.api.nvim_buf_get_lines(b, 0, 1, false)[1] == ""
    if reuse then
      vim.api.nvim_set_current_win(wins[1])
    end
  end
  vim.cmd((reuse and "edit " or "tabedit ") .. vim.fn.fnameescape(path))
end

function M.new_query()
  local popups = require("myconfig.popups")
  if popups.in_tmux() and not M.is_instance() then
    -- dev-sql opens it in the session's SQL nvim and switches tmux to that window.
    popups.run({ "dev-sql", "-d", vim.fn.getcwd() }, { title = "dev-sql" })
    return
  end
  local exe = popups.resolve("dev-sql")
  if not exe then
    return notify("dev-sql not found: run ./install.sh install", vim.log.levels.ERROR)
  end
  local cmd = { exe, "--new" }
  local folder = M.scratch_folder(vim.api.nvim_buf_get_name(0))
  vim.list_extend(cmd, folder and { "-r", folder } or { "-d", vim.fn.getcwd() })
  local ok, res = pcall(function()
    return vim.system(cmd, { text = true, env = { SQL_SCRATCH_DIR = M.root() } }):wait(5000)
  end)
  if not ok or res.code ~= 0 then
    local err = ok and vim.trim(res.stderr or "") or tostring(res)
    return notify("dev-sql failed: " .. err, vim.log.levels.ERROR)
  end
  M.open_scratch(vim.trim(res.stdout))
end

local function root_or_warn()
  local root = M.root()
  if vim.fn.isdirectory(root) == 0 then
    notify("no scratch queries yet (" .. root .. ")", vim.log.levels.WARN)
    return nil
  end
  return root
end

function M.find()
  local root = root_or_warn()
  if root then
    require("telescope.builtin").find_files({
      cwd = root,
      prompt_title = "SQL scratch",
      find_command = { "rg", "--files", "--sortr", "modified", "--glob", "*.sql" },
    })
  end
end

function M.grep()
  local root = root_or_warn()
  if root then
    require("telescope.builtin").live_grep({ cwd = root, glob_pattern = "*.sql", prompt_title = "Grep SQL scratch" })
  end
end

--- lualine component: which connection a query in this buffer will hit.
function M.statusline()
  if vim.b.db_name then
    return "DB: " .. vim.b.db_name
  end
  return has_db() and "DB: (default)" or "DB: none"
end

function M.statusline_cond()
  return is_sql_ft(vim.bo.filetype)
end

-- Setup ------------------------------------------------------------------------------

local function autosave_enabled()
  return vim.g.sql_scratch_autosave ~= false
end

local function is_empty_buf(buf)
  return vim.api.nvim_buf_line_count(buf) == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
end

-- Delete BUF's scratch file if it was never written to.
local function cleanup(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  if not autosave_enabled() or not M.scratch_folder(name) or not is_empty_buf(buf) then
    return
  end
  local st = uv.fs_stat(name)
  if st and st.type == "file" and st.size == 0 then
    os.remove(name)
  end
end

function M.setup()
  local group = vim.api.nvim_create_augroup("myconfig_sql", { clear = true })
  local sqlauth = require("myconfig.sqlauth")
  sqlauth.setup_path() -- sql/bin/sqlcmd first on PATH: picks ODBC/go sqlcmd per auth mode
  sqlauth.setup_commands()

  vim.api.nvim_create_autocmd({ "InsertLeave", "TextChanged", "BufLeave", "FocusLost" }, {
    group = group,
    pattern = "*.sql",
    callback = function(args)
      local buf = args.buf
      if autosave_enabled() and vim.bo[buf].modified and vim.bo[buf].buftype == ""
        and M.scratch_folder(vim.api.nvim_buf_get_name(buf)) then
        vim.api.nvim_buf_call(buf, function()
          vim.cmd("silent! update")
        end)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    pattern = "*.sql",
    callback = function(args)
      cleanup(args.buf)
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) then
          cleanup(buf)
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = SQL_FTS,
    callback = function(args)
      local buf = args.buf
      -- Deferred: binding connects for completion, which may fail or take a moment; keep
      -- that out of FileType (and out of dev-sql's remote call that opened the file).
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(buf) then
          auto_bind(buf)
        end
      end)
      local function bmap(mode, lhs, rhs, desc, expr)
        vim.keymap.set(mode, lhs, rhs, { buffer = buf, silent = true, expr = expr, desc = desc })
      end
      bmap("n", "<leader>qr", M.run_buffer, "SQL: run buffer")
      bmap("x", "<leader>qr", op_expr(""), "SQL: run selection", true)
      bmap("n", "<leader>qp", op_expr("ip"), "SQL: run paragraph", true)
      bmap("n", "<leader>qc", function()
        M.connect()
      end, "SQL: choose connection")
    end,
  })

  local cmd = vim.api.nvim_create_user_command
  cmd("SqlNew", M.new_query, { desc = "New SQL scratch query" })
  cmd("SqlConnect", function(o)
    M.connect(o.args)
  end, {
    nargs = "?",
    desc = "Choose the connection for this SQL buffer",
    complete = function(lead)
      return vim.tbl_filter(function(n)
        return n:sub(1, #lead) == lead
      end, M.names())
    end,
  })
  cmd("SqlFind", M.find, { desc = "Find SQL scratch queries" })
  cmd("SqlGrep", M.grep, { desc = "Grep SQL scratch queries" })
end

return M
