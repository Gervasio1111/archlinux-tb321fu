#!/usr/bin/env bash
# Build the pkgbuilds/ packages in a clean Arch Linux ARM chroot and make a
# pacman repository ("tb321fu") from them.
#
# Usage (as root, on aarch64): build-packages.sh OUT_REPO_DIR [PACKAGE...]
# Default packages, in build order: firmware-tb321fu linux-tb321fu linuxkeyboard hyprgrass hyprspace libssc hexagonrpc
#
# Environment: WORK_DIR (default: out/work), ALARM_TARBALL_URL, REPO_NAME (tb321fu),
#   BASE_REPO_DIR: an existing repository (the published release); its packages
#   that are not rebuilt now are kept, so building one package keeps the rest.
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/../.." && pwd -P)
. "$SCRIPT_DIR/common.sh"
. "$SCRIPT_DIR/alarm-chroot.sh"

[ "$(id -u)" = 0 ] || ci_die "run as root"
[ "$(uname -m)" = aarch64 ] || ci_die "needs an aarch64 host"
OUT=${1:?usage: $0 OUT_REPO_DIR [PACKAGE...]}
shift
PACKAGES=("$@")
[ "${#PACKAGES[@]}" -gt 0 ] || PACKAGES=(firmware-tb321fu linux-tb321fu linuxkeyboard hyprgrass hyprspace libssc hexagonrpc)
WORK_DIR=${WORK_DIR:-$REPO_ROOT/out/work}
REPO_NAME=${REPO_NAME:-tb321fu}

ci_require_cmd bsdtar
mkdir -p "$WORK_DIR" "$OUT"
OUT=$(ci_abs_path "$OUT")
root="$WORK_DIR/buildroot"

cleanup() { alarm_umount "$root"; }
trap cleanup EXIT

rm -rf "$root"
alarm_unpack "$WORK_DIR/alarm.tar.gz" "$root"
alarm_mount "$root"
alarm_init_pacman "$root"

ci_log "preparing the build user"
alarm_run "$root" bash -euo pipefail -c '
  pacman -S --noconfirm --needed base-devel git
  id builder >/dev/null 2>&1 || useradd -m -s /bin/bash builder
  echo "builder ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/builder
  chmod 0440 /etc/sudoers.d/builder
  sed -i "s/^#\?MAKEFLAGS=.*/MAKEFLAGS=\"-j$(nproc)\"/" /etc/makepkg.conf
  sed -i "s/^PKGEXT=.*/PKGEXT=\".pkg.tar.zst\"/" /etc/makepkg.conf
'

# The PKGBUILDs find their sources relative to the repository layout
# (linuxkeyboard reads ../../linuxkeyboard), so copy both trees side by side.
src="$root/home/builder/src"
rm -rf "$src"
mkdir -p "$src"
rsync -a --delete "$REPO_ROOT/pkgbuilds" "$REPO_ROOT/linuxkeyboard" "$src/"
alarm_run "$root" chown -R builder:builder /home/builder/src

for pkg in "${PACKAGES[@]}"; do
  [ -f "$src/pkgbuilds/$pkg/PKGBUILD" ] || ci_die "no PKGBUILD for $pkg"
  ci_log "building $pkg"
  alarm_run "$root" su builder -c \
    "cd ~/src/pkgbuilds/$pkg && makepkg --syncdeps --noconfirm --cleanbuild --force"
done

ci_log "creating the $REPO_NAME repository"
repo="$root/home/builder/repo"
rm -rf "$repo"
mkdir -p "$repo"
for pkg in "${PACKAGES[@]}"; do
  cp -a "$src/pkgbuilds/$pkg"/*.pkg.tar.zst "$repo/"
done
pkgname_of() { basename "$1" | sed -E 's/-[^-]+-[^-]+-[^-]+\.pkg\.tar\.zst$//'; }
if [ -n "${BASE_REPO_DIR:-}" ] && [ -d "$BASE_REPO_DIR" ]; then
  built=" "
  for f in "$repo"/*.pkg.tar.zst; do built="$built$(pkgname_of "$f") "; done
  for f in "$BASE_REPO_DIR"/*.pkg.tar.zst; do
    [ -e "$f" ] || continue
    case $built in *" $(pkgname_of "$f") "*) continue;; esac
    ci_log "keeping $(basename "$f") from the published repository"
    cp -a "$f" "$repo/"
  done
fi
alarm_run "$root" bash -euo pipefail -c "cd /home/builder/repo && repo-add --new $REPO_NAME.db.tar.gz *.pkg.tar.zst"

# GitHub release assets cannot be symlinks: ship real copies of the db files.
rm -rf "${OUT:?}"/*
cp -a "$repo"/*.pkg.tar.zst "$OUT/"
cp -L "$repo/$REPO_NAME.db.tar.gz" "$OUT/$REPO_NAME.db"
cp -L "$repo/$REPO_NAME.files.tar.gz" "$OUT/$REPO_NAME.files"
cp -L "$repo/$REPO_NAME.db.tar.gz" "$repo/$REPO_NAME.files.tar.gz" "$OUT/"
(cd "$OUT" && sha256sum -- * > SHA256SUMS)
ls -lh "$OUT"
ci_log "repository ready in $OUT"
