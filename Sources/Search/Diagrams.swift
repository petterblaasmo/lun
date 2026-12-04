import WebKit

// A markdown file's ```mermaid blocks, drawn as diagrams in reading mode.
//
// Mermaid (github.com/mermaid-js/mermaid, MIT) is in the app as published on
// npm (Mermaid/ in the repository, scripts/mermaid.sh), so nothing is fetched
// while Lun runs. It is big, a few megabytes of script, so it is read and run
// only for a reading page that has a mermaid block, in a world of its own:
// the page's scripts never see it, and it never sees Lun's.
//
// Mermaid runs at its strict level: the labels go through its own sanitizer,
// and a diagram's links and click handlers are dropped. A block it can't
// read stays as the code it was.

enum Diagrams {
    @MainActor static let world = WKContentWorld.world(name: "Lun Diagrams")

    /// The vendored file: in the app, where build.sh puts it. A debug build
    /// run out of the build folder (swift test) has no bundle around it and
    /// reads the checkout's own.
    static let folder: URL? = {
        var places = [Bundle.main.resourceURL?.appendingPathComponent("Mermaid")]
        #if DEBUG
        places.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Mermaid"))
        #endif
        return places.compactMap { $0 }.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("mermaid.js").path)
        }
    }()

    /// Mermaid's script, read the first time a page needs it; nil in a copy
    /// of Lun without Mermaid/, whose blocks then stay code.
    @MainActor static let library: String? = folder.flatMap {
        try? String(contentsOf: $0.appendingPathComponent("mermaid.js"), encoding: .utf8)
    }

    /// Whether Markdown.page's HTML has a block to draw.
    static func wanted(_ html: String) -> Bool { html.contains("<code class=\"language-mermaid\">") }

    /// Draws the reading page's mermaid blocks; `done` gets how many were
    /// drawn. The library is run as a script, not a function body: its
    /// top-level `var` has to land on the world's global object.
    @MainActor static func draw(in web: WKWebView, _ done: @escaping (Int) -> Void = { _ in }) {
        guard let library else { return done(0) }
        web.callAsyncJavaScript("return typeof mermaid !== 'undefined';", arguments: [:], in: nil, in: world) { [weak web] loaded in
            guard let web else { return done(0) }
            let render = {
                web.callAsyncJavaScript(script, arguments: [:], in: nil, in: world) { result in
                    done((try? result.get()) as? Int ?? 0)
                }
            }
            if (try? loaded.get()) as? Bool == true { return render() }
            web.evaluateJavaScript(library + "\n;0", in: nil, in: world) { _ in render() }
        }
    }

    /// Each block drawn twice, light and dark, both kept: the sheet shows
    /// the one the reading page wears (Reader.sheet), so changing its look
    /// in the corner, or the window's, needs nothing drawn again.
    static let script = """
    if (typeof mermaid === 'undefined') return 0;
    var blocks = document.querySelectorAll('#office-reader pre > code.language-mermaid');
    var drawn = 0;
    for (var i = 0; i < blocks.length; i++) {
      var pre = blocks[i].parentNode;
      var source = blocks[i].textContent;
      var figure = document.createElement('figure');
      figure.className = 'office-diagram';
      try {
        var looks = ['light', 'dark'];
        for (var j = 0; j < looks.length; j++) {
          mermaid.initialize({
            startOnLoad: false, securityLevel: 'strict', suppressErrorRendering: true,
            theme: looks[j] === 'dark' ? 'dark' : 'default',
            fontFamily: '-apple-system, BlinkMacSystemFont, sans-serif'
          });
          var out = await mermaid.render('office-diagram-' + i + '-' + looks[j], source);
          var one = document.createElement('div');
          one.className = 'office-diagram-' + looks[j];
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
