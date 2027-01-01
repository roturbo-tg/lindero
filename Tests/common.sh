# Shared by the checks that run the app on a simulated iPad. Sourced from the repo folder.
id=app.lindero.browser
# The newest system installed, because that is closest to what people use. The list goes from old to new.
xcrun simctl list devices available | grep -E '^--|iPad' | sed 's/^/EXT sim: /'
device=$(xcrun simctl list devices available | awk '/^-- iOS/ {on=1} /^-- [^i]/ {on=0} on && /iPad/' | grep -oE '[0-9A-F-]{36}' | tail -n 1)
echo "Simulator: $device"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" build/sim/Lindero.app
mkdir -p build/shots

# The list goes through a variable: with pipefail, "grep -q" ending early would look like a failure.
alive() { local running; running=$(xcrun simctl spawn "$device" launchctl list); [[ $running == *"$id"* ]]; }

folder() { echo "$(xcrun simctl get_app_container "$device" $id data)/Library/Application Support/Browser"; }

# What the Mac wrote down about crashes of the app: the reason and the first lines of the thread that crashed.
crashes() {
    sleep 5
    python3 - <<'PY'
import glob, json, os
for path in sorted(glob.glob(os.path.expanduser("~/Library/Logs/DiagnosticReports/Lindero*.ips")))[-2:]:
    report = json.loads(open(path).read().split("\n", 1)[1])
    print("CRASH", report.get("exception"), report.get("termination"), report.get("asi"))
    images = report["usedImages"]
    def show(frames):
        for f in frames[:28]:
            print("CRASH   ", images[f["imageIndex"]].get("name"), f.get("symbol"), f.get("symbolLocation"))
    if report.get("lastExceptionBacktrace"): show(report["lastExceptionBacktrace"])
    show(report["threads"][report.get("faultingThread", 0)]["frames"])
PY
}
