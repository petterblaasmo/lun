// Writes app/Icons.g.cs from Lucide's SVG files (ISC, lucide.dev), by the
// names the Mac app has for its own symbols, so both read the same files.
//   node scripts/icons.mjs <folder with lucide-static's icons>
import { readFileSync, writeFileSync } from "node:fs";

const names = {
  "sidebar.left": "panel-left", "chevron.left": "chevron-left", "chevron.right": "chevron-right", "chevron.down": "chevron-down",
  "arrow.clockwise": "rotate-cw", xmark: "x", magnifyingglass: "search", "exclamationmark.triangle": "triangle-alert", plus: "plus", minus: "minus",
  "speaker.wave.2.fill": "volume-2", "speaker.slash.fill": "volume-x", globe: "globe", folder: "folder", "folder.fill": "folder-open",
  "line.3.horizontal": "menu", "arrow.down": "arrow-down", checkmark: "check", "sun.max": "sun", moon: "moon", "circle.lefthalf.filled": "contrast",
  briefcase: "briefcase-business", "building.2": "building-2", desktopcomputer: "monitor", laptopcomputer: "laptop", "chevron.left.forwardslash.chevron.right": "code-xml",
  terminal: "terminal", sparkles: "sparkles", "brain.head.profile": "brain", lightbulb: "lightbulb", gamecontroller: "gamepad-2", "beach.umbrella": "umbrella",
  "cup.and.saucer": "coffee", "music.note": "music", film: "film", paintpalette: "palette", camera: "camera", house: "house", book: "book-open",
  graduationcap: "graduation-cap", cart: "shopping-cart", airplane: "plane", dumbbell: "dumbbell", leaf: "leaf", heart: "heart",
};

function path(svg) {
  const out = [];
  for (const [, tag, text] of svg.matchAll(/<(path|circle|rect|line|polyline|polygon|ellipse)\s([^>]*?)\/>/g)) {
    const a = Object.fromEntries([...text.matchAll(/([\w-]+)="([^"]*)"/g)].map(([, k, v]) => [k, v]));
    const n = (k) => Number(a[k] ?? 0);
    // Joined, a first "m" would count from where the path before it ended.
    if (tag === "path") out.push(a.d.replace(/^m\s*(-?[\d.]+)[\s,]*(-?[\d.]+)\s*(?=([-\d.])?)/, (_, x, y, more) => `M${x} ${y}${more ? "l" : ""}`));
    else if (tag === "line") out.push(`M${a.x1} ${a.y1}L${a.x2} ${a.y2}`);
    else if (tag === "polyline" || tag === "polygon") out.push("M" + a.points.trim().split(/[\s,]+/).reduce((s, v, i) => s + (i === 0 ? v : i % 2 ? " " + v : "L" + v), "") + (tag === "polygon" ? "Z" : ""));
    else if (tag === "circle" || tag === "ellipse") {
      const rx = tag === "circle" ? n("r") : n("rx"), ry = tag === "circle" ? n("r") : n("ry");
      out.push(`M${n("cx") - rx} ${n("cy")}a${rx} ${ry} 0 1 0 ${2 * rx} 0a${rx} ${ry} 0 1 0 ${-2 * rx} 0`);
    } else {
      const r = n("rx") || n("ry"), w = n("width"), h = n("height");
      out.push(r ? `M${n("x") + r} ${n("y")}h${w - 2 * r}a${r} ${r} 0 0 1 ${r} ${r}v${h - 2 * r}a${r} ${r} 0 0 1 ${-r} ${r}h${2 * r - w}a${r} ${r} 0 0 1 ${-r} ${-r}v${2 * r - h}a${r} ${r} 0 0 1 ${r} ${-r}z`
        : `M${n("x")} ${n("y")}h${w}v${h}h${-w}z`);
    }
  }
  return out.join("");
}

const lines = Object.entries(names).map(([name, file]) => `        ["${name}"] = "${path(readFileSync(`${process.argv[2]}/${file}.svg`, "utf8"))}",`);
writeFileSync(new URL("../app/Icons.g.cs", import.meta.url), `namespace Lun;

// Made by scripts/icons.mjs from Lucide (ISC, see THIRD_PARTY_NOTICES.md).
internal static partial class Icons
{
    private static readonly Dictionary<string, string> Paths = new()
    {
${lines.join("\n")}
    };
}
`);
console.log(lines.length, "icons");
