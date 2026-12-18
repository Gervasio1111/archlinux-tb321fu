#!/usr/bin/env bash
# Static checks for this repository: run before every commit/push (also the
# first CI step). Catches syntax errors, broken JSON/YAML/Lua, missing exec
# bits and configs left in a format the shipped program no longer reads.
#
# Usage: scripts/check.sh        (from anywhere; exit 1 on any error)
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

errors=0
err()  { echo "ERROR: $*" >&2; errors=$((errors + 1)); }
ok()   { echo "ok    $*"; }
have() { command -v "$1" >/dev/null 2>&1; }
PY=""   # first python that really runs (Windows has a python3 Store stub)
for c in python3 python; do
    have "$c" && "$c" -c 'import sys' >/dev/null 2>&1 && { PY=$c; break; }
done

# 1. Shell syntax: CI scripts, PKGBUILDs, helper scripts, overlay scripts.
mapfile -t shells < <(
    { ls scripts/*.sh scripts/ci/*.sh scripts/tools/*.sh pkgbuilds/*/PKGBUILD 2>/dev/null
      ls pkgbuilds/linux-tb321fu/tb321fu-boot-sync pkgbuilds/linux-tb321fu/sync-from-armada.sh 2>/dev/null
      find rootfs-overlay -type f \( -path '*/bin/*' -o -path '*/libexec/*' \) ! -name README ! -path '*/__pycache__/*' 2>/dev/null
    } | sort -u)
# Overlay tools in Python are byte-compiled in memory instead (no __pycache__).
sh_files=() py_files=()
for f in "${shells[@]}"; do
    if head -n1 "$f" | grep -q '^#!.*python'; then py_files+=("$f"); continue; fi
    head -n1 "$f" | grep -q '^#!.*\(bash\|sh\)' || [[ $f == */PKGBUILD ]] || continue
    sh_files+=("$f")
    bash -n "$f" 2>/tmp/check.$$ && ok "bash -n $f" || err "bash -n $f: $(cat /tmp/check.$$)"
done
rm -f /tmp/check.$$
shells=("${sh_files[@]}")
for f in "${py_files[@]}"; do
    if [ -z "$PY" ]; then echo "skip  python $f (no python; CI checks it)"; continue; fi
    "$PY" -c 'import sys; compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")' "$f" \
        2>/tmp/check.$$ && ok "python $f" || err "python $f: $(cat /tmp/check.$$)"
done
rm -f /tmp/check.$$
if have shellcheck; then
    shellcheck -s bash -S error "${shells[@]}" && ok "shellcheck (errors only)" || err "shellcheck"
fi

# 2. Exec bits as git records them (Windows checkouts lose them otherwise).
if git rev-parse --git-dir >/dev/null 2>&1; then
    while read -r mode _ _ path; do
        case $path in
            scripts/*.sh|scripts/*/*.sh|rootfs-overlay/*/bin/*|rootfs-overlay/*/libexec/*/*|pkgbuilds/linux-tb321fu/tb321fu-boot-sync)
                [[ $path == */README ]] && continue
                [ "$mode" = 100755 ] || err "not executable in git: $path (git update-index --chmod=+x $path)";;
        esac
    done < <(git ls-files -s)
    ok "exec bits"
fi

# 3. YAML, JSON and JSONC.
if [ -n "$PY" ]; then
    "$PY" - <<'EOF' || errors=$((errors + 1))
import glob, json, re, sys
bad = 0
try:
    import yaml
    for f in glob.glob('.github/workflows/*.yml'):
        try:
            yaml.safe_load(open(f, encoding='utf-8')); print('ok    yaml', f)
        except Exception as e:
            print('ERROR: yaml', f, e, file=sys.stderr); bad += 1
except ImportError:
    print('skip  yaml (no PyYAML)')
for f in glob.glob('rootfs-overlay/**/*.json*', recursive=True):
    s = open(f, encoding='utf-8').read()
    if f.endswith('.jsonc') or 'waybar/config' in f:
        s = re.sub(r'^\s*//.*$', '', s, flags=re.M)
    try:
        json.loads(s); print('ok    json', f)
    except Exception as e:
        print('ERROR: json', f, e, file=sys.stderr); bad += 1
sys.exit(1 if bad else 0)
EOF
else
    echo "skip  yaml/json (no python)"
fi

# 4. Lua syntax (Hyprland 0.57+ config).
luac=$(command -v luac5.4 || command -v luac || true)
for f in $(find rootfs-overlay -name '*.lua' 2>/dev/null); do
    if [ -n "$luac" ]; then
        "$luac" -p "$f" && ok "luac -p $f" || err "lua syntax: $f"
    else
        echo "skip  lua $f (no luac; CI checks it)"
    fi
done

# 5. Configs in a format the shipped program no longer reads.
[ -f rootfs-overlay/etc/skel/.config/hypr/hyprland.conf ] &&
    err "hyprland.conf: Hyprland 0.57+ reads hyprland.lua only (the .conf is ignored)"
grep -rn --include='*' -E 'hyprctl (keyword|dispatch (dpms|killactive|exec|workspace) )' rootfs-overlay 2>/dev/null &&
    err "old hyprctl syntax above: Hyprland 0.57 dispatches Lua (hyprctl dispatch 'hl.dsp....')"
grep -rn -E '^\s*(exec-once|bind[a-z]*|hyprgrass-bind)\s*=' rootfs-overlay/etc/skel/.config/hypr 2>/dev/null &&
    err "hyprlang keywords above in the Hyprland config: use the Lua API"

# 6. Workflow: every script it calls exists.
for s in $(grep -oE 'scripts/[A-Za-z0-9_./-]+\.sh' .github/workflows/*.yml | cut -d: -f2 | sort -u); do
    [ -f "$s" ] || err "workflow calls missing $s"
done

echo
if [ "$errors" -gt 0 ]; then echo "check.sh: $errors error(s)"; exit 1; fi
echo "check.sh: all checks passed"
