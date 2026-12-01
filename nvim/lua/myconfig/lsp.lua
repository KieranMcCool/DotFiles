-- LSP configuration using the nvim 0.11+ API. Server definitions come from
-- nvim-lspconfig's lsp/<name>.lua files; binaries are installed by mason.
local M = {}

-- Mason-installed and enabled at startup. C#: Roslyn via easy-dotnet (plugins/dotnet.lua,
-- client `easy_dotnet`; the maps below apply to it too). SQL: no LSP; schema-aware completion
-- comes from vim-dadbod-completion (plugins/db.lua). sqlls was dropped: a fresh mason install
-- of sql-language-server 1.7.1 (latest) crashes, and its default lint rules flood T-SQL.
M.servers = { "ts_ls", "html", "lua_ls", "pyright" }

-- Each server's executable. A server the system already provides (outside Mason) is not
-- installed by Mason: e.g. Alpine's `apk add lua-language-server`, as Mason's build is glibc-only.
M.cmds = {
  ts_ls = "typescript-language-server",
  html = "vscode-html-language-server",
  lua_ls = "lua-language-server",
  pyright = "pyright-langserver",
}

-- The servers Mason should install (mason-lspconfig ensure_installed, myconfig.bootstrap).
function M.mason_servers()
  return vim.tbl_filter(function(server)
    local path = M.cmds[server] and vim.fn.exepath(M.cmds[server]) or ""
    return path == "" or path:find("/mason/", 1, true) ~= nil
  end, M.servers)
end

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
