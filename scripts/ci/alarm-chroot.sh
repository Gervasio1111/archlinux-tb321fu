#!/usr/bin/env bash
# Helpers to unpack the official Arch Linux ARM aarch64 tarball and run commands
# in it. Needs root and an aarch64 host (GitHub ubuntu-24.04-arm runner).
# shellcheck shell=bash

ALARM_TARBALL_URL=${ALARM_TARBALL_URL:-http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz}

# alarm_unpack TARBALL_CACHE DEST
alarm_unpack() {
  local cache=$1 dest=$2
  if [ ! -s "$cache" ]; then
    mkdir -p "$(dirname "$cache")"
    ci_log "downloading $ALARM_TARBALL_URL"
    ci_download "$ALARM_TARBALL_URL" "$cache"
  fi
  mkdir -p "$dest"
  ci_log "unpacking Arch Linux ARM into $dest"
  # bsdtar keeps the xattrs/capabilities the tarball carries (ALARM's own instructions).
  bsdtar -xpf "$cache" -C "$dest"
}

# alarm_mount ROOT: bind the virtual filesystems and give the chroot working DNS.
alarm_mount() {
  local root=$1
  # pacman checks free space per mount point and fails ("could not determine
  # cachedir mount point") when the chroot root is not one, so make it one,
  # as arch-chroot does.
  if ! mountpoint -q "$root"; then
    mount --bind "$root" "$root"
    touch "$root/.alarm-selfbind"
  fi
  mount --bind /dev "$root/dev"
  mount --bind /dev/pts "$root/dev/pts"
  mount -t proc proc "$root/proc"
  mount -t sysfs sysfs "$root/sys"
  mount -t tmpfs tmpfs "$root/run"
  mkdir -p "$root/run/lock"
  rm -f "$root/etc/resolv.conf"
  if [ -s /run/systemd/resolve/resolv.conf ]; then
    cp /run/systemd/resolve/resolv.conf "$root/etc/resolv.conf"
  else
    printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$root/etc/resolv.conf"
  fi
}

# alarm_umount ROOT
# alarm_kill ROOT: stop the processes left running in the chroot (gpg-agent and
# keyboxd from pacman-key, mostly), which would keep its filesystem busy.
alarm_kill() {
  local root real p pids sig
  real=$(readlink -f "$1")
  for sig in TERM KILL; do
    pids=""
    for p in /proc/[0-9]*; do
      [ "$(readlink "$p/root" 2>/dev/null)" = "$real" ] && pids="$pids ${p#/proc/}"
    done
    [ -n "$pids" ] || return 0
    ci_log "stopping processes left in the chroot ($sig):$pids"
    # shellcheck disable=SC2086
    kill -s "$sig" $pids 2>/dev/null || true
    sleep 2
  done
}

alarm_umount() {
  local root=$1 p
  alarm_kill "$root"
  for p in run sys proc dev/pts dev; do
    mountpoint -q "$root/$p" && umount -l "$root/$p"
  done
  if [ -e "$root/.alarm-selfbind" ]; then
    rm -f "$root/.alarm-selfbind"
    umount -l "$root"
  fi
  return 0
}

# alarm_run ROOT CMD...: run a command in the chroot with a clean environment.
alarm_run() {
  local root=$1
  shift
  chroot "$root" /usr/bin/env -i \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/bin \
    HOME=/root LANG=C.UTF-8 TERM=dumb \
    "$@"
}

# alarm_init_pacman ROOT: keyring and a full upgrade (the tarball is not current).
alarm_init_pacman() {
  local root=$1
  alarm_run "$root" bash -euo pipefail -c '
    pacman-key --init
    pacman-key --populate archlinuxarm
    sed -i "s/^#\?ParallelDownloads.*/ParallelDownloads = 8/" /etc/pacman.conf
    pacman -Syu --noconfirm
  '
}
