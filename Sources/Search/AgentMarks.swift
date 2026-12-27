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
    static func picture(_ tab: Tab, size: CGSize, tint: Color?) -> NSImage? {
        guard let mark = shared.marks[tab.id] else { return nil }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let renderer = ImageRenderer(content: AgentMarkDrawing(mark: mark, scale: scale(tab))
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .environment(\.spaceTint, tint)
            .environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = 2
        return renderer.nsImage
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
                AgentMarkDrawing(mark: mark, scale: AgentMarks.scale(tab))
                    .transition(.opacity)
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

/// The element outlined, and what the agent does to it on a small card of
/// Lun's own over its corner, with the agent's dot: read on any page, where
/// words on the space's colour would not be.
struct AgentMarkDrawing: View {
    let mark: AgentMarks.Mark
    let scale: CGFloat
    @Environment(\.spaceTint) private var tint

    private static let height: CGFloat = 22

    var body: some View {
        let box = CGRect(x: mark.box.minX * scale, y: mark.box.minY * scale,
                         width: mark.box.width * scale, height: mark.box.height * scale).insetBy(dx: -4, dy: -4)
        // Over it, or under it where the page's top leaves no room.
        let over = box.minY - Self.height - 5
        ZStack(alignment: .topLeading) {
            AgentOutline()
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
            HStack(spacing: 6) {
                Circle().fill(AgentOutline.colour(tint)).frame(width: 6, height: 6)
                Text(mark.verb)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.ink)
            }
            .padding(.leading, 8)
            .padding(.trailing, 9)
            .frame(height: Self.height)
            .fixedSize()
            .elevated(.lift, in: Capsule())
            .offset(x: max(4, box.minX), y: over >= 4 ? over : box.maxY + 5)
        }
    }
}

/// Round what an agent touches on a page, a tab of yours or its own: the
/// space's colour, between two faint lines that keep it in sight on a page
/// of any colour.
struct AgentOutline: View {
    @Environment(\.spaceTint) private var tint

    /// The space's; near black where it has none, as ink let through or a
    /// dark window's light ink would be lost on a white page.
    static func colour(_ tint: Color?) -> Color { tint ?? Color(white: 0.12) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
        shape.fill(Self.colour(tint).opacity(0.10))
            .overlay(shape.inset(by: -1).strokeBorder(Color.white.opacity(0.75), lineWidth: 4))
            .overlay(shape.strokeBorder(Self.colour(tint), lineWidth: 2))
    }
}
