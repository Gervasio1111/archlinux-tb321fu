---
name: tb321fu-verify
description: Verify changes to the TB321FU Arch Linux ARM image (pkgbuilds, scripts/ci, rootfs-overlay configs, the GitHub workflow) before pushing or asking the user to flash. Use whenever you change anything in this repository, write a config for a program in the image, add a package, or read a CI result.
---

# Verify before pushing, verify before flashing

Each wrong image costs the user a flash of several GB and a round of messages.
Bugs must stop at your desk or in CI, never on the tablet. Work through every
section that applies, in order.

## 1. Before writing a config or package list: check what ALARM really ships

Never assume a program's version, config format or package name. Check them
against Arch Linux ARM aarch64 with `scripts/tools/alarm-pkg.sh`:

```bash
T=scripts/tools/alarm-pkg.sh
bash $T has hyprland plasma-keyboard maliit-keyboard   # in the repos? which version?
bash $T files hyprland 'usr/share/hypr'                # what it installs (example configs!)
bash $T owner 'usr/share/sddm/themes/breeze/'          # which package ships a file
bash $T get hyprland usr/share/hypr/hyprland.lua usr/share/hypr/stubs/hl.meta.lua
```

- Write the config **from the example the package ships** (e.g. `/usr/share/hypr/hyprland.lua`,
  the Lua API stubs `hl.meta.lua`), not from memory or older docs.
- Plugins (hyprgrass): check that their docs match the shipped program version.
- A package that `has` reports as `NO` gets left out of the image (MISSING-PACKAGES.txt).
  Pick a replacement that exists before you push.

## 2. Before every commit: static checks

```bash
bash scripts/check.sh
```

This must end with `all checks passed`. It covers:
- `bash -n` on the shell scripts and PKGBUILDs;
- executable bits as git stores them;
- YAML, JSON/JSONC and Lua syntax;
- leftover old-format Hyprland configs;
- workflow steps that call scripts which do not exist.

If you add a new kind of file, add a check for it there.

On Windows, `git update-index --chmod=+x FILE` sets the executable bit for any new script.

## 3. In CI: the build checks the image itself

`scripts/ci/verify-rootfs.sh` runs inside the finished rootfs. A `VERIFY ERROR` fails the build. It checks:
- kernel, initramfs, modules, DTBs and firmware;
- enabled services, and that every `ExecStart` exists;
- `LANG` is generated, and the user owns their home;
- the SDDM theme and the commands SDDM runs;
- that Hyprland's config is in the format it reads (luac, `Hyprland --verify-config`);
- the commands the session calls.

The workflow also uploads its output as `VERIFY.txt`.

`scripts/ci/build-super-image.sh` fails if super.img lacks the kernel, initramfs, DTBs or a matching grub.cfg.

**When you fix a bug that reached the tablet, add the check that would have
caught it** to verify-rootfs.sh, check.sh or build-super-image.sh, in the same commit.

## 4. Reading a CI run: success is not proof

When a run ends, read the result yourself before telling the user. Use `gh run view --log` with the Gervasio1111 token, see below.

- "success" + an empty super.img happened once. Look at what the run produced:
  - the super.img listing and grub.cfg in the log;
  - `VERIFY.txt`, `MISSING-PACKAGES.txt` and `packages.txt` in the release.
- On failure, read `--log-failed`, fix the cause, push and rerun. The user does not need to report CI failures to you.
- To rebuild only the images, run with `-f packages=none`: it reuses the tb321fu-repo release and saves about 35 min.
- To rebuild one package, pass just that one (e.g. `-f packages=hyprgrass`): the others are kept from the release.
- Hyprland update in ALARM: bump `_commit`/`_hyprland_ver` in pkgbuilds/hyprgrass from hyprgrass's
  hyprpm.toml pin for that Hyprland commit (`GIT_COMMIT_HASH` in /usr/include/hyprland/src/version.h).

GitHub account: always the **Gervasio1111** token, never the PC's active gh account:
`GH_TOKEN=$(gh auth token -u Gervasio1111) gh ... -R Gervasio1111/archlinux-tb321fu`.

## 5. Before asking the user to flash

- Change only one risky thing per flash, or the user can't tell which change broke the boot.
- Tell the user exactly what to flash (usually super.img + userdata).
- Tell the user what to look at, and what to report if it fails.
- Device-only behaviour (display rotation, touch, USB-C, audio) can't be proven in CI. Say it is untested.
- Prefer copying a working setup from Armada (`repos/armada-tb321fu-main/system_files`) over inventing one.

## Failures this project has already had (do not repeat)

| Failure | Cause | Guard now |
|---|---|---|
| pacman "could not determine cachedir mount point" | chroot root not a mount point | self bind-mount in alarm-chroot.sh |
| image unmount "target is busy" | gpg-agent left in the chroot | alarm_kill before unmount |
| super.img without kernel, CI green | boot.conf overrode SUPER from env; script exited 0 | env wins, REQUIRE_SUPER=1, content check |
| Armada release 404 | `releases/latest` skips pre-releases | newest release via `gh release list` |
| login keyboard missing | maliit-keyboard not built for aarch64 | `alarm-pkg.sh has` before adding packages |
| qtvirtualkeyboard opening/closing in loop | wrong IM for KWin greeter | KWin `--inputmethod /usr/bin/plasma-keyboard` (as Armada) |
| black screen, login never shown | hand-written kwinoutputconfig.json | verify warns; take KWin configs from a real session |
| USB-C dead (no VBUS) | Armada's ucsi-rebind service missing | overlay services + verify "enabled" |
| ABL drops slot after 7 boots | no mark-boot-successful | overlay service |
| Hyprland ignored the config | 0.57 reads hyprland.lua, not .conf | check.sh + verify-rootfs Hyprland checks |
| gestures never loaded | hyprpm had to compile hyprgrass on the tablet (network, compiler, headers) | hyprgrass package built in CI for the exact Hyprland; verify checks it |
| no sound, no Bluetooth in Plasma | Arch's alsa-ucm-conf has no TB321FU profile; bluedevil missing | Armada's UCM and WirePlumber files in the overlay, bluedevil; verify checks UCM includes and bluedevil |
| pen ignored by Plasma/Hyprland | libinput rejects a tablet without axis resolution (journal: "missing tablet capabilities: resolution"); the pen only scans in the BOE 120 Hz class | 0901 sets the resolution, 61-tb321fu-pen.rules too; no calibration matrix: KWin rotates the pen with the output, like touch |
| pen hold or button click lands in the wrong place | KWin gives the pen its own cursor; a uinput mouse clicks at the mouse pointer | click with the pen's own BTN_STYLUS and let KWin rebind it (kcminputrc [ButtonRebinds][TabletTool][TB321FU Pen] 331=MouseButton,273); kwriteconfig6 needs --notify, and KWin may only load it at login |
| pen tap does nothing in Qt Quick/Kirigami apps (finger works) | pen-longpress sent a held-back tap as tip down+up in one frame, pressure 0 after libinput's threshold | taps get a firm pressure and ~60 ms between down and up; check with WAYLAND_DEBUG=1 (zwp_tablet_tool_v2.down/up) |
| no cursor in Hyprland (pen hover) | the hardware cursor plane does not show on the msm panel | `cursor.no_hardware_cursors = 1` in hyprland.lua |
| Hyprland test on the tablet shows old behaviour | /etc/skel only seeds new users: the tablet's user keeps the config of its install | copy the overlay's hypr, waybar and swaync configs to the user (back up first) before judging a change |
| touch scroll inverted in the launcher | fuzzel's touch scrolling | nwg-drawer (GTK) as the touch launcher, fuzzel only on SUPER+D |

- swaync config: validate against /etc/xdg/swaync/configSchema.json (alarm-pkg.sh get swaync ...) with jsonschema; its root has additionalProperties=false.
- verify-rootfs.sh runs with pipefail: never test with `ls a b | grep -q .` (a missing path fails the pipe); use `[ -f ]` / `compgen -G`.
| keyboard window moved 3-4x the finger | GestureDrag offsets are in the moving window's frame; layer-shell margins apply frames later, so the same offset was added again | after each move ignore drag updates for DRAG_SETTLE (offsets are cumulative) |
| no on-screen keyboard on the Plasma lock screen | KWin had no input method in the Plasma session | /etc/xdg/kwinrc InputMethod=org.kde.plasma.keyboard.desktop |
| login screen portrait; black screen with a hand-written KWin output file | KWin's kwinoutputconfig.json is per user | ship the file KWin wrote on the device (usr/share/tb321fu/kwinoutputconfig-greeter.json, only transform changed), owned by sddm |
- Device diagnostics: key-based SSH as root (the user installs the key; never type the password). Read only; fix the image, not the install.
