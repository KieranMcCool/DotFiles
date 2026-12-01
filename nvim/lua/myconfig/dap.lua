-- Debug core: nvim-dap + nvim-dap-ui + nvim-dap-virtual-text with VSCode-style keys.
-- Plugin specs live in myconfig/plugins/dap.lua; this module holds the keymaps, setup and
-- the extension API that the language tickets (adapters) plug into.
--
-- KEYMAPS (also visible with :Telescope keymaps, every map has a desc)
--   F5            start (config picker) / continue      <leader>dd  pick config, start a NEW session
--   Shift-F5      stop (terminate; whole compound if    <leader>dl  run last config (or compound)
--                 it has stopAll)                       <leader>dT  stop compound / all sessions
--                                                       <leader>ds  pick session (dap-ui follows it)
--   Ctrl-Shift-F5 restart                               <leader>dt / dR / dP  terminate / restart / pause
--   F6            pause                                 <leader>do / di / dO  step over / into / out
--   F9            toggle breakpoint                     <leader>dC  run to cursor
--   F10           step over                             <leader>db  toggle breakpoint
--   F11           step into                             <leader>dc  conditional breakpoint (prompts)
--   Shift-F11     step out                              <leader>dh  hit-count breakpoint (prompts)
--                                                       <leader>dp  log point, {expr} interpolated
--   <leader>du  toggle dap-ui panels                    <leader>dB  clear all breakpoints
--   <leader>dU  toggle dap-ui auto open/close           <leader>dq  breakpoints -> quickfix
--   <leader>dr  toggle REPL/console tray (layout 2)     <leader>de  evaluate word / selection (n, v)
--   <leader>dj / dk  stack frame down / up
--   python buffers: <leader>dn / dN debug nearest test / test class, <leader>df current file
--   (myconfig/dap_python.lua)
--   .NET: <leader>nd debug launch profile, <leader>na attach, <leader>nT debug test (myconfig/dotnet.lua),
--   <leader>nc attach to a container (myconfig/dotnet_container.lua; Shift-F5 detaches there)
-- F12 is deliberately unmapped (tmux nested toggle); go-to-definition is `gd`.
--
-- LAUNCH.JSON is the source of truth. nvim-dap reads ./.vscode/launch.json (relative to the
-- cwd, which is also ${workspaceFolder}) every time a session starts, so start nvim at the
-- project root. Supported: promptString/pickString inputs, ${env:X}, ${file},
-- ${command:pickProcess}/${command:pickFile}, `linux` sub-blocks, comments and trailing commas
-- (M.jsonc_decode), `presentation` hidden/order. NOT supported: `command` inputs,
-- preLaunchTask/postDebugTask (a warning is shown; build first, e.g. in a toggleterm).
--
-- COMPOUNDS (myconfig/dap_compounds.lua): launch.json `compounds` are listed in the picker as
-- "<name> (compound)" and start all their configurations as concurrent sessions (mixed types
-- need every adapter; nothing starts if one is missing). Inputs are prompted one at a time.
-- Shift-F5 stops the whole compound only with "stopAll": true; <leader>dT always does;
-- :DapTerminate and Ctrl-Shift-F5 act on the focused session. <leader>ds switches sessions.
--
-- TERMINALS / WSL2
--   * Modified F-keys arrive differently per terminal: tmux sends Shift-F5 as <F17>,
--     Ctrl-Shift-F5 as <F41>, Shift-F11 as <F23>; kitty-protocol terminals and tmux with
--     extended-keys send <S-F5>/<C-S-F5>/<S-F11>. Both forms are mapped.
--   * Windows Terminal (WSL2) binds F11 to fullscreen and Alt+Enter by default, GNOME Terminal
--     binds F10 (menu) and F11: unbind them in the terminal settings (Windows Terminal:
--     { "command": "unbound", "keys": "f11" } in "actions") or use <leader>do/<leader>di.
--   * WSL2 reports as linux, so launch.json `linux` blocks apply (same as VSCode Remote-WSL).
--     Debug adapters must be Linux builds installed inside WSL; keep projects on the Linux
--     filesystem (/mnt/c is slow and breaks some adapters' sockets).
--
--   * Chrome debugging is the exception: js-debug stays Linux but launches WINDOWS Chrome (#19, mirrored
--     networking recommended; see the WSL2 section of myconfig/dap_js.lua).
-- EXTENSION CONTRACT (language tickets)
--   Plain adapters: add a spec file that extends nvim-dap's opts (lazy.nvim merges opts of every
--   spec for the same plugin):
--     return { { "mfussenegger/nvim-dap", opts = {
--       adapters = { ["pwa-chrome"] = { type = "server", ... } },  -- table or function(cb, config, parent)
--       aliases  = { chrome = "pwa-chrome" },                     -- launch.json "type" -> adapter key
--       configurations = { typescript = { ... } },                -- extra non-launch.json configs per ft
--     } } }
--   Plugin-provided adapters (nvim-dap-python, easy-dotnet, ...): make the plugin a dependency of
--   nvim-dap so pressing F5 loads it; its config runs before ours and may `require("dap")`:
--     return {
--       { "mfussenegger/nvim-dap", dependencies = { "mfussenegger/nvim-dap-python" } },
--       { "mfussenegger/nvim-dap-python", lazy = true, config = function() require("dap-python").setup(...) end },
--     }
--   A plugin that `require("dap")`s from its own setup and has its own load triggers may instead
--   stay lazy on those (easy-dotnet: C# buffers / :Dotnet / <leader>n, see plugins/dotnet.lua).
--   .NET (#10): <leader>n... keys, launch.json "coreclr" runs on dncdbg (myconfig/dotnet.lua).
--   `detachOnStop = true` in a configuration makes stop (Shift-F5, <leader>dt, :DapTerminate, dap-ui)
--   detach instead of killing the debuggee (container attach sets it, myconfig/dotnet_container.lua).
--   JS/Chrome (#15): reference for a function adapter + enrich_config + opts-function spec:
--   myconfig/dap_js.lua + plugins/dap_js.lua (launch.json "chrome"/"node", dedicated Chrome profile).
--   require("myconfig.dap").register({ adapters =, aliases =, configurations = }) does the same at
--   runtime. Aliases resolve when a session starts (so order does not matter) and never replace an
--   adapter that already exists under the alias name. Extra configuration sources (e.g. launch.json
--   compounds) go in require("dap").providers.configs["myconfig.<name>"].
--   dap-ui layout indices are part of the contract: 1 = right sidebar, 2 = bottom REPL/console tray.
local M = {}

local function dap()
  return require("dap")
end

local function dapui()
  return require("dapui")
end

-- dap-ui builds its panels with plain :split/:vsplit, so 'splitbelow'/'splitright' (off here)
-- would reverse the element order. Pin them while it opens so layouts read top-to-bottom and
-- left-to-right as configured in plugins/dap.lua.
local function ui(method, ...)
  local sb, sr = vim.o.splitbelow, vim.o.splitright
  vim.o.splitbelow, vim.o.splitright = true, true
  local ok, err = pcall(require("dapui")[method], ...)
  vim.o.splitbelow, vim.o.splitright = sb, sr
  if not ok then
    error(err, 0)
  end
end

local function ui_auto()
  return vim.g.dap_ui_auto ~= false
end

-- vim.ui.input wrapper: nil (cancel) or "" does nothing, so a cancelled prompt never leaves a
-- plain breakpoint behind.
local function prompt(text, cb)
  vim.ui.input({ prompt = text }, function(input)
    if input and input ~= "" then
      cb(input)
    end
  end)
end

---------------------------------------------------------------------------------------------
-- Keymaps (lazy.nvim `keys` entries: pressing any of them loads nvim-dap)
---------------------------------------------------------------------------------------------
local function k(lhs, rhs, desc, mode)
  return { lhs, rhs, desc = "Debug: " .. desc, mode = mode or "n" }
end

local function continue() dap().continue() end
local function terminate() require("myconfig.dap_compounds").terminate() end
local function restart() dap().restart() end
local function pause() dap().pause() end
local function step_over() dap().step_over() end
local function step_into() dap().step_into() end
local function step_out() dap().step_out() end
local function toggle_bp() dap().toggle_breakpoint() end

M.keys = {
  -- VSCode F-keys (each modified key in both the terminal-native and the tmux form)
  k("<F5>", continue, "start / continue"),
  k("<S-F5>", terminate, "stop"),
  k("<F17>", terminate, "stop"),
  k("<C-S-F5>", restart, "restart"),
  k("<F41>", restart, "restart"),
  k("<F6>", pause, "pause"),
  k("<F9>", toggle_bp, "toggle breakpoint"),
  k("<F10>", step_over, "step over"),
  k("<F11>", step_into, "step into"),
  k("<S-F11>", step_out, "step out"),
  k("<F23>", step_out, "step out"),

  -- <leader>d...
  k("<leader>dd", function() dap().continue({ new = true }) end, "pick config and start"),
  k("<leader>dl", function() require("myconfig.dap_compounds").run_last() end, "run last"),
  k("<leader>dt", terminate, "terminate"),
  k("<leader>dT", function() require("myconfig.dap_compounds").terminate_group_or_all() end,
    "stop compound / all sessions"),
  k("<leader>ds", function() require("myconfig.dap_compounds").pick_session() end, "pick session"),
  k("<leader>dR", restart, "restart"),
  k("<leader>dP", pause, "pause"),
  k("<leader>do", step_over, "step over"),
  k("<leader>di", step_into, "step into"),
  k("<leader>dO", step_out, "step out"),
  k("<leader>dC", function() dap().run_to_cursor() end, "run to cursor"),
  k("<leader>db", toggle_bp, "toggle breakpoint"),
  k("<leader>dc", function()
    prompt("Condition: ", function(cond) dap().set_breakpoint(cond) end)
  end, "conditional breakpoint"),
  k("<leader>dh", function()
    prompt("Hit count: ", function(hits) dap().set_breakpoint(nil, hits) end)
  end, "hit-count breakpoint"),
  k("<leader>dp", function()
    prompt("Log message ({expr} interpolated): ", function(msg) dap().set_breakpoint(nil, nil, msg) end)
  end, "log point"),
  k("<leader>dB", function() dap().clear_breakpoints() end, "clear breakpoints"),
  k("<leader>dq", function() dap().list_breakpoints(true) end, "breakpoints to quickfix"),
  k("<leader>du", function() ui("toggle") end, "toggle UI"),
  k("<leader>dU", function()
    vim.g.dap_ui_auto = not ui_auto()
    vim.notify("dap-ui auto open/close " .. (vim.g.dap_ui_auto and "on" or "off"))
  end, "toggle UI auto open/close"),
  k("<leader>dr", function() ui("toggle", { layout = 2 }) end, "toggle REPL/console"),
  k("<leader>de", function() dapui().eval() end, "evaluate", { "n", "v" }),
  k("<leader>dj", function() dap().down() end, "frame down"),
  k("<leader>dk", function() dap().up() end, "frame up"),
}

---------------------------------------------------------------------------------------------
-- launch.json decoding: VSCode accepts JSONC (comments + trailing commas); nvim's decoder
-- rejects trailing commas. Strip both outside of strings, then decode.
---------------------------------------------------------------------------------------------
function M.jsonc_strip(str)
  local out, n, i = {}, #str, 1
  local in_str = false
  -- pass 1: comments
  while i <= n do
    local c = str:sub(i, i)
    if in_str then
      if c == "\\" then
        out[#out + 1] = str:sub(i, i + 1)
        i = i + 2
      else
        if c == '"' then
          in_str = false
        end
        out[#out + 1] = c
        i = i + 1
      end
    elseif c == '"' then
      in_str = true
      out[#out + 1] = c
      i = i + 1
    elseif c == "/" and str:sub(i + 1, i + 1) == "/" then
      local nl = str:find("\n", i + 2, true)
      i = nl or (n + 1) -- keep the newline itself
    elseif c == "/" and str:sub(i + 1, i + 1) == "*" then
      local close = str:find("*/", i + 2, true)
      out[#out + 1] = " "
      i = close and (close + 2) or (n + 1)
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
  str = table.concat(out)

  -- pass 2: trailing commas (a comma whose next non-blank character closes an array/object)
  out, n, i, in_str = {}, #str, 1, false
  while i <= n do
    local c = str:sub(i, i)
    if in_str then
      if c == "\\" then
        out[#out + 1] = str:sub(i, i + 1)
        i = i + 1
      elseif c == '"' then
        in_str = false
        out[#out + 1] = c
      else
        out[#out + 1] = c
      end
    elseif c == '"' then
      in_str = true
      out[#out + 1] = c
    elseif c == "," then
      local nxt = str:match("^%s*(.)", i + 1)
      if nxt ~= "]" and nxt ~= "}" then
        out[#out + 1] = c
      end
    else
      out[#out + 1] = c
    end
    i = i + 1
  end
  return table.concat(out)
end

function M.jsonc_decode(str, opts)
  return vim.json.decode(M.jsonc_strip(str), { luanil = opts and opts.luanil })
end

---------------------------------------------------------------------------------------------
-- Extension API
---------------------------------------------------------------------------------------------
---@param opts? { adapters?: table<string, any>, aliases?: table<string, string>, configurations?: table<string, table[]> }
function M.register(opts)
  opts = opts or {}
  local d = dap()
  for name, adapter in pairs(opts.adapters or {}) do
    d.adapters[name] = adapter
  end
  for alias, target in pairs(opts.aliases or {}) do
    if d.adapters[alias] == nil then
      d.adapters[alias] = function(cb, config, ...)
        local a = d.adapters[target]
        if type(a) == "function" then
          return a(cb, config, ...)
        elseif a == nil then
          vim.notify(("Debug adapter alias %s -> %s: %s is not registered"):format(alias, target, target),
            vim.log.levels.ERROR)
          return
        end
        cb(a)
      end
    end
  end
  for ft, configs in pairs(opts.configurations or {}) do
    local list = d.configurations[ft] or {}
    d.configurations[ft] = list
    local seen = {}
    for _, c in ipairs(list) do
      seen[c.name] = true
    end
    for _, c in ipairs(configs) do
      if not seen[c.name] then
        seen[c.name] = true
        list[#list + 1] = c
      end
    end
  end
end

---------------------------------------------------------------------------------------------
-- Setup (called from nvim-dap's lazy spec config with the merged opts)
---------------------------------------------------------------------------------------------
local function define_signs()
  vim.api.nvim_set_hl(0, "DapStoppedLine", { default = true, link = "Visual" })
  local signs = {
    DapBreakpoint = { text = "●", texthl = "DapBreakpoint" },
    DapBreakpointCondition = { text = "◆", texthl = "DapBreakpointCondition" },
    DapLogPoint = { text = "◇", texthl = "DapLogPoint" },
    DapBreakpointRejected = { text = "○", texthl = "DapBreakpointRejected" },
    DapStopped = { text = "→", texthl = "DapStopped", linehl = "DapStoppedLine", numhl = "" },
  }
  for name, def in pairs(signs) do
    vim.fn.sign_define(name, def)
  end
end

-- True if `node` or any of its descendants other than `except` is still alive.
local function alive_besides(node, except)
  for _, child in pairs(node.children or {}) do
    if child ~= except and (not child.closed or alive_besides(child, except)) then
      return true
    end
  end
  return false
end

-- Close the UI when the last session ends. Child sessions (js-debug) and other concurrent
-- sessions (compounds, <leader>dd) keep it open.
local function maybe_close_ui(session)
  if not ui_auto() then
    return
  end
  local root = session
  while root.parent do
    root = root.parent
  end
  for _, s in pairs(dap().sessions()) do
    if s ~= root and not s.closed then
      return
    end
  end
  if root ~= session and alive_besides(root, session) then
    return
  end
  dapui().close()
end

function M.setup(opts)
  local d = dap()
  define_signs()
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = vim.api.nvim_create_augroup("myconfig_dap", { clear = true }),
    callback = define_signs,
  })

  require("dap.ext.vscode").json_decode = M.jsonc_decode
  d.defaults.fallback.switchbuf = "usevisible,usetab,uselast"

  local warned = {}
  d.listeners.on_config["myconfig"] = function(config)
    for _, key in ipairs({ "preLaunchTask", "postDebugTask" }) do
      local id = tostring(config.name) .. "\0" .. key
      if config[key] ~= nil and not warned[id] then
        warned[id] = true
        vim.notify(("launch.json %s %q is ignored by nvim-dap (config %q); run it yourself first.")
          :format(key, tostring(config[key]), tostring(config.name)), vim.log.levels.WARN)
      end
    end
    return config
  end

  -- detachOnStop: no `terminate` request, and every disconnect keeps the debuggee running.
  d.listeners.after.initialize["myconfig-detach"] = function(session)
    if not (session.config and session.config.detachOnStop) then
      return
    end
    session.capabilities = session.capabilities or {}
    session.capabilities.supportsTerminateRequest = false
    local disconnect = session.disconnect
    session.disconnect = function(self, args, cb)
      args = vim.tbl_extend("force", args or {}, { terminateDebuggee = false })
      return disconnect(self, args, function(...)
        vim.notify("Detached (process keeps running)", vim.log.levels.INFO)
        if cb then
          cb(...)
        end
      end)
    end
  end

  local function open_ui()
    if ui_auto() then
      ui("open")
    end
  end
  d.listeners.before.attach["myconfig"] = open_ui
  d.listeners.before.launch["myconfig"] = open_ui
  d.listeners.before.event_terminated["myconfig"] = maybe_close_ui
  d.listeners.before.event_exited["myconfig"] = maybe_close_ui

  M.register(opts)
  require("myconfig.dap_compounds").setup()
end

return M
