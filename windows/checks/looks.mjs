// Pictures of Lun with the same made-up tabs as the Mac's own pictures, to be
// laid beside them:   node checks/looks.mjs <folder>
// The pages are real ones, so this needs the network. It is no check: a
// person looks at what it makes.
import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import { start, until, wait, world } from "./app.mjs";

const folder = process.argv[2];
mkdirSync(folder, { recursive: true });
rmSync(world, { recursive: true, force: true });
mkdirSync(world, { recursive: true });
const write = (name, value) => writeFileSync(join(world, name), JSON.stringify(value));
const id = () => randomUUID().toUpperCase();
const [home, work, reading, docs, engines, group] = ["00000000-0000-0000-0000-000000000001", id(), id(), id(), id(), id()];
const wiki = (page) => `https://en.wikipedia.org/wiki/${page}`;

const pins = [
  ["W", "https://www.wikipedia.org/", "Wikipedia"], ["G", "https://github.com/", "GitHub"], ["H", "https://news.ycombinator.com/", "Hacker News"], ["M", "https://developer.mozilla.org/en-US/", "MDN Web Docs"],
  ["S", "https://www.swift.org/documentation/", "Swift Documentation | Documentation", docs], ["B", "https://webkit.org/blog/", "Blog | WebKit", docs], ["W", wiki("WebKit"), "WebKit - Wikipedia", engines],
].map(([letter, url, title, folder]) => ({ id: id(), letter, home: url, title, ...(folder ? { listed: true, folder } : {}) }));
write("spaces.json", [{ id: home, name: "Personal", colour: 0 }, { id: work, name: "Work", colour: 0, icon: "briefcase", gradient: { colours: ["#CE7CC8", "#AC89E8"], angle: 135, grain: true }, grain: 0.3, sharesSignIns: true },
  { id: reading, name: "Reading", colour: 2, icon: "book", sharesSignIns: true }]);
write("pins.json", { [home]: pins });
write("pin-folders.json", { [home]: [{ id: docs, name: "Docs", collapsed: false }, { id: engines, name: "Engines", collapsed: false }] });
write("settings.json", { spaces: "true", "pins.list": "true", sideWidth: "291", look: "dark", "newtab.recent": "true" });
const tab = (url, title, more = {}) => ({ url, title, muted: false, ...more });
write("windows.json", [{ id: id(), space: home, folded: false }]);
write("session.json", {
  tabs: [...pins.map((p) => tab(p.home, p.title, { pin: p.letter, pinID: p.id, home: p.home, listed: p.listed })),
    tab(wiki("Aurora"), "Aurora - Wikipedia", { groupID: group }), tab(wiki("Fjord"), "Fjord - Wikipedia", { groupID: group }),
    tab("https://webkit.org/", "WebKit"), tab(wiki("Norway"), "Norway - Wikipedia"), tab(wiki("Moon"), "Moon - Wikipedia")],
  active: pins.length + 4, groups: [{ id: group, name: "Northern lights", collapsed: false, colour: 4 }],
  splits: [{ tabs: [pins.length + 2, pins.length + 3], axis: "horizontal", sizes: [0.5, 0.5] }],
});
write(`session-${work}.json`, { tabs: [tab("https://webkit.org/", "WebKit")], active: 0, splits: [] });

const app = await start({ fresh: false });
const state = () => app.ask("state");
const settled = () => until("the page", async () => (await state()).tabs.every((t) => !t.awake || t.blank || !t.loading), 20_000).catch(() => {});
const picture = async (name) => { await wait(500); await app.ask("picture", { path: join(folder, `${name}.png`) }); };
try {
  await app.ask("size", { width: 1194, height: 787 });
  // Each page once, so every tab has its icon.
  const tabs = (await state()).tabs;
  for (const t of tabs) { await app.ask("select", { tab: t.id }); await settled(); await until("its icon", async () => (await state()).tabs.find((n) => n.id === t.id).icon, 4000).catch(() => {}); }
  for (const look of ["dark", "light"]) {
    await app.ask("set", { name: "Look", to: look });
    await settled();
    await picture(`sidebar-${look}`);
    await app.ask("run", { id: "view.fold" });
    await picture(`folded-${look}`);
    await app.ask("peek", { on: true });
    await picture(`peek-${look}`);
    await app.ask("peek", { on: false });
    await app.ask("run", { id: "view.fold" });
    await app.ask("run", { id: "file.newTab" });
    await picture(`newtab-${look}`);
    await app.ask("key", { key: "Escape" });
    await app.ask("run", { id: "file.openAddress" });
    await picture(`address-${look}`);
    await app.ask("key", { key: "Escape" });
    await app.ask("run", { id: "spaces.2" });
    await settled();
    await picture(`work-${look}`);
    await app.ask("run", { id: "spaces.1" });
  }
} finally { await app.quit(); }
