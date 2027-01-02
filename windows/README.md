# The Windows test app

A throwaway that answers one question: can WebView2, the engine already in Windows 11, carry a Lun for Windows? It isn't Lun. It has tabs in a sidebar, an address field, an ad blocker made from `FilterLists/`, and buttons for extensions. Nothing in the Mac app uses anything here.

C#, WinUI 3 and WebView2. Nothing is installed: the .NET SDK goes in `~/.cache/lun-windows`, and the app carries what it needs.

| In Git Bash, in this folder | |
|---|---|
| `./build.sh` | Builds it |
| `./open.sh` | Opens it, with 1Password and Bitwarden from the Chrome Web Store |
| `node checks/all.mjs` | The checks, without a window on screen. Names after a folder for pictures pick parts: `google drm netflix passkeys push extensions managers ads` |
| `node checks/memory.mjs off on chromium` | Memory with 30 pages |

Several checks can run at the same time, each with a `PORT` of its own. They run on a Windows desktop nobody sees, with a profile of their own, `%LOCALAPPDATA%\LunTest-bench-<port>`. What you sign in to by hand is in `%LOCALAPPDATA%\LunTest`; delete the folder when you are done.

1Password is left out of the checks on purpose. Its extension finds the 1Password app on the PC by itself and opens the real vault.
