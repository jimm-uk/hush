#!/usr/bin/env bash
# shellcheck disable=SC2034  # out and w are read inside check's eval strings
# Where hush keeps its data: an older .hush/ in the repo is moved to the XDG
# folders without overwriting anything, those folders are private, and hush
# refuses to mount them. Needs no sbx or model. Run from the repo:
#   bash tests/test_paths.sh
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ! -e .hush ]] || { echo "SKIP paths: this copy already has a .hush/"; exit 0; }

t="$(mktemp -d)"
trap 'rm -rf "$t" .hush' EXIT
export XDG_DATA_HOME="$t/share" XDG_STATE_HOME="$t/state"
unset HUSH_AGENTS_HOME HUSH_WORKSPACE
data="$XDG_DATA_HOME/hush" state="$XDG_STATE_HOME/hush"
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
mode() { stat -f %Lp "$1" 2>/dev/null || stat -c %a "$1"; }

# An older layout, and one file already in the new place.
mkdir -p .hush/sessions/abc .hush/agents/skills/s .hush/venv "$data"
echo /old >.hush/approved
echo old-log >.hush/mlx.log
echo hi >.hush/agents/LEARNINGS.md
echo /new >"$data/approved"

out="$(./hush where 2>&1)"
check "where runs"                       '[[ $out == *"data     : "* ]]'
check "sessions moved"                   '[[ -d $data/sessions/abc && ! -e .hush/sessions ]]'
check "agent home moved"                 '[[ -f $data/agents/LEARNINGS.md && ! -e .hush/agents ]]'
check "log moved to state"               '[[ $(cat "$state/mlx.log") == old-log && ! -e .hush/mlx.log ]]'
check "existing approved not overwritten" '[[ $(cat "$data/approved") == /new && $(cat .hush/approved) == /old ]]'
check "warned about both copies"         '[[ $out == *"both"*"approved"* ]]'
check "venv left in place"               '[[ -d .hush/venv ]]'
check "data folder is private"           '[[ $(mode "$data") == 700 ]]'
check "state folder is private"          '[[ $(mode "$state") == 700 ]]'

out="$(./hush where 2>&1)"
check "second run moves nothing"         '[[ $out != *"moved"* ]]'

# Never mountable: the data and state folders, inside or around them.
for w in "$data" "$data/sessions" "$state" "$t"; do
  check "refuses to mount $w" '! HUSH_WORKSPACE="$w" ./hush where >/dev/null 2>&1'
done
mkdir -p "$t/project"
check "still mounts an ordinary folder"  'HUSH_WORKSPACE="$t/project" ./hush where >/dev/null 2>&1'

exit $fail
