#!/bin/bash
# Adds extensions from the Chrome Web Store on a simulated iPad and checks that the ad blocker blocks, also after a restart.
set -euo pipefail
cd "$(dirname "$0")/.."
source Tests/common.sh

# Extensions don't treat localhost as a website, and this name leads back to this Mac.
site=http://lvh.me:8099/ads.html
python3 -m http.server 8099 --directory Tests/site > /dev/null 2>&1 &
trap 'kill %1' EXIT
xcrun simctl launch "$device" $id
sleep 10
folder=$(folder)
mkdir -p "$folder"
shot=20

# The page's title says whether its ad script got through.
title() { local saved; saved=$(cat "$folder/state.json"); for t in "ADS LOADED" "ADS BLOCKED" CHECKING; do [[ $saved != *"$t"* ]] || { echo "$t"; return; }; done; echo none; }

run() { # name, seconds, what to add
    xcrun simctl terminate "$device" $id 2> /dev/null || true
    sed -e 's/"isTabListPinned":true/"isTabListPinned":false/' -e "s#https://example.com/#$site#" Tests/state.json > "$folder/state.json"
    SIMCTL_CHILD_LINDERO_SHOW="${3:-}" xcrun simctl launch "$device" $id
    sleep "$2"
    xcrun simctl io "$device" screenshot "build/shots/$shot-$1.png"
    shot=$((shot + 1))
    echo "EXT $1: $(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["workspaces"][0]["tabs"][0]["title"])' "$folder/state.json")"
    [ ! -f "$folder/Extensions/log.txt" ] || { sed 's/^/EXT   /' "$folder/Extensions/log.txt" | cut -c1-900; rm "$folder/Extensions/log.txt"; }
    alive || { echo "Closed by itself: $1"; crashes; exit 1; }
}

run nothing 30
[ "$(title)" = "ADS LOADED" ] || { echo "The test page needs its ad script to load without a blocker"; exit 1; }
run adblock-added 90 install:ddkjiahejlhfcafbddmgiahcphecmpfh
added=$(title)
run adblock-restarted 45
restarted=$(title)
run 1password-added 90 install:aeblfdkhhhdcdjpifhhbdiojplfjncoa
run 1password-restarted 45
[ "$added" = "ADS BLOCKED" ] && [ "$restarted" = "ADS BLOCKED" ] || { echo "The ad blocker did not block"; exit 1; }
echo "Extension checks passed"
