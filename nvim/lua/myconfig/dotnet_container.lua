-- .NET container attach (#11): debug a .NET app running in a docker or podman container from nvim,
-- with breakpoints set in the host source files. Works for glibc (Debian/Ubuntu) and musl (alpine)
-- images, rootful docker and rootless podman, without changing the project.
--
-- WORKFLOW
--   1. Once: `dev-dncdbg-setup` puts the dncdbg builds in ~/.local/share/dncdbg (see BUILDS).
--   2. Start the project. Either
--        dev-compose-debug                    (compose project: `compose up -d` + an overlay that
--                                              mounts the builds read-only at /dbg; see its --help)
--        <engine> run ... -v ~/.local/share/dncdbg:/dbg:ro,z ...      (plain run)
--      or just start it as usual: without /dbg the builds are copied into the container
--      (`<engine> cp` to /.dncdbg, once per container per nvim session).
--   3. In nvim (started at the project root): <leader>nc, or F5 in a .cs buffer ->
--      ".NET: attach to container". Pick the container (all running docker AND podman containers,
--      `name  image  [engine]`, last used first); the .NET process inside is found automatically
--      (a list is shown when there are several). Breakpoints, F10/F11, dap-ui as usual.
--   4. Shift-F5 / <leader>dt DETACH from container sessions (the app keeps running; killing it
--      would stop a container whose app is PID 1). <leader>dl re-attaches (asks again).
--   `dotnet watch` restarts the app on every change: new PID, the session ends -> <leader>dl.
--   Breakpoints in hot-reloaded methods may not bind until the next restart (runtime limitation).
--
-- HOW IT ATTACHES: the adapter is `<engine> exec -i --user <uid of the target> <container>
-- <dncdbg> --interpreter=vscode` (VSCode's pipeTransport). dncdbg must run as the target's user:
-- attaching as root to a non-root process fails (0x80070057). The process list comes from
-- `<engine> exec -u 0 <container> sh -c <scan of /proc>` (processes with libcoreclr loaded; the
-- dotnet CLI, MSBuild, Roslyn, dotnet-watch and the debugger itself are skipped). Images without
-- a shell (chiseled/distroless) fall back to PID 1 and the image's user.
--
-- SOURCE MAPPING (sourceFileMap: container path prefix -> host path) is derived from the
-- container's bind mounts (`inspect` .Mounts, e.g. ./WebApi/WebApi -> /src gives
-- {"/src": "<abs>/WebApi/WebApi"}; named volumes such as obj/bin are skipped). If no bind mount
-- covers nvim's cwd (image built with `COPY . .`, or Docker Desktop reporting translated paths)
-- you are asked once per container for the container source root ([/src]; empty = no mapping),
-- which is mapped to the cwd. The PDB holds the paths of the build, so for a Release image built
-- in a `FROM sdk AS build` stage with WORKDIR /src that is /src as well.
--
-- BUILDS ($DNCDBG_CONTAINER_DIR, default ${XDG_DATA_HOME:-~/.local/share}/dncdbg; one dir each)
--   linux-<arch>         release build, glibc >= 2.38: .NET 10 images (Ubuntu 24.04 based)
--   linux-<arch>-compat  built by dev-dncdbg-setup in debian:12 (glibc >= 2.34): .NET 8/9 images
--                        (Debian 12), e.g. SaaSTemplate's `sdk:9.0` dev stage
--   linux-musl-<arch>    alpine images
--   The first build whose `dncdbg --version` runs inside the container is used (cached per
--   container). None runs -> the error names each build's failure (e.g. GLIBC_2.38 not found).
--   dotfiles-doctor shows the row "dncdbg-ctr".
--
-- LAUNCH.JSON (nvim/examples/dotnet/launch.json): VSCode's docker recipe works as-is:
--   { "type": "coreclr", "request": "attach", "processId": "${command:pickRemoteProcess}",
--     "pipeTransport": { "pipeProgram": "docker", "pipeArgs": ["exec", "-i", "my-api-1"],
--                        "debuggerPath": "/dbg/linux-x64/dncdbg" },          (optional here)
--     "sourceFileMap": { "/src": "${workspaceFolder}/WebApi" } }
--   For docker/podman `exec` pipes: no debuggerPath -> picked as above (overlay or copy);
--   "${command:pickRemoteProcess}" (or no processId) -> the container process picker;
--   no -u/--user -> `--user <uid of the target>` is added; no sourceFileMap -> from the mounts.
--   "${debuggerCommand}" inside pipeArgs is replaced by "<debuggerPath> <debuggerArgs>" (VSCode
--   semantics), otherwise both are appended. Stop detaches (detachOnStop, set "detachOnStop":
--   false to kill). "${command:pickProcess}" lists HOST processes (nvim-dap expands it first): use
--   pickRemoteProcess.
--
-- WSL2
--   * docker/podman inside the distro: same as native Linux.
--   * Docker Desktop with WSL integration: exec/cp/compose work, `:z` is ignored. `inspect` may
--     report translated mount sources (/run/desktop/mnt/host/...) that do not exist in the
--     distro: they are skipped and the source-root prompt maps the container path to the cwd.
--     Keep the project and ~/.local/share/dncdbg on the Linux filesystem.
--   * Windows-side Podman Desktop machine driven from WSL: bind mounts of distro paths do not
--     reach the VM -> do not use the overlay; the copy fallback works (exec/cp go over the
--     connection).
--   * F-key caveats: myconfig/dap.lua.
--
-- RELEASE IMAGES: attaching to a Release build works (stacks, pause, evaluate) but breakpoints do
-- not bind: the runtime cannot turn JIT optimizations off on attach ("Disabling JIT optimizations
-- failed" in the console; verified with dncdbg 1.3.0, justMyCode on and off, even with
-- DOTNET_JITMinOpts=1). Debug a Debug build: the compose dev stage (`dotnet watch`/`dotnet run`) or
-- `dotnet publish -c Debug`. justMyCode stays on (VSCode's default).
-- TROUBLESHOOTING
--   * Log of the debugger: launch.json "pipeTransport": { ..., "debuggerArgs":
--     ["--interpreter=vscode", "--log=/tmp/dncdbg.log"] } then `<engine> exec <ctr> cat /tmp/dncdbg.log`.
--   * Containers hardened with DOTNET_EnableDiagnostics=0 cannot be attached; a read-only rootfs
--     needs the /dbg mount (the copy fallback cannot write).
--   * :DapShowLog shows the adapter command line.
--   * "command `podman` of adapter `coreclr` exited with 1" right after "Detached" is harmless:
--     nvim-dap ends the adapter with SIGINT, which `podman exec` reports as status 1.
--   * dncdbg 1.3.0 occasionally crashes on detach ("exited with 139"; seen once in ~10 detaches):
--     the app keeps running; close dap-ui with <leader>du.
local M = {}

local uv = vim.uv
local TITLE = { title = ".NET container" }

M.NAME = ".NET: attach to container"
M.MOUNT = "/dbg" -- where dev-compose-debug mounts the builds
M.COPY_ROOT = "/.dncdbg" -- where the copy fallback puts them

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, TITLE)
end

local function dap()
  return require("dap")
end

---------------------------------------------------------------------------------------------
-- Host side: builds and engines
---------------------------------------------------------------------------------------------
function M.dir()
  local d = vim.env.DNCDBG_CONTAINER_DIR
  if d and d ~= "" then
    return vim.fs.normalize(d)
  end
  local data = vim.env.XDG_DATA_HOME
  if not data or data == "" then
    data = (vim.env.HOME or "") .. "/.local/share"
  end
  return vim.fs.normalize(data .. "/dncdbg")
end

-- Build names in probe order: release glibc, compat glibc, musl.
function M.build_names()
  local arch = require("myconfig.dotnet").rid():gsub("^linux%-", "")
  return { "linux-" .. arch, "linux-" .. arch .. "-compat", "linux-musl-" .. arch }
end

function M.host_builds()
  local dir, found = M.dir(), {}
  for _, b in ipairs(M.build_names()) do
    if vim.fn.executable(dir .. "/" .. b .. "/dncdbg") == 1 then
      found[#found + 1] = b
    end
  end
  return found
end

-- DEV_CONTAINER_ENGINE forces one engine; otherwise every installed CLI (a machine can run docker
-- AND podman containers at the same time).
function M.engines()
  local forced = vim.env.DEV_CONTAINER_ENGINE
  if forced == "docker" or forced == "podman" then
    return vim.fn.executable(forced) == 1 and { forced } or {}
  end
  local list = {}
  for _, e in ipairs({ "docker", "podman" }) do
    if vim.fn.executable(e) == 1 then
      list[#list + 1] = e
    end
  end
  return list
end

---------------------------------------------------------------------------------------------
-- Async helpers (nvim-dap runs configs and adapter functions inside a coroutine)
---------------------------------------------------------------------------------------------
local function in_coroutine()
  local co, main = coroutine.running()
  return co and not main
end

--- vim.system that yields when called from a coroutine (nvim-dap's), waits otherwise.
---@return { code: integer, stdout: string, stderr: string }
function M.run(cmd, opts)
  opts = opts or {}
  local sys = { text = true, timeout = opts.timeout or 5000 }
  if in_coroutine() then
    local co = coroutine.running()
    local ok, err = pcall(vim.system, cmd, sys, function(r)
      vim.schedule(function()
        coroutine.resume(co, r)
      end)
    end)
    if not ok then
      return { code = -1, stdout = "", stderr = tostring(err) }
    end
    return coroutine.yield()
  end
  local ok, proc = pcall(vim.system, cmd, sys)
  if not ok then
    return { code = -1, stdout = "", stderr = tostring(proc) }
  end
  return proc:wait()
end

-- Call fn(callback) (vim.ui.select / vim.ui.input) and wait for the callback inside a coroutine.
local function await(fn)
  local co = coroutine.running()
  local done, a, b = false, nil, nil
  fn(function(x, y)
    done, a, b = true, x, y
    if coroutine.status(co) == "suspended" then
      vim.schedule(function()
        coroutine.resume(co)
      end)
    end
  end)
  if not done then
    coroutine.yield()
  end
  return a, b
end

local function first_line(s)
  s = vim.trim(s or "")
  return s:match("[^\n]*") or s
end

---------------------------------------------------------------------------------------------
-- Containers
---------------------------------------------------------------------------------------------
--- Parse `<engine> ps --format '{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Status}}'`.
function M.parse_ps(text, engine)
  local list = {}
  for line in (text or ""):gmatch("[^\n]+") do
    local id, name, image, status = line:match("^([^\t]+)\t([^\t]*)\t([^\t]*)\t?(.*)$")
    if id and id ~= "" then
      list[#list + 1] = { id = id, name = name, image = image, status = status, engine = engine }
    end
  end
  return list
end

M.last = nil -- { engine, id, name } of the last container attached to

function M.list_containers()
  local all, seen = {}, {}
  for _, e in ipairs(M.engines()) do
    local r = M.run({ e, "ps", "--format", "{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Status}}" })
    if r.code == 0 then
      for _, c in ipairs(M.parse_ps(r.stdout, e)) do
        local key = c.id:sub(1, 12)
        if not seen[key] then -- podman-docker shim lists the same containers twice
          seen[key] = true
          all[#all + 1] = c
        end
      end
    end
  end
  local last = M.last
  if last then
    table.sort(all, function(a, b)
      local la = a.name == last.name and a.engine == last.engine
      local lb = b.name == last.name and b.engine == last.engine
      if la ~= lb then
        return la
      end
      return false
    end)
  end
  return all
end

function M.pick_container()
  local engines = M.engines()
  if #engines == 0 then
    notify("neither docker nor podman is installed (DEV_CONTAINER_ENGINE=" .. tostring(vim.env.DEV_CONTAINER_ENGINE)
      .. "). Run dotfiles-doctor.", vim.log.levels.ERROR)
    return nil
  end
  local list = M.list_containers()
  if #list == 0 then
    notify("no running containers (" .. table.concat(engines, ", ") .. ")", vim.log.levels.WARN)
    return nil
  end
  local width = 0
  for _, c in ipairs(list) do
    width = math.max(width, #c.name)
  end
  -- Always ask, even for a single container: no surprise attaches.
  return await(function(cb)
    vim.ui.select(list, {
      prompt = "Attach to container",
      format_item = function(c)
        return ("%-" .. width .. "s  %s  [%s]"):format(c.name, c.image, c.engine)
      end,
    }, cb)
  end)
end

function M.inspect(engine, id)
  local r = M.run({ engine, "inspect", id })
  if r.code ~= 0 then
    return nil, first_line(r.stderr)
  end
  local ok, data = pcall(vim.json.decode, r.stdout, { luanil = { object = true, array = true } })
  if not ok or type(data) ~= "table" then
    return nil, "cannot parse `" .. engine .. " inspect` output"
  end
  return data[1] or data
end

---------------------------------------------------------------------------------------------
-- Processes inside the container
---------------------------------------------------------------------------------------------
-- POSIX sh / busybox: "pid<TAB>uid<TAB>coreclr(1|0|?)<TAB>cmdline" for every process but itself.
-- .NET = has a diagnostics socket in /tmp or libcoreclr mapped. Without CAP_SYS_PTRACE (docker's
-- default) even root cannot read the maps of another user's process -> "?" (decided by cmdline).
local PS_SCRIPT = [[
for d in /proc/[0-9]*; do
  p=${d#/proc/}
  [ "$p" = "$$" ] && continue
  c=$(tr '\000' ' ' < "$d/cmdline" 2>/dev/null)
  [ -n "$c" ] || continue
  u=$(stat -c %u "$d" 2>/dev/null)
  if ls /tmp/dotnet-diagnostic-"$p"-* >/dev/null 2>&1; then
    m=1
  else
    grep -q libcoreclr "$d/maps" 2>/dev/null
    case $? in 0) m=1 ;; 1) m=0 ;; *) m='?' ;; esac
  fi
  printf '%s\t%s\t%s\t%s\n' "$p" "$u" "$m" "$c"
done
]]

function M.parse_procs(text)
  local list = {}
  for line in (text or ""):gmatch("[^\n]+") do
    local pid, uid, m, cmd = line:match("^(%d+)\t(%d*)\t([01?])\t(.*)$")
    if pid then
      local coreclr
      if m == "1" then
        coreclr = true
      elseif m == "0" then
        coreclr = false
      end
      list[#list + 1] = { pid = tonumber(pid), uid = uid ~= "" and uid or nil, coreclr = coreclr, cmd = vim.trim(cmd) }
    end
  end
  return list
end

-- dotnet CLI verbs that are tooling, not the app (`dotnet watch run` -> the app is its child).
local CLI_VERBS = {
  run = true, watch = true, build = true, test = true, publish = true, restore = true,
  msbuild = true, tool = true, ["build-server"] = true, format = true, pack = true,
}

--- Is this container process an app worth attaching to? (pure; proc from parse_procs)
function M.is_candidate(proc)
  if proc.coreclr == false then
    return false
  end
  local cmd = proc.cmd or ""
  local exe = cmd:match("^%S+") or ""
  local base = vim.fs.basename(exe)
  if base == "dotnet" then
    local arg = cmd:match("^%S+%s+(%S+)") or ""
    if CLI_VERBS[arg] then
      return false
    end
  end
  if cmd:find("/sdk/%d[^/]*/") then -- dotnet-watch.dll, MSBuild.dll, Roslyn from the SDK
    return false
  end
  for _, pat in ipairs(require("myconfig.dotnet").TOOLING) do
    if cmd:find(pat, 1, true) then
      return false
    end
  end
  if proc.coreclr == true then
    return true
  end
  -- maps unreadable: guess from the command line
  if base == "dotnet" then
    local arg = cmd:match("^%S+%s+(%S+)") or ""
    return arg == "exec" or arg:match("%.dll$") ~= nil
  end
  return exe:find("/bin/Debug/", 1, true) ~= nil or exe:find("/bin/Release/", 1, true) ~= nil
end

local function config_cmd(info)
  local cfg = info and info.Config or {}
  local parts = {}
  for _, key in ipairs({ "Entrypoint", "Cmd" }) do
    local v = cfg[key]
    if type(v) == "string" and v ~= "" then
      parts[#parts + 1] = v
    elseif type(v) == "table" then
      vim.list_extend(parts, v)
    end
  end
  return table.concat(parts, " ")
end

--- Processes in the container; nil + error when the scan is impossible. Images without a shell
--- give PID 1 (user and command line from `inspect`).
function M.list_processes(engine, id, info)
  local r = M.run({ engine, "exec", "-u", "0", id, "sh", "-c", PS_SCRIPT }, { timeout = 10000 })
  if r.code == 0 then
    return M.parse_procs(r.stdout)
  end
  local err = first_line(r.stderr ~= "" and r.stderr or r.stdout)
  if err:find("not found", 1, true) or err:find("no such file", 1, true) or err:find("No such file", 1, true) then
    info = info or M.inspect(engine, id)
    local user = info and info.Config and info.Config.User or ""
    user = user ~= "" and user or "0"
    return { { pid = 1, uid = user, coreclr = nil, cmd = config_cmd(info) .. "  (no shell in the image: PID 1)", noshell = true } }
  end
  return nil, err
end

function M.pick_process(engine, id, info)
  local procs, err = M.list_processes(engine, id, info)
  if not procs then
    notify(("cannot list processes in %s: %s"):format(id, err or "?"), vim.log.levels.ERROR)
    return nil
  end
  local cands = vim.tbl_filter(function(p)
    return p.noshell or M.is_candidate(p)
  end, procs)
  if #cands == 0 then
    local lines = vim.tbl_map(function(p)
      return ("  %d  uid %s  %s"):format(p.pid, p.uid or "?", p.cmd)
    end, procs)
    notify("no .NET process found in the container. Processes:\n" .. table.concat(lines, "\n"), vim.log.levels.ERROR)
    return nil
  end
  if #cands == 1 then
    notify(("attaching to PID %d: %s"):format(cands[1].pid, cands[1].cmd))
    return cands[1]
  end
  return await(function(cb)
    vim.ui.select(cands, {
      prompt = "Process to debug",
      format_item = function(p)
        return ("%-6d uid %-6s %s"):format(p.pid, p.uid or "?", p.cmd)
      end,
    }, cb)
  end)
end

---------------------------------------------------------------------------------------------
-- Source map and debugger
---------------------------------------------------------------------------------------------
local function under(path, root)
  return path == root or vim.startswith(path, root:gsub("/$", "") .. "/")
end

--- sourceFileMap from inspect's .Mounts: { [Destination] = Source } for bind-mounted host dirs.
--- Second result: true if one of them is nvim's cwd, inside it or contains it.
function M.source_map(mounts, cwd)
  local map, covers = {}, false
  cwd = vim.fs.normalize(cwd or vim.fn.getcwd())
  for _, m in ipairs(mounts or {}) do
    local src, dst = m.Source, m.Destination
    if m.Type == "bind" and type(src) == "string" and type(dst) == "string" and not under(dst, M.MOUNT)
      and not under(dst, M.COPY_ROOT) then
      local st = uv.fs_stat(src)
      if st and st.type == "directory" then
        src = vim.fs.normalize(src)
        map[dst] = src
        if under(src, cwd) or under(cwd, src) then
          covers = true
        end
      end
    end
  end
  return map, covers
end

local function has_mount(mounts, dst)
  for _, m in ipairs(mounts or {}) do
    if m.Destination == dst then
      return true
    end
  end
  return false
end

M._debugger = {} -- container id -> dncdbg path inside it
M._copied = {} -- container id -> true once the builds were copied in

local function probe(engine, id, root, builds)
  local errors = {}
  for _, b in ipairs(builds) do
    local path = root .. "/" .. b .. "/dncdbg"
    local r = M.run({ engine, "exec", id, path, "--version" }, { timeout = 20000 })
    if r.code == 0 then
      return path
    end
    local msg = (r.stderr or "") .. (r.stdout or "")
    local glibc = msg:match("(GLIBC[A-Z]*_[%d.]+)'? not found")
    errors[#errors + 1] = ("%s: %s"):format(b, glibc and (glibc .. " not found") or first_line(msg))
  end
  return nil, errors
end

--- Path of a dncdbg that runs inside the container (mounted /dbg, else copied to /.dncdbg).
function M.resolve_debugger(engine, id, mounts)
  if M._debugger[id] then
    return M._debugger[id]
  end
  local builds = M.host_builds()
  if #builds == 0 then
    return nil, ("no dncdbg builds in %s: run dev-dncdbg-setup (or set DNCDBG_CONTAINER_DIR)"):format(M.dir())
  end
  local root = M.MOUNT
  if not has_mount(mounts, M.MOUNT) then
    root = M.COPY_ROOT
    if not M._copied[id] then
      notify(("no %s mount: copying the debugger into the container (%s)"):format(M.MOUNT, M.COPY_ROOT))
      local r = M.run({ engine, "cp", M.dir() .. "/.", id .. ":" .. M.COPY_ROOT }, { timeout = 60000 })
      if r.code ~= 0 then
        return nil, ("`%s cp` into the container failed: %s\nRead-only rootfs? Start it with the debugger"
          .. " mounted instead: dev-compose-debug, or -v %s:%s:ro,z"):format(engine, first_line(r.stderr), M.dir(), M.MOUNT)
      end
      M._copied[id] = true
    end
  end
  local path, errors = probe(engine, id, root, builds)
  if not path then
    local hint = "dncdbg does not run in this container:\n  " .. table.concat(errors, "\n  ")
    local names = M.build_names()
    if not vim.tbl_contains(builds, names[2]) then
      hint = hint .. "\nThe compat build (glibc 2.34, .NET 8/9 Debian 12 images) is missing: dev-dncdbg-setup"
    elseif not vim.tbl_contains(builds, names[3]) then
      hint = hint .. "\nThe musl build (alpine images) is missing: dev-dncdbg-setup"
    end
    return nil, hint
  end
  M._debugger[id] = path
  return path
end

---------------------------------------------------------------------------------------------
-- Configuration (F5 / <leader>nc) and the pipeTransport adapter
---------------------------------------------------------------------------------------------
local roots = {} -- container name -> container source root answered at the prompt

local function aborted()
  return { type = "coreclr", request = "attach", name = M.NAME, processId = dap().ABORT }
end

--- Interactive: container -> process -> debugger -> source map. Runs in nvim-dap's coroutine.
function M.build_config()
  if #M.host_builds() == 0 then
    notify(("no dncdbg builds in %s: run dev-dncdbg-setup (or set DNCDBG_CONTAINER_DIR). Run dotfiles-doctor.")
      :format(M.dir()), vim.log.levels.ERROR)
    return aborted()
  end
  local ctr = M.pick_container()
  if not ctr then
    return aborted()
  end
  local info, ierr = M.inspect(ctr.engine, ctr.id)
  if not info then
    notify(("`%s inspect %s` failed: %s"):format(ctr.engine, ctr.name, ierr or "?"), vim.log.levels.ERROR)
    return aborted()
  end
  local mounts = info.Mounts or {}
  local proc = M.pick_process(ctr.engine, ctr.id, info)
  if not proc then
    return aborted()
  end
  local path, derr = M.resolve_debugger(ctr.engine, ctr.id, mounts)
  if not path then
    notify(derr, vim.log.levels.ERROR)
    return aborted()
  end
  local map, covers = M.source_map(mounts)
  if not covers then
    local default = roots[ctr.name] or "/src"
    local answer = await(function(cb)
      vim.ui.input({ prompt = ("Container source root (empty = none) [%s]: "):format(default), default = default }, cb)
    end)
    if answer == nil then
      return aborted()
    end
    answer = vim.trim(answer)
    roots[ctr.name] = answer
    if answer ~= "" then
      map[answer] = vim.fs.normalize(vim.fn.getcwd())
    end
  end
  M.last = { engine = ctr.engine, id = ctr.id, name = ctr.name }
  return {
    type = "coreclr",
    request = "attach",
    name = M.NAME,
    processId = proc.pid,
    justMyCode = true,
    detachOnStop = true,
    sourceFileMap = map,
    pipeTransport = {
      pipeProgram = ctr.engine,
      pipeArgs = { "exec", "-i", "--user", tostring(proc.uid or "0"), ctr.id },
      debuggerPath = path,
      quoteArgs = false,
    },
  }
end

--- The F5 entry: a callable config (nvim-dap calls it when the session starts).
function M.configuration()
  return setmetatable({ type = "coreclr", request = "attach", name = M.NAME }, {
    __call = function()
      return M.build_config()
    end,
  })
end

function M.attach()
  dap().run(M.configuration(), { new = true })
end

M.key = {
  "<leader>nc",
  function()
    M.attach()
  end,
  desc = ".NET: attach to a process in a container",
  mode = "n",
}

-- `exec` options that take a value (docker and podman).
local EXEC_VALUE_OPTS = {
  ["-u"] = true, ["--user"] = true, ["-w"] = true, ["--workdir"] = true, ["-e"] = true, ["--env"] = true,
  ["--env-file"] = true, ["--detach-keys"] = true, ["--preserve-fd"] = true,
}

--- Container of a `<engine> exec [opts] CONTAINER ...` argument list, its index, and whether a
--- user was given.
function M.exec_target(args)
  if args[1] ~= "exec" then
    return nil
  end
  local i, has_user = 2, false
  while i <= #args do
    local a = args[i]
    if a == "-u" or a == "--user" or a:match("^%-%-user=") or a:match("^%-u.") then
      has_user = true
    end
    if a == "--" then
      return args[i + 1], i + 1, has_user
    elseif EXEC_VALUE_OPTS[a] then
      i = i + 2
    elseif a:sub(1, 1) == "-" then
      i = i + 1
    else
      return a, i, has_user
    end
  end
  return nil
end

local function is_engine(program)
  local base = vim.fs.basename(program or "")
  return base == "docker" or base == "podman"
end

local PICK = { ["${command:pickRemoteProcess}"] = true, ["${command:pickProcess}"] = true, [""] = true }

--- coreclr adapter for configs with `pipeTransport` (called by myconfig/dotnet.lua).
function M.pipe_adapter(cb, config)
  local pt = config.pipeTransport
  if type(pt) ~= "table" or type(pt.pipeProgram) ~= "string" then
    notify("pipeTransport needs a pipeProgram", vim.log.levels.ERROR)
    return
  end
  local args = vim.deepcopy(pt.pipeArgs or {})
  local debugger = pt.debuggerPath

  local ctr, ctr_i, has_user = M.exec_target(args)
  if is_engine(pt.pipeProgram) and ctr then
    local engine = vim.fs.basename(pt.pipeProgram)
    local info
    local function get_info()
      if info == nil then
        info = M.inspect(pt.pipeProgram, ctr) or false
      end
      return info or nil
    end
    local proc
    if config.processId == nil or PICK[config.processId] then
      proc = M.pick_process(pt.pipeProgram, ctr, get_info())
      if not proc then
        return
      end
      config.processId = proc.pid
    elseif type(config.processId) == "string" then
      config.processId = tonumber(config.processId) or config.processId
    end
    if not has_user then
      local uid = proc and proc.uid
      if not uid then
        local r = M.run({ pt.pipeProgram, "exec", ctr, "stat", "-c", "%u", "/proc/" .. tostring(config.processId) })
        uid = r.code == 0 and vim.trim(r.stdout) or nil
      end
      if uid and uid ~= "" then
        table.insert(args, 2, "--user")
        table.insert(args, 3, tostring(uid))
        ctr_i = ctr_i + 2
      end
    end
    if not debugger or debugger == "" then
      local i = get_info()
      local path, err = M.resolve_debugger(pt.pipeProgram, ctr, i and i.Mounts or {})
      if not path then
        notify(err, vim.log.levels.ERROR)
        return
      end
      debugger = path
    end
    if config.sourceFileMap == nil then
      local i = get_info()
      local map = M.source_map(i and i.Mounts or {})
      if next(map) then
        config.sourceFileMap = map
      end
    end
    config.detachOnStop = config.detachOnStop ~= false
    M.last = { engine = engine, id = ctr, name = ctr }
  end
  if not debugger or debugger == "" then
    notify("pipeTransport.debuggerPath is required for pipeProgram " .. pt.pipeProgram, vim.log.levels.ERROR)
    return
  end

  local dargs = pt.debuggerArgs or { "--interpreter=vscode" }
  local dcmd = table.concat(vim.list_extend({ debugger }, dargs), " ")
  local replaced = false
  for i, a in ipairs(args) do
    if type(a) == "string" and a:find("${debuggerCommand}", 1, true) then
      args[i] = a:gsub("%${debuggerCommand}", function()
        return dcmd
      end)
      replaced = true
    end
  end
  if not replaced then
    table.insert(args, debugger)
    vim.list_extend(args, dargs)
  end
  cb({
    type = "executable",
    command = pt.pipeProgram,
    args = args,
    options = { cwd = pt.pipeCwd },
  })
end

return M
