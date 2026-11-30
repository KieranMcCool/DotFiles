-- Parsers installed by the nvim-treesitter spec (plugins/treesitter.lua).
-- Kept in its own module so scripts can install/wait on the same list, e.g.
--   nvim --headless -c "lua require('nvim-treesitter').install(require('myconfig.treesitter').langs):wait(600000)" +qa
return {
  langs = {
    "lua", "c_sharp", "typescript", "tsx", "javascript", "html", "sql", "python",
    "json", "yaml", "bash", "markdown", "markdown_inline", "vim", "vimdoc", "query",
    -- easy-dotnet filetypes (#10): *.props/*.csproj xml, appsettings/launchSettings json5, razor
    "xml", "json5", "razor",
  },
}
