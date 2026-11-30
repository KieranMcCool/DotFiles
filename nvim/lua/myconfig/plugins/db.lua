-- Databases: vim-dadbod (+ ui drawer + completion) for the SQL scratch workspace.
-- Behaviour, keys and the connections file are in myconfig/sql.lua; files in bin/dev-sql.
local SQL_FTS = { "sql", "mysql", "plsql" }

return {
  {
    "tpope/vim-dadbod",
    cmd = "DB",
    ft = SQL_FTS,
    init = function()
      require("myconfig.sql").setup()
    end,
  },

  {
    "kristijanhusak/vim-dadbod-ui",
    dependencies = { "tpope/vim-dadbod" },
    cmd = { "DBUI", "DBUIToggle", "DBUIAddConnection", "DBUIFindBuffer" },
    -- Also with SQL buffers: it gives result buffers (*.dbout) their filetype + mappings.
    ft = SQL_FTS,
    init = function()
      vim.g.db_ui_use_nerd_fonts = 1
      vim.g.db_ui_execute_on_save = 0 -- scratch files autosave; run with <leader>qr
      -- Its ftplugin would otherwise map <Leader>S/W/E in every sql buffer (shadows <leader>S).
      vim.g.db_ui_disable_mappings_sql = 1
      -- Queries made from the drawer persist next to the scratch queries (and in the picker).
      vim.g.db_ui_tmp_query_location = vim.fs.joinpath(require("myconfig.sql").root(), "_dbui")
    end,
    config = function()
      require("myconfig.sql").load() -- publishes the connections as g:dbs
    end,
  },

  {
    "kristijanhusak/vim-dadbod-completion",
    dependencies = { "tpope/vim-dadbod", "hrsh7th/nvim-cmp" },
    ft = SQL_FTS,
    config = function()
      local cmp = require("cmp")
      cmp.setup.filetype(SQL_FTS, {
        sources = cmp.config.sources({
          { name = "vim-dadbod-completion" },
          { name = "nvim_lsp" },
          { name = "luasnip" },
        }),
      })
    end,
  },
}
