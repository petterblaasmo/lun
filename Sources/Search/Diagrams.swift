import WebKit

// A markdown file's ```mermaid blocks, drawn as diagrams in reading mode.
//
// Mermaid (github.com/mermaid-js/mermaid, MIT) is in the app as published on
// npm (Mermaid/ in the repository, scripts/mermaid.sh), so nothing is fetched
// while Lun runs. It is big, 5.5 MB of script, so the app carries it packed
// (1.2 MB, build.sh), and it is unpacked and run only for a reading page that
// has a mermaid block, in a world of its own: the page's scripts never see
// it, and it never sees Lun's.
//
// Mermaid runs at its strict level: the labels go through its own sanitizer,
// and a diagram's links and click handlers are dropped. A block it can't
// read stays as the code it was.

enum Diagrams {
    @MainActor static let world = WKContentWorld.world(name: "Lun Diagrams")

    /// As build.sh packs it into the app, and as it is in the repository.
    nonisolated static let packedName = "mermaid.js.lzma"
    nonisolated static let plainName = "mermaid.js"

    /// Where the vendored file is: in the app, where build.sh puts it. A
    /// debug build run out of the build folder (swift test) has no bundle
    /// around it and reads the checkout's own.
    nonisolated static let folder: URL? = {
        var places = [Bundle.main.resourceURL?.appendingPathComponent("Mermaid")]
        #if DEBUG
        places.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Mermaid"))
        #endif
        return places.compactMap { $0 }.first { place in
            [packedName, plainName].contains {
                FileManager.default.fileExists(atPath: place.appendingPathComponent($0).path)
            }
        }
    }()

    /// Mermaid's script; nil in a copy of Lun without Mermaid/, whose blocks
    /// then stay code. Read each time a page needs it and never kept: held
    /// on to, one diagram cost 5.5 MB until Lun quit. Unpacking takes about
    /// 45 ms (M-series), so it is asked for off the main thread.
    nonisolated static func library(in folder: URL? = Diagrams.folder) -> String? {
        guard let folder else { return nil }
        if let packed = try? Data(contentsOf: folder.appendingPathComponent(packedName)) {
            return (try? (packed as NSData).decompressed(using: .lzma)).flatMap { String(data: $0 as Data, encoding: .utf8) }
        }
        return try? String(contentsOf: folder.appendingPathComponent(plainName), encoding: .utf8)
    }

    /// Whether Markdown.page's HTML has a block to draw.
    static func wanted(_ html: String) -> Bool { html.contains("<code class=\"language-mermaid\">") }

    /// Draws the reading page's mermaid blocks; `done` gets how many were
    /// drawn. The library is run as a script, not a function body: its
    /// top-level `var` has to land on the world's global object.
    @MainActor static func draw(in web: WKWebView, _ done: @escaping (Int) -> Void = { _ in }) {
        guard folder != nil else { return done(0) }
        web.callAsyncJavaScript("return typeof mermaid !== 'undefined';", arguments: [:], in: nil, in: world) { [weak web] loaded in
            guard let web else { return done(0) }
            let render = {
                web.callAsyncJavaScript(script, arguments: ["looks": looks], in: nil, in: world) { result in
                    done((try? result.get()) as? Int ?? 0)
                }
            }
            if (try? loaded.get()) as? Bool == true { return render() }
            Task { [weak web] in
                let script = await Task.detached(priority: .userInitiated) { library().map { $0 + "\n;0" } }.value
                // Let go of while the page was closed, or a file that
                // wouldn't unpack: nothing drawn, the blocks stay code.
                guard let web, let script else { return done(0) }
                web.evaluateJavaScript(script, in: nil, in: world) { _ in render() }
            }
        }
    }

    /// The reading page's colours in each look (Reader.sheet: --r-ground,
    /// --r-ink, --r-aside, --r-rule), written out because Mermaid works its
    /// shades out from a colour and can't from a CSS variable. The wash is
    /// the ink at 7% over the ground, as Palette.wash is over the window.
    static let looks: [String: [String: String]] = [
        "light": ["ground": "#ffffff", "ink": "#171717", "muted": "#555555", "rule": "#e8e8e8", "wash": "#efefef"],
        "dark": ["ground": "#1c1c1c", "ink": "#e0e0e0", "muted": "#a8a8a8", "rule": "#333333", "wash": "#2a2a2a"],
    ]

    /// Each block drawn twice, light and dark, both kept: the sheet shows
    /// the one the reading page wears (Reader.sheet), so changing its look
    /// in the corner, or the window's, needs nothing drawn again. Warm
    /// paper shows the light one, let through onto the paper by the sheet.
    ///
    /// In Lun's greys, not Mermaid's lavender: Mermaid's plain theme with
    /// every colour it would pick for itself given one of the page's. Text
    /// and lines in the ink, a box's edge muted, its fill the wash, a label
    /// on a line on the ground. Where a kind of chart needs several colours
    /// apart (a pie, a mindmap's branches, a git graph's), they are steps of
    /// the ink over the ground.
    static let script = """
    if (typeof mermaid === 'undefined') return 0;
    var font = '-apple-system, BlinkMacSystemFont, sans-serif';
    function rgb(c) { return [1, 3, 5].map(function (k) { return parseInt(c.substr(k, 2), 16); }); }
    function mix(c, part) {
      var ink = rgb(c.ink), ground = rgb(c.ground);
      return '#' + ink.map(function (v, k) {
        return Math.round(v * part + ground[k] * (1 - part)).toString(16).padStart(2, '0');
      }).join('');
    }
    function theme(look) {
      var c = looks[look];
      var v = {
        darkMode: look === 'dark', fontFamily: font, fontSize: '15px', useGradient: false, dropShadow: 'none',
        background: c.ground,
        primaryColor: c.wash, secondaryColor: c.wash, tertiaryColor: c.wash, mainBkg: c.wash, nodeBkg: c.wash,
        primaryBorderColor: c.muted, secondaryBorderColor: c.muted, tertiaryBorderColor: c.muted, nodeBorder: c.muted,
        primaryTextColor: c.ink, secondaryTextColor: c.ink, tertiaryTextColor: c.ink,
        textColor: c.ink, nodeTextColor: c.ink, titleColor: c.ink,
        lineColor: c.ink, arrowheadColor: c.ink, defaultLinkColor: c.ink,
        edgeLabelBackground: c.ground, relationLabelBackground: c.ground, labelBackgroundColor: c.ground,
        clusterBkg: mix(c, 0.035), clusterBorder: c.rule,
        noteBkgColor: c.wash, noteBorderColor: c.muted, noteTextColor: c.ink,
        actorBkg: c.wash, actorBorder: c.muted, actorTextColor: c.ink, actorLineColor: c.muted,
        signalColor: c.ink, signalTextColor: c.ink, labelBoxBkgColor: c.wash, labelBoxBorderColor: c.muted,
        labelTextColor: c.ink, loopTextColor: c.ink,
        activationBkgColor: c.wash, activationBorderColor: c.muted, sequenceNumberColor: c.ground,
        sectionBkgColor: c.wash, altSectionBkgColor: c.ground, sectionBkgColor2: c.wash, excludeBkgColor: c.wash,
        taskBkgColor: c.wash, taskBorderColor: c.muted, taskTextColor: c.ink, taskTextLightColor: c.ink,
        taskTextDarkColor: c.ink, taskTextOutsideColor: c.ink, taskTextClickableColor: c.ink,
        activeTaskBkgColor: mix(c, 0.18), activeTaskBorderColor: c.ink,
        doneTaskBkgColor: c.rule, doneTaskBorderColor: c.muted,
        critBkgColor: mix(c, 0.3), critBorderColor: c.ink, todayLineColor: c.ink, vertLineColor: c.muted, gridColor: c.rule,
        pieStrokeColor: c.ground, pieOuterStrokeColor: c.muted, pieOpacity: '1',
        attributeBackgroundColorOdd: c.ground, attributeBackgroundColorEven: c.wash,
        branchLabelColor: c.ink, tagLabelBackground: c.wash, tagBorder: c.muted,
        commitLabelBackground: c.wash, commitLabelColor: c.ink,
        xyChart: { plotColorPalette: [c.ink, c.muted, mix(c, 0.45), mix(c, 0.25)].join(',') }
      };
      for (var k = 0; k < 12; k++) {
        var step = mix(c, 0.07 + k * 0.025);
        v['pie' + (k + 1)] = step;
        v['cScale' + k] = step;
        v['cScalePeer' + k] = c.muted;
        v['cScaleLabel' + k] = c.ink;
      }
      for (var g = 0; g < 8; g++) {
        var part = 0.75 - g * 0.06;
        v['git' + g] = mix(c, part);
        v['gitBranchLabel' + g] = part > 0.5 ? c.ground : c.ink;
      }
      return v;
    }
    var blocks = document.querySelectorAll('#office-reader pre > code.language-mermaid');
    var drawn = 0;
    for (var i = 0; i < blocks.length; i++) {
      var pre = blocks[i].parentNode;
      var source = blocks[i].textContent;
      var figure = document.createElement('figure');
      figure.className = 'office-diagram';
      try {
        var names = ['light', 'dark'];
        for (var j = 0; j < names.length; j++) {
          mermaid.initialize({
            startOnLoad: false, securityLevel: 'strict', suppressErrorRendering: true,
            theme: 'base', themeVariables: theme(names[j]), fontFamily: font
          });
          var out = await mermaid.render('office-diagram-' + i + '-' + names[j], source);
          var one = document.createElement('div');
          one.className = 'office-diagram-' + names[j];
          one.innerHTML = out.svg;
          figure.appendChild(one);
        }
      } catch (e) {
        continue;
      }
      pre.replaceWith(figure);
      drawn++;
    }
    return drawn;
    """
}
