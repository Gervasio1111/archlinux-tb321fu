#!/usr/bin/env bash
# Build the userdata (root filesystem) image for the Lenovo Legion Y700 2025
# (TB321FU): official Arch Linux ARM tarball + the tb321fu pacman repository
# built by build-packages.sh + the desktop packages.
# Adapted from ArchLinuxARM-Y700-TB321FU scripts/ci/build-rootfs-image.sh.
#
# Usage (as root, on aarch64): build-rootfs-image.sh
#
# Environment:
#   LOCAL_REPO_DIR      tb321fu repository from build-packages.sh (required)
#   TB321FU_REPO_URL    Server= written for the tb321fu repo on the device (empty: repo left out)
#   OUTPUT_DIR          default: out/rootfs
#   BOOT_EXPORT_DIR     where kernel, initramfs, DTBs and boot.conf are copied for
#                       build-super-image.sh, default: $OUTPUT_DIR/boot-export
#   ROOTFS_IMAGE_SIZE   default: 14G (grows to the whole partition on first boot)
#   ROOTFS_LABEL        default: ALARMROOTFS
#   HOSTNAME_NAME       default: y700
#   DEFAULT_USER_NAME   default: user (ALARM's "alarm" account, renamed)
#   DEFAULT_USER_PASSWORD default: user
#   ROOT_PASSWORD       empty (default) locks the root account
#   TZ_REGION           default: Europe/Lisbon
#   LANG_NAME           default: en_US.UTF-8
#   LOCALES             default: en_US.UTF-8 UTF-8 + pt_PT.UTF-8 UTF-8
#   KEYMAP / XKB_LAYOUT default: pt-latin1 / pt
#   PACKAGE_LIST        packages to install (missing ones are reported and skipped)
#   REMOVE_PACKAGES     default: linux-aarch64 linux-aarch64-headers
#   ENABLE_SERVICES     systemd units to enable
#   OVERLAY_DIR         optional directory copied over the rootfs at the end
#   OMARCHY_KEYRING_DIR default: scripts/ci/omarchy (Omarchy's signing keys;
#                       empty leaves the [omarchy] repository out)
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/../.." && pwd -P)
. "$SCRIPT_DIR/common.sh"
. "$SCRIPT_DIR/alarm-chroot.sh"

[ "$(id -u)" = 0 ] || ci_die "run as root"
[ "$(uname -m)" = aarch64 ] || ci_die "needs an aarch64 host"
for c in bsdtar mkfs.ext4 e2fsck rsync sha256sum; do ci_require_cmd "$c"; done

LOCAL_REPO_DIR=${LOCAL_REPO_DIR:?LOCAL_REPO_DIR is required}
LOCAL_REPO_DIR=$(ci_abs_path "$LOCAL_REPO_DIR")
[ -f "$LOCAL_REPO_DIR/tb321fu.db" ] || ci_die "no tb321fu.db in $LOCAL_REPO_DIR"
TB321FU_REPO_URL=${TB321FU_REPO_URL:-}
OUTPUT_DIR=$(ci_abs_path "${OUTPUT_DIR:-out/rootfs}")
BOOT_EXPORT_DIR=$(ci_abs_path "${BOOT_EXPORT_DIR:-$OUTPUT_DIR/boot-export}")
ROOTFS_IMAGE_SIZE=${ROOTFS_IMAGE_SIZE:-14G}
ROOTFS_LABEL=${ROOTFS_LABEL:-ALARMROOTFS}
HOSTNAME_NAME=${HOSTNAME_NAME:-y700}
DEFAULT_USER_NAME=${DEFAULT_USER_NAME:-user}
DEFAULT_USER_PASSWORD=${DEFAULT_USER_PASSWORD:-user}
ROOT_PASSWORD=${ROOT_PASSWORD:-}
TZ_REGION=${TZ_REGION:-Europe/Lisbon}
LANG_NAME=${LANG_NAME:-en_US.UTF-8}
LOCALES=${LOCALES:-$'en_US.UTF-8 UTF-8\npt_PT.UTF-8 UTF-8'}
KEYMAP=${KEYMAP:-pt-latin1}
XKB_LAYOUT=${XKB_LAYOUT:-pt}
REMOVE_PACKAGES=${REMOVE_PACKAGES:-linux-aarch64 linux-aarch64-headers}
PACKAGE_LIST=${PACKAGE_LIST:-linux-tb321fu firmware-tb321fu linuxkeyboard sudo networkmanager openssh}
ENABLE_SERVICES=${ENABLE_SERVICES:-NetworkManager sshd}
OVERLAY_DIR=${OVERLAY_DIR:-}
OMARCHY_KEYRING_DIR=${OMARCHY_KEYRING_DIR-$SCRIPT_DIR/omarchy}

mkdir -p "$OUTPUT_DIR"
work_dir=$(mktemp -d "$OUTPUT_DIR/.rootfs-build.XXXXXX")
rootfs_dir="$work_dir/rootfs"
rootfs_img="$OUTPUT_DIR/userdata.img"
mounted=0

cleanup() {
  set +e
  if [ "$mounted" = 1 ]; then
    mountpoint -q "$rootfs_dir/var/cache/tb321fu-repo" && umount "$rootfs_dir/var/cache/tb321fu-repo"
    alarm_umount "$rootfs_dir"
    mountpoint -q "$rootfs_dir" && umount "$rootfs_dir"
  fi
  rm -rf "$work_dir"
}
trap cleanup EXIT

ci_log "creating ext4 image $rootfs_img ($ROOTFS_IMAGE_SIZE)"
rm -f "$rootfs_img"
truncate -s "$ROOTFS_IMAGE_SIZE" "$rootfs_img"
mkfs.ext4 -F -L "$ROOTFS_LABEL" "$rootfs_img"
mkdir -p "$rootfs_dir"
mount -o loop "$rootfs_img" "$rootfs_dir"
mounted=1

alarm_unpack "${ALARM_TARBALL_CACHE:-$OUTPUT_DIR/alarm.tar.gz}" "$rootfs_dir"
alarm_mount "$rootfs_dir"
mkdir -p "$rootfs_dir/var/cache/tb321fu-repo"
mount --bind "$LOCAL_REPO_DIR" "$rootfs_dir/var/cache/tb321fu-repo"
alarm_init_pacman "$rootfs_dir"
if [ -n "${OMARCHY_KEYRING_DIR:-}" ]; then
  install -m644 "$OMARCHY_KEYRING_DIR/omarchy.gpg" "$OMARCHY_KEYRING_DIR/omarchy-trusted" "$rootfs_dir/root/"
fi

cat > "$rootfs_dir/root/provision.sh" <<'PROVISION'
#!/usr/bin/env bash
set -euo pipefail

# Local tb321fu repository, first so its packages win over same-named ones.
if ! grep -q '^\[tb321fu\]' /etc/pacman.conf; then
  sed -i '0,/^\[core\]/s//[tb321fu]\nSigLevel = Optional TrustAll\nServer = file:\/\/\/var\/cache\/tb321fu-repo\n\n[core]/' /etc/pacman.conf
fi
# Omarchy's aarch64 repository (https://omarchy.org), after the ALARM ones so
# hyprland stays ALARM's (hyprgrass and Hyprspace are built for it). Its
# signing keys (scripts/ci/omarchy, the omarchy-keyring package's) are trusted
# here; omarchy-keyring then keeps them current. omarchy-settings' initramfs
# and Limine drop-ins are for x86 installs, and sway (the greetd greeter
# Omarchy pulls in) is no session of its own: none of them are extracted.
if [ -f /root/omarchy.gpg ] && ! grep -q '^\[omarchy\]' /etc/pacman.conf; then
  printf '\n[omarchy]\nServer = https://pkgs.omarchy.org/stable/$arch\n' >> /etc/pacman.conf
  sed -i '0,/^\[options\]/s//[options]\nNoExtract = etc\/mkinitcpio.conf.d\/* etc\/initcpio\/* etc\/limine-entry-tool.d\/* usr\/share\/wayland-sessions\/sway.desktop/' /etc/pacman.conf
  pacman-key --add /root/omarchy.gpg
  while IFS=: read -r fpr _; do
    [ -n "$fpr" ] && pacman-key --lsign-key "$fpr"
  done < /root/omarchy-trusted
fi
rm -f /root/omarchy.gpg /root/omarchy-trusted
pacman -Sy --noconfirm

# The stock ALARM kernel is replaced by linux-tb321fu.
for p in $REMOVE_PACKAGES; do
  if pacman -Q "$p" >/dev/null 2>&1; then
    pacman -Rdd --noconfirm "$p"
  fi
done
rm -f /boot/Image /boot/Image.gz /boot/initramfs-linux.img /boot/initramfs-linux-fallback.img

# Report packages the repositories do not have (e.g. not built for aarch64)
# instead of failing the whole image on one of them.
want=()
missing=()
for p in $PACKAGE_LIST; do
  if pacman -Si "$p" >/dev/null 2>&1 || pacman -Sg "$p" >/dev/null 2>&1; then
    want+=("$p")
  else
    missing+=("$p")
  fi
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "WARNING: not in the repositories, skipped: ${missing[*]}" | tee /root/MISSING-PACKAGES.txt
fi
# omarchy-settings' install script locks under /run/lock, which a chroot lacks.
mkdir -p -m 0755 /run/lock
pacman -S --noconfirm --needed "${want[@]}"
pacman -Q omarchy-keyring >/dev/null 2>&1 && pacman-key --populate omarchy

# The initramfs built during the install was autodetected against the build
# host. Build a generic one; the first kernel update on the tablet autodetects.
mkinitcpio -p linux-tb321fu -S autodetect

for s in $ENABLE_SERVICES; do
  systemctl enable "$s" || echo "WARNING: could not enable $s"
done

# User: ALARM ships "alarm" (uid 1000). Rename it rather than add a second
# account, so the desktop user keeps uid 1000 and the login screen lists one.
if ! id -u "$DEFAULT_USER_NAME" >/dev/null 2>&1; then
  if id -u alarm >/dev/null 2>&1; then
    usermod -l "$DEFAULT_USER_NAME" -d "/home/$DEFAULT_USER_NAME" -m alarm
    getent group alarm >/dev/null && groupmod -n "$DEFAULT_USER_NAME" alarm
    usermod -c "$DEFAULT_USER_NAME" "$DEFAULT_USER_NAME"
  else
    useradd -m -s /bin/bash "$DEFAULT_USER_NAME"
  fi
fi
echo "$DEFAULT_USER_NAME:$DEFAULT_USER_PASSWORD" | chpasswd
for g in wheel video input audio; do
  getent group "$g" >/dev/null && usermod -aG "$g" "$DEFAULT_USER_NAME"
done
sed -i 's/^# *\(%wheel ALL=(ALL:ALL) ALL\)/\1/' /etc/sudoers
if [ -n "$ROOT_PASSWORD" ]; then
  echo "root:$ROOT_PASSWORD" | chpasswd
else
  passwd -l root
fi

printf '%s\n' "$HOSTNAME_NAME" > /etc/hostname
grep -q "127.0.1.1" /etc/hosts 2>/dev/null || printf '127.0.1.1\t%s\n' "$HOSTNAME_NAME" >> /etc/hosts
ln -sf "/usr/share/zoneinfo/$TZ_REGION" /etc/localtime
while IFS= read -r l; do
  [ -n "$l" ] && sed -i "s/^# *\($l\)/\1/" /etc/locale.gen
done <<< "$LOCALES"
locale-gen
printf 'LANG=%s\n' "$LANG_NAME" > /etc/locale.conf
printf 'KEYMAP=%s\n' "$KEYMAP" > /etc/vconsole.conf
mkdir -p /etc/X11/xorg.conf.d
cat > /etc/X11/xorg.conf.d/00-keyboard.conf <<EOF
Section "InputClass"
        Identifier "system-keyboard"
        MatchIsKeyboard "on"
        Option "XkbLayout" "$XKB_LAYOUT"
EndSection
EOF

# userdata is flashed smaller than the partition: grow it at boot.
cat > /etc/fstab <<'EOF'
PARTLABEL=userdata  /  ext4  rw,noatime,x-systemd.growfs  0 1
EOF

# SDDM: Wayland greeter (kwin) with KWin's on-screen keyboard
# (plasma-keyboard, as Armada's Plasma session uses), since the tablet has no
# keyboard. InputMethod= is cleared: SDDM's default, qtvirtualkeyboard, kept
# closing and reopening under KWin.
if pacman -Q sddm >/dev/null 2>&1; then
  pacman -Q plasma-keyboard >/dev/null 2>&1 ||
    echo "WARNING: plasma-keyboard missing, the login screen has no on-screen keyboard" >> /root/MISSING-PACKAGES.txt
  mkdir -p /etc/sddm.conf.d
  cat > /etc/sddm.conf.d/10-tb321fu.conf <<'EOF'
[General]
DisplayServer=wayland
InputMethod=
GreeterEnvironment=QT_WAYLAND_SHELL_INTEGRATION=layer-shell

[Wayland]
# Only Plasma and Omarchy (links in the overlay): hyprland.desktop stays for
# uwsm, which Omarchy's session starts through, but is no choice of its own.
SessionDir=/usr/local/share/tb321fu/wayland-sessions
CompositorCommand=kwin_wayland --drm --no-lockscreen --no-global-shortcuts --locale1 --inputmethod /usr/bin/plasma-keyboard

[Theme]
Current=breeze
EOF
  # Landscape greeter: the overlay's kwinoutputconfig-greeter.json (written by
  # KWin on the device, transform changed) is installed after the overlay.
fi

# On the device the tb321fu repository comes from the GitHub release, or is left out.
if [ -n "$TB321FU_REPO_URL" ]; then
  sed -i "s#^Server = file:///var/cache/tb321fu-repo#Server = $TB321FU_REPO_URL#" /etc/pacman.conf
else
  sed -i '/^\[tb321fu\]/,/^$/d' /etc/pacman.conf
fi

pacman -Scc --noconfirm >/dev/null || true
rm -rf /var/cache/pacman/pkg/*
rm -f /etc/machine-id
touch /etc/machine-id
rm -f /root/.bash_history "/home/$DEFAULT_USER_NAME/.bash_history"
rm -rf /tmp/* /root/provision.sh
PROVISION

ci_log "provisioning"
alarm_run "$rootfs_dir" \
  REMOVE_PACKAGES="$REMOVE_PACKAGES" PACKAGE_LIST="$PACKAGE_LIST" ENABLE_SERVICES="$ENABLE_SERVICES" \
  DEFAULT_USER_NAME="$DEFAULT_USER_NAME" DEFAULT_USER_PASSWORD="$DEFAULT_USER_PASSWORD" \
  ROOT_PASSWORD="$ROOT_PASSWORD" HOSTNAME_NAME="$HOSTNAME_NAME" TZ_REGION="$TZ_REGION" \
  LOCALES="$LOCALES" LANG_NAME="$LANG_NAME" KEYMAP="$KEYMAP" XKB_LAYOUT="$XKB_LAYOUT" \
  TB321FU_REPO_URL="$TB321FU_REPO_URL" \
  bash /root/provision.sh

if [ -n "$OVERLAY_DIR" ]; then
  ci_log "applying overlay $OVERLAY_DIR"
  rsync -aH --no-owner --no-group "$OVERLAY_DIR"/ "$rootfs_dir"/
  # Omarchy's Hyprland config in /etc/skel gets the tablet's additions.
  if [ -x "$rootfs_dir/usr/local/bin/tb321fu-omarchy-skel" ]; then
    alarm_run "$rootfs_dir" /usr/local/bin/tb321fu-omarchy-skel
  fi
  # The touch copy of Omarchy's dock; the pacman hook redoes it on upgrades.
  if [ -x "$rootfs_dir/usr/local/libexec/tb321fu/dock-touch" ]; then
    alarm_run "$rootfs_dir" /usr/local/libexec/tb321fu/dock-touch ||
      ci_log "WARNING: dock-touch failed, the image keeps Omarchy's own dock"
  fi
  # The user was made from ALARM's account before the packages and the
  # overlay filled /etc/skel (Omarchy's config included): give them all of it.
  if [ -d "$rootfs_dir/etc/skel" ]; then
    ids=$(awk -F: -v u="$DEFAULT_USER_NAME" '$1 == u { print $3 ":" $4 }' "$rootfs_dir/etc/passwd")
    [ -n "$ids" ] || ci_die "user $DEFAULT_USER_NAME not in the rootfs"
    rsync -aH --chown="$ids" "$rootfs_dir/etc/skel"/ "$rootfs_dir/home/$DEFAULT_USER_NAME"/
  fi
  # Landscape SDDM greeter: KWin's own output config for the sddm user.
  if [ -f "$rootfs_dir/usr/share/tb321fu/kwinoutputconfig-greeter.json" ]; then
    alarm_run "$rootfs_dir" install -D -m644 -o sddm -g sddm \
      /usr/share/tb321fu/kwinoutputconfig-greeter.json /var/lib/sddm/.config/kwinoutputconfig.json
  fi
  # Enable the overlay's own units (they did not exist during provisioning).
  for u in "$OVERLAY_DIR"/etc/systemd/system/*.service; do
    [ -e "$u" ] || continue
    case $u in *@.service) continue ;; esac  # templates start from udev
    alarm_run "$rootfs_dir" systemctl enable "$(basename "$u")"
  done
fi

ci_log "exporting the boot files to $BOOT_EXPORT_DIR"
rm -rf "$BOOT_EXPORT_DIR"
mkdir -p "$BOOT_EXPORT_DIR/boot" "$BOOT_EXPORT_DIR/etc/tb321fu" "$BOOT_EXPORT_DIR/usr/lib/modules"
cp -a "$rootfs_dir"/boot/vmlinuz-linux-tb321fu "$rootfs_dir"/boot/initramfs-linux-tb321fu.img "$BOOT_EXPORT_DIR/boot/"
cp -a "$rootfs_dir/etc/tb321fu/boot.conf" "$BOOT_EXPORT_DIR/etc/tb321fu/"
for d in "$rootfs_dir"/usr/lib/modules/*/; do
  [ "$(cat "${d}pkgbase" 2>/dev/null)" = linux-tb321fu ] || continue
  k=$(basename "$d")
  mkdir -p "$BOOT_EXPORT_DIR/usr/lib/modules/$k"
  cp -a "${d}pkgbase" "${d}dtb" "$BOOT_EXPORT_DIR/usr/lib/modules/$k/"
done
[ -f "$rootfs_dir/root/MISSING-PACKAGES.txt" ] && cp "$rootfs_dir/root/MISSING-PACKAGES.txt" "$OUTPUT_DIR/"

cat > "$rootfs_dir/BUILD-INFO.txt" <<INFO
generated=$(date -u -Iseconds)
distro=archlinuxarm
device=lenovo-tb321fu
alarm_tarball_url=$ALARM_TARBALL_URL
tb321fu_repo_url=$TB321FU_REPO_URL
default_user=$DEFAULT_USER_NAME
INFO
alarm_run "$rootfs_dir" pacman -Q > "$OUTPUT_DIR/packages.txt"

ci_log "verifying the rootfs"
overlay_units=""
[ -n "$OVERLAY_DIR" ] && for u in "$OVERLAY_DIR"/etc/systemd/system/*.service; do
  case $u in *@.service) continue ;; esac
  [ -e "$u" ] && overlay_units="$overlay_units $(basename "$u")"
done
install -m 0755 "$SCRIPT_DIR/verify-rootfs.sh" "$rootfs_dir/root/verify-rootfs.sh"
verify_rc=0
alarm_run "$rootfs_dir" DEFAULT_USER_NAME="$DEFAULT_USER_NAME" ENABLE_SERVICES="$ENABLE_SERVICES" \
  OVERLAY_UNITS="$overlay_units" bash /root/verify-rootfs.sh | tee "$OUTPUT_DIR/VERIFY.txt" || verify_rc=1
rm -f "$rootfs_dir/root/verify-rootfs.sh"
[ "$verify_rc" = 0 ] || ci_die "rootfs verification failed (see VERIFY ERROR lines above)"

alarm_run "$rootfs_dir" gpgconf --homedir /etc/pacman.d/gnupg --kill all || true
umount "$rootfs_dir/var/cache/tb321fu-repo"
alarm_umount "$rootfs_dir"
sync
if ! umount "$rootfs_dir"; then
  ci_log "rootfs still busy; processes using it:"
  fuser -vm "$rootfs_dir" 2>&1 || true
  sleep 5
  umount "$rootfs_dir"
fi
mounted=0
e2fsck -f -y "$rootfs_img" || [ $? -le 1 ]
ci_log "rootfs image ready: $rootfs_img"
