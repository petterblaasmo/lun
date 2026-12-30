# EasyList and EasyPrivacy

`easylist.txt` and `easyprivacy.txt` are the work of The EasyList authors
(https://easylist.to/), each as it was published there, whole and unchanged,
its header included. Which release they are from is in `VERSION`.

They are licensed under the GNU General Public License, version 3 or later,
and under the Creative Commons Attribution-ShareAlike 3.0 Unported license, or
a later version of it (https://easylist.to/pages/licence.html). Lun takes them
under the second, whose text is in `LICENSE` and at
https://creativecommons.org/licenses/by-sa/3.0/legalcode.

That license is these two files' own. Lun, which is MIT licensed, ships beside
them and changes nothing in them: it reads them on your Mac and hands WebKit
what it understood (Sources/Search/FilterRules.swift). They come without any
warranty, and The EasyList authors have nothing to do with Lun.

These two are replaced by hand, with `scripts/filter-lists.sh`, before a
release. In between, while ads are blocked, Lun on your Mac asks easylist.to
once a week for a newer one and keeps it as it came, in Lun's folder in
Application Support (Sources/Search/FilterListNews.swift).
