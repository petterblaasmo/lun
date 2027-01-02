// What WebView2 can carry, asked of the hidden test app. Everything here runs
// side by side; memory is measured apart (memory.mjs).
//   node checks/all.mjs [folder for pictures] [part…]
// Parts: google drm netflix passkeys push extensions signin managers ads
import { createServer } from "node:http";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { attach, start, targets, until, visit, wait } from "./app.mjs";

const [pictures, ...only] = process.argv.slice(2);
if (pictures) mkdirSync(pictures, { recursive: true });
const rows = [];
const say = (what, ok, more = "") => { rows.push([what, ok, more]); console.log(`${ok === null ? "note" : ok ? "ok  " : "FAIL"} ${what}${more ? ": " + more : ""}`); };
const words = (page) => page.run("document.body.innerText.replace(/\\s+/g, ' ').slice(0, 300)");
// Only the page in front is drawn, so pictures are taken one at a time.
let taking = Promise.resolve();
const picture = (page, name) => (taking = taking.then(() => take(page, name)).catch((error) => say(`picture of ${name}`, null, error.message)));
async function take(page, name) {
  if (!pictures) return;
  await app.ask("select", { tab: page.tab });
  await wait(600);
  const { data } = await page.send("Page.captureScreenshot", { format: "png" });
  writeFileSync(`${pictures}/${name}.png`, Buffer.from(data, "base64"));
}
const part = (name, act) => only.length && !only.includes(name) ? null : act().catch((error) => say(name, false, error.message.split("\n")[0]));

const app = await start();
const about = await until("the blocker", async () => { const a = await app.ask("about"); return a.lists && a; });
await wait(1500);
say("engine", null, about.engine);
say("filter lists", null, JSON.stringify(about.lists));

async function google() {
  const ask = "https://accounts.google.com/o/oauth2/v2/auth?client_id=407408718192.apps.googleusercontent.com"
    + "&redirect_uri=https%3A%2F%2Fdevelopers.google.com%2Foauthplayground&response_type=code&scope=openid";
  const page = await visit(app, ask, { settle: 2500 });
  const text = await words(page);
  // Google turns an embedded view away after the address is given, if it does,
  // so this only says the page opens. Being let in is tried by hand.
  say("Google: 'Sign in with Google' opens", !/disallowed_useragent|not be secure|Error 40/i.test(text), text.slice(0, 110));
  await picture(page, "google");
}

async function drm() {
  const page = await visit(app, "https://shaka-player-demo.appspot.com/docs/api/index.html", { settle: 500 });
  const systems = await page.run(`(async () => {
    const out = {};
    for (const [name, key, robustness] of [["Widevine", "com.widevine.alpha", "SW_SECURE_DECODE"], ["Widevine in hardware", "com.widevine.alpha", "HW_SECURE_ALL"],
      ["PlayReady", "com.microsoft.playready.recommendation", "2000"], ["PlayReady in hardware", "com.microsoft.playready.recommendation", "3000"]])
      out[name] = await navigator.requestMediaKeySystemAccess(key, [{ initDataTypes: ["cenc"], videoCapabilities: [{ contentType: 'video/mp4; codecs="avc1.640028"', robustness }] }]).then(() => true, () => false);
    return out; })()`);
  say("DRM systems", systems.Widevine || systems.PlayReady, JSON.stringify(systems));
  // Shaka's public test film, encrypted, with a licence server for anyone.
  const played = await page.run(`(async () => {
    await new Promise((done, fail) => { const s = document.createElement("script"); s.src = "https://cdn.jsdelivr.net/npm/shaka-player@4.11.7/dist/shaka-player.compiled.js"; s.onload = done; s.onerror = () => fail(new Error("no player")); document.head.append(s); });
    const video = document.createElement("video"); video.muted = true; document.body.prepend(video);
    const player = new shaka.Player(); await player.attach(video);
    player.configure({ drm: { servers: { "com.widevine.alpha": "https://cwip-shaka-proxy.appspot.com/no_auth" } } });
    await player.load("https://storage.googleapis.com/shaka-demo-assets/angel-one-widevine/dash.mpd"); await video.play();
    await new Promise((done) => setTimeout(done, 5000));
    return { seconds: video.currentTime, encrypted: !!video.mediaKeys, system: player.keySystem(), frames: video.getVideoPlaybackQuality().totalVideoFrames }; })()`);
  say("DRM: an encrypted film plays", played.seconds > 2 && played.encrypted && played.frames > 20, JSON.stringify(played));
}

async function netflix() {
  const netflix = await visit(app, "https://www.netflix.com/login", { settle: 2000 });
  say("Netflix: the sign-in page opens", /sign in|logg inn|email|e-post/i.test(await words(netflix)), (await words(netflix)).slice(0, 90));
}

async function passkeys() {
  const page = await visit(app, "https://webauthn.io/");
  const can = await page.run(`(async () => ({
    hello: await PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable(),
    autofill: await PublicKeyCredential.isConditionalMediationAvailable(),
    ...(await PublicKeyCredential.getClientCapabilities?.()) }))()`);
  say("passkeys: offered to pages", can.hello && can.autofill, `Windows Hello ${can.hello}, in autofill ${can.autofill}, from a phone ${can.hybridTransport}`);
}

async function push() {
  const server = createServer((request, answer) => {
    answer.setHeader("content-type", request.url === "/sw.js" ? "text/javascript" : "text/html");
    answer.end(request.url === "/sw.js" ? "self.addEventListener('push', () => {});" : "<title>push</title>");
  }).listen(9334, "127.0.0.1");
  try {
    const page = await visit(app, "http://localhost:9334/", { settle: 200 });
    await page.send("Browser.grantPermissions", { origin: "http://localhost:9334", permissions: ["notifications"] });
    const answer = await page.run(`(async () => {
      const key = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign"]);
      const raw = new Uint8Array(await crypto.subtle.exportKey("raw", key.publicKey));
      await navigator.serviceWorker.register("/sw.js"); const ready = await navigator.serviceWorker.ready;
      return Promise.race([ready.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: raw }).then((s) => "subscribed at " + new URL(s.endpoint).host, (e) => "refused: " + e.message),
        new Promise((done) => setTimeout(() => done("no answer in 15 s"), 15000))]); })()`);
    say("web push", answer.startsWith("subscribed"), `permission ${await page.run("Notification.permission")}, ${answer}`);
  } finally { server.close(); }
}

/** "Sign in with…" opens a window that tells the page who came, and closes. */
async function signin() {
  const page = await visit(app, "https://example.com/", { settle: 300 });
  const before = (await app.ask("tabs")).length;
  const told = await page.run(`new Promise((done) => {
    addEventListener("message", (e) => done(e.data)); setTimeout(() => done("nothing in 8 s"), 8000);
    const w = open("about:blank", "signin", "width=500,height=600");
    w.document.write("<script>setTimeout(() => { opener.postMessage('signed in', '*'); close(); }, 800)</scr" + "ipt>"); w.document.close(); })`);
  await wait(800);
  const after = (await app.ask("tabs")).length;
  say("a sign-in window answers the page and closes", told === "signed in" && after === before, `${told}, ${before} tabs before and ${after} after`);
}

async function probe() {
  const { id } = await app.ask("load", { folder: fileURLToPath(new URL("probe", import.meta.url)) });
  const page = await visit(app, "https://example.com/");
  say("extensions: a content script and a worker talk", (await page.run("document.documentElement.dataset.probe ?? ''")).includes("example.com"));
  const inside = await visit(app, `chrome-extension://${id}/popup.html`, { settle: 300 });
  const tries = {
    windows: "chrome.windows.getAll().then((all) => all.length + ' windows, one for each tab')",
    storage: "chrome.storage.local.set({ a: 1 }).then(() => 'works')",
    menus: "new Promise((done) => chrome.contextMenus.create({ id: 'x', title: 'x' }, () => done(chrome.runtime.lastError?.message ?? 'accepted')))",
    badge: "chrome.action.setBadgeText({ text: '3' }).then(() => chrome.action.getBadgeText({})).then((t) => 'kept ' + t)",
    bookmarks: "chrome.bookmarks.getTree().then((t) => 'answers')",
    "side panel": "chrome.sidePanel.setOptions({ path: 'popup.html' }).then(() => 'accepted')",
    offscreen: "chrome.offscreen.createDocument({ url: 'popup.html', reasons: ['DOM_PARSER'], justification: 'x' }).then(() => 'works')",
    "native messages": "new Promise((done) => chrome.runtime.sendNativeMessage('com.lun.nobody', {}, () => done(chrome.runtime.lastError?.message)))",
  };
  for (const [name, ask] of Object.entries(tries))
    say(`extensions: ${name}`, null, String(await Promise.race([inside.run(ask).catch((e) => "refused, " + e.message.split("\n")[0]), wait(4000).then(() => "no answer")])));
}

/** Real ones from the store: the worker starts and the popup draws. */
async function manager(name, id) {
  await app.ask("install", { id });
  const worker = await until(`${name}'s worker`, async () => (await targets()).find((t) => t.type === "service_worker" && t.url.includes(id)), 15_000).catch(() => null);
  say(`${name}: installs from the Chrome Web Store, worker runs`, !!worker);
}

/** Popups share one place in the window, so they take turns. */
async function popups(list) {
  const page = await visit(app, "https://github.com/login");
  await app.ask("select", { tab: page.tab });
  for (const [name, id] of list) await (async () => {
    await app.ask("popup", { id });
    const popup = await attach(await until(`${name}'s popup`, async () => (await targets()).find((t) => t.type === "page" && t.url.startsWith(`chrome-extension://${id}/`)), 8000));
    await wait(3500);
    const active = await popup.run("chrome.tabs.query({ active: true, currentWindow: true }).then((t) => t[0]?.url)");
    say(`${name}: popup draws`, (await popup.run("document.body.innerText.trim().length")) > 5, (await words(popup)).slice(0, 90));
    say(`${name}: popup knows the page in front`, active === "https://github.com/login", active);
    if (pictures) await app.ask("picture", { path: `${pictures}/popup-${name}.png` });
  })().catch((error) => say(`${name}: popup`, false, error.message.split("\n")[0]));
}

async function ads() {
  // Hosts picked from all over the lists: each has to be stopped here, before
  // anything is sent, and a site that isn't in them has to get through.
  const hosts = readFileSync(new URL("../../FilterLists/easylist.txt", import.meta.url), "utf8").split("\n")
    .map((line) => line.match(/^\|\|([a-z0-9.-]+)\^\s*$/)?.[1]).filter(Boolean);
  const picked = hosts.filter((_, i) => i % Math.floor(hosts.length / 200) === 0);
  const blank = await visit(app, "https://example.com/");
  const reasons = new Map(), asked = new Map();
  await blank.send("Network.enable");
  blank.on("Network.requestWillBeSent", (e) => asked.set(e.requestId, new URL(e.request.url).host));
  blank.on("Network.loadingFailed", (e) => reasons.set(asked.get(e.requestId), e.errorText));
  const through = await blank.run(`Promise.all(${JSON.stringify(picked)}.map((h) => fetch("https://" + h + "/", { mode: "no-cors" }).catch(() => {}))).then(() => fetch("https://example.org/", { mode: "no-cors" })).then(() => true, () => false)`);
  const stopped = picked.filter((h) => reasons.get(h) === "net::ERR_BLOCKED_BY_CLIENT").length;
  say("ads: hosts in the lists are stopped", stopped === picked.length, `${stopped} of ${picked.length}`);
  say("ads: another site gets through", through);

  const count = async (url) => {
    const seen = { asked: 0, blocked: 0, bytes: 0 };
    const page = await visit(app, url, { settle: 7000, before: async (p) => {
      await p.send("Network.enable"); await p.send("Network.setCacheDisabled", { cacheDisabled: true });
      p.on("Network.requestWillBeSent", () => seen.asked++);
      p.on("Network.loadingFailed", (e) => { if (e.blockedReason === "inspector" || /BLOCKED_BY_CLIENT/.test(e.errorText)) seen.blocked++; });
      p.on("Network.loadingFinished", (e) => { seen.bytes += e.encodedDataLength; });
    } });
    await app.ask("close", { tab: page.tab });
    return seen;
  };
  const sites = ["https://www.vg.no/", "https://www.dagbladet.no/", "https://www.theguardian.com/international", "https://www.speedtest.net/"];
  const on = await Promise.all(sites.map(count));
  await app.ask("blocker", { on: false });
  const off = await Promise.all(sites.map(count));
  await app.ask("blocker", { on: true });
  const mb = (n) => (n / 1e6).toFixed(1);
  sites.forEach((site, i) => say(`ads: ${new URL(site).host}`, null,
    `${on[i].blocked} blocked; ${off[i].asked} requests and ${mb(off[i].bytes)} MB without, ${on[i].asked - on[i].blocked} and ${mb(on[i].bytes)} MB with`));
}

// Never 1Password here: its extension finds the 1Password app on this PC by
// itself and opens the real vault, and a check's app can be driven by others.
// That one is tried by hand.
const managers = [["Bitwarden", "nngceckbapebfimnlniiiahkandclblb"]];
try {
  await Promise.all([part("google", google), part("drm", drm), part("netflix", netflix), part("passkeys", passkeys), part("push", push), part("extensions", probe)]);
  await part("signin", signin); // counts the tabs, so nothing else may open any
  await part("managers", async () => {
    await Promise.all(managers.map(([name, id]) => manager(name, id)));
    await popups(managers); // the page in front has to stay in front
  });
  await part("ads", ads);
} finally { await app.quit(); }
process.exit(rows.some(([, ok]) => ok === false) ? 1 : 0);
