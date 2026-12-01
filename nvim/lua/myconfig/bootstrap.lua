-- Headless, blocking install of everything nvim downloads/builds on first use, so a fresh machine
-- or image is complete before the first interactive start. Run by `bin/dotfiles-deps user`:
--   nvim --headless --cmd "let g:myconfig_bootstrap = 1" "+Lazy! restore" +qa
--   nvim --headless --cmd "let g:myconfig_bootstrap = 1" \
--     -c "lua require('myconfig.bootstrap').run({ 'js-debug-adapter' })"
-- g:myconfig_bootstrap stops plugins/treesitter.lua's own async startup install, which would race
-- this one on the same parsers.
-- Exits nvim itself: 0 when everything is installed, 1 otherwise (errors printed to stderr).
-- Parsers: myconfig.treesitter.langs; Mason: the packages of myconfig.lsp.mason_servers() (+ extras).
local M = {}

local TIMEOUT = 20 * 60 * 1000

local function err(msg)
  io.stderr:write("bootstrap: " .. msg .. "\n")
end

local function info(msg)
  io.stdout:write("bootstrap: " .. msg .. "\n")
end

---@return boolean
function M.treesitter()
  local langs = require("myconfig.treesitter").langs
  info("treesitter: installing " .. #langs .. " parsers")
  local ts = require("nvim-treesitter")
  local ok, res = ts.install(langs):pwait(TIMEOUT)
  if not ok then
    err("treesitter: install failed (" .. tostring(res) .. ")")
  end
  -- The task's result doesn't reflect every failed build: check what is actually installed.
  local installed = {}
  for _, lang in ipairs(ts.get_installed()) do
    installed[lang] = true
  end
  local missing = vim.tbl_filter(function(lang)
    return not installed[lang]
  end, langs)
  if #missing > 0 then
    err("treesitter: not installed: " .. table.concat(missing, ", ")
      .. " (needs the tree-sitter CLI >= 0.25 and a C compiler)")
    return false
  end
  info("treesitter: " .. #langs .. " parsers installed")
  return true
end

---@param extra? string[] extra Mason package names
---@return boolean
function M.mason(extra)
  local registry = require("mason-registry")
  registry.refresh() -- blocking without a callback
  local map = require("mason-lspconfig").get_mappings().lspconfig_to_package
  local names = {}
  for _, server in ipairs(require("myconfig.lsp").mason_servers()) do
    if map[server] then
      table.insert(names, map[server])
    else
      err("mason: no package for server " .. server)
    end
  end
  vim.list_extend(names, extra or {})

  local pkgs, failed, reasons = {}, {}, {}
  for _, name in ipairs(names) do
    local ok, pkg = pcall(registry.get_package, name)
    if not ok then
      table.insert(failed, name .. " (unknown package)")
    else
      table.insert(pkgs, pkg)
      -- mason-lspconfig's ensure_installed may already be installing it at startup.
      if not pkg:is_installed() and not pkg:is_installing() then
        info("mason: installing " .. name)
        pkg:install({}, function(success, result)
          if not success then
            reasons[name] = tostring(result)
          end
        end)
      end
    end
  end

  vim.wait(TIMEOUT, function()
    for _, pkg in ipairs(pkgs) do
      if pkg:is_installing() then
        return false
      end
    end
    return true
  end, 500)

  for _, pkg in ipairs(pkgs) do
    if not pkg:is_installed() then
      table.insert(failed, pkg.name .. (reasons[pkg.name] and (": " .. reasons[pkg.name]) or ""))
    end
  end
  if #failed > 0 then
    err("mason: not installed: " .. table.concat(failed, "; ") .. " (see :MasonLog)")
    return false
  end
  info("mason: " .. #pkgs .. " packages installed")
  return true
end

---@param mason_extra? string[]
function M.run(mason_extra)
  local ok_ts = M.treesitter()
  local ok_mason = M.mason(mason_extra)
  vim.cmd((ok_ts and ok_mason) and "qa!" or "cquit 1")
end

return M
