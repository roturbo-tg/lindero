#!/bin/bash
# Opens the simulator build with some saved tabs and checks that it stays open, saves, and loads a page.
set -euo pipefail
cd "$(dirname "$0")/.."
id=io.github.rhern4892.lindero
device=$(xcrun simctl list devices available | grep -E 'iPad' | grep -oE '[0-9A-F-]{36}' | head -n 1)
echo "Simulator: $device"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" build/sim/Lindero.app
mkdir -p build/shots

# The list goes through a variable: with pipefail, "grep -q" ending early would look like a failure.
alive() { local running; running=$(xcrun simctl spawn "$device" launchctl list); [[ $running == *"$id"* ]]; }

xcrun simctl launch "$device" $id
sleep 10
alive || { echo "Closed by itself on first launch"; exit 1; }
xcrun simctl io "$device" screenshot build/shots/1-first-launch.png
xcrun simctl terminate "$device" $id

# Give it a state with a group and a page, the way it would be after some use.
folder="$(xcrun simctl get_app_container "$device" $id data)/Library/Application Support/Browser"
mkdir -p "$folder"
cp Tests/state.json "$folder/state.json"
xcrun simctl launch "$device" $id
sleep 25
alive || { echo "Closed by itself with saved tabs"; exit 1; }
xcrun simctl io "$device" screenshot build/shots/2-saved-tabs.png
cat "$folder/state.json"; echo
if ls "$folder" | grep -q unreadable; then echo "Saved tabs could not be read"; exit 1; fi
grep -q '"title":"Example Domain"' "$folder/state.json" || { echo "The page's title was not saved"; exit 1; }
echo "Launch checks passed"
