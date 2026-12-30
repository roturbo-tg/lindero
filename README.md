# Lindero

Desktop-style iPad browser with vertical tabs, tab groups and workspaces.

A native SwiftUI app on Apple's own web engine (WebKit), for iPadOS 17 and later. Tabs, groups and workspaces are saved on the iPad.

## Building

Every push to `main` builds an unsigned `Lindero.ipa` with GitHub Actions (see the run's artifacts). On a Mac with Xcode, `./build.sh` does the same. The IPA has to be signed by whatever installs it.

- `Sources/Model.swift` holds the rules for tabs, groups and workspaces; `Tests/main.swift` checks them.
- `Tests/launch.sh` opens the app on a simulated iPad.
