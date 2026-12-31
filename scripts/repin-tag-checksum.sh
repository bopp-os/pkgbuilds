#!/usr/bin/env bash
# repin-tag-checksum.sh — replace a stale checksum of an upstream's GitHub tag archive
# Usage: ./scripts/repin-tag-checksum.sh <package-dir>
#
# For packages whose PKGBUILD lives in the repository it packages: the PKGBUILD in a tag cannot contain the hash of that
# tag's own archive, so upstream releases with the previous version's sha256 and the build fails. This downloads the
# archive and writes its real sha256. The hash then only proves that the archive has not changed since the update PR was
# opened, so this is opt-in: it does nothing unless the package has a .upstream-repin-checksum file.
#
# The PKGBUILD must have exactly one source, a tag archive of the repository in .upstream-url, and one sha256sum;
# anything else in an opted-in package is an error. The PKGBUILD is read as text and never sourced (it comes from another
# repo and this runs with a token).
#
# Exit: 0 repinned, already right, or not opted in   1 error (PKGBUILD untouched)
# CURL overrides the curl command (used by the tests).
set -euo pipefail

dir=${1:?usage: $0 <package-dir>}
[[ -f "$dir/.upstream-repin-checksum" ]] || exit 0
pkgbuild="$dir/PKGBUILD"
die() { echo "repin-tag-checksum: $*" >&2; exit 1; }
[[ -f "$pkgbuild" ]] || die "no PKGBUILD in $dir"
[[ -f "$dir/.upstream-url" ]] || die "no .upstream-url in $dir"

upstream=$(tr -d '[:space:]' < "$dir/.upstream-url")
upstream=${upstream%/}
[[ "$upstream" =~ ^https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die "$upstream is not a GitHub repository"

pkgver=$(grep -m1 -E '^pkgver=' "$pkgbuild" | cut -d= -f2 | tr -d "\r\"' " || true)
pkgname=$(grep -m1 -E '^pkgname=' "$pkgbuild" | cut -d= -f2 | tr -d "\r\"' " || true)

source_line=$(grep -E '^source(_[a-z0-9_]+)?\+?=' "$pkgbuild" || true)
[[ "$source_line" =~ ^source=\([[:space:]]*[\"\']?([^\"\'[:space:]\)]+)[\"\']?[[:space:]]*\)[[:space:]]*$ ]] ||
  die "$pkgbuild does not have exactly one source on one line"
url=${BASH_REMATCH[1]#*::}
url=${url//\$\{pkgver\}/$pkgver}; url=${url//\$pkgver/$pkgver}
url=${url//\$\{pkgname\}/$pkgname}; url=${url//\$pkgname/$pkgname}
[[ "$pkgver" =~ ^[A-Za-z0-9_][A-Za-z0-9._+]*$ ]] || die "unusable pkgver in $pkgbuild"
# /archive/<ref> also serves branches, and commits of anyone's fork: accept only the tag of this very version, and
# download it as refs/tags/<tag> (the same bytes). If the short form ever means something else, the build rejects it.
tag=""
for t in "v$pkgver" "$pkgver"; do
  if [[ "$url" == "$upstream/archive/$t.tar.gz" || "$url" == "$upstream/archive/refs/tags/$t.tar.gz" ]]; then tag=$t; fi
done
[[ -n "$tag" ]] || die "source is not the archive of tag v$pkgver or $pkgver of $upstream"
url="$upstream/archive/refs/tags/$tag.tar.gz"

[[ $(grep -cE '^sha256sums' "$pkgbuild" || true) -eq 1 ]] || die "$pkgbuild does not have exactly one sha256sums line"
old=$(sed -nE "s/^sha256sums=\([[:space:]]*[\"']([0-9a-f]{64})[\"'][[:space:]]*\).*/\1/p" "$pkgbuild")
[[ -n "$old" ]] || die "$pkgbuild does not have exactly one sha256 checksum"

tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
"${CURL:-curl}" -fsSL --proto '=https' --proto-redir '=https' --retry 3 \
  --max-time 120 --max-filesize 200M -o "$tmp" "$url" || die "could not download $url"
[[ $(head -c 2 "$tmp" | od -An -tx1 | tr -d ' \n') == 1f8b ]] || die "$url is not a gzip archive"
new=$(sha256sum "$tmp" | cut -d' ' -f1)

if [[ "$new" == "$old" ]]; then echo "repin-tag-checksum: $url matches"; exit 0; fi
sed -i "/^sha256sums=/s/$old/$new/" "$pkgbuild"
echo "repin-tag-checksum: $url: sha256 $old -> $new"
