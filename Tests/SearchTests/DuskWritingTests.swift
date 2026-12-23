import AppKit
import WebKit
import XCTest
@testable import Search

/// Writing in a page Darken This Site has darkened (#1750). WebKit writes
/// the colour it computes onto the writing when two lines are joined, a
/// list is made or something is pasted, and onto what is copied. That was
/// Lun's light twin: an email went out light grey, on the reader's white
/// page. Whatever is done here must leave the same markup as it does with
/// the page not darkened. Made-up pages, never on screen, and a clipboard
/// of the test's own in place of the Mac's.
@MainActor
final class DuskWritingTests: XCTestCase {
    private var web: WKWebView!
    private var window: NSWindow!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), configuration: configuration)
        window = NSWindow(contentRect: web.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = web
    }

    override func tearDown() async throws {
        window.contentView = nil
        window.close()
        web = nil
        window = nil
    }

    // MARK: - the page

    /// Dark on nothing: turned over in a darkened page, whichever way.
    private static let icon = "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='20' height='20'%3E%3Ccircle cx='10' cy='10' r='8'/%3E%3C/svg%3E"

    private nonisolated static let lines = "one<div>two</div><blockquote style=\"color:#0000ff\">three</blockquote><div>four</div>"

    /// What is done, from what, where, and what is typed after it.
    private struct Edit {
        let name: String
        var from = lines
        let does: String
        var then: String?
    }

    private static func command(_ name: String, _ value: String = "null") -> String {
        "document.execCommand('\(name)', false, \(value));"
    }

    private static let edits: [Edit] = [
        Edit(name: "⌫ joins two lines", does: "s.collapse(e.children[0].firstChild, 0);" + command("delete"), then: "x"),
        Edit(name: "⌫ joins a line to a quote", does: "s.collapse(e.children[2].firstChild, 0);" + command("delete")),
        Edit(name: "⌦ joins two lines", does: "s.collapse(e.children[0].firstChild, 3);" + command("forwardDelete")),
        Edit(name: "⌫ joins a line to a heading", from: "<h2>head</h2><div>two</div>",
             does: "s.collapse(e.children[1].firstChild, 0);" + command("delete")),
        Edit(name: "⌫ joins a line in a class's colours", from: "<div>one</div><pre>two</pre>",
             does: "s.collapse(e.children[1].firstChild, 0);" + command("delete")),
        Edit(name: "typing over two lines", does: "s.setBaseAndExtent(e.firstChild, 1, e.children[0].firstChild, 2);" + command("insertText", "'new'")),
        Edit(name: "a list", does: "s.selectAllChildren(e);" + command("insertUnorderedList")),
        Edit(name: "a list taken off", from: "<ul><li>a</li><li>b</li></ul>", does: "s.selectAllChildren(e);" + command("insertUnorderedList")),
        Edit(name: "Return out of a list, a <font> and a caret's colour", from: "<ul><li>a</li><li><br></li></ul>",
             does: "s.collapse(e.firstChild.children[1], 0);" + command("insertParagraph"), then: "x"),
        Edit(name: "Return at the end of a line", does: "s.collapse(e.children[0].firstChild, 3);" + command("insertParagraph"), then: "x"),
        Edit(name: "a script's HTML, a colour from another site in it",
             does: "s.collapse(e.children[0].firstChild, 1);" + command("insertHTML", "'<b>new</b> <i style=\"color: oklch(0.6 0.2 25)\">red</i>'")),
        Edit(name: "a picked colour deleted and typed again", from: "a <span style=\"color:#0000ff\">blue</span> c",
             does: "s.selectAllChildren(e.children[0]);" + command("delete"), then: "x"),
        Edit(name: "a picked colour typed over", from: "a <span style=\"color:#0000ff\">blue</span> c",
             does: "s.selectAllChildren(e.children[0]);" + command("insertText", "'new'"), then: "x"),
        Edit(name: "white picked", does: command("styleWithCSS", "true") + "s.selectAllChildren(e.children[0]);" + command("foreColor", "'#ffffff'")),
        Edit(name: "red picked, as <font>", does: "s.selectAllChildren(e.children[0]);" + command("foreColor", "'#ff0000'")),
        Edit(name: "a highlight, joined", from: "<div>one</div><div style=\"background-color:#ffff00\">two</div>",
             does: "s.collapse(e.children[1].firstChild, 0);" + command("delete")),
        Edit(name: "a join undone", does: "s.collapse(e.children[0].firstChild, 0);" + command("delete") + command("undo")),
        Edit(name: "a join undone and done again", does: "s.collapse(e.children[0].firstChild, 0);" + command("delete") + command("undo") + command("redo"))
    ]

    private func open(_ css: String) async throws {
        web.loadHTMLString("""
        <!doctype html><style>body { background: #fff; font: 14px Arial } \(css)</style>
        <p id=art>Read <span class=q>this</span> <img width=20 height=20 src="\(Self.icon)"></p><div id=e class=box contenteditable></div>
        """, baseURL: URL(string: "https://mail.example/"))
        try await until("document.readyState === 'complete' && !!document.getElementById('e')")
        guard try await js("CSS.supports('color', 'oklch(from red l c h)')") as? Bool == true else {
            throw XCTSkip("no relative colours in this WebKit: the filter, which changes no colour, does the darkening")
        }
    }

    private func darken() async throws {
        let before = try await ink()
        // In Lun's own world, as Tab.arm has it.
        _ = try await web.evaluateJavaScript(Dusk.shared.forced(for: "mail.example", true) + "; true", in: nil, contentWorld: Web.world)
        for _ in 0..<200 {
            if try await ink() != before { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("the writing was never darkened")
    }

    private func ink() async throws -> String {
        let colour = try await js("getComputedStyle(document.getElementById('e')).color") as? String
        return try XCTUnwrap(colour)
    }

    private func js(_ script: String) async throws -> Any? { try await web.evaluateJavaScript(script) }

    private func until(_ condition: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<200 {
            if try await js(condition) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("never: \(condition)", file: file, line: line)
        throw CancellationError()
    }

    /// The box's markup after an edit, and after what is typed next, without
    /// the marks of Lun's own that carry no colour. A box of its own for
    /// each, so undo reaches no further than the edit.
    private func markup(after edit: Edit) async throws -> [String] {
        let from = String(data: try JSONEncoder().encode(edit.from), encoding: .utf8)!
        var left = [try await js("""
        (function () {
          var old = document.getElementById('e'), e = old.cloneNode(false), s = getSelection();
          document.activeElement.blur();
          document.execCommand('styleWithCSS', false, false);
          old.replaceWith(e);
          e.innerHTML = \(from);
          e.focus();
          \(edit.does)
          return e.innerHTML;
        })()
        """) as? String ?? "none"]
        if let then = edit.then {
            left.append(try await js("document.execCommand('insertText', false, '\(then)'); document.getElementById('e').innerHTML") as? String ?? "none")
        }
        return left.map { $0.replacingOccurrences(of: " data-office-dusk-style=\"[0-9]+\"", with: "", options: .regularExpression) }
    }

    private func checkEveryEdit(_ css: String) async throws {
        try await open(css)
        var plain: [[String]] = []
        for edit in Self.edits { plain.append(try await markup(after: edit)) }
        try await darken()
        for (edit, expected) in zip(Self.edits, plain) {
            let written = try await markup(after: edit)
            XCTAssertEqual(written, expected, edit.name)
        }
    }

    // MARK: - tests

    func testAnEditWritesWhatItWouldNotDarkened() async throws {
        try await checkEveryEdit(".box { color: #222 } pre { color: #500050; background: #f4f4f4 } li { color: #333 }")
    }

    /// A box that names no colour gets the dark scheme's, plain white.
    func testABoxWithNoColourOfItsOwn() async throws {
        try await checkEveryEdit("")
    }

    /// The colours are back before anything is drawn, whether the edit was
    /// made or the page refused it, and typing never sets them aside.
    func testTheDarkColoursComeBack() async throws {
        try await open(".box { color: #222 }")
        try await darken()
        let dark = try await ink()
        let during = try await js("""
        (function () {
          var e = document.getElementById('e'), s = getSelection(), read = function () { return getComputedStyle(e).color; };
          e.innerHTML = 'one<div>two</div>';
          e.focus();
          s.collapse(e.children[0].firstChild, 1);
          document.execCommand('insertText', false, 'x');
          var typing = read();
          e.addEventListener('beforeinput', function (event) { event.preventDefault(); }, { once: true });
          s.collapse(e.children[0].firstChild, 0);
          document.execCommand('delete');
          return [typing, read(), e.innerHTML];
        })()
        """) as? [String]
        XCTAssertEqual(during?.first, dark, "a letter typed in a word")
        XCTAssertEqual(during?.dropFirst().first, "rgb(34, 34, 34)", "set aside for an edit")
        XCTAssertEqual(during?.last, "one<div>txwo</div>", "refused by the page")
        try await until("getComputedStyle(document.getElementById('e')).color === '\(dark)'")
    }

    /// A document written anew, as some editors write their frame's, loses
    /// every listener on it, and Lun's are put back.
    func testADocumentWrittenAnewIsStillHeard() async throws {
        try await open(".box { color: #222 }")
        try await darken()
        _ = try await js("""
        document.open();
        document.write('<!doctype html><style>body { background: #fff } .box { color: #222 }</style><div id=e class=box contenteditable>one<div>two</div></div>');
        document.close(); true
        """)
        try await until("getComputedStyle(document.getElementById('e')).color.indexOf('oklch') === 0")
        // Looked for once a second.
        try await Task.sleep(for: .milliseconds(1500))
        let joined = try await js("""
        (function () {
          var e = document.getElementById('e');
          e.focus();
          getSelection().collapse(e.children[0].firstChild, 0);
          document.execCommand('delete');
          return e.innerHTML;
        })()
        """) as? String
        XCTAssertEqual(joined, "onetwo")
    }

    /// Copied from a darkened page, by the menu's own Copy, and pasted into
    /// the box: the site's colours on the clipboard, and in the box.
    func testWhatIsCopiedHasTheSitesColours() async throws {
        let clipboard = OwnClipboard()
        defer { clipboard.release() }
        try await open(".box, #art { color: #222 } .q { color: #500050; background: #f4f4f4 }")
        try await darken()
        let dark = try await ink()
        let html = try await copied(to: clipboard)
        XCTAssertTrue(html.contains("color: rgb(34, 34, 34)") && html.contains("rgb(80, 0, 80)"), html)
        XCTAssertFalse(html.contains("oklch") || html.contains("transition") || html.contains("filter"), "nothing of Lun's goes along: \(html)")
        try await until("getComputedStyle(document.getElementById('e')).color === '\(dark)'")

        _ = try await js("var e = document.getElementById('e'); e.innerHTML = 'one<div>two</div>'; e.focus(); getSelection().collapse(e.children[0].firstChild, 1)")
        web.perform(NSSelectorFromString("paste:"), with: nil)
        try await until("document.getElementById('e').textContent.indexOf('this') > 0")
        let pasted = try await js("document.getElementById('e').innerHTML") as? String ?? ""
        XCTAssertFalse(pasted.contains("oklch") || pasted.contains("color"), "it looks the same without: \(pasted)")
    }

    /// Where the filter does the darkening (before macOS 15, or a page the
    /// colours gave up on), a picture isn't copied turned over.
    func testAPictureIsNotCopiedTurnedOver() async throws {
        let clipboard = OwnClipboard()
        Store.settings.set("filter", forKey: "dusk.mode")
        defer {
            Store.settings.removeObject(forKey: "dusk.mode")
            clipboard.release()
        }
        try await open("")
        _ = try await web.evaluateJavaScript(Dusk.shared.forced(for: "mail.example", true) + "; true", in: nil, contentWorld: Web.world)
        let turned = "getComputedStyle(document.documentElement).filter.indexOf('invert') === 0"
        try await until(turned)
        let html = try await copied(to: clipboard)
        XCTAssertTrue(html.contains("<img"), html)
        XCTAssertFalse(html.contains("filter"), html)
        try await until(turned)
    }

    /// The article, copied by the menu's own Copy.
    private func copied(to clipboard: OwnClipboard) async throws -> String {
        window.makeFirstResponder(web)
        _ = try await js("getSelection().selectAllChildren(document.getElementById('art'))")
        web.perform(NSSelectorFromString("copy:"), with: nil)
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(50))
            if let html = clipboard.board.string(forType: .html), !html.isEmpty { return html }
        }
        return ""
    }
}

/// The clipboard WebKit copies to and pastes from in this process, in place
/// of the Mac's own: it asks AppKit for the general one by name.
@MainActor
private final class OwnClipboard {
    let board = NSPasteboard.withUniqueName()
    private let method = class_getClassMethod(NSPasteboard.self, NSSelectorFromString("pasteboardWithName:"))!
    private let original: IMP

    init() {
        original = method_getImplementation(method)
        typealias Named = @convention(c) (AnyObject, Selector, NSString) -> NSPasteboard
        let real = unsafeBitCast(original, to: Named.self), selector = method_getName(method), own = board.name.rawValue as NSString
        let answer: @convention(block) (AnyObject, NSString) -> NSPasteboard = { me, name in
            real(me, selector, name as String == NSPasteboard.Name.general.rawValue ? own : name)
        }
        method_setImplementation(method, imp_implementationWithBlock(answer))
    }

    func release() {
        method_setImplementation(method, original)
        board.releaseGlobally()
    }
}
