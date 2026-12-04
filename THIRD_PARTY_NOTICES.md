# Third-party notices

Search is MIT licensed (see [LICENSE](LICENSE)), except for one file under
the Mozilla Public License 2.0, named below. Parts of the optional
developer tools packages, which Search downloads only when asked (Settings ›
About › Developer), are adapted from the projects below, under their own
licenses. Each package carries this file in its bundle
(Contents/Resources/THIRD_PARTY_NOTICES.md). One part of the app itself is
another project's, unchanged, under its own license: autoconsent, below;
and two paintings in the public domain.

## In the app

### autoconsent

By DuckDuckGo and its contributors. Mozilla Public License 2.0 (text below).
https://github.com/duckduckgo/autoconsent

Settings › Privacy › Refuse cookie banners runs it. Version 18.14.0, as
published on npm (@duckduckgo/autoconsent) and unchanged: its script
(dist/autoconsent.playwright.js) and its rules (rules/compact-rules.json),
kept in Autoconsent/ and in the app at Contents/Resources/Autoconsent/,
beside their license. The source they are built from is at the address
above, under the tag v18.14.0.

### Zen browser (Boost's colour)

By the Zen browser contributors. Mozilla Public License 2.0 (text below).
https://github.com/zen-browser/desktop

Boost's colour recolours a page with Zen's Boosts filter, ported to Swift
and CSS in one file that stays under the MPL-2.0 and says so in its header:
Sources/Search/BoostTint.swift. It is ported from
src/zen/boosts/nsZenBoostsColorFilter.cpp (the Oklab conversions, the
accent and its rotation, and the filter for one colour) and from
src/zen/boosts/ZenBoostsManager.sys.mjs (how a shared boost's CSS, hidden
selectors and site are made safe), at commit 0c1f1ab9 of the dev branch.
The rest of Boost (its panel, its file, the script that puts the colour on
a page) is Lun's own, under the MIT license, and only follows Zen's and
Arc's design.

### Zen browser (Little Lun)

By the Zen browser contributors. Mozilla Public License 2.0 (text below).
https://github.com/zen-browser/desktop

Little Lun, the small window for links from other apps
(Sources/Search/Little.swift), follows Zen's Little Zen: its sizes, layout,
behaviour and the wording of its intro ("Click “Open in” to move this page
to a full window, or ⌘W to close"), from src/zen/little-window/
(ZenLittleWindow.sys.mjs, ZenLittleWindowChrome.mjs, zen-little-window.css)
and locales/en-US/browser/browser/zen-general.ftl at commit 615c4b77 of the
dev branch. None of Zen's code, CSS or icons is copied: the window is
written in Swift with Lun's own colours, symbols and motion, and "Zen" is
"Lun" wherever the window says its name.

### Paintings on the What's New card

In the public domain (the painters died long ago), from Wikimedia Commons,
as lunbrowser.com shows them: 900 px wide, as WebP (JPEG where noted), kept in WhatsNew/ and in
the app at Contents/Resources/WhatsNew/.

- `skredsvig-grez-900.jpg`: October Morning at Grez, by Christian Skredsvig, 1881–82.
  https://commons.wikimedia.org/wiki/File:Christian_Skredsvig_-_October_Morning_at_Grez_-_NG.M.00303_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `normann-fishing-village-900.jpg`: A Fishing Village in the North of Norway, by Adelsteen Normann, 1880.
  https://commons.wikimedia.org/wiki/File:Adelsteen_Normann_-_A_fishing_Village_in_the_North_of_Norway_-_NG.M.04360_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `munthe-courtyard-900.jpg`: Country Courtyard, by Gerhard Munthe, 1875.
  https://commons.wikimedia.org/wiki/File:Gerhard_Munthe_-_Country_Courtyard_-_NG.M.00672_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `werenskiold-september-900.jpg`: September, by Erik Werenskiold, 1883.
  https://commons.wikimedia.org/wiki/File:Erik_Werenskiold_-_September_-_Google_Art_Project.jpg
- `hertervig-tarn-900.jpg`: The Tarn, by Lars Hertervig, 1865.
  https://commons.wikimedia.org/wiki/File:Lars_Hertervig_-_The_Tarn_-_NG.M.01028_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `peterssen-summer-900.jpg`: Summer Night, by Eilif Peterssen, 1886.
  https://commons.wikimedia.org/wiki/File:Eilif_Peterssen_-_Summer_Night_-_NG.M.02745_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `sohlberg-rondane-900.jpg`: Winter Night in the Mountains, by Harald
  Sohlberg, 1914.
  https://commons.wikimedia.org/wiki/File:Harald_Sohlberg_-_Winter_Night_in_the_Mountains_-_Google_Art_Project.jpg
- `kittelsen-soria-900.jpg`: Far, Far Away Soria Moria Palace Shimmered
  like Gold, by Theodor Kittelsen, 1900.
  https://commons.wikimedia.org/wiki/File:Theodor_Kittelsen_-_Far,_far_away_Soria_Moria_Palace_shimmered_like_Gold_-_Google_Art_Project.jpg
- `thaulow-simoa-900.jpg`: Winter at the River Simoa, by Frits Thaulow,
  1883.
  https://commons.wikimedia.org/wiki/File:Frits_Thaulow_-_Winter_at_the_River_Simoa_-_Google_Art_Project.jpg
- `astrup-midsummer-900.jpg`: Midsummer Eve Bonfire, by Nikolai Astrup,
  1912.
  https://commons.wikimedia.org/wiki/File:Astrup_N_Jonsokb%C3%A5l_1912.jpg
- `fearnley-labro-900.jpg`: The Labro Falls at Kongsberg, by Thomas Fearnley,
  1837.
  https://commons.wikimedia.org/wiki/File:Thomas_Fearnley_-_The_Labro_Falls_at_Kongsberg_-_NG.M.00039_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `gude-bridal-900.webp`: Bridal Procession on the Hardangerfjord, by Adolph
  Tidemand and Hans Gude, 1848.
  https://commons.wikimedia.org/wiki/File:Adolph_Tidemand_%26_Hans_Gude_-_Bridal_Procession_on_the_Hardangerfjord_-_Google_Art_Project.jpg
- `gude-winter-900.webp`: Winter Afternoon, by Hans Gude, 1847.
  https://commons.wikimedia.org/wiki/File:Hans_Gude--Vinterettermiddag--1847.jpg
- `kielland-summer-900.webp`: Summer Night, by Kitty Kielland, 1886.
  https://commons.wikimedia.org/wiki/File:Kitty_Kielland_-_Summer_Night_-_NG.M.00357_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `dahl-stalheim-900.webp`: View from Stalheim, by Johan Christian Dahl, 1842.
  https://commons.wikimedia.org/wiki/File:Johan_Christian_Claussen_Dahl_%E2%80%93_View_from_Stalheim_%E2%80%93_Google_Art_Project.jpg
- `nielsen-hellesund-900.webp`: Morning in Ny-Hellesund, by Amaldus Nielsen,
  1885.
  https://commons.wikimedia.org/wiki/File:Amaldus_Nielsen_-_Morning_in_Ny-Hellesund_-_NG.M.00326_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `balke-nordkapp-900.webp`: North Cape, by Peder Balke, 1845.
  https://commons.wikimedia.org/wiki/File:Nordkapp_(North_Cape)_by_Peder_Balke,_1845,_oil_on_canvas.JPG
- `munch-starry-900.webp`: Starry Night, by Edvard Munch, 1893.
  https://commons.wikimedia.org/wiki/File:%27Starry_Night%27_by_Edvard_Munch,_1893,_Getty_Center.JPG

## Developer Tools Lite (Sources/DevToolsLite)

### Lighthouse

Copyright Google LLC. Licensed under the Apache License, Version 2.0 (text
below). https://github.com/GoogleChrome/lighthouse

Adapted, not copied as code: the audit ids, titles and descriptions; the
category weights and groups (core/config/default-config.js); the metric
score curves (core/audits/metrics/*.js); the log-normal scoring
(core/lib/statistics.js, core/audits/audit.js); byte-efficiency scoring
(core/audits/byte-efficiency/byte-efficiency-audit.js); and the shape of the
result JSON (LHR). Changes: reimplemented in Swift and JavaScript for
WebKit, over a subset of the audits; the Lantern throttling simulation,
the treemap and the legacy JavaScript detector are not included.
Lighthouse ships no NOTICE file.

### Speedline

Copyright (c) Pierre-Marie Dartus. MIT License (text below).
https://github.com/paulirish/speedline

The Speed Index follows Speedline's method: colour histograms of frames,
near-white pixels left out, each frame's progress from the first to the
last, and the index as the area above the progress curve.

### Chromium DevTools

Copyright The Chromium Authors. BSD 3-Clause License (text below).
https://chromium.googlesource.com/devtools/devtools-frontend

The device toolbar's device list (sizes, pixel ratios, user agents) is a
subset of models/emulation/EmulatedDevices.ts. The Recorder reads and writes
Chrome DevTools Recorder's JSON format; no code of Chrome's Recorder or of
@puppeteer/replay is used.

### Colour vision deficiency matrices

From G. M. Machado, M. M. Oliveira and L. A. F. Fernandes, "A
Physiologically-based Model for Simulation of Color Vision Deficiency",
IEEE TVCG 15(6), 2009, at full severity.


## Developer Tools Full (Sources/DevToolsFull)

Full carries Lite's Lighthouse, Recorder and device toolbar, the same
sources (Sources/DevToolsShared), under the notices above.

### Chromium DevTools

Copyright The Chromium Authors. BSD 3-Clause License (text below).
https://chromium.googlesource.com/devtools/devtools-frontend

Ported to Swift and JavaScript for WebKit's inspector protocol, from
front_end/:

- the Styles pane's inline editors: the colour picker and its colour
  conversions (core/common/Color.ts), the cubic-bezier editor and its
  presets (ui/legacy/components/inline_editor/BezierEditor.ts,
  AnimationTimingModel.ts), the shadow editor (CSSShadowEditor.ts), the
  angle editor (CSSAngle.ts) and the font editor (FontEditor.ts);
- the Network filter box's parser (models/text_utils/TextUtils.ts
  FilterParser) and the Copy as cURL / fetch / Node.js writers
  (panels/network/NetworkLogView.ts);
- the element path and selectors (panels/elements/DOMPath.ts), Toggle
  class and Store as global (core/sdk/PageFunctions.ts), the element state
  pane (ElementStatePaneWidget.ts) and the Computed pane's groups
  (PropertyNameCategories.ts);
- the device and emulation settings' names and values
  (models/emulation/EmulatedDevices.ts, EmulationModel.ts settings);
- the Console's settings, sidebar, live expressions and context menu
  wording (panels/console/ConsoleView.ts, ConsoleSidebar.ts,
  ConsolePinPane.ts), and the command menu's command names and keys
  (ui/legacy/ActionRegistration.ts and each panel's module.ts).

Changes: rewritten for WebKit and Search; nothing of Chromium's code is
included as is.

### Lighthouse (Performance insights)

Copyright Google LLC. Apache License 2.0 (text below). The Performance
panel's insights use Lighthouse's cache-lifetime rules
(core/audits/byte-efficiency/uses-long-cache-ttl.js and
core/lib/cache-headers.js) and image-format savings ratios, in Swift.

---

### Apache License 2.0 (Lighthouse)

```

                                 Apache License
                           Version 2.0, January 2004
                        http://www.apache.org/licenses/

   TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION

   1. Definitions.

      "License" shall mean the terms and conditions for use, reproduction,
      and distribution as defined by Sections 1 through 9 of this document.

      "Licensor" shall mean the copyright owner or entity authorized by
      the copyright owner that is granting the License.

      "Legal Entity" shall mean the union of the acting entity and all
      other entities that control, are controlled by, or are under common
      control with that entity. For the purposes of this definition,
      "control" means (i) the power, direct or indirect, to cause the
      direction or management of such entity, whether by contract or
      otherwise, or (ii) ownership of fifty percent (50%) or more of the
      outstanding shares, or (iii) beneficial ownership of such entity.

      "You" (or "Your") shall mean an individual or Legal Entity
      exercising permissions granted by this License.

      "Source" form shall mean the preferred form for making modifications,
      including but not limited to software source code, documentation
      source, and configuration files.

      "Object" form shall mean any form resulting from mechanical
      transformation or translation of a Source form, including but
      not limited to compiled object code, generated documentation,
      and conversions to other media types.

      "Work" shall mean the work of authorship, whether in Source or
      Object form, made available under the License, as indicated by a
      copyright notice that is included in or attached to the work
      (an example is provided in the Appendix below).

      "Derivative Works" shall mean any work, whether in Source or Object
      form, that is based on (or derived from) the Work and for which the
      editorial revisions, annotations, elaborations, or other modifications
      represent, as a whole, an original work of authorship. For the purposes
      of this License, Derivative Works shall not include works that remain
      separable from, or merely link (or bind by name) to the interfaces of,
      the Work and Derivative Works thereof.

      "Contribution" shall mean any work of authorship, including
      the original version of the Work and any modifications or additions
      to that Work or Derivative Works thereof, that is intentionally
      submitted to Licensor for inclusion in the Work by the copyright owner
      or by an individual or Legal Entity authorized to submit on behalf of
      the copyright owner. For the purposes of this definition, "submitted"
      means any form of electronic, verbal, or written communication sent
      to the Licensor or its representatives, including but not limited to
      communication on electronic mailing lists, source code control systems,
      and issue tracking systems that are managed by, or on behalf of, the
      Licensor for the purpose of discussing and improving the Work, but
      excluding communication that is conspicuously marked or otherwise
      designated in writing by the copyright owner as "Not a Contribution."

      "Contributor" shall mean Licensor and any individual or Legal Entity
      on behalf of whom a Contribution has been received by Licensor and
      subsequently incorporated within the Work.

   2. Grant of Copyright License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      copyright license to reproduce, prepare Derivative Works of,
      publicly display, publicly perform, sublicense, and distribute the
      Work and such Derivative Works in Source or Object form.

   3. Grant of Patent License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      (except as stated in this section) patent license to make, have made,
      use, offer to sell, sell, import, and otherwise transfer the Work,
      where such license applies only to those patent claims licensable
      by such Contributor that are necessarily infringed by their
      Contribution(s) alone or by combination of their Contribution(s)
      with the Work to which such Contribution(s) was submitted. If You
      institute patent litigation against any entity (including a
      cross-claim or counterclaim in a lawsuit) alleging that the Work
      or a Contribution incorporated within the Work constitutes direct
      or contributory patent infringement, then any patent licenses
      granted to You under this License for that Work shall terminate
      as of the date such litigation is filed.

   4. Redistribution. You may reproduce and distribute copies of the
      Work or Derivative Works thereof in any medium, with or without
      modifications, and in Source or Object form, provided that You
      meet the following conditions:

      (a) You must give any other recipients of the Work or
          Derivative Works a copy of this License; and

      (b) You must cause any modified files to carry prominent notices
          stating that You changed the files; and

      (c) You must retain, in the Source form of any Derivative Works
          that You distribute, all copyright, patent, trademark, and
          attribution notices from the Source form of the Work,
          excluding those notices that do not pertain to any part of
          the Derivative Works; and

      (d) If the Work includes a "NOTICE" text file as part of its
          distribution, then any Derivative Works that You distribute must
          include a readable copy of the attribution notices contained
          within such NOTICE file, excluding those notices that do not
          pertain to any part of the Derivative Works, in at least one
          of the following places: within a NOTICE text file distributed
          as part of the Derivative Works; within the Source form or
          documentation, if provided along with the Derivative Works; or,
          within a display generated by the Derivative Works, if and
          wherever such third-party notices normally appear. The contents
          of the NOTICE file are for informational purposes only and
          do not modify the License. You may add Your own attribution
          notices within Derivative Works that You distribute, alongside
          or as an addendum to the NOTICE text from the Work, provided
          that such additional attribution notices cannot be construed
          as modifying the License.

      You may add Your own copyright statement to Your modifications and
      may provide additional or different license terms and conditions
      for use, reproduction, or distribution of Your modifications, or
      for any such Derivative Works as a whole, provided Your use,
      reproduction, and distribution of the Work otherwise complies with
      the conditions stated in this License.

   5. Submission of Contributions. Unless You explicitly state otherwise,
      any Contribution intentionally submitted for inclusion in the Work
      by You to the Licensor shall be under the terms and conditions of
      this License, without any additional terms or conditions.
      Notwithstanding the above, nothing herein shall supersede or modify
      the terms of any separate license agreement you may have executed
      with Licensor regarding such Contributions.

   6. Trademarks. This License does not grant permission to use the trade
      names, trademarks, service marks, or product names of the Licensor,
      except as required for reasonable and customary use in describing the
      origin of the Work and reproducing the content of the NOTICE file.

   7. Disclaimer of Warranty. Unless required by applicable law or
      agreed to in writing, Licensor provides the Work (and each
      Contributor provides its Contributions) on an "AS IS" BASIS,
      WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
      implied, including, without limitation, any warranties or conditions
      of TITLE, NON-INFRINGEMENT, MERCHANTABILITY, or FITNESS FOR A
      PARTICULAR PURPOSE. You are solely responsible for determining the
      appropriateness of using or redistributing the Work and assume any
      risks associated with Your exercise of permissions under this License.

   8. Limitation of Liability. In no event and under no legal theory,
      whether in tort (including negligence), contract, or otherwise,
      unless required by applicable law (such as deliberate and grossly
      negligent acts) or agreed to in writing, shall any Contributor be
      liable to You for damages, including any direct, indirect, special,
      incidental, or consequential damages of any character arising as a
      result of this License or out of the use or inability to use the
      Work (including but not limited to damages for loss of goodwill,
      work stoppage, computer failure or malfunction, or any and all
      other commercial damages or losses), even if such Contributor
      has been advised of the possibility of such damages.

   9. Accepting Warranty or Additional Liability. While redistributing
      the Work or Derivative Works thereof, You may choose to offer,
      and charge a fee for, acceptance of support, warranty, indemnity,
      or other liability obligations and/or rights consistent with this
      License. However, in accepting such obligations, You may act only
      on Your own behalf and on Your sole responsibility, not on behalf
      of any other Contributor, and only if You agree to indemnify,
      defend, and hold each Contributor harmless for any liability
      incurred by, or claims asserted against, such Contributor by reason
      of your accepting any such warranty or additional liability.

   END OF TERMS AND CONDITIONS

   APPENDIX: How to apply the Apache License to your work.

      To apply the Apache License to your work, attach the following
      boilerplate notice, with the fields enclosed by brackets "[]"
      replaced with your own identifying information. (Don't include
      the brackets!)  The text should be enclosed in the appropriate
      comment syntax for the file format. We also recommend that a
      file or class name and description of purpose be included on the
      same "printed page" as the copyright notice for easier
      identification within third-party archives.

   Copyright [yyyy] [name of copyright owner]

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
```

### MIT License (Speedline)

```
The MIT License (MIT)

Copyright (c) Pierre-Marie Dartus <p.dartus@salesforce.com> (github.com/pmdartus)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

### BSD 3-Clause License (Chromium)

```
Copyright 2014 The Chromium Authors

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

   * Redistributions of source code must retain the above copyright
notice, this list of conditions and the following disclaimer.
   * Redistributions in binary form must reproduce the above
copyright notice, this list of conditions and the following disclaimer
in the documentation and/or other materials provided with the
distribution.
   * Neither the name of Google LLC nor the names of its
contributors may be used to endorse or promote products derived from
this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

### Mozilla Public License 2.0 (autoconsent, Zen browser)

```
Mozilla Public License Version 2.0
==================================

1. Definitions
--------------

1.1. "Contributor"
    means each individual or legal entity that creates, contributes to
    the creation of, or owns Covered Software.

1.2. "Contributor Version"
    means the combination of the Contributions of others (if any) used
    by a Contributor and that particular Contributor's Contribution.

1.3. "Contribution"
    means Covered Software of a particular Contributor.

1.4. "Covered Software"
    means Source Code Form to which the initial Contributor has attached
    the notice in Exhibit A, the Executable Form of such Source Code
    Form, and Modifications of such Source Code Form, in each case
    including portions thereof.

1.5. "Incompatible With Secondary Licenses"
    means

    (a) that the initial Contributor has attached the notice described
        in Exhibit B to the Covered Software; or

    (b) that the Covered Software was made available under the terms of
        version 1.1 or earlier of the License, but not also under the
        terms of a Secondary License.

1.6. "Executable Form"
    means any form of the work other than Source Code Form.

1.7. "Larger Work"
    means a work that combines Covered Software with other material, in 
    a separate file or files, that is not Covered Software.

1.8. "License"
    means this document.

1.9. "Licensable"
    means having the right to grant, to the maximum extent possible,
    whether at the time of the initial grant or subsequently, any and
    all of the rights conveyed by this License.

1.10. "Modifications"
    means any of the following:

    (a) any file in Source Code Form that results from an addition to,
        deletion from, or modification of the contents of Covered
        Software; or

    (b) any new file in Source Code Form that contains any Covered
        Software.

1.11. "Patent Claims" of a Contributor
    means any patent claim(s), including without limitation, method,
    process, and apparatus claims, in any patent Licensable by such
    Contributor that would be infringed, but for the grant of the
    License, by the making, using, selling, offering for sale, having
    made, import, or transfer of either its Contributions or its
    Contributor Version.

1.12. "Secondary License"
    means either the GNU General Public License, Version 2.0, the GNU
    Lesser General Public License, Version 2.1, the GNU Affero General
    Public License, Version 3.0, or any later versions of those
    licenses.

1.13. "Source Code Form"
    means the form of the work preferred for making modifications.

1.14. "You" (or "Your")
    means an individual or a legal entity exercising rights under this
    License. For legal entities, "You" includes any entity that
    controls, is controlled by, or is under common control with You. For
    purposes of this definition, "control" means (a) the power, direct
    or indirect, to cause the direction or management of such entity,
    whether by contract or otherwise, or (b) ownership of more than
    fifty percent (50%) of the outstanding shares or beneficial
    ownership of such entity.

2. License Grants and Conditions
--------------------------------

2.1. Grants

Each Contributor hereby grants You a world-wide, royalty-free,
non-exclusive license:

(a) under intellectual property rights (other than patent or trademark)
    Licensable by such Contributor to use, reproduce, make available,
    modify, display, perform, distribute, and otherwise exploit its
    Contributions, either on an unmodified basis, with Modifications, or
    as part of a Larger Work; and

(b) under Patent Claims of such Contributor to make, use, sell, offer
    for sale, have made, import, and otherwise transfer either its
    Contributions or its Contributor Version.

2.2. Effective Date

The licenses granted in Section 2.1 with respect to any Contribution
become effective for each Contribution on the date the Contributor first
distributes such Contribution.

2.3. Limitations on Grant Scope

The licenses granted in this Section 2 are the only rights granted under
this License. No additional rights or licenses will be implied from the
distribution or licensing of Covered Software under this License.
Notwithstanding Section 2.1(b) above, no patent license is granted by a
Contributor:

(a) for any code that a Contributor has removed from Covered Software;
    or

(b) for infringements caused by: (i) Your and any other third party's
    modifications of Covered Software, or (ii) the combination of its
    Contributions with other software (except as part of its Contributor
    Version); or

(c) under Patent Claims infringed by Covered Software in the absence of
    its Contributions.

This License does not grant any rights in the trademarks, service marks,
or logos of any Contributor (except as may be necessary to comply with
the notice requirements in Section 3.4).

2.4. Subsequent Licenses

No Contributor makes additional grants as a result of Your choice to
distribute the Covered Software under a subsequent version of this
License (see Section 10.2) or under the terms of a Secondary License (if
permitted under the terms of Section 3.3).

2.5. Representation

Each Contributor represents that the Contributor believes its
Contributions are its original creation(s) or it has sufficient rights
to grant the rights to its Contributions conveyed by this License.

2.6. Fair Use

This License is not intended to limit any rights You have under
applicable copyright doctrines of fair use, fair dealing, or other
equivalents.

2.7. Conditions

Sections 3.1, 3.2, 3.3, and 3.4 are conditions of the licenses granted
in Section 2.1.

3. Responsibilities
-------------------

3.1. Distribution of Source Form

All distribution of Covered Software in Source Code Form, including any
Modifications that You create or to which You contribute, must be under
the terms of this License. You must inform recipients that the Source
Code Form of the Covered Software is governed by the terms of this
License, and how they can obtain a copy of this License. You may not
attempt to alter or restrict the recipients' rights in the Source Code
Form.

3.2. Distribution of Executable Form

If You distribute Covered Software in Executable Form then:

(a) such Covered Software must also be made available in Source Code
    Form, as described in Section 3.1, and You must inform recipients of
    the Executable Form how they can obtain a copy of such Source Code
    Form by reasonable means in a timely manner, at a charge no more
    than the cost of distribution to the recipient; and

(b) You may distribute such Executable Form under the terms of this
    License, or sublicense it under different terms, provided that the
    license for the Executable Form does not attempt to limit or alter
    the recipients' rights in the Source Code Form under this License.

3.3. Distribution of a Larger Work

You may create and distribute a Larger Work under terms of Your choice,
provided that You also comply with the requirements of this License for
the Covered Software. If the Larger Work is a combination of Covered
Software with a work governed by one or more Secondary Licenses, and the
Covered Software is not Incompatible With Secondary Licenses, this
License permits You to additionally distribute such Covered Software
under the terms of such Secondary License(s), so that the recipient of
the Larger Work may, at their option, further distribute the Covered
Software under the terms of either this License or such Secondary
License(s).

3.4. Notices

You may not remove or alter the substance of any license notices
(including copyright notices, patent notices, disclaimers of warranty,
or limitations of liability) contained within the Source Code Form of
the Covered Software, except that You may alter any license notices to
the extent required to remedy known factual inaccuracies.

3.5. Application of Additional Terms

You may choose to offer, and to charge a fee for, warranty, support,
indemnity or liability obligations to one or more recipients of Covered
Software. However, You may do so only on Your own behalf, and not on
behalf of any Contributor. You must make it absolutely clear that any
such warranty, support, indemnity, or liability obligation is offered by
You alone, and You hereby agree to indemnify every Contributor for any
liability incurred by such Contributor as a result of warranty, support,
indemnity or liability terms You offer. You may include additional
disclaimers of warranty and limitations of liability specific to any
jurisdiction.

4. Inability to Comply Due to Statute or Regulation
---------------------------------------------------

If it is impossible for You to comply with any of the terms of this
License with respect to some or all of the Covered Software due to
statute, judicial order, or regulation then You must: (a) comply with
the terms of this License to the maximum extent possible; and (b)
describe the limitations and the code they affect. Such description must
be placed in a text file included with all distributions of the Covered
Software under this License. Except to the extent prohibited by statute
or regulation, such description must be sufficiently detailed for a
recipient of ordinary skill to be able to understand it.

5. Termination
--------------

5.1. The rights granted under this License will terminate automatically
if You fail to comply with any of its terms. However, if You become
compliant, then the rights granted under this License from a particular
Contributor are reinstated (a) provisionally, unless and until such
Contributor explicitly and finally terminates Your grants, and (b) on an
ongoing basis, if such Contributor fails to notify You of the
non-compliance by some reasonable means prior to 60 days after You have
come back into compliance. Moreover, Your grants from a particular
Contributor are reinstated on an ongoing basis if such Contributor
notifies You of the non-compliance by some reasonable means, this is the
first time You have received notice of non-compliance with this License
from such Contributor, and You become compliant prior to 30 days after
Your receipt of the notice.

5.2. If You initiate litigation against any entity by asserting a patent
infringement claim (excluding declaratory judgment actions,
counter-claims, and cross-claims) alleging that a Contributor Version
directly or indirectly infringes any patent, then the rights granted to
You by any and all Contributors for the Covered Software under Section
2.1 of this License shall terminate.

5.3. In the event of termination under Sections 5.1 or 5.2 above, all
end user license agreements (excluding distributors and resellers) which
have been validly granted by You or Your distributors under this License
prior to termination shall survive termination.

************************************************************************
*                                                                      *
*  6. Disclaimer of Warranty                                           *
*  -------------------------                                           *
*                                                                      *
*  Covered Software is provided under this License on an "as is"       *
*  basis, without warranty of any kind, either expressed, implied, or  *
*  statutory, including, without limitation, warranties that the       *
*  Covered Software is free of defects, merchantable, fit for a        *
*  particular purpose or non-infringing. The entire risk as to the     *
*  quality and performance of the Covered Software is with You.        *
*  Should any Covered Software prove defective in any respect, You     *
*  (not any Contributor) assume the cost of any necessary servicing,   *
*  repair, or correction. This disclaimer of warranty constitutes an   *
*  essential part of this License. No use of any Covered Software is   *
*  authorized under this License except under this disclaimer.         *
*                                                                      *
************************************************************************

************************************************************************
*                                                                      *
*  7. Limitation of Liability                                          *
*  --------------------------                                          *
*                                                                      *
*  Under no circumstances and under no legal theory, whether tort      *
*  (including negligence), contract, or otherwise, shall any           *
*  Contributor, or anyone who distributes Covered Software as          *
*  permitted above, be liable to You for any direct, indirect,         *
*  special, incidental, or consequential damages of any character      *
*  including, without limitation, damages for lost profits, loss of    *
*  goodwill, work stoppage, computer failure or malfunction, or any    *
*  and all other commercial damages or losses, even if such party      *
*  shall have been informed of the possibility of such damages. This   *
*  limitation of liability shall not apply to liability for death or   *
*  personal injury resulting from such party's negligence to the       *
*  extent applicable law prohibits such limitation. Some               *
*  jurisdictions do not allow the exclusion or limitation of           *
*  incidental or consequential damages, so this exclusion and          *
*  limitation may not apply to You.                                    *
*                                                                      *
************************************************************************

8. Litigation
-------------

Any litigation relating to this License may be brought only in the
courts of a jurisdiction where the defendant maintains its principal
place of business and such litigation shall be governed by laws of that
jurisdiction, without reference to its conflict-of-law provisions.
Nothing in this Section shall prevent a party's ability to bring
cross-claims or counter-claims.

9. Miscellaneous
----------------

This License represents the complete agreement concerning the subject
matter hereof. If any provision of this License is held to be
unenforceable, such provision shall be reformed only to the extent
necessary to make it enforceable. Any law or regulation which provides
that the language of a contract shall be construed against the drafter
shall not be used to construe this License against a Contributor.

10. Versions of the License
---------------------------

10.1. New Versions

Mozilla Foundation is the license steward. Except as provided in Section
10.3, no one other than the license steward has the right to modify or
publish new versions of this License. Each version will be given a
distinguishing version number.

10.2. Effect of New Versions

You may distribute the Covered Software under the terms of the version
of the License under which You originally received the Covered Software,
or under the terms of any subsequent version published by the license
steward.

10.3. Modified Versions

If you create software not governed by this License, and you want to
create a new license for such software, you may create and use a
modified version of this License if you rename the license and remove
any references to the name of the license steward (except to note that
such modified license differs from this License).

10.4. Distributing Source Code Form that is Incompatible With Secondary
Licenses

If You choose to distribute Source Code Form that is Incompatible With
Secondary Licenses under the terms of this version of the License, the
notice described in Exhibit B of this License must be attached.

Exhibit A - Source Code Form License Notice
-------------------------------------------

  This Source Code Form is subject to the terms of the Mozilla Public
  License, v. 2.0. If a copy of the MPL was not distributed with this
  file, You can obtain one at http://mozilla.org/MPL/2.0/.

If it is not possible or desirable to put the notice in a particular
file, then You may include the notice in a location (such as a LICENSE
file in a relevant directory) where a recipient would be likely to look
for such a notice.

You may add additional accurate notices of copyright ownership.

Exhibit B - "Incompatible With Secondary Licenses" Notice
---------------------------------------------------------

  This Source Code Form is "Incompatible With Secondary Licenses", as
  defined by the Mozilla Public License, v. 2.0.
```
