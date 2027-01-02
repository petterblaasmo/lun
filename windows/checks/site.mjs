// What the checks of the window share: a site of their own, so nothing
// depends on the network, and a hidden app to ask.
import { createServer } from "node:http";
import { start, until, wait, targets, attach } from "./app.mjs";

const pictures = process.argv[2];
const icon = '<link rel="icon" href="data:image/svg+xml,<svg xmlns=\'http://www.w3.org/2000/svg\' viewBox=\'0 0 8 8\'><rect width=\'8\' height=\'8\' fill=\'%23COLOUR\'/></svg>">';
const server = createServer((ask, answer) => {
  const name = ask.url.slice(1) || "start";
  answer.setHeader("Content-Type", "text/html");
  answer.end(`${name === "forward" ? '<meta http-equiv="refresh" content="0;url=/arrived">' : ""}<title>${name}</title>${icon.replace("COLOUR", name.length % 2 ? "c33" : "36c")}<h1>${name}</h1><a id="link" href="/linked" target="_blank">a link</a><input>`);
});
await new Promise((done) => server.listen(0, "127.0.0.1", done));
export const at = (name) => `http://127.0.0.1:${server.address().port}/${name}`;

let failed = 0;
export const is = (what, got, want) => {
  const ok = JSON.stringify(got) === JSON.stringify(want);
  if (!ok) failed++;
  console.log(`${ok ? "ok  " : "FAIL"} ${what}${ok ? "" : `: ${JSON.stringify(got)}, not ${JSON.stringify(want)}`}`);
};

export let app = await start();
export const restart = async () => { await app.quit(); app = await start({ fresh: false }); };
export const state = () => app.ask("state");
export const titles = async () => (await state()).tabs.map((t) => t.title);
export const settled = () => until("the pages", async () => (await state()).tabs.every((t) => t.blank || !t.awake || (!t.loading && !t.title.includes("127"))));
export const open = async (name) => { const { tab } = await app.ask("open", { url: at(name) }); await settled(); return tab; };
export const press = async (key, ...held) => { await app.ask("chord", { key, held }); await wait(150); return state(); };
export const row = async (name) => (await app.ask("where")).find((w) => w.name === name);
export const picture = async (name) => { if (pictures) { await wait(400); await app.ask("picture", { path: `${pictures}/${name}.png` }); } };
export const shown = async (name) => attach(await until(name, async () => (await targets()).find((t) => t.type === "page" && t.url === at(name))));

/** Runs a check's steps, and says how it went. */
export async function check(steps) {
  try { await steps(); } catch (error) { failed++; console.log("FAIL", error); }
  await app.quit();
  server.close();
  console.log(failed ? `${failed} failed` : "all ok");
  process.exit(failed ? 1 : 0);
}
