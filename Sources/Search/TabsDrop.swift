import SwiftUI

/// Something dragged over the tabs, down the column or across the top, where
/// no group's heading takes it (GroupHeadingDrop): a link opens as a tab, as
/// it always has, and a group carried by its heading goes among the groups
/// by where the hand is, the line showing where. Before, the heading's own
/// mark opened as an address and the group stayed (Search #2698).
struct TabsDrop: DropDelegate {
    let browser: Browser
    /// A link is over them: the whole column, or row, greys.
    @Binding var landing: Bool
    /// Where a group let go at this point goes (GroupTree.landing), nil
    /// where it would stay.
    let place: (UUID, CGPoint) -> GroupPlace?

    func dropEntered(info: DropInfo) { aim(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        aim(info)
        // ⌥ copies a group, and the pointer says so, as over a heading.
        return carried != nil && NSEvent.modifierFlags.contains(.option) ? DropProposal(operation: .copy) : nil
    }

    func dropExited(info: DropInfo) { leave() }

    func performDrop(info: DropInfo) -> Bool {
        leave()
        let providers = info.itemProviders(for: [.url, .text])
        let point = info.location
        let copying = NSEvent.modifierFlags.contains(.option)
        guard GroupLanding.shared.carried != nil,
              let provider = providers.first(where: { $0.canLoadObject(ofClass: String.self) }) else { return browser.take(providers) }
        GroupLanding.shared.carried = nil
        _ = provider.loadObject(ofClass: String.self) { text, _ in
            DispatchQueue.main.async {
                // Not a group after all, its drag let go elsewhere: a link.
                guard let id = text.flatMap(GroupLanding.group(in:)) else { _ = browser.take(providers); return }
                if let place = place(id, point) { GroupLanding.land(id, at: place, copying: copying, in: browser) }
            }
        }
        return true
    }

    /// The group in the hand, if that is what is dragged, and one of this
    /// window's: another window's has no place here.
    private var carried: UUID? {
        GroupLanding.shared.current.flatMap { id in browser.tabGroups.contains { $0.id == id } ? id : nil }
    }

    private func aim(_ info: DropInfo) {
        let group = GroupLanding.shared.current
        if landing != (group == nil) { landing = group == nil }
        if let carried { GroupLanding.shared.show(carried, going: place(carried, info.location), in: browser) }
    }

    private func leave() {
        landing = false
        GroupLanding.shared.show(nil)
    }
}

/// The line a group carried by its heading would land at (GroupLanding),
/// across the top, where a group has no block to draw it on: beside the
/// group, before its name or after its last tab.
struct StripLandingLine: View {
    /// The middle of it, in the row's space, nil out of sight.
    let place: (GroupLanding.Line) -> CGPoint?
    @Environment(\.spaceTint) private var tint
    @ObservedObject private var landing = GroupLanding.shared

    var body: some View {
        if let middle = landing.line.flatMap(place) {
            Capsule()
                .fill(Palette.accent(tint))
                .frame(width: 2, height: 18)
                .offset(x: middle.x - 1, y: middle.y - 9)
                .allowsHitTesting(false)
        }
    }
}
