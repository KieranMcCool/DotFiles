-- Python debugging (#12): nvim-dap-python, set up by myconfig/dap_python.lua (interpreters,
-- configs, attach helper, test keys). It is a dependency of nvim-dap, so any debug key loads it.
return {
  {
    "mfussenegger/nvim-dap",
    dependencies = { "mfussenegger/nvim-dap-python" },
    -- ft = "python" keys: buffer-local in python buffers (list-extends the core keys)
    keys = require("myconfig.dap_python").keys,
  },
  {
    "mfussenegger/nvim-dap-python",
    lazy = true,
    config = function()
      require("myconfig.dap_python").setup()
    end,
  },
}
