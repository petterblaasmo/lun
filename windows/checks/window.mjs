// The window, in an app nobody sees: what is done with the keyboard while a
// page has the focus, what is carried where, and what is there after a restart.
// Pages are made here, so nothing depends on the network.
//   node checks/window.mjs [folder for pictures]
import { createServer } from "node:http";
import { start, until, wait, targets, attach } from "./app.mjs";

const pictures = process.argv[2];
const icon = '<link rel="icon" href="data:image/svg+xml,<svg xmlns=\'http://www.w3.org/2000/svg\' viewBox=\'0 0 8 8\'><rect width=\'8\' height=\'8\' fill=\'%23COLOUR\'/></svg>">';
const server = createServer((ask, answer) => {
  const name = ask.url.slice(1) || "start";
  answer.setHeader("Content-Type", "text/html");
  answer.end(`<title>${name}</title>${icon.replace("COLOUR", name.length % 2 ? "c33" : "36c")}<h1>${name}</h1><a id="link" href="/linked" target="_blank">a link</a><input>`);
});
await new Promise((done) => server.listen(0, "127.0.0.1", done));
const at = (name) => `http://127.0.0.1:${server.address().port}/${name}`;

let failed = 0;
const is = (what, got, want) => {
  const ok = JSON.stringify(got) === JSON.stringify(want);
  if (!ok) failed++;
  console.log(`${ok ? "ok  " : "FAIL"} ${what}${ok ? "" : `: ${JSON.stringify(got)}, not ${JSON.stringify(want)}`}`);
};

let app = await start();
const state = () => app.ask("state");
const titles = async () => (await state()).tabs.map((t) => t.title);
const settled = () => until("the pages", async () => (await state()).tabs.every((t) => t.blank || !t.awake || (!t.loading && !t.title.includes("127"))));
const open = async (name) => { const { tab } = await app.ask("open", { url: at(name) }); await settled(); return tab; };
const press = async (key, ...held) => { await app.ask("chord", { key, held }); await wait(150); return state(); };
const row = async (name) => (await app.ask("where")).find((w) => w.name === name);
const picture = async (name) => { if (pictures) { await wait(400); await app.ask("picture", { path: `${pictures}/${name}.png` }); } };
const shown = async (name) => attach(await until(name, async () => (await targets()).find((t) => t.type === "page" && t.url === at(name))));

try {
  is("an empty tab with the keys in its field", [(await state()).title, (await state()).focus], ["New Tab", "TextBox"]);
  await app.ask("type", { text: at("alpha") });
  await app.ask("key", { key: "Enter" });
  await settled();
  is("return goes there", await titles(), ["alpha"]);
  await until("the page to have the keys", async () => (await state()).focus === "WebView2");

  // With the keys in the page.
  const page = await shown("alpha");
  await page.run("window.mark = 1");
  is("Ctrl+T over a page opens the card, and no tab", await press("T", "Control").then((s) => [s.field, s.tabs.length]), ["Launch", 1]);
  await picture("launch");
  is("Escape puts it away", await app.ask("key", { key: "Escape" }).then(state).then((s) => s.field), null);
  const beta = await open("beta"), gamma = await open("gamma");
  await wait(300);
  is("Ctrl+1", (await press("Number1", "Control")).title, "alpha");
  await wait(200);
  is("Ctrl+9 is the last", (await press("Number9", "Control")).title, "gamma");
  await wait(200);
  is("Ctrl+Shift+PgUp is nobody's", (await press("PageUp", "Control", "Shift")).title, "gamma");
  is("Ctrl+PgUp", (await press("PageUp", "Control")).title, "beta");
  await wait(200);
  is("Ctrl+S hides the column", (await press("S", "Control")).folded, true);
  await picture("folded");
  is("and brings it back", (await press("S", "Control")).folded, false);
  is("Ctrl+L edits the address", await press("L", "Control").then((s) => [s.field, s.typed]), ["Line", at("beta")]);
  await app.ask("type", { text: "alp" });
  is("the address is finished from the past", (await state()).lines[0]?.includes("alpha"), true);
  await app.ask("key", { key: "Escape" });
  await wait(300);
  await app.ask("hold", { on: true });
  await press("Tab", "Control");
  await picture("switcher");
  await app.ask("hold", { on: false });
  await until("the tab before", async () => (await state()).title === "gamma");
  is("Ctrl+Tab goes to the tab before", (await state()).title, "gamma");
  await wait(300);
  is("Ctrl+W closes", await press("W", "Control").then((s) => s.tabs.length), 2);
  await wait(300);
  is("Ctrl+Shift+T brings it back", (await press("T", "Control", "Shift")).tabs.map((t) => t.title), ["alpha", "beta", "gamma"]);
  await app.ask("select", { tab: (await state()).tabs[0].id });
  is("a page is not loaded again for being looked at", await page.run("window.mark"), 1);

  // Links.
  await settled();
  const click = (modifiers) => page.run("(() => { const b = link.getBoundingClientRect(); return [b.x + 5, b.y + 5]; })()").then(async ([x, y]) => {
    for (const type of ["mousePressed", "mouseReleased"]) await page.send("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: 1, modifiers });
  });
  await click(2);
  await until("the link", async () => (await state()).tabs.length === 4);
  is("Ctrl and a click open it behind", (await state()).title, "alpha");
  await click(0);
  await until("the link", async () => (await state()).tabs.length === 5);
  await until("its page", async () => (await state()).title === "linked");
  is("a click opens it in front, after the page it was on", (await titles()).slice(0, 3), ["alpha", "linked", "linked"]);
  for (const tab of (await state()).tabs.filter((t) => t.title === "linked")) { await app.ask("select", { tab: tab.id }); await app.ask("run", { id: "file.closeTab" }); }

  // Carried.
  const tab = async (name) => (await state()).tabs.find((t) => t.title === name).id;
  await app.ask("carry", { tab: await tab("gamma"), x: 100, y: (await row("alpha")).y + 3 });
  is("a tab is carried to the top", await titles(), ["gamma", "alpha", "beta"]);
  await app.ask("pin", { tab: await tab("alpha") });
  await wait(300);
  await app.ask("carry", { tab: await tab("beta"), x: 110, y: (await row("alpha")).y + 10 });
  is("a tab is pinned by being carried to the squares", (await state()).tabs.filter((t) => t.pinned).map((t) => t.title).sort(), ["alpha", "beta"]);
  await open("delta"); await open("epsilon");
  await app.ask("carry", { tab: await tab("delta"), x: 1100, y: 400 });
  await wait(500);
  is("a tab let go on the page's right half makes a split", (await state()).splits.map((s) => s.vertical), [false]);
  await picture("split");
  is("Ctrl+Alt+N takes it apart", (await press("N", "Control", "Menu")).splits.length, 0);
  await app.ask("set", { name: "ListsPins", to: true });
  const folder = await app.ask("folder", { tab: await tab("epsilon") });
  is("a folder is made around a tab", (await state()).folders.map((f) => f.id), [folder.id]);
  await picture("folder");

  // Spaces.
  await app.ask("space", { name: "Work", preset: "Lagoon" });
  is("a new space is empty", [(await state()).space, await titles()], ["Work", ["New Tab"]]);
  await open("zeta");
  await wait(300);
  is("Alt+1 is the first space", (await press("Number1", "Menu")).space, "Personal");
  await wait(400);
  is("Alt+2 the second, with its tabs", await press("Number2", "Menu").then((s) => [s.space, s.tabs.map((t) => t.title)]), ["Work", ["zeta"]]);
  await app.ask("level", { to: 0.75 });
  await picture("space");

  // What the window is dragged by, and what it isn't.
  const hit = async (x, y) => (await app.ask("hit", { x, y })).part;
  is("the strip and the column's top move the window, its buttons and the page don't", [await hit(600, 12), await hit(110, 24), await hit(30, 24), await hit(240, 24), await hit(600, 300)], [2, 2, 1, 1, 1]);

  const before = await state();
  await app.quit();
  app = await start({ fresh: false });
  await until("a window", async () => (await state()).tabs.length > 0);
  const after = await state();
  is("after a restart: the same space and tabs", [after.space, after.spaces, after.tabs.map((t) => t.title)], [before.space, before.spaces, before.tabs.map((t) => t.title)]);
  await press("Number1", "Menu");
  await app.ask("run", { id: "spaces.previous" });
  is("and the pins, folders and tabs of the other", await state().then((s) => [s.tabs.map((t) => [t.title, t.pinned]), s.folders.length]), [[["alpha", true], ["beta", true], ["epsilon", true], ["gamma", false], ["delta", false]], 1]);
} catch (error) { failed++; console.log("FAIL", error); }
await app.quit();
server.close();
console.log(failed ? `${failed} failed` : "all ok");
process.exit(failed ? 1 : 0);
