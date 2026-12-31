#!/bin/bash
# Opens the simulator build with some saved tabs and checks that it stays open, saves, and loads a page.
set -euo pipefail
cd "$(dirname "$0")/.."
id=app.lindero.browser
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
started=$SECONDS
xcrun simctl launch "$device" $id
sleep 5
xcrun simctl io "$device" screenshot build/shots/2-after-5-seconds.png
loaded() { local saved; saved=$(cat "$folder/state.json"); [[ $saved == *'"title":"Example Domain"'* ]]; }
until loaded || (( SECONDS - started > 120 )); do sleep 2; done
xcrun simctl io "$device" screenshot build/shots/3-saved-tabs.png
if ! loaded; then
    echo "The page's title was not saved after 2 minutes. What the app was doing:"
    sample Lindero 3 -mayDie 2>&1 | head -n 120 || true
    exit 1
fi
echo "Page loaded and its title saved after $((SECONDS - started)) seconds"
alive || { echo "Closed by itself with saved tabs"; exit 1; }
for file in "$folder"/state-unreadable-*; do
    [ ! -e "$file" ] || { echo "Saved tabs could not be read"; exit 1; }
done

# The same tabs with an emoji icon and a custom color.
xcrun simctl terminate "$device" $id
sed -e 's/"icon":"server.rack"/"icon":"🌮","customColor":12597547/' Tests/state.json > "$folder/state.json"
xcrun simctl launch "$device" $id
sleep 40
xcrun simctl io "$device" screenshot build/shots/4-emoji-and-custom-color.png
alive || { echo "Closed by itself with an emoji icon"; exit 1; }
for file in "$folder"/state-unreadable-*; do
    [ ! -e "$file" ] || { echo "Emoji and custom color could not be read"; exit 1; }
done

# Things that need a tap, with the tab strip starting as icons.
shot=5
for view in tabs history favorites downloads; do
    xcrun simctl terminate "$device" $id
    sed -e 's/"isTabListPinned":true/"isTabListPinned":false/' Tests/state.json > "$folder/state.json"
    SIMCTL_CHILD_LINDERO_SHOW=$view xcrun simctl launch "$device" $id
    sleep 25
    xcrun simctl io "$device" screenshot "build/shots/$shot-$view.png"
    alive || { echo "Closed by itself showing $view"; exit 1; }
    shot=$((shot + 1))
done
echo "Launch checks passed"
