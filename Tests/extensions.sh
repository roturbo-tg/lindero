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

runs=
run() { # name, seconds, what to add
    xcrun simctl terminate "$device" $id 2> /dev/null || true
    sed -e 's/"isTabListPinned":true/"isTabListPinned":false/' -e "s#https://example.com/#$site#" Tests/state.json > "$folder/state.json"
    SIMCTL_CHILD_LINDERO_SHOW="${3:-}" xcrun simctl launch "$device" $id
    sleep "$2"
    xcrun simctl io "$device" screenshot "build/shots/$shot-$1.png"
    shot=$((shot + 1))
    echo "EXT $1: $(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["workspaces"][0]["tabs"][0]["title"])' "$folder/state.json")"
    if grep -q 'background: {' "$folder/Extensions/log.txt" 2> /dev/null; then runs=1; fi
    [ ! -f "$folder/Extensions/log.txt" ] || { sed 's/^/EXT   /' "$folder/Extensions/log.txt" | cut -c1-900; rm "$folder/Extensions/log.txt"; }
    alive || { echo "Closed by itself: $1"; crashes; exit 1; }
}

weblog() { xcrun simctl spawn "$device" log show --last "$1" --style compact --predicate 'subsystem == "com.apple.WebKit" AND (category == "Extensions" OR category == "ContentFilters")' 2> /dev/null | grep -viE "^Timestamp|getpwuid" | cut -c1-260 | tail -n 25 | sed 's/^/EXT   web: /' || true; }

run nothing 30
# The first page can take a minute or two on a busy Mac.
waited=$SECONDS
until [[ "$(title)" = ADS* ]] || (( SECONDS - waited > 180 )); do sleep 5; done
[ "$(title)" = "ADS LOADED" ] || { echo "The test page needs its ad script to load without a blocker"; exit 1; }
run adblock-added 75 install:ddkjiahejlhfcafbddmgiahcphecmpfh
weblog 3m
# WebKit turns the block lists into its own format once, in the background. That takes minutes on these Macs.
run adblock-waiting 5 reload
waited=$SECONDS
until [ "$(title)" = "ADS BLOCKED" ] || (( SECONDS - waited > 300 )); do sleep 5; done
echo "EXT blocking after $((SECONDS - waited)) seconds: $(title)"
weblog 8m
data=$(xcrun simctl get_app_container "$device" $id data)
find "$data/Library/WebKit" -type f -size +100k -exec ls -la {} + | awk '{print "EXT   file:", $5, $9, $10, $11}' | sed "s#$data##" | tail -n 12
first=$(title)
run adblock-restarted 60
waited=$SECONDS
until [[ "$(title)" = ADS* ]] || (( SECONDS - waited > 120 )); do sleep 5; done
restarted=$(title)
run 1password-added 125 install:aeblfdkhhhdcdjpifhhbdiojplfjncoa
run 1password-restarted 45
[ "$first" = "ADS BLOCKED" ] && [ "$restarted" = "ADS BLOCKED" ] || { echo "The ad blocker did not block"; exit 1; }
[ -n "$runs" ] || { echo "The ad blocker's background script does not answer"; exit 1; }
echo "Extension checks passed"
