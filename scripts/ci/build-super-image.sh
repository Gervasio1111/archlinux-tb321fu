#!/usr/bin/env bash
# Build super.img: the 256 MiB FAT the TB321FU's UEFI loader (boot_a) runs GRUB
# from, holding the kernel, initramfs, DTBs and grub.cfg.
#
# GRUB itself (EFI/BOOT and boot/grub/arm64-efi) is taken from a template FAT,
# by default Armada's released super.img, which pairs with Armada's boot.img.
# This is the layout armada-tb321fu tb321fu/mk-install-images.sh writes.
#
# Usage (as root): build-super-image.sh TEMPLATE_SUPER(path|URL) BOOT_EXPORT_DIR OUT_IMAGE
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/../.." && pwd -P)
. "$SCRIPT_DIR/common.sh"

[ "$(id -u)" = 0 ] || ci_die "run as root (losetup/mount)"
[ $# -eq 3 ] || ci_die "usage: $0 TEMPLATE_SUPER BOOT_EXPORT_DIR OUT_IMAGE"
for c in mkfs.vfat mcopy mmd mdir mtype losetup; do ci_require_cmd "$c"; done
TEMPLATE=$1
BOOT_EXPORT_DIR=$(ci_abs_path "$2")
OUT=$(ci_abs_path "$3")
SYNC="$REPO_ROOT/pkgbuilds/linux-tb321fu/tb321fu-boot-sync"
export MTOOLS_SKIP_CHECK=1

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

ci_download "$TEMPLATE" "$work/template.img"
mdir -i "$work/template.img" ::/EFI/BOOT >/dev/null || ci_die "template has no EFI/BOOT"
mdir -i "$work/template.img" ::/boot/grub/arm64-efi >/dev/null || ci_die "template has no boot/grub/arm64-efi"

ci_log "extracting GRUB from the template"
mkdir -p "$work/tpl/EFI" "$work/tpl/boot/grub"
mcopy -s -n -i "$work/template.img" ::/EFI/BOOT "$work/tpl/EFI/"
mcopy -s -n -i "$work/template.img" ::/boot/grub/arm64-efi "$work/tpl/boot/grub/"
mcopy -s -n -i "$work/template.img" ::/boot/grub/fonts "$work/tpl/boot/grub/" 2>/dev/null || true
# The template's EFI/BOOT/grub.cfg belongs to the template's OS: GRUB is sent to
# /boot/grub/grub.cfg, which tb321fu-boot-sync writes.
echo 'configfile /boot/grub/grub.cfg' > "$work/tpl/EFI/BOOT/grub.cfg"
touch "$work/tpl/boot/grub/grub.cfg"

ci_log "creating $OUT"
rm -f "$OUT"
truncate -s 256M "$OUT"
mkfs.vfat -F 32 -S 512 -n Y700BOOT "$OUT" >/dev/null
mmd -i "$OUT" ::/EFI ::/boot ::/boot/grub
mcopy -s -i "$OUT" "$work/tpl/EFI/BOOT" ::/EFI/
mcopy -s -i "$OUT" "$work/tpl/boot/grub/"* ::/boot/grub/

ci_log "copying kernel, initramfs and DTBs (tb321fu-boot-sync)"
BOOT_ROOT="$BOOT_EXPORT_DIR" SUPER="$OUT" MNT="$work/mnt" REQUIRE_SUPER=1 bash "$SYNC"

# An image without a kernel would boot to a GRUB prompt: fail the build instead.
cur=$(mtype -i "$OUT" ::/.current 2>/dev/null) || ci_die "no .current slot in $OUT"
for f in "Image-$cur" "initrd-$cur.img" "dtb-$cur.dtb" "dtb-$cur-csot.dtb"; do
  mdir -i "$OUT" "::/$f" >/dev/null 2>&1 || ci_die "$f missing from $OUT"
done
mtype -i "$OUT" ::/boot/grub/grub.cfg | grep -q "Image-$cur" || ci_die "grub.cfg does not boot Image-$cur"

mdir -i "$OUT" ::/ | sed 's/^/  /'
mcopy -i "$OUT" ::/boot/grub/grub.cfg - | sed 's/^/  | /'
ci_log "super image ready: $OUT"
