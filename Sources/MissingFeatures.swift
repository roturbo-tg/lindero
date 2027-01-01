import Foundation

/// Some extensions stop working when a browser feature they know from Chrome isn't there, even if they hardly need it.
/// WebKit has no notifications for them, for example, and 1Password's background script ended right there. This gives
/// such an extension stand-ins that do nothing. Its own code stays as it is.
enum MissingFeatures {
    static let file = "lindero-missing.js"
    static let background = "lindero-background.js"
    /// Extensions that ask for none of these are left alone: others check what is there and have their own way around it.
    private static let features: Set<String> = ["notifications", "idle", "management", "privacy", "downloads"]

    /// The extension with the stand-ins added, or the same file if it doesn't need them.
    static func filled(_ data: Data) -> Data {
        guard var zip = Zip(data), let text = zip.read("manifest.json"),
              var manifest = try? JSONSerialization.jsonObject(with: text) as? [String: Any],
              let permissions = manifest["permissions"] as? [Any],
              !features.isDisjoint(with: permissions.compactMap { $0 as? String }) else { return data }

        if var settings = manifest["background"] as? [String: Any] {
            if let worker = settings["service_worker"] as? String {
                let own = worker.hasPrefix("/") ? worker : "/" + worker
                let script = settings["type"] as? String == "module"
                    ? "import \"/\(file)\";\nimport \"\(own)\";\n" : "importScripts(\"/\(file)\", \"\(own)\");\n"
                zip.write(background, Data(script.utf8))
                settings["service_worker"] = background
            } else if let scripts = settings["scripts"] as? [String] {
                settings["scripts"] = [file] + scripts
            }
            manifest["background"] = settings
        }
        guard let changed = try? JSONSerialization.data(withJSONObject: manifest) else { return data }
        zip.write("manifest.json", changed)
        zip.write(file, Data((isWatching ? watch + script : script).utf8))
        for name in zip.names where name.hasSuffix(".html") {
            guard let page = zip.read(name), let text = String(data: page, encoding: .utf8) else { continue }
            zip.write(name, Data(withScript(text).utf8))
        }
        return zip.data
    }

    /// Only for Tests/extensions.sh: the extension then writes down its own errors, which can't be read from outside.
    private static let isWatching = ProcessInfo.processInfo.environment["LINDERO_SHOW"]?.hasPrefix("install:") == true

    private static let watch = """
    (() => {
      const api = globalThis.browser ?? globalThis.chrome, lines = [], start = Date.now();
      const place = 'linderoLog ' + (globalThis.document ? location.pathname : 'worker');
      const note = (kind, what) => {
        if (lines.length > 60) return;
        lines.push(((Date.now() - start) / 1000).toFixed(1) + ' ' + kind + ': ' + String(what?.stack ? what + ' ' + what.stack : typeof what == 'object' ? JSON.stringify(what) : what).slice(0, 300));
        api.storage.local.set({ [place]: lines });
      };
      addEventListener('error', event => note('error', event.error ?? event.message));
      addEventListener('unhandledrejection', event => note('rejection', event.reason));
      for (const kind of ['error', 'warn', 'info', 'log']) {
        const old = console[kind];
        console[kind] = (...all) => { for (const one of all) note(kind, one); old.apply(console, all); };
      }
      note('start', navigator.userAgent);
      api.runtime.onMessage.addListener(message => { note('got', message?.name ?? message); });
      api.runtime.onConnect.addListener(port => note('port', port.name));
      const send = api.runtime.sendMessage;
      try {
        api.runtime.sendMessage = (...all) => {
          const name = all[0]?.name ?? JSON.stringify(all[0])?.slice(0, 80), answer = send.apply(api.runtime, all);
          note('sent', name);
          answer?.then?.(back => note('answer to ' + name, back), error => note('no answer to ' + name, error));
          return answer;
        };
      } catch (error) { note('watch', error); }
    })();

    """

    /// The page with the stand-ins loaded before its own scripts.
    static func withScript(_ page: String) -> String {
        let tag = "<script src=\"/\(file)\"></script>"
        for start in ["<head(\\s[^>]*)?>", "<html(\\s[^>]*)?>", "<!doctype[^>]*>"] {
            if let found = page.range(of: start, options: [.regularExpression, .caseInsensitive]) {
                return page.replacingCharacters(in: found.upperBound..<found.upperBound, with: tag)
            }
        }
        return tag + page
    }

    static let script = """
    // Added by Lindero: stand-ins for browser features that don't exist on the iPad. They do nothing.
    (() => {
      const api = globalThis.browser ?? globalThis.chrome;
      if (!api) return;
      const event = () => ({ addListener() {}, removeListener() {}, hasListener: () => false, hasListeners: () => false });
      // Answers both ways of asking: with a function to call, and with a promise.
      const answer = value => (...all) => {
        const call = all.findLast(one => typeof one == 'function');
        if (call) { setTimeout(() => call(value)); return; }
        return Promise.resolve(value);
      };
      const setting = () => ({ get: answer({ value: false, levelOfControl: 'not_controllable' }), set: answer(), clear: answer(), onChange: event() });
      const group = (known, other) => {
        const made = { ...known };
        return new Proxy(made, {
          get(_, name) {
            if (typeof name != 'string' || name == 'then') return undefined;
            return made[name] ??= other ? other() : /^on[A-Z]/.test(name) ? event() : answer();
          }
        });
      };
      const add = (to, name, make) => {
        if (!to) return;
        try { if (to[name] === undefined) Object.defineProperty(to, name, { value: make(), configurable: true, writable: true, enumerable: true }); }
        catch (error) { console.warn('Lindero could not add ' + name + ': ' + error); }
      };
      const self = () => ({ id: api.runtime.id, name: api.runtime.getManifest().name, version: api.runtime.getManifest().version, type: 'extension', installType: 'normal', enabled: true, mayDisable: true });
      for (const root of new Set([globalThis.browser, globalThis.chrome])) {
        add(root, 'notifications', () => group({ create: (...all) => answer(typeof all[0] == 'string' ? all[0] : '')(...all), getAll: answer({}), getPermissionLevel: answer('denied') }));
        add(root, 'idle', () => group({ queryState: answer('active'), getAutoLockDelay: answer(0) }));
        add(root, 'management', () => group({ getSelf: (...all) => answer(self())(...all), getAll: answer([]) }));
        add(root, 'privacy', () => group({}, () => group({}, setting)));
        add(root, 'downloads', () => group({ search: answer([]), download: () => Promise.reject(new Error('Not available in Lindero')) }));
        // Settings from an administrator: there are none.
        (globalThis.linderoKept ??= []).push(root?.storage);
        add(root?.storage, 'managed', () => group({ get: answer({}), getKeys: answer([]), getBytesInUse: answer(0) }));
        for (const [name, events] of Object.entries({
          runtime: ['onSuspend', 'onSuspendCanceled', 'onUpdateAvailable', 'onRestartRequired', 'onMessageExternal', 'onConnectExternal', 'onInstalled', 'onStartup'],
          webRequest: ['onAuthRequired', 'onBeforeRequest', 'onBeforeSendHeaders', 'onSendHeaders', 'onHeadersReceived', 'onResponseStarted', 'onBeforeRedirect', 'onCompleted', 'onErrorOccurred', 'onActionIgnored'],
          webNavigation: ['onCreatedNavigationTarget', 'onTabReplaced', 'onHistoryStateUpdated', 'onReferenceFragmentUpdated'],
          tabs: ['onZoomChange', 'onReplaced', 'onAttached', 'onDetached', 'onMoved', 'onHighlighted'],
          windows: ['onBoundsChanged'],
          action: ['onUserSettingsChanged'],
          storage: ['onChanged']
        })) {
          // Held on to, because otherwise what was added can disappear again.
          (globalThis.linderoKept ??= []).push(root?.[name]);
          for (const one of events) add(root?.[name], one, event);
        }
      }
    })();

    """
}
