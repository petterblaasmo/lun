// How a check starts the hidden app and talks to it: the app over its
// named pipe, a page or an extension over the engine's own debugging port.
import { spawn, execFileSync } from "node:child_process";
import { connect } from "node:net";
import { createInterface } from "node:readline";
import { existsSync, rmSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const exe = fileURLToPath(new URL(`../${process.env.LUN_BUILD ?? "build"}/Lun/x64/Release/net10.0-windows10.0.26100.0/win-x64/Lun.exe`, import.meta.url));
// Each check that runs at the same time as another has a port, and with it an
// app and a profile, of its own.
export const port = Number(process.env.PORT ?? 9333);
export const world = join(process.env.LOCALAPPDATA, `Lun-bench-${port}`);
export const wait = (ms) => new Promise((done) => setTimeout(done, ms));

export async function until(what, ask, ms = 30_000) {
  const end = Date.now() + ms;
  let last;
  while (Date.now() < end) {
    try { if ((last = await ask())) return last; } catch (error) { last = error; }
    await wait(200);
  }
  throw new Error(`${what}: not within ${ms / 1000} s (${last})`);
}

export async function start({ fresh = true } = {}) {
  if (!existsSync(exe)) throw new Error("build it first: ./build.sh");
  if (fresh) rmSync(world, { recursive: true, force: true, maxRetries: 10, retryDelay: 500 });
  spawn(exe, ["--hidden", String(port)], { detached: true, stdio: "ignore" }).unref();
  const pipe = await until("the app", () => new Promise((done, fail) => {
    const socket = connect("\\\\.\\pipe\\lun-windows-" + port, () => done(socket));
    socket.on("error", fail);
  }));
  const waiting = [];
  createInterface({ input: pipe }).on("line", (line) => waiting.shift()?.(JSON.parse(line)));
  pipe.on("error", () => {});
  const ask = (what, more = {}) => new Promise((done, fail) => {
    waiting.push((answer) => (answer?.error ? fail(new Error(answer.error)) : done(answer)));
    pipe.write(JSON.stringify({ do: what, ...more }) + "\n");
  });
  const { process: id } = await ask("state");
  // Asked to close, and made to if it hangs, so the next run has its folder.
  const quit = async () => {
    await Promise.race([ask("quit").catch(() => {}), wait(2000)]);
    pipe.destroy();
    await until("the app gone", () => { try { process.kill(id, 0); return false; } catch { return true; } }, 6000).catch(() => process.kill(id));
    await wait(500);
  };
  return { ask, quit };
}

export const targets = async () => (await fetch(`http://127.0.0.1:${port}/json`)).json();

/** One page, frame or worker, over the DevTools protocol. */
export async function attach(target, limit = 20_000) {
  const socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((done, fail) => { socket.onopen = done; socket.onerror = fail; });
  let id = 0;
  const open = new Map(), heard = [];
  socket.onmessage = ({ data }) => {
    const message = JSON.parse(data);
    if (message.id) { open.get(message.id)?.(message); open.delete(message.id); }
    else for (const [name, act] of heard) if (name === message.method) act(message.params);
  };
  const send = (method, params = {}) => new Promise((done, fail) => {
    const mine = ++id;
    setTimeout(() => { if (open.delete(mine)) fail(new Error(`${method}: no answer in ${limit / 1000} s`)); }, limit).unref();
    open.set(mine, (m) => (m.error ? fail(new Error(`${method}: ${m.error.message}`)) : done(m.result)));
    socket.send(JSON.stringify({ id: mine, method, params }));
  });
  const run = async (expression) => {
    const { result, exceptionDetails } = await send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true, userGesture: true });
    if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
    return result.value;
  };
  return { send, run, on: (name, act) => heard.push([name, act]), close: () => socket.close() };
}

let opening = Promise.resolve();

/** Opens a page in a tab and attaches to it once it has loaded. Several can
 *  be asked for at once: they open one by one, and load together. */
export async function visit(app, url, { settle = 1500, before: first } = {}) {
  const mine = opening.then(async () => {
    const before = new Set((await targets()).map((t) => t.id));
    const { tab } = await app.ask("open", { url: "about:blank" });
    const target = await until(`a tab for ${url}`, async () => (await targets()).find((t) => t.type === "page" && !before.has(t.id)));
    return { tab, target };
  });
  opening = mine.catch(() => {});
  const { tab, target } = await mine;
  const page = await attach(target);
  await page.send("Page.enable");
  await first?.(page);
  await page.send("Page.navigate", { url });
  await until(`${url} begun`, () => page.run("location.href !== 'about:blank'")).catch(() => {});
  await until(`${url} loaded`, () => page.run("document.readyState === 'complete'"), 45_000).catch(() => {});
  await wait(settle);
  return { ...page, tab, target };
}

/** Every process under one, as [name, private memory in use, in bytes]. */
export function family(root) {
  const all = JSON.parse(execFileSync("powershell", ["-NoProfile", "-Command",
    "$m=@{}; Get-CimInstance Win32_PerfRawData_PerfProc_Process | % { $m[[int]$_.IDProcess]=$_.WorkingSetPrivate };"
    + "Get-CimInstance Win32_Process | % { [pscustomobject]@{i=$_.ProcessId;p=$_.ParentProcessId;n=$_.Name;m=$m[[int]$_.ProcessId]} } | ConvertTo-Json -Compress"],
    { maxBuffer: 1 << 26, windowsHide: true }).toString());
  const inside = new Set([root]);
  for (let grew = true; grew;) {
    grew = false;
    for (const p of all) if (inside.has(p.p) && !inside.has(p.i)) { inside.add(p.i); grew = true; }
  }
  return all.filter((p) => inside.has(p.i)).map((p) => [p.n, Number(p.m ?? 0)]);
}
