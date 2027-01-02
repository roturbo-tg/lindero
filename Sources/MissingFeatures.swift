import Foundation

/// Makes extensions written for Chrome run on the iPad. Their own code stays as it is.
///
/// Chrome runs an extension's background script as a service worker. Here those never started, without any error
/// (iPadOS 26.2 simulator, 2026-12-31), so the script runs in a hidden page instead, which WebKit supports as well.
///
/// Some extensions also stop when a browser feature they know from Chrome isn't there, even if they hardly need it.
/// 1Password's background script ended at the missing notifications, for example. Those get stand-ins that do nothing.
enum MissingFeatures {
    static let file = "lindero-missing.js"
    static let workerFile = "lindero-worker.js"
    /// Extensions that ask for none of these get no stand-ins: others check what is there and have their own way around it.
    private static let features: Set<String> = ["notifications", "idle", "management", "privacy", "downloads"]

    /// The extension with what it needs added, or the same file if it needs nothing.
    static func filled(_ data: Data) -> Data {
        guard var zip = Zip(data), let text = zip.read("manifest.json"),
              var manifest = try? JSONSerialization.jsonObject(with: text) as? [String: Any] else { return data }
        let permissions = (manifest["permissions"] as? [Any] ?? []).compactMap { $0 as? String }
        let needsFeatures = !features.isDisjoint(with: permissions)
        var background = manifest["background"] as? [String: Any] ?? [:]
        let worker = background["service_worker"] as? String
        guard needsFeatures || worker != nil else { return data }

        var scripts = background["scripts"] as? [String] ?? []
        if let worker {
            scripts = [workerFile, String(worker.drop { $0 == "/" || $0 == "." })]
            background["service_worker"] = nil
            background["preferred_environment"] = nil
            zip.write(workerFile, Data(workerScript.utf8))
        }
        if needsFeatures, !scripts.isEmpty { scripts.insert(file, at: 0) }
        if !scripts.isEmpty {
            background["scripts"] = scripts
            background["persistent"] = false
            manifest["background"] = background
        }
        guard let changed = try? JSONSerialization.data(withJSONObject: manifest) else { return data }
        zip.write("manifest.json", changed)
        guard needsFeatures else { return zip.data }
        zip.write(file, Data((isWatching ? watch + script : script).utf8))
        for name in zip.names where name.hasSuffix(".html") {
            guard let page = zip.read(name), let text = String(data: page, encoding: .utf8) else { continue }
            zip.write(name, Data(withScript(text).utf8))
        }
        return zip.data
    }

    /// What a service worker has and a page doesn't.
    static let workerScript = """
    // Added by Lindero: this script expects to be a service worker, but runs in a page.
    (() => {
      const api = globalThis.browser ?? globalThis.chrome;
      const add = (name, value) => { if (globalThis[name] === undefined) globalThis[name] = value; };
      add('clients', { matchAll: async () => [], get: async () => undefined, claim: async () => {}, openWindow: async url => { await api?.tabs?.create({ url }); return null; } });
      add('skipWaiting', async () => {});
      add('registration', { scope: location.origin + '/', active: null, showNotification: async () => {}, getNotifications: async () => [] });
    })();

    """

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
        // One window is all there is here, so a new one becomes a tab.
        add(root, 'windows', () => group({}));
        add(root?.windows, 'create', () => async (what = {}) => {
          const urls = [what.url ?? []].flat();
          for (const url of urls) await api.tabs.create({ url: new URL(url, location.href).href });
          return { id: api.windows?.WINDOW_ID_CURRENT ?? -2, focused: true, type: 'normal' };
        });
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
