// node Tests/sync.mjs: checks the rules in edge-extension/sync-core.js, and that Tests/sync-vectors.json still holds.
import { readFileSync, writeFileSync } from "node:fs";
import { emptyDoc, emptyShadow, merge, reconcile, openTabs, likeness, TooManyClosed, makeCode, readCode, lock, unlock, keptInOrder, forgetOld } from "../edge-extension/sync-core.js";
let failures = 0, count = 0;
const check = (ok, what) => { count++; if (!ok) { failures++; console.log("FAILED", what); } };
const same = (a, b, what) => check(JSON.stringify(a) === JSON.stringify(b), `${what}: ${JSON.stringify(a)} is not ${JSON.stringify(b)}`);

// A pretend Edge window that does what reconcile asks.
let clock = 1000, ids = 0, tabIDs = 100;
const uid = () => `00000000-0000-4000-8000-${String(++ids).padStart(12, "0")}`;
class PC {
  constructor(urls = [], groups = []) { this.groups = groups; this.tabs = urls.map((u) => this.make(u)); this.shadow = emptyShadow(); }
  make(u, groupId = -1) { return { id: ++tabIDs, url: `https://${u}/`, title: u, groupId, pinned: false }; }
  reopen() { for (const t of this.tabs) t.id = ++tabIDs; this.fresh = true; }
  sync(doc, options = {}) {
    const r = reconcile(doc, "W", this.shadow, { tabs: this.tabs, groups: this.groups }, { now: ++clock, uid, isFresh: !!this.fresh || !!this.shadow.isNew, ...options });
    this.fresh = false; this.shadow = r.shadow; this.missing = r.missing;
    const t = r.todo;
    this.tabs = this.tabs.filter((x) => !t.close.includes(x.id));
    for (const go of t.go) Object.assign(this.tabs.find((x) => x.id === go.tabId), { url: go.url, title: "moved" });
    for (const g of t.group) {
      if (g.groupId) Object.assign(this.groups.find((x) => x.id === g.groupId), { title: g.title, color: g.color });
      else this.tabs.find((x) => x.id === g.tabId).groupId = this.groupFor(g.to, r.doc);
    }
    for (const p of t.pin) this.tabs.find((x) => x.id === p.tabId).pinned = p.pinned;
    for (const o of t.open) { const n = { id: ++tabIDs, url: o.url, title: o.url, groupId: this.groupFor(o.g, r.doc), pinned: o.pinned }; this.tabs.push(n); this.shadow.tabs[o.uid] = { x: n.id, u: o.url, s: o.url, g: o.g, p: o.pinned }; }
    if (t.order) { const at = (x) => t.order.findIndex((id) => this.shadow.tabs[id]?.x === x.id); this.tabs.sort((a, b) => at(a) - at(b)); }
    this.last = t;
    return r.doc;
  }
  groupFor(id, doc) {
    if (!id) return -1;
    let x = this.shadow.groups[id]?.x;
    if (!x || !this.groups.some((g) => g.id === x)) { x = ++tabIDs; this.groups.push({ id: x, title: doc.g[id].n, color: doc.g[id].c }); this.shadow.groups[id] = { x, n: doc.g[id].n, c: doc.g[id].c }; }
    return x;
  }
  get list() { return this.tabs.map((t) => t.url.slice(8, -1)).join(" "); }
}
const list = (doc) => openTabs(doc, "W").map(({ tab }) => tab.u.slice(8, -1)).join(" ");
const id = (doc, name) => Object.keys(doc.t).find((k) => doc.t[k].u === `https://${name}/` && !doc.t[k].d);
const change = (doc, name, what) => { const d = structuredClone(doc); Object.assign(d.t[id(d, name)], what, { m: ++clock }); return d; };
const add = (doc, name, o, more = {}) => { const d = structuredClone(doc), m = ++clock; d.t[uid()] = { w: "W", u: `https://${name}/`, n: name, o, m, b: m, ...more }; return d; };
const quiet = (pc, doc, what) => { const again = pc.sync(doc); same(again, doc, `${what}: nothing more to say`); same(pc.last, { open: [], go: [], close: [], group: [], pin: [], order: null }, `${what}: nothing more to do`); };

// One PC
let doc = { ...emptyDoc(), w: { W: { n: "Work", m: 1 } } };
const pc = new PC(["a", "b", "c", "d"], [{ id: 1, title: "G", color: "blue" }]);
pc.tabs[1].groupId = pc.tabs[2].groupId = 1;
doc = pc.sync(doc);
same(list(doc), "a b c d", "first link");
check(doc.t[id(doc, "b")].g && doc.t[id(doc, "b")].g === doc.t[id(doc, "c")].g && Object.values(doc.g)[0].n === "G", "group");
quiet(pc, doc, "first link");

// From the iPad: a new tab, a closed one, another address, another order
doc = add(doc, "new", 1500);
doc = pc.sync(doc);
same(pc.list, "a new b c d", "opened in its place");
quiet(pc, doc, "opened");
doc = pc.sync(change(doc, "a", { d: true }));
same(pc.list, "new b c d", "closed");
doc = pc.sync(change(doc, "d", { u: "https://d2/" }));
same(pc.list, "new b c d2", "other address");
// The page moves on by itself right after that: not a change.
pc.tabs[3].url = "https://d2-login/";
doc = pc.sync(doc);
same(list(doc), "new b c d2", "a page that moves by itself while opening isn't a change");
quiet(pc, doc, "moved by itself");
clock += 30000;
doc = pc.sync(doc);
pc.tabs[3].url = "https://d3/";
doc = pc.sync(doc);
same(list(doc), "new b c d3", "but one later on is");
doc = pc.sync(change(doc, "d3", { o: 10 }));
same(pc.list, "d3 new b c", "moved on the iPad");
quiet(pc, doc, "moved");
doc = pc.sync(change(doc, "new", { g: doc.t[id(doc, "b")].g }));
check(pc.tabs[1].groupId === pc.tabs[2].groupId, "into a group on the iPad");
doc.g[doc.t[id(doc, "b")].g] = { ...doc.g[doc.t[id(doc, "b")].g], n: "Renamed", m: ++clock };
doc = pc.sync(doc);
same(pc.groups[0].title, "Renamed", "group renamed on the iPad");
quiet(pc, doc, "renamed");

// From the PC
pc.tabs.push(pc.make("e"));
pc.tabs.splice(0, 1);
pc.groups[0].title = "Again";
doc = pc.sync(doc);
same(list(doc), "new b c e", "opened and closed at the PC");
check(Object.values(doc.g).some((g) => g.n === "Again"), "renamed at the PC");
pc.tabs.unshift(pc.tabs.pop());
doc = pc.sync(doc);
same(list(doc), "e new b c", "moved at the PC");
check(Object.values(doc.t).filter((t) => t.m === clock).length <= 1, "only the moved tab is written");
quiet(pc, doc, "PC");

// Edge closes and opens again: nothing is taken for closed, and iPad changes in between arrive
let away = add(change(change(doc, "b", { d: true }), "c", { u: "https://c2/" }), "x", 9000);
pc.reopen();
doc = pc.sync(away);
same(pc.list, "e new c2 x", "after a restart");
quiet(pc, doc, "restart");
pc.reopen();
pc.tabs.pop();
doc = pc.sync(doc);
same(list(doc), "e new c2 x", "missing after a restart isn't closed");
same(pc.missing.map((m) => m.url), ["https://x/"], "but is listed");

// A second PC gets the same window through Edge's own sync
const second = new PC(["e", "new", "c2"]);
second.shadow = structuredClone(pc.shadow);
second.reopen();
doc = second.sync(doc, { isActive: false });
same(second.list, "e new c2", "nothing twice");
second.tabs.push(second.make("mine"));
second.tabs[0].url = "https://e-expired/";
let after = second.sync(doc, { isActive: false });
same(list(after), list(doc), "a PC that nobody uses writes nothing down");
after = second.sync(doc, { isActive: true });
same(list(after).split(" ").filter((n) => n === "mine").length, 1, "but does when someone is back");
check(!list(after).includes("expired"), "without what pages did meanwhile");
const both = merge(after, pc.sync(doc));
same(both, merge(pc.sync(doc), after), "merging gives the same both ways");

// An iPad tab is opened by one PC only
let opened = add(after, "once", 9999);
opened = second.sync(opened);
pc.tabs = pc.tabs.filter(() => true);
const before = pc.tabs.length;
pc.sync(opened);
check(!pc.list.includes("once") && pc.tabs.length === before, "the other PC waits for Edge's own sync");

// Linking a window to a workspace the iPad has already
let mixed = add(add(add({ ...emptyDoc(), w: { W: { n: "W", m: 1 } } }, "b", 1024), "old", 2048), "a", 3072);
const keep = new PC(["a", "b", "c"]);
const one = keep.sync(mixed, { take: "window" });
same(list(one), "a b c", "this window's tabs win");
same(keep.list, "a b c", "and it stays as it is");
const all = new PC(["a", "b", "c"]);
const combined = all.sync(mixed);
same(all.list.split(" ").sort(), ["a", "b", "c", "old"], "or both are combined");
quiet(all, combined, "combined");

// Mistakes
const big = new PC(Array.from({ length: 30 }, (_, i) => `t${i}`));
let many = big.sync({ ...emptyDoc(), w: { W: { n: "W", m: 1 } } });
big.tabs.splice(0, 20);
try { big.sync(many); check(false, "20 tabs closed at once has to be asked about"); } catch (e) { check(e instanceof TooManyClosed && e.count === 20, "asks"); }
big.shadow = structuredClone(big.shadow);
same(openTabs(big.sync(many, { force: true }), "W").length, 10, "and goes through when told to");
check(likeness(many, "W", null, big.tabs) === 1 && likeness(many, "W", null, new PC(["q", "r", "t25"]).tabs) < 0.5, "recognizes a window");
check([...keptInOrder(["a", "b", "c", "d"], ["d", "a", "b", "c"])].join("") === "cba", "only what moved");
many.t[id(many, "t1")].d = true;
check(Object.keys(forgetOld(structuredClone(many), clock + 40 * 86400000).t).length === 29, "old closed tabs are forgotten");

// Random use by a PC and an iPad that isn't picky: both must end up the same.
let seed = 7; const rnd = (n) => (seed = (seed * 48271) % 2147483647) % n;
for (let round = 0; round < 300; round++) {
  const p = new PC(Array.from({ length: 3 + rnd(6) }, (_, i) => `r${round}-${i}`), [{ id: 5000 + round, title: "R", color: "red" }]);
  for (const t of p.tabs.slice(1, 1 + rnd(3))) t.groupId = 5000 + round;
  let d = p.sync({ ...emptyDoc(), w: { W: { n: "W", m: 1 } } });
  for (let step = 0; step < 12; step++) {
    clock += 25000;
    const open = openTabs(d, "W");
    const fromPad = rnd(2);
    if (fromPad) {
      const at = open[rnd(open.length)]?.tab.u.slice(8, -1);
      switch (rnd(4)) {
        case 0: d = add(d, `i${round}-${step}`, rnd(9000)); break;
        case 1: if (open.length > 2) d = change(d, at, { d: true }); break;
        case 2: if (at) d = change(d, at, { u: `https://n${round}-${step}/` }); break;
        case 3: if (at) d = change(d, at, { o: rnd(9000) }); break;
      }
    } else {
      const at = rnd(p.tabs.length);
      switch (rnd(4)) {
        case 0: p.tabs.splice(at, 0, p.make(`p${round}-${step}`)); break;
        case 1: if (p.tabs.length > 2) p.tabs.splice(at, 1); break;
        case 2: if (p.tabs[at]) p.tabs[at].url = `https://m${round}-${step}/`; break;
        case 3: if (p.tabs[at]) p.tabs.splice(rnd(p.tabs.length), 0, p.tabs.splice(at, 1)[0]); break;
      }
    }
    if (fromPad && rnd(3) === 0) p.reopen();
    d = p.sync(d);
    d = p.sync(d);
    if (p.list !== list(d)) { check(false, `round ${round} step ${step}: ${p.list} | ${list(d)}`); break; }
  }
}

// The same file is read by Tests/main.swift.
const file = new URL("./sync-vectors.json", import.meta.url);
if (process.argv[2] === "write") {
  const secret = new Uint8Array(32).map((_, i) => i * 7 % 256);
  const code = makeCode(["http://192.168.1.10:8790", "http://100.64.0.1:8790"], secret);
  const { key, token } = await readCode(code);
  const a = { v: 1, w: { A: { n: "One", c: "green", i: "star", m: 5 }, B: { n: "é", m: 7, d: true } }, g: { G: { w: "A", n: "x", c: "red", m: 3 } },
    t: { T1: { w: "A", u: "https://a/", n: "a", g: "G", o: 1024, m: 10, b: 1 }, T2: { w: "A", u: "https://b/", n: "b", o: 2048, m: 11, b: 1, e: 4 }, T3: { w: "A", u: "https://c/", n: "c", o: 1536.5, m: 12, b: 1, d: true } } };
  const b = { v: 1, w: { A: { n: "Two", c: "#c03a2b", m: 5 }, B: { n: "z", m: 6 } }, g: { G: { w: "A", n: "y", c: "red", m: 3 }, H: { w: "A", n: "h", c: "pink", m: 1 } },
    t: { T1: { w: "A", u: "https://a2/", n: "a", o: 1024, m: 10, b: 1, e: 2 }, T2: { w: "A", u: "https://b/", n: "B", o: 512, m: 15, b: 1 }, T3: { w: "A", u: "https://c/", n: "c", o: 1536.5, m: 12, b: 1 } } };
  writeFileSync(file, JSON.stringify({ code, token, locked: await lock(key, a), a, b, merged: merge(a, b) }, null, 1) + "\n");
}
const v = JSON.parse(readFileSync(file));
const read = await readCode(v.code);
same(read.token, v.token, "token");
same(await unlock(read.key, v.locked), v.a, "locked doc");
const sorted = (x) => JSON.stringify(x, (_, y) => (y && typeof y === "object" && !Array.isArray(y) ? Object.fromEntries(Object.entries(y).sort()) : y));
same(sorted(merge(v.a, v.b)), sorted(v.merged), "merge");
same(sorted(merge(v.b, v.a)), sorted(v.merged), "merge the other way");
check((await readCode("lindero-sync:abc")) === null && (await readCode("hello")) === null, "bad codes");
console.log(failures ? `${failures} of ${count} checks failed` : `All ${count} sync checks passed`);
process.exit(failures ? 1 : 0);
