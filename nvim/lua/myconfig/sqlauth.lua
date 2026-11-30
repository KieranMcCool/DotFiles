-- SQL Server Windows/Kerberos (and Entra ID) auth for the SQL workspace (ticket #20).
-- Setup notes, krb5.conf and WSL2: sql/connections.example.lua.
--
-- * sql/bin/sqlcmd (a shim) goes first on nvim's PATH, so every sqlcmd dadbod runs picks the
--   right client: -E (Kerberos) -> ODBC sqlcmd (mssql-tools18), Entra -> go-sqlcmd.
--   Opt out: vim.g.sql_sqlcmd_shim = false.
-- * A connection whose URL has no user and no `authentication` param is Kerberos (dadbod
--   passes -E). Binding or running one checks for a ticket (`klist -s`) and warns; without a
--   ticket the completion fetch is skipped until :SqlKinit succeeds.
-- * :SqlKinit [principal]  kinit in a terminal split (principal: argument, else the buffer's
--                          connection `krb5_principal`, else $SQL_KRB5_PRINCIPAL, else kinit's default)
-- * :SqlKlist              ticket cache, `kvno MSSQLSvc/<host>:<port>` for the buffer's connection,
--                          and which sqlcmd -E resolves to
local M = {}

local uv = vim.uv or vim.loop
local WARN, INFO, ERROR = vim.log.levels.WARN, vim.log.levels.INFO, vim.log.levels.ERROR

local KRB5_INSTALL = "install krb5-workstation (fedora) / krb5-user (ubuntu) / krb5 (arch, alpine)"

local function notify(msg, level)
  vim.notify(msg, level or INFO, { title = "sql" })
end

local function sql()
  return require("myconfig.sql")
end

-- PATH -----------------------------------------------------------------------------------

function M.shim_dir()
  return vim.fs.joinpath(sql().dotfiles_dir(), "sql", "bin")
end

local function shim_enabled()
  return vim.g.sql_sqlcmd_shim ~= false
end

--- Put the sqlcmd shim first on nvim's PATH (exactly once). Idempotent.
function M.setup_path()
  local dir = M.shim_dir()
  if not shim_enabled() or vim.fn.isdirectory(dir) == 0 then
    return
  end
  local parts = vim.split(vim.env.PATH or "", ":", { plain = true })
  if parts[1] == dir then
    return
  end
  local keep = { dir }
  for _, p in ipairs(parts) do
    if p ~= dir then
      keep[#keep + 1] = p
    end
  end
  vim.env.PATH = table.concat(keep, ":")
end

-- URLs -----------------------------------------------------------------------------------

-- dadbod's own parser (after canonicalization: `;key=value` URLs, param case), loading
-- vim-dadbod first if a command runs before any SQL buffer did. nil if unavailable/invalid.
local function parse(url)
  if type(url) ~= "string" or url == "" then
    return nil
  end
  if vim.fn.exists("*db#resolve") == 0 and #vim.api.nvim_get_runtime_file("autoload/db.vim", false) == 0 then
    pcall(function()
      require("lazy").load({ plugins = { "vim-dadbod" } })
    end)
  end
  local ok, p = pcall(function()
    return vim.fn["db#url#parse"](vim.fn["db#resolve"](url))
  end)
  return ok and type(p) == "table" and p or nil
end

--- Auth kind of a dadbod URL: "kerberos" | "entra" | "password" for SQL Server, nil otherwise.
--- (Never logs the URL: it may contain a password.)
function M.kind(url)
  local p = parse(url)
  if not p or p.scheme ~= "sqlserver" then
    return nil
  end
  local params = type(p.params) == "table" and p.params or {}
  if params.authentication ~= nil then
    return "entra"
  end
  return p.user and "password" or "kerberos"
end

-- Kerberos ticket / client checks ---------------------------------------------------------

--- { ok = true|false|nil, msg }: nil when klist is not installed (unknown).
function M.ticket()
  if vim.fn.executable("klist") == 0 then
    return { ok = nil, msg = "klist not found: " .. KRB5_INSTALL }
  end
  local ok, res = pcall(function()
    return vim.system({ "klist", "-s" }):wait(3000)
  end)
  if ok and res.code == 0 then
    return { ok = true, msg = "valid Kerberos ticket" }
  end
  return { ok = false, msg = "no valid Kerberos ticket" }
end

local odbc_cache

--- Path of the sqlcmd that -E resolves to, or nil + reason (only via the shim).
function M.kerberos_client()
  if odbc_cache then
    return odbc_cache
  end
  local shim = vim.fs.joinpath(M.shim_dir(), "sqlcmd")
  if not shim_enabled() or vim.fn.executable(shim) == 0 then
    return nil, "shim disabled (vim.g.sql_sqlcmd_shim = false): -E runs the first sqlcmd on PATH"
  end
  local ok, res = pcall(function()
    return vim.system({ shim, "--shim-which", "-E" }, { text = true }):wait(3000)
  end)
  if ok and res.code == 0 then
    odbc_cache = vim.trim(res.stdout or "") -- only success is cached (an install mid-session is seen)
    return odbc_cache
  end
  local err = ok and vim.trim(res.stderr or "") or tostring(res)
  return nil, (err:gsub("^sqlcmd %(dotfiles shim%): ", ""))
end

local function connection(name)
  if not name then
    return nil
  end
  for _, c in ipairs(sql().load()) do
    if c.name == name then
      return c
    end
  end
  return nil
end

local function principal_for(c)
  local p = c and c.krb5_principal
  if type(p) == "string" and p ~= "" then
    return p
  end
  p = vim.env.SQL_KRB5_PRINCIPAL
  return p ~= "" and p or nil
end

local last_warn = {}
local WARN_EVERY_MS = 60 * 1000

--- Check connection C (table with name/krb5_principal, may be nil) bound to URL before use.
--- Warns (at most once per connection per minute) for Kerberos connections only.
--- Returns false when a Kerberos connection cannot work right now (no ticket / no ODBC
--- sqlcmd), true otherwise (also when that cannot be known, e.g. klist missing).
function M.check(c, url)
  if M.kind(url) ~= "kerberos" then
    return true
  end
  local name = c and c.name or "(default)"
  local problems, result = {}, true
  local t = M.ticket()
  if t.ok == false then
    result = false
    local p = principal_for(c)
    problems[#problems + 1] = ("Windows/Kerberos auth but no valid Kerberos ticket. Run :SqlKinit (kinit%s)")
      :format(p and (" " .. p) or "")
  elseif t.ok == nil then
    problems[#problems + 1] = "cannot check the Kerberos ticket: " .. t.msg
  end
  local client, why = M.kerberos_client()
  if not client and shim_enabled() then
    result = false
    problems[#problems + 1] = why
  end
  if #problems > 0 then
    local now = uv.now()
    if not last_warn[name] or now - last_warn[name] >= WARN_EVERY_MS then
      last_warn[name] = now
      notify(name .. ": " .. table.concat(problems, "\n"), WARN)
    end
  else
    last_warn[name] = nil
  end
  return result
end

--- check() for the current buffer's connection (b:db / b:db_name).
function M.check_buffer(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local url = vim.b[buf].db
  if type(url) ~= "string" or url == "" then
    return true
  end
  local name = vim.b[buf].db_name
  return M.check(connection(name) or (name and { name = name }) or nil, url)
end

-- Refresh completion for every loaded buffer bound to a Kerberos connection.
local function refetch_kerberos_buffers()
  if #vim.api.nvim_get_runtime_file("autoload/vim_dadbod_completion.vim", false) == 0 then
    return
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    local url = vim.api.nvim_buf_is_loaded(b) and vim.b[b].db
    if type(url) == "string" and M.kind(url) == "kerberos" then
      local ok, err = pcall(vim.fn["vim_dadbod_completion#fetch"], b)
      if not ok then
        err = tostring(err):match("DB exec error: ([^\n]*)") or tostring(err)
        notify(("%s: no completion: %s"):format(vim.b[b].db_name or "DB", err), WARN)
      end
    end
  end
end

-- Commands -------------------------------------------------------------------------------

--- :SqlKinit [principal]: run kinit in a terminal split (real TTY for the password prompt).
function M.kinit(principal)
  if vim.fn.executable("kinit") == 0 then
    return notify("kinit not found: " .. KRB5_INSTALL, ERROR)
  end
  if not principal or principal == "" then
    principal = principal_for(connection(vim.b.db_name))
  end
  local cmd = { "kinit" }
  if principal then
    cmd[2] = principal
  end
  vim.cmd("botright 6new")
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  vim.bo[buf].bufhidden = "wipe"
  vim.fn.jobstart(cmd, {
    term = true,
    on_exit = function(_, code)
      vim.schedule(function()
        if code ~= 0 then
          return -- leave the split open: the error stays visible
        end
        if vim.api.nvim_win_is_valid(win) and #vim.api.nvim_list_wins() > 1 then
          vim.api.nvim_win_close(win, true)
        end
        if vim.api.nvim_buf_is_valid(buf) then
          pcall(vim.api.nvim_buf_delete, buf, { force = true })
        end
        last_warn = {}
        notify(("Kerberos ticket OK%s"):format(principal and (" (" .. principal .. ")") or ""))
        refetch_kerberos_buffers()
      end)
    end,
  })
  vim.cmd.startinsert()
end

-- Explain common Kerberos errors.
local function explain(text, host)
  local hints = {
    { "Server not found in Kerberos database",
      ("the SPN is not registered for '%s': use the FQDN the SQL Server SPN MSSQLSvc/<fqdn>:<port> is"
        .. " registered for (not an IP, localhost or a short name), or ask a DBA (setspn -L <service account>)")
        :format(host or "?") },
    { "Clock skew too great", "time out of sync with the KDC (max 5 min): sync the clock (WSL2: sudo hwclock -s)" },
    { "No credentials cache found", "no ticket: run :SqlKinit" },
    { "No Kerberos credentials", "no ticket: run :SqlKinit" },
    { "Cannot find KDC", "KDC not found: check default_realm/[realms] in krb5.conf, DNS SRV records, VPN" },
    { "Cannot contact any KDC", "KDC unreachable (TCP/UDP 88): VPN / firewall / krb5.conf kdc entries" },
    { "expired", "ticket expired: kinit -R (renew) or :SqlKinit" },
  }
  local out = {}
  for _, h in ipairs(hints) do
    if text:find(h[1], 1, true) then
      out[#out + 1] = "  -> " .. h[2]
    end
  end
  return out
end

local function run(cmd)
  local ok, res = pcall(function()
    return vim.system(cmd, { text = true }):wait(5000)
  end)
  if not ok then
    return false, tostring(res)
  end
  return res.code == 0, vim.trim((res.stdout or "") .. (res.stderr or ""))
end

--- :SqlKlist: ticket cache, service ticket for the buffer's Kerberos connection, sqlcmd -E client.
function M.klist()
  local lines, level = {}, INFO
  if vim.fn.executable("klist") == 1 then
    local ok, out = run({ "klist" })
    vim.list_extend(lines, vim.split(out ~= "" and out or "(no output)", "\n"))
    vim.list_extend(lines, explain(out))
    if not ok then
      level = WARN
    end
  else
    lines[#lines + 1] = "klist not found: " .. KRB5_INSTALL
    level = WARN
  end

  local url = vim.b.db
  if type(url) == "string" and M.kind(url) == "kerberos" then
    local p = parse(url) or {}
    local host = p.host or "localhost"
    local spn = ("MSSQLSvc/%s:%s"):format(host, p.port or "1433")
    lines[#lines + 1] = ""
    if vim.fn.executable("kvno") == 1 then
      local ok, out = run({ "kvno", spn })
      lines[#lines + 1] = ("%s (%s): %s"):format(spn, vim.b.db_name or "DB", out)
      vim.list_extend(lines, explain(out, host))
      if not ok then
        level = WARN
      end
    else
      lines[#lines + 1] = ("%s: kvno not found (%s)"):format(spn, KRB5_INSTALL)
    end
  end

  local client, why = M.kerberos_client()
  lines[#lines + 1] = ""
  lines[#lines + 1] = "sqlcmd -E -> " .. (client or why)
  if not client then
    level = WARN
  end
  notify(table.concat(lines, "\n"), level)
end

function M.setup_commands()
  vim.api.nvim_create_user_command("SqlKinit", function(o)
    M.kinit(o.args)
  end, { nargs = "?", desc = "Get a Kerberos ticket (kinit) for Windows-auth SQL Server connections" })
  vim.api.nvim_create_user_command("SqlKlist", M.klist, { desc = "Kerberos ticket / SPN / sqlcmd status" })
end

return M
