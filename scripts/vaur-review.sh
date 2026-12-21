#!/usr/bin/env bash
# shellcheck disable=SC2016 # backticks in printf formats are literal Markdown
# vaur-review.sh — print Markdown for an upstream-update PR body: what VAUR (https://vaur.butterfly.so, an AUR mirror
# whose packages are screened by AI models, with a human gate for high-risk ones) says about the AUR package being
# synced, and whether that review covers the exact files this update brings in.
#
# Advisory only: it always exits 0, so a VAUR outage or verdict never blocks the update PR.
#
# Usage: vaur-review.sh <aur-pkgbase> <aur-clone-dir>
#   <aur-clone-dir> is the git clone of https://aur.archlinux.org/<aur-pkgbase>.git being synced.
#
# VAUR serves its own git copy of each package (same files, .SRCINFO regenerated, so commit ids differ from the AUR).
# "These exact files" means every file but .SRCINFO in VAUR's reviewed commit matches the AUR clone blob for blob.
# Can be sourced for the vaur_* functions (see test-vaur-review.sh).
set -uo pipefail

VAUR_URL=${VAUR_URL:-https://vaur.butterfly.so}

# Tracked files and blob ids of a git checkout's HEAD, minus .SRCINFO (VAUR regenerates it).
vaur_tree() { git -C "$1" ls-tree -r HEAD 2>/dev/null | grep -v $'\t\\.SRCINFO$'; }

# same | differs | unknown: does the VAUR checkout at <vaur-dir> hold the AUR files at <aur-dir>, and is it the commit
# the API reviewed (<reviewed-commit>)?
vaur_match() {
  local aur_dir=$1 vaur_dir=$2 reviewed=$3 head aur_tree
  head=$(git -C "$vaur_dir" rev-parse HEAD 2>/dev/null) || { echo unknown; return; }
  [[ -n "$reviewed" && "$head" == "$reviewed" ]] || { echo unknown; return; }
  aur_tree=$(vaur_tree "$aur_dir")
  [[ -n "$aur_tree" ]] || { echo unknown; return; }
  if [[ "$aur_tree" == "$(vaur_tree "$vaur_dir")" ]]; then echo same; else echo differs; fi
}

# Markdown for <pkgbase> from the VAUR API record in <json-file> and the vaur_match result.
# VAUR's text is untrusted: findings go inside a ```text block (no mentions, links or markup), stripped of control
# characters, backticks and "${" (the PR body later goes through sed/envsubst), at most 10 of 500 characters each.
vaur_format() {
  local name=$1 json=$2 match=$3 status score ver page icon verdict findings
  page="$VAUR_URL/packages/$name"
  status=$(jq -r '.Status // ""' "$json")
  score=$(jq -r '.Score // "" | tostring' "$json")
  ver=$(jq -r '.Version // "" | tostring' "$json")
  [[ "$status" == safe || "$status" == unsafe ]] || status=unrated
  [[ "$score" =~ ^[0-9]{1,2}$ ]] && score=" (score $score/10)" || score=""
  [[ "$ver" =~ ^[A-Za-z0-9._+:~-]{1,64}$ ]] || ver="?"
  case "$status" in
    safe) icon="✅"; verdict="rated safe$score" ;;
    unsafe) icon="⚠️"; verdict="rated **unsafe**$score" ;;
    *) icon="❔"; verdict="not rated" ;;
  esac
  case "$match" in
    same)
      printf '**VAUR review:** %s %s for these exact files (`%s`) · [VAUR page](%s) (AI-model review, advisory)\n' \
        "$icon" "$verdict" "$ver" "$page" ;;
    differs)
      printf '**VAUR review:** ⏳ this update is not reviewed yet. VAUR last reviewed `%s` (%s), which has different files. VAUR can lag the AUR by up to a day. · [VAUR page](%s)\n' \
        "$ver" "${verdict}" "$page" ;;
    *)
      printf '**VAUR review:** %s %s for `%s`; could not confirm that review covers these exact files · [VAUR page](%s) (AI-model review, advisory)\n' \
        "$icon" "$verdict" "$ver" "$page" ;;
  esac
  findings=$(jq -r '(.Findings // [])[:10][] | tostring | gsub("[[:cntrl:]`]"; " ") | gsub("\\$\\{"; "$ {") | .[0:500]' "$json" 2>/dev/null)
  if [[ -n "$findings" ]]; then
    printf '\nVAUR findings for `%s`:\n```text\n' "$ver"
    while IFS= read -r line; do printf -- '- %s\n' "$line"; done <<< "$findings"
    printf '```\n'
  fi
}

vaur_main() {
  local name=${1:-} aur_dir=${2:-} tmp code reviewed match=unknown
  if [[ ! "$name" =~ ^[a-z0-9@._+-]+$ ]]; then
    echo "**VAUR review:** ❔ skipped (unexpected package name)"
    return 0
  fi
  tmp=$(mktemp -d)
  code=$(curl -sS -m 30 -o "$tmp/api.json" -w '%{http_code}' "$VAUR_URL/api/packages/$name" 2>/dev/null) || code=000
  if [[ "$code" == 404 ]]; then
    echo "**VAUR review:** ➖ not listed on VAUR"
  elif [[ "$code" != 200 ]] || ! jq -e 'type == "object"' "$tmp/api.json" >/dev/null 2>&1; then
    echo "**VAUR review:** ❔ lookup failed (HTTP $code)"
  else
    reviewed=$(jq -r '.Commit // ""' "$tmp/api.json")
    # VAUR's git is dumb HTTP: no shallow clones. These repos are small; cap the time anyway.
    if [[ -n "$reviewed" ]] && timeout 180 git clone -q "$VAUR_URL/$name.git" "$tmp/vaur" >/dev/null 2>&1; then
      match=$(vaur_match "$aur_dir" "$tmp/vaur" "$reviewed")
    fi
    vaur_format "$name" "$tmp/api.json" "$match"
  fi
  rm -rf "$tmp"
  return 0
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  vaur_main "$@"
fi
