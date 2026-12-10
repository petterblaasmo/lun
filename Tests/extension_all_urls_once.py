#!/usr/bin/env python3
"""An extension that asks for the same sites in several patterns has its
content scripts run once on every page (#1393), in a hidden probe.

Build first (`./build.sh`), then
`/usr/bin/python3 Tests/extension_all_urls_once.py`. It runs a copy of
build/Lun.app under a bundle id of its own, hidden, in a world of its own
with split_view.py's harness; the copy, its WebKit folders and the world are
removed afterwards. It takes about two minutes.

`--measure` prints what it finds as JSON and checks nothing. `--crx
id=path,id=path` then also installs those store packages and says what a
page's process holds with each. `--then Lun.app` launches that build the
second time, for an extension installed by one build and found by the next.

WebKit copies an extension's content scripts once per granted pattern that
reaches a page, unless every website is granted. The shapes here are real
ones: <all_urls> beside https://*/* (1Password) or *://*/* (Immersive
Translate, Dark Reader), *://*/* beside http://*/* and https://*/*
(Bitwarden), a *:// site beside its http:// one. Before, a page on "Some
sites" ran Bitwarden's three times, the last one's ran twice on All sites
too, and going from Some sites back to All sites ran each again in an open
page once per every-website pattern and lost 1Password's second script. Also
checked: what chrome.permissions says is what it said (contains, getAll,
request, remove), the same sites are reached and no other, and one site
turned off is off.
"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("extension-all-urls-once")
BUNDLE = "com.lunbrowser.lun.allurlsonce"
work = Path(tempfile.mkdtemp(prefix="search-allurlsonce-"))
PORT = sv.srv.server_port
A = f"http://127.0.0.1:{PORT}"
B = f"http://localhost:{PORT}"

# name: (host permissions, each content script's matches)
SHAPES = {
    "control": (["<all_urls>"], [["<all_urls>"]]),
    "onepassword": (["<all_urls>"], [["<all_urls>"], ["https://*/*", "http://localhost/*", "http://127.0.0.1/*"]]),
    "immersive": (["<all_urls>"], [["<all_urls>", "*://*/*"]]),
    "darkreader": (["*://*/*"], [["<all_urls>"]]),
    "pair": (["http://*/*", "https://*/*"], [["*://*/*"]]),
    "pairnamed": (["http://*/*", "https://*/*"], [["*://*/*"], ["*://127.0.0.1/*"]]),
    "star": (["*://127.0.0.1/*"], [["http://127.0.0.1/*"]]),
}

CONTAINS = ["<all_urls>", "*://*/*", "http://*/*", "https://*/*", "http://127.0.0.1/*", "https://127.0.0.1/*", "*://127.0.0.1/*",
            "https://other.example/*", "http://other.example/*", "file:///*", "chrome-extension://abcdefghijklmnopabcdefghijklmnop/*"]
# Asked of chrome.permissions by a page of the extension's own.
ASK = """(async () => {
  const out = {};
  const ask = async (name, f) => { try { out[name] = await f(); } catch (e) { out[name] = "threw: " + (e && e.message || e); } };
  const p = chrome.permissions;
  for (const o of %s)
    await ask("contains " + o, () => p.contains({ origins: [o] }));
  const all = async () => ((await p.getAll()).origins || []).sort();
  await ask("getAll", all);
  for (const o of ["http://127.0.0.1/*", "https://*/*", "<all_urls>"]) {
    await ask("request " + o, () => p.request({ origins: [o] }));
  }
  for (const o of ["http://127.0.0.1/*", "https://*/*", "*://*/*", "<all_urls>"]) {
    await ask("remove " + o, () => p.remove({ origins: [o] }));
    await ask("getAll after remove " + o, all);
  }
  window.__said = JSON.stringify(out);
})(); 1""" % json.dumps(CONTAINS)


def probe_copy(name="first", of=Path(sv.ROOT, "build", "Lun.app")):
    app = work / name / "Lun.app"
    shutil.copytree(of, app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def footprint(pid):
    out = subprocess.run(["footprint", "-p", str(pid)], capture_output=True, text=True).stdout
    m = re.search(r"Footprint:\s+([\d.]+)\s+(KB|MB|GB)", out)
    return round(float(m.group(1)) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[m.group(2)], 1) if m else None


def package(name):
    hosts, scripts = SHAPES[name]
    folder = work / name
    folder.mkdir()
    (folder / "manifest.json").write_text(json.dumps({
        "manifest_version": 3, "name": name, "version": "1.0", "host_permissions": hosts,
        "content_scripts": [{"matches": m, "js": [f"s{i}.js"], "run_at": "document_end"} for i, m in enumerate(scripts)],
    }))
    (folder / "page.html").write_text("<!doctype html><p>page")
    for i in range(len(scripts)):
        (folder / f"s{i}.js").write_text(
            f"(() => {{ const d = document.documentElement.dataset; d.{name}{i} = String(+(d.{name}{i} || 0) + 1); }})();\n")
    return folder


def listed():
    return {x["name"]: x for x in sv.cmd({"do": "extensions"})["extensions"]}


def loaded(names, within=30):
    end = time.time() + within
    while time.time() < end:
        have = listed()
        if all(n in have and have[n]["loaded"] for n in names): return have
        time.sleep(0.25)
    return listed()


def counted(tid):
    """How many times each content script has run on an open page."""
    found = json.loads(sv.ev(tid, "JSON.stringify(Object.assign({}, document.documentElement.dataset))") or "{}")
    return {name: [int(found.get(f"{name.lower()}{i}", 0)) for i in range(len(SHAPES[name][1]))] for name in SHAPES}


def opened(base):
    tid = sv.cmd({"do": "open", "url": f"{base}/runs"})["id"]
    time.sleep(2.5)
    return tid


def runs(base):
    """How many times each content script ran on a page just opened."""
    tid = opened(base)
    found = counted(tid)
    sv.cmd({"do": "close", "id": tid})
    return found


def said(id):
    tid = sv.cmd({"do": "ext-page", "id": id, "path": "page.html"})["id"]
    time.sleep(1)
    sv.ev(tid, ASK)
    got = None
    for _ in range(60):
        got = json.loads(sv.ev(tid, "window.__said || 'null'") or "null")
        if got: break
        time.sleep(0.25)
    sv.cmd({"do": "close", "id": tid})
    return got


def page_memory():
    """What a page's process holds, the middle of three fresh ones."""
    out = []
    for n in range(3):
        tid = sv.cmd({"do": "open", "url": f"{A}/mem{n}"})["id"]
        time.sleep(8)
        pid = next(x["process"] for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == tid)
        out.append(footprint(pid))
        sv.cmd({"do": "close", "id": tid})
        time.sleep(1)
    return sorted(out)[1]


def measure(crx=(), then=None):
    out = {}
    sv.setup()
    sv.launch()
    sv.cmd({"do": "ext-answer", "answer": "yes"})
    for name in SHAPES:
        sv.cmd({"do": "ext-folder", "path": str(package(name)), "yes": True})
    have = loaded(SHAPES)
    ids = {n: have[n]["id"] for n in SHAPES}
    time.sleep(1)
    for name, id in ids.items():
        state = sv.cmd({"do": "ext-sites", "id": id})
        out[name] = {"granted": state["granted"], "denied": state["denied"]}
        out[name]["reaches"] = {u: sv.cmd({"do": "ext-sites", "id": id, "url": u})["reaches"] for u in [
            "http://127.0.0.1/a", "https://127.0.0.1/a", "http://other.example/a", "https://other.example/a",
            "file:///etc/hosts", "ftp://other.example/a", f"chrome-extension://{'a' * 32}/a.html"]}
    first, second = runs(A), runs(B)
    for name in SHAPES: out[name]["runs"], out[name]["runs elsewhere"] = first[name], second[name]
    # Again with the app started anew, the extensions found as installed.
    sv.quit()
    if then: sv.APP = then
    sv.launch()
    before = sv.cmd({"do": "ext-answer", "answer": "no"})["asked"]
    loaded(SHAPES)
    time.sleep(1)
    again = runs(A)
    for name, id in ids.items():
        out[name]["runs next launch"] = again[name]
        out[name]["granted next launch"] = sv.cmd({"do": "ext-sites", "id": id})["granted"]
    out["asked at launch"] = [a for a in sv.cmd({"do": "ext-answer", "answer": "yes"})["asked"] if a not in before and "refused" not in a]
    # Runs on: one site, that site taken off, and every site again.
    for name, id in ids.items():
        out[name]["some"] = sv.cmd({"do": "ext-sites", "id": id, "mode": "some", "hosts": ["127.0.0.1"]})["granted"]
    some_a, some_b = runs(A), runs(B)
    left_open = opened(A)
    start = counted(left_open)
    for name, id in ids.items():
        out[name]["runs some"], out[name]["runs some elsewhere"] = some_a[name], some_b[name]
        out[name]["all again"] = sv.cmd({"do": "ext-sites", "id": id, "mode": "all"})["granted"]
    time.sleep(1)
    end = counted(left_open)
    for name in SHAPES: out[name]["runs more in a page left open"] = [b - a for a, b in zip(start[name], end[name])]
    sv.cmd({"do": "close", "id": left_open})
    back = runs(A)
    for name, id in ids.items():
        out[name]["runs all again"] = back[name]
        out[name]["granted none"] = sv.cmd({"do": "ext-sites", "id": id, "mode": "some", "hosts": []})["granted"]
    none = runs(A)
    # What it asks for beyond what it holds is refused, so nothing changes.
    sv.cmd({"do": "ext-answer", "answer": "no"})
    for name, id in ids.items():
        out[name]["runs none"] = none[name]
        sv.cmd({"do": "ext-sites", "id": id, "mode": "some", "hosts": ["127.0.0.1"]})
        out[name]["said some"] = said(id)
        sv.cmd({"do": "ext-sites", "id": id, "mode": "all"})
    for name, id in ids.items(): out[name]["said"] = said(id)
    after = runs(A)
    for name in SHAPES: out[name]["runs after remove"] = after[name]
    if crx:
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        for id in ids.values(): sv.cmd({"do": "ext-enable", "id": id, "on": False})
        time.sleep(1)
        memory = {"no extension": {"MB": page_memory()}}
        for id, path in (c.split("=", 1) for c in crx):
            sv.cmd({"do": "ext-crx", "id": id, "path": path})
            for _ in range(240):
                item = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["id"] == id and x["loaded"]), None)
                if item: break
                time.sleep(0.5)
            if not item:
                memory[id] = "didn't load"
                continue
            time.sleep(6)
            named = memory[item["name"]] = {}
            for mode in ("all", "some"):
                named[mode] = {"granted": sv.cmd({"do": "ext-sites", "id": id, "mode": mode, "hosts": ["127.0.0.1"]})["granted"]}
                time.sleep(1)
                named[mode]["MB"] = page_memory()
            sv.cmd({"do": "ext-enable", "id": id, "on": False})
            time.sleep(1)
        out["memory"] = memory
    return out


# What chrome.permissions.getAll names on All sites, and held to 127.0.0.1:
# as it was with every pattern granted on its own.
NAMED = {
    "control": (["<all_urls>"], ["*://127.0.0.1/*"]),
    "onepassword": (["<all_urls>", "http://127.0.0.1/*", "http://localhost/*"],
                    ["*://127.0.0.1/*", "http://127.0.0.1/*", "https://127.0.0.1/*"]),
    "immersive": (["<all_urls>"], ["*://127.0.0.1/*"]),
    "darkreader": (["*://*/*"], ["*://127.0.0.1/*"]),
    "pair": (["http://*/*", "https://*/*"], ["*://127.0.0.1/*", "http://127.0.0.1/*", "https://127.0.0.1/*"]),
    "pairnamed": (["http://*/*", "https://*/*"], ["*://127.0.0.1/*", "http://127.0.0.1/*", "https://127.0.0.1/*"]),
    "star": (["*://127.0.0.1/*", "http://127.0.0.1/*"], ["*://127.0.0.1/*", "http://127.0.0.1/*"]),
}


def check(t, found):
    t.ok("nothing is asked again at the next launch", found["asked at launch"] == [], found["asked at launch"])
    for name in SHAPES:
        f, once = found[name], [1] * len(SHAPES[name][1])
        everywhere = name != "star"
        t.ok(f"{name}: each script runs once on All sites", f["runs"] == once, f["runs"])
        t.ok(f"{name}: and at the next launch", f["runs next launch"] == once, f["runs next launch"])
        t.ok(f"{name}: once on a named site, not on another", f["runs some"] == once and not any(f["runs some elsewhere"]),
             (f["runs some"], f["runs some elsewhere"]))
        t.ok(f"{name}: All sites again: an open page runs each once more at most", max(f["runs more in a page left open"]) <= 1,
             f["runs more in a page left open"])
        t.ok(f"{name}: All sites again: a new page runs each once", f["runs all again"] == once, f["runs all again"])
        t.ok(f"{name}: its one site turned off: runs nowhere", f["granted none"] == [] and not any(f["runs none"]),
             (f["granted none"], f["runs none"]))
        reach = {u: u.startswith("http") and (everywhere or "127.0.0.1" in u) for u in f["reaches"]}
        t.ok(f"{name}: reaches the sites it asked for, no file, no other extension", f["reaches"] == reach, f["reaches"])
        for where, names in zip(("said", "said some"), NAMED[name]):
            said, every = f[where], everywhere and where == "said"
            held = {o: every or "://127.0.0.1" in o for o in CONTAINS}
            for o in ("file:///*", "chrome-extension://abcdefghijklmnopabcdefghijklmnop/*"): held[o] = False
            at = "All sites" if where == "said" else "Some sites"
            t.ok(f"{name}: permissions.contains, {at}", {o: said[f"contains {o}"] for o in CONTAINS} == held, said)
            t.ok(f"{name}: permissions.getAll, {at}", said["getAll"] == names, said["getAll"])
            t.ok(f"{name}: permissions.request for a site it has, {at}: yes", said["request http://127.0.0.1/*"] is True, said)
            t.ok(f"{name}: permissions.remove takes nothing the manifest requires, {at}",
                 all(str(said[k]).startswith("threw") for k in said if k.startswith("remove "))
                 and said["getAll after remove <all_urls>"] == names, said)


def main():
    t = sv.T()
    sv.APP = probe_copy()
    try:
        crx = sys.argv[sys.argv.index("--crx") + 1].split(",") if "--crx" in sys.argv else ()
        then = probe_copy("then", sys.argv[sys.argv.index("--then") + 1]) if "--then" in sys.argv else None
        found = measure(crx, then)
    finally:
        sv.finish()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        shutil.rmtree(work, ignore_errors=True)
    if "--measure" in sys.argv:
        print(json.dumps(found, indent=1))
    else:
        check(t, found)
        t.done()
    return t


if __name__ == "__main__":
    t = main()
    sys.exit(1 if t.failed else 0)
