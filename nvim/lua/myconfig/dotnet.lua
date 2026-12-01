-- .NET (#10): easy-dotnet.nvim for the Roslyn LSP, launchSettings.json run/debug, attach and the
-- test runner, with dncdbg as the debug engine. Plugin specs: myconfig/plugins/dotnet.lua.
-- Builds on the debug core (myconfig/dap.lua): F-keys, dap-ui and .vscode/launch.json work as for
-- every other language.
--
-- WORKFLOW
--   Debug an API with a launchSettings.json profile   <leader>nd (pick project + profile), or F5 in
--     a .cs buffer -> ".NET: launch profile (easy-dotnet)". easy-dotnet builds, starts the app
--     under dncdbg with the profile's env/urls and attaches; breakpoints, F10/F11, dap-ui as usual.
--   Attach to a running local process                 <leader>na, or F5 -> ".NET: attach to process
--     (easy-dotnet)": lists apps easy-dotnet started plus apps started with `dotnet run` / the
--     apphost (found via their diagnostics socket in $TMPDIR). A process started as
--     `dotnet App.dll` is hidden there: use F5 -> ".NET: attach to process (pick PID)" instead.
--   launch.json                                        "type": "coreclr" configs (launch or attach,
--     "processId": "${command:pickProcess}") run on the same dncdbg. preLaunchTask is NOT run:
--     build first (<leader>nb).
--   Tests                                              open a test file: <leader>nt run test under
--     cursor, <leader>nT debug it, <leader>nf run the file, <leader>np peek output/stack trace;
--     <leader>no toggles the test runner window (its own keys: o expand, E expand node, W collapse,
--     <C-r> refresh, <C-c> cancel, ]f/[f failures, q close, <leader>nt/nT/nA/np/ne/ng as below).
--
-- KEYS (<leader>n = .NET; :Dotnet opens the full command palette)
--   <leader>nd  debug: pick project + launch profile    <leader>nD  debug default project/profile
--   <leader>na  attach to a running process             <leader>ns  stop apps started by easy-dotnet
--   <leader>nr  run with launch profile                 <leader>nR  run default project/profile
--   <leader>nb  build project (quickfix)                <leader>nB  build solution (quickfix)
--   <leader>no  toggle test runner                      <leader>nn  :Dotnet command palette
--   <leader>nx  detach (Shift-F5 on an attached process kills it; this leaves it running)
--   <leader>nc  attach to a process in a container (myconfig/dotnet_container.lua; any buffer)
--   test files / runner: <leader>nt run, <leader>nT debug, <leader>nf run file (buffer),
--   <leader>nA run all (runner), <leader>np peek stack trace, <leader>ne build errors,
--   <leader>ng go to file (runner)
--   LSP maps (gd, gD, K, <leader>ca, <leader>rn, <leader>lf, ...) come from myconfig/lsp.lua.
--
-- TOOLS (installed by you; dotfiles never install anything. Check with `dotfiles-doctor`)
--   dotnet SDK 10+ (Roslyn needs it; older SDKs can still be targeted by projects)
--   dotnet tool install -g EasyDotnet                              (server + bundled dncdbg)
--   dotnet tool install -g roslyn-language-server --prerelease     (C# LSP)
--   ~/.dotnet/tools must be on PATH: bash/zsh rc add it; this module also adds it to nvim's PATH
--   (${DOTNET_CLI_HOME:-$HOME}/.dotnet/tools).
--   easy-dotnet would otherwise install both itself (`dotnet tool install -g ...` on setup when
--   EasyDotnet is missing, and from `roslyn start` when roslyn-language-server is missing); neither
--   has an option to turn it off. So M.setup only calls easy-dotnet's setup when EasyDotnet is
--   found (else :Dotnet and the <leader>n keys just repeat the install hint), and only enables
--   the Roslyn LSP when roslyn-language-server is found (else debugging/tests still work).
--   Update later with `dotnet tool update -g EasyDotnet` / `dotnet-easydotnet roslyn update`.
--
-- DEBUG ENGINE: dncdbg (netcoredbg is never used). Resolution, shared by easy-dotnet and the
-- launch.json `coreclr` adapter (and by bin/dotfiles-doctor):
--   1. $DNCDBG_PATH (if executable)   -> passed to easy-dotnet as debugger.bin_path
--   2. dncdbg on PATH                 -> same
--   3. the dncdbg bundled in the EasyDotnet tool (<tools>/.store/easydotnet/<v>/.../tools/dncdbg/
--      linux-<x64|arm64>/dncdbg)     -> easy-dotnet uses it via debugger.engine = "dncdbg"
--   Known dncdbg 1.3.0 bug: evaluating a static call whose type only resolves through implicit
--   usings (REPL/watch `Environment.GetEnvironmentVariable("X")`) aborts the adapter and ends the
--   session. Fully qualify it (`System.Environment.GetEnvironmentVariable("X")`); locals,
--   members and instance calls are fine.
--
-- WSL2
--   * The dncdbg release build (also the bundled one) needs glibc >= 2.38: Ubuntu 24.04+ and
--     Debian 13 work; Ubuntu 22.04 / Debian 12 do not (dotfiles-doctor warns). Upgrade the distro
--     (wsl --install Ubuntu-24.04) or build dncdbg from source with clang and export DNCDBG_PATH.
--   * Install the Linux .NET SDK and the dotnet tools inside the distro; a Windows dotnet.exe via
--     /mnt/c interop does not work.
--   * Keep solutions on the Linux filesystem: Roslyn relies on file watching (inotify misses
--     /mnt/c changes) and /mnt/c is slow.
--   * Attach only sees processes started inside the same distro with the same $TMPDIR (diagnostic
--     sockets live there); apps started from Windows / Visual Studio cannot be attached.
--   * launchSettings "launchBrowser" is ignored; open the URL in the Windows browser (localhost
--     is forwarded). F-key caveats (Windows Terminal F11): see myconfig/dap.lua.
--
-- CONTAINERS (#11): <leader>nc / F5 ".NET: attach to container" attach to an app running in a
-- docker or podman container (glibc and alpine images; dncdbg builds from dev-dncdbg-setup), and
-- launch.json coreclr configs with a docker/podman "pipeTransport" work like in VSCode. Details:
-- myconfig/dotnet_container.lua.
local M = {}

local uv = vim.uv
local TITLE = { title = "dotnet" }

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, TITLE)
end

local function is_exe(path)
  return type(path) == "string" and path ~= "" and vim.fn.executable(path) == 1
end

---------------------------------------------------------------------------------------------
-- Tool lookup
---------------------------------------------------------------------------------------------
-- Where `dotnet tool install -g` puts tools (DOTNET_CLI_HOME overrides HOME for the dotnet CLI).
function M.tools_dir()
  local home = vim.env.DOTNET_CLI_HOME
  if not home or home == "" then
    home = vim.env.HOME or ""
  end
  return home .. "/.dotnet/tools"
end

-- nvim started from a desktop launcher or a tmux server without the rc PATH still finds
-- dotnet-easydotnet (the LSP command and the server) and roslyn-language-server.
function M.ensure_tools_path()
  local dir = M.tools_dir()
  local st = uv.fs_stat(dir)
  if not st or st.type ~= "directory" then
    return
  end
  local path = vim.env.PATH or ""
  for entry in path:gmatch("[^:]+") do
    if vim.fs.normalize(entry) == vim.fs.normalize(dir) then
      return
    end
  end
  vim.env.PATH = path == "" and dir or (path .. ":" .. dir)
end

function M.rid()
  local machine = uv.os_uname().machine
  if machine == "aarch64" or machine == "arm64" then
    return "linux-arm64"
  end
  return "linux-x64"
end

-- Same lookup as the easy-dotnet server: ~/.dotnet/tools first, then PATH.
function M.roslyn_ls_path()
  local home = vim.env.HOME
  if home and home ~= "" and is_exe(home .. "/.dotnet/tools/roslyn-language-server") then
    return home .. "/.dotnet/tools/roslyn-language-server"
  end
  local p = vim.fn.exepath("roslyn-language-server")
  return p ~= "" and p or nil
end

function M.easydotnet_path()
  local p = vim.fn.exepath("dotnet-easydotnet")
  return p ~= "" and p or nil
end

local function version_key(dir)
  local v = vim.version.parse(vim.fs.basename(dir), { strict = false })
  return v or vim.version.parse("0.0.0")
end

-- dncdbg bundled in the EasyDotnet tool store (newest EasyDotnet version wins).
function M.bundled_dncdbg()
  local stores, seen = {}, {}
  local function add(tools)
    local store = vim.fs.normalize(tools .. "/.store/easydotnet")
    if not seen[store] then
      seen[store] = true
      stores[#stores + 1] = store
    end
  end
  local exe = M.easydotnet_path()
  if exe then
    add(vim.fs.dirname(exe))
  end
  add(M.tools_dir())

  for _, store in ipairs(stores) do
    local versions = vim.fn.glob(store .. "/*", true, true)
    table.sort(versions, function(a, b)
      return version_key(a) > version_key(b)
    end)
    for _, vdir in ipairs(versions) do
      local hits = vim.fn.glob(vdir .. "/easydotnet/*/tools/dncdbg/" .. M.rid() .. "/dncdbg", true, true)
      table.sort(hits, function(a, b)
        return a > b
      end)
      for _, p in ipairs(hits) do
        if is_exe(p) then
          return p
        end
      end
    end
  end
  return nil
end

--- Debugger used by easy-dotnet and the coreclr adapter.
---@return string|nil path, string|nil source "DNCDBG_PATH" | "PATH" | "bundled"
function M.dncdbg_path()
  M.ensure_tools_path()
  local env = vim.env.DNCDBG_PATH
  if is_exe(env) then
    return env, "DNCDBG_PATH"
  end
  local onpath = vim.fn.exepath("dncdbg")
  if onpath ~= "" then
    return onpath, "PATH"
  end
  local bundled = M.bundled_dncdbg()
  if bundled then
    return bundled, "bundled"
  end
  return nil, nil
end

-- Explicit debugger for easy-dotnet (bin_path) when the user chose one; nil = its bundled dncdbg.
local function explicit_dncdbg()
  local p, source = M.dncdbg_path()
  if source == "DNCDBG_PATH" or source == "PATH" then
    return p
  end
  return nil
end

---------------------------------------------------------------------------------------------
-- nvim-dap: coreclr adapter (launch.json) and extra C# configurations
---------------------------------------------------------------------------------------------
-- VSCode's "coreclr" type, run on dncdbg. Resolved when a session starts.
function M.coreclr_adapter(cb, config)
  if type(config) == "table" and config.pipeTransport then
    -- launch.json pipeTransport / container attach: dncdbg runs inside the container (#11).
    return require("myconfig.dotnet_container").pipe_adapter(cb, config)
  end
  local p = M.dncdbg_path()
  if not p then
    notify("dncdbg not found: install EasyDotnet (dotnet tool install -g EasyDotnet, it bundles dncdbg)"
      .. " or set DNCDBG_PATH. Run dotfiles-doctor.", vim.log.levels.ERROR)
    return
  end
  cb({ type = "executable", command = p, args = { "--interpreter=vscode" } })
end

-- Processes worth attaching to: `dotnet App.dll` / `dotnet exec App.dll`, or an apphost built into
-- bin/Debug|Release; not the dotnet CLI itself (run/build/test/watch) nor the tooling.
-- (launch.json "${command:pickProcess}" still lists every process.)
local TOOLING = { "easydotnet", "EasyDotnet", "roslyn", "CodeAnalysis", "MSBuild", "dncdbg", "VBCSCompiler", "vstest", "testhost" }
M.TOOLING = TOOLING -- also used by the container process filter (myconfig/dotnet_container.lua)

function M.attachable(proc)
  local name = proc.name or ""
  local exe = name:match("^%S+") or ""
  if vim.fs.basename(exe) == "dotnet" then
    local arg = name:match("^%S+%s+(%S+)") or ""
    if arg ~= "exec" and not arg:match("%.dll$") then
      return false
    end
  elseif not (exe:find("/bin/Debug/", 1, true) or exe:find("/bin/Release/", 1, true)) then
    return false
  end
  for _, pat in ipairs(TOOLING) do
    if name:find(pat, 1, true) then
      return false
    end
  end
  return true
end

M.ATTACH_NAME = ".NET: attach to process (easy-dotnet)"
M.PICK_PID_NAME = ".NET: attach to process (pick PID)"
M.PROFILE_NAME = ".NET: launch profile (easy-dotnet)"

M.dap_configurations = {
  cs = {
    {
      type = "easy-dotnet",
      name = M.ATTACH_NAME,
      request = "attach",
      -- Same trick as easy-dotnet's own entry: hand over to its picker, abort this config.
      port = function()
        vim.schedule(function()
          vim.cmd("Dotnet debug attach")
        end)
        return require("dap").ABORT
      end,
    },
    {
      type = "coreclr",
      name = M.PICK_PID_NAME,
      request = "attach",
      processId = function()
        return require("dap.utils").pick_process({ filter = M.attachable })
      end,
    },
    require("myconfig.dotnet_container").configuration(),
  },
}

-- easy-dotnet appends its launch entry as name "easy-dotnet"; give it a readable name and put it
-- first in the F5 picker.
function M.relabel_dap()
  local dap = package.loaded.dap
  if not dap then
    return
  end
  local list = dap.configurations.cs or {}
  for i, c in ipairs(list) do
    if c.type == "easy-dotnet" and (c.name == "easy-dotnet" or c.name == M.PROFILE_NAME) then
      c.name = M.PROFILE_NAME
      table.remove(list, i)
      table.insert(list, 1, c)
      break
    end
  end
  dap.configurations.cs = list
end

---------------------------------------------------------------------------------------------
-- Keys and easy-dotnet options
---------------------------------------------------------------------------------------------
local blocked -- message shown by :Dotnet / the keys when easy-dotnet could not be set up

local function guard(fn)
  return function()
    if blocked then
      notify(blocked, vim.log.levels.WARN)
      return
    end
    fn()
  end
end

local function cmd(c)
  return guard(function()
    vim.cmd(c)
  end)
end

local function k(lhs, rhs, desc)
  return { lhs, rhs, desc = ".NET: " .. desc, mode = "n" }
end

M.keys = {
  k("<leader>nd", cmd("Dotnet debug profile"), "debug (pick project + launch profile)"),
  k("<leader>nD", cmd("Dotnet debug profile default"), "debug default project/profile"),
  k("<leader>na", cmd("Dotnet debug attach"), "attach to running process"),
  k("<leader>nr", cmd("Dotnet run profile"), "run (pick project + launch profile)"),
  k("<leader>nR", cmd("Dotnet run profile default"), "run default project/profile"),
  k("<leader>nb", cmd("Dotnet build quickfix"), "build project (quickfix)"),
  k("<leader>nB", cmd("Dotnet build solution quickfix"), "build solution (quickfix)"),
  k("<leader>no", cmd("Dotnet testrunner"), "toggle test runner"),
  k("<leader>ns", guard(function()
    require("easy-dotnet").stop()
  end), "stop running apps"),
  k("<leader>nn", cmd("Dotnet"), "command palette"),
  -- Shift-F5 / <leader>dt terminate, which kills an attached process; this detaches instead.
  k("<leader>nx", function()
    require("dap").disconnect({ terminateDebuggee = false })
  end, "detach debugger (keep process running)"),
}

local function tm(lhs, desc)
  return { lhs = lhs, desc = ".NET: " .. desc }
end

-- Buffer-local in test files and the runner window; defaults (<leader>r/t/d/p/e/g/R) would
-- shadow <leader>rn, <leader>t*, the <leader>d debug prefix, ...
M.test_mappings = {
  run_test_from_buffer = tm("<leader>nt", "run test"),
  run = tm("<leader>nt", "run test"),
  debug_test_from_buffer = tm("<leader>nT", "debug test"),
  debug_test = tm("<leader>nT", "debug test"),
  run_all_tests_from_buffer = tm("<leader>nf", "run all tests in file"),
  run_all = tm("<leader>nA", "run all tests"),
  peek_stack_trace_from_buffer = tm("<leader>np", "peek test output / stack trace"),
  peek_stacktrace = tm("<leader>np", "peek stack trace"),
  get_build_errors = tm("<leader>ne", "build errors"),
  go_to_file = tm("<leader>ng", "go to file"),
}

function M.opts()
  return {
    picker = "telescope",
    debugger = {
      engine = "dncdbg",
      bin_path = explicit_dncdbg(),
      console = "integratedTerminal",
    },
    lsp = { enabled = true },
    test_runner = {
      viewmode = "float",
      mappings = M.test_mappings,
    },
    auto_bootstrap_namespace = {
      enabled = true,
      type = "file_scoped",
      use_clipboard_json = { behavior = "never" },
    },
  }
end

---------------------------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------------------------
local function block(msg)
  blocked = msg
  notify(msg, vim.log.levels.WARN)
  -- lazy.nvim removes its :Dotnet stub on load; keep the command so it explains itself.
  pcall(vim.api.nvim_create_user_command, "Dotnet", function()
    notify(blocked, vim.log.levels.WARN)
  end, { nargs = "?", desc = ".NET: easy-dotnet is not set up" })
end

M.ready = false

function M.setup(opts)
  M.ensure_tools_path()
  opts = opts or M.opts()

  if not is_exe("dotnet") then
    return block("dotnet not found: .NET support (easy-dotnet) is off. Install the .NET 10 SDK; run dotfiles-doctor.")
  end
  if not M.easydotnet_path() then
    -- Not calling easy-dotnet's setup also keeps it from running `dotnet tool install -g` itself.
    return block("EasyDotnet not found: run `dotnet tool install -g EasyDotnet` (and"
      .. " `dotnet tool install -g roslyn-language-server --prerelease`), make sure "
      .. M.tools_dir() .. " is on PATH, restart nvim. Run dotfiles-doctor.")
  end
  if opts.lsp and opts.lsp.enabled ~= false and not M.roslyn_ls_path() then
    -- `dotnet-easydotnet roslyn start` would install it globally; keep the LSP off instead.
    opts.lsp.enabled = false
    notify("roslyn-language-server not found: C# LSP is off (debugging and tests still work)."
      .. " Install: dotnet tool install -g roslyn-language-server --prerelease, then restart nvim.",
      vim.log.levels.WARN)
  end

  require("easy-dotnet").setup(opts)
  M.relabel_dap()
  M.ready = true
end

return M
