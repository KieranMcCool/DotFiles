-- Leader must be set before lazy.nvim loads and before any mapping is defined.
vim.g.mapleader = " "
vim.g.maplocalleader = " "

-- nvim-tree replaces netrw; disable it before any plugin loads.
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1

-- No remote plugins use these providers (copilot.vim runs node itself), so turn
-- them off rather than leave :checkhealth warnings about missing host packages.
vim.g.loaded_perl_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_python3_provider = 0
vim.g.loaded_node_provider = 0

require("myconfig.settings")
require("myconfig.clipboard")
require("myconfig.lazy")
require("myconfig.session").setup()
require("myconfig.keymaps")
require("myconfig.autocmds")
