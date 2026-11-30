-- Debugging: nvim-dap + dap-ui + virtual text. Keymaps, setup and the adapter extension
-- contract live in myconfig/dap.lua. Language adapters are added by separate spec files that
-- extend nvim-dap's opts (see the header of myconfig/dap.lua).
return {
  {
    "mfussenegger/nvim-dap",
    lazy = true,
    keys = require("myconfig.dap").keys,
    cmd = {
      "DapContinue", "DapNew", "DapToggleBreakpoint", "DapToggleRepl", "DapTerminate",
      "DapShowLog", "DapEval", "DapClearBreakpoints",
    },
    dependencies = { "rcarriga/nvim-dap-ui", "theHamsta/nvim-dap-virtual-text" },
    opts = { adapters = {}, aliases = {}, configurations = {} },
    config = function(_, opts)
      require("myconfig.dap").setup(opts)
    end,
  },

  {
    "rcarriga/nvim-dap-ui",
    lazy = true,
    dependencies = { "nvim-neotest/nvim-nio" },
    opts = {
      -- Layout indices are used by myconfig/dap.lua (<leader>dr toggles layout 2).
      -- Right-hand side so it never fights nvim-tree on the left.
      layouts = {
        {
          position = "right",
          size = 50,
          elements = {
            { id = "scopes", size = 0.40 },
            { id = "watches", size = 0.20 },
            { id = "stacks", size = 0.25 },
            { id = "breakpoints", size = 0.15 },
          },
        },
        {
          position = "bottom",
          size = 12,
          elements = {
            { id = "repl", size = 0.5 },
            { id = "console", size = 0.5 },
          },
        },
      },
      floating = { border = "rounded" },
    },
  },

  {
    "theHamsta/nvim-dap-virtual-text",
    lazy = true,
    opts = { commented = false, virt_text_pos = "eol" },
  },

  { "nvim-neotest/nvim-nio", lazy = true },
}
