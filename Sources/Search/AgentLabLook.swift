import AppKit
import SwiftUI

// What the Agent Lab looks like round the page: a browser's bar (the
// agent, its tabs, the address, the device), the agent's marks over the
// page (where it points, what it is about to touch, what it types), the
// steps it took, and a status line. The page itself is the stage's
// (AgentLab.swift). Everything here is drawn dark in either appearance,
// as the stage is, and what the agent does is drawn in the Mac's accent
// colour, as a pointer of its own would be.

// MARK: - the steps

/// One thing an agent asked for, as the steps list shows it.
struct LabStep: Identifiable, Equatable {
    let id: Int
    /// The tool's name, as the agent called it: navigate, click, type.
    let verb: String
    /// What it acted on, short: `button "Sign in"`, an address, a key.
    var target: String
    /// What a type step typed, as it may be shown: bullets for a secret
    /// field, never its text.
    var keys: String?
    let tab: Tab.ID?
    let started: TimeInterval
    /// How long it took, once answered.
    var took: TimeInterval?
    /// Its refusal's code, if it failed.
    var error: String?
    /// The element it acted on, as read_page names it.
    var element: String?
    /// That element's name alone, as its phrase says it (AgentPhrases).
    var name: String?
    /// For a step that changed a field (type, select_option): what it held
    /// before and after, as may be shown: bullets for a secret field.
    var before: String?
    var after: String?

    var done: Bool { took != nil }
}

/// The last steps, newest last.
struct LabSteps: Equatable {
    /// As many as the list keeps.
    static let most = 200
    /// What a secret field's text is shown as, whatever its length.
    static let bullets = "••••••••"

    private(set) var all: [LabStep] = []
    private var counter = 0

    /// A step begun: its id, for ending it.
    @discardableResult
    mutating func begin(_ verb: String, target: String, tab: Tab.ID?, at now: TimeInterval) -> Int {
        counter += 1
        all.append(LabStep(id: counter, verb: Self.tool(verb), target: target, tab: tab, started: now))
        if all.count > Self.most { all.removeFirst(all.count - Self.most) }
        return counter
    }

    /// What it acted on, once the element is known; and for one typed
    /// into, what may be shown of the text.
    mutating func located(_ id: Int, role: String, name: String, secret: Bool, typed: String?,
                          before: String? = nil, appended: Bool = false, chose: String? = nil) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        let element = Self.element(role: role, name: name)
        all[index].element = element
        let named = name.trimmingCharacters(in: .whitespacesAndNewlines)
        all[index].name = named.isEmpty ? nil : String(named.prefix(48))
        if let typed {
            all[index].before = Self.value(before ?? "", secret: secret)
            all[index].after = Self.value(appended ? (before ?? "") + typed : typed, secret: secret)
        } else if let chose {
            all[index].before = Self.value(before ?? "", secret: secret)
            all[index].after = Self.value(chose, secret: secret)
        }
        if let typed {
            let shown = Self.masked(typed, secret: secret)
            all[index].keys = shown
            // Which field, then what went in it: `textbox "Name" "Ada"`.
            all[index].target = "\(element) \(secret ? shown : Self.quoted(shown))"
        } else {
            all[index].target = element
        }
    }

    mutating func end(_ id: Int, error: String?, at now: TimeInterval) {
        guard let index = all.firstIndex(where: { $0.id == id }), all[index].took == nil else { return }
        all[index].took = max(0, now - all[index].started)
        all[index].error = error
    }

    func step(_ id: Int?) -> LabStep? { all.first { $0.id == id } }

    /// The steps as text, one a line, as the list says them: what was
    /// done, the detail, how long it took, and why one failed. A secret's
    /// text is never in it, only its bullets.
    var text: String {
        all.enumerated().map { index, step in
            var line = "\(index + 1). \(step.done ? AgentPhrases.did(step) : AgentPhrases.doing(step))"
            if let detail = Self.detail(step) { line += " (\(detail))" }
            if let took = step.took { line += ", \(Self.duration(took))" }
            if let error = step.error { line += ": \(AgentPhrases.failure(error))" }
            return line
        }.joined(separator: "\n")
    }

    /// The steps on one page, and the ones on none (opening a page, listing
    /// your tabs); every one with no page given.
    func on(_ tab: Tab.ID?) -> [LabStep] {
        guard let tab else { return all }
        return all.filter { $0.tab == nil || $0.tab == tab }
    }

    /// What the list says quietly under a step: the whole address where its
    /// phrase names only the site, and what it typed where that may be
    /// shown. Nil for the rest.
    static func detail(_ step: LabStep) -> String? {
        switch AgentPhrases.name(step.verb) {
        case "open_tab", "navigate":
            return step.target.isEmpty || step.target == host(step.target) ? nil : step.target
        case "type":
            return step.keys.map { $0 == bullets ? $0 : quoted($0) }
        default:
            return nil
        }
    }

    /// The site of an address as the steps show it: "fjord.example" of
    /// "fjord.example/sign-in".
    static func host(_ address: String) -> String {
        String(address.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
    }

    /// A number an agent gave, without its fraction. One past Int, where
    /// converting it would trap, as Swift writes it: "1e+20".
    static func whole(_ value: Double) -> String { Int(exactly: value.rounded(.towardZero)).map { String($0) } ?? String(value) }

    /// "38 ms", "1.2 s", "14 s".
    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return "\(max(0, Int((seconds * 1000).rounded()))) ms" }
        if seconds < 10 { return String(format: "%.1f s", seconds) }
        return "\(Int(seconds.rounded())) s"
    }

    /// A secret field's text never shown, nor how long it is.
    static func masked(_ text: String, secret: Bool) -> String {
        secret ? bullets : String(text.prefix(60))
    }

    static func quoted(_ text: String) -> String { "\u{201C}\(text)\u{201D}" }

    /// A field's value in a summary: quoted, "empty", or bullets.
    static func value(_ text: String, secret: Bool) -> String {
        if secret { return bullets }
        return text.isEmpty ? "empty" : quoted(masked(text, secret: false))
    }

    /// `button "Sign in"`: an element as read_page names it.
    static func element(role: String, name: String) -> String {
        let role = role.isEmpty || role == "generic" ? "element" : role
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return role }
        return "\(role) \(quoted(String(name.prefix(48))))"
    }

    /// The tool an agent called, from the verb Lun was sent.
    static func tool(_ verb: String) -> String {
        [
            "tabs": "list_tabs", "open": "open_tab", "profiles": "list_profiles", "spaces": "list_spaces", "show": "show_tab", "hide": "hide_tab",
            "close": "close_tab", "go": "navigate", "read": "read_page", "outline": "outline_page",
            "console": "console_messages", "network": "network_requests", "request": "network_request",
            "mock": "mock_request", "unmock": "clear_mocks", "trace": "performance_trace", "select": "select_option",
            "dialog": "handle_dialog", "shot": "screenshot", "selection": "get_selection", "export": "export_test",
            "bye": "disconnect", "arrange": "arrange_tabs", "signin": "sign_in",
        ][verb] ?? verb
    }

    /// What a step is about before anything is looked up: an address, a
    /// key, a scroll. An element's is put in once it is located; text
    /// typed is never shown before it is known not to be secret.
    static func target(_ verb: String, _ request: [String: Any]) -> String {
        switch verb {
        case "open", "go":
            return (request["url"] as? String).map { address(AgentRules.url($0)) } ?? ""
        case "press":
            return LabKeys.glyphs(request["key"] as? String ?? "")
        case "scroll":
            if let end = request["to"] as? String { return "to \(end)" }
            let dy = request["dy"] as? Double ?? 0, dx = request["dx"] as? Double ?? 0
            return dx == 0 ? "\(whole(dy)) down" : "\(whole(dx)) across, \(whole(dy)) down"
        case "wait_for":
            for key in ["text", "role", "name", "url", "title", "selector"] {
                if let value = request[key] as? String { return "\(key) \(quoted(String(value.prefix(48))))" }
            }
            return ""
        default:
            return request["page"] as? String ?? ""
        }
    }

    /// An address without its scheme or a slash at its end:
    /// "fjord.example/sign-in".
    static func address(_ text: String) -> String {
        var shown = text
        for scheme in ["https://", "http://"] where shown.hasPrefix(scheme) { shown.removeFirst(scheme.count) }
        if shown.hasSuffix("/") { shown.removeLast() }
        return String(shown.prefix(80))
    }
}

/// Keys as glyphs: "shift+Tab" is ⇧⇥.
enum LabKeys {
    static func glyphs(_ spec: String) -> String {
        let named: [String: String] = [
            "enter": "\u{23CE}", "return": "\u{23CE}", "tab": "\u{21E5}", "escape": "\u{238B}", "esc": "\u{238B}",
            "backspace": "\u{232B}", "delete": "\u{2326}", "space": "\u{2423}",
            "arrowup": "\u{2191}", "up": "\u{2191}", "arrowdown": "\u{2193}", "down": "\u{2193}",
            "arrowleft": "\u{2190}", "left": "\u{2190}", "arrowright": "\u{2192}", "right": "\u{2192}",
            "home": "\u{2196}", "end": "\u{2198}", "pageup": "\u{21DE}", "pagedown": "\u{21DF}",
            "shift": "\u{21E7}", "alt": "\u{2325}", "opt": "\u{2325}", "option": "\u{2325}",
            "ctrl": "\u{2303}", "control": "\u{2303}",
        ]
        let parts = spec.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        return parts.map { part in named[part.lowercased()] ?? (part.count == 1 ? part.uppercased() : part) }.joined()
    }
}

// MARK: - devices

/// A page's size by name, and the frame round it on the stage.
enum LabDevices {
    struct Named {
        let name: String
        let width: Int
        let height: Int
    }

    /// The presets agents can name (#959), matched by size until the page
    /// says which it is.
    static let known: [Named] = [
        Named(name: "iPhone", width: 393, height: 852), Named(name: "iPhone SE", width: 375, height: 667),
        Named(name: "Android phone", width: 412, height: 915), Named(name: "iPad", width: 820, height: 1180),
        Named(name: "iPad landscape", width: 1180, height: 820), Named(name: "Laptop", width: 1280, height: 800),
        Named(name: "Desktop", width: 1440, height: 900), Named(name: "1080p", width: 1920, height: 1080),
        Named(name: "1440p", width: 2560, height: 1440), Named(name: "4K", width: 3840, height: 2160),
    ]

    static func name(for size: CGSize) -> String? {
        known.first { $0.width == Int(size.width.rounded()) && $0.height == Int(size.height.rounded()) }?.name
    }

    /// "393×852 · iPhone", or the size alone.
    static func chip(_ size: CGSize) -> String {
        let measured = "\(Int(size.width))×\(Int(size.height))"
        return name(for: size).map { "\(measured) · \($0)" } ?? measured
    }

    enum Kind: Equatable { case phone, tablet, desktop }

    static func kind(_ size: CGSize) -> Kind {
        let short = min(size.width, size.height)
        if short < 600 { return .phone }
        if name(for: size)?.hasPrefix("iPad") == true || (short < 1100 && size.height > size.width) { return .tablet }
        return .desktop
    }

    /// The corner of the page and the frame's width round it, at a scale:
    /// a phone's and a tablet's rounded in a black frame, a desktop's
    /// plain with a ring.
    static func frame(_ size: CGSize, scale: CGFloat) -> (corner: CGFloat, border: CGFloat) {
        switch kind(size) {
        case .phone: return ((46 * scale).rounded(), max(3, (10 * scale).rounded()))
        case .tablet: return ((26 * scale).rounded(), max(3, (12 * scale).rounded()))
        case .desktop: return (Radius.card, 1)
        }
    }
}

// MARK: - the marks

/// What the agent is doing on the page, as the stage draws it: where its
/// pointer is, the box of what it is about to touch, what it types. In
/// the page's own CSS pixels; LabGeometry puts them on the stage.
struct LabMarks: Equatable {
    /// The tab they are on: none is drawn over another.
    var tab: Tab.ID?
    var pointer: CGPoint?
    var box: CGRect?
    /// Shown in the bubble: already masked, or a key's glyphs.
    var keys: String?
    /// Counts the clicks, each a ripple.
    var clicks = 0
    /// Counts the moves, what the pointer's glide follows.
    var moves = 0
    /// The page's zoom when they were made: CSS pixels to its points.
    var zoom: CGFloat = 1
}

/// Where a point of the page is on the stage. The page is drawn smaller
/// on a small stage (LabFit), and a page zoomed has each CSS pixel take
/// that many of its points, so a mark is put where the page draws it.
enum LabGeometry {
    /// `screen`: where the page is drawn, in the stage's points from its
    /// top left. `viewport`: the page's own size in points.
    static func point(_ point: CGPoint, zoom: CGFloat, viewport: CGSize, screen: CGRect) -> CGPoint {
        let k = factor(zoom: zoom, viewport: viewport, screen: screen)
        return CGPoint(x: screen.minX + point.x * k, y: screen.minY + point.y * k)
    }

    static func box(_ box: CGRect, zoom: CGFloat, viewport: CGSize, screen: CGRect) -> CGRect {
        let k = factor(zoom: zoom, viewport: viewport, screen: screen)
        return CGRect(origin: point(box.origin, zoom: zoom, viewport: viewport, screen: screen),
                      size: CGSize(width: box.width * k, height: box.height * k))
    }

    /// A frame in a view's own points, from the top left of one `height` tall.
    static func fromTop(_ frame: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
    }

    private static func factor(zoom: CGFloat, viewport: CGSize, screen: CGRect) -> CGFloat {
        let scale = viewport.width > 0 ? screen.width / viewport.width : 1
        return (zoom > 0 ? zoom : 1) * scale
    }

    /// [x, y] or [x, y, width, height] as a page script gives them.
    static func point(_ value: Any?) -> CGPoint? {
        guard let numbers = value as? [Double], numbers.count >= 2 else { return nil }
        return CGPoint(x: numbers[0], y: numbers[1])
    }

    static func box(_ value: Any?) -> CGRect? {
        guard let numbers = value as? [Double], numbers.count == 4, numbers[2] > 0, numbers[3] > 0 else { return nil }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }
}

/// Where you last clicked in a page shown in the Lab.
struct LabYou: Equatable {
    let tab: Tab.ID
    let point: CGPoint
    var zoom: CGFloat = 1
}

/// What a page's inspector counted since its last load: console errors,
/// and its requests and the ones that failed.
struct LabTally: Equatable {
    var errors = 0
    var failed = 0
    var total = 0
}

// MARK: - the model

/// Everything the Lab's bar, marks, steps and status line show.
@MainActor
final class LabModel: ObservableObject {
    struct TabItem: Identifiable, Equatable {
        let id: Tab.ID
        let title: String
        let icon: NSImage?
        let shown: Bool
    }

    @Published var client: String?
    @Published var busy = false
    @Published var tabs: [TabItem] = []
    @Published var shownTab: Tab.ID?
    @Published var address: URL?
    /// The page's title, or its address's host.
    @Published var title = ""
    @Published var loading = false
    @Published var progress: Double = 0
    @Published var viewport: CGSize = .zero
    @Published var scale: CGFloat = 1
    /// Where the page is drawn on the stage, from the stage's top left.
    @Published var screen: CGRect = .zero
    @Published var hasPage = false
    /// The page shown is in your window now, not here.
    @Published var away = false
    @Published var held = false
    @Published var ask: String?
    @Published var steps = LabSteps()
    @Published var marks = LabMarks()
    @Published var tally: LabTally?
    @Published var display: String?
    /// No agent's any more (AgentDone): the page is yours to use without
    /// taking it over.
    @Published var free = false
    /// The space whose sign-ins the page shown has; nil for a headless one,
    /// or with one space.
    @Published var place: Space?
    /// The colour of the space of the window it is watched in: the bar and
    /// the marks are drawn in views of their own, which its environment
    /// doesn't reach.
    @Published var tint: Color?
    /// Where you last clicked, in the page's CSS pixels, and on which tab.
    @Published var you: LabYou?
    /// Where the question's card is on the stage, from its top left: empty
    /// with none up. Read by the hit test only, so nothing is redrawn for it.
    var card: CGRect = .zero

    var pick: (Tab.ID) -> Void = { _ in }
    var press: () -> Void = {}
    var stop: () -> Void = {}
    /// Back to your tab.
    var leave: () -> Void = {}

    /// Set only when it changed: each set redraws what shows it.
    func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<LabModel, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }
}

// MARK: - colours

/// The Lab's colours as SwiftUI takes them.
enum LabColours {
    static let raised = Color(nsColor: Palette.NS.stageRaised)
    static let text = Color(nsColor: Palette.NS.stageText)
    static let muted = Color(nsColor: Palette.NS.stageInk)
    static let line = Color(nsColor: Palette.NS.stageLine)
    static let fill = Color(nsColor: Palette.NS.stageFill)
    static let idle = Color(nsColor: Palette.NS.stageInk)
}

// MARK: - over the page

/// The agent's marks over the page, and what the stage says at its foot:
/// a pointer of the agent's own that glides to each click, hover and drag
/// and ripples on a click, the box of what it touches lit, and the keys it
/// types in a bubble. Nothing here is ever clicked: it lies over the page
/// and the cover and lets every click through.
struct LabMarksView: View {
    @ObservedObject var model: LabModel

    private var on: Bool {
        model.hasPage && !model.held && model.marks.tab != nil && model.marks.tab == model.shownTab
    }

    var body: some View {
        let marks = model.marks
        ZStack(alignment: .topLeading) {
            if on, let box = marks.box {
                let lit = LabGeometry.box(box, zoom: marks.zoom, viewport: model.viewport, screen: model.screen).insetBy(dx: -2, dy: -2)
                AgentOutline()
                    .frame(width: lit.width, height: lit.height)
                    .offset(x: lit.minX, y: lit.minY)
                    .animation(Motion.glide, value: marks.moves)
            }
            // For the agent's watcher only: your own pointer says it while
            // the page is yours.
            if model.hasPage, !model.held, !model.free, let you = model.you, you.tab == model.shownTab {
                let spot = LabGeometry.point(you.point, zoom: you.zoom, viewport: model.viewport, screen: model.screen)
                HStack(alignment: .top, spacing: 0) {
                    LabPointer(fill: LabColours.text, edge: Color(nsColor: Palette.NS.stage))
                    Text("You")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(nsColor: Palette.NS.stage))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(LabColours.text))
                        .padding(.top, 14)
                        .fixedSize()
                }
                .offset(x: spot.x - 4, y: spot.y - 2)
            }
            if on, let pointer = marks.pointer {
                let spot = LabGeometry.point(pointer, zoom: marks.zoom, viewport: model.viewport, screen: model.screen)
                LabRipple()
                    .id(marks.clicks)
                    .offset(x: spot.x - 22, y: spot.y - 22)
                    .opacity(marks.clicks > 0 ? 1 : 0)
                LabPointer(fill: AgentOutline.colour(model.tint), edge: .white)
                    .offset(x: spot.x - 4, y: spot.y - 2)
                    .animation(Motion.slow, value: marks.moves)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottom) { foot }
        .environment(\.spaceTint, model.tint)
        .allowsHitTesting(false)
    }

    @ViewBuilder private var foot: some View {
        // What it asks, or that the page is yours, is the bar's to say
        // (AgentWatchBar): here, only the keys it types.
        VStack(spacing: 12) {
            if on, let keys = model.marks.keys {
                HStack(spacing: 8) {
                    Text("type").foregroundStyle(LabColours.muted)
                    Text(keys)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(LabColours.fill))
                }
                .font(.system(size: 12))
                .foregroundStyle(LabColours.text)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color(nsColor: Palette.NS.stageRaised).opacity(0.92)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
                .transition(.opacity)
            }
        }
        .padding(.bottom, 16)
        .animation(Motion.dissolve, value: model.marks.keys)
    }
}

/// What the agent asks before it submits on the page shown, as over a tab
/// of yours (AgentAskCard): beside the button, outlined, or at the stage's
/// foot with the button out of sight.
struct LabAskView: View {
    @ObservedObject var model: LabModel
    @ObservedObject private var asks = AgentAsk.shared
    @ObservedObject private var marks = AgentMarks.shared

    var body: some View {
        let tab = AgentLab.shared.hosted.flatMap { $0.id == model.shownTab && model.hasPage ? $0 : nil }
        let question = tab.flatMap { asks.question(for: $0) }
        let box = tab.flatMap { tab in
            marks.marks[tab.id].flatMap { $0.held ? $0 : nil }.map {
                LabGeometry.box($0.box, zoom: AgentMarks.scale(tab), viewport: model.viewport, screen: model.screen).insetBy(dx: -4, dy: -4)
            }
        }
        ZStack(alignment: .topLeading) {
            if let tab, let question {
                if let box {
                    AgentOutline()
                        .frame(width: box.width, height: box.height)
                        .offset(x: box.minX, y: box.minY)
                        .allowsHitTesting(false)
                    Beside(box: box) { card(tab, question, beside: true) }
                        .transition(.card)
                } else if !marks.moving.contains(tab.id) {
                    card(tab, question, beside: false)
                        .padding(.bottom, 16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .transition(.bar(.bottom))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
        .animation(Motion.quick, value: box == nil)
        .animation(Motion.quick, value: question == nil)
        .environment(\.spaceTint, model.tint)
    }

    private static let space = "lab.ask"

    private func card(_ tab: Tab, _ question: AgentAsk.Question, beside: Bool) -> some View {
        AgentAskCard(tab: tab, question: question, beside: beside)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { [model] in model.card = $0 }
            .onDisappear { [model] in model.card = .zero }
    }
}

/// A pointer drawn as the system's arrow, in a fill with an edge round it.
struct LabPointer: View {
    let fill: Color
    let edge: Color

    var body: some View {
        ZStack {
            Image(systemName: "cursorarrow").font(.system(size: 22, weight: .black)).foregroundStyle(edge)
            Image(systemName: "cursorarrow").font(.system(size: 18, weight: .regular)).foregroundStyle(fill)
        }
        .frame(width: 24, height: 26, alignment: .topLeading)
    }
}

/// A ring that grows and fades where the agent clicked: made afresh for
/// each click, still where nothing should move.
private struct LabRipple: View {
    @Environment(\.spaceTint) private var tint
    @State private var grown = false

    var body: some View {
        Circle()
            .strokeBorder(AgentOutline.colour(tint), lineWidth: 2)
            .frame(width: 44, height: 44)
            .scaleEffect(grown ? 1.4 : 0.3)
            .opacity(grown ? 0 : 0.9)
            .onAppear {
                guard let ripple = Motion.slow else { return grown = true }
                withAnimation(ripple) { grown = true }
            }
    }
}

// MARK: - the steps list

/// What the agent did on the page shown, newest at the foot, said for
/// people: what it did, then quietly what to (the address, what it typed
/// where it may be shown), and plainly why a step didn't work. Steps on its
/// other pages aren't here; the ones on no page (opening one, listing your
/// tabs) are.
struct LabStepsList: View {
    @ObservedObject var model: LabModel

    var body: some View {
        let steps = model.steps.on(model.shownTab)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Steps")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                if !model.title.isEmpty {
                    Text("on \(model.title)")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)
            LabStepsColumn(steps: steps)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
    }
}

/// The steps themselves, the newest kept in view.
struct LabStepsColumn: View {
    let steps: [LabStep]

    var body: some View {
        if steps.isEmpty {
            VStack(alignment: .leading) {
                Text("What the agent does on this page shows here.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 14)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(steps) { step in
                            LabStepRow(step: step, now: step.id == steps.last?.id && !step.done).id(step.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .onAppear { if let last = steps.last { reader.scrollTo(last.id, anchor: .bottom) } }
                .onChange(of: steps.last?.id) { _, last in
                    if let last { reader.scrollTo(last, anchor: .bottom) }
                }
            }
        }
    }
}

private struct LabStepRow: View {
    let step: LabStep
    /// The step in hand.
    let now: Bool
    @Environment(\.spaceTint) private var tint

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            mark
            VStack(alignment: .leading, spacing: 1) {
                Text(now ? AgentPhrases.doing(step) : AgentPhrases.did(step))
                    .font(.system(size: 12.5))
                    .foregroundStyle(step.error == nil ? Palette.ink : Palette.muted)
                    .lineLimit(2)
                if let detail = LabSteps.detail(step) {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let error = step.error {
                    Text(AgentPhrases.failure(error))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(nsColor: Palette.NS.unsafe))
                }
            }
            Spacer(minLength: 0)
            if let took = step.took, took >= 1 {
                // Only a slow step's time is worth a glance.
                Text(LabSteps.duration(took))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Palette.muted)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    /// Done, failed, or in hand.
    @ViewBuilder private var mark: some View {
        Group {
            if step.error != nil {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(Color(nsColor: Palette.NS.unsafe))
            } else if !step.done {
                Image(systemName: "circle.fill")
                    .imageScale(.small)
                    .foregroundStyle(Palette.accent(tint))
            } else {
                Image(systemName: "checkmark")
                    .foregroundStyle(Palette.muted)
            }
        }
        .font(.system(size: 10, weight: .semibold))
        .frame(width: 14)
        .accessibilityHidden(true)
    }
}

/// SwiftUI in the Lab, drawn dark whatever the Mac's appearance, and never
/// in the way of a click when it is only marks.
final class LabHost<Content: View>: NSHostingView<Content> {
    var passesClicks = false
    /// The part that takes a click, from the top left; nil for all of it.
    var takes: (() -> CGRect)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        if passesClicks { return nil }
        if let takes {
            var spot = convert(point, from: superview)
            if !isFlipped { spot.y = bounds.height - spot.y }
            guard takes().contains(spot) else { return nil }
        }
        return super.hitTest(point)
    }

    override var mouseDownCanMoveWindow: Bool { false }
}
