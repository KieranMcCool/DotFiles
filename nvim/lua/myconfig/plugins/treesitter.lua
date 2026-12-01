-- nvim-treesitter `main` branch (the frozen `master` branch does not support
-- nvim 0.12). Building parsers needs the tree-sitter CLI (>= 0.25) and a C compiler.
return {
  {
    "nvim-treesitter/nvim-treesitter",
    branch = "main",
    lazy = false,
    build = ":TSUpdate",
    config = function()
      local langs = require("myconfig.treesitter").langs
      -- Async; a no-op for parsers that are already installed. Skipped under
      -- `nvim --cmd "let g:myconfig_bootstrap = 1"` (bin/dotfiles-deps): myconfig.bootstrap
      -- installs synchronously, and two installs racing on one parser both fail.
      if not vim.g.myconfig_bootstrap then
        require("nvim-treesitter").install(langs)
      end

      -- Highlighting for any filetype that has a parser. Treesitter indentexpr is
      -- deliberately not enabled (vim's indent is kept).
      vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("myconfig_treesitter", { clear = true }),
        callback = function(ev)
          pcall(vim.treesitter.start, ev.buf)
        end,
      })
    end,
  },
}
