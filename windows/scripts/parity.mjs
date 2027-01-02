// Writes PARITY.md: every menu command and setting the Mac app has, and
// whether Windows has it. Both are read from the code, so the list can't say
// more than is there.
//   node scripts/parity.mjs          writes it
//   node scripts/parity.mjs --check  fails if it is out of date
import { readFileSync, writeFileSync } from "node:fs";

const at = (path) => new URL(path, import.meta.url);
const read = (path) => readFileSync(at(path), "utf8").replaceAll("\r\n", "\n");
const file = at("../PARITY.md");

// Nothing on Windows to build these on.
const never = {
  handoff: "Apple's own", "apple.passwords": "Apple's own", "note.translate": "uses Apple's translation",
};
const appleOnly = /^(apple|handoff|touchbar)/;

const commands = [...read("../../Sources/Search/Shortcuts.swift").matchAll(/Command\("([\w.]+)", "([^"]+)", \.(\w+), (nil|KeyCombo\([^)]*\))/g)].map(([, id, title, section]) => ({ id, title, section }));
commands.push({ id: "tabs.recent", title: "Switch to Recent Tab", section: "tabs" }, { id: "spaces.1", title: "Space 1 to 9", section: "spaces" });
const here = new Map([...read("../app/Commands.cs").matchAll(/new\("([\w.]+)", "[^"]+", "[^"]*", (.+?), /g)].map(([, id]) => [id, true]));
here.set("spaces.1", true);
// The engine's own, by the keys it has for them.
for (const id of ["edit.find", "view.zoomIn", "view.zoomOut", "view.actualSize", "file.print"]) here.set(id, "the engine's own for now");

const index = read("../../Sources/Search/SettingsIndex.swift");
const groups = Object.fromEntries([...index.matchAll(/\.init\(id: "([\w.]+)", page: \.(\w+), title: "([^"]+)"/g)].map(([, id, page, title]) => [id, { page, title }]));
const settings = [...index.matchAll(/\.init\(id: "([\w.]+)", group: "([\w.]+)", icon: "[^"]*",\s*title: "([^"]+)"([\s\S]*?)(?=\n        \.init\(|\n    \])/g)]
  .map(([, id, group, title, rest]) => ({ id, group, title, keys: [...(rest.match(/keys: \[([^\]]*)\]/)?.[1] ?? "").matchAll(/"([^"]+)"/g)].map(([, k]) => k) }));
// A setting counts once there is a place to change it, not only code that obeys it.
const names = Object.fromEntries([...read("../core/Prefs.cs").matchAll(/public \w+ (\w+) \{ get => .*?(?:Get|Is)\("([\w.]+)"/g)].map(([, name, key]) => [key, name]));
const changing = ["../app/Menus.cs", "../app/Commands.cs", "../app/MainWindow.cs", "../core/World.cs"].map(read).join("\n");
const obeyed = (s) => s.keys.length > 0 && s.keys.every((k) => names[k]);
const done = (s) => obeyed(s) && s.keys.every((k) => new RegExp(`Prefs\\.${names[k]} = `).test(changing));

const mark = (yes, id, note) => (yes ? (note ? `yes, ${note}` : "yes") : never[id] !== undefined || appleOnly.test(id) ? `not possible${never[id] ? `: ${never[id]}` : ""}` : "not yet");
const count = (rows) => `${rows.filter((r) => r.startsWith("yes")).length} of ${rows.filter((r) => !r.startsWith("not possible")).length}`;

const commandRows = commands.map((c) => mark(here.has(c.id), c.id, here.get(c.id) === true ? "" : here.get(c.id)));
const settingRows = settings.map((s) => (obeyed(s) && !done(s) ? "not yet: always as the Mac has it at first" : mark(done(s), s.id)));

const text = `# What Windows has of Lun

Made by \`node scripts/parity.mjs\` from the Mac app's commands and settings. Run it after adding either.

| | On Windows |
|---|---|
| Menu commands | ${count(commandRows)} |
| Settings | ${count(settingRows)} |

## Different on purpose

- The window's three buttons are in the column, where and as the Mac has them. The green one maximises, as on Windows, and isn't full screen. A choice in the menu puts Windows' own buttons back in the right corner, in a strip of 32 above the page.
- One menu button for the Mac's menu bar.
- Ctrl for ⌘, Alt for ⌃ with a number. Back and forward are Alt and an arrow, as in every browser on Windows; next and previous tab are Ctrl+PgDn and Ctrl+PgUp. The Mac's keys for them work too, where the keyboard has brackets.
- Segoe UI for San Francisco, Lucide for SF Symbols.
- Chromium's developer tools for WebKit's.

## The window: what isn't there yet

- Pins shared by every space, Favorites, and a split kept as a pin.
- Undo for moves. Tabs picked several at once.
- Tab groups across the top, a copy of a group, and the Archive.
- "A copy" of the sign-ins for a new space. Glass in a space's colour.
- Windows a page opens with a size of their own open as tabs.
- A swipe between spaces. The Library button. A settings page: what has a setting is in the menu.

## Menu commands

| Command | Menu | Windows |
|---|---|---|
${commands.map((c, i) => `| ${c.title} | ${c.section} | ${commandRows[i]} |`).join("\n")}

## Settings

| Setting | Where | Windows |
|---|---|---|
${settings.map((s, i) => `| ${s.title} | ${groups[s.group]?.title ?? s.group} | ${settingRows[i]} |`).join("\n")}
`;

if (process.argv[2] === "--check") {
  const same = readFileSync(file, "utf8").replaceAll("\r\n", "\n") === text;
  console.log(same ? "PARITY.md is up to date" : "PARITY.md is out of date: node scripts/parity.mjs");
  process.exit(same ? 0 : 1);
}
writeFileSync(file, text);
console.log(`commands ${count(commandRows)}, settings ${count(settingRows)}`);
