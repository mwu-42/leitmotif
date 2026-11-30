import Foundation

/// The PC's page: the clusters side by side, a chat's messages beside them, and a box to send from. Its
/// script is `/app.js` (the page's policy runs no inline script). Message text is only ever set as
/// text, never as HTML.
enum Page {
    /// Which page this is (changes with it), for a page left open across a new build.
    static let version = String(Ids.sha256(html + script).prefix(12))

    static let html = #"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>leitmotif</title>
<style>
:root {
  --bg: #f5f5f7; --panel: #ffffff; --line: #e3e3e8; --text: #1d1d1f; --dim: #6e6e73;
  --accent: #0a84ff; --mine: #0a84ff; --mine-text: #fff; --theirs: #e9e9eb; --theirs-text: #1d1d1f;
  --dot: #0a84ff; --warn: #b25000;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #161617; --panel: #1f1f21; --line: #333336; --text: #f5f5f7; --dim: #98989d;
    --theirs: #2c2c2e; --theirs-text: #f5f5f7; --warn: #ff9f0a;
  }
}
* { box-sizing: border-box; }
[hidden] { display: none !important; }
html, body { height: 100%; margin: 0; }
body { background: var(--bg); color: var(--text); font: 14px/1.4 "Segoe UI", system-ui, -apple-system, sans-serif; display: flex; flex-direction: column; }
header { display: flex; align-items: center; gap: 12px; padding: 10px 16px; border-bottom: 1px solid var(--line); background: var(--panel); }
header h1 { font-size: 16px; margin: 0; font-weight: 600; }
#status { color: var(--dim); font-size: 12px; margin-left: auto; }
#note { padding: 8px 16px; color: var(--warn); display: none; border-bottom: 1px solid var(--line); }
main { flex: 1; display: flex; min-height: 0; }
#clusters { flex: 1; display: flex; gap: 12px; padding: 12px; overflow-x: auto; align-items: flex-start; min-width: 0; }
.cluster { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; width: 250px; flex: 0 0 250px; max-height: 100%; display: flex; flex-direction: column; }
.cluster h2 { font-size: 13px; margin: 0; padding: 10px 12px; border-bottom: 1px solid var(--line); display: flex; justify-content: space-between; }
.cluster h2 .count { color: var(--accent); }
.cluster ul { list-style: none; margin: 0; padding: 4px; overflow-y: auto; }
.cluster li button { all: unset; box-sizing: border-box; width: 100%; display: flex; align-items: center; gap: 8px; padding: 7px 8px; border-radius: 7px; cursor: pointer; }
.cluster li button:hover, .cluster li button:focus-visible { background: var(--bg); }
.cluster li button.open { background: var(--accent); color: #fff; }
.cluster li button.open .when { color: #ffffffcc; }
.dot { width: 8px; height: 8px; border-radius: 50%; flex: 0 0 8px; }
.name.group { white-space: normal; overflow-wrap: anywhere; }
.cluster li.sub { color: var(--dim); font-size: 11px; font-weight: 600; padding: 10px 8px 2px; }
.cluster li.in button { padding-left: 20px; }
.unread .dot { background: var(--dot); }
.unread .name { font-weight: 600; }
.name { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.when { color: var(--dim); font-size: 12px; }
.badge { background: var(--accent); color: #fff; border-radius: 9px; padding: 0 6px; font-size: 11px; line-height: 17px; }
.empty { color: var(--dim); padding: 10px 12px; font-size: 13px; }
#chat { width: min(520px, 50vw); border-left: 1px solid var(--line); background: var(--panel); display: none; flex-direction: column; min-height: 0; }
#chat.shown { display: flex; }
#chat .top { display: flex; align-items: center; padding: 10px 12px; border-bottom: 1px solid var(--line); gap: 8px; }
#chat .top h2 { font-size: 15px; margin: 0; flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
#messages { flex: 1; overflow-y: auto; padding: 12px; display: flex; flex-direction: column; gap: 2px; }
.sep { text-align: center; color: var(--dim); font-size: 11px; margin: 12px 0 4px; }
.from { color: var(--dim); font-size: 11px; margin: 6px 0 1px 10px; }
.msg { max-width: 78%; padding: 7px 11px; border-radius: 17px; white-space: pre-wrap; overflow-wrap: anywhere; background: var(--theirs); color: var(--theirs-text); align-self: flex-start; }
.msg.mine { background: var(--mine); color: var(--mine-text); align-self: flex-end; }
.msg.pending { opacity: .55; }
.msg.failed { background: transparent; color: var(--warn); border: 1px solid var(--warn); }
.msg img, .msg video { display: block; max-width: 100%; max-height: 320px; border-radius: 12px; margin: 2px 0; }
.msg a { color: inherit; }
#more { align-self: center; margin-bottom: 8px; }
form { display: flex; gap: 8px; padding: 10px; border-top: 1px solid var(--line); align-items: flex-end; }
textarea { flex: 1; resize: none; font: inherit; color: var(--text); background: var(--bg); border: 1px solid var(--line); border-radius: 16px; padding: 7px 12px; max-height: 140px; }
button.plain { font: inherit; color: var(--accent); background: none; border: 1px solid var(--line); border-radius: 16px; padding: 6px 12px; cursor: pointer; }
button.plain:disabled { opacity: .4; cursor: default; }
#files { font-size: 12px; color: var(--dim); padding: 0 12px 8px; display: none; }
#pair { margin: 15vh auto; background: var(--panel); border: 1px solid var(--line); border-radius: 12px; padding: 24px; width: min(360px, calc(100% - 32px)); display: none; }
#pair h2 { margin: 0 0 8px; font-size: 17px; }
#pair p { color: var(--dim); margin: 0 0 14px; }
#pair input { font: 22px/1.2 ui-monospace, Consolas, monospace; letter-spacing: 6px; width: 100%; padding: 8px 10px; border: 1px solid var(--line); border-radius: 8px; background: var(--bg); color: var(--text); }
#pair .err { color: var(--warn); min-height: 1.4em; margin-top: 8px; }
.sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0); }
@media (max-width: 720px) {
  #chat { position: fixed; inset: 0; width: auto; }
}
</style>
</head>
<body>
<header><h1>leitmotif</h1><span id="status" aria-live="polite">…</span></header>
<div id="note" role="status"></div>
<section id="pair" aria-labelledby="pair-title">
  <h2 id="pair-title">Pair this browser</h2>
  <p>On your Mac, open leitmotif's settings and choose Pair a browser. Type the six digits it shows.</p>
  <form id="pair-form">
    <label class="sr" for="code">Code</label>
    <input id="code" inputmode="numeric" autocomplete="one-time-code" maxlength="6" pattern="[0-9]*" autofocus>
  </form>
  <div class="err" id="pair-err" role="alert"></div>
</section>
<main id="app" hidden>
  <div id="clusters" aria-label="Clusters"></div>
  <section id="chat" aria-label="Chat">
    <div class="top"><h2 id="chat-name"></h2><button class="plain" id="close" type="button">Close</button></div>
    <div id="messages" aria-live="polite"></div>
    <div id="files"></div>
    <form id="send">
      <input type="file" id="file" multiple hidden>
      <button class="plain" type="button" id="attach" aria-label="Attach files">Attach</button>
      <label class="sr" for="text">Message</label>
      <textarea id="text" rows="1" placeholder="iMessage"></textarea>
      <button class="plain" type="submit" id="go">Send</button>
    </form>
  </section>
</main>
<script src="/app.js"></script>
</body>
</html>
"""#

    static let script = #"""
"use strict";
const $ = (id) => document.getElementById(id);
const fresh = () => ({ clusters: [], seen: "", open: null, openChanged: null, messages: [], more: false, cursor: null,
  pending: [], files: [], drafts: {}, media: new Map(), stick: true, loading: false, earlier: false });
let state = fresh();
const POLL = 3000;
const PAGE = "__PAGE__";

async function api(path, options = {}) {
  options.headers = Object.assign({ "X-Leitmotif": "1" }, options.headers || {});
  const response = await fetch(path, options);
  if (response.status === 401) { showPair(); throw new Error("unpaired"); }
  return response;
}

// Unpaired (or forgotten): nothing of the clusters is left on the page.
function showPair() {
  const wasShown = $("pair").style.display === "block";
  state = fresh();
  $("clusters").replaceChildren();
  $("messages").replaceChildren();
  $("chat").classList.remove("shown");
  $("app").hidden = true;
  $("pair").style.display = "block";
  $("status").textContent = "Not paired";
  document.title = "leitmotif";
  if (!wasShown) $("code").focus();
}
function showApp() { $("pair").style.display = "none"; $("app").hidden = false; }

let pairing = false, lastTried = "";
$("pair-form").addEventListener("submit", (e) => { e.preventDefault(); tryPair(); });
$("code").addEventListener("input", () => { if ($("code").value.replace(/\D/g, "").length === 6) tryPair(); });
async function tryPair() {
  const code = $("code").value.replace(/\D/g, "");
  // One try at a time, and the same wrong code not tried twice (each wrong try uses up one of five).
  if (pairing || code.length !== 6 || code === lastTried) return;
  pairing = true;
  try {
    const response = await fetch("/api/pair", { method: "POST", headers: { "X-Leitmotif": "1", "Content-Type": "application/json" }, body: JSON.stringify({ code }) });
    if (response.ok) { lastTried = ""; $("code").value = ""; $("pair-err").textContent = ""; showApp(); poll(); return; }
    lastTried = code;
    const answer = await response.json().catch(() => ({}));
    $("pair-err").textContent = answer.error || "That didn't work.";
    $("code").select();
  } finally { pairing = false; }
}

function when(ms) {
  if (!ms) return "";
  const d = new Date(ms), now = new Date();
  if (d.toDateString() === now.toDateString()) return d.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
  const days = (now - d) / 86400000;
  if (days < 6) return d.toLocaleDateString([], { weekday: "short" });
  return d.toLocaleDateString([], { month: "short", day: "numeric" });
}

function el(tag, cls, text) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text !== undefined) e.textContent = text;
  return e;
}

function renderClusters() {
  const root = $("clusters");
  root.replaceChildren();
  const counted = new Map();
  if (!state.clusters.length) root.append(el("div", "empty", "No clusters yet. Make one in leitmotif on your Mac."));
  for (const cluster of state.clusters) {
    const column = el("section", "cluster");
    column.setAttribute("aria-label", cluster.name);
    const head = el("h2", "", cluster.name);
    if (cluster.unread) head.append(el("span", "count", String(cluster.unread)));
    column.append(head);
    const list = el("ul");
    if (!cluster.chats.length) list.append(el("li", "empty", "No chats in this cluster."));
    // Its own chats, then each sub-cluster's, under its name.
    const subs = cluster.subclusters || [];
    const inSub = new Set(subs.flatMap((sub) => sub.chats));
    for (const chat of cluster.chats) {
      counted.set(chat.id, chat.unread);
      if (!inSub.has(chat.id)) list.append(chatItem(chat, false));
    }
    for (const sub of subs) {
      list.append(el("li", "sub", sub.name));
      for (const id of sub.chats) {
        const chat = cluster.chats.find((c) => c.id === id);
        if (chat) list.append(chatItem(chat, true));
      }
    }
    column.append(list);
    root.append(column);
  }
  // Each chat once, however many clusters it's on.
  const total = Array.from(counted.values()).reduce((a, b) => a + b, 0);
  document.title = (total ? "(" + total + ") " : "") + "leitmotif";
}

function chatItem(chat, inSub) {
  const item = el("li", inSub ? "in" : "");
  const button = el("button", (chat.unread ? "unread" : "") + (state.open && state.open.id === chat.id ? " open" : ""));
  button.type = "button";
  button.append(el("span", "dot"), el("span", chat.group ? "name group" : "name", chat.name));
  if (chat.unread) button.append(el("span", "badge", String(chat.unread)));
  else button.append(el("span", "when", when(chat.changed)));
  button.setAttribute("aria-label", chat.name + (chat.unread ? ", " + chat.unread + " new" : ""));
  button.addEventListener("click", () => openChat(chat));
  item.append(button);
  return item;
}

function findChat(id) {
  for (const cluster of state.clusters) for (const chat of cluster.chats) if (chat.id === id) return chat;
  return null;
}

async function poll() {
  try {
    const response = await api("/api/state");
    // A new leitmotif on the Mac: this page loads its new self.
    const page = response.headers.get("X-Leitmotif-Page");
    if (page && page !== PAGE) { location.reload(); return; }
    const answer = await response.json();
    showApp();
    state.clusters = answer.clusters || [];
    $("note").style.display = answer.readable ? "none" : "block";
    $("note").textContent = answer.readable ? "" : "leitmotif can't read Messages on the Mac yet: it needs Full Disk Access there.";
    $("status").textContent = "Live";
    // Drawn again only when something's changed, so a chat that has the keyboard's focus keeps it.
    const seen = JSON.stringify(state.clusters);
    if (seen !== state.seen) { state.seen = seen; renderClusters(); }
    if (state.open) {
      const chat = findChat(state.open.id);
      if (!chat) closeChat();
      else if (chat.changed !== state.openChanged || state.media.size && retryWanted()) loadMessages(false);
    }
  } catch (error) {
    if (error.message !== "unpaired") $("status").textContent = "Can't reach the Mac";
  }
}

async function openChat(chat) {
  if (state.open) state.drafts[state.open.id] = text.value;
  state.open = chat;
  state.openChanged = null;
  state.messages = [];
  state.more = false;
  state.cursor = null;
  state.media = new Map();
  state.stick = true;
  // Files chosen for one chat never go to another.
  state.files = [];
  $("file").value = "";
  $("files").style.display = "none";
  text.value = state.drafts[chat.id] || "";
  text.style.height = "auto";
  $("chat-name").textContent = chat.name;
  $("chat").classList.add("shown");
  $("messages").replaceChildren();
  renderClusters();
  await loadMessages(false);
  text.focus();
}

function closeChat() {
  if (state.open) state.drafts[state.open.id] = text.value;
  state.open = null;
  $("chat").classList.remove("shown");
  renderClusters();
}
$("close").addEventListener("click", closeChat);
document.addEventListener("keydown", (e) => { if (e.key === "Escape" && state.open) closeChat(); });
$("messages").addEventListener("scroll", () => {
  const box = $("messages");
  state.stick = box.scrollHeight - box.scrollTop - box.clientHeight < 40;
});

// The newest page, merged with what's loaded (earlier pages kept); or, `earlier`, the page before.
async function loadMessages(earlier) {
  const chat = state.open;
  if (!chat) return;
  if (earlier && (state.earlier || !state.more || !state.cursor)) return;
  let path = "/api/messages?chat=" + encodeURIComponent(chat.id);
  if (earlier) path += "&before=" + encodeURIComponent(state.cursor);
  if (earlier) state.earlier = true;
  try {
    const response = await api(path);
    if (!response.ok || state.open !== chat) return;
    const answer = await response.json();
    if (state.open !== chat) return;
    const box = $("messages");
    const height = box.scrollHeight;
    if (earlier) {
      const known = new Set(state.messages.map((m) => m.id));
      state.messages = answer.messages.filter((m) => !known.has(m.id)).concat(state.messages);
      state.more = answer.more;
      state.cursor = answer.cursor;
    } else {
      const first = answer.messages[0];
      const at = first ? state.messages.findIndex((m) => m.id === first.id) : -1;
      if (at >= 0) {
        // Older ones already loaded are kept, in the order they came.
        state.messages = state.messages.slice(0, at).concat(answer.messages);
      } else {
        state.messages = answer.messages;
        state.more = answer.more;
        state.cursor = answer.cursor;
      }
      const current = findChat(chat.id);
      // A new message: anything that didn't load (still downloading then) gets fresh tries.
      if (current && current.changed !== state.openChanged) for (const node of state.media.values()) node.dataset.tries = "0";
      state.openChanged = current ? current.changed : null;
      // Sent and now in Messages: their stand-ins go (a failed one stays, saying so).
      state.pending = state.pending.filter((p) => !p.done);
    }
    renderMessages();
    if (earlier) box.scrollTop = box.scrollHeight - height;
    else if (state.stick) box.scrollTop = box.scrollHeight;
  } catch (error) {
  } finally {
    if (earlier) state.earlier = false;
  }
}

function renderMessages() {
  const box = $("messages");
  const nodes = [];
  if (state.more) {
    const more = el("button", "plain", "Earlier messages");
    more.id = "more";
    more.type = "button";
    more.addEventListener("click", () => loadMessages(true));
    nodes.push(more);
  }
  let last = null;
  const group = state.open && state.open.group;
  for (const m of state.messages) {
    if (!last || m.date - last.date > 3600000) nodes.push(el("div", "sep", new Date(m.date).toLocaleString([], { weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" })));
    if (group && !m.fromMe && m.sender && (!last || last.sender !== m.sender || last.fromMe)) nodes.push(el("div", "from", m.sender));
    for (const a of m.attachments) nodes.push(attachment(a, m.fromMe));
    if (m.text) nodes.push(el("div", "msg" + (m.fromMe ? " mine" : ""), m.text));
    last = m;
  }
  const open = state.open && state.open.id;
  for (const p of state.pending) {
    if (p.chat !== open) continue;
    nodes.push(el("div", "msg mine " + (p.failed ? "failed" : "pending"), p.failed ? p.label + " (not sent: " + p.failed + ")" : p.label));
  }
  // Media elements are the same ones each time, so a video or voice message playing keeps playing.
  box.replaceChildren(...nodes);
}

function retryWanted() {
  for (const node of state.media.values()) if (node.dataset.broken === "1" && Number(node.dataset.tries) < 4) return true;
  return false;
}

function attachment(a, mine) {
  const kept = state.media.get(a.id);
  if (kept) {
    // A photo, video or voice message that wasn't on the Mac yet (still downloading): tried again.
    const media = kept.querySelector("img, video, audio");
    if (media && kept.dataset.broken === "1" && Number(kept.dataset.tries) < 4) {
      kept.dataset.broken = "0";
      media.src = "/api/attachment?id=" + a.id + "&try=" + kept.dataset.tries;
      if (media.load && media.tagName !== "IMG") media.load();
    }
    return kept;
  }
  const bubble = el("div", "msg" + (mine ? " mine" : ""));
  const src = "/api/attachment?id=" + a.id;
  bubble.dataset.tries = "0";
  const broken = () => { bubble.dataset.broken = "1"; bubble.dataset.tries = String(Number(bubble.dataset.tries) + 1); };
  if (a.kind === "image") {
    const img = el("img");
    img.src = src;
    img.alt = a.name;
    img.loading = "lazy";
    img.addEventListener("load", () => { if (state.stick) $("messages").scrollTop = $("messages").scrollHeight; });
    img.addEventListener("error", broken);
    const link = el("a");
    link.href = src;
    link.target = "_blank";
    link.rel = "noopener";
    link.append(img);
    bubble.append(link);
  } else if (a.kind === "video") {
    const video = el("video");
    video.src = src;
    video.controls = true;
    video.preload = "metadata";
    video.addEventListener("error", broken);
    bubble.append(video);
  } else if (a.kind === "audio") {
    const audio = el("audio");
    audio.src = src;
    audio.controls = true;
    audio.addEventListener("error", broken);
    bubble.append(audio);
  } else {
    const link = el("a", "", "📎 " + a.name);
    link.href = src;
    link.download = a.name;
    bubble.append(link);
  }
  state.media.set(a.id, bubble);
  return bubble;
}

const text = $("text");
text.addEventListener("input", () => { text.style.height = "auto"; text.style.height = Math.min(text.scrollHeight, 140) + "px"; });
text.addEventListener("keydown", (e) => { if (e.key === "Enter" && !e.shiftKey && !e.isComposing) { e.preventDefault(); $("send").requestSubmit(); } });
$("attach").addEventListener("click", () => $("file").click());
$("file").addEventListener("change", () => {
  state.files = Array.from($("file").files);
  $("files").style.display = state.files.length ? "block" : "none";
  $("files").textContent = state.files.map((f) => f.name).join(", ");
});

$("send").addEventListener("submit", async (e) => {
  e.preventDefault();
  const chat = state.open;
  if (!chat) return;
  const body = text.value.trim();
  const files = state.files;
  if (!body && !files.length) return;
  text.value = "";
  text.style.height = "auto";
  delete state.drafts[chat.id];
  state.files = [];
  $("file").value = "";
  $("files").style.display = "none";
  const jobs = files.map((f) => ({ label: "📎 " + f.name, file: true, run: () => api("/api/send-file?chat=" + encodeURIComponent(chat.id) + "&name=" + encodeURIComponent(f.name), { method: "POST", headers: { "Content-Type": "application/octet-stream" }, body: f }) }));
  if (body) jobs.push({ label: body, run: () => api("/api/send?chat=" + encodeURIComponent(chat.id), { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ text: body }) }) });
  for (const job of jobs) {
    const pending = { label: job.label, failed: null, done: false, chat: chat.id };
    state.pending.push(pending);
    renderMessages();
    if (state.open === chat) { state.stick = true; $("messages").scrollTop = $("messages").scrollHeight; }
    try {
      const response = await job.run();
      if (response.ok) pending.done = true;
      else pending.failed = ((await response.json().catch(() => ({}))).error) || "error " + response.status;
    } catch (error) { pending.failed = error.message === "unpaired" ? "this browser isn't paired" : "the Mac didn't answer, so it may have gone: look before trying again"; }
    renderMessages();
    // One that failed stops the rest, so nothing goes out of order; they say so, and the text's put back.
    if (pending.failed) {
      for (const rest of jobs.slice(jobs.indexOf(job) + 1)) {
        state.pending.push({ label: rest.label, failed: "not sent, as the one before it didn't go", done: false, chat: chat.id });
        if (!rest.file) {
          state.drafts[chat.id] = body;
          if (state.open === chat && !text.value) text.value = body;
        }
      }
      renderMessages();
      break;
    }
  }
  setTimeout(poll, 800);
});

poll();
setInterval(poll, POLL);
"""#
}
