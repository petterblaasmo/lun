#!/usr/bin/env python3
"""Fewer turns for an agent, in a hidden probe: what a step changed comes
with its answer (Sources/Search/AgentChanges.swift), handles outlive the
next read, and fill_form fills a form in one call.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_turns.py`.
"""

import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-turns")
import agent_control as ac  # noqa: E402  (its Client, page server and helpers; its world name is put back below)

sv.use("agent-turns")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
SITE = "127.0.0.1"
t = sv.T()

SHOP = """
document.body.innerHTML = `
  <h1>Basket</h1>
  <button id=add>Add one</button><p id=count>0 in the basket</p>
  <button id=ask>Empty it</button>
  <a href="/done?from=link">Checkout</a>
  <form id=f><input aria-label=Name><input aria-label=Email type=email>
    <select aria-label=Country><option value=se>Sweden<option value=no>Norway</select>
    <label><input type=checkbox id=news>News</label>
    <label><input type=radio name=size value=s>Small</label><label><input type=radio name=size value=l>Large</label>
    <input aria-label=Amount type=number><input aria-label=Code maxlength=3>
    <button>Order</button></form>`;
var n = 0;
add.onclick = () => setTimeout(() => { count.textContent = ++n + ' in the basket' }, 80);
ask.onclick = () => document.body.insertAdjacentHTML('beforeend', '<div role=dialog aria-label="Empty the basket?"><button>Yes, empty it</button></div>');
f.onsubmit = e => { e.preventDefault(); f.insertAdjacentHTML('afterend', '<p role=alert>Ordered for ' + f.elements[0].value + '</p>') };
return 1
"""


def find(outline, *says):
    """The handle on the outline's line that says all of these."""
    line = next((l for l in outline.split("\n") if all(s in l for s in says) and "[" in l), "")
    return line[line.index("[") + 1:line.index("]")] if line else ""


def shop(a, page):
    a.tool("navigate", page=page, url=f"{ac.BASE}/form")
    a.tool("evaluate", page=page, js=SHOP)
    return a.tool("outline_page", page=page)[0].get("outline", "")


def main():
    clients = []
    try:
        sv.setup(agents=True)
        sv.launch()
        a = ac.Client("claude-code")
        clients.append(a)
        n = a.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{ac.BASE}/form"}})
        ac.until(lambda: ac.agents().get("state") == "asking")
        ac.agents("allow")
        opened, err = ac.said("open_tab", {}, a.answer(n))
        page = opened.get("page", "")
        t.ok("a tab opens with the page's outline", not err and "Send" in opened.get("outline", ""), opened)

        # ---- what a click changed, and its handles
        outline = shop(a, page)
        add = find(outline, "Add one")
        out, err = a.tool("click", element=add)
        t.ok("a click says what it changed", not err and '+ "1 in the basket"' in out.get("changed", ""), out)
        out, err = a.tool("click", element=find(outline, "Empty it"))
        t.ok("a dialog it opened comes first", out.get("changed", "").startswith("! [") and "Empty the basket?" in out["changed"], out)
        yes = find(out.get("changed", ""), "Yes, empty it")
        pressed, err = a.tool("click", element=yes)
        t.ok("and its button is pressed by the handle given there", not err and yes, pressed)
        t.ok("a click that changes nothing says so", pressed.get("changed") == "Nothing on the page changed", pressed)
        out, err = a.tool("click", element=add)
        t.ok("a handle from two reads before still works", not err and "2 in the basket" in out.get("changed", ""), out)
        out, err = a.tool("click", element=find(outline, "Checkout"))
        t.ok("a link answers with the page it led to", not err and "/done" in out.get("url", "") and out.get("outline"), out)
        out, err = a.tool("click", element=add)
        t.ok("a handle of the page before is refused", err and ac.code(out) in ("stale_element", "detached"), out)

        # ---- a whole form in one call
        outline = shop(a, page)
        given = [{"element": find(outline, f'"{name}"'), "value": value} for name, value in
                 (("Name", "Ada"), ("Email", "ada@example.com"), ("Country", "Norway"), ("News", True), ("Large", True), ("Amount", 3))]
        started = time.time()
        out, err = a.tool("fill_form", fields=given, submit=True)
        took = time.time() - started
        t.ok("a form is filled and submitted in one call", not err and out.get("filled") == 6 and "Ordered for Ada" in out.get("changed", ""), out)
        t.ok("quickly", took < 3, took)
        held, _ = a.tool("evaluate", page=page, js="[...f.elements].map(e => e.type == 'checkbox' || e.type == 'radio' ? e.checked : e.value)")
        t.ok("and holds what was asked", held.get("value") == ["Ada", "ada@example.com", "no", True, False, True, "3", "", ""], held)
        out, err = a.tool("fill_form", fields=[{"element": given[3]["element"], "value": False}, {"element": given[0]["element"], "value": "Grace"}])
        t.ok("filled without submitting: what changed", not err and out.get("filled") == 2 and "Grace" in out.get("changed", ""), out)
        out, err = a.tool("fill_form", fields=[given[0], {"element": find(outline, '"Order"'), "value": "x"}])
        t.ok("a button is refused before anything is touched", err and ac.code(out) == "not_editable", out)
        held, _ = a.tool("evaluate", page=page, js="f.elements[0].value")
        t.ok("nothing was", held.get("value") == "Grace", held)
        out, err = a.tool("fill_form", fields=[given[0], {"element": given[2]["element"], "value": "Atlantis"}])
        t.ok("an option it hasn't says which field", err and given[2]["element"] + ", after 1 of 2 fields" in json.dumps(out), out)
        for bad in ([], "x", [{"element": given[0]["element"]}], [{"value": "x"}]):
            out, err = a.tool("fill_form", fields=bad)
            t.ok(f"refused: fields {json.dumps(bad)[:40]}", err and ac.code(out) in ("bad_request", "bad_handle"), out)

        # ---- the test it exports has the ticks
        code = a.tool("export_test", page=page)[0].get("code", "")
        t.ok("export_test: ticks and choices are steps", "setChecked(true)" in code and "setChecked(false)" in code and "selectOption" in code, code[-900:])

        # ---- a site you chose is asked about once, whatever is filled
        opened, _ = a.tool("open_tab", url=f"{ac.BASE}/form", live=True)
        live = opened["page"]
        tab = ac.agents().get("workingOn")
        ac.agents("look", page=live)
        ac.agents("asksite", site=SITE, on=True, patience=30)
        name = find(opened.get("outline", ""), '"Name"')
        n = a.send("tools/call", {"name": "fill_form", "arguments": {"fields": [{"element": name, "value": "Ada"}], "submit": True}})
        asked = ac.until(lambda: ac.agents().get("ask", {}).get("questions"))
        t.ok("submitting asks you first", asked, ac.agents().get("ask"))
        ac.agents("lineask", id=tab, allow=False)
        out, err = ac.said("fill_form", {}, a.answer(n))
        t.ok("Don't: the agent is told no", err and ac.code(out) == "declined", out)
        n = a.send("tools/call", {"name": "fill_form", "arguments": {"fields": [{"element": name, "value": "Ada"}], "submit": True}})
        ac.until(lambda: ac.agents().get("ask", {}).get("questions"))
        ac.agents("lineask", id=tab, allow=True)
        out, err = ac.said("fill_form", {}, a.answer(n))
        t.ok("Submit: sent, with the page it led to", not err and "/done" in out.get("url", "") and out.get("outline"), out)
    finally:
        for client in clients:
            client.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
