# Setting up Lindero

Lindero isn't on the App Store, so it has to be installed with a sideloading tool. It needs an iPad with iPadOS 18.4 or later. Ads are only blocked on newer versions: it works on 26.2 and doesn't on 18.5.

## 1. Install it

Pick one of these tools and set it up with its own instructions first.

- **[LiveContainer](https://livecontainer.github.io)** runs apps inside itself, so Lindero doesn't use one of the three app slots of a free Apple account.
- **SideStore** or **AltStore** install Lindero as an app of its own.

Then add this address as a source, and install Lindero from it:

```
https://github.com/roturbo-tg/lindero/releases/latest/download/source.json
```

In LiveContainer, hold Lindero → Settings and turn on **Fix File Picker**, or choosing files and folders won't work.

To update, refresh the source and install again. Save a backup first (Settings → Save a backup). In LiveContainer, choose **Replace** so your tabs stay.

## 2. Block ads

Open ⋯ → Extensions → **Add uBlock Origin Lite**. It takes up to half a minute to get ready. Other extensions can be added from the Chrome Web Store, but not all of them work with Apple's web engine.

## 3. Bring your tabs from Edge

`edge-extension/` in this repo keeps Edge and Lindero the same [through your own server](../server/README.md), or saves your workspaces, tab groups and favorites as a file. These are the steps for the file.

1. Download this repo (green **Code** button → Download ZIP) and unzip it.
2. In Edge, open `edge://extensions`, turn on **Developer mode**, choose **Load unpacked** and pick the `edge-extension` folder.
3. In each workspace, click the extension, open **Save workspaces to a file instead**, type a name and choose **Keep this workspace**.
4. Choose **Save the file for the iPad** and move the file to the iPad.
5. In Lindero, open Settings → **Restore a backup or import from Edge**.

A Lindero workspace with the same name gets its tabs replaced. To take over only the favorites, choose **Import favorites only**.

## 4. Open links from other apps

Apple decides which browsers can be the default, and Lindero isn't one of them. These come closest. Both need Lindero installed as an app of its own, not inside LiveContainer.

**From the share sheet.** In the Shortcuts app, make a new shortcut:

1. Tap ⓘ, turn on **Show in Share Sheet**, and let it receive only **URLs** and **Safari web pages**.
2. Add **URL Encode** and give it the **Shortcut Input**.
3. Add **Open URLs** with `lindero://open?url=` followed by the **URL Encoded Text**.
4. Name it "Open in Lindero".

**By itself, through Safari.** Keep Safari as the default browser and install [RedirectWeb](https://apps.apple.com/app/id1571283503), which is free for one rule. Turn on its extension for all websites in Settings → Apps → Safari → Extensions. Then add a rule:

- Type: **Regular Expression**
- Redirect from: `^(https?://.*)$`
- Redirect to: `lindero://open?url=$1`, with **URL Encode** for group 1 under "Capturing Group Processing"

Every page that opens in Safari now goes to Lindero. Safari may ask first. To use Safari itself, turn the rule off.

In LiveContainer, use [its Shortcut for the share sheet](https://livecontainer.github.io/docs/faq) instead.

## Good to know

- Lindero can't be the iPad's default browser. Apple has to approve each browser for that.
- Passkeys need the same approval.
- Private tabs keep their history and logins in memory only. Downloads and favorites made there stay.
- Muting a tab uses a part of WebKit that Apple doesn't document, so an iPadOS update can break it.

## Building your own copy

Fork the repo and turn on Actions. Every push to `main` builds an unsigned `Lindero.ipa`, listed under the run's artifacts. On a Mac with Xcode, `./build.sh` does the same.
