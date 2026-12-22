#!/usr/bin/env bash
# Runs INSIDE the finished rootfs (chroot), at the end of build-rootfs-image.sh.
# Fails the build on what would otherwise only show up on the tablet: missing
# boot files, services that are not enabled, configs the installed programs
# reject or ignore, commands the configs call that are not installed.
#
# Environment: DEFAULT_USER_NAME, ENABLE_SERVICES, OVERLAY_UNITS (unit names).
set -uo pipefail

user=${DEFAULT_USER_NAME:-user}
home=$(getent passwd "$user" | cut -d: -f6)
errors=0 warnings=0
err()  { echo "VERIFY ERROR: $*"; errors=$((errors + 1)); }
warn() { echo "VERIFY WARNING: $*"; warnings=$((warnings + 1)); }
ok()   { echo "verify ok: $*"; }
need_cmd() { command -v "$1" >/dev/null 2>&1 || err "$2 calls '$1', which is not installed"; }

# --- Boot: kernel, initramfs, modules, DTBs, firmware --------------------------
kver=""
for d in /usr/lib/modules/*/; do
    [ "$(cat "${d}pkgbase" 2>/dev/null)" = linux-tb321fu ] && kver=$(basename "$d")
done
if [ -z "$kver" ]; then
    err "no kernel with pkgbase linux-tb321fu in /usr/lib/modules"
else
    ok "kernel $kver"
    for f in /boot/vmlinuz-linux-tb321fu /boot/initramfs-linux-tb321fu.img \
             "/usr/lib/modules/$kver/dtb/qcom/sm8650-lenovo-tb321fu.dtb" \
             "/usr/lib/modules/$kver/dtb/qcom/sm8650-lenovo-tb321fu-csot.dtb" \
             "/usr/lib/modules/$kver/modules.dep"; do
        [ -s "$f" ] || err "missing or empty: $f"
    done
    # pacman downloads in a Landlock sandbox: without it, -S/-Syu fail.
    kcfg=/usr/lib/modules/$kver/build/.config
    if [ -f "$kcfg" ]; then
        grep -qx 'CONFIG_SECURITY_LANDLOCK=y' "$kcfg" && ok "kernel has Landlock (pacman sandbox)" \
            || err "kernel without CONFIG_SECURITY_LANDLOCK: pacman cannot download packages"
    else
        warn "no $kcfg (linux-tb321fu-headers missing?): Landlock not checked"
    fi
    # ufw's before*.rules need these netfilter modules, or ufw-init fails half-way.
    # Names as iptables asks for them: some are aliases (ip6t_hl is xt_hl).
    if command -v ufw >/dev/null 2>&1; then
        miss=""
        for m in xt_limit xt_hl xt_recent xt_pkttype xt_state ip6t_rt ip6t_hl ipt_REJECT ip6t_REJECT; do
            modprobe -n -q -S "$kver" "$m" 2>/dev/null || miss="$miss $m"
        done
        [ -z "$miss" ] && ok "kernel has the netfilter modules ufw needs" \
            || err "ufw installed but the kernel lacks:$miss"
    fi
fi
ls /boot/Image* /boot/initramfs-linux.img >/dev/null 2>&1 && warn "leftover generic kernel files in /boot"
[ -d /usr/lib/firmware/updates/qcom ] || err "firmware-tb321fu not installed (/usr/lib/firmware/updates/qcom)"
grep -q 'PARTLABEL=userdata' /etc/fstab || err "/etc/fstab does not mount PARTLABEL=userdata"

# --- Services -------------------------------------------------------------------
for s in $ENABLE_SERVICES ${OVERLAY_UNITS:-}; do
    if systemctl is-enabled "$s" >/dev/null 2>&1; then ok "enabled $s"
    else err "service not enabled: $s"; fi
done
for u in /etc/systemd/system/*.service; do
    [ -e "$u" ] || continue
    for exe in $(sed -n 's/^ExecStart=-\{0,1\}\([^ ]*\).*/\1/p' "$u"); do
        [ -x "$exe" ] || err "$(basename "$u"): ExecStart $exe is not an executable file"
    done
done

# --- Locale ---------------------------------------------------------------------
lang=$(sed -n 's/^LANG=//p' /etc/locale.conf 2>/dev/null)
norm=$(echo "$lang" | sed 's/UTF-8/utf8/I')
locale -a 2>/dev/null | grep -qix "$norm" || err "LANG=$lang is not generated (locale -a)"

# --- User -----------------------------------------------------------------------
[ -n "$home" ] && [ -d "$home" ] || err "user $user has no home"
[ "$(id -u "$user" 2>/dev/null)" = 1000 ] || err "user $user is not uid 1000"
if [ "$user" != alarm ] && getent passwd alarm >/dev/null; then
    err "ALARM's alarm account is still there next to $user"
fi
if [ -n "$home" ] && [ -d "$home/.config" ]; then
    bad=$(find "$home" ! -user "$user" | head -3)
    [ -z "$bad" ] || err "files in $home not owned by $user: $bad"
fi

# --- SDDM -----------------------------------------------------------------------
if [ -d /etc/sddm.conf.d ]; then
    theme=$(sed -n 's/^Current=//p' /etc/sddm.conf.d/*.conf | tail -1)
    [ -z "$theme" ] || [ -f "/usr/share/sddm/themes/$theme/metadata.desktop" ] ||
        err "SDDM theme '$theme' is not installed"
    for exe in $(grep -ohE '(^|[ =])/usr/[^ ]+' /etc/sddm.conf.d/*.conf | tr -d ' ='); do
        [ -x "$exe" ] || err "SDDM config calls $exe, which does not exist"
    done
    comp=$(sed -n 's/^CompositorCommand=\([^ ]*\).*/\1/p' /etc/sddm.conf.d/*.conf | tail -1)
    [ -z "$comp" ] || need_cmd "$comp" "SDDM CompositorCommand"
    # Landscape greeter: KWin's own file (see usr/share/tb321fu/README-kwinoutputconfig).
    j="$(getent passwd sddm | cut -d: -f6)/.config/kwinoutputconfig.json"
    if [ -f "$j" ]; then
        [ "$(stat -c %U "$j")" = sddm ] || err "$j is not owned by sddm (KWin cannot read or update it)"
        cmp -s "$j" /usr/share/tb321fu/kwinoutputconfig-greeter.json &&
            ok "greeter output config (landscape)" || warn "$j differs from the shipped greeter config"
    fi
    for f in "$home/.config/kwinoutputconfig.json" /usr/share/tb321fu/kwinoutputconfig-greeter.json; do
        [ -f "$f" ] || continue
        command -v python3 >/dev/null && { python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$f" 2>/dev/null || err "$f is not valid JSON"; }
    done
    # KWin's input method must be a real one (an app listed as a KDE virtual
    # keyboard but not an input method leaves the lock screen without keys).
    im=$(sed -n 's/^InputMethod\[\$e\]=//p' /etc/xdg/kwinrc 2>/dev/null)
    [ -z "$im" ] || [ -f "$im" ] || err "/etc/xdg/kwinrc InputMethod $im does not exist"
    for d in /usr/share/applications/*.desktop; do
        grep -q '^X-KDE-Wayland-VirtualKeyboard=true' "$d" || continue
        [ "$d" = "$im" ] || grep -q 'plasma' "$d" ||
            warn "$(basename "$d") offers itself as KWin virtual keyboard (lock screen needs plasma-keyboard)"
    done
fi

# --- Hyprland -------------------------------------------------------------------
if command -v Hyprland >/dev/null 2>&1; then
    conf=$home/.config/hypr
    if [ -f /usr/share/hypr/hyprland.lua ]; then
        [ -f "$conf/hyprland.lua" ] || err "Hyprland reads hyprland.lua, but $conf/hyprland.lua is missing"
        [ -f "$conf/hyprland.conf" ] && err "$conf/hyprland.conf would be ignored: this Hyprland uses hyprland.lua"
        if command -v luac >/dev/null 2>&1 && [ -f "$conf/hyprland.lua" ]; then
            luac -p "$conf/hyprland.lua" && ok "hyprland.lua syntax" || err "hyprland.lua has a Lua syntax error"
        fi
    fi
    # Hyprland's own checker, if this version has it.
    if Hyprland --help 2>&1 | grep -q -- '--verify-config'; then
        cfg=$conf/hyprland.lua; [ -f "$cfg" ] || cfg=$conf/hyprland.conf
        # As the user: Hyprland refuses to run as root.
        rt=$(mktemp -d); chown "$user" "$rt"
        out=$(timeout 60 runuser -u "$user" -- env HOME="$home" XDG_RUNTIME_DIR="$rt" \
              Hyprland --verify-config --config "$cfg" 2>&1)
        rc=$?
        rm -rf "$rt"
        echo "$out" | tail -20 | sed 's/^/  hyprland: /'
        if [ $rc -eq 0 ] && ! echo "$out" | grep -qiE 'error|failed'; then
            ok "Hyprland --verify-config"
        elif echo "$out" | grep -v 'config location' | grep -qiE '\.lua:[0-9]+|config (error|option)|attempt to|unknown|invalid|superuser'; then
            err "Hyprland --verify-config rejected $cfg"
        else
            # Could not run in the chroot (no GPU/session): not a config error.
            warn "Hyprland --verify-config did not run cleanly here (rc=$rc); see the lines above"
        fi
    else
        warn "this Hyprland has no --verify-config; config only syntax-checked"
    fi
    # The gestures plugin must be packaged for exactly this Hyprland.
    if grep -qs hyprgrass "$conf"/*.lua; then
        if [ -f /usr/lib/hyprgrass/libhyprgrass.so ]; then
            hv=$(pacman -Q hyprland | awk '{print $2}'); gv=$(pacman -Q hyprgrass | awk '{print $2}')
            ok "hyprgrass $gv for hyprland $hv"
            ldd /usr/lib/hyprgrass/libhyprgrass.so | grep -q 'not found' &&
                err "libhyprgrass.so has unresolved libraries: $(ldd /usr/lib/hyprgrass/libhyprgrass.so | grep 'not found')"
        else
            err "the config uses hyprgrass but /usr/lib/hyprgrass/libhyprgrass.so is not installed"
        fi
    fi
    if grep -qs "plugin.overview" "$conf"/*.lua; then
        if [ -f /usr/lib/hyprspace/Hyprspace.so ]; then
            ok "hyprspace $(pacman -Q hyprspace | awk '{print $2}') for hyprland $(pacman -Q hyprland | awk '{print $2}')"
            ldd /usr/lib/hyprspace/Hyprspace.so | grep -q 'not found' &&
                err "Hyprspace.so has unresolved libraries: $(ldd /usr/lib/hyprspace/Hyprspace.so | grep 'not found')"
        else
            err "the config uses Hyprspace (hl.plugin.overview) but /usr/lib/hyprspace/Hyprspace.so is not installed"
        fi
    fi
    # Commands the session starts or binds (Omarchy's own come with omarchy).
    for c in hyprctl hyprpm uwsm walker quickshell kitty xdg-terminal-exec linuxkeyboard brightnessctl notify-send jq monitor-sensor stdbuf flock awk omarchy-menu omarchy-shell omarchy-launch-terminal; do
        grep -rqw "$c" "$conf" /usr/local/bin /usr/share/wayland-sessions 2>/dev/null && need_cmd "$c" "the Omarchy session"
    done
    # Omarchy: its repository, the session entry and the tablet's additions.
    if pacman -Q omarchy >/dev/null 2>&1; then
        ok "omarchy $(pacman -Q omarchy | awk '{print $2}')"
        grep -q '^\[omarchy\]' /etc/pacman.conf || err "omarchy installed but no [omarchy] repository in pacman.conf (no updates)"
        pacman-key --list-keys pkgs@omarchy.org >/dev/null 2>&1 || err "Omarchy's signing keys are not in the pacman keyring"
        grep -q '^NoExtract.*etc/mkinitcpio.conf.d' /etc/pacman.conf || err "pacman.conf lets omarchy-settings' initramfs drop-ins in"
        ls /etc/mkinitcpio.conf.d/*omarchy* >/dev/null 2>&1 && err "Omarchy's x86 initramfs drop-ins were extracted"
        [ -f /usr/share/wayland-sessions/omarchy.desktop ] && ok "Omarchy session entry" || err "no Omarchy session in the login screen"
        # The login screen lists only the links in SDDM's SessionDir.
        sd=$(sed -n 's/^SessionDir=//p' /etc/sddm.conf.d/*.conf 2>/dev/null | tail -1)
        if [ -n "$sd" ]; then
            for f in plasma.desktop omarchy.desktop; do
                [ -f "$sd/$f" ] || err "login screen session $sd/$f missing or a broken link"
            done
            ls "$sd" | grep -qE '^(hyprland|hyprland-uwsm|sway)\.desktop$' && err "$sd still offers Hyprland or Sway"
        fi
        grep -q '^require("hypr.tablet")' "$conf/hyprland.lua" 2>/dev/null && [ -f "$conf/tablet.lua" ] &&
            ok "tablet.lua loaded by hyprland.lua" || err "$conf/hyprland.lua does not load the tablet's tablet.lua"
        grep -q 'output = "DSI-1"' "$conf/monitors.lua" 2>/dev/null || err "$conf/monitors.lua has no TB321FU panel lines"
        grep -q '^kitty.desktop' "$home/.config/xdg-terminals.list" 2>/dev/null || warn "no default terminal for xdg-terminal-exec"
        # Without fcitx5, Omarchy's QT_IM_MODULE=fcitx leaves Qt apps with no
        # input method: the on-screen keyboards never open by themselves.
        if [ -f /usr/lib/environment.d/10-omarchy-fcitx.conf ] && ! command -v fcitx5 >/dev/null; then
            [ -f /etc/environment.d/10-omarchy-fcitx.conf ] && ! grep -q '^QT_IM_MODULE=' /etc/environment.d/10-omarchy-fcitx.conf &&
                ok "fcitx variables cleared (no fcitx5)" || err "QT_IM_MODULE=fcitx with no fcitx5 installed"
        fi
        grep -q 'exec_cmd("linuxkeyboard")' "$conf/tablet.lua" 2>/dev/null || warn "the Omarchy session does not start linuxkeyboard"
        dock=/usr/local/share/tb321fu/omarchy-plugins/tb321fu.dock
        if [ -f "$dock/manifest.json" ] && grep -q '"tb321fu.dock"' "$dock/manifest.json" &&
           grep -q 'preventStealing: cell.held' "$dock/AppGrid.qml" && grep -q 'TextInput' "$dock/AppGrid.qml"; then
            ok "touch dock tb321fu.dock made"
        else
            warn "no touch dock (dock-touch failed?): the app grid is Omarchy's, mouse-only"
        fi
        grep -q 'exec_cmd("tb321fu-omarchy-dock")' "$conf/tablet.lua" 2>/dev/null ||
            warn "the Omarchy session does not start tb321fu-omarchy-dock"
        if command -v luac >/dev/null 2>&1; then
            for f in "$conf"/*.lua; do luac -p "$f" || err "$f has a Lua syntax error"; done
        fi
    fi
    if pacman -Q ufw >/dev/null 2>&1; then
        systemctl is-enabled ufw.service >/dev/null 2>&1 && ok "ufw.service enabled" || err "ufw installed but ufw.service not enabled"
        systemctl is-enabled tb321fu-firewall-setup.service >/dev/null 2>&1 || err "tb321fu-firewall-setup.service not enabled (no firewall rules)"
    fi
fi

# Sound: the TB321FU UCM profile (from Armada) and every file it includes.
ucm=/usr/share/alsa/ucm2
if [ -f $ucm/conf.d/sm8650/Lenovo-Y700-TB321FU.conf ]; then
    missing=$(grep -ohE '"/[^"]+\.conf"' $ucm/conf.d/sm8650/Lenovo-Y700-TB321FU.conf $ucm/Qualcomm/sm8650/TB321FU/*.conf |
        tr -d '"' | sort -u | while read -r f; do [ -f "$ucm$f" ] || echo "$f"; done)
    [ -z "$missing" ] && ok "TB321FU sound profile and its includes" || err "UCM files missing: $missing"
else
    err "no TB321FU sound profile (alsa/ucm2/conf.d/sm8650/Lenovo-Y700-TB321FU.conf)"
fi
# Plasma: Bluetooth needs bluedevil; the bar and terminal need the Nerd Font.
if pacman -Q plasma-desktop >/dev/null 2>&1; then
    pacman -Q bluedevil >/dev/null 2>&1 && ok "bluedevil (Plasma Bluetooth)" || err "Plasma without bluedevil: no Bluetooth there"
    for p in discover flatpak packagekit-qt6; do
        pacman -Q $p >/dev/null 2>&1 && ok "$p (app store)" || err "app store incomplete: $p not installed"
    done
    if [ -f /usr/share/flatpak/remotes.d/flathub.flatpakrepo ] || compgen -G '/etc/flatpak/remotes.d/*.flatpakrepo' >/dev/null; then
        ok "Flathub remote"
    else
        warn "no Flathub remote: Discover shows only Arch packages"
    fi
fi
if grep -rqs "JetBrainsMono Nerd Font" "$home/.config"; then
    fc-list 2>/dev/null | grep -q "JetBrainsMono Nerd Font" && ok "JetBrainsMono Nerd Font" || err "configs use JetBrainsMono Nerd Font, not installed"
fi

# Sensors (rotation, light): hexagonrpcd brings up the SSC, iio-sensor-proxy
# reads it through libssc (ours, the TB321FU branch).
if [ -f /etc/systemd/system/tb321fu-sns-init.service ]; then
    command -v hexagonrpcd >/dev/null && ok "hexagonrpcd ($(pacman -Q hexagonrpc 2>/dev/null))" ||
        err "tb321fu-sns-init needs hexagonrpcd (package hexagonrpc), not installed"
    for f in sns-init wait-ssc; do [ -x /usr/local/libexec/tb321fu/$f ] || err "/usr/local/libexec/tb321fu/$f missing or not executable"; done
    [ -d /usr/share/qcom/sm8650/Lenovo/tb321fu/sensors/config ] &&
        ok "SSC sensor configuration ($(ls /usr/share/qcom/sm8650/Lenovo/tb321fu/sensors/config | wc -l) files)" ||
        err "no /usr/share/qcom/sm8650/Lenovo/tb321fu/sensors/config: the SSC has no sensor list"
    case $(pacman -Q libssc 2>/dev/null) in
        "libssc 0.4.4-50") ok "libssc from the tb321fu repository" ;;
        "") err "libssc not installed (iio-sensor-proxy's SSC backend)" ;;
        *) warn "libssc is $(pacman -Q libssc), not the tb321fu build: opens the SSC never confirms can hang iio-sensor-proxy" ;;
    esac
    for f in /etc/udev/rules.d/81-tb321fu-sensors.rules /etc/systemd/system/iio-sensor-proxy.service.d/20-tb321fu-ssc.conf; do
        [ -f "$f" ] || err "$f missing"
    done
    systemctl is-enabled tb321fu-sns-init.service >/dev/null 2>&1 || err "tb321fu-sns-init.service not enabled"
    ldd /usr/lib/iio-sensor-proxy 2>/dev/null | grep -q libssc || ldd "$(command -v iio-sensor-proxy 2>/dev/null || echo /usr/lib/iio-sensor-proxy/iio-sensor-proxy)" 2>/dev/null | grep -q libssc ||
        warn "iio-sensor-proxy does not link libssc: no SSC backend"
fi

echo "verify: $errors error(s), $warnings warning(s)"
[ "$errors" -eq 0 ]
