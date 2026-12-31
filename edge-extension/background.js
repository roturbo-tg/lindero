// Only watches. It writes down what Edge tells extensions when workspaces are opened, switched and closed,
// which decides how syncing can work. Nothing leaves this computer.
const LIMIT = 400;
let queue = Promise.resolve();

function note(what, detail = {}) {
  queue = queue.then(async () => {
    const { log = [] } = await chrome.storage.local.get("log");
    log.push({ time: new Date().toISOString(), what, ...detail });
    await chrome.storage.local.set({ log: log.slice(-LIMIT) });
  }).catch(() => {});
  return queue;
}

// Windows with their group names and tab counts, never the pages themselves.
async function windowsNow() {
  const windows = await chrome.windows.getAll({ populate: true });
  const groups = await chrome.tabGroups.query({});
  return windows.map((w) => ({
    id: w.id, focused: w.focused, type: w.type, state: w.state, tabs: w.tabs.length,
    groups: groups.filter((g) => g.windowId === w.id).map((g) => g.title),
  }));
}

async function noteWindows(what, id) { note(what, { id, windows: await windowsNow() }); }

chrome.runtime.onInstalled.addListener(() => noteWindows("installed"));
chrome.runtime.onStartup.addListener(() => noteWindows("Edge started"));
chrome.windows.onCreated.addListener((w) => noteWindows("window opened", w.id));
chrome.windows.onRemoved.addListener((id) => noteWindows("window closed", id));
chrome.windows.onFocusChanged.addListener((id) => { if (id !== chrome.windows.WINDOW_ID_NONE) noteWindows("window in front", id); });
chrome.tabGroups.onCreated.addListener((g) => note("group appeared", { id: g.id, window: g.windowId, name: g.title }));
chrome.tabGroups.onRemoved.addListener((g) => note("group went away", { id: g.id, window: g.windowId, name: g.title }));
chrome.tabs.onDetached.addListener((id, d) => note("tab left window", { id, window: d.oldWindowId }));
chrome.tabs.onAttached.addListener((id, d) => note("tab joined window", { id, window: d.newWindowId }));
