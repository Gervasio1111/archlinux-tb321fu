-- Hyprland (0.57+, Lua config) for the Lenovo Legion Y700 2025 (TB321FU):
-- touchscreen, pen and hyprgrass gestures. SUPER+... binds still work with a
-- physical keyboard.
-- Docs: https://wiki.hypr.land/configuring/  |  hyprgrass: https://github.com/horriblename/hyprgrass

---------------- Screen ----------------
-- The panel is portrait (1600x2560); transform turns it to landscape:
-- 0 normal, 1 = 90°, 2 = 180°, 3 = 270°. If the picture is upside down, change
-- 3 to 1 here, or rotate with the gesture (3 fingers down) or SUPER+R.
local panel = "DSI-1"
local transform = 3
local scale = 1.6

local terminal = "kitty"
local launcher = "fuzzel"
local keyboard = "linuxkeyboard"   -- running it again shows/hides the keyboard

local function apply_rotation(t)
    hl.monitor({ output = panel, mode = "highrr", position = "auto", scale = scale, transform = t })
    -- Touch and pen follow the screen.
    hl.config({ input = {
        touchdevice = { transform = t, output = panel },
        tablet = { transform = t, output = panel, relative_input = false },
    } })
end

apply_rotation(transform)
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })  -- external (USB-C)

-- Rotate the panel 90° (bind, gesture, and the waybar button through
-- `hyprctl dispatch 'tb321fu_rotate()'`).
function tb321fu_rotate()
    local m = hl.get_monitor(panel)
    local t = ((m and m.transform or transform) + 1) % 4
    apply_rotation(t)
    return hl.dsp.no_op()
end

---------------- Autostart ----------------
hl.on("hyprland.start", function()
    hl.exec_cmd("waybar")
    hl.exec_cmd(keyboard)
    hl.exec_cmd("hypridle")
    hl.exec_cmd("systemctl --user start hyprpolkitagent")
    -- Loads hyprgrass (installs it with hyprpm on the first login, needs network).
    hl.exec_cmd("tb321fu-hyprgrass-autostart")
end)

hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("MOZ_ENABLE_WAYLAND", "1")

---------------- Look (large touch targets) ----------------
hl.config({
    general = {
        gaps_in = 6,
        gaps_out = 10,
        border_size = 3,
        col = {
            active_border = { colors = { "rgba(89b4faee)", "rgba(cba6f7ee)" }, angle = 45 },
            inactive_border = "rgba(45475aaa)",
        },
        resize_on_border = true,
        extend_border_grab_area = 20,
        layout = "dwindle",
    },
    decoration = { rounding = 10 },
    animations = { enabled = true },
    dwindle = { preserve_split = true },
    misc = { disable_hyprland_logo = true, force_default_wallpaper = 0 },
    input = {
        kb_layout = "pt",
        follow_mouse = 1,
        touchpad = { natural_scroll = true },
    },
    -- Native: swipe workspaces with touch.
    gestures = { workspace_swipe_touch = true },
})

---------------- hyprgrass (touch gestures) ----------------
-- hl.plugin.hyprgrass exists once the plugin is loaded; the autostart script
-- reloads this config after loading it.
if hl.plugin.hyprgrass then
    hl.config({ plugin = { hyprgrass = {
        sensitivity = 4.0,
        long_press_delay = 400,
        resize_on_border_long_press = true,
        edge_margin = 15,
    } } })

    local hg = hl.plugin.hyprgrass
    -- Swipe up from the bottom edge: show/hide the on-screen keyboard
    hg.bind({ pattern = { kind = "edge", origin = "d", direction = "u" }, action = hl.dsp.exec_cmd(keyboard) })
    -- Swipe down from the top edge: app launcher
    hg.bind({ pattern = { kind = "edge", origin = "u", direction = "d" }, action = hl.dsp.exec_cmd(launcher) })
    -- 3 fingers down: rotate the screen
    hg.bind({ pattern = { kind = "swipe", fingers = 3, direction = "down" }, action = function() tb321fu_rotate() end })
    -- 4 fingers down: close the window; 4 fingers up: fullscreen
    hg.bind({ pattern = { kind = "swipe", fingers = 4, direction = "down" }, action = hl.dsp.window.close() })
    hg.bind({ pattern = { kind = "swipe", fingers = 4, direction = "up" }, action = hl.dsp.window.fullscreen() })
    -- 3-finger tap: toggle floating; 4-finger tap: terminal
    hg.bind({ pattern = { kind = "tap", fingers = 3 }, action = hl.dsp.window.float({ action = "toggle" }) })
    hg.bind({ pattern = { kind = "tap", fingers = 4 }, action = hl.dsp.exec_cmd(terminal) })
    -- Long press with 2 fingers: move the window; with 3: resize it
    hg.bind({ pattern = { kind = "longpress", fingers = 2 }, action = hl.dsp.window.drag(), mouse = true })
    hg.bind({ pattern = { kind = "longpress", fingers = 3 }, action = hl.dsp.window.resize(), mouse = true })
end

---------------- Physical keyboard ----------------
local mod = "SUPER"
hl.bind(mod .. " + Return", hl.dsp.exec_cmd(terminal))
hl.bind(mod .. " + D", hl.dsp.exec_cmd(launcher))
hl.bind(mod .. " + Q", hl.dsp.window.close())
hl.bind(mod .. " + F", hl.dsp.window.fullscreen())
hl.bind(mod .. " + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mod .. " + K", hl.dsp.exec_cmd(keyboard))
hl.bind(mod .. " + R", function() tb321fu_rotate() end)
hl.bind(mod .. " + SHIFT + M", hl.dsp.exit())

for _, d in ipairs({ "left", "right", "up", "down" }) do
    hl.bind(mod .. " + " .. d, hl.dsp.focus({ direction = d }))
end
for i = 1, 9 do
    hl.bind(mod .. " + " .. i, hl.dsp.focus({ workspace = i }))
    hl.bind(mod .. " + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))
end
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"), { locked = true, repeating = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("brightnessctl set 5%+"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl set 5%-"), { locked = true, repeating = true })

---------------- Personal settings ----------------
-- ~/.config/hypr/local.lua, if present, is read last.
pcall(function()
    local path = os.getenv("HOME") .. "/.config/hypr/local.lua"
    local f = io.open(path, "r")
    if f then
        f:close()
        dofile(path)
    end
end)
