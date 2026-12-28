import AppKit
import WebKit

// Go to a selected address from the page's right-click menu, as Safari,
// Chrome and Dia have it: select "example.com" on a page, right-click, and
// Go to example.com is above Search with…, opening it in a new tab in front.
//
// WebKit's menu is made before any script could be asked what is selected,
// and Search with reads it only as the item is chosen (PageView.selected).
// An item named for the address has to know it as the menu opens, so each
// frame tells this app what is selected on the right-click itself, as
// ImageRelay tells it which picture: the message goes out before WebKit's
// menu does, on the same line, and arrives first.

final class SelectionRelay: NSObject, WKScriptMessageHandler {
    static let name = "officeSelection"
    static let shared = SelectionRelay()

    /// Every frame: its selection is its own, and one of another site can't
    /// be read from the page above it. Read as Search with reads it, so the
    /// two items are always about the same words.
    static let watch = """
    (function () {
      addEventListener('contextmenu', function (e) {
        // A right-click of yours only: a page can dispatch one itself.
        if (!e.isTrusted) return;
        var relay = window.webkit && webkit.messageHandlers && webkit.messageHandlers.officeSelection;
        if (!relay) return;
        var text = \(PageView.selected);
        // An address is short; a page selected whole isn't sent anywhere.
        relay.postMessage(text.length > \(SelectedAddress.longest) ? '' : text);
      }, true);
    })();
    """

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        (message.webView as? PageView)?.told = (message.body as? String ?? "", Date())
    }
}

extension PageView {
    /// Go to example.com, right above Search with, when the words selected
    /// where the right-click was are an address and nothing else.
    func addGoTo(to menu: NSMenu) {
        // As with a picture (PictureMenu.fresh): what an earlier right-click
        // told, whose menu the page kept away, isn't this one's.
        let kept = told
        told = nil
        guard onGoTo != nil, let kept, Date().timeIntervalSince(kept.at) < PictureMenu.fresh,
              let address = SelectedAddress.url(in: kept.text),
              let search = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierSearchWeb" })
        else { return }
        let item = NSMenuItem(title: SelectedAddress.title(for: address), action: #selector(goToSelection(_:)), keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier("SearchGoToSelection")
        item.target = self
        item.representedObject = address
        menu.insertItem(item, at: search)
    }

    @objc private func goToSelection(_ item: NSMenuItem) {
        if let address = item.representedObject as? URL { onGoTo?(address) }
    }
}

/// What a selection is as a place to go: the address it is, or nil.
enum SelectedAddress {
    /// Letters. More than this is a text, not an address.
    static let longest = 2048

    /// The address the selected words are, read as the address field reads
    /// what is typed (Address.url), once what a sentence puts around it is
    /// off (`bare`). All of it has to be the address: words with one among
    /// them give nothing, and are searched for as before.
    ///
    /// Only the web and this Mac's network, never mailto:, file: or
    /// javascript:, and never with a name and password in it, which can make
    /// one site look like another ("https://bank.example@evil.example").
    static func url(in selection: String) -> URL? {
        guard selection.count <= longest, let line = joined(selection) else { return nil }
        // Cut short by the page that shows it: a part of an address, which
        // would open, and be another page or none.
        guard !line.contains("\u{2026}"), !line.hasSuffix("...") else { return nil }
        let text = bare(line)
        guard !text.contains(where: \.isWhitespace), let url = Address.url(from: text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host()?.isEmpty == false,
              url.user() == nil, url.password() == nil, isMeant(text, url)
        else { return nil }
        return url
    }

    /// The selection on one line. An address a mail or a narrow column broke
    /// is put together again, but only where one is broken, beside a mark
    /// such as / or -, and never with a line that is an address itself: two
    /// lines that merely follow each other are not one address.
    private static func joined(_ selection: String) -> String? {
        let lines = selection.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard var whole = lines.first else { return nil }
        let marks = "/-_?&=%#+~"
        for line in lines.dropFirst() {
            guard let end = whole.last, let start = line.first, marks.contains(end) || marks.contains(start),
                  Address.url(from: line) == nil else { return nil }
            whole += line
        }
        return whole
    }

    /// Without what a sentence puts around an address. In front: quotes of
    /// any kind, a backtick, ( [ { < and blanks. Behind: those and their
    /// closing halves, and . , ; : ! ?. A closing bracket stays where the
    /// address opened it, as in en.wikipedia.org/wiki/Swift_(language).
    static func bare(_ text: String) -> String {
        let quotes = "\"'`\u{201C}\u{201D}\u{201E}\u{2018}\u{2019}\u{201A}\u{AB}\u{BB}\u{2039}\u{203A}"
        let opening: [Character: Character] = [")": "(", "]": "[", "}": "{", ">": "<"]
        var text = Substring(text)
        while let first = text.first, first.isWhitespace || quotes.contains(first) || opening.values.contains(first) { text.removeFirst() }
        while let last = text.last {
            let unopened = opening[last].map { open in
                text.filter { $0 == last }.count > text.filter { $0 == open }.count
            } ?? false
            guard unopened || last.isWhitespace || quotes.contains(last) || ".,;:!?([{<".contains(last) else { break }
            text.removeLast()
        }
        return String(text)
    }

    /// Whether it is an address in a text too, not only in the address field.
    /// There "file.swift" is a site, since somebody typed it to go there; on
    /// a page a dotted word is as often a file or a line of code: README.md,
    /// Node.js, main.py:42, list.map. So it has to be written as an address
    /// is, with its scheme, www. or a path, or be on this Mac's network (the
    /// only ones Address gives http), or end as macOS knows sites do. That
    /// leaves out .app and .dev, taken here in small letters: Safari.app is
    /// an app.
    private static func isMeant(_ text: String, _ url: URL) -> Bool {
        let host = text.prefix { !"/?#".contains($0) }
        if text.contains("://") || url.scheme == "http" || host.lowercased().hasPrefix("www.") { return true }
        if text.dropFirst(host.count).hasPrefix("/") { return true }
        if host.hasSuffix(".app") || host.hasSuffix(".dev"), host == host.lowercased() { return true }
        let name = String(host), all = NSRange(name.startIndex..., in: name)
        let links = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        return links?.firstMatch(in: name, range: all)?.range == all
    }

    /// Go to example.com/docs: the address as the field shows it, a long one
    /// cut in its middle as Safari does, so the menu stays narrow.
    static func title(for url: URL) -> String {
        "Go to " + LittleOpenIn.shortened(Address.editable(url), to: 40)
    }
}
