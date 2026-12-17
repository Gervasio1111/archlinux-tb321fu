#!/usr/bin/env bash
# Package the TB321FU kernel inputs from an armada-tb321fu checkout into
# armada-kernel-src.tar.gz (patches, series, config overrides, TB321FU DTS),
# then update its checksum and the kernel version in PKGBUILD.
#
# Usage: ./sync-from-armada.sh /path/to/armada-tb321fu
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
armada=${1:?usage: $0 /path/to/armada-tb321fu}
kdir="$armada/packages/kernel"

for f in BASE.env patches/series config/armada-kernel.config.overrides \
         dts/sm8650-lenovo-tb321fu.dts dts/sm8650-lenovo-tb321fu-csot.dts; do
    [ -e "$kdir/$f" ] || { echo "missing $kdir/$f" >&2; exit 1; }
done

version=$(. "$kdir/BASE.env"; echo "$VERSION")
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

mkdir -p "$stage/armada-kernel/dts" "$stage/armada-kernel/config"
cp -a "$kdir/BASE.env" "$kdir/PATCHES.md" "$stage/armada-kernel/"
cp -a "$kdir/patches" "$stage/armada-kernel/"
cp -a "$kdir/config/armada-kernel.config.overrides" "$stage/armada-kernel/config/"
# Only the TB321FU boards: the other boards' DTS and their .dts.patch edits are not built.
cp -a "$kdir"/dts/sm8650-lenovo-tb321fu*.dts "$stage/armada-kernel/dts/"

commit=$(git -C "$armada" rev-parse HEAD 2>/dev/null || echo unknown)
printf 'armada_commit=%s\nkernel_version=%s\n' "$commit" "$version" \
    > "$stage/armada-kernel/SOURCE"

out="$here/armada-kernel-src.tar.gz"
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime='2000-01-01 00:00Z' \
    -C "$stage" -cf - armada-kernel | gzip -n -9 > "$out"

sum=$(sha256sum "$out" | cut -d' ' -f1)
sed -i -E "s/^pkgver=.*/pkgver=${version}/" "$here/PKGBUILD"
sed -i -E "s/^_armada_src_sha256=.*/_armada_src_sha256='${sum}'/" "$here/PKGBUILD"

echo "armada-kernel-src.tar.gz: kernel ${version}, armada ${commit}"
echo "sha256 ${sum}"
echo "If the kernel version changed, update _linux_sha256 in PKGBUILD"
echo "(https://cdn.kernel.org/pub/linux/kernel/v${version%%.*}.x/sha256sums.asc) and reset pkgrel=1."
