# The Windows test app

A throwaway that answers one question: can WebView2, the engine already in Windows 11, carry a Lun for Windows? It isn't Lun. It has tabs in a sidebar, an address field, an ad blocker made from `FilterLists/`, and buttons for extensions. Nothing in the Mac app uses anything here.

C#, WinUI 3 and WebView2. Nothing is installed: the .NET SDK goes in `~/.cache/lun-windows`, and the app carries what it needs.

| In Git Bash, in this folder | |
|---|---|
| `./build.sh` | Builds it |
| `./open.sh` | Opens it, with 1Password and Bitwarden from the Chrome Web Store |
| `node checks/all.mjs` | The checks, without a window on screen. Names after a folder for pictures pick parts: `google drm netflix passkeys push extensions signin managers ads` |
| `node checks/memory.mjs off on chromium` | Memory with 30 pages |

Several checks can run at the same time, each with a `PORT` of its own. They run on a Windows desktop nobody sees, with a profile of their own, `%LOCALAPPDATA%\LunTest-bench-<port>`. What you sign in to by hand is in `%LOCALAPPDATA%\LunTest`; delete the folder when you are done.

1Password is left out of the checks on purpose. Its extension finds the 1Password app on the PC by itself and opens the real vault.

## What it found

2 January 2027, WebView2 159, Windows 11.

| | |
|---|---|
| Extensions | Install from the Chrome Web Store and run. WebView2 has no buttons or popups for them, so the app draws its own. Each tab is a window of its own to an extension: a popup has to be told which page is in front, which a small script does. An extension's worker isn't told yet. |
| Ad blocking | 201 of 201 hosts picked from EasyList are stopped, by an extension of our own with the lists as request rules. 10% of the lists' lines aren't used yet. |
| Protected video | An encrypted Widevine film plays. Protection in hardware, which 4K needs, was refused, and Windows' media service crashed when asked. That may be the hidden desktop, so it has to be tried on screen. |
| Passkeys | Pages are offered Windows Hello. Making one is tried by hand. |
| Sign-in windows | Answer the page that opened them, and close. |
| Google | The sign-in page opens. Whether Google lets an account in is tried by hand. |
| Web push | Doesn't work: "push service error", as Microsoft's documentation says. |
| Memory, 30 pages | 3.2 GB, against 3.0 GB in plain Chromium 156. 2.6 GB with the pages suspended. |
| Size | 67 MB zipped, 178 MB unpacked, nothing trimmed. |
