"""Writes source.json, the file LiveContainer, SideStore and AltStore read to list Lindero and its versions.

usage: make_source.py REPO VERSION BUILD IPA NOTES [PREVIOUS_SOURCE]
"""
import json, os, sys
from datetime import datetime, timezone

repo, version, build, ipa, notes = sys.argv[1:6]
previous = []
if len(sys.argv) > 6 and os.path.exists(sys.argv[6]):
    previous = json.load(open(sys.argv[6]))["apps"][0]["versions"]

icon = f"https://raw.githubusercontent.com/{repo}/main/ios/icon-512.png"
newest = {
    "version": version,
    "buildVersion": build,   # AltStore and SideStore
    "buildNumber": build,    # LiveContainer
    "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "localizedDescription": open(notes).read().strip(),
    "downloadURL": f"https://github.com/{repo}/releases/download/v{version}/Lindero.ipa",
    "size": os.path.getsize(ipa),
    "minOSVersion": "18.4",
}
about = "Desktop-style iPad browser with vertical tabs, tab groups and workspaces."
source = {
    "name": "Lindero",
    "identifier": "app.lindero.source",
    "subtitle": about,
    "iconURL": icon,
    "tintColor": "#FFC56B",
    "website": f"https://github.com/{repo}",
    "apps": [{
        "name": "Lindero",
        "bundleIdentifier": "app.lindero.browser",
        "developerName": repo.split("/")[0],
        "subtitle": about,
        "localizedDescription": about + "\n\nNeeds iPadOS 18.4 or later.",
        "iconURL": icon,
        "tintColor": "#FFC56B",
        "versions": [newest] + [v for v in previous if v["version"] != version],
        "appPermissions": {"entitlements": [], "privacy": {}},
    }],
    "news": [],
}
json.dump(source, open("source.json", "w"), indent=2, ensure_ascii=False)
