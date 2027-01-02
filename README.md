# Lindero

Desktop-style iPad browser with vertical tabs, tab groups and workspaces.

A native SwiftUI app on Apple's own web engine (WebKit), for iPadOS 18.4 and later. Tabs, groups and workspaces are saved on the iPad.

- Split screen, pinned tabs, tab search and private tabs
- Ad blocking and other Chrome extensions
- Imports workspaces, tab groups and favorites from Microsoft Edge
- Works by touch, and with a mouse or trackpad

## Installing

**[Step-by-step setup guide](docs/setup.md)**

Already using LiveContainer, SideStore or AltStore? Add this source and install Lindero from it:

```
https://github.com/roturbo-tg/lindero/releases/latest/download/source.json
```

Lindero is an independent project. It isn't made by or connected to Microsoft.

## Building

Every push to `main` builds an unsigned `Lindero.ipa` with GitHub Actions (see the run's artifacts). On a Mac with Xcode, `./build.sh` does the same. The IPA has to be signed by whatever installs it.

- `Sources/Model.swift` holds the rules for tabs, groups and workspaces; `Tests/main.swift` checks them.
- `Tests/launch.sh` opens the app on a simulated iPad; `Tests/extensions.sh` checks that an ad blocker blocks.
- `Sources/MissingFeatures.swift` gives extensions stand-ins for browser features that WebKit doesn't have.
- `edge-extension/` is loaded into Edge on a PC and saves its workspaces as a file for Lindero.
- To publish a version, set its number in `ios/Info.plist` and add its notes as `releases/<version>.md`.
