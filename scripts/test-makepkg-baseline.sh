#!/usr/bin/env bash
# Offline tests for makepkg-baseline.conf and check-makepkg-flags.sh, on a copy of a makepkg configuration.
# Needs pacman's makepkg. Usage: test-makepkg-baseline.sh [<makepkg.conf>]   (default /etc/makepkg.conf, with its drop-ins)
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
src=${1:-/etc/makepkg.conf}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export MAKEPKG_CONF="$tmp/makepkg.conf"
fails=0
result() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else printf 'FAIL %s\n  got:  %s\n  want: %s\n' "$1" "$2" "$3"; fails=1; fi; }
reset() { rm -rf "$tmp"/makepkg.conf*; cp "$src" "$MAKEPKG_CONF"; mkdir "$MAKEPKG_CONF.d"; cp "$src".d/*.conf "$MAKEPKG_CONF.d/" 2>/dev/null; }
baseline() { cp "$here/makepkg-baseline.conf" "$MAKEPKG_CONF.d/zz-boppos-baseline.conf"; }
check() { bash "$here/check-makepkg-flags.sh" > "$tmp/out" 2>&1; echo $?; }
# shellcheck disable=SC2016  # the $ are meant for the inner shell
flags() { bash -c 'source /usr/share/makepkg/util/config.sh; load_makepkg_config; for v in $(compgen -v); do [[ $v == *FLAGS ]] && echo "$v=${!v}"; done'; }

# The given configuration, plus native flags so the tests mean something even if it has none.
reset
printf '%s\n' 'CFLAGS+=" -march=native"' 'CXXFLAGS+=" -mtune=native"' > "$MAKEPKG_CONF.d/t1.conf"
printf '%s\n' 'RUSTFLAGS+=" -Ctarget-cpu=native"' > "$MAKEPKG_CONF.d/t2.conf"
result "native flags are refused" "$(check)" 1
before=$(flags)
baseline
result "the baseline passes the check" "$(check)" 0
want=$(sed -e 's/-march=native/-march=x86-64-v3/g' -e 's/-mtune=native/-mtune=generic/g' -e 's/target-cpu=native/target-cpu=x86-64-v3/g' <<< "$before")
result "only the native flags change" "$(flags)" "$want"

reset; baseline
echo 'ODDFLAGS="-O2 -march=native"' > "$MAKEPKG_CONF.d/a.conf"
result "native in a variable the baseline does not know: refused" "$(check)" 1
reset; baseline
echo 'CFLAGS+=" -march=native"' > "$MAKEPKG_CONF.d/zzz.conf"
result "native added after the baseline: refused" "$(check)" 1
rm "$MAKEPKG_CONF"
result "unreadable configuration: refused" "$(check)" 1
exit $fails
