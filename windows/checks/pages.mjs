// More tabs than there is room for, pages that close themselves, and pages
// and an engine that die.
//   node checks/pages.mjs [folder for pictures]
import { until, wait, targets, attach, port } from "./app.mjs";
import { app, at, is, state, titles, settled, open, row, picture, shown, check } from "./site.mjs";

await check(async () => {
  await open("first");
  // Full: the tab that is opened is seen.
  for (let n = 1; n <= 30; n++) await app.ask("open", { url: at(`n${n}`) });
  // The column glides there, which takes a moment.
  const seen = (name) => until(`${name} in sight`, async () => { const { top, bottom } = await app.ask("room"), r = await row(name); return r.y >= top - 1 && r.y + r.height <= bottom + 1; }, 3000).then(() => true, (error) => error.message);
  await settled();
  is("a tab opened in a full column is in sight", await seen("n30"), true);
  await picture("full");
  await app.ask("select", { tab: (await state()).tabs.find((t) => t.title === "first").id });
  await settled();
  is("and the first is, once chosen", await seen("first"), true);

  // A page that only sends you on isn't a place you have been.
  await open("forward");
  await until("where it leads", async () => (await state()).title === "arrived");
  await open("stayed");
  await wait(1200);
  const past = async (name) => { await app.ask("run", { id: "file.newTab" }); await app.ask("type", { text: name }); const { lines } = await state(); await app.ask("key", { key: "Escape" }); return lines.some((l) => l.includes(`/${name}`)); };
  for (const name of ["arrived", "stayed"]) { await app.ask("select", { tab: (await state()).tabs.find((t) => t.title === name).id }); await app.ask("run", { id: "file.closeTab" }); }
  is("a page that only sends you on isn't among those you have been to", [await past("forward"), await past("arrived"), await past("stayed")], [false, true, true]);
  await app.ask("select", { tab: (await state()).tabs.find((t) => t.title === "first").id });

  // Pages that close themselves, and pages that die.
  const page = await shown("first");
  await page.run("window.close()");
  await wait(500);
  is("a page can't close a tab you opened", (await titles()).includes("first"), true);
  await page.run("void window.open('/child')");
  const child = await shown("child");
  await until("the page it opened", async () => (await state()).title === "child");
  await child.run("setTimeout(() => window.close(), 50)");
  is("one a page opened can, and you are back at that page", await until("it closed", async () => !(await titles()).includes("child")).then(state).then((s) => s.title), "first");
  await (await shown("first")).send("Page.crash").catch(() => {});
  const alive = async (name) => until(`${name} alive`, async () => { const t = (await targets()).find((t) => t.type === "page" && t.url === at(name)); if (!t) return false; const p = await attach(t, 1500); try { return (await p.run("document.title")) === name; } finally { p.close(); } }, 15_000).then(() => true, (error) => error.message);
  is("a page whose process dies loads again", await alive("first"), true);
  const { webSocketDebuggerUrl } = await (await fetch(`http://127.0.0.1:${port}/json/version`)).json();
  attach({ webSocketDebuggerUrl }, 1500).then((engine) => engine.send("Browser.crash")).catch(() => {});
  await wait(1500);
  is("so does the one in front when the whole engine dies", await alive("first"), true);
  await app.ask("select", { tab: (await state()).tabs.find((t) => t.title === "n30").id });
  is("and the others when they are chosen", await alive("n30"), true);
});
