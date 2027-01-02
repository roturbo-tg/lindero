// Helper of Tests/sync.sh: plays the PC, and looks at what the iPad saved.
import { readFileSync, writeFileSync } from "node:fs";
import { makeCode, readCode, lock, unlock, emptyDoc, openTabs, newest } from "../edge-extension/sync-core.js";
const [what, text, file, step] = process.argv.slice(2), base = "http://127.0.0.1:8790";
const W = "11111111-0000-4000-8000-000000000001", G = "22222222-0000-4000-8000-000000000001", tab = (n) => `33333333-0000-4000-8000-00000000000${n}`;
const code = text || makeCode([base]), { key, token } = await readCode(code), headers = { Authorization: `Bearer ${token}` };
const get = async () => { const a = await (await fetch(`${base}/v1/doc`, { headers })).json(); return { version: a.version, doc: a.data ? await unlock(key, a.data) : emptyDoc() }; };
const put = async (version, doc) => { const r = await fetch(`${base}/v1/doc`, { method: "PUT", headers, body: JSON.stringify({ basedOn: version, data: await lock(key, doc) }) }); if (r.status !== 200) throw new Error(`put ${r.status}`); };
const record = (n, more = {}) => ({ w: W, u: `https://example.com/${n}`, n: `Page ${n}`, o: n * 1024, m: Date.now(), b: Date.now(), e: Date.now(), ...more });
if (what === "make") {
  await put(0, { v: 1, w: { [W]: { n: "From the PC", c: "teal", i: "bolt.fill", m: Date.now() } }, g: { [G]: { w: W, n: "Tools", c: "cyan", m: Date.now() } },
    t: { [tab(1)]: record(1), [tab(2)]: record(2, { g: G }), [tab(3)]: record(3, { g: G }), [tab(4)]: record(4) } });
  console.log(code);
} else if (what === "change") {
  const { version, doc } = await get(), m = newest(doc) + 1000;
  Object.assign(doc.t[tab(1)], { d: true, m });
  Object.assign(doc.t[tab(4)], { o: 1, m });
  doc.t[tab(5)] = record(5, { g: G, o: 2500, m });
  await put(version, doc);
} else if (what === "local") {
  // As if it had been opened right before the app closed.
  const state = JSON.parse(readFileSync(file)), space = state.workspaces.find((w) => w.name === "From the PC");
  space.tabs.push({ id: "44444444-0000-4000-8000-000000000001", title: "Mine", url: "https://example.com/mine" });
  writeFileSync(file, JSON.stringify(state));
} else {
  const state = JSON.parse(readFileSync(file)), space = state.workspaces.find((w) => w.name === "From the PC"), { doc } = await get();
  const name = (u) => u?.split("/").pop(), here = space?.tabs.map((t) => name(t.url)).join(" "), there = openTabs(doc, W).map(({ tab }) => name(tab.u)).join(" ");
  const wanted = { first: "1 2 3 4", second: "4 2 5 3", third: "4 2 5 3 mine" }[step];
  const groups = space?.groups.map((g) => g.name).join(), own = Object.values(doc.w).map((w) => w.n).join();
  console.log(`${step}: iPad ${here}, server ${there}, groups ${groups}, workspaces ${own}, color ${space?.color}`);
  process.exit(here === wanted && there === wanted && groups === "Tools" && own.split(",").length === 3 ? 0 : 1);
}
