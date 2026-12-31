#!/usr/bin/env bash
# Offline tests for repin-tag-checksum.sh, with a fake curl.
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
echo content | gzip -n > "$tmp/archive.gz"
GOOD=$(sha256sum "$tmp/archive.gz" | cut -d' ' -f1)
STALE=$(printf 'a%.0s' {1..64})
cat > "$tmp/curl" <<FAKE
#!/usr/bin/env bash
while [[ \$# -gt 1 ]]; do [[ "\$1" == -o ]] && out=\$2; shift; done
case "\$1" in
  https://github.com/up/demo/archive/refs/tags/v1.0.tar.gz) cp "$tmp/archive.gz" "\$out" ;;
  https://github.com/up/demo/archive/refs/tags/v2.0.tar.gz) echo "<html>" > "\$out" ;;
  *) exit 22 ;;
esac
FAKE
chmod +x "$tmp/curl"
fails=0
t() { # t <label> <want-rc> <want-sum> <pkgver> <source-line> <sums-line> [no-opt-in]
  local d="$tmp/pkg" rc=0
  rm -rf "$d"; mkdir "$d"
  printf 'https://github.com/up/demo\n' > "$d/.upstream-url"
  [[ -n "${7:-}" ]] || touch "$d/.upstream-repin-checksum"
  printf 'pkgname=demo\npkgver=%s\n%s\n%s\n' "$4" "$5" "$6" > "$d/PKGBUILD"
  CURL="$tmp/curl" bash "$here/repin-tag-checksum.sh" "$d" > /dev/null 2>&1 || rc=$?
  if [[ $rc == "$2" ]] && grep -qF -- "$3" "$d/PKGBUILD"; then echo "ok   $1"; else echo "FAIL $1 (rc $rc, want $2)"; fails=1; fi
}
# shellcheck disable=SC2016  # PKGBUILD text: the $ must stay literal
src='source=("$pkgname-$pkgver.tar.gz::https://github.com/up/demo/archive/v$pkgver.tar.gz")'
t "replaces a stale sum, keeps the comment" 0 "sha256sums=('$GOOD') # note" 1.0 "$src" "sha256sums=('$STALE') # note"
t "leaves a correct sum alone" 0 "sha256sums=('$GOOD')" 1.0 "$src" "sha256sums=('$GOOD')"
t "does nothing without the opt-in file" 0 "$STALE" 1.0 "$src" "sha256sums=('$STALE')" no
t "download fails: rc 1, untouched" 1 "$STALE" 9.9 "$src" "sha256sums=('$STALE')"
t "not an archive: rc 1, untouched" 1 "$STALE" 2.0 "$src" "sha256sums=('$STALE')"
t "another repository: rc 1, untouched" 1 "$STALE" 1.0 'source=("https://github.com/evil/demo/archive/v1.0.tar.gz")' "sha256sums=('$STALE')"
t "path tricks: rc 1, untouched" 1 "$STALE" 1.0 'source=("https://github.com/up/demo/archive/../../../evil/demo/archive/v1.0.tar.gz")' "sha256sums=('$STALE')"
t "a branch: rc 1, untouched" 1 "$STALE" 1.0 'source=("https://github.com/up/demo/archive/main.tar.gz")' "sha256sums=('$STALE')"
t "a commit (may be from a fork): rc 1, untouched" 1 "$STALE" 1.0 'source=("https://github.com/up/demo/archive/7a5a614ad4eb4db29bd4a33b598ab8213ff3a7fd.tar.gz")' "sha256sums=('$STALE')"
t "the tag of another version: rc 1, untouched" 1 "$STALE" 2.0 'source=("https://github.com/up/demo/archive/v1.0.tar.gz")' "sha256sums=('$STALE')"
t "odd pkgver: rc 1, untouched" 1 "$STALE" '1.0/../x' "$src" "sha256sums=('$STALE')"
t "several sources: rc 1, untouched" 1 "$STALE" 1.0 'source=("https://github.com/up/demo/archive/v1.0.tar.gz" "x.patch")' "sha256sums=('$STALE' '$STALE')"
t "an extra source array: rc 1, untouched" 1 "$STALE" 1.0 "$src"$'\nsource_x86_64=("https://example.com/x")' "sha256sums=('$STALE')"
t "SKIP is not replaced: rc 1" 1 "SKIP" 1.0 "$src" "sha256sums=('SKIP')"
exit $fails
