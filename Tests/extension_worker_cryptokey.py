#!/usr/bin/env python3
"""An extension's background keeps a non-extractable CryptoKey in IndexedDB
(#1384), in a hidden probe, and never freezes the extension over one.

Build first (`./build.sh`), then `python3 Tests/extension_worker_cryptokey.py`.
A copy of build/Lun.app under a bundle id of its own runs hidden in a
world of its own (split_view.py's harness); all of it is removed afterwards,
the key WebKit makes in the keychain for that bundle id too.

WebKit runs an extension's worker on its web process's main thread, and
seals a CryptoKey for storage, or opens a stored one, by asking that same
thread: the worker waited for ever, and every page of the extension with it
(NordPass's popup, an empty dark box). So a background whose own file both
makes keys and opens a database, and uses nothing only a worker has, runs as
WebKit's background page instead, where there is no such wait. One that does
use a worker's own APIs stays a worker, and is told DataCloneError, as by a
browser that can't store keys.

Three extensions with the same background: a module, a classic script, and
a classic one that listens for `activate`. Checked for the first two: put,
add and cursor.update store keys; they come back as keys that still can't be
exported, and decrypt what they sealed — in the extension's page, after
WebKit has put the idle background to sleep and a website's content script
wakes it, and after a relaunch; neither a website nor the content script
sees the database; and the background page's address, opened in a tab or
framed in a website the extension shares all its files with, runs nothing.
For the third: the error, and a worker that still answers.
"""
import json
import secrets
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("extension-worker-cryptokey")
# A bundle id for each run: WebKit's key in the keychain is the bundle's, and
# another build asking for it would bring up the keychain's question.
BUNDLE = "com.lunbrowser.lun.cryptokey." + secrets.token_hex(4)
work = Path(tempfile.mkdtemp(prefix="search-cryptokey-"))

DB = """
const request = (r) => new Promise((ok, no) => { r.onsuccess = () => ok(r.result); r.onerror = () => no(r.error); });
const access = async (mode, use) => {
  const open = indexedDB.open("keys", 1);
  open.onupgradeneeded = () => open.result.createObjectStore("k");
  const db = await request(open);
  try {
    const t = db.transaction("k", mode), result = use(t.objectStore("k"));
    await new Promise((ok, no) => { t.oncomplete = ok; t.onabort = () => no(t.error); });
    return await result;
  } finally { db.close(); }
};
const decrypt = async () => {
  const [record, { iv, cipher, nested }, { plain }] = await access("readonly", (s) =>
    Promise.all(["key", "cipher", "plain"].map((k) => request(s.get(k)))));
  const keys = [];
  for (const key of [record.key, ...nested.get("keys")]) {
    let denied = null;
    try { await crypto.subtle.exportKey("raw", key); } catch (e) { denied = e.name; }
    const clear = await crypto.subtle.decrypt({ name: "AES-GCM", iv }, key, cipher);
    keys.push([key instanceof CryptoKey, key.extractable, denied, new TextDecoder().decode(clear)].join(" "));
  }
  return { keys, plain: [plain[0], plain[1], plain[2].byteLength] };
};
"""
BACKGROUND = """
const started = crypto.randomUUID();
if (typeof document !== "undefined") {
  document.documentElement.dataset.ran = "yes";
  if (parent !== window) parent.postMessage("background ran", "*");
}
const answers = {
  started: () => started,
  kind: () => typeof document === "undefined" ? "worker" : "page",
  plain: () => access("readwrite", (s) => { s.put({ plain: [1, "two", new Uint8Array(3)] }, "plain"); return "stored"; }),
  write: async () => {
    const key = await crypto.subtle.generateKey({ name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]);
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const cipher = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, new TextEncoder().encode("sealed"));
    await access("readwrite", (s) => {
      s.put(key, "key");
      s.add({ iv, cipher, nested: new Map([["keys", new Set([key])]]) }, "cipher");
      s.openCursor(IDBKeyRange.only("key")).onsuccess = (e) => e.target.result.update({ key });
    });
    return "stored";
  },
  read: () => decrypt(),
};
chrome.runtime.onMessage.addListener((m, sender, reply) => {
  if (!Object.hasOwn(answers, m)) return;
  Promise.resolve().then(answers[m]).then(reply, (e) => reply({ error: e.name }));
  return true;
});
"""
CONTENT = """
(async () => {
  const told = { database: (await indexedDB.databases()).some((d) => d.name === "keys"), window: false };
  try { told.window = !!chrome.extension.getBackgroundPage(); } catch (e) {}
  if (location.search === "?wake") { told.started = await chrome.runtime.sendMessage("started"); told.read = await chrome.runtime.sendMessage("read"); }
  document.documentElement.setAttribute("data-" + chrome.runtime.getManifest().name.toLowerCase(), JSON.stringify(told));
})();
"""


def package(name, module=False, worker=False):
    folder = work / name
    folder.mkdir()
    background = {"service_worker": "bg.js"}
    if module: background["type"] = "module"
    (folder / "manifest.json").write_text(json.dumps({
        "manifest_version": 3, "name": name, "version": "1.0", "background": background, "permissions": ["storage"],
        "content_scripts": [{"matches": ["http://127.0.0.1/*"], "js": ["content.js"]}],
        "web_accessible_resources": [{"resources": ["*"], "matches": ["http://127.0.0.1/*"]}],
    }))
    (folder / "db.js").write_text(DB + "export { access, decrypt };\n")
    (folder / "bg.js").write_text(('import { access, decrypt } from "./db.js";\nindexedDB.databases();\n' if module else DB) + BACKGROUND
                                  + ('self.addEventListener("activate", () => {});\n' if worker else ""))
    (folder / "content.js").write_text(CONTENT)
    (folder / "page.html").write_text(f"<!doctype html><title>{name}</title><script src='page.js'></script>")
    (folder / "page.js").write_text('if (parent !== window) parent.postMessage("page ran", "*");')
    return folder


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(sys.argv[1] if len(sys.argv) > 1 else sv.APP, app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def loaded(name, within=30):
    end = time.time() + within
    while time.time() < end:
        ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == name and x["loaded"]), None)
        if ext: return ext["id"]
        time.sleep(0.25)
    return None


def run(tab, js, within=12):
    sv.ev(tab, f"window.R = 'waiting'; Promise.resolve().then(() => {js})"
               ".then((v) => window.R = JSON.stringify(v ?? null), (e) => window.R = JSON.stringify(String(e))); 1")
    end = time.time() + within
    while time.time() < end:
        try: r = sv.ev(tab, "window.R")
        except RuntimeError as e: return f"page stopped answering: {e}"
        if r != "waiting": return json.loads(r)
        time.sleep(0.25)
    return "waiting"


def opened(request):
    tab = sv.cmd(request)["id"]
    sv.cmd({"do": "wait", "id": tab, "seconds": 10})
    time.sleep(1)
    return tab


def told(tab, name, within=20):
    end = time.time() + within
    while time.time() < end:
        got = sv.ev(tab, f"document.documentElement.getAttribute('data-{name.lower()}')")
        if got: return json.loads(got)
        time.sleep(0.25)
    return {}


KEY = "true false InvalidAccessError sealed"
WHOLE = {"keys": [KEY, KEY], "plain": [1, "two", 3]}
PAGES = ["KeyModule", "KeyClassic"]


def main():
    t = sv.T()
    folders = {"KeyModule": package("KeyModule", module=True), "KeyClassic": package("KeyClassic"),
               "KeyWorker": package("KeyWorker", worker=True)}
    sv.APP = probe_copy()
    try:
        sv.setup(sidebar=True)
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        ids = {}
        for name, folder in folders.items():
            sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
            ids[name] = loaded(name)
        t.ok("the extensions load", all(ids.values()), ids)
        if not all(ids.values()): return t

        began = {}
        for name in folders:
            tab = opened({"do": "ext-page", "id": ids[name], "path": "page.html"})
            ask = lambda what: run(tab, f"chrome.runtime.sendMessage({json.dumps(what)})")
            kind = ask("kind")
            began[name] = ask("started")
            t.ok(f"{name}: plain values are stored", ask("plain") == "stored")
            wrote = ask("write")
            if name in PAGES:
                t.ok(f"{name}: its background is a page", kind == "page", kind)
                t.ok(f"{name}: put, add and cursor.update store keys", wrote == "stored", wrote)
                t.ok(f"{name}: the background reads them back, still not to be exported", ask("read") == WHOLE, ask("read"))
                if name == "KeyModule":
                    read = run(tab, "import('./db.js').then((m) => m.decrypt())")
                    t.ok(f"{name}: and so does its page", read == WHOLE, read)
            else:
                t.ok(f"{name}: its background is still a worker", kind == "worker", kind)
                t.ok(f"{name}: a key is refused with a DataCloneError", wrote == {"error": "DataCloneError"}, wrote)
            t.ok(f"{name}: the page still runs script, and the background answers",
                 sv.ev(tab, "document.title") == name and ask("started") == began[name])
            sv.cmd({"do": "close", "id": tab})

        site = opened({"do": "open", "url": f"{sv.BASE}/website"})
        for name in PAGES:
            got = told(site, name)
            t.ok(f"{name}: its content script sees neither the database nor the background's window",
                 got == {"database": False, "window": False}, got)
        t.ok("nor does the website see the database", run(site, "indexedDB.databases().then((d) => d.some((x) => x.name === 'keys'))") is False)
        for name in PAGES:
            # A frame on the extension's page runs, so one on its background
            # page that doesn't was stopped.
            heard = run(site, f"""(async () => {{
              const heard = []; addEventListener("message", (e) => heard.push(e.data));
              for (const path of ["page.html", "_generated_background_page.html"]) {{
                const frame = document.createElement("iframe");
                frame.src = "chrome-extension://{ids[name]}/" + path;
                document.body.append(frame);
                await new Promise((ok) => setTimeout(ok, 2000));
              }}
              return heard;
            }})()""")
            t.ok(f"{name}: nor framed in a website", heard == ["page ran"], heard)
            extra = opened({"do": "ext-page", "id": ids[name], "path": "_generated_background_page.html"})
            ran = sv.ev(extra, "[document.scripts.length > 0, document.documentElement.dataset.ran || 'no'].join(' ')")
            t.ok(f"{name}: the background page's address in a tab runs nothing", ran == "true no", ran)
            sv.cmd({"do": "close", "id": extra})
        sv.cmd({"do": "close", "id": site})

        # WebKit lets go of an idle background after half a minute.
        time.sleep(45)
        site = opened({"do": "open", "url": f"{sv.BASE}/website?wake"})
        for name in PAGES:
            got = told(site, name)
            t.ok(f"{name}: put to sleep, it wakes for a content script's message",
                 isinstance(got.get("started"), str) and got["started"] != began[name], got.get("started"))
            t.ok(f"{name}: and decrypts with the keys it stored", got.get("read") == WHOLE, got.get("read"))
        sv.cmd({"do": "close", "id": site})

        sv.quit()
        sv.launch()
        for name in PAGES:
            loaded(name)
            tab = opened({"do": "ext-page", "id": ids[name], "path": "page.html"})
            read = run(tab, 'chrome.runtime.sendMessage("read")')
            t.ok(f"{name}: and after a relaunch", read == WHOLE, read)
            sv.cmd({"do": "close", "id": tab})
    finally:
        sv.finish()
        subprocess.run(["security", "delete-generic-password", "-s", "com.apple.WebKit.WebCrypto.master+" + BUNDLE], capture_output=True)
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    result = main()
    result.done()
    sys.exit(1 if result.failed else 0)
