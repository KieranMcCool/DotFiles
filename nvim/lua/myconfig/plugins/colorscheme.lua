-- catppuccin: tmux, lazygit and delta all ship catppuccin themes, so the whole
-- workspace can match.
return {
  {
    "catppuccin/nvim",
    name = "catppuccin",
    lazy = false,
    priority = 1000,
    config = function()
      require("catppuccin").setup({
        flavour = "mocha",
        -- auto_integrations is off: on nvim 0.12 its detection calls vim.pack.get(),
        -- which creates site/pack/core and makes :checkhealth lazy/vim.pack warn.
        -- Treesitter and LSP highlight groups are always themed.
        auto_integrations = false,
        integrations = {
          cmp = true,
          dap = true,
          dap_ui = true,
          diffview = true,
          mason = true,
          nvimtree = true,
          telescope = { enabled = true },
        },
      })
      vim.cmd.colorscheme("catppuccin")
    end,
  },
}
