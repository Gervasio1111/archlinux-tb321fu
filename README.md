# Arch Linux ARM for the Lenovo Legion Y700 2025 (TB321FU)

An Arch Linux ARM image for the Lenovo Legion Y700 2025 tablet (TB321FU,
Snapdragon 8 Gen 3 / SM8650), built entirely by GitHub Actions. It boots
with the UEFI loader from [ArmadaOS](https://github.com/ArmadaOS-Freedom)
and uses its kernel patch series, with tablet-specific work on top.

Two desktops ship side by side, chosen at the login screen:

- **Hyprland** with touch gestures (hyprgrass), a touch-friendly bar and
  app drawer, and an Omarchy-inspired look;
- **KDE Plasma** with Discover and Flathub, Bluetooth, sound and an
  on-screen keyboard.

## Features

| Area | Status |
|---|---|
| Display | BOE and CSOT panels; the BOE panel at 120 Hz by default (pen), GRUB entries for the other panel and for 165 Hz (no pen) |
| Touch | 10-point touch; follows screen rotation in both desktops |
| Pen (Lenovo Tab Pen Plus) | Position, pressure, tilt, hover in the default 120 Hz class; press and hold for a right click; palm rejection. Not in the 165 Hz entry (see Known issues) |
| Pen right click | Hold the tip still for 0.6 s (`tb321fu-pen-longpress`, settings in `/etc/tb321fu/pen.conf`); the pen's button too, when it reaches the tablet |
| On-screen keyboard | [LinuxKeyboard](linuxkeyboard/) (Rust + GTK4) in Hyprland; plasma-keyboard in Plasma, on the login and lock screens |
| Auto-rotation | Accelerometer through the Qualcomm sensor hub (SSC): KWin rotates on its own, Hyprland through `tb321fu-autorotate`; the login screen starts in landscape |
| Auto-brightness | Ambient light sensor through the SSC, `tb321fu-autobrightness` (pauses for 10 minutes after a manual change) |
| Sensors | Accelerometer, light, proximity and compass via hexagonrpcd, libssc and iio-sensor-proxy |
| Sound | Speakers and microphones with ArmadaOS's UCM and WirePlumber files |
| Wi-Fi, Bluetooth | Yes |
| USB-C | Device and host mode |
| Boot | A/B slots with boot confirmation; GRUB on the FAT at the start of `super` |
| Updates | `pacman -Syu` from this repository's `tb321fu-repo` release |

## Known issues

- The pen only digitizes in the BOE panel's 120 Hz class, the default. The
  class is fixed when the panel powers on: re-sending the pen gate, the class
  registers or lower refresh rates at run time did not wake the pen at 165 Hz.
- In the 120 Hz class the first login screen does not rotate yet.
- The pen's button only reaches the tablet over Bluetooth, and rarely: the
  pen seems to need Lenovo's own setup, which is undocumented. Hold the tip
  still for a right click instead.
- Unloading the touch driver (`modprobe -r nt36523_ts`) crashes it; reboot
  instead.

## Repository layout

| Path | What it is |
|---|---|
| `pkgbuilds/linux-tb321fu` | Kernel 7.2.6 with ArmadaOS's patches and DTS, this repository's `09xx` patches (panel class, pen), and `tb321fu-boot-sync` (writes GRUB and the kernel to `super`) |
| `pkgbuilds/firmware-tb321fu` | The tablet's proprietary firmware (downloaded at build time, fixed SHA-256) |
| `pkgbuilds/hexagonrpc`, `pkgbuilds/libssc` | Sensor hub support |
| `pkgbuilds/hyprgrass` | Touch gestures plugin, built for the exact Hyprland in the image |
| `pkgbuilds/linuxkeyboard`, `linuxkeyboard/` | The on-screen keyboard |
| `rootfs-overlay/` | Files copied over the system: Hyprland, Plasma and SDDM config, udev rules, `tb321fu-*` services and tools |
| `scripts/ci/` | Build scripts: packages, `userdata`, `super.img`, image checks |
| `scripts/check.sh` | Local checks run before every push |
| `.github/workflows/build.yml` | The GitHub Actions workflow |

## Building

1. Fork or push this repository to GitHub. `repos/` and the `.zip` files are
   left out by `.gitignore`.
2. Open **Actions → Build TB321FU Arch Linux ARM → Run workflow**.
   - `packages`: packages to build, in order; `none` reuses the ones already
     in the `tb321fu-repo` release.
   - `build_images`: when off, only packages are built and published.
   - The default user's name and password are workflow inputs, `user` /
     `user` by default (change the password after the first login). The
     root account is locked unless a root password is given.
3. The workflow runs on a GitHub ARM64 runner (`ubuntu-24.04-arm`):
   - it builds the packages in a clean Arch Linux ARM chroot and publishes
     them in the **`tb321fu-repo`** release (a pacman repository);
   - it assembles `userdata` (Arch, both desktops and the tablet packages)
     and `super.img` (GRUB and the kernel), and checks the result;
   - it publishes everything in a **`tb321fu-<n>`** release with flashing
     instructions.
4. A full build takes about 2 to 4 hours.

The workflow only uses the repository's own `github.token`.

## Flashing

From a release, take `boot.img` (ArmadaOS's UEFI loader), `super.img` and
`userdata.simg.part*`. On Windows:

```
copy /b userdata.simg.part* userdata.simg
fastboot flash boot_a boot.img
fastboot flash super super.img
fastboot -S 700M flash userdata userdata.simg
fastboot reboot
```

On Linux or macOS, join the parts with `cat userdata.simg.part* > userdata.simg`.

Back up the `boot_a` and `super` partitions before replacing another system.

## Notes

- The repository must be **public** for `pacman -Syu` to work: pacman does
  not authenticate to GitHub. In a private repository the images still
  work, but packages must be installed by hand.
- The firmware package and the images contain Lenovo's proprietary
  firmware, as ArmadaOS's releases do.
- If Arch Linux ARM lacks a package from the list, the build skips it and
  lists it in `MISSING-PACKAGES.txt` and the release notes.

## Changelog

Highlights, newest first. The full history is in the git log.

- **Pen right click:** press and hold for a right click; the pen's
  Bluetooth button is mapped to a right click when it arrives.
- **Pen:** libinput ignored the pen because the driver gave its axes no
  resolution ("missing tablet capabilities: resolution"); the driver and a
  udev rule now set it. The pen no longer flickers out of range on the
  pen-ID frames the Lenovo firmware interleaves. It is enabled the Lenovo way
  (host command `0x7B 1`), and KWin rotates it with the screen, like touch.
  The BOE panel starts in the 120 Hz class by default (the pen does not scan
  at 165 Hz, and the class is fixed at power-on); GRUB offers 165 Hz without
  the pen as an extra entry.
- **Display:** BOE panel class on the kernel command line
  (`panel_novatek_nt36523.kirby_boe_class=165|144|120`); the stock "pen
  enable touch" panel command after display-on.
- **Power key:** a short press suspends, a long press powers off.
- **Sensors:** sensor hub bring-up (hexagonrpcd, libssc, iio-sensor-proxy),
  auto-rotation in Plasma and Hyprland, auto-brightness. Hyprland's manual
  rotate button and gesture were removed in favour of auto-rotation.
- **Login and lock screens:** landscape SDDM greeter with an on-screen
  keyboard; keyboard on the Plasma lock screen; English by default.
- **Hyprland:** Hyprland 0.57 Lua config, hyprgrass built in CI, pill-style
  bar, control centre, touch app drawer, wallpapers and transparency,
  keyboard drag fix.
- **Plasma:** sound, Bluetooth, Discover with Flathub.
- **Boot and USB:** A/B boot confirmation and USB-C host mode from ArmadaOS.
- **CI:** package-only builds, reuse of published packages, upload retries,
  image verification, local `check.sh`.

## Credits

- [ArmadaOS](https://github.com/ArmadaOS-Freedom/armadaos-freedom) and
  [armada-tb321fu](https://github.com/enij90/armada-tb321fu): kernel
  patches, device tree, UEFI loader, firmware, sound and sensor setup.
- [linux-lapis](https://github.com/Lenovo-Yoga-Tab-Plus/linux-lapis): notes
  on the Lenovo pen protocol.
- [Arch Linux ARM](https://archlinuxarm.org/), Hyprland, hyprgrass, KDE.
