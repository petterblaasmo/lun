# Lun for Windows

The same Lun, on C#, WinUI 3 and WebView2, the engine already in Windows 11. It aims to look and work as the Mac app does; [PARITY.md](PARITY.md) says how far it has come.

| | |
|---|---|
| `open.cmd` | Builds it and opens it, from PowerShell or by a double click |
| `./build.sh` | Builds it, in Git Bash. The first time it fetches the .NET SDK to `~/.cache/lun-windows`; nothing is installed |
| `node checks/window.mjs [folder]` | The window, its keys, spaces and restarts, checked on a Windows desktop nobody sees. Pictures go in the folder |
| `node checks/pages.mjs [folder]` | A full column, and pages that close themselves or die, in the same way |
| `~/.cache/lun-windows/dotnet/dotnet test tests` | The rules' tests |
| `node scripts/parity.mjs` | Writes PARITY.md. Run it when a command or a setting is added, on either side |
| `node scripts/icons.mjs <folder>` | Draws the icons anew from Lucide's |

| Folder | |
|---|---|
| `core/` | What a tab, a space, a pin and a split are and do. It knows nothing of Windows and has the Mac's rules, names and file formats |
| `app/` | What is drawn, and the web views |

Tabs, spaces, history and sign-ins are in `%LOCALAPPDATA%\Lun`. A check has a folder of its own, `Lun-bench-<port>`, and several run at once with a `PORT` each.

Adding a feature: write it for the Mac and here in the same pull request, with its rule in `core/` and a test when it has one, and run `parity.mjs`.

1Password's extension finds the app on the PC and opens the real vault by itself, so no check may load it.
