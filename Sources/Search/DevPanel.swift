import AppKit
import SwiftUI

// Developer Mode's panel (DevStatus.swift): over the status line, what went
// wrong in the page since it last loaded, its console and its requests, as
// the page's recorder has them (DevTabRecorder) — the same the Agent Lab and
// a coding agent read. Opened from the line's Console or Network, for the
// tab it is on, and closed with its ×; while it is open the page is that
// much shorter again (PaneStage), so nothing of the page is under it.
//
// Each row copies as a line of text, and Copy All copies the tab's problems
// at once: what to paste for an agent, or into an issue.

@MainActor
final class DevPanel: ObservableObject {
    enum Kind: String, CaseIterable, Identifiable {
        case problems, console, network
        var id: String { rawValue }
        var title: String {
            switch self {
            case .problems: "Problems"
            case .console: "Console"
            case .network: "Network"
            }
        }
    }

    struct Row: Identifiable, Equatable {
        /// The recorder's count, which orders console and network together.
        let id: Int
        /// error, warning, log, info, debug, or the request's method.
        let mark: String
        let text: String
        /// Where: a script's file and line, or a request's status and time.
        let detail: String
        /// An error, or a request that failed.
        let bad: Bool
        let warns: Bool

        /// As a line of text, to paste.
        var copied: String { [mark, text, detail].filter { !$0.isEmpty }.joined(separator: " ") }
    }

    static let height: CGFloat = 180
    /// The newest this many of each, since the page last loaded.
    static let most = 200

    @Published private(set) var rows: [Row] = []
    /// More than the panel keeps, or more than the recorder kept.
    @Published private(set) var omitted = 0
    @Published private(set) var recorded = true

    /// The panel's rows for `tab`, as its recorder has them now.
    func load(_ tab: Tab, _ kind: Kind) async {
        guard let inspector = DevTabRecorder.shared.inspector(for: tab),
              let mark = await Self.ask(inspector, "return await lunAgent.mark();"), let since = mark["load"] as? Int
        else {
            recorded = false
            rows = []
            omitted = 0
            return
        }
        var found: [Row] = []
        var left = 0
        if kind != .network {
            var options: [String: Any] = ["since": since, "max": Self.most, "budget": 400_000]
            if kind == .problems { options["level"] = "error" }
            let console = await Self.ask(inspector, "return await lunAgent.consoleMessages(options);", ["options": options])
            found += (console?["messages"] as? [[String: Any]] ?? []).compactMap(Self.message)
            left += console?["omitted"] as? Int ?? 0
        }
        if kind != .console {
            var options: [String: Any] = ["since": since, "max": Self.most, "budget": 400_000]
            if kind == .problems { options["failed"] = true }
            let network = await Self.ask(inspector, "return await lunAgent.networkRequests(options);", ["options": options])
            found += (network?["requests"] as? [[String: Any]] ?? []).compactMap(Self.request)
            left += network?["omitted"] as? Int ?? 0
        }
        found.sort { $0.id < $1.id }
        recorded = true
        if found != rows { rows = found }
        omitted = left
    }

    static func message(_ entry: [String: Any]) -> Row? {
        guard let n = entry["n"] as? Int, entry["source"] as? String != "navigation" else { return nil }
        let level = entry["level"] as? String ?? "log"
        var place = ""
        if let url = entry["url"] as? String, !url.isEmpty {
            place = (URL(string: url)?.lastPathComponent).flatMap { $0.isEmpty ? nil : $0 } ?? url
            if let line = entry["line"] as? Int { place += ":\(line)" }
        }
        return Row(id: n, mark: level, text: entry["text"] as? String ?? "", detail: place,
                   bad: level == "error", warns: level == "warning")
    }

    static func request(_ entry: [String: Any]) -> Row? {
        guard let n = entry["n"] as? Int else { return nil }
        let status = entry["status"] as? Int
        let failed = entry["state"] as? String == "failed" || (status ?? 0) >= 400
        var said: [String] = []
        if let status { said.append(String(status)) } else if let error = entry["error"] as? String { said.append(error) }
        if let ms = entry["ms"] as? Double { said.append("\(Int(ms.rounded())) ms") } else if let ms = entry["ms"] as? Int { said.append("\(ms) ms") }
        let url = entry["url"] as? String ?? ""
        return Row(id: n, mark: entry["method"] as? String ?? "GET", text: Self.short(url), detail: said.joined(separator: " · "),
                   bad: failed, warns: false)
    }

    /// A request's address as far as it differs from the page's own site:
    /// its path, and its host only for another site.
    static func short(_ text: String) -> String {
        guard let url = URL(string: text), let host = url.host() else { return text }
        let path = url.path() + (url.query().map { "?" + $0 } ?? "")
        return DevServer.matches(url) ? (path.isEmpty ? "/" : path) : host + path
    }

    private static func ask(_ inspector: AgentInspector, _ body: String, _ arguments: [String: Any] = [:]) async -> [String: Any]? {
        await withCheckedContinuation { done in
            inspector.call(body, arguments) { result in done.resume(returning: (try? result.get()) as? [String: Any]) }
        }
    }
}

/// The panel, drawn: its tabs, Copy All and ×, then the rows.
struct DevPanelView: View {
    @ObservedObject var tab: Tab
    let kind: DevPanel.Kind
    /// A hairline over it; not right under a page, which has its own (DevFoot).
    var ruled = true
    @StateObject private var panel = DevPanel()
    @ObservedObject private var mode = DevMode.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ForEach(DevPanel.Kind.allCases) { each in
                    Button { mode.show(each, for: tab) } label: {
                        Text(each.title)
                            .foregroundStyle(each == kind ? LabColours.text : LabColours.muted)
                            .padding(.vertical, 4)
                            .overlay(alignment: .bottom) {
                                if each == kind { LabColours.agent.frame(height: 2).offset(y: 2) }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(Gives())
                    .accessibilityAddTraits(each == kind ? .isSelected : [])
                }
                Spacer(minLength: 0)
                if !panel.rows.isEmpty {
                    DevTextButton(title: kind == .problems ? "Copy All" : "Copy") { Self.copy(panel.rows.map(\.copied)) }
                }
                DevIconButton(symbol: "xmark", help: "Close") { mode.show(nil, for: tab) }
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .overlay(alignment: .bottom) { LabColours.line.frame(height: 1) }
            rows
        }
        .background(LabColours.raised)
        .overlay(alignment: .top) { if ruled { LabColours.line.frame(height: 1) } }
        .environment(\.colorScheme, .dark)
        .task(id: "\(tab.id)\(kind.rawValue)") {
            while !Task.isCancelled {
                await panel.load(tab, kind)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    @ViewBuilder
    private var rows: some View {
        if !panel.recorded {
            note("Not recorded: it records from its next load, and not while Web Inspector is open on it.")
        } else if panel.rows.isEmpty {
            note(kind == .problems ? "No errors and no failed requests since it last loaded." : "Nothing since it last loaded.")
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(panel.rows) { row in DevPanelRow(row: row).id(row.id) }
                        if panel.omitted > 0 {
                            Text("\(panel.omitted) more before these")
                                .font(.system(size: 11))
                                .foregroundStyle(LabColours.muted)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                        }
                    }
                }
                // The newest in view, as a console keeps it.
                .onChange(of: panel.rows.last?.id) { _, last in
                    if let last { reader.scrollTo(last, anchor: .bottom) }
                }
                .onAppear { if let last = panel.rows.last?.id { reader.scrollTo(last, anchor: .bottom) } }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(LabColours.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 12)
    }

    static func copy(_ lines: [String]) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(lines.joined(separator: "\n"), forType: .string)
    }
}

private struct DevPanelRow: View {
    let row: DevPanel.Row
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Text(row.mark)
                .foregroundStyle(row.bad ? Color(nsColor: Palette.NS.unsafe) : row.warns ? Color.yellow.opacity(0.85) : LabColours.muted)
                .frame(width: 56, alignment: .leading)
            Text(row.text)
                .foregroundStyle(LabColours.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(row.text)
            Spacer(minLength: 8)
            Text(row.detail)
                .foregroundStyle(row.bad && row.mark.uppercased() == row.mark ? Color(nsColor: Palette.NS.unsafe) : LabColours.muted)
                .lineLimit(1)
                .fixedSize()
            DevTextButton(title: "Copy") { DevPanelView.copy([row.copied]) }
                .opacity(hovering ? 1 : 0)
        }
        .font(.system(size: 11.5, design: .monospaced))
        .padding(.horizontal, 12)
        .frame(height: 22)
        .background(hovering ? LabColours.fill : .clear)
        .contentShape(Rectangle())
        .hovers($hovering)
        .contextMenu {
            Button("Copy") { DevPanelView.copy([row.copied]) }
        }
    }
}

/// A word to press, in the Lab's look.
struct DevTextButton: View {
    let title: String
    let act: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: act) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(hovering ? LabColours.text : LabColours.agent)
                .contentShape(Rectangle())
        }
        .buttonStyle(Gives())
        .hovers($hovering)
    }
}
