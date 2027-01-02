const $ = (id) => document.getElementById(id);
const say = (text) => { $("message").textContent = text; };

// This window's tabs and groups, in the form that Sources/Model.swift reads (EdgeExport).
async function readWindow() {
  const tabs = await chrome.tabs.query({ currentWindow: true });
  const groups = await chrome.tabGroups.query({ windowId: tabs[0].windowId });
  return {
    groups: groups.map((g) => ({ id: g.id, title: g.title || "", color: g.color, collapsed: g.collapsed })),
    tabs: tabs.map((t) => {
      const tab = { url: t.url || t.pendingUrl || "", title: t.title || "" };
      if (t.groupId !== chrome.tabGroups.TAB_GROUP_ID_NONE) tab.group = t.groupId;
      if (t.active) tab.active = true;
      return tab;
    }),
  };
}

// Everything in Edge's favorites, folders included.
async function readFavorites() {
  const simple = (node) => node.children ? { title: node.title, children: node.children.map(simple) } : { title: node.title, url: node.url };
  const [root] = await chrome.bookmarks.getTree();
  return root.children.map(simple);
}

// Favorites alone are worth a file too.
let hasKept = false;
const allowSave = () => { $("save").disabled = !hasKept && !$("favorites").checked; };
$("favorites").onchange = allowSave;

const isPage = (tab) => /^https?:/.test(tab.url);
const plural = (n, word = "tab") => `${n} ${word}${n === 1 ? "" : "s"}`;
const key = (w) => w.groups.map((g) => g.title).sort().join("\n");

async function show() {
  const { kept = [] } = await chrome.storage.local.get("kept");
  $("kept").replaceChildren(...kept.map((w, i) => {
    const row = document.createElement("li");
    const text = document.createElement("span");
    text.textContent = w.name;
    const detail = document.createElement("small");
    detail.textContent = `${plural(w.tabs.filter(isPage).length)}, ${plural(w.groups.length, "group")}`;
    text.append(detail);
    const remove = document.createElement("button");
    remove.className = "plain";
    remove.textContent = "Remove";
    remove.ariaLabel = `Remove ${w.name}`;
    remove.onclick = async () => { kept.splice(i, 1); await chrome.storage.local.set({ kept }); show(); };
    row.append(text, remove);
    return row;
  }));
  hasKept = kept.length > 0;
  allowSave();
  return kept;
}

function download(name, content) {
  const link = document.createElement("a");
  link.href = URL.createObjectURL(new Blob([JSON.stringify(content, null, 1)], { type: "application/json" }));
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 10000);
}

$("form").onsubmit = async (event) => {
  event.preventDefault();
  const name = $("name").value.trim();
  if (!name) return;
  const { kept = [] } = await chrome.storage.local.get("kept");
  const next = kept.filter((w) => w.name.toLowerCase() !== name.toLowerCase());
  next.push({ name, ...(await readWindow()) });
  await chrome.storage.local.set({ kept: next });
  await show();
  say(`${name} is kept. Switch to the next workspace and do the same, or save the file.`);
};

$("save").onclick = async () => {
  const { kept = [] } = await chrome.storage.local.get("kept");
  const file = { kind: "lindero-edge-export", windows: kept };
  if ($("favorites").checked) file.favorites = await readFavorites();
  download("lindero-from-edge.json", file);
  say("Saved to your downloads. Put it on the iPad and open it from Lindero's Settings.");
};

$("log").onclick = async () => {
  const { log = [] } = await chrome.storage.local.get("log");
  download("lindero-edge-log.json", log);
  say("Test log saved. It has window and group names in it, but no pages.");
};

(async () => {
  const here = await readWindow();
  $("count").textContent = `${plural(here.tabs.filter(isPage).length)} in ${plural(here.groups.length, "group")} in this window.`;
  const kept = await show();
  // A workspace kept before is recognised by its groups, so its name doesn't have to be typed again.
  const known = here.groups.length ? kept.find((w) => key(w) === key(here)) : null;
  $("name").value = known ? known.name : "";
  $("name").focus();
})();
