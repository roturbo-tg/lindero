#!/bin/bash
# Opens the simulator build with some saved tabs and checks that it stays open, saves, and loads a page.
set -euo pipefail
cd "$(dirname "$0")/.."
source Tests/common.sh

xcrun simctl launch "$device" $id
sleep 10
alive || { echo "Closed by itself on first launch"; exit 1; }
xcrun simctl io "$device" screenshot build/shots/1-first-launch.png
xcrun simctl terminate "$device" $id

# Give it a state with a group and a page, the way it would be after some use.
folder=$(folder)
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
for view in tabs split pair picking search typing site private screenshot editfavorites settings; do
    xcrun simctl terminate "$device" $id
    sed -e 's/"isTabListPinned":true/"isTabListPinned":false/' Tests/state.json > "$folder/state.json"
    SIMCTL_CHILD_LINDERO_SHOW=$view xcrun simctl launch "$device" $id
    sleep 22
    xcrun simctl io "$device" screenshot "build/shots/$shot-$view.png"
    alive || { echo "Closed by itself showing $view"; exit 1; }
    shot=$((shot + 1))
done

# Pinned, renamed and muted tabs, and favorites in folders.
xcrun simctl terminate "$device" $id
python3 - build/pinned.json <<'PY'
import json, sys
state = json.load(open("Tests/state.json"))
space = state["workspaces"][0]
for number, name in enumerate(["developer.apple.com", "github.com", "webkit.org", "example.org", "example.net", "www.swift.org"]):
    space["tabs"].insert(0, {"id": f"00000000-0000-0000-0000-0000000000D{number}", "title": name, "url": f"https://{name}/", "isPinned": True})
space["tabs"][-2].update(customTitle="My own name for this tab", isMuted=True)
top, inner = "00000000-0000-0000-0000-0000000000E1", "00000000-0000-0000-0000-0000000000E2"
state["favoriteFolders"] = [{"id": top, "name": "Server"}, {"id": inner, "name": "Inside", "parentID": top}]
state["favorites"] = [{"id": f"00000000-0000-0000-0000-0000000000F{n}", "title": t, "url": f"https://{t}.example/", **({"folderID": f} if f else {})}
                      for n, (t, f) in enumerate([("one", None), ("two", top), ("three", inner), ("four", None)])]
json.dump(state, open(sys.argv[1], "w"))
PY
for view in none favorites editfavorites; do
    xcrun simctl terminate "$device" $id 2> /dev/null || true
    cp build/pinned.json "$folder/state.json"
    SIMCTL_CHILD_LINDERO_SHOW=$view xcrun simctl launch "$device" $id
    sleep 20
    xcrun simctl io "$device" screenshot "build/shots/$shot-pinned-$view.png"
    alive || { echo "Closed by itself with pinned tabs, showing $view"; exit 1; }
    shot=$((shot + 1))
done

# Files: a download sorted by kind, and a whole page as picture and PDF.
files="$(xcrun simctl get_app_container "$device" $id data)/Documents/Downloads"
for view in download wholepage back; do
    xcrun simctl terminate "$device" $id
    cp Tests/state.json "$folder/state.json"
    SIMCTL_CHILD_LINDERO_SHOW=$view xcrun simctl launch "$device" $id
    sleep $([ $view = back ] && echo 70 || echo 45)
    xcrun simctl io "$device" screenshot "build/shots/$shot-$view.png"
    alive || { echo "Closed by itself during $view"; exit 1; }
    shot=$((shot + 1))
done
grep BACK "$folder/Extensions/log.txt" | tail -n 6
[ "$(grep -c 'BACK .*: button true' "$folder/Extensions/log.txt")" = 3 ] || { echo "The back button is gray with a page to go back to"; exit 1; }
find "$files" -type f -exec ls -l {} +
[ -s "$files/Apps/Lindero.ipa" ] || { echo "The download isn't in its folder"; exit 1; }
find "$files" -name '*.png' -size +10k | grep -q . || { echo "No picture of the whole page"; exit 1; }
find "$files" -name '*.pdf' -size +3k | grep -q . || { echo "No PDF of the whole page"; exit 1; }
find "$files" -name '*.png' -exec cp {} "build/shots/$shot-whole-page.png" \;

echo "Launch checks passed"
