-- Git: diffview.nvim (side-by-side diffs and file history). lazygit itself runs in a popup
-- (<leader>G / tmux prefix+G, see myconfig.git and bin/dev-lazygit); its `V` key on a file
-- opens that file's diff here via require("myconfig.git").diff().
--
--   <leader>gd  repo-wide diff of the working tree (DiffviewOpen)
--   <leader>gq  close the diff view (also `q` inside it)
--   <leader>gh  history of the current file      <leader>gH  history of the repo
return {
  {
    -- Maintained fork of sindrets/diffview.nvim (no commits since mid-2024): same `diffview`
    -- module, :Diffview* commands and options, plus fixes. On nvim 0.12 both still log one
    -- vim.deprecated warning (vim.validate{...}, removed only in nvim 1.0); harmless.
    "dlyongemallo/diffview-plus.nvim",
    cmd = {
      "DiffviewOpen",
      "DiffviewToggle",
      "DiffviewClose",
      "DiffviewFileHistory",
      "DiffviewToggleFiles",
      "DiffviewFocusFiles",
      "DiffviewRefresh",
    },
    keys = {
      { "<leader>gd", "<cmd>DiffviewOpen<CR>", desc = "Git: diff working tree (diffview)" },
      { "<leader>gq", "<cmd>DiffviewClose<CR>", desc = "Git: close diff view" },
      { "<leader>gh", "<cmd>DiffviewFileHistory %<CR>", desc = "Git: file history" },
      { "<leader>gH", "<cmd>DiffviewFileHistory<CR>", desc = "Git: repo history" },
    },
    opts = {
      enhanced_diff_hl = true,
      -- Added to diffview's default keymaps (not replacing them): q closes the view.
      keymaps = {
        view = { { "n", "q", "<cmd>DiffviewClose<CR>", { desc = "Close the diff view" } } },
        file_panel = { { "n", "q", "<cmd>DiffviewClose<CR>", { desc = "Close the diff view" } } },
        file_history_panel = { { "n", "q", "<cmd>DiffviewClose<CR>", { desc = "Close the diff view" } } },
      },
    },
  },
}
