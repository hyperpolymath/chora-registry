#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Placement step for the settings-class scheme. Reads the evidence file written
# by scripts/export-settings-evidence.sh and prints one proposal row per
# registered repo that has no settings-class placement yet. It writes nothing
# to the registry: the owner confirms a batch, then the placements are made.
#
#   scripts/propose-settings-class.sh settings-evidence.jsonl > proposals.tsv
#
# Columns: repo, proposed class, confidence (DECIDED|UNDECIDED), reason.
# Rules (strict; a near miss is UNDECIDED, never rounded to a class):
#   fork=true                                   -> third-party, DECIDED
#   fork=false, licence MPL-2.0, collaborators
#     readable and all in OWNER_LOGINS          -> sole-mpl, DECIDED
#   any collaborator in JOSHUA_LOGINS           -> UNDECIDED (shared-joshua needs the owner)
#   any collaborator outside OWNER_LOGINS       -> UNDECIDED (collaborative needs the owner)
#   anything missing, refused or conflicting    -> UNDECIDED with the reason
# OWNER_LOGINS / JOSHUA_LOGINS: space-separated gh logins (OWNER_LOGINS default: hyperpolymath).
# Set JOSHUA_LOGINS to the shared collaborator's login(s); empty means none is known.
# 007 never appears (A1).
set -euo pipefail
EVID="${1:?usage: $0 settings-evidence.jsonl}"
SEED="${SEED:-verisim/seed/chora-registry_praxis.deed}"
export OWNER_LOGINS="${OWNER_LOGINS:-hyperpolymath}" JOSHUA_LOGINS="${JOSHUA_LOGINS:-}"
# A placed repo, or an entry with :status gone (no repository, nothing to
# propose), counts as done.
awk '/^  \(repo :name /{n=$0; sub(/^.*:name "/,"",n); sub(/".*/,"",n); o=$0; sub(/^.*:owner "/,"",o); sub(/".*/,"",o); cur=o"/"n; if (/:status gone/) print cur; next}
     /scheme settings-class/{print cur}' "$SEED" | LC_ALL=C sort -u > "${TMPDIR:-/tmp}/placed.$$"
trap 'rm -f "${TMPDIR:-/tmp}/placed.$$"' EXIT
jq -r --rawfile placed "${TMPDIR:-/tmp}/placed.$$" '
  ($placed | split("\n") | map(select(length>0))) as $done
  | def ws(s): (env[s] // "") | split(" ") | map(select(length>0));
    ws("OWNER_LOGINS") as $own | ws("JOSHUA_LOGINS") as $jo
  | select(.repo | IN($done[]) | not) | select(.repo | test("/007$") | not)
  | . as $e
  | ([$e.collaborators[]?.login]) as $lg
  | (
      if $e.fork == true then ["third-party","DECIDED","fork flag true, parent " + ($e.parent // "unread")]
      elif $e.fork == null then ["-","UNDECIDED","repo metadata unreadable"]
      elif $e.collaborators == null then ["-","UNDECIDED","collaborators unreadable (" + $e.collaborators_status + ")"]
      elif ($lg | map(select(. as $l | $jo | index($l))) | length) > 0 then ["-","UNDECIDED","collaborator in JOSHUA_LOGINS: shared-joshua (and its AGPL) is the owner to rule"]
      elif ($lg | map(select(. as $l | $own | index($l) | not)) | length) > 0 then ["-","UNDECIDED","collaborators beyond the owner: " + (($lg | map(select(. as $l | $own | index($l) | not))) | join(",")) + "; collaborative is the owner to rule"]
      elif $e.licence != "MPL-2.0" then ["-","UNDECIDED","sole collaborator but licence is " + ($e.licence // "undetected") + ", not MPL-2.0"]
      else ["sole-mpl","DECIDED","not a fork, MPL-2.0 root LICENSE, collaborators " + ($lg | join(","))]
      end
    ) as $r
  | [$e.repo, $r[0], $r[1], $r[2] + (if $e.deed.purpose then "; deed purpose: " + $e.deed.purpose else "" end) + (if ($e.deed.not // []) | length > 0 then "; deed not: " + ($e.deed.not | join(" | ")) else "" end)]
  | @tsv' "$EVID" | LC_ALL=C sort
