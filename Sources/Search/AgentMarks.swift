import AppKit
import SwiftUI

// Where a coding agent acts in a tab of yours: an outline over the element
// it clicks, types in, picks from or points at, with what it does, for a
// moment, so you can follow it on the page and not only on its line; and
// the button it would press while its line asks you first (AgentAsk), for as
// long as the question is up, so you see what Submit would send. Drawn
// over the page by Lun, never put in the page: nothing the page can see,
// and nothing it can catch (hit testing off). An element out of sight is
// not marked: the step scrolls it into view itself.
//
// And a notification when it needs you, or is done, while you aren't
// looking at the tab: a question before it submits (AgentAsk), a page it
// asks you to take over (show_tab), and the end of its work.

@MainActor
final class AgentMarks: ObservableObject {
    static let shared = AgentMarks()

    /// How long a mark stays.
    static let lasting: TimeInterval = 1.6
    /// What a held mark says: the line asks whether to send it.
    static let asking = "Submit?"
    /// The bench's, in a test run: long enough to picture it.
    var lastingForTest: TimeInterval?

    struct Mark: Equatable {
        let id = UUID()
        let verb: String
        /// The element, in CSS pixels from the page's top left as it is
        /// on screen.
        let box: CGRect
        /// Kept until let go, not for a moment: what a question is about.
        var held = false
    }

    @Published private(set) var marks: [Tab.ID: Mark] = [:]

    /// The agent acts on an element in a tab of yours.
    func mark(_ tab: Tab, verb: String, box: [Double]?) {
        guard let mark = Self.mark(tab, verb: verb, box: box) else { return }
        marks[tab.id] = mark
        DispatchQueue.main.asyncAfter(deadline: .now() + (lastingForTest ?? Self.lasting)) { [weak self] in
            guard let self, marks[tab.id]?.id == mark.id else { return }
            marks[tab.id] = nil
        }
    }

    /// The element a question is about, marked until the question goes
    /// (`release`), or the agent acts again in the tab.
    func hold(_ tab: Tab, verb: String, box: [Double]?) {
        guard var mark = Self.mark(tab, verb: verb, box: box) else { return }
        mark.held = true
        marks[tab.id] = mark
    }

    /// The question in the tab answered, or gone: its mark with it.
    func release(_ tab: Tab.ID) {
        if marks[tab]?.held == true { marks[tab] = nil }
    }

    /// A mark of the element at `box`, if any of it is in sight.
    private static func mark(_ tab: Tab, verb: String, box: [Double]?) -> Mark? {
        guard let box, box.count == 4, box[2] > 0, box[3] > 0 else { return nil }
        let rect = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
        let view = tab.web.bounds.size
        let scale = scale(tab)
        let seen = CGRect(x: 0, y: 0, width: view.width / scale, height: view.height / scale)
        guard seen.intersects(rect) else { return nil }
        return Mark(verb: verb, box: rect)
    }

    func forget(_ tabs: Set<Tab.ID>) {
        for id in tabs where marks[id] != nil { marks[id] = nil }
    }

    /// Points to a CSS pixel: the page's zoom and its pinch.
    static func scale(_ tab: Tab) -> CGFloat { max(0.1, tab.web.pageZoom * tab.web.magnification) }

    /// The mark over a page of `size`, as AgentMarkLayer draws it, on
    /// nothing: for the bench's picture, which puts WebKit's picture of the
    /// page over the window's drawing.
    static func picture(_ tab: Tab, size: CGSize) -> NSImage? {
        guard let mark = shared.marks[tab.id] else { return nil }
        let scale = scale(tab)
        let box = CGRect(x: mark.box.minX * scale, y: mark.box.minY * scale,
                         width: mark.box.width * scale, height: mark.box.height * scale).insetBy(dx: -3, dy: -3)
        let blue = NSColor(LabColours.agent)
        return NSImage(size: size, flipped: true) { _ in
            let outline = NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5)
            blue.withAlphaComponent(0.12).setFill()
            outline.fill()
            blue.setStroke()
            outline.lineWidth = 2
            outline.stroke()
            let words = NSAttributedString(string: mark.verb, attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold), .foregroundColor: NSColor.white])
            let chip = CGRect(x: box.minX, y: max(0, box.minY - 18), width: words.size().width + 10, height: words.size().height + 3)
            blue.setFill()
            NSBezierPath(roundedRect: chip, xRadius: 4, yRadius: 4).fill()
            words.draw(at: CGPoint(x: chip.minX + 5, y: chip.minY + 1.5))
            return true
        }
    }

    /// For the bench.
    var state: [[String: Any]] {
        marks.map { ["tab": String($0.key.uuidString.prefix(8)).lowercased(), "verb": $0.value.verb, "held": $0.value.held,
                     "box": [$0.value.box.minX, $0.value.box.minY, $0.value.box.width, $0.value.box.height]] }
    }
}

/// The mark over a page, on the stage where the page is.
struct AgentMarkLayer: View {
    @ObservedObject var tab: Tab
    let page: CGRect
    @ObservedObject private var marks = AgentMarks.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let mark = marks.marks[tab.id] {
                let scale = AgentMarks.scale(tab)
                let box = CGRect(x: mark.box.minX * scale, y: mark.box.minY * scale,
                                 width: mark.box.width * scale, height: mark.box.height * scale).insetBy(dx: -3, dy: -3)
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(LabColours.agent.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(LabColours.agent, lineWidth: 2))
                    .frame(width: box.width, height: box.height)
                    .offset(x: box.minX, y: box.minY)
                Text(mark.verb)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(LabColours.agent))
                    .fixedSize()
                    .offset(x: box.minX, y: max(0, box.minY - 18))
            }
        }
        .frame(width: page.width, height: page.height, alignment: .topLeading)
        .clipped()
        .offset(x: page.minX, y: page.minY)
        .allowsHitTesting(false)
        .animation(Motion.quick, value: marks.marks[tab.id])
        .accessibilityHidden(true)
    }
}

/// A notification from an agent, while you aren't looking at its tab.
@MainActor
enum AgentNotice {
    static let kind = "agent"

    static func post(_ title: String, _ body: String, tab: Tab?) {
        let browser = tab.flatMap { tab in Browsers.all.first { $0.tabs.contains { $0 === tab } } }
        if NSApp.isActive, let tab, let browser, browser.window?.isKeyWindow == true,
           browser.visibleTabIDs.contains(tab.id) { return }
        SiteNotifications.shared.authorize()
        let origin = tab?.address.flatMap { url -> String? in
            guard let scheme = url.scheme, let host = url.host() else { return nil }
            return Browser.origin(scheme, host, url.port ?? 0)
        } ?? ""
        var info: [String: Any] = ["search.kind": kind]
        if let tab { info[SiteNotifications.senderKey] = tab.id.uuidString }
        SiteNotifications.shared.post(id: UUID().uuidString, title: title, body: body, origin: origin, tag: "", info: info)
    }

    /// "Went to 2 pages, changed 1 field, pressed 3 things. 2 tabs left open."
    static func done(_ summary: AgentSummary, left: Int) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }
        var parts: [String] = []
        if !summary.pages.isEmpty { parts.append("went to \(count(summary.pages.count, "page", "pages"))") }
        if !summary.fields.isEmpty { parts.append("changed \(count(summary.fields.count, "field", "fields"))") }
        if !summary.pressed.isEmpty { parts.append("pressed \(count(summary.pressed.count, "thing", "things"))") }
        var text = parts.isEmpty ? "It changed nothing." : parts.joined(separator: ", ").prefix(1).uppercased() + parts.joined(separator: ", ").dropFirst() + "."
        if left > 0 { text += " \(count(left, "tab", "tabs")) left open." }
        return text
    }

    /// Clicked: the tab of yours in front; a headless page's, the Lab.
    /// Lun is made active by the click itself (SiteNotifications.clicked):
    /// never by an agent's own code.
    static func clicked(_ info: [AnyHashable: Any]) {
        let id = (info[SiteNotifications.senderKey] as? String).flatMap(UUID.init(uuidString:))
        if let id, let browser = Browsers.all.first(where: { $0.tabs.contains { $0.id == id } }),
           let tab = browser.tabs.first(where: { $0.id == id }) {
            browser.select(tab)
            Browsers.show(browser)
        } else {
            AgentLab.shared.open()
        }
    }
}
