# Third-party notices

Lun is MIT licensed (see [LICENSE](LICENSE)), except for one file under the
Mozilla Public License 2.0, named below. It began in November 2026 as a fork
of [Search](https://github.com/driceroland/Search) by Office Commun, also
MIT, and still takes fixes from it. Parts of the optional developer tools
packages, which Lun downloads only when asked (Settings › About ›
Developer), are adapted from the projects below, under their own licenses.
Each package carries this file in its bundle
(Contents/Resources/THIRD_PARTY_NOTICES.md). One part of the app itself is
another project's, unchanged, under its own license: autoconsent and
Mermaid, below; and paintings in the public domain. EasyList and
EasyPrivacy, below, are two text files beside the app's own, under their
own license too.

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

### Lucide

By Lucide Icons and contributors, with icons from Feather by Cole Bemis.
ISC License, and the MIT License for Feather's (texts below).
https://lucide.dev

The icons in Lun for Windows, version 1.98.0, as paths in
windows/app/Icons.g.cs, made by windows/scripts/icons.mjs. The Mac app has
none of them.

### EasyList and EasyPrivacy

By The EasyList authors (https://easylist.to/). Creative Commons
Attribution-ShareAlike 3.0 Unported, one of the two licenses they come
under (https://easylist.to/pages/licence.html):
https://creativecommons.org/licenses/by-sa/3.0/legalcode

What Settings › Privacy › Block ads and trackers blocks. EasyList, version
202612271202, and EasyPrivacy, version 202612271202, each whole and
unchanged as published at https://easylist.to/easylist/easylist.txt and
https://easylist.to/easylist/easyprivacy.txt, kept in FilterLists/ and in
the app at Contents/Resources/FilterLists/, beside the license's text. The
license covers those two files, not the rest of the app: Lun reads them on
your Mac and hands WebKit the rules it understood. Once a week it asks the
same two addresses for a newer version, which it keeps as it came. They come
without warranty, and their authors have nothing to do with Lun.

### Mermaid

By Knut Sveidqvist and the Mermaid contributors. MIT License (text below).
https://github.com/mermaid-js/mermaid

Reading mode runs it to draw a markdown file's `mermaid` code blocks as
diagrams (Sources/Search/Diagrams.swift). Version 12.3.0, as published on
npm (mermaid) and unchanged: its one-file build (dist/mermaid.min.js),
kept in Mermaid/ as mermaid.js and in the app, packed with LZMA, at
Contents/Resources/Mermaid/, beside its license. The source it is built
from is at the address above, under the tag mermaid@12.3.0.

That file carries the libraries Mermaid is built with, each under its own
license, unchanged, their notices kept in it:

- @braintree/sanitize-url: Copyright (c) 2017 Braintree. MIT.
- @iconify/utils: Copyright (c) 2021-PRESENT Vjacheslav Trushkin. MIT.
- @mermaid-js/parser: Copyright (c) 2023 Yokozuna59. MIT.
- @upsetjs/venn.js: Copyright (c) 2013 Ben Frederickson, (c) 2021 Samuel
  Gratzl. MIT.
- chevrotain: Copyright Shahar Soel and the chevrotain contributors.
  Apache License 2.0 (text below).
- cose-base, layout-base, cytoscape-cose-bilkent, cytoscape-fcose:
  Copyright (c) 2016-present, iVis@Bilkent and The Cytoscape Consortium.
  MIT.
- cytoscape: Copyright (c) 2016-2026, The Cytoscape Consortium. MIT.
- d3: Copyright 2010-2026 Mike Bostock. ISC License (text below).
- d3-sankey: Copyright 2015, Mike Bostock. BSD 3-Clause License (text
  below).
- dagre-d3-es: Copyright (c) 2013 Chris Pettitt, and its contributors. MIT.
- dayjs: Copyright (c) 2018-present, iamkun. MIT.
- DOMPurify: Copyright Cure53 and other contributors. Used under the
  Mozilla Public License 2.0 (text below), one of its two licenses.
  https://github.com/cure53/DOMPurify
- elkjs: Copyright Kiel University and the Eclipse Layout Kernel
  contributors. Eclipse Public License 2.0 (text below), unchanged; its
  source is at https://github.com/kieler/elkjs and
  https://github.com/eclipse/elk.
- es-toolkit: Copyright (c) 2024 Viva Republica, Inc. MIT.
- KaTeX: Copyright (c) 2013-2020 Khan Academy and other contributors. MIT.
- khroma: Copyright (c) 2019-present Fabio Spampinato, Andrew Maney. MIT.
- langium: Copyright 2021 TypeFox GmbH. MIT.
- lodash-es: Copyright OpenJS Foundation and other contributors. MIT.
- marked: Copyright (c) 2018+, MarkedJS; (c) 2011-2018, Christopher
  Jeffrey. MIT.
- roughjs: Copyright (c) 2019 Preet Shihn. MIT.
- stylis: Copyright (c) 2016-present Sultan Tarimo. MIT.
- ts-dedent: Copyright (c) 2018 Tamino Martinius. MIT.
- vscode-jsonrpc, vscode-languageserver: Copyright (c) Microsoft
  Corporation. MIT.

Each MIT one is under the same terms as Mermaid's own license, below, with
its own copyright line above.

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

### Zen browser (Small Window)

By the Zen browser contributors. Mozilla Public License 2.0 (text below).
https://github.com/zen-browser/desktop

The small window for links from other apps
(Sources/Search/Little.swift) follows Zen's Little Zen: its sizes, layout,
behaviour and the wording of its intro ("Click “Open in” to move this page
to a full window, or ⌘W to close"), from src/zen/little-window/
(ZenLittleWindow.sys.mjs, ZenLittleWindowChrome.mjs, zen-little-window.css)
and locales/en-US/browser/browser/zen-general.ftl at commit 615c4b77 of the
dev branch. None of Zen's code, CSS or icons is copied: the window is
written in Swift with Lun's own colours, symbols and motion, and is called
Small Window where Zen's says Little Zen.

### Paintings on the changelog

In the public domain (the painters died long ago), from Wikimedia Commons,
as lunbrowser.com shows them: 900 px wide, as WebP (JPEG where noted), kept in WhatsNew/ for
lunbrowser.com/changelog. The app doesn't carry them.

- `balke-moonlight-900.webp`: The North Cape by Moonlight, by Peder Balke, 1848, cropped.
  https://commons.wikimedia.org/wiki/File:Peder_Balke_-_The_North_Cape_by_Moonlight_-_2019.167.4_-_Metropolitan_Museum_of_Art.jpg
- `hertervig-coast-900.webp`: Coastal Landscape, by Lars Hertervig, 1855, cropped.
  https://commons.wikimedia.org/wiki/File:Lars_Hertervig_-_Coastal_Landscape_-_NG.M.02008_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `dahl-birch-900.webp`: Birch Tree in a Storm, by Johan Christian Dahl, 1849, cropped.
  https://commons.wikimedia.org/wiki/File:Johan_Christian_Dahl_-_Birch_Tree_in_a_Storm_-_MET_2009.400.32.jpg
- `baade-clouds-900.webp`: Cloud Study, by Knud Baade (1808–1879), cropped.
  https://commons.wikimedia.org/wiki/File:Knud_Baade_-_Cloud_Study_-_NG.M.02680_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `eckersberg-sunset-900.webp`: Sunset in the Mountains (Solnedgang på fjellet), by Johan Fredrik Eckersberg, 1865, cropped.
  https://commons.wikimedia.org/wiki/File:Johan_Fredrik_Eckersberg_-_Sunset_in_the_Mountains_-_NG.M.00478_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `kielland-peat-900.webp`: Peat Bog at Jæren (Torvmyr på Jæren), by Kitty Kielland, 1901, cropped.
  https://commons.wikimedia.org/wiki/File:Kitty_Kielland_-_Peat_Bog_at_J%C3%A6ren_-_NMK.2017.0073_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `balke-vardohus-900.webp`: Vardøhus Fortress, by Peder Balke, about 1870, cropped.
  https://commons.wikimedia.org/wiki/File:Peder_Balke_-_Vard%C3%B8hus_Fortress_-_NG.M.01321_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `baade-winter-900.webp`: Winter, by Knud Baade, 1834, cropped.
  https://commons.wikimedia.org/wiki/File:Knud_Baade_-_Winter_-_NMK.2022.0384_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `skredsvig-snow-900.webp`: Snow, by Christian Skredsvig, 1901, cropped.
  https://commons.wikimedia.org/wiki/File:Christian_Skredsvig_-_Snow_-_NG.M.00855_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `gude-inlet-900.webp`: From the Inlet of Oslo (Innseilingen til Christiania), by Hans Gude, 1874, cropped.
  https://commons.wikimedia.org/wiki/File:Hans_Gude_-_From_the_Inlet_of_Oslo_-_NG.M.00262_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `balke-stetind-900.jpg`: Stetind in Fog, by Peder Balke, 1864, cropped (JPEG).
  https://commons.wikimedia.org/wiki/File:Peder_Balke_-_Stetind_in_Fog_-_NG.M.03335_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `hertervig-borgoya-900.webp`: Island Borgøya, by Lars Hertervig, 1867, cropped.
  https://commons.wikimedia.org/wiki/File:Lars_Hertervig_-_Island_Borgøya_-_NG.M.02890_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `astrup-moonlight-900.webp`: Mountain Farm in Moonlight (Seter i måneskinn), by Nikolai Astrup, cropped.
  https://commons.wikimedia.org/wiki/File:Bergen,_KODE_3,_Nikolai_Astrup-Seter_i_måneskinn_(cropped).jpg
- `astrup-kollen-900.webp`: The Fell (Kollen), by Nikolai Astrup, 1906, cropped.
  https://commons.wikimedia.org/wiki/File:Kollen_(The_Fell)_by_Nikolai_Astrup,_1906,_Bergen_Kunstmuseum.JPG
- `backer-blue-900.webp`: Blue Interior, by Harriet Backer, 1883, cropped.
  https://commons.wikimedia.org/wiki/File:Harriet_Backer_-_Blue_Interior_-_Google_Art_Project.jpg
- `balke-lighthouse-900.webp`: Lighthouse on the Norwegian Coast, by Peder Balke, about 1855.
  https://commons.wikimedia.org/wiki/File:Peder_Balke_-_Lighthouse_on_the_Norwegian_Coast_-_Google_Art_Project.jpg
- `backer-lamplight-900.webp`: Homework by Lamp Light, by Harriet Backer, 1890.
  https://commons.wikimedia.org/wiki/File:Harriet_Backer-Ved_lampelys.jpg
- `munch-winter-900.webp`: Winter, by Edvard Munch, 1899.
  https://commons.wikimedia.org/wiki/File:Edvard_Munch_-_Winter_-_NG.M.00570_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `fearnley-winter-900.webp`: Winter Landscape, by Thomas Fearnley, 1829.
  https://commons.wikimedia.org/wiki/File:Thomas_Fearnley_-_Vinterlandskap_(1829).jpg
- `dahl-sognefjord-900.webp`: Winter at the Sognefjord, by Johan Christian Dahl, 1827.
  https://commons.wikimedia.org/wiki/File:Johan_Christian_Dahl_-_Winter_at_the_Sognefjord_-_NG.M.03138_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `thaulow-river-900.webp`: Freezing River, by Frits Thaulow, about 1892.
  https://commons.wikimedia.org/wiki/File:Frits_Thaulow_-_Freezing_river_(c._1892).jpg
- `thaulow-aker-900.jpg`: Winter, Vestre Aker, by Frits Thaulow, 1886.
  https://commons.wikimedia.org/wiki/File:Frits_Thaulow_-_Vinter,_Vestre_Aker_-_NG.M.01137_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `nielsen-hvaler-900.jpg`: Evening at Hvaler, by Amaldus Nielsen, 1879.
  https://commons.wikimedia.org/wiki/File:Amaldus_Nielsen_-_Evening_at_Hvaler_-_NG.M.00324_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `sohlberg-akershus-900.webp`: Spring Evening, Akershus Fortress, by Harald Sohlberg, 1913, cropped.
  https://commons.wikimedia.org/wiki/File:Spring_Evening,_Akershus_Fortress_by_Harald_Sohlberg.jpg
- `kittelsen-sledge-900.webp`: Horse and Sledge in the Snow (Juletroll), by Theodor Kittelsen, 1907, cropped.
  https://commons.wikimedia.org/wiki/File:Theodor_Kittelsen_-_Juletroll_-_Horse_and_Sledge_in_the_Snow.jpg
- `thaulow-night-900.webp`: Night, by Frits Thaulow, 1880s, cropped.
  https://commons.wikimedia.org/wiki/File:Frits_Thaulow_-_Night_(1880s).jpg
- `munthe-evening-900.webp`: Winter Landscape in Evening Light (Winterlandschaft im Abendlicht), by Ludvig Munthe, before 1896, cropped.
  https://commons.wikimedia.org/wiki/File:Ludwig_Munthe_Winterlandschaft_im_Abendlicht.jpg
- `ekenaes-laundry-900.webp`: Laundry on the Ice (Klesvask på islagt vann), by Jahn Ekenæs, 1891, cropped.
  https://commons.wikimedia.org/wiki/File:Jahn_Ekenæs_-_Klesvask_på_islagt_vann_(1891).jpg
- `wentzel-evening-900.webp`: Winter Evening, by Gustav Wentzel, 1893, cropped.
  https://commons.wikimedia.org/wiki/File:Gustav_Wentzel_-_Winter_Evening_-_NG.M.00428_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `borgen-evening-900.webp`: Winter Evening, by Fredrik Borgen, 1893–1894, cropped.
  https://commons.wikimedia.org/wiki/File:Fredrik_Borgen_-_Winter_Evening_-_NG.M.00443_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `sohlberg-roros-900.jpg`: Street in Røros in Winter, by Harald Sohlberg, 1903.
  https://commons.wikimedia.org/wiki/File:Harald_Sohlberg_-_Street_in_R%C3%B8ros_in_Winter_-_NG.M.00882_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `jorde-christmas-900.jpg`: Christmas Party, by Lars Jorde, 1895–1896.
  https://commons.wikimedia.org/wiki/File:Lars_Jorde_-_Christmas_Party_-_NG.M.00475_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `hansteen-snow-900.jpg`: Drifting Snow, by Nils Hansteen, 1890.
  https://commons.wikimedia.org/wiki/File:Nils_Hansteen_-_Drifting_Snow_-_NG.M.00367_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `munthe-snow-900.jpg`: Wooded Landscape in Snow, by Ludvig Munthe, 1870.
  https://commons.wikimedia.org/wiki/File:Ludvig_Munthe_-_Wooded_Landscape_in_Snow_-_NG.M.03180_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `wentzel-thaw-900.jpg`: Thaw, by Gustav Wentzel, 1894.
  https://commons.wikimedia.org/wiki/File:Gustav_Wentzel_-_Thaw_-_NG.M.00444_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `sinding-reine-900.jpg`: View from Reine in Lofoten, by Otto Sinding, 1883.
  https://commons.wikimedia.org/wiki/File:Otto_Sinding_-_View_from_Reine_in_Lofoten_-_NG.M.00318_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `collett-mesna-900.jpg`: Spring at Mesna, by Frederik Collett, 1912.
  https://commons.wikimedia.org/wiki/File:Frederik_Collett_-_Spring_at_Mesna_-_NG.M.01443_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `eckersberg-valley-900.jpg`: Norwegian Valley, by Johan Fredrik Eckersberg, 1850.
  https://commons.wikimedia.org/wiki/File:Johan_Fredrik_Eckersberg_-_Norwegian_Valley_-_NG.M.01536_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `backer-einabu-900.jpg`: Interior from Einabu in Foldal, by Harriet Backer, 1920.
  https://commons.wikimedia.org/wiki/File:Harriet_Backer_-_Interior_from_Einabu_in_Foldal_-_NG.M.01993_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `ulfsten-harbour-900.jpg`: A Harbour of Refuge, by Nikolai Ulfsten, 1884.
  https://commons.wikimedia.org/wiki/File:Nikolai_Ulfsten_-_A_Harbour_of_Refuge_-_NG.M.00317_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `gloersen-vagsli-900.jpg`: Winter at Vågsli in Telemark, by Jacob Gløersen, 1900.
  https://commons.wikimedia.org/wiki/File:Jacob_Gl%C3%B8ersen_-_Winter_at_V%C3%A5gsli_in_Telemark_-_NG.M.02335_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `baade-moonlight-900.jpg`: Clouds in Moonlight, by Knud Baade, 1843.
  https://commons.wikimedia.org/wiki/File:Knud_Baade_-_Clouds_in_Moonlight_-_NG.M.02666_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `cappelen-holden-900.jpg`: Fra Holden, by August Cappelen, 1850.
  https://commons.wikimedia.org/wiki/File:August_Cappelen._Fra_Holden,_1850.jpg
- `kittelsen-road-900.webp`: Summer Landscape with Road, by Theodor Kittelsen, 1904, cropped.
  https://commons.wikimedia.org/wiki/File:Theodor_Kittelsen,_Sommarlandskap_med_v%C3%A4g_(1904).jpg
- `kittelsen-sprite-900.jpg`: The Water Sprite, by Theodor Kittelsen, 1887.
  https://commons.wikimedia.org/wiki/File:Theodor_Kittelsen_-_The_Water_Sprite_-_NG.K%26H.B.03202_-_National_Museum_of_Art,_Architecture_and_Design_(cropped).jpg
- `heyerdahl-mill-900.jpg`: The Old Mill, by Hans Heyerdahl, 1884.
  https://commons.wikimedia.org/wiki/File:Hans_Heyerdahl_-_The_old_Mill_-_NG.M.00851_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `krohg-leiv-900.jpg`: Leiv Eirikson Discovering America, by Christian Krohg, 1893.
  https://commons.wikimedia.org/wiki/File:Christian_Krohg_-_Leiv_Eirikson_discovering_America_-_NG.M.00558_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `backer-evening-900.jpg`: Evening, Interior, by Harriet Backer, 1890.
  https://commons.wikimedia.org/wiki/File:Harriet_Backer_-_Evening,_Interior_-_NG.M.02216_-_National_Museum_of_Art,_Architecture_and_Design.jpg
- `egedius-storm-900.jpg`: Approaching Storm, by Halfdan Egedius, 1896.
  https://commons.wikimedia.org/wiki/File:Halfdan_Egedius_-_Approaching_Storm_-_NG.M.00506_-_National_Museum_of_Art,_Architecture_and_Design.jpg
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

## Developer Tools: Lighthouse, Recorder and device toolbar (Sources/DevToolsShared)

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


## Developer Tools (Sources/DevToolsFull)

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

Changes: rewritten for WebKit and Lun; nothing of Chromium's code is
included as is.

### Lighthouse (Performance insights)

Copyright Google LLC. Apache License 2.0 (text below). The Performance
panel's insights use Lighthouse's cache-lifetime rules
(core/audits/byte-efficiency/uses-long-cache-ttl.js and
core/lib/cache-headers.js) and image-format savings ratios, in Swift.

---

### Apache License 2.0 (Lighthouse, chevrotain)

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

### MIT License (Mermaid)

```
The MIT License (MIT)

Copyright (c) 2014 - 2022 Knut Sveidqvist

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### ISC License (Lucide) and MIT License (Feather)

ISC License

Copyright (c) 2026 Lucide Icons and Contributors

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

---

The following Lucide icons are derived from the Feather project:

airplay, alert-circle, alert-octagon, alert-triangle, aperture, arrow-down-circle, arrow-down-left, arrow-down-right, arrow-down, arrow-left-circle, arrow-left, arrow-right-circle, arrow-right, arrow-up-circle, arrow-up-left, arrow-up-right, arrow-up, at-sign, calendar, cast, check, chevron-down, chevron-left, chevron-right, chevron-up, chevrons-down, chevrons-left, chevrons-right, chevrons-up, circle, clipboard, clock, code, columns, command, compass, corner-down-left, corner-down-right, corner-left-down, corner-left-up, corner-right-down, corner-right-up, corner-up-left, corner-up-right, crosshair, database, divide-circle, divide-square, dollar-sign, download, external-link, feather, frown, hash, headphones, help-circle, info, italic, key, layout, life-buoy, link-2, link, loader, lock, log-in, log-out, maximize, meh, minimize, minimize-2, minus-circle, minus-square, minus, monitor, moon, more-horizontal, more-vertical, move, music, navigation-2, navigation, octagon, pause-circle, percent, plus-circle, plus-square, plus, power, radio, rss, search, server, share, shopping-bag, sidebar, smartphone, smile, square, table-2, tablet, target, terminal, trash-2, trash, triangle, tv, type, upload, x-circle, x-octagon, x-square, x, zoom-in, zoom-out

The MIT License (MIT) (for the icons listed above)

Copyright (c) 2013-present Cole Bemis

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

### ISC License (d3)

```
Copyright 2010-2026 Mike Bostock

Permission to use, copy, modify, and/or distribute this software for any purpose
with or without fee is hereby granted, provided that the above copyright notice
and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH
REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND
FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT,
INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS
OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER
TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF
THIS SOFTWARE.
```

### BSD 3-Clause License (d3-sankey)

```
Copyright 2015, Mike Bostock
All rights reserved.

Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the following conditions are met:

* Redistributions of source code must retain the above copyright notice, this
  list of conditions and the following disclaimer.

* Redistributions in binary form must reproduce the above copyright notice,
  this list of conditions and the following disclaimer in the documentation
  and/or other materials provided with the distribution.

* Neither the name of the author nor the names of contributors may be used to
  endorse or promote products derived from this software without specific prior
  written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

### Eclipse Public License 2.0 (elkjs)

```
# Eclipse Public License - v 2.0

THE ACCOMPANYING PROGRAM IS PROVIDED UNDER THE TERMS OF THIS ECLIPSE
PUBLIC LICENSE (“AGREEMENT”). ANY USE, REPRODUCTION OR DISTRIBUTION OF
THE PROGRAM CONSTITUTES RECIPIENT'S ACCEPTANCE OF THIS AGREEMENT.

## 1. DEFINITIONS

“Contribution” means:

-   a\) in the case of the initial Contributor, the initial content
    Distributed under this Agreement, and
-   b\) in the case of each subsequent Contributor:
    -   i\) changes to the Program, and
    -   ii\) additions to the Program;

    where such changes and/or additions to the Program originate from
    and are Distributed by that particular Contributor. A Contribution
    “originates” from a Contributor if it was added to the Program by
    such Contributor itself or anyone acting on such Contributor's
    behalf. Contributions do not include changes or additions to the
    Program that are not Modified Works.

“Contributor” means any person or entity that Distributes the Program.

“Licensed Patents” mean patent claims licensable by a Contributor which
are necessarily infringed by the use or sale of its Contribution alone
or when combined with the Program.

“Program” means the Contributions Distributed in accordance with this
Agreement.

“Recipient” means anyone who receives the Program under this Agreement
or any Secondary License (as applicable), including Contributors.

“Derivative Works” shall mean any work, whether in Source Code or other
form, that is based on (or derived from) the Program and for which the
editorial revisions, annotations, elaborations, or other modifications
represent, as a whole, an original work of authorship.

“Modified Works” shall mean any work in Source Code or other form that
results from an addition to, deletion from, or modification of the
contents of the Program, including, for purposes of clarity any new file
in Source Code form that contains any contents of the Program. Modified
Works shall not include works that contain only declarations,
interfaces, types, classes, structures, or files of the Program solely
in each case in order to link to, bind by name, or subclass the Program
or Modified Works thereof.

“Distribute” means the acts of a) distributing or b) making available in
any manner that enables the transfer of a copy.

“Source Code” means the form of a Program preferred for making
modifications, including but not limited to software source code,
documentation source, and configuration files.

“Secondary License” means either the GNU General Public License, Version
2.0, or any later versions of that license, including any exceptions or
additional permissions as identified by the initial Contributor.

## 2. GRANT OF RIGHTS

-   a\) Subject to the terms of this Agreement, each Contributor hereby
    grants Recipient a non-exclusive, worldwide, royalty-free copyright
    license to reproduce, prepare Derivative Works of, publicly display,
    publicly perform, Distribute and sublicense the Contribution of such
    Contributor, if any, and such Derivative Works.
-   b\) Subject to the terms of this Agreement, each Contributor hereby
    grants Recipient a non-exclusive, worldwide, royalty-free patent license
    under Licensed Patents to make, use, sell, offer to sell, import and
    otherwise transfer the Contribution of such Contributor, if any, in
    Source Code or other form. This patent license shall apply to the
    combination of the Contribution and the Program if, at the time the
    Contribution is added by the Contributor, such addition of the
    Contribution causes such combination to be covered by the
    Licensed Patents. The patent license shall not apply to any other
    combinations which include the Contribution. No hardware per se is
    licensed hereunder.
-   c\) Recipient understands that although each Contributor grants the
    licenses to its Contributions set forth herein, no assurances are
    provided by any Contributor that the Program does not infringe the
    patent or other intellectual property rights of any other entity. Each
    Contributor disclaims any liability to Recipient for claims brought by
    any other entity based on infringement of intellectual property rights
    or otherwise. As a condition to exercising the rights and licenses
    granted hereunder, each Recipient hereby assumes sole responsibility to
    secure any other intellectual property rights needed, if any. For
    example, if a third party patent license is required to allow Recipient
    to Distribute the Program, it is Recipient's responsibility to acquire
    that license before distributing the Program.
-   d\) Each Contributor represents that to its knowledge it has sufficient
    copyright rights in its Contribution, if any, to grant the copyright
    license set forth in this Agreement.
-   e\) Notwithstanding the terms of any Secondary License, no Contributor
    makes additional grants to any Recipient (other than those set forth in
    this Agreement) as a result of such Recipient's receipt of the Program
    under the terms of a Secondary License (if permitted under the terms of
    Section 3).

## 3. REQUIREMENTS

3.1 If a Contributor Distributes the Program in any form, then:

-   a\) the Program must also be made available as Source Code, in accordance
    with section 3.2, and the Contributor must accompany the Program with a
    statement that the Source Code for the Program is available under this
    Agreement, and informs Recipients how to obtain it in a reasonable
    manner on or through a medium customarily used for software exchange;
    and
-   b\) the Contributor may Distribute the Program under a license different
    than this Agreement, provided that such license:
    -   i\) effectively disclaims on behalf of all other Contributors all
        warranties and conditions, express and implied, including warranties or
        conditions of title and non-infringement, and implied warranties or
        conditions of merchantability and fitness for a particular purpose;
    -   ii\) effectively excludes on behalf of all other Contributors all
        liability for damages, including direct, indirect, special, incidental
        and consequential damages, such as lost profits;
    -   iii\) does not attempt to limit or alter the recipients' rights in the
        Source Code under section 3.2; and
    -   iv\) requires any subsequent distribution of the Program by any party to
        be under a license that satisfies the requirements of this section 3.

3.2 When the Program is Distributed as Source Code:

-   a\) it must be made available under this Agreement, or if the Program (i)
    is combined with other material in a separate file or files made
    available under a Secondary License, and (ii) the initial Contributor
    attached to the Source Code the notice described in Exhibit A of this
    Agreement, then the Program may be made available under the terms of
    such Secondary Licenses, and
-   b\) a copy of this Agreement must be included with each copy of
    the Program.

3.3 Contributors may not remove or alter any copyright, patent,
trademark, attribution notices, disclaimers of warranty, or limitations
of liability (‘notices’) contained within the Program from any copy of
the Program which they Distribute, provided that Contributors may add
their own appropriate notices.

## 4. COMMERCIAL DISTRIBUTION

Commercial distributors of software may accept certain responsibilities
with respect to end users, business partners and the like. While this
license is intended to facilitate the commercial use of the Program, the
Contributor who includes the Program in a commercial product offering
should do so in a manner which does not create potential liability for
other Contributors. Therefore, if a Contributor includes the Program in
a commercial product offering, such Contributor (“Commercial
Contributor”) hereby agrees to defend and indemnify every other
Contributor (“Indemnified Contributor”) against any losses, damages and
costs (collectively “Losses”) arising from claims, lawsuits and other
legal actions brought by a third party against the Indemnified
Contributor to the extent caused by the acts or omissions of such
Commercial Contributor in connection with its distribution of the
Program in a commercial product offering. The obligations in this
section do not apply to any claims or Losses relating to any actual or
alleged intellectual property infringement. In order to qualify, an
Indemnified Contributor must: a) promptly notify the Commercial
Contributor in writing of such claim, and b) allow the Commercial
Contributor to control, and cooperate with the Commercial Contributor
in, the defense and any related settlement negotiations. The Indemnified
Contributor may participate in any such claim at its own expense.

For example, a Contributor might include the Program in a commercial
product offering, Product X. That Contributor is then a Commercial
Contributor. If that Commercial Contributor then makes performance
claims, or offers warranties related to Product X, those performance
claims and warranties are such Commercial Contributor's responsibility
alone. Under this section, the Commercial Contributor would have to
defend claims against the other Contributors related to those
performance claims and warranties, and if a court requires any other
Contributor to pay any damages as a result, the Commercial Contributor
must pay those damages.

## 5. NO WARRANTY {#warranty}

EXCEPT AS EXPRESSLY SET FORTH IN THIS AGREEMENT, AND TO THE EXTENT
PERMITTED BY APPLICABLE LAW, THE PROGRAM IS PROVIDED ON AN “AS IS”
BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, EITHER EXPRESS OR
IMPLIED INCLUDING, WITHOUT LIMITATION, ANY WARRANTIES OR CONDITIONS OF
TITLE, NON-INFRINGEMENT, MERCHANTABILITY OR FITNESS FOR A PARTICULAR
PURPOSE. Each Recipient is solely responsible for determining the
appropriateness of using and distributing the Program and assumes all
risks associated with its exercise of rights under this Agreement,
including but not limited to the risks and costs of program errors,
compliance with applicable laws, damage to or loss of data, programs or
equipment, and unavailability or interruption of operations.

## 6. DISCLAIMER OF LIABILITY {#disclaimer}

EXCEPT AS EXPRESSLY SET FORTH IN THIS AGREEMENT, AND TO THE EXTENT
PERMITTED BY APPLICABLE LAW, NEITHER RECIPIENT NOR ANY CONTRIBUTORS
SHALL HAVE ANY LIABILITY FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING WITHOUT LIMITATION LOST
PROFITS), HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
ARISING IN ANY WAY OUT OF THE USE OR DISTRIBUTION OF THE PROGRAM OR THE
EXERCISE OF ANY RIGHTS GRANTED HEREUNDER, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGES.

## 7. GENERAL

If any provision of this Agreement is invalid or unenforceable under
applicable law, it shall not affect the validity or enforceability of
the remainder of the terms of this Agreement, and without further action
by the parties hereto, such provision shall be reformed to the minimum
extent necessary to make such provision valid and enforceable.

If Recipient institutes patent litigation against any entity (including
a cross-claim or counterclaim in a lawsuit) alleging that the Program
itself (excluding combinations of the Program with other software or
hardware) infringes such Recipient's patent(s), then such Recipient's
rights granted under Section 2(b) shall terminate as of the date such
litigation is filed.

All Recipient's rights under this Agreement shall terminate if it fails
to comply with any of the material terms or conditions of this Agreement
and does not cure such failure in a reasonable period of time after
becoming aware of such noncompliance. If all Recipient's rights under
this Agreement terminate, Recipient agrees to cease use and distribution
of the Program as soon as reasonably practicable. However, Recipient's
obligations under this Agreement and any licenses granted by Recipient
relating to the Program shall continue and survive.

Everyone is permitted to copy and distribute copies of this Agreement,
but in order to avoid inconsistency the Agreement is copyrighted and may
only be modified in the following manner. The Agreement Steward reserves
the right to publish new versions (including revisions) of this
Agreement from time to time. No one other than the Agreement Steward has
the right to modify this Agreement. The Eclipse Foundation is the
initial Agreement Steward. The Eclipse Foundation may assign the
responsibility to serve as the Agreement Steward to a suitable separate
entity. Each new version of the Agreement will be given a distinguishing
version number. The Program (including Contributions) may always be
Distributed subject to the version of the Agreement under which it was
received. In addition, after a new version of the Agreement is
published, Contributor may elect to Distribute the Program (including
its Contributions) under the new version.

Except as expressly stated in Sections 2(a) and 2(b) above, Recipient
receives no rights or licenses to the intellectual property of any
Contributor under this Agreement, whether expressly, by implication,
estoppel or otherwise. All rights in the Program not expressly granted
under this Agreement are reserved. Nothing in this Agreement is intended
to be enforceable by any entity that is not a Contributor or Recipient.
No third-party beneficiary rights are created under this Agreement.

## Exhibit A – Form of Secondary Licenses Notice {#exhibit-a}

“This Source Code may also be made available under the following
Secondary Licenses when the conditions for such availability set forth
in the Eclipse Public License, v. 2.0 are satisfied: GNU General Public License v3.0 or later”

> Simply including a copy of this Agreement, including this Exhibit A is
> not sufficient to license the Source Code under Secondary Licenses.
>
> If it is not possible or desirable to put the notice in a particular
> file, then You may include the notice in a location (such as a LICENSE
> file in a relevant directory) where a recipient would be likely to
> look for such a notice.
>
> You may add additional accurate notices of copyright ownership.
```

### Mozilla Public License 2.0 (autoconsent, Zen browser, DOMPurify)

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
