#!/usr/bin/env bash
# Look up what Arch Linux ARM (aarch64) really ships, before writing configs or
# package lists for it. Works on Windows Git Bash as well as Linux.
#
#   alarm-pkg.sh has PKG...          is each package in core/extra/alarm? (version)
#   alarm-pkg.sh files PKG [REGEX]   files the package installs (optionally filtered)
#   alarm-pkg.sh owner REGEX         which packages ship a file matching REGEX
#   alarm-pkg.sh get PKG PATH...     extract files from the package (to $CACHE/PKG/)
#
# Databases and packages are cached in $ALARM_PKG_CACHE (default
# ${TMPDIR:-/tmp}/alarm-pkg), refreshed when older than a day.
set -euo pipefail

MIRROR=${ALARM_MIRROR:-http://mirror.archlinuxarm.org/aarch64}
REPOS=${ALARM_REPOS:-"core extra alarm"}
CACHE=${ALARM_PKG_CACHE:-${TMPDIR:-/tmp}/alarm-pkg}
mkdir -p "$CACHE"

fresh() { [ -s "$1" ] && [ -z "$(find "$1" -mmin +1440 2>/dev/null)" ]; }

db() {   # db REPO KIND(db|files) -> extracted directory
    local repo=$1 kind=$2 dir="$CACHE/$1.$2"
    if ! fresh "$CACHE/$repo.$kind.tar.gz"; then
        curl -fsSL -o "$CACHE/$repo.$kind.tar.gz" "$MIRROR/$repo/$repo.$kind" ||
            { echo "cannot download $repo.$kind" >&2; return 1; }
        rm -rf "$dir"
    fi
    if [ ! -d "$dir" ]; then
        mkdir -p "$dir"
        (cd "$CACHE" && tar -xzf "$repo.$kind.tar.gz" -C "$repo.$kind")
    fi
    echo "$dir"
}

find_pkg() {   # find_pkg NAME -> "repo dir" of the package's db entry
    local repo dir e
    for repo in $REPOS; do
        dir=$(db "$repo" db) || continue
        for e in "$dir/$1"-[0-9]*; do
            [ -d "$e" ] || continue
            [ "$(sed -n '/^%NAME%$/{n;p;q}' "$e/desc")" = "$1" ] && { echo "$repo $e"; return 0; }
        done
    done
    return 1
}

field() { sed -n "/^%$2%\$/{n;p;q}" "$1/desc"; }

cmd=${1:-}; shift || true
case $cmd in
has)
    rc=0
    for p in "$@"; do
        if r=$(find_pkg "$p"); then
            set -- $r; echo "yes  $p $(field "$2" VERSION) ($1)"
        else
            echo "NO   $p (not in: $REPOS)"; rc=1
        fi
    done
    exit $rc ;;
files)
    r=$(find_pkg "$1") || { echo "no package $1" >&2; exit 1; }
    set -- $r "${2:-.}"
    fdir=$(db "$1" files)
    grep -E "$3" "$fdir/$(basename "$2")/files" | grep -v '^%FILES%$' ;;
owner)
    for repo in $REPOS; do
        fdir=$(db "$repo" files) || continue
        grep -lE "$1" "$fdir"/*/files 2>/dev/null | while read -r f; do
            echo "$(basename "$(dirname "$f")") ($repo): $(grep -E "$1" "$f" | head -3 | tr '\n' ' ')"
        done || true   # no match in this repo is fine
    done ;;
get)
    pkg=$1; shift
    r=$(find_pkg "$pkg") || { echo "no package $pkg" >&2; exit 1; }
    set -- $r "$@"
    repo=$1 entry=$2; shift 2
    fn=$(field "$entry" FILENAME)
    out="$CACHE/$pkg"; mkdir -p "$out"
    fresh "$CACHE/$fn" || curl -fsSL -o "$CACHE/$fn" "$MIRROR/$repo/$fn"
    # Relative paths: GNU tar on Windows treats "C:" as a remote host.
    (cd "$CACHE" && tar -xf "$fn" -C "$pkg" "$@")
    for p in "$@"; do echo "$out/$p"; done ;;
*)
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
