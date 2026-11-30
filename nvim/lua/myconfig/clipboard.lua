-- Clipboard: every yank/delete goes to the system clipboard ("unnamedplus").
--
-- Which provider is used:
--   * Local Linux desktop with a native tool (wl-copy on Wayland, xclip/xsel on X11):
--     nvim's built-in provider is left alone, so `p` can also paste text copied in
--     other applications.
--   * Over SSH, on WSL2, with no native tool, or when NVIM_CLIPBOARD=osc52 is set:
--     copy is sent to the outer terminal with OSC52 (works through SSH; no X/Wayland
--     forwarding, xclip or win32yank needed).
--
-- OSC52 paste is intentionally NOT used: many terminals (Windows Terminal among them)
-- don't answer OSC52 read requests, which makes `p` hang until a timeout. Instead `p`
-- returns nvim's own last yank. To paste text copied outside nvim, use the terminal's
-- paste (Ctrl+Shift+V / right click); nvim receives it as a bracketed paste.
--
-- Requirements / caveats:
--   * The outer terminal must support OSC52 write: Windows Terminal, alacritty, kitty,
--     wezterm, foot, iTerm2 all do. GNOME Terminal/VTE does not.
--   * Inside tmux, OSC52 only reaches the outer terminal when tmux has
--     `set -s set-clipboard on` (configured by the tmux overhaul ticket).
--   * WSL2: `has("wsl")` forces OSC52 even under WSLg (WAYLAND_DISPLAY is set there,
--     but wl-copy into WSLg does not reliably reach the Windows clipboard).
--   * A tmux session started on the desktop and later attached over SSH keeps the
--     desktop's WAYLAND_DISPLAY and has no SSH_TTY, so nvim would keep using wl-copy.
--     Export NVIM_CLIPBOARD=osc52 in that case.
vim.opt.clipboard = "unnamedplus"

local function exe(name)
  return vim.fn.executable(name) == 1
end

local remote = vim.env.SSH_TTY ~= nil or vim.env.SSH_CONNECTION ~= nil
local wsl = vim.fn.has("wsl") == 1
local native = (vim.env.WAYLAND_DISPLAY ~= nil and exe("wl-copy"))
  or (vim.env.DISPLAY ~= nil and (exe("xclip") or exe("xsel")))

if remote or wsl or not native or vim.env.NVIM_CLIPBOARD == "osc52" then
  local osc52 = require("vim.ui.clipboard.osc52")
  local last = { {}, "v" }

  local function copy(reg)
    local send = osc52.copy(reg)
    return function(lines, regtype)
      last = { lines, regtype }
      send(lines)
    end
  end

  local function paste()
    return last
  end

  vim.g.clipboard = {
    name = "osc52-copy",
    copy = { ["+"] = copy("+"), ["*"] = copy("*") },
    paste = { ["+"] = paste, ["*"] = paste },
  }
end
