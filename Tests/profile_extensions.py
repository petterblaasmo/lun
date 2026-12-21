#!/usr/bin/env python3
"""Each profile's own extensions, with real MV3 workers, in a hidden probe.

Build a dev build first (./build.sh), then run
`/usr/bin/python3 Tests/profile_extensions.py`. Lun has no switch for it:
a profile always has its own extensions and their storage. A profile made
now starts with none; one there before the first launch that kept them
apart gets a copy of Personal's, switched on and off as they were, its
storage fresh (ProfileExtensionsMove).
"""
import json
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

import split_view as sv

sv.use("profile-ext")
fixture = Path(tempfile.mkdtemp(prefix="lun-profile-ext-"))
MOVED = "extensions.perProfile.moved"


def write_fixture():
    (fixture / "manifest.json").write_text(json.dumps({
        "manifest_version": 3, "name": "Profile witness", "version": "1",
        "permissions": ["storage", "tabs"], "host_permissions": ["http://127.0.0.1/*"],
        "background": {"service_worker": "worker.js"},
        "content_scripts": [{"matches": ["http://127.0.0.1/*"], "js": ["content.js"]}],
    }))
    (fixture / "content.js").write_text("""
document.documentElement.dataset.started = "yes";
browser.runtime.sendMessage(location.pathname.slice(1)).then(value => {
    document.documentElement.dataset.answer = JSON.stringify(value);
});
""")
    # The first page to ask names the storage's owner: storage.local is
    # the extension's own, kept by WebKit per profile.
    (fixture / "worker.js").write_text("""
browser.runtime.onMessage.addListener(async name => {
    const {owner} = await browser.storage.local.get("owner");
    if (!owner) await browser.storage.local.set({owner: name});
    const tabs = await browser.tabs.query({});
    return {owner: owner || name, urls: tabs.map(tab => tab.url).filter(Boolean)};
});
""")


def wait(read, within=25):
    end = time.monotonic() + within
    result = None
    while time.monotonic() < end:
        result = read()
        if result:
            return result
        time.sleep(.2)
    raise AssertionError(f"timeout, last result {result}")


def cmd(profile, verb, **fields):
    windows = sv.cmd({"do": "windows"})["windows"]
    assert not any(w["shown"] for w in windows), "a window came on screen"
    window = next(i for i, w in enumerate(windows, 1) if w["profile"] == profile)
    return sv.cmd({"do": verb, "window": window, **fields})


def extensions(profile):
    return cmd(profile, "extensions")["extensions"]


def loaded(profile):
    return wait(lambda: next((x for x in extensions(profile) if x["loaded"]), None))["id"]


def visit(profile, owner, hidden=None):
    page = cmd(profile, "open", url=f"{sv.BASE}/{profile}")["id"]

    def eval_js(js):
        return cmd(profile, "eval", id=page, js=js).get("value")
    wait(lambda: eval_js("document.readyState === 'complete' && location.pathname") == "/" + profile)
    if owner is None:
        time.sleep(1)
        assert not eval_js("!!document.documentElement.dataset.started"), f"{profile} ran an extension"
    else:
        value = json.loads(wait(lambda: eval_js("document.documentElement.dataset.answer || ''")))
        assert value["owner"] == owner, value
        assert f"{sv.BASE}/{profile}" in value["urls"], value
        if hidden:
            assert f"{sv.BASE}/{hidden}" not in value["urls"], value
    print("ok", profile, "storage owner", owner, "hidden", hidden, flush=True)


def profile_id(name):
    return next(p["id"] for p in json.load(open(f"{sv.SUPPORT}/profiles.json")) if p["name"] == name)


def window(name):
    if not any(w["profile"] == name for w in sv.cmd({"do": "windows"})["windows"]):
        sv.cmd({"do": "profile", "action": "window", "name": name})


ids = []


def main():
    write_fixture()
    sv.setup(spaces=True)
    sv.launch()
    # Made before any extension: copied to by the move at the next launch.
    sv.cmd({"do": "profile", "action": "new", "name": "Old"})
    ids.append(profile_id("Old"))
    sv.cmd({"do": "profile", "action": "new", "name": "Work"})
    ids.append(profile_id("Work"))
    window("Work")
    cmd("Personal", "ext-folder", path=str(fixture), yes=True)
    ext = loaded("Personal")
    visit("Personal", "Personal")
    # Made after the move: none of Personal's.
    assert not extensions("Work"), extensions("Work")
    visit("Work", None)
    cmd("Work", "ext-folder", path=str(fixture), yes=True)
    assert loaded("Work") == ext
    # Its own storage, and only its own profile's tabs.
    visit("Work", "Work", "Personal")
    visit("Personal", "Personal", "Work")
    cmd("Work", "ext-private", id=ext, on=True)
    assert extensions("Work")[0]["private"] and not extensions("Personal")[0]["private"]
    assert cmd("Work", "ext-sites", id=ext, mode="click")["mode"] == "click"
    assert cmd("Personal", "ext-sites", id=ext)["mode"] == "all"
    cmd("Work", "ext-enable", id=ext, on=False)
    visit("Work", None)
    visit("Personal", "Personal", "Work")

    # The move, as at the first launch of this version: Old, there before
    # and with no folder of its own, gets Personal's; Work, with its own
    # folder already, keeps its own (off).
    sv.quit()
    subprocess.run(["defaults", "delete", sv.SUITE, MOVED], capture_output=True)
    sv.launch()
    window("Work")
    window("Old")
    assert Path(f"{sv.SUPPORT}/ProfileExtensions/{ids[0]}/{ext}/manifest.json").exists()
    assert loaded("Old") == ext
    visit("Old", "Old", "Personal")
    visit("Personal", "Personal", "Old")
    assert not extensions("Work")[0]["enabled"]
    visit("Work", None)
    # Done once: a profile made now still starts with none.
    sv.cmd({"do": "profile", "action": "new", "name": "Later"})
    ids.append(profile_id("Later"))
    sv.quit()
    sv.launch()
    window("Later")
    assert not extensions("Later"), extensions("Later")

    window("Work")
    cmd("Work", "ext-enable", id=ext, on=True)
    assert loaded("Work") == ext
    assert cmd("Work", "ext-sites", id=ext)["mode"] == "click"
    assert cmd("Personal", "ext-sites", id=ext)["mode"] == "all"
    cmd("Work", "ext-remove", id=ext)
    assert not extensions("Work") and loaded("Personal") == ext
    sv.cmd({"do": "profile", "action": "delete", "name": "Old"})
    assert not Path(f"{sv.SUPPORT}/ProfileExtensions/{ids[0]}").exists()
    visit("Personal", "Personal", "Old")
    print("all ok", flush=True)


if __name__ == "__main__":
    try:
        main()
    finally:
        sv.finish()
        # What the profiles' extensions kept outside the world's folder:
        # their settings and WebKit's extension storage, by profile id.
        for id in ids:
            for world in (sv.W,):
                subprocess.run(["defaults", "delete", f"com.lunbrowser.lun.extensions.{world}.{id.upper()}"],
                               capture_output=True)
            shutil.rmtree(Path(sv.WEBKIT) / "WebExtensions" / id.upper(), ignore_errors=True)
            shutil.rmtree(Path(sv.WEBKIT) / "WebExtensions" / id.lower(), ignore_errors=True)
        shutil.rmtree(fixture, ignore_errors=True)
