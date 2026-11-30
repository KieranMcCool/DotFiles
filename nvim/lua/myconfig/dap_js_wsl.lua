-- WSL2 -> WINDOWS Chrome/Edge for the pwa-chrome adapter (#19). Loaded lazily by myconfig/dap_js.lua
-- (from enrich_config and the attach config's address/port functions), never at startup.
-- User-facing docs: the "WSL2" section in myconfig/dap_js.lua.
--
-- Why it looks like this (verified against js-debug 1.140.1):
--   * js-debug launches Chrome with --remote-debugging-pipe (fds 3/4) unless `port` is set; WSL interop
--     only forwards fds 0-2 to a Windows process, so a port is always set here.
--   * In port mode js-debug's launch always dials localhost:<port>. Windows' localhost is WSL's
--     localhost only with MIRRORED networking, so mirrored = a normal js-debug launch.
--   * NAT: nvim starts chrome.exe itself, waits for <gateway>:<proxy port> (a Windows portproxy bound to
--     the vEthernet (WSL) address) and runs the session as an attach ("launch as attach"); the browser
--     is closed over CDP (Browser.close) when the session ends.
--   * js-debug path.resolve()s userDataDir in Linux node, so the Windows profile path goes into
--     runtimeArgs as --user-data-dir=C:\... and userDataDir is set to false.
--   * js-debug runs in Linux and resolves sources against webRoot (a Linux path): unchanged.
local M = {}

local uv = vim.uv

-- Overridable for tests; everything else comes from PATH (wslpath, wslinfo) or `wslpath -u 'C:\'`.
M.paths = { osrelease = "/proc/sys/kernel/osrelease", route = "/proc/net/route" }

local cache, warned = {}, {}

--- Clears the cached detection (tests; or :lua after editing .wslconfig and `wsl --shutdown`).
function M.reset()
  cache, warned = {}, {}
end

local function env(name)
  local v = vim.env[name]
  return (v and v ~= "") and v or nil
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "dap-js (WSL)" })
end

local function notify_once(key, msg, level)
  if not warned[key] then
    warned[key] = true
    notify(msg, level)
  end
end

local function is_file(p)
  local st = p and uv.fs_stat(p)
  return st ~= nil and st.type == "file"
end

-- Runs a short command; trimmed stdout (CR stripped) or nil on failure/timeout.
local function run(cmd, opts)
  local ok, res = pcall(function()
    return vim.system(cmd, vim.tbl_extend("force", { text = true, timeout = 3000 }, opts or {})):wait()
  end)
  if not ok or res.code ~= 0 then
    return nil
  end
  local out = (res.stdout or ""):gsub("\r", ""):gsub("%s+$", "")
  return out
end

---------------------------------------------------------------------------------------------
-- Detection
---------------------------------------------------------------------------------------------
function M.is_wsl()
  if cache.wsl == nil then
    local v = env("WSL_DISTRO_NAME") ~= nil
    if not v then
      local f = io.open(M.paths.osrelease, "r")
      if f then
        local s = f:read("*a") or ""
        f:close()
        v = s:match("[Mm]icrosoft") ~= nil or s:match("WSL") ~= nil
      end
    end
    cache.wsl = v
  end
  return cache.wsl
end

function M.is_win_path(s)
  return type(s) == "string" and (s:match("^%a:[\\/]") ~= nil or s:match("^\\\\") ~= nil)
end

local function to_linux(win)
  return run({ "wslpath", "-u", win })
end

--- Cached facts about the Windows side: c_mount (Linux view of C:\), localappdata, userprofile.
function M.facts()
  if cache.facts then
    return cache.facts
  end
  local f = {}
  f.c_mount = ((vim.fn.executable("wslpath") == 1 and to_linux("C:\\")) or "/mnt/c"):gsub("/+$", "")
  -- Absolute cmd.exe (appendWindowsPath=false leaves it off PATH); cwd on C: avoids the UNC warning.
  local cmd = f.c_mount .. "/Windows/System32/cmd.exe"
  local out = is_file(cmd) and run({ cmd, "/d", "/c", "echo", "%LOCALAPPDATA%;%USERPROFILE%" }, { cwd = f.c_mount })
  local la, up = (out or ""):match("([^;\n]*);([^;\n]*)$")
  f.localappdata = M.is_win_path(la) and to_linux(la) or nil
  f.userprofile = M.is_win_path(up) and to_linux(up) or nil
  cache.facts = f
  return f
end

-- "[wsl2] networkingMode=mirrored" in a .wslconfig file -> "mirrored"/"nat", nil if unreadable.
function M.wslconfig_mode(path)
  local fh = io.open(path, "r")
  if not fh then
    return nil
  end
  local section, mode = nil, "nat"
  for line in fh:lines() do
    line = line:gsub("[#;].*$", ""):gsub("\r", "")
    local s = line:match("^%s*%[%s*([^%]]-)%s*%]")
    if s then
      section = s:lower()
    elseif section == "wsl2" then
      local k, v = line:match("^%s*([%w_]+)%s*=%s*\"?([%w_]+)\"?")
      if k and k:lower() == "networkingmode" then
        mode = v:lower() == "mirrored" and "mirrored" or "nat"
      end
    end
  end
  fh:close()
  return mode
end

--- "mirrored" or "nat": $DAP_CHROME_WSL_MODE, `wslinfo --networking-mode`, .wslconfig, else nat.
function M.mode()
  local o = env("DAP_CHROME_WSL_MODE")
  if o == "mirrored" or o == "nat" then
    return o
  end
  if not cache.mode then
    local out = vim.fn.executable("wslinfo") == 1 and run({ "wslinfo", "--networking-mode" }) or nil
    if out and out ~= "" then
      cache.mode = out:lower():match("mirrored") and "mirrored" or "nat"
    else
      local up = M.facts().userprofile
      cache.mode = (up and M.wslconfig_mode(up .. "/.wslconfig")) or "nat"
    end
  end
  return cache.mode
end

-- /proc/net/route stores IPv4 addresses as little-endian hex.
local function hex_ip(h)
  local b = {}
  for i = 7, 1, -2 do
    b[#b + 1] = tonumber(h:sub(i, i + 1), 16)
  end
  return table.concat(b, ".")
end

local function hex_prefix(h)
  local n, bits = tonumber(h, 16) or 0, 0
  while n > 0 do
    bits = bits + (n % 2)
    n = math.floor(n / 2)
  end
  return bits
end

--- { gateway = "172.28.16.1", subnet = "172.28.16.0/20" } from the routing table (fields may be nil).
--- In NAT mode the gateway is Windows' vEthernet (WSL) address. It changes after a Windows reboot.
function M.route()
  local r = {}
  local fh = io.open(M.paths.route, "r")
  if not fh then
    return r
  end
  local rows = {}
  for line in fh:lines() do
    local iface, dest, gw, _, _, _, _, mask = unpack(vim.split(vim.trim(line), "%s+"))
    if mask and dest:match("^%x+$") and #dest == 8 then
      rows[#rows + 1] = { iface = iface, dest = dest, gw = gw, mask = mask }
    end
  end
  fh:close()
  local iface
  for _, row in ipairs(rows) do
    if row.dest == "00000000" and row.gw ~= "00000000" then
      r.gateway, iface = hex_ip(row.gw), row.iface
      break
    end
  end
  for _, row in ipairs(rows) do
    if row.iface == iface and row.gw == "00000000" and row.dest ~= "00000000" then
      r.subnet = hex_ip(row.dest) .. "/" .. hex_prefix(row.mask)
      break
    end
  end
  return r
end

function M.host()
  return env("DAP_CHROME_WSL_HOST") or M.route().gateway
end

function M.chrome_port()
  return tonumber(env("DAP_CHROME_WSL_PORT")) or 9222
end

function M.proxy_port()
  return tonumber(env("DAP_CHROME_WSL_PROXY_PORT")) or 9223
end

--- Linux path of the Windows browser: $CHROME_PATH (*.exe), Chrome (machine, x86, per-user), Edge.
function M.browser()
  local cp = env("CHROME_PATH")
  if cp and cp:lower():match("%.exe$") then
    local p = M.is_win_path(cp) and to_linux(cp) or cp
    if is_file(p) then
      return p
    end
  end
  local f = M.facts()
  local c = f.c_mount
  local cands = {
    c .. "/Program Files/Google/Chrome/Application/chrome.exe",
    c .. "/Program Files (x86)/Google/Chrome/Application/chrome.exe",
  }
  if f.localappdata then
    cands[#cands + 1] = f.localappdata .. "/Google/Chrome/Application/chrome.exe"
  end
  cands[#cands + 1] = c .. "/Program Files (x86)/Microsoft/Edge/Application/msedge.exe"
  cands[#cands + 1] = c .. "/Program Files/Microsoft/Edge/Application/msedge.exe"
  for _, p in ipairs(cands) do
    if is_file(p) then
      return p
    end
  end
end

--- Windows form of a Linux path: drive mounts are mapped directly (no process), the rest via wslpath -w.
function M.to_win(path)
  local root = M.facts().c_mount:gsub("/[^/]*$", "")
  local tail = path:sub(#root + 1)
  local drive, rest = tail:match("^/(%a)(/.*)$")
  if not drive then
    drive, rest = tail:match("^/(%a)$"), ""
  end
  if path:sub(1, #root) == root and drive then
    return drive:upper() .. ":" .. (rest == "" and "\\" or rest:gsub("/", "\\"))
  end
  return run({ "wslpath", "-w", path })
end

function M.profile_root()
  local r = env("DAP_CHROME_WIN_PROFILE_ROOT")
  if r then
    return M.is_win_path(r) and to_linux(r) or r
  end
  local la = M.facts().localappdata
  return la and (la .. "/nvim-dap/chrome-profile") or nil
end

-- Windows Chrome keeps <profile>/lockfile open (no sharing) while it runs; opening it then fails.
-- Heuristic, user-verified on real WSL2 (the Linux SingletonLock check does not apply).
local function win_profile_in_use(dir)
  if not uv.fs_stat(dir .. "/lockfile") then
    return false
  end
  local fd = uv.fs_open(dir .. "/lockfile", "r", 0)
  if fd then
    uv.fs_close(fd)
    return false
  end
  return true
end

---------------------------------------------------------------------------------------------
-- Tiny async TCP/HTTP/WebSocket helpers (DevTools HTTP endpoints, no curl dependency)
---------------------------------------------------------------------------------------------
local function resolve(host)
  if host:match("^%d+%.%d+%.%d+%.%d+$") then
    return host
  end
  local res = uv.getaddrinfo(host, nil, { family = "inet", socktype = "stream" })
  return res and res[1] and res[1].addr or host
end

-- cb(conn) with a connected TCP handle (nil on error/timeout); the caller closes it via conn.close().
local function connect(host, port, timeout, cb)
  local tcp, timer, done = uv.new_tcp(), uv.new_timer(), false
  local function close()
    if not timer:is_closing() then
      timer:stop()
      timer:close()
    end
    if not tcp:is_closing() then
      tcp:close()
    end
  end
  local function finish(ok)
    if done then
      return
    end
    done = true
    if ok then
      cb({ tcp = tcp, close = close })
    else
      close()
      cb(nil)
    end
  end
  timer:start(timeout, 0, function()
    finish(false)
  end)
  local ok = pcall(tcp.connect, tcp, resolve(host), port, function(err)
    finish(not err)
  end)
  if not ok then
    finish(false)
  end
  return close
end

--- cb(body) for a 200 response, else cb(nil). Host: localhost passes Chrome's DNS-rebinding check.
function M.http(host, port, method, path, timeout, cb)
  local finished, cur = false, nil
  local deadline = uv.new_timer()
  local function finish(_, body)
    if finished then
      return
    end
    finished = true
    if not deadline:is_closing() then
      deadline:stop()
      deadline:close()
    end
    if cur then
      cur.close()
    end
    cb(body)
  end
  deadline:start(timeout, 0, function()
    finish(nil, nil)
  end)
  connect(host, port, timeout, function(conn)
    if not conn then
      return finish(nil, nil)
    end
    if finished then
      return conn.close()
    end
    cur = conn
    local buf = ""
    local function parse(final)
      local hend = buf:find("\r\n\r\n", 1, true)
      if not hend then
        return final and finish(conn, nil)
      end
      local head, body = buf:sub(1, hend), buf:sub(hend + 4)
      local len = tonumber(head:lower():match("content%-length:%s*(%d+)"))
      if (len and #body >= len) or final then
        finish(conn, head:match("^HTTP/1%.%d 200") and body or nil)
      end
    end
    conn.tcp:read_start(function(err, data)
      if err then
        return finish(conn, nil)
      end
      if data then
        buf = buf .. data
        parse(false)
      else
        parse(true)
      end
    end)
    conn.tcp:write(("%s %s HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n"):format(method, path))
  end)
end

-- One masked WebSocket text frame (client -> server), payload < 64 KiB.
local function ws_frame(text)
  local mask = { math.random(0, 255), math.random(0, 255), math.random(0, 255), math.random(0, 255) }
  local n = #text
  local head = string.char(0x81) .. (n < 126 and string.char(0x80 + n) or string.char(0x80 + 126, math.floor(n / 256), n % 256))
  local out = {}
  for i = 1, n do
    out[i] = string.char(bit.bxor(text:byte(i), mask[(i - 1) % 4 + 1]))
  end
  return head .. string.char(unpack(mask)) .. table.concat(out)
end

-- Sends one CDP command over the browser WebSocket; cb(ok) once answered/closed (or after 3s).
local function cdp_once(host, port, ws_path, method, cb)
  connect(host, port, 3000, function(conn)
    if not conn then
      return cb(false)
    end
    local buf, sent, finished = "", false, false
    local timer = uv.new_timer()
    local function finish(ok)
      if finished then
        return
      end
      finished = true
      timer:stop()
      timer:close()
      conn.close()
      cb(ok)
    end
    timer:start(3000, 0, function()
      finish(sent)
    end)
    conn.tcp:read_start(function(err, data)
      if err or not data then
        return finish(sent)
      end
      buf = buf .. data
      if not sent then
        if buf:find("\r\n\r\n", 1, true) then
          if not buf:match("^HTTP/1%.1 101") then
            return finish(false)
          end
          sent = true
          conn.tcp:write(ws_frame(vim.json.encode({ id = 1, method = method })))
        end
      else
        finish(true)
      end
    end)
    local key = vim.base64.encode(tostring(uv.hrtime()):sub(-16))
    conn.tcp:write(("GET %s HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
      .. "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n"):format(ws_path, key))
  end)
end

--- Closes the whole browser behind host:port (CDP Browser.close, like js-debug's cleanUp=wholeBrowser);
--- falls back to closing every page target.
function M.close_browser(host, port, cb)
  cb = cb or function() end
  M.http(host, port, "GET", "/json/version", 2000, function(body)
    local ok, info = pcall(vim.json.decode, body or "")
    local ws = ok and type(info) == "table" and info.webSocketDebuggerUrl
    local path = type(ws) == "string" and ws:match("^wss?://[^/]+(/.*)$")
    local function pages()
      M.http(host, port, "GET", "/json/list", 2000, function(list)
        local lok, targets = pcall(vim.json.decode, list or "")
        for _, t in ipairs(lok and type(targets) == "table" and targets or {}) do
          if t.type == "page" and t.id then
            M.http(host, port, "GET", "/json/close/" .. t.id, 2000, function() end)
          end
        end
        cb(false)
      end)
    end
    if not path then
      return pages()
    end
    cdp_once(host, port, path, "Browser.close", function(closed)
      if closed then
        cb(true)
      else
        pages()
      end
    end)
  end)
end

-- Ports handed out to mirrored launches in the last 15s (Chrome may not be listening yet).
local claimed_ports = {}

-- cb(port) for the first port from `base` (up to +20) that is not claimed and refuses 127.0.0.1.
-- With mirrored networking Windows listeners show up on WSL's 127.0.0.1 too.
function M.free_port(base, cb)
  local function try(p)
    if p > base + 20 then
      return cb(nil)
    end
    if claimed_ports[p] and uv.now() - claimed_ports[p] < 15000 then
      return try(p + 1)
    end
    claimed_ports[p] = uv.now() -- before the async probe: concurrent launches must not pick the same port
    connect("127.0.0.1", p, 500, function(conn)
      if conn then
        conn.close()
        return vim.schedule(function()
          try(p + 1)
        end)
      end
      cb(p)
    end)
  end
  try(base)
end

---------------------------------------------------------------------------------------------
-- Messages
---------------------------------------------------------------------------------------------
--- The one-time Windows setup for NAT networking. Binds the proxy to the vEthernet (WSL) address only:
--- listenaddress=0.0.0.0 would expose Chrome's DevTools port (= control of the browser) to the LAN.
function M.nat_setup_text(host, sub, q, p)
  host = host or "<Windows vEthernet (WSL) IP>"
  sub = sub or "<WSL subnet>"
  return table.concat({
    "Recommended: mirrored networking (no port forwarding): in %UserProfile%\\.wslconfig set",
    "  [wsl2]",
    "  networkingMode=mirrored",
    "then run `wsl --shutdown` (Windows 11 22H2+).",
    ("NAT alternative, once, in an ELEVATED PowerShell (%s = Windows' vEthernet (WSL) address = the WSL"):format(host),
    "default gateway; it can change after a reboot, then re-run dotfiles-doctor for updated commands):",
    ("  netsh interface portproxy add v4tov4 listenaddress=%s listenport=%d connectaddress=127.0.0.1 connectport=%d")
      :format(host, q, p),
    ("  New-NetFirewallRule -DisplayName 'WSL Chrome DevTools' -Direction Inbound -Protocol TCP -LocalAddress %s "
      .. "-LocalPort %d -RemoteAddress %s -Action Allow"):format(host, q, sub),
  }, "\n")
end

local function nat_error(intro, host, q, p)
  notify(intro .. "\n" .. M.nat_setup_text(host, M.route().subnet, q, p), vim.log.levels.ERROR)
end

---------------------------------------------------------------------------------------------
-- Config transformation (called from dap_js.enrich for pwa-chrome)
---------------------------------------------------------------------------------------------
local LAUNCH_ONLY = {
  "runtimeExecutable", "runtimeArgs", "userDataDir", "cleanUp", "browserLaunchLocation", "includeDefaultArgs",
  "includeLaunchArgs", "env", "cwd", "file", "profileStartup", "killBehavior", "port",
}

local function is_auto_exe(rt)
  return rt == nil or rt == "stable" or rt == "*"
end

local function is_exe(rt)
  return type(rt) == "string" and rt:lower():match("%.exe$") ~= nil
end

--- Attach defaults for WSL + NAT: address = Windows host, port = proxy port. nil elsewhere.
function M.attach_defaults()
  if not M.is_wsl() or env("DAP_CHROME_WSL") == "linux" or M.mode() ~= "nat" then
    return nil
  end
  return M.host(), M.proxy_port()
end

local function arg_value(args, flag)
  for _, a in ipairs(args or {}) do
    local v = type(a) == "string" and a:match("^" .. vim.pesc(flag) .. "=(.*)$")
    if v then
      return v
    end
  end
  return nil
end

-- Resolves the Windows profile dir and moves it into runtimeArgs. false = aborted (error shown).
local function apply_profile(c)
  local udd = c.userDataDir
  local args = vim.list_extend({}, c.runtimeArgs or {})
  c.runtimeArgs = args
  c.userDataDir = false -- js-debug would path.resolve() it as a Linux path
  if arg_value(args, "--user-data-dir") then
    return true
  end
  local win
  if udd == false then
    notify_once("main:" .. tostring(c.name), ("%q: userDataDir=false launches your MAIN Chrome profile "
      .. "(Chrome >= 136 blocks remote debugging there); remove it to use a dedicated profile"):format(tostring(c.name)),
      vim.log.levels.WARN)
    return true
  elseif type(udd) == "string" and M.is_win_path(udd) then
    win = udd
  else
    local dir
    if type(udd) == "string" then
      dir = vim.fn.fnamemodify(udd, ":p"):gsub("/+$", "")
    else
      local root = M.profile_root()
      if not root then
        notify("cannot find %LOCALAPPDATA% (cmd.exe interop failed?): set DAP_CHROME_WIN_PROFILE_ROOT or "
          .. "\"userDataDir\" to a C:\\ path", vim.log.levels.ERROR)
        return false
      end
      dir = require("myconfig.dap_js").profile_dir(c.name, root, win_profile_in_use)
      c.__profileDir = dir
    end
    vim.fn.mkdir(dir, "p")
    win = M.to_win(dir)
    if not win then
      notify("wslpath -w failed for " .. dir, vim.log.levels.ERROR)
      return false
    end
    if win:match("^\\\\") then
      notify_once("linuxfs:" .. dir, ("Chrome profile %s is on the Linux filesystem (%s): slow, and Chrome's "
        .. "locking over \\\\wsl$ is unreliable; prefer a C:\\ path"):format(dir, win), vim.log.levels.WARN)
    end
  end
  table.insert(args, 1, "--user-data-dir=" .. win)
  return true
end

local function as_attach(c, host, q, close)
  for _, k in ipairs(LAUNCH_ONLY) do
    c[k] = nil
  end
  c.request = "attach"
  c.address = host
  c.port = q
  c.__wslCloseBrowser = close or nil
  return c
end

local function nat_launch(c, done)
  local host, q = M.host(), M.proxy_port()
  if not host then
    notify("NAT networking: no default gateway in " .. M.paths.route .. "; set DAP_CHROME_WSL_HOST to the "
      .. "Windows host IP", vim.log.levels.ERROR)
    return
  end
  M.http(host, q, "GET", "/json/version", 1000, function(body)
    vim.schedule(function()
      if body then
        -- One NAT Windows Chrome at a time (one proxy port): attach to the one that is already there.
        notify(("NAT: a debuggable Windows Chrome already answers at %s:%d; attaching to it (it stays open on stop)")
          :format(host, q))
        -- Open the URL in a new tab unless a page already shows it (attach picks pages by url).
        local url = type(c.url) == "string" and c.url:gsub("/+$", "") or ""
        return M.http(host, q, "GET", "/json/list", 2000, function(list)
          local ok, targets = pcall(vim.json.decode, list or "")
          local open = false
          for _, t in ipairs(ok and type(targets) == "table" and targets or {}) do
            open = open or (t.type == "page" and type(t.url) == "string" and t.url:sub(1, #url) == url)
          end
          local function go()
            vim.schedule(function()
              done(as_attach(c, host, q, false))
            end)
          end
          if url ~= "" and not open then
            M.http(host, q, "PUT", "/json/new?" .. url, 2000, go)
          else
            go()
          end
        end)
      end
      if not apply_profile(c) then
        return
      end
      local p = tonumber(arg_value(c.runtimeArgs, "--remote-debugging-port")) or M.chrome_port()
      local argv = { c.runtimeExecutable }
      if not arg_value(c.runtimeArgs, "--remote-debugging-port") then
        argv[#argv + 1] = "--remote-debugging-port=" .. p
      end
      vim.list_extend(argv, { "--no-first-run", "--no-default-browser-check" })
      vim.list_extend(argv, c.runtimeArgs)
      argv[#argv + 1] = (type(c.url) == "string" and c.url ~= "") and c.url or "about:blank"
      local ok, err = pcall(vim.system, argv, { detach = true, cwd = M.facts().c_mount, stdout = false, stderr = false })
      if not ok then
        notify("cannot start " .. argv[1] .. ": " .. tostring(err), vim.log.levels.ERROR)
        return
      end
      local timeout = tonumber(env("DAP_CHROME_WSL_TIMEOUT")) or 15000
      local started = uv.now()
      local function poll()
        M.http(host, q, "GET", "/json/version", 1000, function(b)
          vim.schedule(function()
            if b then
              return done(as_attach(c, host, q, true))
            end
            if uv.now() - started >= timeout then
              return nat_error(("NAT networking: Windows Chrome is not reachable at %s:%d (it listens on Windows "
                .. "127.0.0.1:%d). The Chrome that was started stays open: F5 again attaches to it once the port "
                .. "is forwarded."):format(host, q, p), host, q, p)
            end
            vim.defer_fn(poll, 250)
          end)
        end)
      end
      poll()
    end)
  end)
end

--- Takes over a pwa-chrome config on WSL2 when Windows Chrome applies. Returns true when it did: then
--- `done(config)` is called later (or never, after an error notification), else false (#15 path).
function M.transform(c, done)
  if not M.is_wsl() or env("DAP_CHROME_WSL") == "linux" or c.__pendingTargetId then
    return false
  end
  if c.request == "attach" then
    local host, q = M.attach_defaults()
    if host and c.address == nil then
      c.address = host
      if c.port == nil or c.port == M.chrome_port() then
        c.port = q
      end
    end
    if host and c.address == host and c.port == q then
      M.http(host, q, "GET", "/json/version", 2000, function(body)
        vim.schedule(function()
          if body then
            return done(c)
          end
          nat_error(("NAT networking: nothing answers at %s:%d. Start Windows Chrome with "
            .. "--remote-debugging-port=%d (see the PowerShell line in myconfig/dap_js.lua) and forward the port.")
            :format(host, q, M.chrome_port()), host, q, M.chrome_port())
        end)
      end)
      return true
    end
    done(c)
    return true
  end
  if c.request ~= "launch" then
    return false
  end
  local rt = c.runtimeExecutable
  if not (is_auto_exe(rt) or is_exe(rt)) then
    return false -- an explicit Linux browser/channel
  end
  local exe = is_exe(rt) and (M.is_win_path(rt) and to_linux(rt) or rt) or M.browser()
  if not (exe and is_file(exe)) then
    if env("DAP_CHROME_WSL") == "windows" then
      notify("DAP_CHROME_WSL=windows but no Windows chrome.exe/msedge.exe found under "
        .. M.facts().c_mount .. " (set CHROME_PATH to the .exe)", vim.log.levels.ERROR)
      return true
    end
    notify_once("linux", "no Windows chrome.exe/msedge.exe found under C:, using Linux Chrome (WSLg)")
    return false
  end
  c.runtimeExecutable = exe
  if M.mode() == "nat" then
    nat_launch(c, done)
    return true
  end
  if not apply_profile(c) then
    return true
  end
  if c.port or arg_value(c.runtimeArgs, "--remote-debugging-port") then
    done(c)
    return true
  end
  M.free_port(M.chrome_port(), function(p)
    vim.schedule(function()
      if not p then
        notify(("no free port in %d-%d for Chrome's remote debugging"):format(M.chrome_port(), M.chrome_port() + 20),
          vim.log.levels.ERROR)
        return
      end
      c.port = p
      done(c)
    end)
  end)
  return true
end

-- Closes the Windows Chrome that a NAT "launch as attach" started, when its root session ends.
require("dap").listeners.after.attach["myconfig.dap_js_wsl"] = function(session)
  local cfg = session.config or {}
  if cfg.__wslCloseBrowser and not session.parent then
    local host, port = cfg.address, cfg.port
    session.on_close["myconfig.dap_js_wsl"] = function()
      M.close_browser(host, port)
    end
  end
end

return M
