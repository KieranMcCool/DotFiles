-- Bootstrap lazy.nvim, then load every spec file under lua/myconfig/plugins/.
-- Add new plugin areas (dap, git, db, ai, ...) as new files in that directory.
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
  local out = vim.fn.system({
    "git", "clone", "--filter=blob:none", "--branch=stable",
    "https://github.com/folke/lazy.nvim.git", lazypath,
  })
  if vim.v.shell_error ~= 0 then
    vim.api.nvim_echo({ { "Failed to clone lazy.nvim:\n" .. out, "ErrorMsg" } }, true, {})
    return
  end
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
  spec = { { import = "myconfig.plugins" } },
  install = { colorscheme = { "catppuccin", "habamax" } },
  rocks = { enabled = false },
  checker = { enabled = false },
  change_detection = { notify = false },
})
