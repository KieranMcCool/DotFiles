-- vim-tmux-navigator: C-h/j/k/l move between nvim splits and, at the edge, on into the
-- neighbouring tmux pane (tmux/tmux.conf has the matching root bindings). Outside tmux
-- it just moves between splits. Default mappings are off so it never takes <C-\>
-- (reserved for `--remote-send '<C-\><C-n>...'`).
return {
  {
    "christoomey/vim-tmux-navigator",
    init = function()
      vim.g.tmux_navigator_no_mappings = 1
    end,
    cmd = { "TmuxNavigateLeft", "TmuxNavigateDown", "TmuxNavigateUp", "TmuxNavigateRight" },
    keys = {
      { "<C-h>", "<cmd>TmuxNavigateLeft<cr>", desc = "Window/pane left" },
      { "<C-j>", "<cmd>TmuxNavigateDown<cr>", desc = "Window/pane down" },
      { "<C-k>", "<cmd>TmuxNavigateUp<cr>", desc = "Window/pane up" },
      { "<C-l>", "<cmd>TmuxNavigateRight<cr>", desc = "Window/pane right" },
    },
  },
}
