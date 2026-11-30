return {
  {
    "nvim-tree/nvim-tree.lua",
    dependencies = { "nvim-tree/nvim-web-devicons" },
    lazy = false,
    -- lazy.nvim passes these opts to the plugin's setup exactly once.
    opts = {
      sort = {
        sorter = "case_sensitive",
      },
      view = {
        width = 30,
      },
      renderer = {
        group_empty = true,
      },
      filters = {
        dotfiles = true,
      },
      disable_netrw = true,
      hijack_netrw = true,
      actions = {
        open_file = {
          quit_on_open = false,
        },
      },
    },
  },

  {
    "nvim-telescope/telescope.nvim",
    dependencies = { "nvim-lua/plenary.nvim", "nvim-telescope/telescope-ui-select.nvim" },
    cmd = "Telescope",
    -- vim.ui.select (debug config picker, launch.json pickString inputs, LSP code actions)
    -- uses a telescope dropdown. Telescope stays lazy: the first vim.ui.select call loads it
    -- (which replaces vim.ui.select) and is re-dispatched to the telescope version.
    init = function()
      local select = vim.ui.select
      vim.ui.select = function(...)
        vim.ui.select = select
        require("lazy").load({ plugins = { "telescope.nvim" } })
        return vim.ui.select(...)
      end
    end,
    opts = function()
      return { extensions = { ["ui-select"] = { require("telescope.themes").get_dropdown() } } }
    end,
    config = function(_, opts)
      require("telescope").setup(opts)
      require("telescope").load_extension("ui-select")
    end,
  },

  {
    "akinsho/toggleterm.nvim",
    opts = {
      size = 20,
      -- No open_mapping: toggleterm's default <C-\> would swallow the <C-\><C-n>
      -- prefix that `nvim --server <sock> --remote-send '<C-\><C-n>...'` (tmux
      -- popups / session launcher) relies on. Toggle with <C-t> (keymaps.lua).
      hide_numbers = true,
      shade_terminals = true,
      shading_factor = 2,
      start_in_insert = true,
      insert_mappings = true,
      persist_size = true,
      direction = "horizontal",
      close_on_exit = true,
      shell = vim.o.shell, -- whatever $SHELL is; no hard-coded path (WSL2/Alpine)
      float_opts = {
        border = "curved",
        winblend = 0,
        highlights = {
          border = "Normal",
          background = "Normal",
        },
      },
    },
  },
}
