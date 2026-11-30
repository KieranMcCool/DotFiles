-- Git popup (<leader>G, mirrors tmux prefix+G) and the nvim side of lazygit's hand-offs.
--
--   require("myconfig.git").lazygit()        lazygit (bin/dev-lazygit) in the current buffer's repo
--   require("myconfig.git").diff(root, path)  diffview of PATH in repo ROOT (lazygit's V key calls
--                                             this in the session's main nvim through dev-nvim)
--   require("myconfig.git").edit(line, files) open FILES (absolute; the last at LINE, 0 = none)
--                                             outside any diffview tab (lazygit's e key)
--   require("myconfig.git").handoff(args)    called by bin/dev-lazygit over $NVIM when lazygit runs
--                                             in this nvim's float (outside tmux)
--
-- Inside tmux lazygit runs in a tmux popup and V / e go to the session's main nvim (dev-nvim).
-- Outside tmux it runs in a float of this nvim, and V / e close the float and act here.
local M = {}

local float -- handle of the lazygit float (myconfig.popups), outside tmux only

--- lazygit in a popup, in the repo of the current file (else of nvim's cwd).
function M.lazygit()
  local cwd = vim.fs.root(0, ".git") or vim.fn.getcwd()
  float = require("myconfig.popups").open({ "dev-lazygit" }, { title = "git", cwd = cwd })
end

--- Open a diffview for PATH (file or directory, relative to ROOT) in the git repo at ROOT.
--- ROOT is explicit because nvim's cwd may be another repo (nested repos, other projects).
function M.diff(root, path)
  local args = { "-C" .. root }
  -- diffview lists ALL untracked files whatever the path filter: hide them unless PATH
  -- itself is (or contains) an untracked file.
  local res = vim.system({ "git", "-C", root, "ls-files", "--others", "--exclude-standard", "--", path }, { text = true }):wait()
  if res.code == 0 and vim.trim(res.stdout or "") == "" then
    args[#args + 1] = "--untracked-files=no"
  end
  vim.list_extend(args, { "--", path })
  require("diffview").open(args)
end

local function is_diffview_tab(tab)
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w)):find("^diffview://") then
      return true
    end
  end
  return false
end

-- A normal file window (not a tree, terminal, help or floating window) outside diffview tabs:
-- the current tab if possible, else the first other tab, else a new tab.
local function goto_normal_win()
  local function ok(w)
    return vim.api.nvim_win_get_config(w).relative == "" and vim.bo[vim.api.nvim_win_get_buf(w)].buftype == ""
  end
  local current = vim.api.nvim_get_current_tabpage()
  local tabs = { current }
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    if tab ~= current then
      tabs[#tabs + 1] = tab
    end
  end
  for _, tab in ipairs(tabs) do
    if not is_diffview_tab(tab) then
      local cur = vim.api.nvim_tabpage_get_win(tab)
      local wins = vim.api.nvim_tabpage_list_wins(tab)
      table.insert(wins, 1, cur)
      for _, w in ipairs(wins) do
        if ok(w) then
          vim.api.nvim_set_current_win(w)
          return
        end
      end
    end
  end
  vim.cmd.tabnew()
end

function M.edit(line, files)
  goto_normal_win()
  for _, f in ipairs(files) do
    vim.cmd.edit(vim.fn.fnameescape(f))
  end
  if line > 0 then
    pcall(vim.api.nvim_win_set_cursor, 0, { line, 0 })
    vim.cmd("normal! zz")
  end
end

--- Entry point for bin/dev-lazygit (lazygit running in this nvim's float). ARGS:
---   { "edit", line, file... }   { "diff", root, path }   { "copy", base64 text }
--- Returns "" at once (the caller is lazygit, waiting); the work runs scheduled, after the
--- float is closed for edit/diff.
function M.handoff(args)
  local action = args[1]
  if action == "copy" then
    vim.fn.setreg("+", vim.base64.decode(args[2]))
    return ""
  end
  if action ~= "edit" and action ~= "diff" then
    return "unknown hand-off action: " .. tostring(action)
  end
  vim.schedule(function()
    if float then
      float.close()
      float = nil
    end
    vim.cmd.stopinsert()
    local ok, err = pcall(function()
      if action == "edit" then
        M.edit(tonumber(args[2]) or 0, vim.list_slice(args, 3))
      else
        M.diff(args[2], args[3])
      end
    end)
    if not ok then
      vim.notify(("git %s hand-off failed: %s"):format(action, err), vim.log.levels.ERROR, { title = "git" })
    end
  end)
  return ""
end

return M
