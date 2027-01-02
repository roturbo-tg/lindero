// The sync half of the pop-up. popup.js has the file half and the small helpers.
(() => {
  const $ = (id) => document.getElementById(id), say = (text) => { $("message").textContent = text; };
  const plural = (n, word = "tab") => `${n} ${word}${n === 1 ? "" : "s"}`;
  let windowId, now;
  const send = (action, more = {}) => chrome.runtime.sendMessage({ action, windowId, ...more });

  async function run(action, more, done) {
    document.body.inert = true;
    say("One moment…");
    const answer = await send(action, more).catch((error) => ({ error: error.message }));
    document.body.inert = false;
    say(answer?.error || done || "");
    await show();
    return !answer?.error;
  }

  async function show() {
    now = await send("status");
    $("setup").hidden = now.hasCode;
    $("synced").hidden = !now.hasCode;
    if (!now.hasCode) return;
    $("state").textContent = now.problem || (now.seconds === null ? "Connecting…" : now.seconds < 40 ? "Connected, up to date." : `Last connected ${now.seconds > 120 ? `${Math.round(now.seconds / 60)} minutes` : `${now.seconds} seconds`} ago.`);
    $("state").classList.toggle("warn", !!now.problem);
    const here = now.spaces.find((s) => s.id === now.here);
    $("link").hidden = !!here;
    $("linked").hidden = !here;
    if (here) {
      $("linkedName").textContent = here.name;
      $("linkedState").textContent = `This window syncs, with ${plural(here.tabs)}.`;
      $("missing").hidden = !now.missing.length;
      $("missingText").textContent = `The iPad has ${plural(now.missing.length)} that ${now.missing.length === 1 ? "isn't" : "aren't"} in this window.`;
      $("missingText").title = now.missing.map((m) => m.title).join("\n");
    } else if (!$("space").options.length) {
      const free = now.spaces.filter((s) => !s.isOpen);
      $("space").replaceChildren(...free.map((s) => new Option(`${s.name} (${plural(s.tabs)})`, s.id)), new Option("A new workspace", ""));
      choose();
    }
    const asked = now.spaces.find((s) => s.id === now.question?.id);
    $("ask").hidden = !asked;
    if (asked) $("askTitle").textContent = `${plural(now.question.count)} closed at once in ${asked.name}`;
  }

  function choose() {
    const isNew = !$("space").value;
    $("newName").hidden = !isNew;
    $("spaceName").required = isNew;
    $("which").hidden = isNew;
  }
  $("space").onchange = choose;

  /// Edge asks before an extension may talk to a new address.
  async function allowed(servers, pending) {
    // The pop-up may close while Edge asks. sync.js then goes on with this by itself.
    chrome.storage.session.set({ pending });
    const origins = servers.map((s) => `${new URL(s).protocol}//${new URL(s).hostname}/*`);
    return chrome.permissions.request({ origins }).catch(() => false);
  }

  $("fromCode").onsubmit = async (event) => {
    event.preventDefault();
    const code = $("code").value.trim();
    let servers;
    try { servers = JSON.parse(atob(code.replace("lindero-sync:", "").replaceAll("-", "+").replaceAll("_", "/"))).s; } catch { return say("That isn't a Lindero sync code."); }
    const job = crypto.randomUUID();
    if (!(await allowed(servers, { job, code }))) return say("Edge has to be allowed to reach the server.");
    await run("connect", { job, code }, "Connected. Now choose which workspace this window is.");
  };
  $("fromServer").onsubmit = async (event) => {
    event.preventDefault();
    const servers = $("server").value.trim().split(/[\s,]+/).map((s) => (/^https?:\/\//.test(s) ? s : `http://${s}`).replace(/\/+$/, ""));
    try { servers.forEach((s) => new URL(s)); } catch { return say("That isn't an address."); }
    const job = crypto.randomUUID();
    if (!(await allowed(servers, { job, servers }))) return say("Edge has to be allowed to reach the server.");
    await run("connect", { job, servers }, "Done. Link this window, then copy the code for the iPad.");
  };
  $("link").onsubmit = async (event) => {
    event.preventDefault();
    const id = $("space").value, name = $("spaceName").value.trim();
    if (!id && !name) return;
    await run("link", { id, name, take: id ? document.querySelector("[name=take]:checked").value : "window" }, "This window syncs now.");
  };
  $("unlink").onclick = () => run("unlink", { id: now.here }, "This window no longer syncs. Its tabs stay.");
  $("missingOpen").onclick = () => run("missing", { id: now.here, open: true });
  $("missingClose").onclick = () => run("missing", { id: now.here, open: false });
  $("askYes").onclick = () => run("answer", { id: now.question.id, close: true });
  $("askNo").onclick = () => run("answer", { id: now.question.id, close: false });
  $("now").onclick = () => run("now", {}, "Synced.");
  $("copy").onclick = async () => { await navigator.clipboard.writeText(now.code); say("Copied. Keep it in 1Password: whoever has it can read your tabs."); };
  let sure = false;
  $("disconnect").onclick = async () => {
    if (!sure) { sure = true; return say("This PC forgets the sync code. Your tabs stay. Press Disconnect again if that's what you want."); }
    sure = false;
    await run("disconnect", {}, "Disconnected.");
  };
  (async () => { windowId = (await chrome.windows.getCurrent()).id; await show(); setInterval(() => { if (!document.body.inert) show(); }, 3000); })();
})();
