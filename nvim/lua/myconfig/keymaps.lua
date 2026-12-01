-- Global keymaps. LSP maps are buffer-local (see myconfig.lsp).
-- Reserved, do not map here: F12 (tmux nested toggle), <C-h>/<C-j>/<C-k>/<C-l>
-- (vim-tmux-navigator, plugins/navigator.lua) and <C-\> (remote-send prefix).
-- Git diff keys (<leader>gd/gq/gh/gH, diffview) are defined in plugins/git.lua.
-- Debugger keys (F5, F6, F9-F11 and their Shift/Ctrl forms, <leader>d...) are defined in
-- myconfig/dap.lua.
-- .NET keys (<leader>n...) are defined in myconfig/dotnet.lua (<leader>nc: myconfig/dotnet_container.lua).
-- Agent bridge keys (<leader>a...: as/ab/af/aa/ad) are defined in plugins/claude.lua; as/ab
-- route to Codex via myconfig/agent_paste.lua.
-- Python test/file debug keys (<leader>dn/dN/df, python buffers) are in myconfig/dap_python.lua,
-- SQL buffer keys (<leader>qr/qp/qc) in myconfig/sql.lua, LSP keys in myconfig/lsp.lua.
-- Help: <leader>? opens docs/cheatsheet.md (every custom key, tmux + nvim; keep it in sync,
-- docs/check-cheatsheet diffs it against the sources); <leader>fk searches every mapped key.
local map = vim.keymap.set

local function opts(desc)
  return { noremap = true, silent = true, desc = desc }
end

-- Always open nvim-tree and focus it
local function open_nvim_tree()
  local api = require("nvim-tree.api")
  if not api.tree.is_visible() then
    api.tree.open()
  end
  api.tree.focus()
end

local function close_nvim_tree()
  local api = require("nvim-tree.api")
  if api.tree.is_visible() then
    api.tree.close()
  end
end

-- File tree
map("n", "<C-b>", open_nvim_tree, opts("Tree: open and focus"))
map("n", "<leader>bc", close_nvim_tree, opts("Tree: close"))
map("n", "<C-q>", close_nvim_tree, opts("Tree: close"))

-- Telescope
map("n", "<C-p>", "<cmd>Telescope find_files<CR>", opts("Find files"))
map("n", "<C-S-p>", "<cmd>Telescope commands<CR>", opts("Commands"))
map("n", "<leader>ff", "<cmd>Telescope find_files<CR>", opts("Find files"))
map("n", "<leader>fg", "<cmd>Telescope live_grep<CR>", opts("Live grep"))
map("n", "<leader>fb", "<cmd>Telescope buffers<CR>", opts("Buffers"))
map("n", "<leader>fh", "<cmd>Telescope help_tags<CR>", opts("Help tags"))
map("n", "<leader>fk", "<cmd>Telescope keymaps<CR>", opts("Find keymaps"))

-- Help: the workflow cheatsheet (docs/cheatsheet.md of this repo, found through the resolved
-- ~/.config/nvim symlink) in a read-only tab; :q closes it.
map("n", "<leader>?", function()
  local root = vim.fs.dirname(vim.fn.resolve(vim.fn.stdpath("config")))
  local file = vim.fs.joinpath(root, "docs", "cheatsheet.md")
  if vim.uv.fs_stat(file) then
    vim.cmd("tab sview " .. vim.fn.fnameescape(file))
  else
    vim.notify("cheatsheet not found: " .. file, vim.log.levels.WARN)
  end
end, opts("Help: workflow cheatsheet"))

-- Buffers
map("n", "<Tab>", "<cmd>bnext<CR>", opts("Next buffer"))
map("n", "<S-Tab>", "<cmd>bprevious<CR>", opts("Previous buffer"))
map("n", "<leader>bd", "<cmd>bdelete<CR>", opts("Delete buffer"))

-- Terminal (toggleterm). Don't map <C-\>: it must stay free so
-- `--remote-send '<C-\><C-n>...'` reliably reaches normal mode.
map("n", "<C-t>", "<cmd>ToggleTerm<CR>", opts("Toggle terminal"))
map("t", "<C-t>", "<cmd>ToggleTerm<CR>", opts("Toggle terminal"))
map("t", "<Esc>", "<C-\\><C-n>", opts("Terminal: normal mode"))
map("n", "<leader>tf", "<cmd>ToggleTerm direction=float<CR>", opts("Floating terminal"))
map("n", "<leader>th", "<cmd>ToggleTerm direction=horizontal<CR>", opts("Horizontal terminal"))
map("n", "<leader>tv", "<cmd>ToggleTerm direction=vertical<CR>", opts("Vertical terminal"))
map("n", "<leader>ts", "<cmd>split | terminal<CR>", opts("Terminal in split"))

-- Popups mirroring tmux prefix+D/C/G/S (myconfig.popups: tmux popup inside tmux, float outside)
map("n", "<leader>D", function()
  require("myconfig.popups").open({ "dev-lazydocker" }, { title = "containers", env = { "DEV_CONTAINER_ENGINE" } })
end, opts("Containers (lazydocker)"))
map("n", "<leader>C", function()
  require("myconfig.popups").open({ "dev-compose" }, {
    title = "compose",
    env = { "DEV_CONTAINER_ENGINE", "DEV_COMPOSE_CMD", "COMPOSE_FILE", "COMPOSE_PROFILES" },
  })
end, opts("Compose services menu"))
map("n", "<leader>G", function()
  require("myconfig.git").lazygit()
end, opts("Git (lazygit)"))

-- SQL scratch workspace (myconfig.sql; mirrors tmux prefix+S). SQL buffers add
-- <leader>qr (run buffer / selection), <leader>qp (run paragraph), <leader>qc (connection).
map("n", "<leader>S", function()
  require("myconfig.sql").new_query()
end, opts("SQL: new scratch query"))
map("n", "<leader>qf", function()
  require("myconfig.sql").find()
end, opts("SQL: find scratch queries"))
map("n", "<leader>qg", function()
  require("myconfig.sql").grep()
end, opts("SQL: grep scratch queries"))
map("n", "<leader>qu", "<cmd>DBUIToggle<CR>", opts("SQL: toggle DB drawer"))
