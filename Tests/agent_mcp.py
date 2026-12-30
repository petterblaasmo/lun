#!/usr/bin/env python3
"""lun mcp's protocol versions (Sources/LunAgent/Server.swift): MCP 2026-07-28,
with no handshake and each request's version, capabilities and client in
its _meta, beside the initialize handshake of 2024-11-05 to 2025-11-25.

    /usr/bin/python3 Tests/agent_mcp.py
"""

import json
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("agent-mcp")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
from agent_control import agents, until  # noqa: E402

HELPER = str(Path(sv.APP) / "Contents" / "Helpers" / "lun")
t = sv.T()


class Raw:
    def __init__(self):
        self.p = subprocess.Popen([HELPER, "mcp", "--world", sv.W], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, text=True, start_new_session=True)
        self.n = 0

    def tell(self, method, params):
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", "method": method, "params": params}) + "\n")
        self.p.stdin.flush()

    def put(self, method, params=None):
        self.n += 1
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.n, "method": method, "params": params or {}}) + "\n")
        self.p.stdin.flush()
        return self.n

    def ask(self, method, params=None):
        self.put(method, params)
        return json.loads(self.p.stdout.readline())

    def close(self):
        try:
            self.p.stdin.close()
            self.p.wait(5)
        except Exception:
            self.p.kill()


def meta(version="2026-07-28", client=None, capabilities=True):
    out = {"io.modelcontextprotocol/protocolVersion": version}
    if capabilities:
        out["io.modelcontextprotocol/clientCapabilities"] = {}
    if client:
        out["io.modelcontextprotocol/clientInfo"] = {"name": client, "version": "1.0"}
    return {"_meta": out}


def main():
    new = old = None
    try:
        sv.setup(agents=True)
        sv.launch()
        new = Raw()
        found = new.ask("server/discover", meta())
        result = found.get("result", {})
        t.ok("server/discover: complete, its versions and instructions", result.get("resultType") == "complete"
             and result.get("supportedVersions", [])[:2] == ["2026-07-28", "2025-11-25"] and "Lun" in result.get("instructions", "")
             and result.get("_meta", {}).get("io.modelcontextprotocol/serverInfo", {}).get("name") == "lun", found)
        t.ok("cacheable, as the spec asks", isinstance(result.get("ttlMs"), int) and result.get("cacheScope") == "public", result)
        bare = new.ask("tools/list")
        t.ok("no handshake and no _meta: invalid params", bare.get("error", {}).get("code") == -32602, bare)
        half = new.ask("tools/list", meta(capabilities=False))
        t.ok("a version without the client's capabilities: invalid params", half.get("error", {}).get("code") == -32602, half)
        odd = new.ask("tools/list", meta("1900-01-01"))
        t.ok("a version Lun doesn't speak: -32022, with the ones it does", odd.get("error", {}).get("code") == -32022
             and "2026-07-28" in odd["error"].get("data", {}).get("supported", [])
             and odd["error"]["data"].get("requested") == "1900-01-01", odd)
        listed = new.ask("tools/list", meta())
        names = [tool["name"] for tool in listed.get("result", {}).get("tools", [])]
        t.ok("tools/list: every tool, complete and cacheable", "open_tab" in names and "get_selection" in names
             and listed["result"].get("resultType") == "complete" and "ttlMs" in listed["result"], names[:5])
        gone = new.ask("ping", meta())
        t.ok("ping is gone in 2026-07-28", gone.get("error", {}).get("code") == -32601, gone)
        threading.Thread(target=lambda: (until(lambda: agents().get("state") == "asking", 20), agents("allow")), daemon=True).start()
        called = new.ask("tools/call", {"name": "list_tabs", "arguments": {}, **meta(client="codex")})
        result = called.get("result", {})
        t.ok("tools/call: complete, its content as before", result.get("resultType") == "complete"
             and result.get("content", [{}])[0].get("type") == "text" and not result.get("isError"), called)
        t.ok("Lun's question named the client from _meta", agents().get("client") == "Codex", agents().get("client"))
        new.close()

        old = Raw()
        hello = old.ask("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "claude-code"}})
        t.ok("initialize: the handshake, as before", hello.get("result", {}).get("protocolVersion") == "2025-06-18"
             and hello["result"].get("serverInfo", {}).get("name") == "lun", hello)
        t.ok("then ping and tools/list without _meta", "result" in old.ask("ping")
             and "open_tab" in [x["name"] for x in old.ask("tools/list").get("result", {}).get("tools", [])])
        newest = Raw()
        asked = newest.ask("initialize", {"protocolVersion": "2026-07-28", "capabilities": {}, "clientInfo": {"name": "x"}})
        t.ok("initialize asking for 2026-07-28 gets the newest handshake version",
             asked.get("result", {}).get("protocolVersion") == "2025-11-25", asked)
        newest.close()

        # What a client needs to know of a tool before it calls it.
        tools = {x["name"]: x for x in old.ask("tools/list")["result"]["tools"]}
        t.ok("each tool has a title and says whether it only looks", all(x.get("title") and "readOnlyHint" in x.get("annotations", {})
             for x in tools.values()) and tools["outline_page"]["annotations"] == {"readOnlyHint": True}
             and tools["click"]["annotations"] == {"readOnlyHint": False, "destructiveHint": True}
             and tools["open_tab"]["annotations"]["destructiveHint"] is False, tools["click"].get("annotations"))

        # Called off: no answer, and the next call comes straight on.
        threading.Thread(target=lambda: (until(lambda: agents().get("state") == "asking", 20), agents("allow")), daemon=True).start()
        opened = json.loads(old.ask("tools/call", {"name": "open_tab", "arguments": {"url": "http://127.0.0.1:9/"}})["result"]["content"][0]["text"])
        page = opened.get("page", "p1")
        for what, name, arguments in (("a wait", "wait_for", {"page": page, "text": "never", "timeout": 25}),
                                      ("get_selection's wait", "get_selection", {"wait": 25})):
            waiting = old.put("tools/call", {"name": name, "arguments": arguments})
            queued = old.put("tools/call", {"name": "list_tabs", "arguments": {}})
            time.sleep(0.5)
            began = time.time()
            old.tell("notifications/cancelled", {"requestId": queued})
            old.tell("notifications/cancelled", {"requestId": waiting, "reason": "the person pressed Esc"})
            after = old.ask("tools/call", {"name": "list_tabs", "arguments": {}})
            t.ok(f"{what} is called off, and one behind it: neither answered, the next at once",
                 after.get("id") == old.n and "tabs" in after["result"]["content"][0]["text"] and time.time() - began < 2, (time.time() - began, after))
    finally:
        for c in (new, old):
            if c:
                c.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
