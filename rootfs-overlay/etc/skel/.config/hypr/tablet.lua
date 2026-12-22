-- TB321FU additions to the Omarchy session, loaded from hyprland.lua after
-- the user's monitors.lua (tb321fu-omarchy-skel adds the require and the
-- panel lines there).

---------------- Rotation ----------------
-- tb321fu-autorotate follows the accelerometer through
-- `hyprctl dispatch 'tb321fu_set_rotation(t)'` (0 portrait, 3 landscape).
-- Touch and pen turn with the screen; the scale stays whatever is chosen.
local panel = "DSI-1"

local function apply_rotation(t)
  local ok, m = pcall(hl.get_monitor, panel)
  local scale = (ok and m and m.scale) or 1.6
  hl.monitor({ output = panel, mode = "highrr", position = "auto", scale = scale, transform = t })
  hl.config({ input = {
    touchdevice = { transform = t, output = panel },
    tablet = { transform = t, output = panel, relative_input = false },
  } })
end

function tb321fu_set_rotation(t)
  apply_rotation(t % 4)
  return hl.dsp.no_op()
end

-- A config reload (plugins, themes) keeps the current rotation.
do
  local ok, m = pcall(hl.get_monitor, panel)
  if ok and m and m.transform then
    apply_rotation(m.transform)
  end
end

---------------- Autostart ----------------
hl.on("hyprland.start", function()
  -- Loads hyprgrass and Hyprspace, then reloads this config so the gestures
  -- below are bound once hl.plugin.* exist.
  hl.exec_cmd("tb321fu-hyprgrass-autostart")
  -- On-screen keyboard: starts hidden and shows on text fields (it takes the
  -- input method; fcitx5 is not installed).
  hl.exec_cmd("linuxkeyboard")
  hl.exec_cmd("tb321fu-autorotate")       -- screen follows the accelerometer
  hl.exec_cmd("tb321fu-autobrightness")   -- brightness from the light sensor
  hl.exec_cmd("tb321fu-omarchy-apps")     -- drops Omarchy's web app launchers once
  hl.exec_cmd("tb321fu-omarchy-dock")     -- app grid for touch (tb321fu.dock)
end)

---------------- Touch gestures (hyprgrass + Hyprspace) ----------------
local menu = "omarchy-menu toggle root"
local apps = "omarchy-shell omarchy.dock apps"
local keyboard = "linuxkeyboard"   -- running it again shows/hides it

if hl.plugin.hyprgrass then
  hl.config({ plugin = { hyprgrass = {
    sensitivity = 4.0,
    long_press_delay = 400,
    resize_on_border_long_press = true,
    edge_margin = 15,
  } } })

  local hg = hl.plugin.hyprgrass
  -- Edges: bottom up = keyboard, top down = apps.
  hg.bind({ pattern = { kind = "edge", origin = "d", direction = "u" }, action = hl.dsp.exec_cmd(keyboard) })
  hg.bind({ pattern = { kind = "edge", origin = "u", direction = "d" }, action = hl.dsp.exec_cmd(apps) })
  -- 3 fingers: left/right change workspace, up = overview, down = Omarchy menu.
  hg.bind({ pattern = { kind = "swipe", fingers = 3, direction = "left" }, action = hl.dsp.focus({ workspace = "r+1" }) })
  hg.bind({ pattern = { kind = "swipe", fingers = 3, direction = "right" }, action = hl.dsp.focus({ workspace = "r-1" }) })
  if hl.plugin.overview then
    hg.bind({ pattern = { kind = "swipe", fingers = 3, direction = "up" },
              action = function() hl.plugin.overview.toggle() end })
  end
  hg.bind({ pattern = { kind = "swipe", fingers = 3, direction = "down" }, action = hl.dsp.exec_cmd(menu) })
  -- 4 fingers: down closes the window, up toggles fullscreen.
  hg.bind({ pattern = { kind = "swipe", fingers = 4, direction = "down" }, action = hl.dsp.window.close() })
  hg.bind({ pattern = { kind = "swipe", fingers = 4, direction = "up" }, action = hl.dsp.window.fullscreen() })
  -- Taps: 3 fingers floats the window, 4 opens a terminal.
  hg.bind({ pattern = { kind = "tap", fingers = 3 }, action = hl.dsp.window.float({ action = "toggle" }) })
  hg.bind({ pattern = { kind = "tap", fingers = 4 }, action = hl.dsp.exec_cmd("omarchy-launch-terminal") })
  -- Long press: 2 fingers moves the window, 3 resizes it.
  hg.bind({ pattern = { kind = "longpress", fingers = 2 }, action = hl.dsp.window.drag(), mouse = true })
  hg.bind({ pattern = { kind = "longpress", fingers = 3 }, action = hl.dsp.window.resize(), mouse = true })
end
