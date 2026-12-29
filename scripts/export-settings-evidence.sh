#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Read-only evidence export for the settings-class placement step.
#
# Run it as the repository owner, on their own gh login:
#   scripts/export-settings-evidence.sh > settings-evidence.jsonl
# One row per registered repo, one JSON object per line, keys sorted and
# output compact (RFC 8785 JCS for this data: ASCII keys, strings, booleans,
# nulls; no floats). Rows are sorted by repo name, so a re-run diffs cleanly.
#
# Read-only: every call is `gh api -X GET`. No token is read, printed or
# written: gh holds the credential and this script never touches it. 007 is
# skipped by name (LICENCE-POLICY A1). Progress goes to stderr.
#
# Row: {repo, fork, parent, archived, private, licence,
#       collaborators:[{login,permission}] | null, collaborators_status,
#       deed:{path,purpose,not:[..]} | null}
# A field GitHub refused is null and the reason is in *_status; nothing is guessed.
set -euo pipefail
SEED="${SEED:-verisim/seed/chora-registry_praxis.deed}"
ONLY="${1:-}"   # optional: owner/name, to export one repo
command -v gh >/dev/null && command -v jq >/dev/null || { echo "needs gh and jq" >&2; exit 2; }

get() { gh api -X GET "$@" 2>/dev/null; }

list_repos() {
  # An entry with :status gone names no repository, so it has no evidence.
  grep -v ':status gone' "$SEED" |
    sed -n 's/^ *(repo :name "\([^"]*\)" :owner "\([^"]*\)".*/\2\/\1/p' |
    grep -v -E '^[^/]*/007$' | LC_ALL=C sort -u
}

deed_of() {  # $1=owner/name -> JSON object or null
  local r="$1" path body
  path=$(get "repos/$r/contents" --jq '[.[]|select(.type=="file" and (.name|endswith("_chora.deed")))|.path][0] // empty') || path=""
  [ -n "$path" ] || { echo null; return; }
  body=$(get "repos/$r/contents/$path" --jq '.content' | tr -d '\n' | base64 -d 2>/dev/null) || { echo null; return; }
  jq -cn --arg path "$path" --arg body "$body" '
    { path:$path,
      purpose: ($body | capture(":purpose \"(?<p>[^\"]*)\"").p? // null),
      not: ( ($body | capture(":not \\((?<n>[^)]*)\\)").n? // "") | [scan("\"([^\"]*)\"") | .[0]] ) }'
}

row() {
  local r="$1" meta cst collab deed
  meta=$(get "repos/$r" --jq '{fork:.fork, parent:(.parent.full_name // null), archived:.archived, private:.private, licence:(.license.spdx_id // null)}') ||
    { jq -cnS --arg r "$r" '{repo:$r,fork:null,parent:null,archived:null,private:null,licence:null,collaborators:null,collaborators_status:"repo unreadable",deed:null}'; return; }
  if collab=$(get "repos/$r/collaborators?per_page=100" --paginate --jq '.[]|{login:.login,permission:.role_name}' | jq -cs 'sort_by(.login)'); then cst=ok
  else collab=null; cst="refused"; fi
  deed=$(deed_of "$r")
  jq -cnS --arg r "$r" --argjson m "$meta" --argjson c "${collab:-null}" --arg s "$cst" --argjson d "$deed" \
    '$m + {repo:$r, collaborators:$c, collaborators_status:$s, deed:$d}'
}

if [ -n "$ONLY" ]; then list=$ONLY; else list=$(list_repos); fi
n=0; total=$(printf '%s\n' "$list" | wc -l)
printf '%s\n' "$list" | while read -r r; do
  n=$((n+1)); echo "[$n/$total] $r" >&2
  row "$r"
done | LC_ALL=C sort
