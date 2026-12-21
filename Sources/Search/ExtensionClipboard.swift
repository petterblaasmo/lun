import AppKit
import WebKit

/// Text an extension's own page copies where WebKit turns the copy down.
///
/// Vimium copies from a page of its own framed in the website (its HUD): its
/// content script hears y y and posts the text to the frame, which calls
/// navigator.clipboard.writeText a moment later. Chrome lets a focused page
/// write without a fresh gesture; WebKit wants a key or click in that very
/// frame, and refuses (#1358). The shim hands a refused writeText from an
/// extension's page here (ExtensionShims, "clipboard.writeText"). Websites
/// have no line to this: only an extension's pages and worker do.
@available(macOS 15.4, *)
@MainActor
enum ExtensionClipboard {
    /// Chrome's user activation lasts five seconds.
    static let within: TimeInterval = 5
    /// More than any address or selection anyone yanks.
    static let limit = 8 << 20

    /// Where the text goes: the clipboard, or in a test run a board of its
    /// own, so a probe never touches what the person copied.
    static var board: NSPasteboard {
        Store.testing ? NSPasteboard(name: NSPasteboard.Name("com.lunbrowser.lun.extension-clipboard-test")) : .general
    }

    /// Whether the copy may go through: an extension that asked for
    /// clipboardWrite may write whenever, as in Chrome; any other only
    /// within seconds of a real key or click, the moment the person asked
    /// for it.
    static func allowed(permitted: Bool, lastInput: Date?, now: Date = Date()) -> Bool {
        if permitted { return true }
        guard let lastInput else { return false }
        let age = now.timeIntervalSince(lastInput)
        return age >= 0 && age < within
    }

    /// The last real key or click that could have asked for this copy: in
    /// any web page (an extension's frame inside a website has no page of
    /// the extension's own to touch), on the extension's button, or in one
    /// of its pages. A script's dispatched events never count (see
    /// Extensions.watchTouches).
    /// `owner`: the profile's extensions it runs in, else its controller's.
    static func lastInput(for context: WKWebExtensionContext, owner given: Extensions? = nil) -> Date? {
        let id = context.uniqueIdentifier
        let owner = given ?? Extensions.owner(of: context)
        let scope = owner?.scoped(id) ?? id
        return [owner?.pageTouched, Extensions.clicked[scope], Extensions.touched[scope]].compactMap { $0 }.max()
    }

    static func write(_ text: Any?, for context: WKWebExtensionContext, owner: Extensions? = nil, now: Date = Date()) throws {
        guard let text = text as? String, text.utf8.count <= limit else {
            throw ExtensionShims.Unsupported(what: "Nothing to copy.")
        }
        guard allowed(permitted: context.hasPermission(.clipboardWrite),
                      lastInput: lastInput(for: context, owner: owner), now: now) else {
            throw ExtensionShims.Unsupported(what: "The request is not allowed by the user agent.")
        }
        let board = board
        board.clearContents()
        board.setString(text, forType: .string)
    }
}
