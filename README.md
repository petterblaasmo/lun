<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/wordmark-dark.svg">
    <img src="docs/images/wordmark-light.svg" alt="lun" width="120">
  </picture>
</p>

<p align="center">
  <strong>A small, fast, quiet browser for the Mac.</strong><br>
  <em>Lun</em> is Norwegian for warm and sheltered.
</p>

<p align="center">
  <a href="https://github.com/petterblaasmo/lun/releases/latest/download/Lun.dmg"><strong>Download for Mac</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/petterblaasmo/lun/releases/latest/download/Lun-Intel.dmg">For Intel Macs</a>
  &nbsp;·&nbsp;
  <a href="https://lunbrowser.com">lunbrowser.com</a>
  &nbsp;·&nbsp;
  <a href="#building-it">Build it yourself</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/petterblaasmo/lun/issues/new/choose">Say what you find</a>
</p>

<p align="center"><sub>Apple silicon and Intel · macOS 14 or later · version 0.7.5 · MIT</sub></p>

<p align="center">
  <img src="docs/images/tour.webp" alt="Lun's window at work: a new tab opened by typing in its one card, two pages side by side in Split View, the tabs hidden with ⌘S, and a second space with tabs of its own" width="100%">
</p>

<p align="center"><sub>The window from <a href="https://lunbrowser.com">lunbrowser.com</a>, where you can use it yourself.</sub></p>

## A quieter way to browse

On screen there are the tabs and the page, and nothing else. Lun runs on WebKit, the engine already in every Mac, so it stays small (a 12 MB download) and opens fast. There is no account to make and no telemetry.

<table>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/newtab-dark.png">
        <img src="docs/images/newtab-light.png" alt="A new tab: one card with the address field and recent places">
      </picture>
      <p><strong>A new tab is one card.</strong><br>Type an address or a search, or pick up where you were. Nothing else asks for your attention.</p>
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/split-dark.png">
        <img src="docs/images/split-light.png" alt="Two pages side by side in one tab">
      </picture>
      <p><strong>Two pages, side by side.</strong><br>Split View keeps an article beside the timetable it talks about. ⌥-click a tab, or drag one onto the page.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/space-dark.png">
        <img src="docs/images/space-light.png" alt="A space with its own colour and its own tabs">
      </picture>
      <p><strong>Spaces keep things apart.</strong><br>Work in one, the trip in another, each with its own tabs, pins and colour. Swipe between them.</p>
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-dark.png">
        <img src="docs/images/settings-light.png" alt="Settings, open on Tabs &amp; Spaces, with every row on the page in view">
      </picture>
      <p><strong>Settings you can read in a minute.</strong><br>Eight pages, and each one shows all it has at once. Every row says in one line what it does, and the search field finds any of them.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/top-dark.png">
        <img src="docs/images/top-light.png" alt="The same window with the tabs across the top">
      </picture>
      <p><strong>Tabs where you want them.</strong><br>Down the left, down the right, across the top, or as a narrow strip of icons. ⌘S hides them.</p>
    </td>
    <td width="50%" valign="top">
      <p><strong>And the rest</strong></p>
      <ul>
        <li>Pinned sites and pinned rows, in folders if you like</li>
        <li>A built-in ad and tracker blocker</li>
        <li>Reading mode, and a video that floats when you leave its tab</li>
        <li>Peek at a link without leaving the page</li>
        <li>Passwords in the macOS keychain, behind Touch ID</li>
        <li>Chrome extensions, on WebKit's own extension engine (macOS 15.4 or later)</li>
        <li>Bring your tabs, bookmarks, history and passwords over from Arc, Chrome, Firefox and others</li>
        <li>Tabs you leave alone go to sleep, and can close themselves</li>
        <li>Light and dark, following the Mac</li>
      </ul>
    </td>
  </tr>
</table>

## Download

| Your Mac | Download |
|---|---|
| Apple silicon (M1 or later) | [`Lun.dmg`](https://github.com/petterblaasmo/lun/releases/latest/download/Lun.dmg) |
| Intel | [`Lun-Intel.dmg`](https://github.com/petterblaasmo/lun/releases/latest/download/Lun-Intel.dmg) |

Both are in the [newest release](https://github.com/petterblaasmo/lun/releases/latest); About This Mac, in the Apple menu, says which Mac yours is. Open the disk image and drag Lun to Applications. It is signed and notarised, and keeps itself up to date from there, with the build for your Mac.

The Intel build comes with each minor version (0.7, 0.8), and in between when someone needs one, so it can be a few versions behind. So far it has only been run on an Apple silicon Mac, translated by Rosetta. If you have an Intel Mac, [say so](https://github.com/petterblaasmo/lun/issues/new/choose).

Or with [Homebrew](https://github.com/petterblaasmo/homebrew-tap), which picks the build for your Mac:

```sh
brew install petterblaasmo/tap/lun
```

**Used Arc?** It closed on 22 December 2026, but its files are still on your Mac, and Lun reads them there without Arc having to open. The first launch offers Arc's spaces, with their pins and folders in Arc's order and their open tabs, its Boosts without their scripts, and its passwords, bookmarks and history. Past that already? File › Import from Another Browser… has the same, and takes the file Arc's own export made. Set Up Like Arc, in both places, lays Lun out the way Arc was. [What comes over, and what does not yet](https://lunbrowser.com/arc).

What to know about version 0.7.5: passkeys and Apple Passwords wait on Apple, Sync with iCloud is new and still unproven between two Macs, and the Intel build has only been run translated. [What 1.0 waits for](https://lunbrowser.com/about#one) is a short list. If you find something else, [say so](https://github.com/petterblaasmo/lun/issues/new/choose).

## A few keys

| | |
|---|---|
| `⌘T` | New tab |
| `⌘L` | The address |
| `⌘S` | Hide or show the tabs |
| `⌘K` | Search your open tabs |
| `⌃Tab` | The tab you were on before |
| `⌥⌘N` | Split View |
| `⌃⇧↑` `⌃⇧↓` | Move the tab up or down |
| `⇧⌘R` | Reload from the network |
| `⌥⌘R` | Reading mode |

Every key can be changed in Settings › Shortcuts.

## Coding agents

Claude Code, Codex and other coding agents can use Lun over MCP once you turn on Settings › General › Coding agents › Let coding agents use Lun. Lun asks in its window before each one starts, and you can stop it there. An agent works in headless tabs of its own, with the console, the network, mocks, Lighthouse, a check for what's wrong with a page, screenshots at every width in light and dark, and visual baselines.

For Claude Code, the plugin adds Lun and a skill that teaches the workflow:

```
claude plugin marketplace add petterblaasmo/lun && claude plugin install lun@lun
```

Without the plugin, `claude mcp add --scope user lun -- /Applications/Lun.app/Contents/Helpers/lun mcp` adds only the server, in every project. For another agent, add `/Applications/Lun.app/Contents/Helpers/lun mcp` as an MCP server, such as `codex mcp add lun -- /Applications/Lun.app/Contents/Helpers/lun mcp`. The same helper runs the checks from a terminal or a script: `lun check`, `lun shot`, `lun compare`, `lun lighthouse` and `lun open` (`lun help` lists them).

## Not yet

| | Needs |
|---|---|
| Passkeys | Apple's permission for browsers, asked for and not answered yet ([#130](https://github.com/petterblaasmo/lun/issues/130)) |
| Accounts and codes from Apple Passwords | The same permission |
| Apple Pay on websites | A permission from Apple too, one it doesn't document ([#1603](https://github.com/petterblaasmo/lun/issues/1603)) |

## Building it

macOS 14 or later, and Xcode with Swift 6.

| | |
|---|---|
| `swift build` | Debug build |
| `./build.sh` | A dev build in `build/`: a yellow icon, and an app of its own to macOS |
| `SEARCH_FEATURE=name ./build.sh` | The same, named Lun-name instead of for the branch |
| `./fresh.sh` | Opens the app in a test world, apart from your own data |
| `swift test` | Unit tests |
| `./bench --test` | Drives a test run of a dev build from the shell |
| `./release.sh --try` | The release files, unnotarised, nothing uploaded |

A build of your own is signed ad hoc, so passkeys and iCloud sync stay off.

## Where your data is

| What | Where |
|---|---|
| Passwords | The macOS keychain, tagged `Lun` |
| History, bookmarks, tabs | `~/Library/Application Support/Lun/` |
| Cookies and site data | WebKit's store for the app |

Lun has no server of its own: no account and no telemetry. In a new Lun, Sync with iCloud is on in the welcome, where you can turn it off before anything goes; in a Lun you had before it is off until you turn it on. While it is on, tabs, pins, spaces, bookmarks, a few settings and the last 500 places in this Mac's history go to your own iCloud. Nobody who makes Lun can read them there, and with Advanced Data Protection on for your Apple Account, neither can Apple.

The main things Lun asks for by itself:

| What | From | When |
|---|---|---|
| A newer Lun | GitHub, this repository's releases | When Lun opens, every 15 minutes while it is open, and when you come back to it or the Mac wakes, if it has been a few minutes |
| The changelog | lunbrowser.com | When Lun opens after an update, until the changelog has your version. Then it opens once, in a tab |
| Newer versions of your extensions | The Chrome Web Store | About once a day, once you have one from there |
| Newer lists of ads and trackers | easylist.to | Once a week, while Block ads and trackers is on |

There is a little more, such as sites' icons, Handoff and live folders. The [privacy page](https://lunbrowser.com/privacy) has the whole list, which of them you can turn off, and what WebKit and macOS do underneath, such as the check for fraudulent sites.

## Contributing

Bugs, ideas and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). For a security problem, see [SECURITY.md](SECURITY.md) instead of opening an issue.

## License

MIT, see [LICENSE](LICENSE). Third-party parts are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Lun began in November 2026 as a fork of [Search](https://github.com/driceroland/Search) by Office Commun, also MIT, and still takes fixes from it. Thank you to everyone who works on Search: without it there would be no Lun.

[![As seen on Open Source Alternatives](https://www.opensourcealternatives.to/badge-osa.svg)](https://www.opensourcealternatives.to)
