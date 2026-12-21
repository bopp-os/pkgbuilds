#!/usr/bin/env bash
# Offline tests for vaur-review.sh (no network: vaur_match and vaur_format only).
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=vaur-review.sh
source "$here/vaur-review.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fails=0
check() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: got '$2' want '$3'"; fails=1; fi; }
has() { if [[ "$2" == *"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: '$3' not in: $2"; fails=1; fi; }
lacks() { if [[ "$2" != *"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: '$3' found in: $2"; fails=1; fi; }
repo() { # repo <dir> <PKGBUILD text> <.SRCINFO text>
  git init -q "$1" && printf '%s\n' "$2" > "$1/PKGBUILD" && printf '%s\n' "$3" > "$1/.SRCINFO"
  git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@t commit -qm x
}
head_of() { git -C "$1" rev-parse HEAD; }

repo "$tmp/aur" 'pkgver=1.0' 'aur srcinfo'
repo "$tmp/vsame" 'pkgver=1.0' 'regenerated srcinfo'
repo "$tmp/vnew" 'pkgver=0.9' 'regenerated srcinfo'
check "same files, .SRCINFO ignored" "$(vaur_match "$tmp/aur" "$tmp/vsame" "$(head_of "$tmp/vsame")")" same
check "different PKGBUILD" "$(vaur_match "$tmp/aur" "$tmp/vnew" "$(head_of "$tmp/vnew")")" differs
check "VAUR HEAD not the reviewed commit" "$(vaur_match "$tmp/aur" "$tmp/vsame" deadbeef)" unknown
check "no reviewed commit" "$(vaur_match "$tmp/aur" "$tmp/vsame" "")" unknown
check "no VAUR clone" "$(vaur_match "$tmp/aur" "$tmp/missing" x)" unknown

echo '{"Status":"safe","Score":2,"Version":"1.0-1","Findings":[]}' > "$tmp/safe.json"
out=$(vaur_format foo "$tmp/safe.json" same)
has "safe + same" "$out" "✅ rated safe (score 2/10) for these exact files (\`1.0-1\`)"
has "page link" "$out" "(https://vaur.butterfly.so/packages/foo)"
lacks "no findings block when none" "$out" '```'

out=$(vaur_format foo "$tmp/safe.json" differs)
has "differs says not reviewed" "$out" "⏳ this update is not reviewed yet. VAUR last reviewed \`1.0-1\` (rated safe (score 2/10))"

out=$(vaur_format foo "$tmp/safe.json" unknown)
has "unknown says unconfirmed" "$out" "could not confirm that review covers these exact files"

# Unsafe, with hostile finding text: no backticks, no "${", newlines flattened, inside a text block
jq -n '{Status:"unsafe",Score:4,Version:"3.3.1-1",Findings:["Runs as root","ping @someone ```break``` ${DIFF_OUTPUT}\nline2"]}' > "$tmp/unsafe.json"
out=$(vaur_format foo "$tmp/unsafe.json" same)
has "unsafe verdict" "$out" "⚠️ rated **unsafe** (score 4/10)"
has "findings in text block" "$out" $'```text\n- Runs as root\n- ping @someone'
check "only the block's own fences" "$(grep -c '```' <<< "$out")" 2
lacks "no \${ left" "$out" '${'
has "newline flattened" "$out" "DIFF_OUTPUT} line2"

# Odd values from VAUR are not passed through
echo '{"Status":"<b>","Score":"99999","Version":"1.0 <script>","Findings":null}' > "$tmp/odd.json"
out=$(vaur_format foo "$tmp/odd.json" same)
has "unknown status" "$out" "❔ not rated for these exact files (\`?\`)"
lacks "no odd score" "$out" "99999"

check "bad name skipped" "$(vaur_main 'x;rm' "$tmp/aur")" "**VAUR review:** ❔ skipped (unexpected package name)"

exit $fails
