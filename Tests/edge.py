"""Two Chrome profiles as two PCs, a pretend iPad and the real service. Needs Chrome, Playwright and node."""
import json, os, subprocess, sys, tempfile, time
from playwright.sync_api import sync_playwright
root = os.getcwd(); port = 18791; data = tempfile.mkdtemp(); site = f"http://127.0.0.1:{port + 1}"
server = subprocess.Popen([sys.executable, "-I", "-u", "server/server.py"], env={**os.environ, "LINDERO_DATA": data, "LINDERO_PORT": str(port)}, stdout=subprocess.DEVNULL)
pages = tempfile.mkdtemp()
for n in "abcdefghijklmnop": open(f"{pages}/{n}.html", "w").write(f"<title>Page {n}</title>{n}")
web = subprocess.Popen([sys.executable, "-m", "http.server", str(port + 1), "--directory", pages], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
ext = root + "/edge-extension"; failures = 0
# The permission question can't be answered by a script, so this copy has the permission from the start.
import shutil
copy = tempfile.mkdtemp() + "/ext"; shutil.copytree(ext, copy)
m = json.load(open(copy + "/manifest.json")); m["host_permissions"] = m.pop("optional_host_permissions"); json.dump(m, open(copy + "/manifest.json", "w"))
def check(ok, what):
    global failures
    print("ok    " if ok else "FAILED", what)
    if not ok: failures += 1
class PC:
    def __init__(s, p, folder=None):
        s.p = p; s.folder = folder or tempfile.mkdtemp(); s.start()
    def start(s):
        s.c = s.p.chromium.launch_persistent_context(s.folder, executable_path="/usr/bin/google-chrome", headless=False,
            args=["--headless=new", f"--disable-extensions-except={copy}", f"--load-extension={copy}", "--no-sandbox"], ignore_default_args=["--disable-extensions"])
        s.w = s.c.service_workers[0] if s.c.service_workers else s.c.wait_for_event("serviceworker", timeout=20000)
        s.w.on("console", lambda m: print("   worker:", m.text[:300]) if m.type in ("error", "warning") and "refused" not in m.text.lower() else None)
        s.id = s.w.url.split("/")[2]
        s.popup = s.c.new_page(); s.popup.goto(f"chrome-extension://{s.id}/popup.html")
        s.popup.on("pageerror", lambda e: print("   popup:", e))
    def js(s, code, arg=None): return s.w.evaluate(code, arg)
    def send(s, action, **more):
        return s.popup.evaluate("([m]) => chrome.runtime.sendMessage(m)", [{"action": action, **more}])
    def window(s, names, group=None):
        return s.js("""async ([urls, group]) => { const w = await chrome.windows.create({ url: urls }); if (group) { const t = (await chrome.tabs.query({ windowId: w.id })).filter((_, i) => group.includes(i)).map(t => t.id);
          const g = await chrome.tabs.group({ tabIds: t, createProperties: { windowId: w.id } }); await chrome.tabGroups.update(g, { title: "Tools", color: "cyan" }); } return w.id; }""", [[f"{site}/{n}.html" for n in names], group])
    def tabs(s, w): return s.js("""async (w) => { const gs = await chrome.tabGroups.query({}); return (await chrome.tabs.query({ windowId: w })).map(t => (t.url || t.pendingUrl).split('/').pop().replace('.html', '') + (t.groupId > 0 ? '@' + gs.find(g => g.id === t.groupId).title : '') + (t.pinned ? '!' : '')).join(' ') }""", w)
NODE = """
import { readCode, lock, unlock, openTabs, newest } from "%s/edge-extension/sync-core.js";
const [code, script] = [process.argv[1], process.argv[2]], { key, token } = await readCode(code), base = "http://127.0.0.1:%d/v1/doc", headers = { Authorization: `Bearer ${token}` };
const got = await (await fetch(base, { headers })).json(), doc = await unlock(key, got.data), now = Math.max(Date.now(), newest(doc) + 1);
const space = (n) => Object.keys(doc.w).find(k => doc.w[k].n === n && !doc.w[k].d), name = (t) => t.u.split('/').pop().replace('.html', '');
const tab = (w, n) => Object.values(doc.t).find(t => t.w === space(w) && name(t) === n && !t.d), url = (n) => '%s/' + n + '.html', uid = () => crypto.randomUUID();
const list = (w) => openTabs(doc, space(w)).map(({ tab: t }) => name(t) + (t.g ? '@' + doc.g[t.g].n : '') + (t.p ? '!' : '')).join(' ');
if (script) { await eval(`(async () => { ${script} })()`); const r = await fetch(base, { method: 'PUT', headers, body: JSON.stringify({ basedOn: got.version, data: await lock(key, doc) }) }); if (r.status !== 200) throw new Error(r.status); }
console.log(JSON.stringify(Object.fromEntries(Object.values(doc.w).filter(w => !w.d).map(w => [w.n, list(w.n)]))));
""" % (root, port, site)
def pad(code, script=""):
    r = subprocess.run(["node", "--input-type=module", "-e", NODE, code, script], capture_output=True, text=True)
    if r.returncode: print(r.stderr[:800])
    return json.loads(r.stdout or "{}")
def until(what, test, seconds=12):
    end = time.time() + seconds; got = None
    while time.time() < end:
        got = test()
        if got is True or (isinstance(got, tuple) and got[0] == got[1]): return check(True, what)
        time.sleep(0.4)
    check(False, f"{what}: {got}")
def still(what, test, seconds=5): time.sleep(seconds); got = test(); check(got[0] == got[1], f"{what}: {got if got[0] != got[1] else ''}")
try:
    with sync_playwright() as p:
        one = PC(p)
        w = one.window("abcd", [1, 2])
        r = one.send("connect", servers=[f"http://127.0.0.1:{port}"]); check(r == {}, f"connect {r}")
        code = one.send("status", windowId=w)["code"]
        r = one.send("link", windowId=w, name="Work", take="window"); check(r == {}, f"link {r}")
        until("the window is on the server", lambda: (pad(code).get("Work"), "a b@Tools c@Tools d"))
        pad(code, "const n = tab('Work','b'); doc.t[uid()] = { w: n.w, u: url('e'), n: 'E', g: n.g, o: n.o + 1, m: now, b: now }; Object.assign(tab('Work','a'), { d: true, m: now })")
        until("a tab opened and one closed on the iPad", lambda: (one.tabs(w), "b@Tools e@Tools c@Tools d"))
        still("and nothing comes back", lambda: (pad(code)["Work"], "b@Tools e@Tools c@Tools d"))
        pad(code, "Object.assign(tab('Work','d'), { u: url('f'), o: 1, m: now }); const g = uid(); doc.g[g] = { w: space('Work'), n: 'New', c: 'red', m: now }; Object.assign(tab('Work','c'), { g, m: now, o: 99999 })")
        until("address, order and a new group from the iPad", lambda: (one.tabs(w), "f b@Tools e@Tools c@New"))
        still("stable", lambda: (pad(code)["Work"], "f b@Tools e@Tools c@New"))
        one.js("async ([w, u]) => { const t = await chrome.tabs.query({ windowId: w }); await chrome.tabs.remove(t[1].id); await chrome.tabs.create({ windowId: w, url: u, index: 0 }); }", [w, f"{site}/g.html"])
        until("opened and closed at the PC", lambda: (pad(code)["Work"], "g f e@Tools c@New"))
        time.sleep(8)
        one.js("async ([w, u]) => { const t = await chrome.tabs.query({ windowId: w }); await chrome.tabs.update(t[1].id, { url: u }); await chrome.tabs.move(t[0].id, { index: -1 }); await chrome.tabs.update(t[0].id, { pinned: true }) }", [w, f"{site}/h.html"])
        until("address, place and pin at the PC", lambda: (pad(code)["Work"], "g! h e@Tools c@New"))
        # Closing the workspace's window is not closing its tabs.
        one.js("(w) => chrome.windows.remove(w)", w)
        still("closing the window closes nothing on the iPad", lambda: (pad(code)["Work"], "g! h e@Tools c@New"), 7)
        pad(code, "Object.assign(tab('Work','h'), { u: url('i'), m: now }); const n = tab('Work','g'); doc.t[uid()] = { w: n.w, u: url('j'), n: 'J', o: 999999, m: now, b: now }")
        w = one.window("ghec", [2])
        until("the window is recognized, and gets what happened meanwhile", lambda: (one.tabs(w).replace("!", "").replace("@Tools", "").replace("@New", ""), "g i e c j"), 25)
        still("stable after that", lambda: (pad(code)["Work"].replace("!", "").replace("@Tools", "").replace("@New", ""), "g i e c j"))
        # A second PC, with the same window through Edge's own sync
        two = PC(p)
        r = two.send("connect", code=code); check(r == {}, f"second PC {r}")
        check([s["name"] for s in two.send("status", windowId=1)["spaces"]] == ["Work"], "knows the workspaces")
        v = two.window("giecj")
        r = two.send("link", windowId=v, id=next(s["id"] for s in two.send("status", windowId=v)["spaces"]), take="both"); check(r == {}, f"link {r}")
        still("no tab twice", lambda: (len(pad(code)["Work"].split()), 5))
        # Restart of the whole browser with the window restored by hand
        two.c.close()
        two.start(); v = two.window("giecj")
        until("linked again after a restart", lambda: (two.send("status", windowId=v)["here"] is not None, True), 25)
        # Too many at once
        big = one.window("abcdefghijklmnop")
        one.send("link", windowId=big, name="Big", take="window")
        until("second workspace", lambda: (len(pad(code).get("Big", "").split()), 16))
        one.js("async (w) => { const t = await chrome.tabs.query({ windowId: w }); await chrome.tabs.remove(t.slice(0, 12).map(t => t.id)); }", big)
        until("asks about 12 closed tabs", lambda: ((one.send("status", windowId=big)["question"] or {}).get("count"), 12))
        check(len(pad(code)["Big"].split()) == 16, "and waits")
        one.popup.reload(); time.sleep(1); one.popup.screenshot(path="/tmp/popup-ask.png", full_page=True)
        one.send("answer", id=next(s["id"] for s in one.send("status", windowId=big)["spaces"] if s["name"] == "Big"), close=False)
        until("opens them again", lambda: (len(one.tabs(big).split()), 16), 20)
        # Without the server
        server.terminate(); server.wait()
        one.js("async ([w, u]) => { await chrome.tabs.create({ windowId: w, url: u }) }", [big, f"{site}/a.html?offline"]); time.sleep(3)
        server = subprocess.Popen([sys.executable, "-I", "-u", "server/server.py"], env={**os.environ, "LINDERO_DATA": data, "LINDERO_PORT": str(port)}, stdout=subprocess.DEVNULL)
        until("changes made without the server arrive later", lambda: "offline" in pad(code).get("Big", "") or "not yet", 45)
        three = PC(p); three.popup.set_viewport_size({"width": 380, "height": 700}); three.popup.screenshot(path="/tmp/popup-setup.png", full_page=True)
        three.send("connect", code=code); three.popup.reload(); time.sleep(1); three.popup.screenshot(path="/tmp/popup-link.png", full_page=True)
finally:
    server.terminate(); web.terminate()
print("FAILED" if failures else "All Edge checks passed"); sys.exit(1 if failures else 0)
