const page = (n) => `http://lvh.me:8099/ads.html?way=${n}`;
const ways = [
  () => window.open(page(0)),
  () => document.getElementById("link").click(),
  () => chrome.tabs.create({ url: page(2) }),
  () => chrome.windows.create({ url: page(3) }),
  () => chrome.windows.create({ url: "popup.html?way=4", type: "popup", focused: true, width: 400, height: 500 }),
  () => window.open("popup.html?way=5", "_blank"),
  () => chrome.tabs.create({ url: chrome.runtime.getURL("popup.html?way=6") }),
  () => chrome.runtime.sendMessage("x").catch(() => 0).then(() => chrome.tabs.create({ url: "popup.html?way=7", active: true })),
];
// Opened as a tab, it does nothing.
if (!location.search) setTimeout(async () => {
  const { next = 0 } = await chrome.storage.local.get("next");
  await chrome.storage.local.set({ next: next + 1 });
  document.getElementById("note").textContent = `way ${next}`;
  try { await ways[next](); } catch (error) { document.getElementById("note").textContent += ` ${error}`; }
}, 2500);
