-- .NET (#10): easy-dotnet.nvim (Roslyn LSP, launchSettings run/debug, attach, tests) with the dncdbg
-- engine, plus a launch.json `coreclr` adapter on the same dncdbg. Details: myconfig/dotnet.lua.
--
-- easy-dotnet is lazy on its own triggers (C# buffers, project/settings files, :Dotnet, <leader>n)
-- instead of being a dependency of nvim-dap: it must load for the LSP whenever a .cs buffer opens
-- anyway, it `require("dap")`s from its setup (loading nvim-dap and our debug core first), and as a
-- dap dependency it would start the .NET tooling on every F5 in Python/JS projects.
local dotnet = require("myconfig.dotnet")

return {
  {
    "mfussenegger/nvim-dap",
    -- <leader>nc (attach to a container, #11) lives here, not on easy-dotnet: it needs neither
    -- EasyDotnet nor a host dncdbg and works from any buffer. lazy.nvim extends the core keys.
    keys = { require("myconfig.dotnet_container").key },
    opts = {
      adapters = { coreclr = dotnet.coreclr_adapter },
      -- Only spec that provides `cs` (lazy.nvim would merge two lists by index).
      configurations = dotnet.dap_configurations,
    },
  },
  {
    "GustavEikaas/easy-dotnet.nvim",
    dependencies = { "nvim-lua/plenary.nvim", "nvim-telescope/telescope.nvim" },
    ft = { "cs", "razor" },
    cmd = "Dotnet",
    -- Before the buffer gets its filetype, so easy-dotnet's filetype rules (json5 appsettings /
    -- launchSettings, xml *.props) and csproj mappings apply to the first file opened.
    event = {
      "BufReadPre *.csproj", "BufReadPre *.fsproj", "BufReadPre *.sln", "BufReadPre *.slnx",
      "BufReadPre *.props", "BufReadPre launchSettings.json", "BufReadPre appsettings*.json",
    },
    keys = dotnet.keys,
    opts = dotnet.opts,
    config = function(_, opts)
      dotnet.setup(opts)
    end,
  },
}
