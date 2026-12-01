-- LSP via the nvim 0.11+ API (vim.lsp.config / vim.lsp.enable).
-- nvim-lspconfig is used as data only: it puts lsp/<server>.lua configs on the
-- runtimepath. Never call the legacy lspconfig framework. Servers: lua/myconfig/lsp.lua.
return {
  { "mason-org/mason.nvim", opts = {} },

  {
    "mason-org/mason-lspconfig.nvim",
    dependencies = { "mason-org/mason.nvim" },
    -- A function so the PATH check in mason_servers() runs after mason.nvim added its bin dir.
    opts = function()
      return {
        ensure_installed = require("myconfig.lsp").mason_servers(),
        -- Servers are enabled explicitly in myconfig.lsp (single source of truth).
        automatic_enable = false,
      }
    end,
  },

  {
    "neovim/nvim-lspconfig",
    lazy = false,
    dependencies = { "mason-org/mason-lspconfig.nvim", "hrsh7th/cmp-nvim-lsp" },
    config = function()
      require("myconfig.lsp").setup()
    end,
  },

  {
    "hrsh7th/nvim-cmp",
    event = "InsertEnter",
    dependencies = {
      "hrsh7th/cmp-nvim-lsp",
      "L3MON4D3/LuaSnip",
      "saadparwaiz1/cmp_luasnip",
    },
    config = function()
      local cmp = require("cmp")
      cmp.setup({
        snippet = {
          expand = function(args)
            require("luasnip").lsp_expand(args.body)
          end,
        },
        mapping = cmp.mapping.preset.insert({
          ["<Tab>"] = cmp.mapping.confirm({ select = true }),
        }),
        sources = cmp.config.sources({
          { name = "nvim_lsp" },
          { name = "luasnip" },
        }),
      })
    end,
  },

  { "hrsh7th/cmp-nvim-lsp", lazy = true },
  { "L3MON4D3/LuaSnip", lazy = true },
  { "saadparwaiz1/cmp_luasnip", lazy = true },
}
