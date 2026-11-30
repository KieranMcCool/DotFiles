-- Python debugging (#12): nvim-dap-python on top of the debug core in myconfig/dap.lua.
-- Plugin specs live in myconfig/plugins/dap_python.lua. .vscode/launch.json stays the source
-- of truth; this module adds zero-setup configs, venv detection, test keymaps and an attach
-- helper. A commented launch.json to copy lives in nvim/examples/python/launch.json.
--
-- TWO INTERPRETERS
--   * Adapter interpreter: runs `python -m debugpy.adapter`, so it needs the debugpy package.
--     Looked up in the same order as bin/dotfiles-doctor (keep the two in sync):
--       $DEBUGPY_PYTHON, ~/.virtualenvs/debugpy/bin/python,
--       stdpath("data")/mason/packages/debugpy/venv/bin/python, python3 on PATH
--     The first one that can `import debugpy` wins (probed on the first launch, cached once found).
--     Install: python3 -m venv ~/.virtualenvs/debugpy && ~/.virtualenvs/debugpy/bin/pip install debugpy
--     Attach configs never need it (the adapter runs inside the debugged process).
--   * Program interpreter: runs your code; it does NOT need debugpy (debugpy injects itself).
--     "python"/"pythonPath" in the config wins (launch.json), else $VIRTUAL_ENV, else
--     $CONDA_PREFIX (nvim-dap-python order: an auto-activated conda base shadows project venvs),
--     else $UV_PROJECT_ENVIRONMENT, else the first .venv/venv/env/.env (with bin/python) found
--     walking up from the current file to the cwd, then in LSP root dirs, else python3 on PATH.
--     uv projects use .venv, so they work without running uv. Poetry/pipenv venvs outside the
--     project: start nvim from the activated shell (VIRTUAL_ENV) or set "python" in launch.json.
--     "${command:python.interpreterPath}" (VSCode) resolves to the program interpreter.
--
-- CONFIGS (F5 picker in python buffers, next to the launch.json ones)
--   Python: current file              program = ${file}, cwd = ${workspaceFolder}
--   Python: current file (args)       prompts for arguments (shell-like splitting)
--   Python: attach to debugpy (host:port)
--       prompts "debugpy host:port [localhost:5678]", "Local root [<cwd>]", "Remote root [/app]"
--       (empty = default; defaults remember the last answers this session; Esc aborts)
-- KEYS (python buffers only)
--   <leader>dn  debug nearest test (method/function)   <leader>dN  debug test class
--   <leader>df  debug current file
--   Test runner: pytest if the cwd has pytest.ini / conftest.py / [tool.pytest] in pyproject.toml /
--   [tool:pytest] in setup.cfg / [pytest] in tox.ini; django if manage.py; pytest if the project
--   venv has a pytest executable; else unittest. Start nvim at the project root.
--
-- ATTACH TO A CONTAINER (or any process started with debugpy --listen)
--   $(dev-container-engine) run --rm -p 127.0.0.1:5678:5678 -v "$PWD":/app:Z -w /app python:3.12-slim \
--     sh -c 'pip install debugpy && python -m debugpy --listen 0.0.0.0:5678 --wait-for-client main.py'
--   Inside the container debugpy must listen on 0.0.0.0 (127.0.0.1 is unreachable through the
--   port publish). Publish on 127.0.0.1 on the host. Path mapping: Local root = the directory
--   nvim sees (the bind-mounted source), Remote root = where it is mounted in the container.
--   Attach configs are normalised before connecting, so launch.json may use any VSCode/ptvsd
--   style: "connect": {host, port} or "host:port", top-level host/port, string ports
--   (${input:...}), top-level localRoot/remoteRoot. "localhost" is rewritten to 127.0.0.1
--   (nvim-dap only tries the first address and localhost may resolve to ::1 first, while
--   docker/podman publishes and debugpy listen on IPv4); use an explicit "::1" for IPv6.
--
-- WSL2
--   Same code path (WSL reports linux). debugpy and project venvs must be Linux installs inside
--   the distro; keep projects on the Linux filesystem (venvs on /mnt/c are slow and break).
--   Docker Desktop with WSL integration or podman inside the distro: published ports are
--   localhost in the distro, so the localhost:5678 default works and Local root is the Linux
--   path you mounted. A Windows-side engine without WSL integration publishes on the Windows
--   host: with NAT networking use the host IP (ip route show default | awk '{print $3}') or set
--   networkingMode=mirrored in %UserProfile%\.wslconfig. F-key caveats: see myconfig/dap.lua.
local M = {}

local uv = vim.uv
local INTERPRETER_PLACEHOLDER = "${command:python.interpreterPath}"
local DEFAULT_PORT = 5678

local function dap()
  return require("dap")
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "dap-python" })
end

local function is_exe(path)
  return type(path) == "string" and path ~= "" and vim.fn.executable(path) == 1
end

local function is_dir(path)
  local st = uv.fs_stat(path)
  return st ~= nil and st.type == "directory"
end

---------------------------------------------------------------------------------------------
-- Adapter interpreter (needs debugpy)
---------------------------------------------------------------------------------------------
-- Same order as detect_debugpy in bin/dotfiles-doctor.
function M.debugpy_candidates()
  local list = {}
  local function add(p)
    if p and p ~= "" then
      list[#list + 1] = p
    end
  end
  add(vim.env.DEBUGPY_PYTHON)
  if vim.env.HOME and vim.env.HOME ~= "" then
    add(vim.env.HOME .. "/.virtualenvs/debugpy/bin/python")
  end
  add(vim.fn.stdpath("data") .. "/mason/packages/debugpy/venv/bin/python")
  add(vim.fn.exepath("python3"))
  return list
end

local debugpy_cache

-- First candidate that can import debugpy; cached on success only, so installing debugpy
-- mid-session works without a restart.
function M.debugpy_python()
  if debugpy_cache then
    return debugpy_cache
  end
  for _, py in ipairs(M.debugpy_candidates()) do
    if is_exe(py) then
      -- -B: no .pyc files; cwd /: don't import a debugpy.py from the project.
      local ok, res = pcall(function()
        return vim.system({ py, "-B", "-c", "import debugpy" }, { cwd = "/", timeout = 5000 }):wait()
      end)
      if ok and res.code == 0 then
        debugpy_cache = py
        return py
      end
    end
  end
  return nil
end

---------------------------------------------------------------------------------------------
-- Program interpreter (runs the user's code)
---------------------------------------------------------------------------------------------
local function venv_python(dir)
  for _, name in ipairs({ ".venv", "venv", "env", ".env" }) do
    local venv = dir .. "/" .. name
    if is_dir(venv) and is_exe(venv .. "/bin/python") then
      return venv .. "/bin/python"
    end
  end
end

-- Project venv (or python3) without looking at VIRTUAL_ENV/CONDA_PREFIX: used as
-- nvim-dap-python's resolve_python, which is only consulted when those are unset.
function M.project_python(bufnr)
  local cwd = vim.fs.normalize(vim.fn.getcwd())

  local uvenv = vim.env.UV_PROJECT_ENVIRONMENT
  if uvenv and uvenv ~= "" then
    local dir = vim.fs.normalize(uvenv)
    if dir:sub(1, 1) ~= "/" then
      dir = cwd .. "/" .. dir
    end
    if is_exe(dir .. "/bin/python") then
      return dir .. "/bin/python"
    end
  end

  -- Walk up from the buffer's directory to the cwd (monorepos: svc/.venv beats ./.venv).
  local name = vim.api.nvim_buf_get_name(bufnr or 0)
  if name ~= "" and not name:find("^%w+://") then
    local dir = vim.fs.dirname(vim.fs.normalize(vim.fn.fnamemodify(name, ":p")))
    if vim.fs.relpath(cwd, dir) then
      while dir and dir ~= cwd and #dir > #cwd do
        local py = venv_python(dir)
        if py then
          return py
        end
        dir = vim.fs.dirname(dir)
      end
    end
  end

  local py = venv_python(cwd)
  if py then
    return py
  end

  local seen = {}
  local clients = vim.list_extend(vim.lsp.get_clients({ bufnr = bufnr or 0 }), vim.lsp.get_clients())
  for _, client in ipairs(clients) do
    local root = client.config and client.config.root_dir
    if root and not seen[root] then
      seen[root] = true
      py = venv_python(root)
      if py then
        return py
      end
    end
  end

  -- Not nil: nvim-dap-python would then run the program with the adapter interpreter, whose
  -- venv lacks the project's dependencies.
  local sys = vim.fn.exepath("python3")
  return sys ~= "" and sys or nil
end

-- What nvim-dap-python will use for a config without python/pythonPath.
function M.program_python(bufnr)
  if vim.env.VIRTUAL_ENV and vim.env.VIRTUAL_ENV ~= "" then
    return vim.env.VIRTUAL_ENV .. "/bin/python"
  end
  if vim.env.CONDA_PREFIX and vim.env.CONDA_PREFIX ~= "" then
    return vim.env.CONDA_PREFIX .. "/bin/python"
  end
  return M.project_python(bufnr)
end

---------------------------------------------------------------------------------------------
-- Test runner detection
---------------------------------------------------------------------------------------------
local function file_contains(path, needle)
  local f = io.open(path, "r")
  if not f then
    return false
  end
  local data = f:read("*a") or ""
  f:close()
  return data:find(needle, 1, true) ~= nil
end

function M.test_runner()
  local cwd = vim.fn.getcwd()
  if uv.fs_stat(cwd .. "/pytest.ini") or uv.fs_stat(cwd .. "/conftest.py")
    or file_contains(cwd .. "/pyproject.toml", "[tool.pytest")
    or file_contains(cwd .. "/setup.cfg", "[tool:pytest]")
    or file_contains(cwd .. "/tox.ini", "[pytest]") then
    return "pytest"
  end
  if uv.fs_stat(cwd .. "/manage.py") then
    return "django"
  end
  local py = M.program_python()
  if py and is_exe(vim.fs.dirname(py) .. "/pytest") then
    return "pytest" -- pytest also runs unittest.TestCase classes
  end
  return "unittest"
end

---------------------------------------------------------------------------------------------
-- Config normalisation (runs in the adapter function, after variable expansion)
---------------------------------------------------------------------------------------------
-- "host:port", "[v6]:port", "port" or "host" -> host, port (port may be nil if malformed).
function M.parse_hostport(str, default_host)
  str = vim.trim(str or "")
  default_host = default_host or "localhost"
  if str == "" then
    return default_host, DEFAULT_PORT
  end
  local h, p = str:match("^%[(.+)%]:(.*)$")
  if not h then
    h, p = str:match("^([^:]*):([^:]*)$")
  end
  if not h then
    if str:match("^%d+$") then
      return default_host, tonumber(str)
    end
    return str, DEFAULT_PORT
  end
  return (h ~= "" and h or default_host), tonumber(p)
end

---@return table|nil config, string|nil err
function M.normalize(config)
  for _, key in ipairs({ "python", "pythonPath" }) do
    local v = config[key]
    if v == INTERPRETER_PLACEHOLDER then
      config[key] = M.program_python()
    elseif type(v) == "table" and v[1] == INTERPRETER_PLACEHOLDER then
      v[1] = M.program_python()
    end
  end

  if config.request ~= "attach" then
    return config
  end

  local c = config.connect
  if type(c) == "string" then
    local host, port = M.parse_hostport(c)
    if not port then
      return nil, ("invalid connect %q (expected host:port)"):format(c)
    end
    c = { host = host, port = port }
  elseif c == nil and (config.host ~= nil or config.port ~= nil) then
    c = { host = config.host, port = config.port }
    config.host, config.port = nil, nil
  end
  if type(c) == "table" then
    if c.port ~= nil then
      local n = tonumber(c.port)
      if not n then
        return nil, ("invalid port %q"):format(tostring(c.port))
      end
      c.port = n
    end
    if c.host == nil or c.host == "" or c.host == "localhost" then
      c.host = "127.0.0.1"
    end
    config.connect = c
  end

  if config.localRoot ~= nil or config.remoteRoot ~= nil then
    config.pathMappings = config.pathMappings or {}
    table.insert(config.pathMappings, {
      localRoot = config.localRoot or vim.fn.getcwd(),
      remoteRoot = config.remoteRoot or "/app",
    })
    config.localRoot, config.remoteRoot = nil, nil
  end
  for _, m in ipairs(config.pathMappings or {}) do
    if type(m.localRoot) == "string" then
      m.localRoot = vim.fs.normalize(m.localRoot)
    end
  end
  return config
end

local function wrap_adapter(orig)
  return function(cb, config, ...)
    local _, err = M.normalize(config)
    if err then
      notify(("%s: %s"):format(config.name or "python", err), vim.log.levels.ERROR)
      return
    end
    if config.request == "attach" then
      return orig(cb, config, ...)
    end
    local py = M.debugpy_python()
    if not py then
      notify(table.concat({
        "debugpy not found (needed to launch Python debugging). Install it with:",
        "  python3 -m venv ~/.virtualenvs/debugpy && ~/.virtualenvs/debugpy/bin/pip install debugpy",
        "or set DEBUGPY_PYTHON to a python that has it; run dotfiles-doctor to check.",
      }, "\n"), vim.log.levels.ERROR)
      return
    end
    return orig(function(adapter)
      adapter.command = py
      cb(adapter)
    end, config, ...)
  end
end

---------------------------------------------------------------------------------------------
-- Configurations
---------------------------------------------------------------------------------------------
-- vim.ui.input from inside nvim-dap's config coroutine (works with sync and async UIs).
local function input(prompt)
  local co = coroutine.running()
  assert(co, "input() must run in a coroutine")
  local done, result = false, nil
  vim.ui.input({ prompt = prompt }, function(value)
    done, result = true, value
    if coroutine.status(co) == "suspended" then
      vim.schedule(function()
        coroutine.resume(co)
      end)
    end
  end)
  if not done then
    coroutine.yield()
  end
  return result
end

local current_file = {
  type = "debugpy",
  request = "launch",
  name = "Python: current file",
  program = "${file}",
  cwd = "${workspaceFolder}",
  console = "integratedTerminal",
}

local current_file_args = vim.tbl_extend("force", current_file, {
  name = "Python: current file (args)",
  args = function()
    local str = input("Arguments: ")
    if str == nil then
      return dap().ABORT
    end
    return require("dap.utils").splitstr(str)
  end,
})

local last_attach = { hostport = "localhost:" .. DEFAULT_PORT, remote_root = "/app" }

local ATTACH_NAME = "Python: attach to debugpy (host:port)"
local attach = setmetatable({ type = "debugpy", request = "attach", name = ATTACH_NAME }, {
  -- nvim-dap calls this inside a coroutine before variable expansion.
  __call = function()
    local aborted = { type = "debugpy", request = "attach", name = ATTACH_NAME, connect = dap().ABORT }
    local hp = input(("debugpy host:port [%s]: "):format(last_attach.hostport))
    if hp == nil then
      return aborted
    end
    hp = vim.trim(hp) ~= "" and vim.trim(hp) or last_attach.hostport
    local host, port = M.parse_hostport(hp)
    if not port then
      notify(("invalid host:port %q"):format(hp), vim.log.levels.ERROR)
      return aborted
    end
    local default_local = last_attach.local_root or vim.fn.getcwd()
    local lroot = input(("Local root [%s]: "):format(default_local))
    if lroot == nil then
      return aborted
    end
    lroot = vim.trim(lroot) ~= "" and vim.fs.normalize(vim.trim(lroot)) or default_local
    local rroot = input(("Remote root [%s]: "):format(last_attach.remote_root))
    if rroot == nil then
      return aborted
    end
    rroot = vim.trim(rroot) ~= "" and vim.trim(rroot) or last_attach.remote_root
    last_attach.hostport, last_attach.local_root, last_attach.remote_root = hp, lroot, rroot
    return {
      type = "debugpy",
      request = "attach",
      name = ATTACH_NAME,
      connect = { host = host, port = port },
      pathMappings = { { localRoot = lroot, remoteRoot = rroot } },
      justMyCode = true,
    }
  end,
})

function M.configurations()
  return { current_file, current_file_args, attach }
end

---------------------------------------------------------------------------------------------
-- Keymaps (lazy.nvim keys on the nvim-dap spec; buffer-local in python buffers)
---------------------------------------------------------------------------------------------
local function test_opts()
  return { config = { cwd = vim.fn.getcwd() } } -- unittest module paths are cwd-relative
end

M.keys = {
  { "<leader>dn", function() require("dap-python").test_method(test_opts()) end,
    desc = "Debug: nearest test (python)", ft = "python" },
  { "<leader>dN", function() require("dap-python").test_class(test_opts()) end,
    desc = "Debug: test class (python)", ft = "python" },
  { "<leader>df", function() dap().run(current_file) end,
    desc = "Debug: current file (python)", ft = "python" },
}

---------------------------------------------------------------------------------------------
-- Setup (nvim-dap-python's lazy config; runs before nvim-dap's own config)
---------------------------------------------------------------------------------------------
function M.setup()
  local dp = require("dap-python")
  -- "python3" is a placeholder: the wrapper sets the adapter command per launch.
  dp.setup("python3", { include_configs = false, console = "integratedTerminal" })
  dp.resolve_python = function()
    return M.project_python()
  end
  dp.test_runner = M.test_runner

  local d = dap()
  local wrapped = wrap_adapter(d.adapters.python)
  d.adapters.python = wrapped
  d.adapters.debugpy = wrapped

  require("myconfig.dap").register({
    aliases = { python = "debugpy" }, -- no-op guard: both names are registered above
    configurations = { python = M.configurations() },
  })
end

return M
