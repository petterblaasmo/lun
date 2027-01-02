// The window, in an app nobody sees: what is done with the keyboard while a
// page has the focus, what is carried where, and what is there after a restart.
//   node checks/window.mjs [folder for pictures]
import { until, wait, targets } from "./app.mjs";
import { app, restart, at, is, state, titles, settled, open, press, row, picture, shown, check } from "./site.mjs";

await check(async () => {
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
  await settled();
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

  // Groups.
  const group = (await app.ask("group", { tab: await tab("gamma") })).id;
  const middle = async (name) => { const r = await row(name); return r.y + r.height / 2; };
  await app.ask("carry", { tab: await tab("delta"), x: 110, y: await middle("Group 1") });
  await app.ask("carry", { tab: await tab("epsilon"), x: 110, y: (await row("gamma")).y + 3 });
  const grouped = async () => (await state()).tabs.filter((t) => t.group === group).map((t) => t.title);
  is("tabs are carried into a group, on its name and between its tabs", await grouped(), ["epsilon", "gamma", "delta"]);
  await picture("group");
  await app.ask("carry", { tab: await tab("epsilon"), x: 110, y: (await row("delta")).y + 80 });
  is("and out of it", await grouped(), ["gamma", "delta"]);
  await app.ask("fold", { group, on: true });
  is("folded, it shows none of its tabs but the one in front", [await row("gamma") === undefined, await row("Group 1") !== undefined], [true, true]);
  await app.ask("fold", { group, on: false });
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
  is("the page's upper edge and the column's top move the window, its buttons and the page don't", [await hit(600, 4), await hit(135, 24), await hit(26, 24), await hit(230, 24), await hit(600, 300)], [2, 2, 1, 1, 1]);
  await app.ask("run", { id: "view.fold" });
  is("with the column away, only the topmost edge does", [await hit(600, 8), await hit(600, 14)], [2, 1]);
  await app.ask("run", { id: "view.fold" });
  await app.ask("set", { name: "ButtonsInColumn", to: false });
  is("with Windows' own buttons, a strip above the page does", [await hit(600, 12), await hit(110, 24), await hit(30, 24)], [2, 2, 1]);
  await picture("corner");
  await app.ask("set", { name: "ButtonsInColumn", to: true });

  // A split in front, and another window with a tab of its own.
  const eta = await open("eta");
  await app.ask("split", { tab: eta, with: await tab("zeta"), edge: "Right" });
  await settled();
  const before = await state();
  await app.ask("run", { id: "file.newWindow" });
  await until("the new window", async () => (await state()).windows === 2);
  await open("theta");
  await app.ask("run", { id: "file.closeWindow" });
  await until("it closed", async () => (await state()).windows === 1);
  is("closing a window keeps its tabs", await press("T", "Control", "Shift").then(() => until("it back", async () => (await state()).windows === 2)).then(titles), ["theta"]);
  await app.ask("run", { id: "file.closeWindow" });
  await until("it closed", async () => (await state()).windows === 1);
  await restart();
  await until("a window", async () => (await state()).tabs.length > 0);
  const after = await state();
  is("after a restart: the same space and tabs", [after.space, after.spaces, after.tabs.map((t) => t.title)], [before.space, before.spaces, before.tabs.map((t) => t.title)]);
  const loaded = (...names) => until(`${names} loaded`, async () => { const all = await targets(); return names.every((n) => all.some((t) => t.type === "page" && t.url === at(n) && t.title === n)); }, 10_000).then(() => true, (error) => error.message);
  is("the page in front loads, and the one beside it", await loaded("zeta", "eta"), true);
  await picture("restarted");
  await press("Number1", "Menu");
  await app.ask("run", { id: "spaces.previous" });
  is("and the pins, folders and tabs of the other", await state().then((s) => [s.tabs.map((t) => [t.title, t.pinned]), s.folders.length]), [[["alpha", true], ["beta", true], ["epsilon", true], ["gamma", false], ["delta", false]], 1]);

  is("Ctrl+Shift+T brings back the window closed before the restart", await press("T", "Control", "Shift").then(() => until("it back", async () => (await state()).windows === 2, 8000)).then(titles), ["theta"]);
  await restart();
  await until("both windows after a quit", async () => (await state()).windows === 2, 10_000);
  is("quitting keeps every window", (await state()).windows, 2);
});
