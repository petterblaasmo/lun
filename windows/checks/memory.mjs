// Memory in use with 30 real pages open: the test app, and a plain
// Chromium with the same pages, which is Playwright's, without a window. It is
// the private working set of every process, which is what Task Manager shows.
import { spawn } from "node:child_process";
import { globSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { family, start, until, wait } from "./app.mjs";

const sites = `en.wikipedia.org/wiki/Norway en.wikipedia.org/wiki/WebKit github.com/WebKit/WebKit github.com/MicrosoftEdge/WebView2Feedback
developer.mozilla.org/en-US/docs/Web/CSS developer.mozilla.org/en-US/docs/Web/API www.vg.no www.nrk.no www.dagbladet.no www.aftenposten.no
www.theguardian.com/international www.bbc.com/news www.reuters.com news.ycombinator.com stackoverflow.com/questions www.reddit.com
www.youtube.com www.figma.com www.notion.com linear.app vercel.com stripe.com www.apple.com www.microsoft.com
www.finn.no www.yr.no www.imdb.com archive.org www.rijksmuseum.nl lunbrowser.com`.split(/\s+/).map((s) => "https://" + s);
const settle = 25_000;
const sum = (root) => { const all = family(root); return { mb: Math.round(all.reduce((n, p) => n + p[1], 0) / 1e6), processes: all.length }; };
const say = (what, { mb, processes }) => console.log(`${what}: ${mb} MB in ${processes} processes`);

async function chromium() {
  const world = mkdtempSync(join(tmpdir(), "lun-chromium-"));
  const child = spawn(globSync(join(process.env.LOCALAPPDATA, "ms-playwright/chromium-*/chrome-win64/chrome.exe")).sort().at(-1),
    ["--headless=new", "--remote-debugging-port=9335", `--user-data-dir=${world}`, "--no-first-run", "--window-size=1280,820", "about:blank"], { stdio: "ignore" });
  try {
    const { Browser } = await until("Chromium", async () => (await fetch("http://127.0.0.1:9335/json/version")).json());
    await wait(3000);
    say(`${Browser}, one empty tab`, sum(child.pid));
    for (const url of sites) await fetch(`http://127.0.0.1:9335/json/new?${url}`, { method: "PUT" });
    await wait(settle);
    say(`${Browser}, 30 pages`, sum(child.pid));
  } finally { child.kill(); await wait(2000); rmSync(world, { recursive: true, force: true, maxRetries: 10, retryDelay: 500 }); }
}

async function lun(blocking) {
  const app = await start();
  try {
    const { process: root } = await until("the blocker", async () => { const a = await app.ask("about"); return a.lists && a; });
    await wait(3000);
    await app.ask("blocker", { on: blocking });
    const name = `Lun test, blocker ${blocking ? "on" : "off"}`;
    say(`${name}, one empty tab`, sum(root));
    const tabs = [];
    for (const url of sites) tabs.push((await app.ask("open", { url, behind: true })).tab);
    await wait(settle);
    say(`${name}, 30 pages`, sum(root));
    let asleep = 0;
    for (const tab of tabs) if ((await app.ask("sleep", { tab }).catch(() => ({}))).ok) asleep++;
    await wait(4000);
    say(`${name}, ${asleep} of them suspended`, sum(root));
  } finally { await app.quit(); }
}

// "chromium", "on" or "off". Not several at once on a PC short of memory: what
// is pushed out to disk isn't counted.
for (const what of process.argv.slice(2)) await (what === "chromium" ? chromium() : lun(what === "on"));
