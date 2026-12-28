#!/usr/bin/env python3
"""What a tab's menu says its page holds in memory, against what macOS says of
the page's process, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/tab_memory_line.py`.
It uses the split suite's harness: started hidden, in a world of its own,
everything removed afterwards. The menu is built as it opens and never shown.

Pages holding 300, 100 and next to no megabytes, one a link opened beside the
page it came from (they share a process), and one asleep. Checked:
"Holds N MB" is what `footprint` reports, within 5 MB and 5 percent; a shared
process says with how many; asleep, it says nothing; and no page is asked while
no menu is open, whatever the tabs do. PERF_APP=/path/to/Lun.app tries
another build.
"""
import os
import re
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("tab-memory-line")
if os.environ.get("PERF_APP"):
    sv.APP = os.environ["PERF_APP"]


class Pages(BaseHTTPRequestHandler):
    def do_GET(self):
        name = self.path.strip("/")
        size = int(name.split("-")[1]) if "-" in name else 0
        body = f"""<!doctype html><title>{name}</title><a id=link href="/child" target=_blank rel=opener>open</a>
<script>
window.keep = [];
for (let i = 0; i < {size}; i++) {{
  const a = new Uint8Array(1048576);
  for (let j = 0; j < 16; j++) crypto.getRandomValues(a.subarray(j * 65536, (j + 1) * 65536));
  keep.push(a);
}}
</script>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Pages)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def footprint(pid):
    """What macOS's own tool says the process holds, in MB."""
    said = subprocess.run(["/usr/bin/footprint", str(pid)], capture_output=True, text=True).stdout
    found = re.search(r"phys_footprint:\s*([\d.]+)\s*(KB|MB|GB)", said) or re.search(r"Footprint:\s*([\d.]+)\s*(KB|MB|GB)", said)
    return float(found[1]) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[found[2]] if found else None


def opened(name, wait=3.0):
    id = sv.sp("open", url=f"{BASE}/{name}")["resultID"]
    time.sleep(wait)
    return id


def menu(id):
    said = sv.cmd({"do": "tabmenu", "id": id})
    titles = [i["title"] for i in said["items"] if not i["line"]]
    line = next((i for i in said["items"] if i["title"].startswith("Holds")), None)
    return said, titles, line


def held(line):
    found = re.match(r"Holds ([\d.,]+)\s*(MB|GB)", line["title"])
    return float(found[1].replace(",", ".")) * {"MB": 1, "GB": 1024}[found[2]]


def main():
    t = sv.T()
    try:
        sv.setup(sidebar=True)
        subprocess.run(["defaults", "write", sv.SUITE, "privacy.popupSites", "-array", "127.0.0.1"])
        sv.launch()
        ids = {name: opened(name) for name in ["heavy-300", "mid-100", "light", "nap-50", "parent"]}
        before = {x["id"] for x in sv.sp("state")["tabs"]}
        sv.cmd({"do": "click", "id": ids["parent"], "selector": "#link"})
        time.sleep(2.5)
        ids["child"] = next(iter({x["id"] for x in sv.sp("state")["tabs"]} - before))
        for id in list(ids.values()) * 3:
            sv.sp("select", id=id)
            sv.cmd({"do": "eval", "id": id, "js": "document.title += '.'; 1"})
        time.sleep(1)
        said, titles, line = menu(ids["heavy-300"])
        t.ok(f"no page is asked while no menu is open ({said['asked']} times)", said["asked"] == 0, said["asked"])
        for name in ["heavy-300", "mid-100", "light", "parent", "child"]:
            said, titles, line = menu(ids[name])
            real = footprint(said["process"])
            t.ok(f"{name}: “{line and line['title']}”, footprint says {real} MB",
                 line and real and abs(held(line) - real) <= max(5, real * 0.05), (line, real))
            t.ok(f"{name}: grey, by Put to Sleep", line and not line["on"]
                 and 0 < titles.index(line["title"]) - titles.index("Put to Sleep") <= 2, titles)
            shared = "shared with another tab" in line["title"]
            t.ok(f"{name}: {'shared, and says so' if name in ('parent', 'child') else 'in a process of its own'}",
                 shared == (name in ("parent", "child")), line)
        sv.sp("select", id=ids["light"])
        slept = sv.cmd({"do": "sleep", "id": ids["nap-50"]})
        said, titles, line = menu(ids["nap-50"])
        t.ok("asleep: nothing", slept["asleep"] and line is None and "Put to Sleep" in titles, (slept, titles))
    finally:
        sv.quit()
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
