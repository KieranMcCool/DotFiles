-- LSP configuration using the nvim 0.11+ API. Server definitions come from
-- nvim-lspconfig's lsp/<name>.lua files; binaries are installed by mason.
local M = {}

-- Mason-installed and enabled at startup. C#: Roslyn via easy-dotnet (plugins/dotnet.lua,
-- client `easy_dotnet`; the maps below apply to it too). SQL: no LSP; schema-aware completion
-- comes from vim-dadbod-completion (plugins/db.lua). sqlls was dropped: a fresh mason install
-- of sql-language-server 1.7.1 (latest) crashes, and its default lint rules flood T-SQL.
M.servers = { "ts_ls", "html", "lua_ls", "pyright" }

function M.setup()
  vim.lsp.config("*", {
    capabilities = require("cmp_nvim_lsp").default_capabilities(),
  })

  vim.lsp.config("lua_ls", {
    settings = {
      Lua = {
        runtime = { version = "LuaJIT" },
        workspace = {
          checkThirdParty = false,
          library = { vim.env.VIMRUNTIME },
        },
      },
    },
  })

  vim.lsp.enable(M.servers)

  vim.diagnostic.config({
    virtual_text = true,
    severity_sort = true,
    float = { border = "rounded" },
  })

  -- Buffer-local maps on attach. nvim's defaults already cover K (hover),
  -- grr (references), gri (implementation), gra (code action), grn (rename),
  -- [d / ]d (diagnostics) and <C-s> (signature help in insert mode).
  vim.api.nvim_create_autocmd("LspAttach", {
    group = vim.api.nvim_create_augroup("myconfig_lsp_attach", { clear = true }),
    callback = function(ev)
      local function map(lhs, rhs, desc)
        vim.keymap.set("n", lhs, rhs, { buffer = ev.buf, silent = true, desc = desc })
      end
      map("gd", vim.lsp.buf.definition, "LSP: go to definition")
      map("gD", vim.lsp.buf.declaration, "LSP: go to declaration")
      map("<leader>ca", vim.lsp.buf.code_action, "LSP: code action")
      map("<leader>rn", vim.lsp.buf.rename, "LSP: rename")
      map("<leader>lf", function() vim.lsp.buf.format({ async = true }) end, "LSP: format buffer")
    end,
  })
end

return M
