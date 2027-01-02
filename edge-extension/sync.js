// Connects the rules in sync-core.js with Edge and with the server. Everything is locked before it leaves this computer.
import { emptyDoc, emptyShadow, merge, reconcile, newest, forgetOld, openTabs, likeness, keptInOrder, TooManyClosed, isPage, makeCode, readCode, lock, unlock } from "./sync-core.js";

/// Kept in storage: code, doc, version, links (workspace → { shadow, windowId, isFresh }), missing, question.
let saved = null, access = null, remote = null;
let lastContact = 0, problem = null, polling = false, queue = Promise.resolve(), timer = null;
const closing = new Set(), seen = new Map();

const wait = (ms) => new Promise((done) => setTimeout(done, ms));
const sortedText = (value) => JSON.stringify(value, (_, v) => (v && typeof v === "object" && !Array.isArray(v) ? Object.fromEntries(Object.entries(v).sort()) : v));
/// One thing at a time, because every step reads the windows and then changes them.
const inTurn = (work) => { const result = queue.then(work); queue = result.catch(() => {}); return result; };
const save = () => chrome.storage.local.set({ sync: saved });

let loading = null;
const load = () => (loading ??= read());
async function read() {
  const { sync } = await chrome.storage.local.get("sync");
  saved = { doc: emptyDoc(), version: 0, links: {}, missing: {}, ...sync };
  // Edge gives every window and tab a new ID when it starts, so the old ones mean nothing then.
  const { started } = await chrome.storage.session.get("started");
  if (!started) {
    await chrome.storage.session.set({ started: true });
    for (const link of Object.values(saved.links)) Object.assign(link, { windowId: null, isFresh: true });
  }
  access = saved.code ? await readCode(saved.code) : null;
}

// MARK: Server

let server = 0;
async function ask(method, path, body, seconds = 8) {
  let last;
  for (let i = 0; i < access.servers.length; i++) {
    const at = (server + i) % access.servers.length;
    try {
      const answer = await fetch(access.servers[at].replace(/\/$/, "") + path, {
        method, body: body && JSON.stringify(body), cache: "no-store", credentials: "omit",
        headers: { Authorization: `Bearer ${access.token}` }, signal: AbortSignal.timeout(seconds * 1000),
      });
      server = at;
      lastContact = Date.now();
      if (answer.status === 401 || answer.status === 403) throw Object.assign(new Error("The server belongs to another sync code."), { isFinal: true });
      if (!answer.ok && answer.status !== 409) throw new Error(`The server answered ${answer.status}.`);
      problem = null;
      return { status: answer.status, ...(await answer.json()) };
    } catch (error) {
      last = error;
      if (error.isFinal) break;
    }
  }
  problem = last.isFinal ? last.message : "The server can't be reached.";
  throw last;
}

async function take(answer) {
  if (answer.data === undefined) return;
  remote = answer.data ? await unlock(access.key, answer.data) : emptyDoc();
  if (remote.v > 1) { problem = "Update this extension: the iPad uses a newer version."; throw new Error(problem); }
  saved.version = answer.version;
  saved.doc = merge(saved.doc, remote);
}

// MARK: Comparing

/// Which open window is which workspace, for those that Edge opened again.
function findWindows(windows) {
  let isUnsure = false;
  for (const link of Object.values(saved.links)) {
    if (link.windowId != null && !windows.some((w) => w.id === link.windowId)) Object.assign(link, { windowId: null, isFresh: true });
  }
  const used = new Set(Object.values(saved.links).map((l) => l.windowId));
  const lost = Object.entries(saved.links).filter(([id, l]) => l.windowId == null && saved.doc.w[id] && !saved.doc.w[id].d);
  for (const window of windows) {
    if (used.has(window.id) || !lost.length) continue;
    const count = window.tabs.filter((t) => isPage(t.url || t.pendingUrl)).length, before = seen.get(window.id);
    if (!before || before.count !== count) seen.set(window.id, { count, since: Date.now() });
    // Edge fills a workspace little by little.
    if (Date.now() - seen.get(window.id).since < 3000) { isUnsure = true; continue; }
    const tabs = window.tabs.map((t) => ({ url: t.url || t.pendingUrl }));
    const [best, next] = lost.map(([id, l]) => ({ id, l, sure: likeness(saved.doc, id, l.shadow, tabs) })).sort((a, b) => b.sure - a.sure);
    if (best.sure >= 0.6 && best.sure - (next?.sure || 0) >= 0.2 && best.l.windowId == null) Object.assign(best.l, { windowId: window.id, isFresh: true });
  }
  return isUnsure;
}

async function cycle(options = {}) {
  await load();
  if (!access) return;
  if (!remote || Date.now() - lastContact > 30000) {
    try { await take(await ask("GET", `/v1/doc?after=${remote ? saved.version : 0}`)); } catch { if (!remote) return; }
  }
  const isActive = (await chrome.idle.queryState(120)) === "active";
  for (let attempt = 0; attempt < 6; attempt++) {
    const windows = (await chrome.windows.getAll({ populate: true, windowTypes: ["normal"] })).filter((w) => !closing.has(w.id) && !w.incognito);
    const allGroups = await chrome.tabGroups.query({});
    if (findWindows(windows)) later(3200);
    let doc = forgetOld(structuredClone(saved.doc), Date.now());
    const results = [];
    saved.question = null;
    for (const [id, link] of Object.entries(saved.links)) {
      if (!doc.w[id] || doc.w[id].d) { delete saved.links[id]; delete saved.missing[id]; continue; }
      const window = windows.find((w) => w.id === link.windowId);
      if (!window) continue;
      const tabs = window.tabs.map((t) => ({ id: t.id, url: t.url || t.pendingUrl || "", title: t.title, groupId: t.groupId, pinned: t.pinned }));
      const groups = allGroups.filter((g) => g.windowId === window.id).map((g) => ({ id: g.id, title: g.title, color: g.color }));
      try {
        const result = reconcile(doc, id, link.shadow, { tabs, groups }, {
          now: Date.now(), uid: () => crypto.randomUUID(), isActive, isFresh: !!link.isFresh, take: link.take, force: options.force === id,
        });
        doc = result.doc;
        results.push({ id, link, windowId: window.id, ...result });
      } catch (error) {
        if (!(error instanceof TooManyClosed)) throw error;
        saved.question = { id, count: error.count };
      }
    }
    chrome.action.setBadgeText({ text: saved.question ? "!" : "" });
    const isChanged = sortedText(doc) !== sortedText(remote);
    if (isChanged) {
      let answer;
      try {
        answer = await ask("PUT", "/v1/doc", { basedOn: saved.version, data: await lock(access.key, doc) });
      } catch {
        // Written down here until the server is back. What still has to be done in Edge waits for that too.
        if (results.some((r) => r.todo.order || [r.todo.open, r.todo.go, r.todo.close, r.todo.group, r.todo.pin].some((list) => list.length))) return;
        saved.doc = doc;
        for (const r of results) Object.assign(r.link, { shadow: r.shadow, isFresh: false, take: undefined });
        await save();
        return;
      }
      if (answer.status === 409) { await take(answer); continue; }
      saved.version = answer.version;
      remote = structuredClone(doc);
    }
    saved.doc = doc;
    for (const r of results) {
      Object.assign(r.link, { shadow: r.shadow, isFresh: false, take: undefined });
      saved.missing[r.id] = r.missing;
    }
    await save();
    for (const r of results) await carryOut(r).catch((error) => console.warn("Lindero", error));
    await save();
    if (results.some((r) => r.todo.order || r.todo.open.length || r.todo.group.length)) later(2500);
    return;
  }
}

// MARK: Changing Edge

async function carryOut({ todo, shadow, doc, windowId }) {
  const known = (id) => chrome.tabs.get(id).then(() => true, () => false);
  if (todo.close.length) {
    const open = await chrome.tabs.query({ windowId });
    // A window without tabs closes, and the workspace with it.
    if (open.every((t) => todo.close.includes(t.id))) await chrome.tabs.create({ windowId, active: true });
    for (const id of todo.close) if (await known(id)) await chrome.tabs.remove(id);
  }
  for (const { tabId, url } of todo.go) if (await known(tabId)) await chrome.tabs.update(tabId, { url });
  for (const { tabId, pinned } of todo.pin) if (await known(tabId)) await chrome.tabs.update(tabId, { pinned });

  const intoGroup = async (tabId, uid) => {
    const record = doc.g[uid], at = shadow.groups[uid]?.x;
    if (!record) return;
    const groups = await chrome.tabGroups.query({ windowId });
    if (at != null && groups.some((g) => g.id === at)) { await chrome.tabs.group({ groupId: at, tabIds: tabId }); return; }
    const made = await chrome.tabs.group({ createProperties: { windowId }, tabIds: tabId });
    await chrome.tabGroups.update(made, { title: record.n, color: record.c });
    shadow.groups[uid] = { x: made, n: record.n, c: record.c };
  };
  for (const change of todo.open) {
    const tab = await chrome.tabs.create({ windowId, url: change.url, active: false, pinned: change.pinned });
    shadow.tabs[change.uid] = { x: tab.id, u: change.url, s: change.url, g: change.g, p: change.pinned, until: Date.now() + 8000 };
    if (change.g) await intoGroup(tab.id, change.g);
  }
  for (const change of todo.group) {
    if (change.groupId != null) await chrome.tabGroups.update(change.groupId, { title: change.title, color: change.color });
    else if (await known(change.tabId)) await (change.to ? intoGroup(change.tabId, change.to) : chrome.tabs.ungroup(change.tabId));
  }
  if (todo.order) await arrange(todo.order, shadow, windowId);

  // What the window is like now is what it should be like, even if Edge didn't do all of it.
  const tabs = await chrome.tabs.query({ windowId }), byTab = new Map(Object.entries(shadow.tabs).map(([id, t]) => [t.x, id]));
  const groupIDs = new Map(Object.entries(shadow.groups).map(([id, g]) => [g.x, id]));
  for (const tab of tabs) { const id = byTab.get(tab.id); if (id) Object.assign(shadow.tabs[id], { g: groupIDs.get(tab.groupId) || null, p: tab.pinned }); }
  shadow.order = tabs.map((t) => byTab.get(t.id)).filter(Boolean);
}

/// Moves as few tabs as possible. Groups move whole.
async function arrange(order, shadow, windowId) {
  const now = async () => (await chrome.tabs.query({ windowId })).filter((t) => !t.pinned);
  const blockOf = (tab) => (tab.groupId === -1 ? `t${tab.id}` : `g${tab.groupId}`);
  let tabs = await now();
  const rank = new Map(order.map((id, i) => [shadow.tabs[id]?.x, i]));
  const ranked = (list) => [...list].filter((t) => rank.has(t.id)).sort((a, b) => rank.get(a.id) - rank.get(b.id));
  const wanted = [...new Set(ranked(tabs).map(blockOf))], blocks = [...new Set(tabs.filter((t) => rank.has(t.id)).map(blockOf))];
  const kept = keptInOrder(blocks, wanted);
  for (let i = 0; i < wanted.length; i++) {
    if (kept.has(wanted[i])) continue;
    const mine = wanted[i], others = (await chrome.tabs.query({ windowId })).filter((t) => t.pinned || blockOf(t) !== mine);
    // Counted without the block itself, which is how Edge wants it.
    const before = i ? others.findLastIndex((t) => !t.pinned && blockOf(t) === wanted[i - 1]) : others.findLastIndex((t) => t.pinned);
    if (mine[0] === "g") await chrome.tabGroups.move(+mine.slice(1), { index: before + 1 }).catch(() => {});
    else await chrome.tabs.move(+mine.slice(1), { index: before + 1 }).catch(() => {});
    kept.add(mine);
  }
  tabs = await now();
  for (const block of wanted.filter((b) => b[0] === "g")) {
    const inside = tabs.filter((t) => blockOf(t) === block), goal = ranked(inside).map((t) => t.id);
    const still = keptInOrder(inside.map((t) => t.id), goal);
    for (let i = 0; i < goal.length; i++) {
      if (still.has(goal[i])) continue;
      const all = (await chrome.tabs.query({ windowId })).filter((t) => t.id !== goal[i]);
      const at = i ? all.findIndex((t) => t.id === goal[i - 1]) + 1 : all.findIndex((t) => blockOf(t) === block);
      await chrome.tabs.move(goal[i], { index: at }).catch(() => {});
      await chrome.tabs.group({ groupId: +block.slice(1), tabIds: goal[i] }).catch(() => {});
    }
  }
}

// MARK: When

function later(ms = 1200) {
  clearTimeout(timer);
  timer = setTimeout(() => inTurn(cycle).catch((error) => console.warn("Lindero", error)), ms);
}

/// Waits at the server for changes. Each wait is short, or Edge would put this script to sleep in the middle of it.
async function poll() {
  if (polling) return;
  polling = true;
  let pause = 2000;
  try {
    await load();
    while (access) {
      try {
        const answer = await ask("GET", `/v1/doc?after=${remote ? saved.version : 0}&wait=20`, null, 28);
        pause = 2000;
        if (answer.data !== undefined) await inTurn(async () => { if (access && answer.version !== saved.version || !remote) { await take(answer); await cycle(); } });
      } catch {
        await wait(pause);
        pause = Math.min(pause * 2, 20000);
      }
      await chrome.storage.session.get("started");
    }
  } finally { polling = false; }
}

const wake = () => { later(); poll(); };
for (const event of [chrome.tabs.onCreated, chrome.tabs.onMoved, chrome.tabs.onAttached, chrome.tabs.onDetached,
  chrome.tabGroups.onCreated, chrome.tabGroups.onUpdated, chrome.tabGroups.onMoved, chrome.tabGroups.onRemoved, chrome.windows.onCreated]) event.addListener(wake);
chrome.tabs.onUpdated.addListener((_, change) => { if (change.url || change.title || change.groupId !== undefined || change.pinned !== undefined || change.status === "complete") wake(); });
chrome.tabs.onRemoved.addListener((_, { windowId, isWindowClosing }) => { if (isWindowClosing) closing.add(windowId); wake(); });
chrome.tabs.onReplaced.addListener((added, removed) => inTurn(async () => {
  await load();
  for (const link of Object.values(saved.links)) for (const tab of Object.values(link.shadow.tabs)) if (tab.x === removed) tab.x = added;
  await save();
}));
chrome.windows.onRemoved.addListener((id) => { setTimeout(() => closing.delete(id), 5000); seen.delete(id); wake(); });
chrome.idle.onStateChanged.addListener(wake);
chrome.runtime.onStartup.addListener(wake);
chrome.runtime.onInstalled.addListener(wake);
chrome.alarms.create("sync", { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(wake);

// MARK: What the pop-up asks for

let lastJob = null;
chrome.permissions.onAdded.addListener(async () => {
  const { pending } = await chrome.storage.session.get("pending");
  await chrome.storage.session.remove("pending");
  if (pending) await inTurn(() => actions.connect(pending));
});

const actions = {
  async status({ windowId }) {
    await load();
    const here = Object.entries(saved.links).find(([, l]) => l.windowId === windowId)?.[0] || null;
    return {
      hasCode: !!access, servers: access?.servers, code: saved.code, problem, here, question: saved.question,
      seconds: lastContact ? Math.round((Date.now() - lastContact) / 1000) : null,
      missing: here ? saved.missing[here] || [] : [],
      spaces: Object.entries(saved.doc.w).filter(([, w]) => !w.d).map(([id, w]) => ({ id, name: w.n, tabs: openTabs(saved.doc, id).length, isOpen: saved.links[id]?.windowId != null }))
        .sort((a, b) => a.name.localeCompare(b.name)),
    };
  },
  /// With a code from another device, or with a server's address to make a new one.
  async connect({ job, code, servers }) {
    if (job && job === lastJob) return saved.code ? {} : { error: problem || "That didn't work." };
    lastJob = job;
    const text = code ?? makeCode(servers), found = await readCode(text);
    if (!found) return { error: "That isn't a Lindero sync code." };
    await load();
    const old = access;
    access = found;
    try {
      const answer = await ask("GET", "/v1/doc?after=0");
      if (!answer.data && answer.open === false) throw new Error("This server is in use with another code. Paste that code instead.");
      if (!answer.data && code) throw new Error("That server has nothing for this code. Connect the device that made the code first.");
      Object.assign(saved, { code: text.trim(), doc: emptyDoc(), version: 0, links: {}, missing: {}, question: null });
      remote = null;
      await take(answer);
      if (!answer.data) saved.version = (await ask("PUT", "/v1/doc", { basedOn: 0, data: await lock(access.key, saved.doc) })).version;
      await save();
    } catch (error) {
      access = old;
      return { error: problem || error.message };
    }
    wake();
    return {};
  },
  async link({ windowId, id, name, take: which }) {
    await load();
    const now = Math.max(Date.now(), newest(saved.doc) + 1);
    if (!id) { id = crypto.randomUUID(); saved.doc.w[id] = { n: name, m: now }; }
    for (const [other, link] of Object.entries(saved.links)) if (link.windowId === windowId) delete saved.links[other];
    saved.links[id] = { windowId, isFresh: true, shadow: emptyShadow(), take: which };
    await save();
    await cycle();
    return {};
  },
  async unlink({ id }) { await load(); delete saved.links[id]; delete saved.missing[id]; await save(); return {}; },
  /// Tabs that the iPad has and this window doesn't, after Edge was closed for a while.
  async missing({ id, open }) {
    await load();
    const now = Math.max(Date.now(), newest(saved.doc) + 1);
    for (const { uid } of saved.missing[id] || []) Object.assign(saved.doc.t[uid], open ? { b: now, m: now } : { d: true, m: now });
    await cycle();
    return {};
  },
  async answer({ id, close }) {
    await load();
    if (close) { await cycle({ force: id }); return {}; }
    // Back into the window, as if they had just been opened on the iPad.
    const link = saved.links[id], window = await chrome.windows.get(link.windowId, { populate: true });
    const now = Math.max(Date.now(), newest(saved.doc) + 1);
    for (const [uid, tab] of Object.entries(link.shadow.tabs)) {
      if (window.tabs.some((t) => t.id === tab.x)) continue;
      delete link.shadow.tabs[uid];
      if (saved.doc.t[uid] && !saved.doc.t[uid].d) Object.assign(saved.doc.t[uid], { b: now, m: now });
    }
    await cycle();
    return {};
  },
  async disconnect() {
    await load();
    access = null; remote = null; problem = null;
    saved = { doc: emptyDoc(), version: 0, links: {}, missing: {} };
    await save();
    chrome.action.setBadgeText({ text: "" });
    return {};
  },
  async now() { lastContact = 0; await cycle(); return {}; },
};

chrome.runtime.onMessage.addListener((message, _, answer) => {
  const action = actions[message.action];
  if (!action) return false;
  const work = message.action === "status" ? action(message) : inTurn(() => action(message));
  work.then(answer, (error) => answer({ error: error.message }));
  poll();
  return true;
});
poll();
