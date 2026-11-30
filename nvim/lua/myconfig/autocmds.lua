local group = vim.api.nvim_create_augroup("myconfig_autocmds", { clear = true })

-- Open nvim-tree on startup when nvim is started on a directory or with no file.
-- Skipped when there is no UI (headless/server-only instances), and the tree does
-- not take focus, so files sent with `nvim --server <sock> --remote <file>` land in
-- an editor window rather than the tree.
vim.api.nvim_create_autocmd("VimEnter", {
  group = group,
  callback = function(data)
    if #vim.api.nvim_list_uis() == 0 then
      return
    end
    -- Tool instances started by `dev-nvim --role X` (e.g. the SQL nvim) get no tree.
    local role = vim.env.DEV_NVIM_ROLE
    if role and role ~= "" and role ~= "editor" then
      return
    end

    local directory = vim.fn.isdirectory(data.file) == 1
    local no_name = data.file == "" and vim.bo[data.buf].buftype == ""
    if not (directory or no_name) then
      return
    end

    if directory then
      vim.cmd.cd(data.file)
    end
    require("nvim-tree.api").tree.open()
    vim.cmd.wincmd("p")
  end,
})
