-- launch.json `compounds` for nvim-dap (which ignores them). Loaded from myconfig.dap.setup().
--
--   * Every compound in ./.vscode/launch.json shows up in the F5 / <leader>dd picker as
--     "<name> (compound)", after the plain configurations (provider "myconfig.compounds").
--   * Selecting one starts all of its `configurations` as concurrent sessions, in file order.
--     All names and adapters are checked first: an unknown name, a nested compound or a missing
--     adapter (e.g. coreclr before .NET is set up) is an ERROR and nothing is started.
--     ${input:...} prompts of the children are asked one after another, not all at once.
--   * Stop: Shift-F5 / <leader>dt on a session of a compound with "stopAll": true stops every
--     session of that compound (VSCode semantics); without stopAll it stops the focused session
--     only. <leader>dT always stops the whole compound (or every session when the focused one is
--     not part of a compound). A session that ends by itself never stops its siblings.
--     :DapTerminate and Ctrl-Shift-F5 (restart) act on the focused session only.
--   * <leader>ds picks the focused session (dap-ui shows the focused session only).
--   * <leader>dl re-runs the last compound (launch.json is re-read, inputs are asked again)
--     until a plain configuration is started.
--   * `presentation.hidden` hides a configuration or compound from the picker (hidden configs
--     can still be used by compounds); `presentation.order` sorts them; `group` is ignored.
--   * preLaunchTask on a compound only warns (as for configurations); `folder` (multi-root) is
--     ignored.
--
-- Group membership is a `__myconfigCompound` field on each child's config. It is taken off the
-- config while the launch/attach request is sent (initialize listeners below), so adapters
-- never see it; js-debug child sessions belong to the group of their root session.
local M = {}

M.type = "myconfig.compound"
local TAG = "__myconfigCompound"

local state = {
  counter = 0,
  groups = {}, -- [tag] = { name =, stopAll = }
  last = nil, -- compound pseudo-config of the last compound run (for run_last)
  hidden_tags = setmetatable({}, { __mode = "k" }), -- [session] = tag, while launch is sent
}

local function dap()
  return require("dap")
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "DAP compounds" })
end

local function launch_json()
  local path = vim.fn.getcwd() .. "/.vscode/launch.json"
  local fp = io.open(path, "r")
  if not fp then
    return nil
  end
  local contents = fp:read("*a")
  fp:close()
  -- parse errors are already reported by nvim-dap's own launch.json provider
  local ok, data = pcall(require("myconfig.dap").jsonc_decode, contents)
  return ok and type(data) == "table" and data or nil
end

-- VSCode `presentation`: drop hidden entries, stable-sort by order (entries without one last).
local function present(list)
  local tmp = {}
  for i, c in ipairs(list or {}) do
    local p = type(c) == "table" and rawget(c, "presentation")
    p = type(p) == "table" and p or {}
    if p.hidden ~= true then
      tmp[#tmp + 1] = { c = c, i = i, order = tonumber(p.order) }
    end
  end
  table.sort(tmp, function(a, b)
    if a.order and b.order and a.order ~= b.order then
      return a.order < b.order
    elseif (a.order == nil) ~= (b.order == nil) then
      return a.order ~= nil
    end
    return a.i < b.i
  end)
  return vim.tbl_map(function(e) return e.c end, tmp)
end

local function pseudo(c)
  return {
    type = M.type,
    request = "launch",
    name = c.name .. " (compound)",
    compound = c.name,
    configurations = c.configurations,
    stopAll = c.stopAll == true,
    preLaunchTask = c.preLaunchTask,
  }
end

local function valid(c)
  return type(c) == "table" and type(c.name) == "string" and type(c.configurations) == "table"
end

--- Compound pseudo-configs for the picker (hidden ones excluded).
function M.read_compounds()
  local data = launch_json()
  local out = {}
  for _, c in ipairs(present(data and data.compounds)) do
    if valid(c) then
      out[#out + 1] = pseudo(c)
    end
  end
  return out
end

---------------------------------------------------------------------------------------------
-- Starting a compound (runs inside nvim-dap's run coroutine, as the "adapter" of the pseudo-config)
---------------------------------------------------------------------------------------------
local warned_folder = false

local function start(cc)
  local d = dap()
  local name = cc.compound or cc.name
  local ok, configs = pcall(require("dap.ext.vscode").getconfigs)
  if not ok then
    notify(("compound %q: can't read launch.json: %s"):format(name, configs), vim.log.levels.ERROR)
    return
  end
  local by_name, compound_names = {}, {}
  for _, c in ipairs(configs) do
    if by_name[c.name] == nil then
      by_name[c.name] = c
    end
  end
  for _, c in ipairs((launch_json() or {}).compounds or {}) do
    if valid(c) then
      compound_names[c.name] = true
    end
  end

  local children, missing, nested = {}, {}, {}
  for _, ref in ipairs(cc.configurations or {}) do
    local cname = ref
    if type(ref) == "table" then
      cname = ref.name
      if ref.folder ~= nil and not warned_folder then
        warned_folder = true
        notify(("compound %q: `folder` (multi-root workspaces) is ignored"):format(name), vim.log.levels.WARN)
      end
    end
    if type(cname) == "string" and by_name[cname] then
      children[#children + 1] = by_name[cname]
    elseif type(cname) == "string" and compound_names[cname] then
      nested[#nested + 1] = cname
    else
      missing[#missing + 1] = type(cname) == "string" and cname or vim.inspect(ref)
    end
  end
  if #nested > 0 then
    notify(("compound %q: nested compounds are not supported (%s)"):format(name, table.concat(nested, ", ")),
      vim.log.levels.ERROR)
    return
  elseif #missing > 0 then
    notify(("compound %q: no configuration named %s in launch.json"):format(name, table.concat(missing, ", ")),
      vim.log.levels.ERROR)
    return
  elseif #children == 0 then
    notify(("compound %q has no configurations"):format(name), vim.log.levels.WARN)
    return
  end

  local no_adapter, seen, pickers = {}, {}, 0
  for _, c in ipairs(children) do
    local t = tostring(c.type)
    if d.adapters[c.type] == nil and not seen[t] then
      seen[t] = true
      no_adapter[#no_adapter + 1] = t
    end
    local dump = vim.inspect(c)
    if dump:find("${command:pickProcess}", 1, true) or dump:find("${command:pickFile}", 1, true) then
      pickers = pickers + 1
    end
  end
  if #no_adapter > 0 then
    notify(("compound %q: no debug adapter for type(s) %s; nothing started (see dotfiles-doctor)")
      :format(name, table.concat(no_adapter, ", ")), vim.log.levels.ERROR)
    return
  end
  if pickers > 1 then
    notify(("compound %q: %d configurations use ${command:pickProcess/pickFile}; their pickers may overlap")
      :format(name, pickers), vim.log.levels.WARN)
  end

  state.counter = state.counter + 1
  local tag = name .. "#" .. state.counter
  state.groups[tag] = { name = name, stopAll = cc.stopAll == true }

  -- ${input:..} prompts: resolve here, one child after the other (this is a coroutine); the
  -- resolved copy has no __call metatable, so dap.run does not prompt again.
  local resolved = {}
  for _, c in ipairs(children) do
    local mt = getmetatable(c)
    if mt and type(mt.__call) == "function" then
      c = c()
    else
      c = vim.deepcopy(c)
    end
    c[TAG] = tag
    resolved[#resolved + 1] = c
  end

  state.last = cc
  for _, c in ipairs(resolved) do
    d.run(c, { new = true })
  end
end

---------------------------------------------------------------------------------------------
-- Sessions
---------------------------------------------------------------------------------------------
local function root_of(s)
  while s.parent do
    s = s.parent
  end
  return s
end

--- Compound tag of a session (or of its root, for js-debug child sessions), nil if none.
function M.group_of(session)
  if not session then
    return nil
  end
  local root = root_of(session)
  return root.config and root.config[TAG] or state.hidden_tags[root]
end

--- Live root sessions of a compound, by session id.
function M.group_sessions(tag)
  local out = {}
  for _, s in pairs(dap().sessions()) do
    if not s.closed and M.group_of(s) == tag then
      out[#out + 1] = s
    end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end

-- Terminate each root (with its children) through the public API: focus it, then terminate.
local function terminate_roots(roots)
  local d = dap()
  local focused = d.session()
  local stopping = {}
  for _, s in ipairs(roots) do
    stopping[s] = true
    d.set_session(s)
    d.terminate({ hierarchy = true })
  end
  if focused and not focused.closed and not stopping[root_of(focused)] then
    d.set_session(focused)
  end
end

--- Shift-F5: stop the whole compound if it has stopAll, otherwise the focused session.
function M.terminate()
  local d = dap()
  local tag = M.group_of(d.session())
  local group = tag and state.groups[tag]
  if group and group.stopAll then
    terminate_roots(M.group_sessions(tag))
  else
    d.terminate()
  end
end

--- <leader>dT: stop the focused session's compound, or every session.
function M.terminate_group_or_all()
  local d = dap()
  local tag = M.group_of(d.session())
  if tag then
    terminate_roots(M.group_sessions(tag))
  else
    d.terminate({ all = true, hierarchy = true })
  end
end

--- <leader>dl: re-run the last compound (re-read from launch.json), else nvim-dap's run_last.
function M.run_last()
  local last = state.last
  if not last then
    dap().run_last()
    return
  end
  for _, c in ipairs(M.read_compounds()) do
    if c.compound == last.compound then
      last = c
      break
    end
  end
  dap().run(last, { new = true })
end

-- dap-ui shows the focused session, but caches the last `threads` response of any session and
-- only re-renders on DAP events: re-request threads, optionally jump to the frame (a scopes
-- request), then render. dap-ui's threads listener runs after this callback, hence schedule.
local function refresh_ui(s, jump)
  local d = dap()
  s:update_threads(function()
    vim.schedule(function()
      if s.closed or d.session() ~= s then
        return
      end
      if jump and s.current_frame then
        d.focus_frame()
      end
      local ok, dapui = pcall(require, "dapui")
      if ok then
        for _, el in ipairs({ "stacks", "scopes", "watches" }) do
          pcall(function() dapui.elements[el].render() end)
        end
      end
    end)
  end)
end

--- <leader>ds: pick the focused session (dap-ui follows the focused session).
function M.pick_session()
  local d = dap()
  local items = {}
  local function by_id(t)
    local list = vim.tbl_filter(function(s) return not s.closed end, vim.tbl_values(t or {}))
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
  end
  local function add(s, depth)
    items[#items + 1] = { session = s, depth = depth }
    for _, child in ipairs(by_id(s.children)) do
      add(child, depth + 1)
    end
  end
  for _, s in ipairs(by_id(d.sessions())) do
    add(s, 0)
  end
  if #items == 0 then
    notify("No debug sessions")
    return
  end
  local focused = d.session()
  vim.ui.select(items, {
    prompt = "Debug session: ",
    format_item = function(it)
      local s = it.session
      local tag = M.group_of(s)
      local group = tag and state.groups[tag]
      return ("%s%s%d: %s%s%s"):format(
        string.rep("  ", it.depth),
        s == focused and "* " or "",
        s.id,
        tostring(s.config.name),
        group and ("  [" .. group.name .. "]") or "",
        s.stopped_thread_id and "  (stopped)" or ""
      )
    end,
  }, function(it)
    if not it or it.session.closed then
      return
    end
    d.set_session(it.session)
    refresh_ui(it.session, true)
  end)
end

---------------------------------------------------------------------------------------------
-- Setup (idempotent)
---------------------------------------------------------------------------------------------
local did_setup = false

function M.setup()
  if did_setup then
    return
  end
  did_setup = true
  local d = dap()

  d.providers.configs["myconfig.compounds"] = function()
    return M.read_compounds()
  end
  local builtin = d.providers.configs["dap.launch.json"]
  if builtin then
    d.providers.configs["dap.launch.json"] = function(...)
      return present(builtin(...))
    end
  end

  -- dap-ui with concurrent sessions: keep it on the focused session when the focus moves because
  -- the focused session ended, or when another session's `threads` response (e.g. it stopped
  -- while a different one has focus) replaced dap-ui's cached threads.
  d.listeners.on_session["myconfig.compounds"] = function(old, new)
    if old and new and old ~= new and old.closed and not new.closed and new.stopped_thread_id then
      refresh_ui(new, false)
    end
  end
  d.listeners.after.threads["myconfig.compounds"] = function(session)
    local focused = d.session()
    if focused and session ~= focused and not focused.closed then
      refresh_ui(focused, false)
    end
  end

  d.adapters[M.type] = function(_cb, config)
    start(config) -- never calls _cb: the compound itself has no debug adapter
  end

  -- A plain configuration started after a compound becomes the new "last run".
  d.listeners.on_config["myconfig.compounds"] = function(config)
    if config.type ~= M.type and config[TAG] == nil then
      state.last = nil
    end
    return config
  end

  -- Keep the tag out of the launch/attach request: nvim-dap sends it from the initialize
  -- response callback, between the before.* and after.* listeners, with session.config.
  d.listeners.before.initialize["myconfig.compounds"] = function(session)
    local tag = session.config and session.config[TAG]
    if tag then
      state.hidden_tags[session] = tag
      session.config[TAG] = nil
    end
  end
  d.listeners.after.initialize["myconfig.compounds"] = function(session)
    local tag = state.hidden_tags[session]
    if tag then
      state.hidden_tags[session] = nil
      session.config[TAG] = tag
    end
  end
end

return M
