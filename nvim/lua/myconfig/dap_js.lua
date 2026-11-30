-- JavaScript / browser debugging (#15): vscode-js-debug (DAP server mode) for nvim-dap.
-- Plugin spec: myconfig/plugins/dap_js.lua (extends nvim-dap opts, see the contract in myconfig/dap.lua).
--
-- ADAPTERS
--   pwa-chrome (launch.json "chrome" is an alias), pwa-node ("node" is an alias). One js-debug
--   server process per root session; js-debug's child sessions (each page/worker target) reconnect
--   to the same server. Shift-F5 on a child ends the whole tree (and the Chrome it launched).
--   js-debug only accepts the pwa-* type names, so the adapter rewrites "chrome"/"node" itself.
--
-- INSTALL (the dotfiles never install it; bin/dotfiles-doctor checks it)
--   :MasonInstall js-debug-adapter   -> stdpath("data")/mason/packages/js-debug-adapter/js-debug/src/dapDebugServer.js
--   or download js-debug-dap-v<ver>.tar.gz from github.com/microsoft/vscode-js-debug/releases, extract
--   it and set VSCODE_JS_DEBUG_PATH to the dapDebugServer.js file, the extracted js-debug/ dir or the
--   dir containing it. VSCODE_JS_DEBUG_PATH wins over Mason (an invalid value is an error, not ignored).
--   Needs node on PATH. Chrome: $CHROME_PATH, else google-chrome(-stable/-beta/...), chromium(-browser)
--   on PATH; "runtimeExecutable" in launch.json may name a channel ("stable", "canary") or a path.
--
-- DEDICATED CHROME PROFILE
--   Launch configs never use your main Chrome profile. Without "userDataDir" (or with true) each
--   config gets a persistent profile under stdpath("state")/dap/chrome-profile/<config name>, so
--   logins and DevTools extensions survive between runs and configs that run at the same time
--   (compounds, <leader>dd) never share one (Chrome would hand the second launch to the first
--   instance). A profile still locked by a running Chrome gets a -2/-3... sibling. Set an explicit
--   "userDataDir" path to share one profile between configs; "userDataDir": false means the main
--   profile (warns; Chrome >= 136 refuses remote debugging there anyway).
--
-- CONFIGS (F5 picker in ts/js/tsx/jsx/html buffers, next to the launch.json ones)
--   Chrome: launch (dedicated profile)  prompts for the URL [last answer, $DAP_CHROME_URL or
--                                       http://localhost:4200]; webRoot = ${workspaceFolder} (cwd)
--   Chrome: attach (remote debugging port)  attach to a Chrome started with --remote-debugging-port;
--                                       $DAP_CHROME_ADDRESS [127.0.0.1] / $DAP_CHROME_PORT [9222]
--                                       (WSL2 NAT: the Windows host / proxy port, see WSL2 below)
--   Node: launch current file           pwa-node, program = ${file}
--   ${workspaceFolder} is nvim's cwd: start nvim at the project root (or the Angular app dir).
--
-- LAUNCH.JSON (.vscode/launch.json, the VSCode files work unchanged)
--   { "name": "Angular (ng serve :4200)", "type": "chrome", "request": "launch",
--     "url": "http://localhost:4200", "webRoot": "${workspaceFolder}" }
--   Dev server in a CONTAINER (e.g. SaaSTemplate: web on :8080 with ./WebApp mounted at /app),
--   nvim started at the repo root:
--   { "name": "Angular (container :8080)", "type": "chrome", "request": "launch",
--     "url": "http://localhost:8080", "webRoot": "${workspaceFolder}/WebApp" }
--   webRoot must be the HOST directory that is mounted at /app (nvim started inside WebApp/ ->
--   "${workspaceFolder}"). The Angular dev server (@angular/build, esbuild) emits inline source maps
--   with paths relative to the project, so nothing else is needed. Only toolchains that emit absolute
--   container paths need "sourceMapPathOverrides": { "/app/*": "${webRoot}/*" }.
--   Attach: { "type": "chrome", "request": "attach", "port": 9222, "webRoot": "${workspaceFolder}" }
--   Known js-debug race (same host-served, with or without HMR): code in a LAZY route chunk that runs
--   during the very first page load (e.g. its constructor/ngOnInit on a deep link) usually runs before
--   the breakpoint binds. Later runs (navigation, events) hit. To catch the first one, press
--   Ctrl-Shift-F5 (restart) once the page is up: js-debug reloads the page in the same Chrome.
--
-- WSL2 (#19, myconfig/dap_js_wsl.lua): pwa-chrome launches WINDOWS Chrome (or Edge) from WSL; js-debug,
--   node and the sources stay in Linux, so webRoot stays a Linux path and launch.json is unchanged.
--   Browser: $CHROME_PATH (*.exe), C:\Program Files[ (x86)]\Google\Chrome, %LOCALAPPDATA%\Google\Chrome,
--   then Edge. None found -> Linux Chrome under WSLg (as on native Linux). A Linux "runtimeExecutable"
--   or a channel name other than "stable" also keeps Linux Chrome.
--   Profile: %LOCALAPPDATA%\nvim-dap\chrome-profile\<config name> (on the Windows disk on purpose: a
--   \\wsl$ profile is slow and its locking unreliable); an explicit "userDataDir" may be C:\... or a
--   Linux path (converted, warns if it is on the Linux filesystem).
--   MIRRORED networking is the recommended, fully supported mode: Windows' 127.0.0.1 is WSL's, so
--   js-debug launches Chrome on a free port from 9222 and everything works as on Linux (concurrent
--   launches, Browser.close on Shift-F5, restart). Enable it once (Windows 11 22H2+):
--     %UserProfile%\.wslconfig:  [wsl2]
--                                networkingMode=mirrored        then: wsl --shutdown
--   NAT networking (the default): Windows' localhost is not reachable, and js-debug can only launch
--   against localhost, so nvim starts chrome.exe itself (--remote-debugging-port=9222), waits for it
--   through a Windows portproxy on <host>:9223 and runs the session as an ATTACH; Shift-F5 closes
--   that Chrome (CDP Browser.close). One NAT Chrome at a time; if one already answers, F5 attaches
--   to it instead (and leaves it open). <host> = Windows' vEthernet (WSL) address = WSL's default
--   gateway (`ip route show default`). One-time setup in an ELEVATED PowerShell (nvim and
--   dotfiles-doctor print it with the real values):
--     netsh interface portproxy add v4tov4 listenaddress=<host> listenport=9223 connectaddress=127.0.0.1 connectport=9222
--     New-NetFirewallRule -DisplayName 'WSL Chrome DevTools' -Direction Inbound -Protocol TCP
--       -LocalAddress <host> -LocalPort 9223 -RemoteAddress <WSL subnet, e.g. 172.28.16.0/20> -Action Allow
--   NEVER use listenaddress=0.0.0.0 (or a rule without -RemoteAddress): the DevTools port gives full
--   control of the browser (its cookies, any page, file:// reads) to whoever can reach it.
--   In NAT mode <host> and the subnet can change after a Windows reboot; then (elevated):
--     netsh interface portproxy delete v4tov4 listenaddress=<old host> listenport=9223
--     netsh interface portproxy add v4tov4 listenaddress=<new host> listenport=9223 connectaddress=127.0.0.1 connectport=9222
--     Set-NetFirewallRule -DisplayName 'WSL Chrome DevTools' -LocalAddress <new host> -RemoteAddress <new subnet>
--   (dotfiles-doctor shows the current values and flags a stale portproxy.)
--   Attach to a Chrome you start yourself on Windows (PowerShell; Chrome >= 136 needs a separate profile):
--     & "$env:ProgramFiles\Google\Chrome\Application\chrome.exe" --remote-debugging-port=9222 `
--       --user-data-dir="$env:LOCALAPPDATA\nvim-dap\chrome-attach"
--   then "Chrome: attach" (mirrored: 127.0.0.1:9222; NAT: <host>:9223 via the portproxy).
--   A dev server inside WSL must listen on 127.0.0.1 or 0.0.0.0 (not only [::1]) for Windows Chrome
--   to reach it at http://localhost:<port>.
--   Env (all optional): DAP_CHROME_WSL=auto|windows|linux (windows: error instead of falling back to
--   Linux Chrome), DAP_CHROME_WSL_MODE=mirrored|nat (else `wslinfo --networking-mode`, .wslconfig,
--   nat), DAP_CHROME_WSL_HOST (Windows host IP), DAP_CHROME_WSL_PORT [9222], DAP_CHROME_WSL_PROXY_PORT
--   [9223], DAP_CHROME_WSL_TIMEOUT [15000 ms, NAT start], DAP_CHROME_WIN_PROFILE_ROOT (profile parent).
local M = {}

local uv = vim.uv
local SERVER = "src/dapDebugServer.js"
local MISSING = "vscode-js-debug not found: :MasonInstall js-debug-adapter or set VSCODE_JS_DEBUG_PATH (run dotfiles-doctor)"

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "dap-js" })
end

local function is_file(path)
  local st = path and uv.fs_stat(path)
  return st ~= nil and st.type == "file"
end

---------------------------------------------------------------------------------------------
-- Server lookup (bin/dotfiles-doctor detect_js_debug uses the same order: keep in sync)
---------------------------------------------------------------------------------------------
-- Candidate dapDebugServer.js paths for a VSCODE_JS_DEBUG_PATH value (file, js-debug dir or its parent).
local function env_candidates(p)
  if p:match("%.js$") then
    return { p }
  end
  p = p:gsub("/+$", "")
  return { p .. "/" .. SERVER, p .. "/js-debug/" .. SERVER }
end

---@return string? path, string? err
function M.server_path()
  local env = vim.env.VSCODE_JS_DEBUG_PATH
  if env and env ~= "" then
    for _, c in ipairs(env_candidates(env)) do
      if is_file(c) then
        return c
      end
    end
    return nil, ("VSCODE_JS_DEBUG_PATH=%s: no dapDebugServer.js there (point it at that file, the extracted "
      .. "js-debug dir or its parent)"):format(env)
  end
  local mason = vim.fn.stdpath("data") .. "/mason/packages/js-debug-adapter/js-debug/" .. SERVER
  if is_file(mason) then
    return mason
  end
  return nil, MISSING
end

---------------------------------------------------------------------------------------------
-- Dedicated Chrome profile
---------------------------------------------------------------------------------------------
function M.profile_root()
  return vim.fn.stdpath("state") .. "/dap/chrome-profile"
end

-- Chrome keeps a SingletonLock symlink ("<host>-<pid>") in a profile it is running on.
local function profile_in_use(dir)
  local target = uv.fs_readlink(dir .. "/SingletonLock")
  local pid = target and tonumber(target:match("%-(%d+)$"))
  if not pid then
    return false
  end
  return uv.kill(pid, 0) == 0
end

-- Profile dirs handed out by this nvim whose Chrome may not hold the lock yet (concurrent starts).
-- Released when that session closes, or after 15s (Chrome is up and holds the lock by then).
local claimed = {}

local function release_on_close()
  local function hook(session)
    -- __profileDir: WSL launches pass the profile in runtimeArgs (myconfig/dap_js_wsl.lua).
    local dir = session.config.__profileDir or session.config.userDataDir
    if type(dir) == "string" and claimed[dir] then
      session.on_close["myconfig.dap_js"] = function()
        claimed[dir] = nil
      end
    end
  end
  local listeners = require("dap").listeners.after
  listeners.launch["myconfig.dap_js"] = hook
  listeners.attach["myconfig.dap_js"] = hook -- WSL2 NAT "launch as attach"
end

---@param name? string config name
---@param root? string profile parent dir (default M.profile_root())
---@param in_use? fun(dir: string): boolean lock check (default: Linux Chrome's SingletonLock)
function M.profile_dir(name, root, in_use)
  local slug = tostring(name or ""):lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
  if slug == "" then
    slug = "default"
  end
  in_use = in_use or profile_in_use
  local base = (root or M.profile_root()) .. "/" .. slug
  local dir, n = base, 1
  local now = uv.now()
  while (claimed[dir] and now - claimed[dir] < 15000) or in_use(dir) do
    n = n + 1
    dir = base .. "-" .. n
  end
  claimed[dir] = now
  release_on_close()
  return dir
end

---------------------------------------------------------------------------------------------
-- Adapter
---------------------------------------------------------------------------------------------
local warned_main_profile = {}

---@param kind "pwa-chrome"|"pwa-node"
function M.enrich(kind)
  return function(config, on_config)
    local c = vim.deepcopy(config)
    c.type = kind -- js-debug rejects "chrome"/"node" (VSCode resolves those itself)
    -- VSCode always passes the workspace folder; without it js-debug drops every ${workspaceFolder}
    -- default (outFiles, resolveSourceMapLocations, webRoot -> "/", node cwd -> $HOME).
    if c.__workspaceFolder == nil then
      c.__workspaceFolder = vim.fn.getcwd()
    end
    -- WSL2: Windows Chrome (#19); it calls on_config itself (possibly later, after starting Chrome).
    if kind == "pwa-chrome" and require("myconfig.dap_js_wsl").transform(c, on_config) then
      return
    end
    if kind == "pwa-chrome" and c.request == "launch" then
      if c.userDataDir == nil or c.userDataDir == true then
        c.userDataDir = M.profile_dir(c.name)
        vim.fn.mkdir(c.userDataDir, "p")
      elseif c.userDataDir == false and not warned_main_profile[c.name or ""] then
        warned_main_profile[c.name or ""] = true
        notify(("%q: userDataDir=false launches your MAIN Chrome profile (Chrome >= 136 blocks remote "
          .. "debugging there); remove it to use a dedicated profile"):format(tostring(c.name)), vim.log.levels.WARN)
      end
    end
    on_config(c)
  end
end

---@param kind "pwa-chrome"|"pwa-node"
function M.adapter(kind)
  ---@param cb fun(adapter: table)
  return function(cb, _, parent)
    local path, err = M.server_path()
    if not path then
      if not parent then
        notify(err, vim.log.levels.ERROR)
      end
      return
    end
    if vim.fn.executable("node") ~= 1 then
      notify("vscode-js-debug needs node on PATH (run dotfiles-doctor)", vim.log.levels.ERROR)
      return
    end
    -- Children (startDebugging) reconnect to the parent's server: nvim-dap drops the executable.
    cb({
      type = "server",
      host = "127.0.0.1", -- explicit: localhost may resolve to ::1 first
      port = "${port}",
      executable = { command = "node", args = { path, "${port}", "127.0.0.1" } },
      enrich_config = M.enrich(kind),
    })
  end
end

---------------------------------------------------------------------------------------------
-- Fallback configurations
---------------------------------------------------------------------------------------------
local last_url

-- Config value: prompts for the URL inside nvim-dap's coroutine. Esc aborts the run.
function M.prompt_url()
  local default = last_url or vim.env.DAP_CHROME_URL
  if not default or default == "" then
    default = "http://localhost:4200"
  end
  return coroutine.create(function(dap_co)
    vim.ui.input({ prompt = "URL: ", default = default }, function(input)
      local value
      if input == nil then
        value = require("dap").ABORT
      else
        input = vim.trim(input)
        value = input ~= "" and input or default
        last_url = value
      end
      coroutine.resume(dap_co, value)
    end)
  end)
end

local SKIP = { "<node_internals>/**", "**/node_modules/**" }

function M.launch_config()
  return {
    name = "Chrome: launch (dedicated profile)",
    type = "pwa-chrome",
    request = "launch",
    url = M.prompt_url,
    webRoot = "${workspaceFolder}",
    skipFiles = SKIP,
  }
end

-- $DAP_CHROME_ADDRESS/$DAP_CHROME_PORT win; WSL2 + NAT defaults to the Windows host and proxy port.
-- Resolved when the session starts (the WSL module is only loaded then).
function M.attach_config()
  return {
    name = "Chrome: attach (remote debugging port)",
    type = "pwa-chrome",
    request = "attach",
    address = function()
      local a = vim.env.DAP_CHROME_ADDRESS
      if a and a ~= "" then
        return a
      end
      return (require("myconfig.dap_js_wsl").attach_defaults()) or "127.0.0.1"
    end,
    port = function()
      local p = tonumber(vim.env.DAP_CHROME_PORT)
      if p then
        return p
      end
      local _, q = require("myconfig.dap_js_wsl").attach_defaults()
      return q or 9222
    end,
    webRoot = "${workspaceFolder}",
    skipFiles = SKIP,
  }
end

function M.node_config()
  return {
    name = "Node: launch current file",
    type = "pwa-node",
    request = "launch",
    program = "${file}",
    cwd = "${workspaceFolder}",
    skipFiles = { "<node_internals>/**" },
  }
end

function M.configurations()
  local browser = { M.launch_config(), M.attach_config() }
  local script = { M.launch_config(), M.attach_config(), M.node_config() }
  return {
    typescript = script,
    javascript = script,
    typescriptreact = browser,
    javascriptreact = browser,
    html = browser,
  }
end

return M
