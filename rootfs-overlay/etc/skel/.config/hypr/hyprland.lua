-- Hyprland (0.57+, Lua config) for the Lenovo Legion Y700 2025 (TB321FU):
-- touchscreen, pen and hyprgrass gestures. SUPER+... binds still work with a
-- physical keyboard.
-- Docs: https://wiki.hypr.land/configuring/  |  hyprgrass: https://github.com/horriblename/hyprgrass

---------------- Screen ----------------
-- The panel is portrait (1600x2560); transform turns it to landscape:
-- 0 normal, 1 = 90°, 2 = 180°, 3 = 270°. Auto-rotate (tb321fu-autorotate)
-- follows the accelerometer, as in Plasma; "Auto-rotate" in the control centre
-- locks or unlocks it. With a keyboard, SUPER+R rotates by hand (and locks it).
local panel = "DSI-1"
local transform = 3
local scale = 1.6

local terminal = "kitty"
local launcher = "tb321fu-apps"   -- touch app drawer (nwg-drawer); fuzzel on SUPER+D
local keyboard = "linuxkeyboard"   -- running it again shows/hides the keyboard

local function apply_rotation(t)
    hl.monitor({ output = panel, mode = "highrr", position = "auto", scale = scale, transform = t })
    -- Touch and pen follow the screen.
    hl.config({ input = {
        touchdevice = { transform = t, output = panel },
        tablet = { transform = t, output = panel, relative_input = false },
    } })
end

-- A config reload keeps the current rotation.
do
    local ok, m = pcall(hl.get_monitor, panel)
    apply_rotation(ok and m and m.transform or transform)
end
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })  -- external (USB-C)

-- Rotate the panel 90° by hand (SUPER+R).
function tb321fu_rotate()
    local m = hl.get_monitor(panel)
    local t = ((m and m.transform or transform) + 1) % 4
    apply_rotation(t)
    hl.exec_cmd("tb321fu-autorotate off")
    return hl.dsp.no_op()
end

-- Set a rotation (tb321fu-autorotate: `hyprctl dispatch 'tb321fu_set_rotation(3)'`).
function tb321fu_set_rotation(t)
    apply_rotation(t % 4)
    return hl.dsp.no_op()
end

---------------- Autostart ----------------
hl.on("hyprland.start", function()
    hl.exec_cmd("waybar")
    hl.exec_cmd("swaync")          -- notifications and the control centre
    hl.exec_cmd("tb321fu-wallpaper")  -- saved wallpaper (tb321fu-personalize)
    hl.exec_cmd("swayosd-server")
    hl.exec_cmd(keyboard)
    hl.exec_cmd("hypridle")
    hl.exec_cmd("tb321fu-autorotate")      -- screen follows the accelerometer
    hl.exec_cmd("tb321fu-autobrightness")  -- brightness from the light sensor
    hl.exec_cmd("systemctl --user start hyprpolkitagent")
    -- Loads hyprgrass (from the hyprgrass package) and reloads this config.
    hl.exec_cmd("tb321fu-hyprgrass-autostart")
end)

hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("MOZ_ENABLE_WAYLAND", "1")
hl.env("GTK_THEME", "Adwaita:dark")

---------------- Look ----------------
-- Omarchy's look (https://github.com/basecamp/omarchy, MIT) with its Tokyo
-- Night colours: square corners, thin accent border, its animation curves.
-- Larger border grab area and gaps for fingers.
local accent = "rgb(7aa2f7)"
hl.config({
    general = {
        gaps_in = 5,
        gaps_out = 10,
        border_size = 2,
        col = {
            active_border = accent,
            inactive_border = "rgba(595959aa)",
        },
        resize_on_border = true,
        extend_border_grab_area = 20,
        hover_icon_on_border = true,
        layout = "dwindle",
    },
    decoration = {
        rounding = 0,
        shadow = { enabled = false },
        blur = { enabled = false },
    },
    group = {
        col = { border_active = accent, border_inactive = "rgba(595959aa)" },
    },
    animations = { enabled = true },
    dwindle = { preserve_split = true, force_split = 2 },
    misc = { disable_hyprland_logo = true, disable_splash_rendering = true, force_default_wallpaper = 0,
             background_color = "rgb(1a1b26)" },
})

-- Blur behind the bar's pills and the control centre (when blur is on).
hl.layer_rule({ name = "tb321fu-blur-bar", match = { namespace = "^(waybar|swaync-control-center)$" },
                blur = true, ignore_alpha = 0.2 })

hl.curve("easeOutQuint", { type = "bezier", points = { { 0.23, 1 }, { 0.32, 1 } } })
hl.curve("linear", { type = "bezier", points = { { 0, 0 }, { 1, 1 } } })
hl.curve("almostLinear", { type = "bezier", points = { { 0.5, 0.5 }, { 0.75, 1.0 } } })
hl.curve("quick", { type = "bezier", points = { { 0.15, 0 }, { 0.1, 1 } } })
hl.animation({ leaf = "global", enabled = true, speed = 8, bezier = "default" })
hl.animation({ leaf = "border", enabled = true, speed = 4.31, bezier = "easeOutQuint" })
hl.animation({ leaf = "windows", enabled = true, speed = 3.03, bezier = "easeOutQuint" })
hl.animation({ leaf = "windowsIn", enabled = true, speed = 3.28, bezier = "easeOutQuint", style = "popin 87%" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 1.19, bezier = "linear", style = "popin 87%" })
hl.animation({ leaf = "fadeIn", enabled = true, speed = 1.38, bezier = "almostLinear" })
hl.animation({ leaf = "fadeOut", enabled = true, speed = 1.17, bezier = "almostLinear" })
hl.animation({ leaf = "fade", enabled = true, speed = 2.42, bezier = "quick" })
hl.animation({ leaf = "layers", enabled = true, speed = 3.05, bezier = "easeOutQuint" })
hl.animation({ leaf = "layersIn", enabled = true, speed = 3.2, bezier = "easeOutQuint", style = "fade" })
hl.animation({ leaf = "layersOut", enabled = true, speed = 1.2, bezier = "linear", style = "fade" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 2.5, bezier = "easeOutQuint", style = "slide" })

hl.config({
    input = {
        kb_layout = "pt",
        follow_mouse = 1,
        touchpad = { natural_scroll = true },
    },
    -- Native: swipe workspaces with touch (from the left or right edge).
    gestures = { workspace_swipe_touch = true },
    -- Show the cursor for the pen. The hardware cursor plane does not show on
    -- this panel (msm, rotated output): draw it in software. A finger touch
    -- would also hide it until a mouse moves, and the pen does not count.
    cursor = { no_hardware_cursors = 1, hide_on_touch = false, hide_on_tablet = false },
})

-- Settings windows opened from the bar (Wi-Fi, Bluetooth, sound) float centred.
hl.window_rule({
    name = "tb321fu-float",
    match = { class = "^(tb321fu\\.float|zenity)$" },
    float = true,
    center = true,
    size = { 1000, 650 },
})
-- Plasma Mobile's settings pages (Wi-Fi, Bluetooth from the bar): touch-sized,
-- floating, phone-shaped.
hl.window_rule({
    name = "tb321fu-settings",
    match = { class = "^(org\\.kde\\.mobile\\.plasmasettings)$" },
    float = true,
    center = true,
    size = { 760, 900 },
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
    -- The right edge is left to the workspace swipe; the control centre
    -- (Wi-Fi, Bluetooth, volume, brightness...) opens from the bar.
    -- 3 fingers up: workspace overview (Hyprspace); tap a workspace or window.
    if hl.plugin.overview then
        hg.bind({ pattern = { kind = "swipe", fingers = 3, direction = "up" },
                  action = function() hl.plugin.overview.toggle() end })
    end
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
hl.bind(mod .. " + D", hl.dsp.exec_cmd("fuzzel"))
hl.bind(mod .. " + A", hl.dsp.exec_cmd(launcher))
hl.bind(mod .. " + N", hl.dsp.exec_cmd("swaync-client -t -sw"))
if hl.plugin.overview then
    hl.bind(mod .. " + TAB", function() hl.plugin.overview.toggle() end)
end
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

hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("swayosd-client --output-volume raise"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("swayosd-client --output-volume lower"), { locked = true, repeating = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("swayosd-client --output-volume mute-toggle"), { locked = true })
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("brightnessctl set 5%+"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl set 5%-"), { locked = true, repeating = true })

---------------- Transparency and blur (tb321fu-personalize) ----------------
pcall(function()
    local path = os.getenv("HOME") .. "/.config/hypr/look.lua"
    local f = io.open(path, "r")
    if f then
        f:close()
        dofile(path)
    end
end)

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
