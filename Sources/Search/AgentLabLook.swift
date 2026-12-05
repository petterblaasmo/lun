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

    /// The steps as text, one a line, for Copy All: what was done, to what,
    /// how long it took, and why one failed. A secret's text is never in
    /// it, only its bullets.
    var text: String {
        all.enumerated().map { index, step in
            var line = "\(index + 1). \(step.verb)"
            if !step.target.isEmpty { line += " \(step.target)" }
            if let took = step.took { line += " (\(Self.duration(took)))" }
            if let error = step.error { line += " failed: \(error.replacingOccurrences(of: "_", with: " "))" }
            return line
        }.joined(separator: "\n")
    }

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
            "tabs": "list_tabs", "open": "open_tab", "profiles": "list_profiles", "show": "show_tab", "hide": "hide_tab",
            "close": "close_tab", "go": "navigate", "read": "read_page", "outline": "outline_page",
            "console": "console_messages", "network": "network_requests", "request": "network_request",
            "mock": "mock_request", "unmock": "clear_mocks", "trace": "performance_trace", "select": "select_option",
            "dialog": "handle_dialog", "shot": "screenshot", "selection": "get_selection", "export": "export_test",
            "bye": "disconnect",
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
            return dx == 0 ? "\(Int(dy)) down" : "\(Int(dx)) across, \(Int(dy)) down"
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
    /// Whether Keep Open can be pressed yet.
    @Published var pinnable = false
    @Published var pinned = false
    /// Kept open and no agent working: the page is yours to use without
    /// taking it over.
    @Published var free = false
    /// Where you last clicked, in the page's CSS pixels, and on which tab.
    @Published var you: LabYou?

    var pick: (Tab.ID) -> Void = { _ in }
    var press: () -> Void = {}
    var stop: () -> Void = {}
    var pin: () -> Void = {}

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
    /// The agent's own colour: the Mac's accent, as a pointer of its own
    /// would be drawn in the page.
    static let agent = Color(nsColor: .controlAccentColor)
    static let idle = Color(nsColor: Palette.NS.stageInk)
}

// MARK: - the bar

/// The bar over the stage: the agent and whether it is working, its tabs,
/// the address of the one shown, its device, and Keep Open, Take Over and
/// Stop.
struct LabTopBar: View {
    @ObservedObject var model: LabModel

    var body: some View {
        GeometryReader { room in
            HStack(spacing: 12) {
                who
                if room.size.width >= 820, model.tabs.count > 1 { strip }
                if model.hasPage || model.away { address }
                if model.hasPage, model.viewport.width > 0, room.size.width >= 700 { device }
                if !model.hasPage, !model.away { Spacer(minLength: 0) }
                actions
            }
            .padding(.horizontal, 12)
            .frame(width: room.size.width, height: room.size.height)
        }
        .font(.system(size: 13))
        .foregroundStyle(LabColours.text)
        .background(LabColours.raised)
        .overlay(alignment: .bottom) { LabColours.line.frame(height: 1) }
    }

    private var who: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.busy && !model.held ? LabColours.agent : LabColours.idle)
                .frame(width: 8, height: 8)
                .background(Circle().fill(LabColours.agent.opacity(model.busy && !model.held ? 0.25 : 0)).frame(width: 16, height: 16))
                .accessibilityLabel(model.busy ? "Working" : "Idle")
            Text(model.client ?? (model.pinned ? "No agent connected" : "No agent"))
                .fontWeight(.medium)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var strip: some View {
        HStack(spacing: 4) {
            ForEach(model.tabs) { tab in
                LabTabButton(tab: tab) { model.pick(tab.id) }
            }
        }
        // Each tab its title first, the address what is left.
        .layoutPriority(1)
    }

    private var address: some View {
        let rest = AtRest.of(model.address)
        let path = model.address.map { url in
            let tail = url.path == "/" ? "" : url.path
            return tail + (url.query.map { "?\($0)" } ?? "")
        } ?? ""
        return HStack(spacing: 6) {
            if rest?.kind == .notSecure {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: Palette.NS.unsafe))
                Text("Not secure").foregroundStyle(Color(nsColor: Palette.NS.unsafe))
            } else if rest?.kind == .secure {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(LabColours.muted)
                    .accessibilityLabel("Secure")
            }
            Group {
                if model.away {
                    Text("In your window").foregroundStyle(LabColours.muted)
                } else if let rest {
                    Text(rest.lead).foregroundColor(LabColours.muted) + Text(rest.name).foregroundColor(LabColours.text)
                        + Text(rest.tail + path).foregroundColor(LabColours.muted)
                } else {
                    Text(model.address?.absoluteString ?? "").foregroundStyle(LabColours.muted)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 0)
            if !model.away, LabDevHost.matches(model.address) {
                Text("dev")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LabColours.text)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(LabColours.agent.opacity(0.3)))
                    .help("Served from this Mac or the local network")
            }
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 120, maxWidth: .infinity, minHeight: 28, maxHeight: 28)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(LabColours.fill))
        .overlay(alignment: .bottom) {
            // The page loading, along the foot of the field.
            GeometryReader { line in
                LabColours.agent
                    .frame(width: line.size.width * max(0.08, model.progress), height: 2)
                    .opacity(model.loading ? 1 : 0)
                    .animation(Motion.quick, value: model.progress)
            }
            .frame(height: 2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
        }
    }

    private var device: some View {
        Text(LabDevices.chip(model.viewport))
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(LabColours.muted)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(LabColours.fill))
    }

    private var actions: some View {
        HStack(spacing: 6) {
            LabButton(title: "Keep Open", on: model.pinned, act: model.pin)
                .disabled(!model.pinnable)
            if model.hasPage, model.held || !model.free {
                LabButton(title: model.held ? "Hand Back" : "Take Over", act: model.press)
            }
            LabButton(title: "Stop", filled: true, act: model.stop)
                .disabled(model.client == nil)
        }
        .fixedSize()
    }
}

/// A pill of the Lab's bar: gives under a press, answers the pointer.
struct LabButton: View {
    let title: String
    var filled = false
    var on = false
    let act: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: act) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(filled ? Color(nsColor: Palette.NS.stage) : LabColours.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(fill))
                .contentShape(Capsule())
        }
        .buttonStyle(Gives())
        .hovers($hovering)
    }

    private var fill: Color {
        if filled { return LabColours.text.opacity(hovering ? 0.85 : 1) }
        if on { return LabColours.agent.opacity(0.4) }
        return LabColours.fill.opacity(hovering ? 1.6 : 1)
    }
}

/// One of the agent's tabs in the strip: shows it on the stage.
private struct LabTabButton: View {
    let tab: LabModel.TabItem
    let act: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: act) {
            HStack(spacing: 6) {
                Group {
                    if let icon = tab.icon {
                        Image(nsImage: icon).resizable().interpolation(.high)
                    } else {
                        Image(systemName: "globe").font(.system(size: 11))
                    }
                }
                .frame(width: 14, height: 14)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                Text(tab.title.isEmpty ? "Untitled" : tab.title)
                    .font(.system(size: 12))
                    .lineLimit(1)
            }
            .frame(maxWidth: 140, alignment: .leading)
            .foregroundStyle(tab.shown ? LabColours.text : LabColours.muted)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                .fill(tab.shown ? Color.white.opacity(0.12) : hovering ? LabColours.fill : .clear))
            .contentShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
        }
        .buttonStyle(Gives())
        .hovers($hovering)
        .help(tab.title)
    }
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
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(LabColours.agent.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(LabColours.agent, lineWidth: 2))
                    .frame(width: lit.width, height: lit.height)
                    .offset(x: lit.minX, y: lit.minY)
                    .animation(Motion.glide, value: marks.moves)
            }
            if model.hasPage, let you = model.you, you.tab == model.shownTab {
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
                LabPointer(fill: LabColours.agent, edge: .white)
                    .offset(x: spot.x - 4, y: spot.y - 2)
                    .animation(Motion.slow, value: marks.moves)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottom) { foot }
        .allowsHitTesting(false)
    }

    @ViewBuilder private var foot: some View {
        VStack(spacing: 12) {
            if model.held, let client = model.client {
                pill(Text("You have the page. \(client) waits until you hand it back."))
            } else if let ask = model.ask, model.hasPage, let client = model.client {
                pill(Text("\(client) asks: ").foregroundColor(LabColours.muted) + Text(ask))
            }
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

    private func pill(_ words: Text) -> some View {
        words
            .font(.system(size: 13))
            .foregroundStyle(LabColours.text)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color(nsColor: Palette.NS.stageRaised)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
            .padding(.horizontal, 24)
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
    @State private var grown = false

    var body: some View {
        Circle()
            .strokeBorder(LabColours.agent, lineWidth: 2)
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

/// What the agent did, newest at the foot, with how long each took.
struct LabStepsList: View {
    @ObservedObject var model: LabModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Steps")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LabColours.muted)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)
            LabStepsColumn(steps: model.steps)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LabColours.raised)
    }
}

/// The steps themselves, the newest kept in view: the Lab's list, and the
/// agent line's panel under a tab of yours (AgentLine).
struct LabStepsColumn: View {
    let steps: LabSteps

    var body: some View {
        if steps.all.isEmpty {
            VStack(alignment: .leading) {
                Text("What the agent does shows here, step by step.")
                    .font(.system(size: 12))
                    .foregroundStyle(LabColours.muted)
                    .padding(.horizontal, 14)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(steps.all) { step in
                            LabStepRow(step: step, now: step.id == steps.all.last?.id).id(step.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .onAppear { if let last = steps.all.last { reader.scrollTo(last.id, anchor: .bottom) } }
                .onChange(of: steps.all.last?.id) { _, last in
                    if let last { reader.scrollTo(last, anchor: .bottom) }
                }
            }
        }
    }
}

private struct LabStepRow: View {
    let step: LabStep
    let now: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(dot)
                .frame(width: 8, height: 8)
                .padding(.top, 5)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.verb).font(.system(size: 12))
                if !step.target.isEmpty {
                    Text(step.target)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(now ? LabColours.text.opacity(0.8) : LabColours.muted)
                        .lineLimit(2)
                }
                if let error = step.error {
                    Text(error.replacingOccurrences(of: "_", with: " "))
                        .font(.system(size: 12))
                        .foregroundStyle(Color(nsColor: Palette.NS.unsafe))
                }
            }
            Spacer(minLength: 0)
            if let took = step.took {
                Text(LabSteps.duration(took))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(LabColours.muted)
                    .fixedSize()
            }
        }
        .foregroundStyle(now ? LabColours.text : LabColours.muted)
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(now ? LabColours.fill : .clear))
        .accessibilityElement(children: .combine)
    }

    private var dot: Color {
        if step.error != nil { return Color(nsColor: Palette.NS.unsafe) }
        if !step.done { return LabColours.agent }
        return LabColours.muted.opacity(0.7)
    }
}

// MARK: - the status line

/// The page's size and scale, its console errors and failed requests, and
/// the display the Lab is on.
struct LabStatusLine: View {
    @ObservedObject var model: LabModel

    var body: some View {
        HStack(spacing: 16) {
            if model.hasPage, model.viewport.width > 0 {
                item("Viewport", Text(verbatim: "\(Int(model.viewport.width))×\(Int(model.viewport.height))"))
                item("Scale", Text(verbatim: "\(max(1, Int((model.scale * 100).rounded(.down))))%"))
            }
            if model.hasPage, let tally = model.tally {
                item("Console", Text(verbatim: tally.errors == 1 ? "1 error" : "\(tally.errors) errors")
                    .foregroundColor(Color(nsColor: tally.errors == 0 ? Palette.NS.safe : Palette.NS.unsafe)))
                HStack(spacing: 4) {
                    Text("Network")
                    Text(verbatim: "\(tally.failed) failed").foregroundColor(tally.failed == 0 ? LabColours.text : Color(nsColor: Palette.NS.unsafe))
                        .fontWeight(.medium)
                    Text(verbatim: "of \(tally.total)")
                }
            }
            if let display = model.display { item("Display", Text(display)) }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(LabColours.muted)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LabColours.raised)
        .overlay(alignment: .top) { LabColours.line.frame(height: 1) }
    }

    private func item(_ name: String, _ value: Text) -> some View {
        HStack(spacing: 4) {
            Text(name)
            value.foregroundColor(LabColours.text).fontWeight(.medium)
        }
    }
}

/// SwiftUI in the Lab, drawn dark whatever the Mac's appearance, and never
/// in the way of a click when it is only marks.
final class LabHost<Content: View>: NSHostingView<Content> {
    var passesClicks = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        passesClicks ? nil : super.hitTest(point)
    }

    override var mouseDownCanMoveWindow: Bool { false }
}
