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

/// The line's three pickers: device, appearance and network.
struct DevEmulationMenus: View {
    @ObservedObject var tab: Tab
    @ObservedObject private var mode = DevMode.shared

    var body: some View {
        let now = mode.emulation(for: tab)
        HStack(spacing: 4) {
            pick(now.device ?? "Responsive", on: now.device != nil, help: "Device size") {
                Button("Responsive") { set { $0.device = nil } }
                Divider()
                ForEach(DevEmulation.devices, id: \.self) { name in
                    let size = LabDevices.known.first { $0.name == name }.map { " · \($0.width)×\($0.height)" } ?? ""
                    Button(name + size) { set { $0.device = name } }
                }
            }
            pick(now.scheme?.capitalized ?? "Auto", on: now.scheme != nil, help: "Light or dark, as the page sees it") {
                Button("As the Mac Is") { set { $0.scheme = nil } }
                Divider()
                Button("Light") { set { $0.scheme = "light" } }
                Button("Dark") { set { $0.scheme = "dark" } }
            }
            pick(now.network == .normal ? "Network" : now.network.title, on: now.network != .normal,
                 help: "The page's requests, slowed or cut off") {
                ForEach(DevEmulation.Network.allCases) { network in
                    Button(network.title + (network.latency > 0 ? " (+\(network.latency) ms)" : "")) { set { $0.network = network } }
                }
            }
        }
        .fixedSize()
    }

    private func set(_ change: (inout DevEmulation) -> Void) {
        var next = mode.emulation(for: tab)
        change(&next)
        mode.emulate(next, for: tab)
    }

    private func pick(_ title: String, on: Bool, help: String, @ViewBuilder _ items: () -> some View) -> some View {
        Menu {
            items()
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(on ? LabColours.text : LabColours.muted)
        }
        .menuStyle(.button)
        .buttonStyle(DevChipButton(on: on))
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help)
    }
}

/// A picker's chip, in the Lab's look: the accent's wash when it is set.
private struct DevChipButton: ButtonStyle {
    let on: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(on ? LabColours.agent.opacity(0.4) : LabColours.fill.opacity(configuration.isPressed ? 1.6 : 1)))
            .contentShape(Capsule())
    }
}
