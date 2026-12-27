import AppKit
import SwiftUI

// What a tab in Developer Mode emulates, picked from its status line
// (DevStatus.swift): a device's size, light or dark, and a slow or no
// network. The size is the stage's to keep (StageView lays the page out at
// it, in the middle); light or dark and the network are the page's
// recorder's inspector's to keep (DevTabRecorder), as an agent's emulate
// and throttle are for its own pages, and are put on it again each time it
// connects anew. Only for the tab it was picked in, and only for as long as
// Lun runs.

struct DevEmulation: Equatable {
    /// One of LabDevices.known, by name; nil fills the stage.
    var device: String?
    /// "light" or "dark"; nil is the Mac's own.
    var scheme: String?
    var network: Network = .normal

    enum Network: String, CaseIterable, Identifiable {
        case normal, slow, verySlow, offline
        var id: String { rawValue }
        var title: String {
            switch self {
            case .normal: "No Throttling"
            case .slow: "Slow"
            case .verySlow: "Very Slow"
            case .offline: "Offline"
            }
        }
        /// What each request is held back by, as the inspector holds it.
        var latency: Int {
            switch self {
            case .normal, .offline: 0
            case .slow: 400
            case .verySlow: 2000
            }
        }
    }

    var size: CGSize? {
        guard let device, let named = LabDevices.known.first(where: { $0.name == device }) else { return nil }
        return CGSize(width: named.width, height: named.height)
    }

    /// The devices offered: a phone, a tablet and a computer or two.
    static let devices = ["iPhone", "iPhone SE", "Android phone", "iPad", "iPad landscape", "Laptop", "Desktop"]

    /// Light or dark and the network, on the tab's page through its
    /// recorder's inspector — or `only` the one just connected.
    @MainActor
    func apply(to tab: Tab, only connected: AgentInspector? = nil) {
        guard let inspector = connected ?? DevTabRecorder.shared.inspector(for: tab) else { return }
        // Page.UserPreferenceValue's names; null puts the page's own back.
        let preference: Any = scheme.map { $0.capitalized as Any } ?? NSNull()
        inspector.call("return await lunAgent.setPreferences(changes);", ["changes": ["PrefersColorScheme": preference]]) { _ in }
        let conditions: [String: Any] = ["latency": network.latency, "offline": network == .offline]
        inspector.call("return await lunAgent.setConditions(conditions);", ["conditions": conditions]) { _ in }
    }
}

/// The line's three pickers: the page's size, its appearance and its
/// network. Each says how things are, and what it was set to in words, in
/// the space's colour, once that isn't the page's own.
struct DevEmulationMenus: View {
    @ObservedObject var tab: Tab
    /// The page's room on the stage.
    let viewport: CGSize
    @ObservedObject private var mode = DevMode.shared

    var body: some View {
        let now = mode.emulation(for: tab)
        let noCache = mode.skipsCache(tab.pageAddress)
        pick(on: now.device != nil, help: "The page's size: try it on a device") {
            Button("Responsive") { set { $0.device = nil } }
            Divider()
            ForEach(DevEmulation.devices, id: \.self) { name in
                let size = LabDevices.known.first { $0.name == name }.map { " · \($0.width)×\($0.height)" } ?? ""
                Button(name + size) { set { $0.device = name } }
            }
        } label: {
            Text(verbatim: size(now))
        }
        pick(on: now.scheme != nil, help: "Light or dark, as the page sees it") {
            Button("As the Mac Is") { set { $0.scheme = nil } }
            Divider()
            Button("Light") { set { $0.scheme = "light" } }
            Button("Dark") { set { $0.scheme = "dark" } }
        } label: {
            face(now.scheme == "light" ? "sun.max" : now.scheme == "dark" ? "moon" : "circle.lefthalf.filled",
                 now.scheme?.capitalized)
        }
        .accessibilityLabel("Appearance")
        pick(on: now.network != .normal || noCache, help: "The page's requests: slowed, cut off, or never from the cache") {
            ForEach(DevEmulation.Network.allCases) { network in
                Button(network.title + (network.latency > 0 ? " (+\(network.latency) ms)" : "")) { set { $0.network = network } }
            }
            Divider()
            Toggle("Cache Off for This Site's Reloads", isOn: Binding(
                get: { mode.skipsCache(tab.pageAddress) }, set: { mode.setSkipsCache($0, for: tab.pageAddress) }))
        } label: {
            face(now.network == .offline ? "wifi.slash" : "wifi", Self.said(now.network, noCache: noCache))
        }
        .accessibilityLabel("Network")
    }

    /// What the network is set to, nil for a page's own.
    static func said(_ network: DevEmulation.Network, noCache: Bool) -> String? {
        switch (network, noCache) {
        case (.normal, false): nil
        case (.normal, true): "No cache"
        case (_, false): network.title
        case (_, true): network.title + ", no cache"
        }
    }

    /// The device by name where one is picked, the size the stage lays the
    /// page out at (no larger than the room), and its zoom where it has any.
    private func size(_ now: DevEmulation) -> String {
        let size = now.size.map { CGSize(width: min($0.width, viewport.width), height: min($0.height, viewport.height)) } ?? viewport
        let zoom = Int((tab.zoom * 100).rounded())
        return [now.device, "\(Int(size.width)) × \(Int(size.height))", zoom == 100 ? nil : "\(zoom)%"]
            .compactMap { $0 }.joined(separator: "  ")
    }

    private func set(_ change: (inout DevEmulation) -> Void) {
        var next = mode.emulation(for: tab)
        change(&next)
        mode.emulate(next, for: tab)
    }

    private func face(_ symbol: String, _ said: String?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .medium))
            if let said { Text(said) }
        }
    }

    private func pick(on: Bool, help: String, @ViewBuilder _ items: () -> some View, @ViewBuilder label: () -> some View) -> some View {
        Menu { items() } label: { label() }
            .menuStyle(.button)
            .buttonStyle(FootChip(on: on))
            .menuIndicator(.hidden)
            .fixedSize()
            .help(help)
    }
}
