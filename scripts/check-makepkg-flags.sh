#!/usr/bin/env bash
# check-makepkg-flags.sh — fail if the effective makepkg configuration still builds for the build machine's own CPU.
# It is read the way makepkg reads it: makepkg.conf, its drop-ins, then the calling user's own makepkg.conf.
# Usage: check-makepkg-flags.sh   (MAKEPKG_CONF selects another configuration file, as for makepkg)
set -euo pipefail

# makepkg's own code is not written for set -eu. The markers prove that the whole configuration was read.
# shellcheck disable=SC2016  # the $ are meant for the inner shell
config=$(bash -c '
  source /usr/share/makepkg/util/config.sh && load_makepkg_config || exit 1
  for var in $(compgen -v); do
    [[ $var == BASH* ]] || declare -p "$var" 2>/dev/null
  done
  echo "=== end"') || config=
if [[ "$config" != *"=== end" || "$config" != *" CFLAGS="* ]]; then
  echo "::error::could not read the makepkg configuration"
  exit 1
fi

if native=$(grep -E -e '-m(arch|tune|cpu)=native|target-cpu=native' <<< "$config"); then
  echo "::error::makepkg would build for this machine's CPU (native); see scripts/makepkg-baseline.conf"
  echo "$native"
  exit 1
fi
echo "makepkg compiler flags:"
grep -E '^declare -[^ ]+ (C|CXX|RUST)FLAGS=' <<< "$config"
