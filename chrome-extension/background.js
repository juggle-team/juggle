// Forwards what each claude.ai tab reports to the Juggle app on this Mac (local only), and lists the
// account's Claude Code sessions on the web (claude.ai/code) with their state, even with no tab open.
const APP_URL = "http://127.0.0.1:47823/event";

async function post(body) {
  try {
    await fetch(APP_URL, {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Juggle": "1" },
      body: JSON.stringify(body),
    });
  } catch (e) {
    // The app isn't running; nothing to do.
  }
}

// Which chat each tab shows, kept in session storage: Chrome stops this script when it is idle, and
// a tab closed after that must still be known.
async function tabChats() {
  return (await chrome.storage.session.get("tabChats")).tabChats || {};
}

async function rememberTab(tabId, chat) {
  const map = await tabChats();
  if (map[tabId] === chat) return;
  map[tabId] = chat;
  await chrome.storage.session.set({ tabChats: map });
}

// A closed tab: its chat leaves Juggle's list, unless another tab still shows it.
chrome.tabs.onRemoved.addListener(async (tabId) => {
  const map = await tabChats();
  const chat = map[tabId];
  if (!chat) return;
  delete map[tabId];
  await chrome.storage.session.set({ tabChats: map });
  if (Object.values(map).includes(chat)) return;
  post({ session_id: `web-${chat}`, hook_event_name: "ExternalClosed", source: "Chrome" });
});

// What is open, read from the tabs themselves: every chat and every Code session a claude.ai tab shows.
// Juggle lists only what is open, so it hears this the moment a tab opens, closes or moves on, and
// every half minute (Juggle may have just started).
let openWork = null;
function postOpenSoon() {
  clearTimeout(openWork);
  openWork = setTimeout(postOpen, 250);
}

// Each Chrome profile runs its own copy of this extension and sees only its own tabs: Juggle keeps one list
// per copy, told apart by an id made once and kept.
async function instanceID() {
  const { instance } = await chrome.storage.local.get("instance");
  if (typeof instance === "string" && instance) return instance;
  const made = crypto.randomUUID();
  await chrome.storage.local.set({ instance: made });
  return made;
}

// The Code session an address shows: /code/session_…, or further down the path (inside a project).
function codeSession(path) {
  const m = path.match(/^\/code\/(?:[^/]+\/)*(session_[A-Za-z0-9]+)/);
  return m ? m[1] : null;
}

async function postOpen() {
  // (When the tabs were read: a report that arrives after a newer one is old news.)
  const takenAt = Date.now();
  const tabs = await chrome.tabs.query({ url: "https://claude.ai/*" });
  const chats = new Set();
  const code = new Set();
  for (const tab of tabs) {
    let path = "";
    try { path = new URL(tab.url || "").pathname; } catch (e) { continue; }
    const chat = path.match(/^\/chat\/([0-9a-z-]{8,})/i);
    if (chat) chats.add(chat[1]);
    const session = codeSession(path);
    if (session) code.add(session);
  }
  post({ hook_event_name: "ExternalOpen", source: "Chrome", chats: [...chats], code: [...code],
         instance: await instanceID(), taken_at: takenAt, extension_version: chrome.runtime.getManifest().version });
}

chrome.tabs.onUpdated.addListener((tabId, change, tab) => {
  if (change.url || (change.status === "complete" && (tab.url || "").startsWith("https://claude.ai/"))) postOpenSoon();
});
chrome.tabs.onRemoved.addListener(postOpenSoon);

chrome.runtime.onMessage.addListener((msg, sender) => {
  if (!sender.tab) return;
  if (msg?.account) codeAccount = msg.account;
  if (msg?.type === "poll") {
    // A claude.ai tab came to the front: its Code session counts as seen now, not in half a minute.
    pollSoon();
    return;
  }
  if (msg?.type === "status" && msg.id) {
    rememberTab(sender.tab.id, msg.id);
    // One row per chat (not per tab): it stays listed when the tab moves on to another chat, and leaves
    // when the last tab showing it is closed.
    post({
      session_id: `web-${msg.id}`,
      hook_event_name: "ExternalStatus",
      source: "Chrome",
      status: msg.status,
      title: msg.title,
      url: msg.url,
      account: msg.account,
      visible: msg.visible,
    });
  } else if (msg?.type === "list") {
    // The account's chats of the last 24 hours.
    post({
      hook_event_name: "ExternalList",
      source: "Chrome",
      account: msg.account,
      sessions: msg.sessions,
    });
  }
});

// Tabs that were already open when the extension was installed or reloaded don't have its script yet:
// add it, so their chats show up without reloading each tab.
chrome.runtime.onInstalled.addListener(async () => {
  const tabs = await chrome.tabs.query({ url: "https://claude.ai/*" });
  for (const tab of tabs) {
    chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ["content.js"] }).catch(() => {});
  }
});

// ---- Claude Code on the web ----
// Read from claude.ai the way its Code page fills its own sidebar. This address isn't a documented API:
// if it stops working, these sessions are simply not listed.

// A week: Juggle lists those of the last day, 3 days or week, as the user chose ("Show Sessions").
const CODE_RECENT_MS = 7 * 24 * 3600 * 1000;
let codeAccount = "";
let polling = false;
let lastPoll = 0;

// Between the half-minute rounds, ask again only when it matters (a claude.ai tab came to the front),
// and not more than every few seconds.
function pollSoon() {
  if (Date.now() - lastPoll > 5000) pollCode();
}

async function claudeTabInFront() {
  try {
    const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
    return !!(tab && tab.url && tab.url.startsWith("https://claude.ai/"));
  } catch (e) {
    return false;
  }
}

async function claudeJSON(path, headers = {}) {
  const response = await fetch(`https://claude.ai${path}`, { credentials: "include", headers: { accept: "application/json", ...headers } });
  if (!response.ok) throw new Error(`${path}: ${response.status}`);
  return response.json();
}

// The Code session the tab in front shows, when Chrome is the app in front: the user is looking at it.
async function seenSession() {
  try {
    const win = await chrome.windows.getLastFocused({ populate: true });
    if (!win || !win.focused) return null;
    const tab = (win.tabs || []).find((t) => t.active);
    const url = tab && tab.url ? new URL(tab.url) : null;
    return url && url.origin === "https://claude.ai" ? codeSession(url.pathname) : null;
  } catch (e) {
    return null;
  }
}

// The account's Code sessions, page after page: a project's threads alone can fill the first. It stops at a
// page with nothing recent on it. `complete`: that was all of them.
const CODE_PAGES = 10;
async function codeSessions(since) {
  const found = new Map();
  let cursor = "";
  for (let page = 0; page < CODE_PAGES; page++) {
    let answer;
    try {
      answer = await claudeJSON("/v1/code/sessions?statuses=active&statuses=paused&statuses=failed&limit=50"
        + (cursor ? `&cursor=${encodeURIComponent(cursor)}` : ""), { "anthropic-version": "2023-06-01" });
    } catch (e) {
      if (page === 0) throw e;
      break; // (what the pages before it said still holds)
    }
    // (An answer without its list says nothing: posting an empty one would take every session away.)
    if (!answer || !Array.isArray(answer.data)) {
      if (page === 0) return null;
      break;
    }
    for (const s of answer.data) if (s && typeof s.id === "string" && s.id.startsWith("cse_")) found.set(s.id, s);
    const next = answer.next_cursor;
    if (!next || next === cursor) {
      return { all: [...found.values()], complete: !next && !answer.has_more && (page > 0 || answer.data.length < 50) };
    }
    cursor = next;
    // (A page can be empty with more to come.)
    if (answer.data.length && !answer.data.some((s) => s && Date.parse(s.last_event_at || s.updated_at || s.created_at) > since)) break;
  }
  return { all: [...found.values()], complete: false };
}

async function pollCode() {
  if (polling) return;
  polling = true;
  lastPoll = Date.now();
  try {
    const since = Date.now() - CODE_RECENT_MS;
    const listed = await codeSessions(since);
    if (!codeAccount) {
      try {
        const me = await claudeJSON("/api/account");
        codeAccount = me.email_address || (me.account && me.account.email_address) || "";
      } catch (e) { /* the account stays unnamed until a claude.ai tab names it */ }
    }
    if (!listed) return;
    const { all, complete } = listed;
    const sessions = all
      .map((s) => ({ s, at: s.last_event_at || s.updated_at || s.created_at }))
      .filter(({ at }) => at && Date.parse(at) > since)
      .map(({ s, at }) => ({
        // Its page is claude.ai/code/session_…, the same id with another prefix.
        id: s.id.replace(/^cse_/, "session_"),
        title: s.title || "",
        status: s.status === "failed" ? "failed" : s.status_bucket || "completed",
        updated_at: at,
      }));
    await post({ hook_event_name: "ExternalCode", source: "Chrome", account: codeAccount, seen: await seenSession(),
      extension_version: chrome.runtime.getManifest().version, sessions,
      // Every session claude.ai still has, of any age, and whether that was all of them: what is missing
      // from a whole list was deleted.
      all_ids: all.map((s) => s.id.replace(/^cse_/, "session_")), complete });
  } catch (e) {
    // Signed out of claude.ai, or the address changed: nothing to list.
  } finally {
    polling = false;
  }
}

// ---- Keeping up with its own files ----
// The extension is loaded unpacked from the Juggle folder, and Chrome keeps running the files it was
// loaded with until it is reloaded. So when the folder's files change (an update), it reloads itself:
// what runs is always what is on disk, within a minute.

const OWN_FILES = ["manifest.json", "background.js", "content.js"];

async function ownFiles() {
  const texts = await Promise.all(OWN_FILES.map((f) =>
    fetch(chrome.runtime.getURL(f), { cache: "no-store" }).then((r) => r.text())));
  return texts.join("\u0000");
}

// What it was loaded with, noted when it is installed or reloaded (Chrome stops this script when it is
// idle, so it is kept in storage rather than in a variable).
async function noteOwnFiles() {
  try {
    await chrome.storage.local.set({ loadedFiles: await ownFiles(), loadedAt: Date.now() });
  } catch (e) { /* checked again next round */ }
}

async function reloadIfUpdated() {
  try {
    const { loadedFiles, loadedAt } = await chrome.storage.local.get(["loadedFiles", "loadedAt"]);
    if (!loadedFiles) return noteOwnFiles();
    // (Not twice in a minute, whatever happens.)
    if (Date.now() - (Number(loadedAt) || 0) < 60 * 1000) return;
    if ((await ownFiles()) !== loadedFiles) {
      await chrome.storage.local.set({ loadedAt: Date.now() });
      chrome.runtime.reload();
    }
  } catch (e) { /* the files can't be read: keep running */ }
}

chrome.runtime.onInstalled.addListener(noteOwnFiles);

chrome.alarms.create("code", { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name !== "code") return;
  reloadIfUpdated();
  postOpen();
  pollSoon();
});
chrome.runtime.onStartup.addListener(() => { postOpen(); pollSoon(); });
chrome.windows.onFocusChanged.addListener(async () => { if (await claudeTabInFront()) pollSoon(); });
chrome.tabs.onActivated.addListener(async () => { if (await claudeTabInFront()) pollSoon(); });
pollSoon();
postOpen();
