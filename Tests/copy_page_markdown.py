#!/usr/bin/env python3
"""Copy Page as Markdown (PageMarkdown.swift) and Copy Link with Highlight
(HighlightLink.swift), on made-up pages in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/copy_page_markdown.py`. It uses
the split suite's harness in a world of its own: started hidden, no window or
menu shown, everything removed afterwards. The bench's `pagemarkdown` and
`highlightlink` run what the menus' items run, onto pasteboards of the bench's
own: the Mac's clipboard is never touched. Pages out of sight are slowed as in
the shipped browser (SEARCH_MEASURE), so a tab behind another is read as it
would be.

Copied: an article (headings, nested, numbered and task lists, quotes, tables,
code with its language, links, pictures, escaping), an app's page, a docs page,
a right-to-left one, plain text and Markdown opened as they are, a formula, a
PDF, a canvas with no words, a page that didn't load, one with 90 000 elements,
words picked, several tabs with one asleep, reading mode, a private tab, a
small window. Never:
what is typed into a field, or anything out of sight.

Links: each is opened in a new tab, and WebKit is asked which words it marked
there, and where.
"""
import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("copy-page-markdown")
t = sv.T()

LONG = "The harbour wakes before the town does, and the boats that slept against the quay begin to knock on it, one after another, as the water comes back under them. "
PAGES = {
"/article": """<!doctype html><title>Tide & time | The Quay</title><style>.sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0,0,0,0)}
.off{position:absolute;left:-9999px}.none{display:none}.ghost{opacity:0}.reveal{opacity:0;transition:opacity .4s}.tiny{font-size:0}.cap{float:left;font-size:3em}</style>
<header><nav><a href=/>Home</a> <a href=/news>News</a></nav></header>
<main><article><h1>Tide &amp; time <a class=anchor href="#tide">#</a></h1>
<p><span class=cap>T</span>he <b>harbour </b>wakes <em>before</em> the town, says <a href="/people/anna_(b)?x=1">Anna</a><sup><a href="#n1">[1]</a></sup>. """ + LONG * 2 + """</p>
<p>Use <code>tide_at(hour)</code> or <code>a `b` c</code>; snake_case stays, _this_ and *that* don&#39;t, 2 * 3 * 4 = 24, &lt;b&gt; and &amp;copy; are words. """ + LONG + """</p>
<p>First line<br>second line<br><br>- a dash<br>1. a number<br># a hash</p>
<p class=none>HIDDEN none</p><p class=sr>HIDDEN sr</p><p class=off>HIDDEN off</p><p class=ghost>HIDDEN ghost</p><p class=tiny>HIDDEN tiny</p><p style="visibility:hidden">HIDDEN visibility</p>
<h2>Boats</h2>
<ul><li>Rowing <ul><li>With one oar</li><li>With two<ol start=3><li>Three</li><li>Four</li></ol></li></ul></li><li><p>Sailing</p><p>Needs wind.</p></li></ul>
<ul class=tasks><li><input type=checkbox checked disabled> Tar the hull</li><li><input type=checkbox disabled> Mend the sail</li></ul>
<blockquote><p>A quiet sea never made a sailor.</p><footer>Old saying</footer></blockquote>
<figure><img src="/boat (1).svg" alt="A boat [small]" width=400 height=300><figcaption>The boat, 1920</figcaption></figure>
<img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" alt="HIDDEN data"><img src="/pixel.svg" width=1 height=1>
<h3>Hours</h3>
<table><caption>High water</caption><thead><tr><th>Day</th><th>Morning</th><th>Evening</th></tr></thead><tbody><tr><td>Monday</td><td>06:10 | early</td><td rowspan=2>18:40</td></tr><tr><td>Tuesday</td><td><b>07:02</b><br>late</td></tr></tbody></table>
<table><tr><th>Length</th><td>7 m</td></tr><tr><th>Built</th><td>1920</td></tr></table>
<pre class="language-python"><code><span class=lineno style="user-select:none;-webkit-user-select:none">1</span>def tide(h):
<span class=lineno style="user-select:none;-webkit-user-select:none">2</span>    return h * 2  # ```
</code></pre>
<div class="highlight-source-js"><pre>let a = 1<br>let b = 2</pre></div>
<p class=reveal style="margin-top:3000px">This one fades in as you scroll to it.</p>
<form><p>HIDDEN form</p><input value="typed secret"><textarea>typed secret two</textarea></form><div contenteditable>typed secret three</div>
<aside>HIDDEN aside</aside></article></main><footer>HIDDEN footer</footer>""",
"/app": """<!doctype html><title>Board</title><style>.row{display:flex;gap:8px}.card{display:block}</style><div id=root><header role=banner>Logo</header><nav>Menu</nav><main>
<h1>Board</h1><div class=row><div>Status</div><div>Open</div></div><div class=row><span>Owner</span><span>Kari</span></div>
<div class=row><a class=card href="/t/1"><div>Bug</div><h3>Fix the winch</h3><p>It slips in rain.</p></a><a class=card href="/t/2"><h3>Paint the quay</h3></a></div>
<button>Save</button><h3><button>How do I pay?</button></h3><div>By card.</div><input value="typed secret"><div role=textbox contenteditable=true>typed secret</div>
<svg width=20 height=20><title>HIDDEN svg</title></svg><i class="material-icons" style="font-family:'Material Icons'">menu</i></main></div>""",
"/rtl": """<!doctype html><html dir=rtl lang=ar><title>المد</title><main><h1>المد والجزر</h1><p>البحر <strong>يرتفع</strong> مرتين في اليوم.</p><ul><li>القارب <a href="/x">الأول</a></li></ul></main>""",
"/empty": "<!doctype html><title>Nothing here</title><canvas width=300 height=300></canvas>",
"/twice": "<!doctype html><title>Twice</title><p>" + "x y z<br>" * 3 + "</p><p>The sea rises.</p><div style='height:3000px'></div><p id=low>Then the sea falls.</p>",
"/notes.md": ("text/plain; charset=utf-8", "# Notes on tides\n\n- one\n- *two*\n"),
"/robots.txt": ("text/plain; charset=utf-8", "User-agent: *\nDisallow: /x_y\n"),
"/math": """<!doctype html><title>Sums</title><main><p>So <span class=katex><span class=katex-mathml style="position:absolute;clip:rect(1px,1px,1px,1px);width:1px;height:1px;overflow:hidden"><math><semantics><mrow><mi>x</mi></mrow><annotation encoding="application/x-tex">x^2</annotation></semantics></math></span><span class=katex-html aria-hidden=true>x2</span></span> grows by 10<sup>6</sup>.</p></main>""",
}
PAGES["/docs"]="""<!doctype html><title>Array.map() - Docs</title><style>.line{display:block}.shut{max-height:0;overflow:hidden}.modal{position:fixed;left:0;right:0;bottom:0;height:90px}</style>
<div class=modal role=dialog>HIDDEN cookies</div><div class=page><div class=side><ul><li><a href=/a>All</a></li></ul></div><main><h1>Array.map()</h1>
<p>Wow!<a href="/a"><code>map()</code></a> returns a <code><a href="/array">new array</a></code>. See <a href="https://docs.example/x">https://docs.example/x</a>. <a href="javascript:void 0">Run</a> it, <a href=#><img src=/pixel.svg alt="🙂" width=20 height=20></a>. H<sub>2</sub>O <del>old</del> <q>said</q>.</p>
<div class="code-block" data-language="tsx"><pre class="shiki"><code><span class="line"><span>const a = [1]</span></span><span class="line"><span>  .map(x =&gt; x)</span></span><span class="line"></span></code></pre><button>Copy</button></div>
<div class=shut><p>HIDDEN folded</p></div><details><summary>More</summary><p>HIDDEN details</p></details><details open><summary>Open</summary><p>Shown.</p></details>
<dl><dt>callback</dt><dd>A function.</dd><dt>thisArg</dt><dd>What <code>this</code> is.</dd></dl>
<table class=layout><tr><td><h3>Left</h3></td><td><p>Right</p></td></tr></table>
<table><tr><td>a</td><td>1</td></tr><tr><td>b</td><td>2</td></tr></table>
<ol><li>One<pre>x = 1
y = 2</pre></li><li><b>Two</b><b> </b>more</li><li value=7>Seven</li></ol><hr>
<x-note><div>A custom <i>element</i></div></x-note><span><div>In a span</div></span>
<p style="white-space:pre-wrap">Kept
lines   here</p><h2>C #</h2><h4><b>Bold</b> <a href="#h">¶</a></h4></main></div>"""

PARAGRAPH = "<p>The <b>harbour</b> wakes before the town does, and <a href=/x>the boats</a> that slept against the quay begin to knock on it, one after another.</p>"
PAGES["/huge"] = "<!doctype html><title>Huge</title><main><article>" + PARAGRAPH * 30000 + "</article></main>"
PAGES["/words"] = """<!doctype html><title>Words</title><h1>Tides</h1><p>The sea rises twice a day, and the sea falls twice a day.</p>
<p>A co-operative harbour, open &amp; busy, for boats.</p><table><tr><td>Anna</td><td>Yes</td></tr><tr><td>Bo</td><td>Yes</td></tr></table>
<p>First line<br>second line of it</p><pre>let a = 1
  let b = 2</pre><p>A paragraph that goes on for quite some time so the selection of it all is longer than a hundred characters, surely.</p>
<div style="height:3000px"></div><h2 id=low>Low water</h2><p>بحر هادئ وبحر عال</p><p>東京は日本の首都です。東京は大きい。</p><p>Mooring fee</p><ul><li>same</li><li>same</li><li>same</li><li>same</li></ul><div style="height:3000px"></div>"""
# Counts the page's longest wait while it is copied, from the page itself.
WATCH = """window.gaps = []; var c = new MessageChannel(), last = performance.now(); c.port1.onmessage = function () {
  var now = performance.now(); gaps.push(now - last); last = now; c.port2.postMessage(0); }; c.port2.postMessage(0); 1"""
# A page that would change what it is read with, if it could.
PAGES["/trap"] = """<!doctype html><title>Trap</title><main><p>Real words.</p></main><script>
window.getSelection = window.getComputedStyle = function () { return null; }; String.prototype.replace = function () { return 'TAKEN'; };
Array.prototype.map = function () { return ['TAKEN']; }; document.querySelector = function () { return null; }; var names = Object.keys(window).length;</script>"""


def paper(*lines):
    """A PDF of one page with these lines on it."""
    drawn = b"BT /F1 12 Tf 60 780 Td " + b" ".join(b"(%s) Tj 0 -18 Td" % line.encode() for line in lines) + b" ET"
    objs = [b"<< /Type /Catalog /Pages 2 0 R >>", b"<< /Type /Pages /Kids [4 0 R] /Count 1 >>",
            b"<< /Length %d >>\nstream\n" % len(drawn) + drawn + b"\nendstream",
            b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 3 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
            b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    out, offsets = bytearray(b"%PDF-1.4\n"), []
    for n, body in enumerate(objs, 1):
        offsets.append(len(out)); out += b"%d 0 obj\n" % n + body + b"\nendobj\n"
    xref = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1) + b"".join(b"%010d 00000 n \n" % o for o in offsets)
    return bytes(out + b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, xref))


PAGES["/fees.pdf"] = ("application/pdf", paper("Harbour fees", "# 7 m boats: 100 kr"))
PICTURE = ("image/svg+xml", '<svg xmlns="http://www.w3.org/2000/svg" width="400" height="300"><rect width="400" height="300"/></svg>')
PAGES["/boat%20(1).svg"] = PAGES["/pixel.svg"] = PICTURE


class Pages(BaseHTTPRequestHandler):
    def do_GET(self):
        kind, body = "text/html; charset=utf-8", PAGES.get(self.path.split("?")[0])
        if isinstance(body, tuple): kind, body = body
        self.send_response(404 if body is None else 200)
        body = (body or "").encode() if not isinstance(body, bytes) else body
        self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(body))); self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a): pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Pages); threading.Thread(target=server.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{server.server_port}"
PICK = """(function () { var walk = document.createTreeWalker(document.body, 4), nodes = [], n; while ((n = walk.nextNode())) nodes.push(n);
function at(words, k, end) { for (var i = 0; i < nodes.length; i++) { var p = -1; while ((p = nodes[i].data.indexOf(words, p + 1)) >= 0)
  if (k-- === 0) return [nodes[i], end ? p + words.length : p]; } }
var a = at(%r, %d, false), b = at(%r, %d, true), r = document.createRange(); r.setStart(a[0], a[1]); r.setEnd(b[0], b[1]);
getSelection().removeAllRanges(); getSelection().addRange(r); return getSelection().toString(); })()"""


def open_(path):
    tab = sv.sp("open", url=BASE + path)["resultID"]
    sv.cmd({"do": "wait", "id": tab, "seconds": 20}); time.sleep(0.3)
    return tab


def pick(tab, words, to=None, nth=0): return sv.ev(tab, PICK % (words, nth, to or words, 0 if to else nth))
def quiet():
    """Until no line is up: one said over another waits its turn."""
    end = time.time() + 8
    while sv.sp("state")["announced"] and time.time() < end: time.sleep(0.05)


def alone(**f): quiet(); return copy(**f)
def copy(by="front", **f): return sv.cmd({"do": "pagemarkdown", "by": by, **f})
def tail(got): return got["copied"].split("\n\n", 1)[-1].rstrip("\n")


def has(name, got, *wanted):
    missing = [w for w in wanted if w not in got["copied"]]
    t.ok(name, not missing, f"missing {missing} in\n{got['copied']}")


def clean(name, got):
    t.ok(f"{name}: nothing hidden, nothing typed", not re.search("HIDDEN|typed secret", got["copied"]), got["copied"])


def markdown():
    article = open_("/article?id=4&utm_source=mail"); got = copy()
    t.ok("article: the title, then the address without its tracking", got["copied"].startswith(f"# Tide & time\n{BASE}/article?id=4\n\nThe **harbour** wakes *before* the town"), got["copied"][:200])
    t.ok("…and it says so", got["said"] == "Page copied as Markdown", got["said"])
    t.ok("…as text only", "org.nspasteboard.TransientType" not in got["types"], got["types"])
    clean("article", got)
    here = BASE
    has("…links whole, footnotes", got, f"[Anna]({here}/people/anna_%28b%29?x=1)[\\[1\\]]({here}/article?id=4&utm_source=mail#n1)")
    has("…code and what Markdown would read", got, "`tide_at(hour)` or ``a `b` c``; snake_case stays, \\_this\\_ and \\*that\\* don't, 2 * 3 * 4 = 24, \\<b> and \\&copy;")
    has("…line breaks and what a line starts with", got, "First line  \nsecond line\n\n\\- a dash  \n1\\. a number  \n\\# a hash")
    has("…nested and numbered lists", got, "- Rowing\n  - With one oar\n  - With two\n\n    3. Three\n    4. Four\n- Sailing\n\n  Needs wind.")
    has("…tasks and a quote", got, "- [x] Tar the hull\n- [ ] Mend the sail", "> A quiet sea never made a sailor.\n>\n> Old saying")
    has("…a picture and its caption", got, f"![A boat \\[small\\]]({here}/boat%20%281%29.svg)\n\nThe boat, 1920")
    has("…tables", got, "| Day | Morning | Evening |\n| --- | --- | --- |\n| Monday | 06:10 \\| early | 18:40 |\n| Tuesday | **07:02**<br>late |  |", "|  |  |\n| --- | --- |\n| Length | 7 m |")
    has("…code blocks with their language", got, "````python\ndef tide(h):\n    return h * 2  # ```\n````", "```js\nlet a = 1\nlet b = 2\n```")
    has("…what fades in further down", got, "This one fades in as you scroll to it.")

    app = open_("/app"); got = copy(); clean("app", got)
    has("app: its main part", got, "Status Open\n\nOwner Kari", f"### [Fix the winch]({here}/t/1)\n\nIt slips in rain.", "### How do I pay?")
    docs = open_("/docs"); got = copy(); clean("docs", got)
    has("docs: linked code, own lines in code, terms", got, f"Wow\\![`map()`]({here}/a) returns a [`new array`]({here}/array)", "```tsx\nconst a = [1]\n  .map(x => x)\n```", "**callback**\n\nA function.", "1. One\n\n   ```\n   x = 1\n   y = 2\n   ```", "Kept  \nlines here")
    rtl = open_("/rtl"); got = copy()
    has("right to left", got, "# المد والجزر\n", "البحر **يرتفع** مرتين", f"- القارب [الأول]({here}/x)")
    open_("/math"); has("a formula", copy(), "So $x^2$ grows by 10<sup>6</sup>.")
    open_("/notes.md"); got = copy()
    t.ok("Markdown opened as it is", got["copied"] == f"# Notes on tides\n{here}/notes.md\n\n- one\n- *two*\n", got["copied"])
    open_("/robots.txt"); has("plain text", copy(), "```\nUser-agent: *\nDisallow: /x_y\n```")
    trap = open_("/trap"); got = copy()
    t.ok("a page can't change what it is read with", tail(got) == "Real words.", got["copied"])
    t.ok("…and sees nothing of it", sv.ev(trap, "Object.keys(window).length - names") == 0)

    open_("/fees.pdf"); time.sleep(1); got = alone()
    t.ok("a PDF gives its words", "Harbour fees\n\\# 7 m boats: 100 kr" in got["copied"] and got["said"] == "Page copied as Markdown", got)
    open_("/empty"); got = alone()
    t.ok("a page with no words: its title and link, and that is said", got["copied"] == f"# Nothing here\n{here}/empty\n" and got["said"] == "Title and link copied: no text to read here", got)
    sv.sp("open", url="http://127.0.0.1:9/gone"); time.sleep(3); got = alone()
    t.ok("a page that didn't load: the same", "http://127.0.0.1:9/gone" in got["copied"] and got["said"].startswith("Title and link copied"), got)

    huge = open_("/huge"); time.sleep(2); quiet(); sv.ev(huge, WATCH); time.sleep(0.3); sv.ev(huge, "gaps = []; 1"); got = copy()
    time.sleep(0.2); longest = sv.ev(huge, "Math.max.apply(null, gaps)")
    print(f"        90 000 elements: {got['ms']:.0f} ms, {len(got['copied'])} letters, the page held {longest:.0f} ms at most")
    t.ok("a page without end stops, and says so", len(got["copied"]) < 700_000 and got["copied"].endswith("\n\n…\n") and got["said"] == "Start of the page copied as Markdown", (len(got["copied"]), got["said"]))
    t.ok("…and stays quick meanwhile", longest is not None and longest < 250, longest)
    sv.sp("close", id=huge)
    return article, app, docs, rtl


def picked(article, app, docs, rtl):
    sv.sp("select", id=article); pick(article, "town", "Anna"); got = alone()
    t.ok("words picked: those, and that is said", tail(got) == f"town, says [Anna]({BASE}/people/anna_%28b%29?x=1)" and got["said"] == "Selection copied as Markdown", got)
    pick(article, "Boats", "oar"); t.ok("…over several blocks, each as it was", tail(copy()) == "## Boats\n\n- Rowing\n  - With one oar", copy())
    pick(article, "def tide", "return h"); t.ok("…code", tail(copy()) == "```python\ndef tide(h):\n    return h\n```", copy())
    sv.sp("select", id=app); got = alone(by="tab", id=article)
    t.ok("a tab behind: all of it, whatever is picked there", "## Boats" in got["copied"] and "### Hours" in got["copied"] and got["said"] == "Page copied as Markdown", got["said"])

    asleep = open_("/twice"); sv.sp("select", id=app)
    slept = sv.cmd({"do": "sleep", "id": asleep, "hand": True})
    t.ok("one put to sleep", slept["asleep"], slept)
    # Picked in another order than the column's; the bench wants the tab in
    # front first, as a second ⌘-click would take it out again.
    names = {app: "Board", rtl: "المد والجزر", asleep: "Twice", docs: "Array.map()"}
    column = [names[id] for id in sv.order(sv.sp("pick", ids=[app, rtl, asleep, docs])) if id in names]
    got = alone(by="picked"); titles = [line[2:] for line in got["copied"].split("\n") if line.startswith("# ")]
    t.ok("four tabs, in the column's order", len(titles) == 4 and titles == column != list(names.values()), (titles, column))
    t.ok("…the one asleep gives its title and link", f"\n\n---\n\n# Twice\n{BASE}/twice\n\n---\n\n# " in got["copied"], got["copied"])
    t.ok("…and sleeps on", next(x for x in sv.cmd({"do": "tabs"})["tabs"] if asleep.lower().startswith(x["id"].lower()))["asleep"] is True)
    t.ok("…and it says so", got["said"] == "3 pages copied, 1 as a link only", got["said"])
    t.ok("the menu bar's and its key take the picked ones too", copy()["copied"] == got["copied"])
    print(f"        four tabs: {got['ms']:.0f} ms"); clean("several", got)

    # Every row's own menu has the line, under the same neighbour.
    sv.cmd({"do": "copyaddress", "by": "read"})
    menus = [sv.cmd({"do": "columnmenu", "x": 60, "y": y})["items"] for y in range(40, 400, 6)]
    many = next((m for m in menus if "Copy Addresses" in m), [])
    t.ok("several picked: Copy Pages as Markdown, under Copy Addresses", "Copy Addresses" in many and many[many.index("Copy Addresses") + 1] == "Copy Pages as Markdown", many)
    sv.sp("select", id=docs)
    menus = [sv.cmd({"do": "columnmenu", "x": 60, "y": y, "deep": True})["lines"] for y in range(40, 400, 6)]
    one = next(([sub["title"] for sub in line["lines"]] for m in menus for line in m if line["title"] == "Copy"), [])
    t.ok("one tab: Copy › Page as Markdown, after Markdown Link", one[-2:] == ["Markdown Link", "Page as Markdown"], one)

    # Reading mode has put the article in the page's place.
    sv.sp("select", id=article); sv.ev(article, "getSelection().removeAllRanges(); 1"); before = tail(copy())
    sv.cmd({"do": "press", "code": 15, "chars": "r", "mods": ["cmd", "opt"]})
    for _ in range(40):
        time.sleep(0.2)
        if sv.ev(article, "!!document.getElementById('office-reader')"): break
    got = copy()
    t.ok("in reading mode: the article, its title once", got["copied"].count("Tide & time") == 1 and "## Boats" in got["copied"] and before.split("\n")[0][:40] in got["copied"], got["copied"][:400])

    shy = sv.cmd({"do": "open", "url": BASE + "/rtl", "private": True})["id"]
    sv.cmd({"do": "wait", "id": shy, "seconds": 20}); time.sleep(0.5); got = copy("tab", id=shy)
    t.ok("a private tab's words are marked as passing", "org.nspasteboard.TransientType" in got["types"] and "**" in got["copied"], got["types"])


def highlight():
    page = open_("/words?a=1#low")

    def link(words, to=None, nth=0):
        # In front, as a page that is right-clicked is: its window says it.
        sv.sp("select", id=page); time.sleep(0.2); pick(page, words, to, nth); quiet()
        return sv.cmd({"do": "highlightlink", "id": page})

    def opened(address):
        tab = sv.sp("open", url=address)["resultID"]; sv.cmd({"do": "wait", "id": tab, "seconds": 20}); time.sleep(0.5)
        got = sv.cmd({"do": "highlightlink", "id": tab, "marked": True}); got["y"] = sv.ev(tab, "scrollY"); sv.sp("close", id=tab)
        return got

    start = f"{BASE}/words?a=1#low:~:text="
    seen = {}
    for name, words, to, nth, wanted, marked in [
        ("there once", "Mooring fee", None, 0, "Mooring%20fee", "Mooring fee"),
        ("the first of two", "sea", None, 0, "sea,-rises", "sea"),
        ("the second of two", "sea", None, 1, "sea,-falls", "sea"),
        ("a table's first Yes", "Yes", None, 0, "Yes,-Bo", "Yes"),
        ("a table's second Yes", "Yes", None, 1, "Yes,-First", "Yes"),
        ("half a word", "operative harb", None, 0, "operative%20harbour", "operative harbour"),
        ("the link's own marks", "co-operative harbour, open & busy", None, 0, "co%2Doperative%20harbour%2C%20open%20%26%20busy", "co-operative harbour, open & busy"),
        ("over a line break", "First line", "second line", 0, "First%20line,second%20line", "First line\nsecond line"),
        ("code over two lines", "let a", "b = 2", 0, "let%20a%20%3D%201,let%20b%20%3D%202", "let a = 1\n  let b = 2"),
        ("a long pick", "A paragraph", "surely.", 0, None, None),
        ("over two blocks", "Tides", "The sea", 0, "Tides,The%20sea", None),
        # The "and" is written onto the word: half of it is made whole.
        ("right to left", "بحر", None, 1, None, "وبحر"),
        ("no spaces between words", "東京", None, 1, None, "東京"),
    ]:
        got = link(words, to, nth); went = opened(got["copied"]); seen[name] = went
        t.ok(f"{name}: the link", got["copied"].startswith(start) and (wanted is None or got["copied"] == start + wanted) and got["said"] == "Link with highlight copied", got)
        t.ok("…opens with those words marked", len(went["at"]) == 1 and (marked is None or went["words"] == marked), went)
    t.ok("the two of the same words are two places", seen["the first of two"]["at"] != seen["the second of two"]["at"]
         and seen["a table's first Yes"]["at"] != seen["a table's second Yes"]["at"], seen)
    t.ok("the page is scrolled to them", seen["there once"]["y"] > 1000 and seen["the first of two"]["y"] < 200, (seen["there once"], seen["the first of two"]))

    got = link("same", None, 2)
    t.ok("words that can't be told apart: the address, and that is said", got["copied"] == f"{BASE}/words?a=1#low" and got["said"] == "Address copied: those words are on the page more than once", got)

    # The right-click menu, made of WebKit's own names and never shown.
    def menu(tab, *ids, **f): return sv.cmd({"do": "highlightlink", "id": tab, "menu": ["WKMenuItemIdentifier" + i for i in ids], **f})
    theirs = menu(page, "Copy", "CopyLinkWithHighlight", "ShareMenu")["items"]
    t.ok("WebKit's own item is the one used, and stays one", len(theirs) == 3, theirs)
    t.ok("a WebKit without one gets it, under Copy", menu(page, "Copy", "ShareMenu")["items"][1] == "Copy Link with Highlight")
    t.ok("not in a field", len(menu(page, "Cut", "Copy", "Paste")["items"]) == 3)
    t.ok("not with nothing picked", len(menu(page, "Reload")["items"]) == 1)
    pick(page, "Mooring fee"); got = menu(page, "Copy", "CopyLinkWithHighlight", pick=True)
    t.ok("chosen, it copies the link", got["copied"] == start + "Mooring%20fee", got)
    shy = sv.cmd({"do": "open", "url": BASE + "/words", "private": True})["id"]
    sv.cmd({"do": "wait", "id": shy, "seconds": 20}); pick(shy, "Mooring fee"); got = sv.cmd({"do": "highlightlink", "id": shy})
    t.ok("a private page's words are marked as passing", "org.nspasteboard.TransientType" in got["types"], got)


def small():
    """A small window's own page, said at its own foot and not behind it."""
    behind = open_("/app"); time.sleep(2)
    little = lambda **f: sv.cmd({"do": "little", "what": f.pop("what", "look"), **f})
    little(what=BASE + "/rtl")
    for _ in range(40):
        time.sleep(0.2)
        if little(what="js", js="document.readyState == 'complete' && !!document.querySelector('strong')").get("value"): break
    got = copy("tab", little=True)
    t.ok("a small window: its own page", got["copied"].startswith(f"# المد والجزر\n{BASE}/rtl\n\n") and got["said"] == "Page copied as Markdown", got)
    t.ok("…said there", little()["said"] == "Page copied as Markdown", little())
    little(what="js", js=PICK % ("القارب", 0, "القارب", 0)); got = copy("tab", little=True)
    t.ok("…and the words picked in it", tail(got) == "القارب" and got["said"] == "Selection copied as Markdown", got)
    got = sv.cmd({"do": "highlightlink", "little": True})
    t.ok("…with a link to them", got["copied"].startswith(f"{BASE}/rtl#:~:text=%D8%A7") and little()["said"] == "Link with highlight copied", (got, little()))
    got = copy("tab", id=behind)
    t.ok("the tab behind is still its own", got["copied"].startswith("# Board\n"), got["copied"][:80])


def main():
    try:
        sv.setup(sidebar=True, **{"tabs.groups": False}); sv.launch(measure=True)
        tabs = markdown()
        picked(*tabs)
        highlight()
        small()
    except Exception as error:
        t.ok("ran to the end", False, repr(error))
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
