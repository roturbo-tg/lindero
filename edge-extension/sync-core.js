// The rules for syncing one Edge window with the shared doc. No browser features here, so Tests/sync.mjs can check it.
// The doc and its merging are the same as in Sources/SyncDoc.swift.

export const emptyDoc = () => ({ v: 1, w: {}, g: {}, t: {} });
export const isPage = (url) => /^https?:\/\//.test(url || "");
const copy = (value) => structuredClone(value);

const before = (a, b) => a < b; // JavaScript compares UTF-16, and Swift is told to do the same.
function wins(mine, other, myText, otherText) {
  return mine !== other ? mine > other : !before(myText.join("|"), otherText.join("|"));
}

export function merge(a, b) {
  const result = copy(a);
  result.v = Math.max(a.v || 1, b.v || 1);
  const take = (part, text) => {
    for (const [id, other] of Object.entries(b[part])) {
      const mine = a[part][id];
      if (!mine) { result[part][id] = copy(other); continue; }
      const best = copy(wins(mine.m, other.m, text(mine), text(other)) ? mine : other);
      if (part === "t" && (mine.e != null || other.e != null)) best.e = Math.max(mine.e || 0, other.e || 0);
      result[part][id] = best;
    }
  };
  take("w", (r) => [r.d ? "1" : "0", r.n]);
  take("g", (r) => [r.n, r.c]);
  take("t", (r) => [r.d ? "1" : "0", r.u, r.n]);
  return result;
}

export const newest = (doc) => ["w", "g", "t"].flatMap((p) => Object.values(doc[p])).reduce((top, r) => Math.max(top, r.m), 0);

export function forgetOld(doc, now) {
  const limit = now - 30 * 86400000;
  const keep = (part, test) => { doc[part] = Object.fromEntries(Object.entries(doc[part]).filter(([id, r]) => test(id, r))); };
  keep("t", (_, r) => !(r.d && r.m < limit));
  keep("w", (_, r) => !(r.d && r.m < limit));
  keep("t", (_, r) => doc.w[r.w]);
  const used = new Set(Object.values(doc.t).map((r) => r.g).filter(Boolean));
  keep("g", (id, r) => used.has(id) || r.m >= limit);
  return doc;
}

export function openTabs(doc, space) {
  return Object.entries(doc.t).filter(([, r]) => r.w === space && !r.d).map(([id, tab]) => ({ id, tab }))
    .sort((a, b) => a.tab.o - b.tab.o || (a.id < b.id ? -1 : 1));
}

function place(doc, previous, space, except) {
  const low = previous == null ? undefined : doc.t[previous]?.o;
  const others = Object.entries(doc.t).filter(([id, r]) => r.w === space && !r.d && !except.has(id)).map(([, r]) => r.o);
  if (low === undefined) return (others.length ? Math.min(...others) : 2048) - 1024;
  const higher = others.filter((o) => o > low);
  return higher.length ? (low + Math.min(...higher)) / 2 : low + 1024;
}

export function keptInOrder(old, now) {
  const places = new Map(old.map((id, i) => [id, i]));
  const list = now.filter((id) => places.has(id));
  const best = list.map(() => 1), from = list.map(() => -1);
  for (let i = 0; i < list.length; i++) for (let j = 0; j < i; j++) {
    if (places.get(list[j]) < places.get(list[i]) && best[j] + 1 > best[i]) { best[i] = best[j] + 1; from[i] = j; }
  }
  let at = best.length ? best.indexOf(Math.max(...best)) : -1;
  const result = new Set();
  while (at >= 0) { result.add(list[at]); at = from[at]; }
  return result;
}

const sameOrder = (a, b) => a.length === b.length && a.every((id, i) => id === b[i]);

/// What a window looked like when it and the doc last agreed.
/// tabs: uid → { x: Edge's tab ID, u: address, s: the doc's address at that time, g, p }. groups: uid → { x, n, c }.
export const emptyShadow = () => ({ tabs: {}, groups: {}, order: [], docOrder: [], isNew: true });

/// How sure it is that an open window is this workspace: the part of its pages that are known there.
export function likeness(doc, space, shadow, tabs) {
  const known = new Set(openTabs(doc, space).map(({ tab }) => tab.u));
  for (const tab of Object.values(shadow?.tabs || {})) known.add(tab.u);
  const pages = tabs.filter((t) => isPage(t.url));
  return pages.length < 2 ? 0 : pages.filter((t) => known.has(t.url)).length / pages.length;
}

export class TooManyClosed extends Error { constructor(count) { super(`${count} tabs closed at once`); this.count = count; } }

/**
 * Compares one window with the doc.
 * window: { tabs: [{ id, url, title, groupId, pinned }], groups: [{ id, title, color }] }, tabs in order.
 * options: now, uid() for new IDs, isActive (someone is at this PC), isFresh (the window was just opened, so Edge's tab IDs are new
 * and missing tabs mean nothing), take ("window" drops what only the doc has, once), force.
 * Returns the new doc, the new shadow, and what to do in Edge. Opening tabs must wait until the doc is stored, so no two PCs do it.
 */
export function reconcile(docBefore, space, shadowBefore, window, options) {
  const doc = copy(docBefore), shadow = copy(shadowBefore);
  const { uid, isActive = true, isFresh = false, take, force = false } = options;
  const now = Math.max(options.now, newest(doc) + 1);
  const tabs = window.tabs.filter((t) => isPage(t.url));
  const todo = { open: [], go: [], close: [], group: [], pin: [], order: null };
  const byTab = new Map();
  // Linked just now: for pages that both have, this window shows how they're grouped and sorted.
  const isFirst = !!shadowBefore.isNew;
  const live = (id) => doc.t[id] && !doc.t[id].d && doc.t[id].w === space;

  // Which record belongs to which tab.
  const taken = new Set();
  if (!isFresh) {
    for (const tab of tabs) {
      const id = Object.keys(shadow.tabs).find((one) => shadow.tabs[one].x === tab.id);
      if (id) { byTab.set(tab.id, id); taken.add(id); }
    }
  }
  const rest = () => tabs.filter((t) => !byTab.has(t.id));
  const match = (tab, id) => { byTab.set(tab.id, id); taken.add(id); };
  for (const tab of rest()) {
    const found = openTabs(doc, space).find(({ id, tab: r }) => !taken.has(id) && r.u === tab.url);
    if (found) match(tab, found.id);
  }
  for (const tab of rest()) {
    const id = Object.keys(shadow.tabs).find((one) => !taken.has(one) && doc.t[one]?.w === space && shadow.tabs[one].u === tab.url);
    if (id && (isFresh || !doc.t[id].d)) match(tab, id);
  }
  if (take === "window") for (const { id } of openTabs(doc, space)) if (!taken.has(id)) Object.assign(doc.t[id], { d: true, m: now });

  // Gone from the window.
  const gone = Object.keys(shadow.tabs).filter((id) => !taken.has(id));
  if (!isFresh && isActive) {
    const closed = gone.filter(live);
    if (!force && closed.length >= 10 && closed.length * 2 > Object.keys(shadow.tabs).length) throw new TooManyClosed(closed.length);
    for (const id of closed) Object.assign(doc.t[id], { d: true, m: now });
  }
  for (const id of gone) delete shadow.tabs[id];

  // New tabs. At a PC that nobody uses, they come from Edge's own sync, and the PC in use writes them down.
  const isNewTab = new Set();
  if (isActive) for (const tab of rest()) { const id = uid(); match(tab, id); isNewTab.add(id); }
  const present = tabs.filter((t) => byTab.has(t.id)).map((tab) => ({ tab, id: byTab.get(tab.id) }));

  // Groups.
  const groupOf = new Map();
  for (const group of window.groups) {
    const members = present.filter(({ tab }) => tab.groupId === group.id);
    if (!members.length) continue;
    let id = isFresh ? null : Object.keys(shadow.groups).find((one) => shadow.groups[one].x === group.id);
    const free = (one) => doc.g[one] && ![...groupOf.values()].includes(one);
    if (!id) {
      const votes = {};
      for (const { id: one } of members) { const g = doc.t[one]?.g; if (g && free(g)) votes[g] = (votes[g] || 0) + 1; }
      id = Object.keys(votes).sort((a, b) => votes[b] - votes[a])[0];
      if (!id || votes[id] * 2 < members.length) {
        const used = new Set(openTabs(doc, space).map(({ tab }) => tab.g));
        id = Object.keys(doc.g).find((one) => used.has(one) && free(one) && doc.g[one].n === group.title && doc.g[one].c === group.color) || id;
      }
    }
    const name = group.title || "Group";
    if (!id) { if (!isActive) continue; id = uid(); doc.g[id] = { w: space, n: name, c: group.color, m: now }; }
    groupOf.set(group.id, id);
    const old = isFresh ? null : shadow.groups[id];
    if (!doc.g[id]) doc.g[id] = { w: space, n: name, c: group.color, m: now };
    else if (isFirst || (isActive && old && (old.n !== name || old.c !== group.color))) Object.assign(doc.g[id], { n: name, c: group.color, m: now });
    const changed = doc.g[id].n !== name || doc.g[id].c !== group.color;
    if (changed) todo.group.push({ groupId: group.id, title: doc.g[id].n, color: doc.g[id].c });
    shadow.groups[id] = { x: group.id, n: doc.g[id].n, c: doc.g[id].c };
  }

  // Changes made in this window.
  const order = present.map(({ id }) => id);
  const kept = keptInOrder(shadow.order, order);
  const unplaced = new Set(order.filter((id) => isNewTab.has(id) || (isActive && !isFresh && shadow.order.includes(id) && !kept.has(id))));
  order.forEach((id, at) => {
    const { tab } = present[at], old = isFresh ? null : shadow.tabs[id];
    const g = groupOf.get(tab.groupId) || null, p = !!tab.pinned;
    if (isNewTab.has(id)) {
      doc.t[id] = { w: space, u: tab.url, n: tab.title || tab.url, ...(g && { g }), ...(p && { p }), o: 0, m: now, b: now, e: now };
      doc.t[id].o = place(doc, at ? order[at - 1] : null, space, unplaced);
      unplaced.delete(id);
      shadow.tabs[id] = { x: tab.id, u: tab.url, s: tab.url, g, p };
      return;
    }
    const record = doc.t[id];
    if (record.d || record.w !== space) return;
    record.e = Math.max(record.e || 0, record.b, 1);
    if (isFirst) {
      if (g) record.g = g; else delete record.g;
      if (p) record.p = true; else delete record.p;
      record.o = (at + 1) * 1024;
      record.m = now;
    } else if (old && isActive) {
      if (old.u !== tab.url && !(old.until > options.now)) Object.assign(record, { u: tab.url, n: tab.title || tab.url, m: now });
      if ((old.g || null) !== g && (g || tab.groupId === -1 || tab.groupId == null)) { if (g) record.g = g; else delete record.g; record.m = now; }
      if (!!old.p !== p) { if (p) record.p = true; else delete record.p; record.m = now; }
      if (unplaced.has(id)) { record.o = place(doc, at ? order[at - 1] : null, space, unplaced); record.m = now; unplaced.delete(id); }
      if (record.n === record.u && tab.title && tab.title !== tab.url && tab.url === record.u) Object.assign(record, { n: tab.title, m: now });
    }
    // A page that moved on by itself while opening still counts as the address it was opened with.
    shadow.tabs[id] = { x: tab.id, u: tab.url, s: record.u, g, p, ...(old?.until > options.now && { until: old.until }) };
  });

  // Changes that came from elsewhere.
  for (const { tab, id } of present) {
    const record = doc.t[id], mine = shadow.tabs[id], old = shadowBefore.tabs[id];
    if (record.d || record.w !== space) { todo.close.push(tab.id); delete shadow.tabs[id]; continue; }
    if (record.u !== tab.url && !(old && old.s === record.u)) {
      todo.go.push({ tabId: tab.id, url: record.u });
      Object.assign(mine, { u: record.u, s: record.u, until: options.now + 8000 });
    }
    if ((record.g || null) !== mine.g) { todo.group.push({ tabId: tab.id, uid: id, to: record.g || null }); mine.g = record.g || null; }
    if (!!record.p !== mine.p) { todo.pin.push({ tabId: tab.id, pinned: !!record.p }); mine.p = !!record.p; }
  }
  const missing = [];
  for (const { id, tab } of openTabs(doc, space)) {
    if (taken.has(id) || (isNewTab.has(id))) continue;
    if ((tab.e || 0) < tab.b) { tab.e = Math.max(now, tab.b); todo.open.push({ uid: id, url: tab.u, g: tab.g || null, pinned: !!tab.p }); }
    else missing.push({ uid: id, url: tab.u, title: tab.n });
  }
  const docOrder = openTabs(doc, space).map(({ id }) => id).filter((id) => !missing.some((m) => m.uid === id));
  const old = shadowBefore.docOrder || [];
  const common = docOrder.filter((id) => old.includes(id)), oldCommon = old.filter((id) => docOrder.includes(id));
  const mineNow = order.filter((id) => shadow.tabs[id]);
  const wanted = docOrder.filter((id) => mineNow.includes(id));
  if ((todo.open.length || !sameOrder(common, oldCommon)) && (todo.open.length || !sameOrder(wanted, mineNow))) todo.order = docOrder;
  shadow.docOrder = docOrder;
  shadow.order = todo.order ? docOrder : mineNow;
  for (const id of Object.keys(shadow.groups)) if (!doc.g[id] || !Object.values(shadow.tabs).some((t) => t.g === id)) delete shadow.groups[id];
  delete shadow.isNew;
  return { doc, shadow, todo, missing };
}

// MARK: Locking, the same as SyncCode in Sources/SyncDoc.swift

export const codeStart = "lindero-sync:";
const bytes = (text) => Uint8Array.from(atob(text.replaceAll("-", "+").replaceAll("_", "/")), (c) => c.charCodeAt(0));
const base64 = (data) => { let text = ""; for (const b of new Uint8Array(data)) text += String.fromCharCode(b); return btoa(text); };
const urlSafe = (data) => base64(data).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");

export function makeCode(servers, secret = crypto.getRandomValues(new Uint8Array(32))) {
  return codeStart + urlSafe(new TextEncoder().encode(JSON.stringify({ s: servers, k: urlSafe(secret) })));
}

export async function readCode(text) {
  const code = text.trim();
  if (!code.startsWith(codeStart)) return null;
  try {
    const inside = JSON.parse(new TextDecoder().decode(bytes(code.slice(codeStart.length))));
    const secret = bytes(inside.k);
    if (secret.length !== 32 || !inside.s?.length || !inside.s.every(isPage)) return null;
    const base = await crypto.subtle.importKey("raw", secret, "HKDF", false, ["deriveBits", "deriveKey"]);
    const use = (info) => ({ name: "HKDF", hash: "SHA-256", salt: new Uint8Array(0), info: new TextEncoder().encode(info) });
    const token = urlSafe(await crypto.subtle.deriveBits(use("lindero token v1"), base, 256));
    const key = await crypto.subtle.deriveKey(use("lindero data v1"), base, { name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]);
    return { servers: inside.s, token, key };
  } catch { return null; }
}

export async function lock(key, doc) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const data = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, new TextEncoder().encode(JSON.stringify(doc))));
  const all = new Uint8Array(12 + data.length);
  all.set(iv); all.set(data, 12);
  return base64(all);
}

export async function unlock(key, text) {
  const all = bytes(text);
  return JSON.parse(new TextDecoder().decode(await crypto.subtle.decrypt({ name: "AES-GCM", iv: all.slice(0, 12) }, key, all.slice(12))));
}
