-- JavaScript / Chrome debugging (#15): vscode-js-debug adapters, aliases and fallback configs
-- from myconfig/dap_js.lua. opts is a function so the module only loads together with nvim-dap,
-- and nothing touches the filesystem until a session starts.
return {
  {
    "mfussenegger/nvim-dap",
    opts = function(_, opts)
      local js = require("myconfig.dap_js")
      opts.adapters = opts.adapters or {}
      opts.aliases = opts.aliases or {}
      opts.configurations = opts.configurations or {}
      opts.adapters["pwa-chrome"] = js.adapter("pwa-chrome")
      opts.adapters["pwa-node"] = js.adapter("pwa-node")
      opts.aliases.chrome = opts.aliases.chrome or "pwa-chrome"
      opts.aliases.node = opts.aliases.node or "pwa-node"
      for ft, list in pairs(js.configurations()) do
        local existing = opts.configurations[ft] or {}
        opts.configurations[ft] = existing
        vim.list_extend(existing, list)
      end
    end,
  },
}
