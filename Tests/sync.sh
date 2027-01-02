#!/bin/bash
# On a simulated iPad: syncs with the real service, goes in and out of a split, lets an extension open pages, and shows the newer views.
set -euo pipefail
cd "$(dirname "$0")/.."
source Tests/common.sh
work=$(mktemp -d)
LINDERO_DATA=$work python3 -I -u server/server.py & 
python3 -m http.server 8099 --directory Tests/site > /dev/null 2>&1 &
trap 'kill %1 %2' EXIT
failed=0
fail() { echo "FAILED $1"; failed=1; }

xcrun simctl launch "$device" $id
sleep 10
folder=$(folder)
log="$folder/Extensions/log.txt"
shot=40
show() { # view, seconds
    xcrun simctl terminate "$device" $id 2> /dev/null || true
    [ -n "${3:-}" ] || sed -e 's/"isTabListPinned":true/"isTabListPinned":false/' Tests/state.json > "$folder/state.json"
    rm -f "$log"
    SIMCTL_CHILD_LINDERO_SHOW=$1 xcrun simctl launch "$device" $id
    sleep "$2"
    xcrun simctl io "$device" screenshot "build/shots/$shot-${1%%:*}.png"
    shot=$((shot + 1))
    alive || { echo "Closed by itself showing ${1%%:*}"; crashes; exit 1; }
}

# Syncing
for _ in $(seq 60); do curl -sf -m 5 http://127.0.0.1:8790/health && break; sleep 1; done
code=$(node Tests/pad.mjs make)
show "sync:$code" 30
grep SYNC "$log" || fail "no answer about syncing"
node Tests/pad.mjs check "$code" "$folder/state.json" first || fail "the iPad didn't get the workspace"
node Tests/pad.mjs change "$code"
sleep 12
node Tests/pad.mjs check "$code" "$folder/state.json" second || fail "a change didn't arrive while the app was open"
xcrun simctl terminate "$device" $id
node Tests/pad.mjs local "$code" "$folder/state.json"
show synced 25 keep
node Tests/pad.mjs check "$code" "$folder/state.json" third || fail "a change made on the iPad didn't reach the server"
ls -la "$folder" | grep -i sync || true

# Splits
show halves 60
grep HALVES "$log" || fail "no answer about halves"
grep -q "HALVES blank 0, tabs 3" "$log" || fail "a page was blank, or a tab was lost"

# Extensions that open pages
(cd Tests/opener && zip -qr "$work/opener.zip" .)
show "ways:$work/opener.zip" 80
grep -E "WAY|Loaded" "$log" || true
[ "$(grep -cE 'WAY [0-7]: 1 new' "$log")" = 8 ] || fail "not every way opened a page"

for view in bottom bottomtyping nostrip widestrip; do show $view 22; done
[ $failed = 0 ] && echo "Sync checks passed"
exit $failed
