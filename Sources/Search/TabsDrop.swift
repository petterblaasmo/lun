import SwiftUI
import UniformTypeIdentifiers

/// Something dragged over the tabs, down the column or across the top, where
/// no group's heading takes it (GroupHeadingDrop): a link opens as a tab, as
/// it always has, and a group carried by its heading goes among the groups
/// by where the hand is, the line showing where. Before, the heading's own
/// mark opened as an address and the group stayed (Search #2698). Held over
/// a tab, a folded group or a pin folder, it opens that (SpringOpen).
///
/// One for them all, which works out the row under the hand: a drop of its
/// own on every row would be a view more in each.
struct TabsDrop: DropDelegate {
    let browser: Browser
    /// A link is over them: the whole column, or row, greys.
    @Binding var landing: Bool
    /// Where a group let go at this point goes (GroupTree.landing), nil
    /// where it would stay.
    let place: (UUID, CGPoint) -> GroupPlace?
    /// What is under this point that a drag held there may open.
    let spot: (CGPoint) -> SpringPlace?
    /// The group whose tabs are level with this point.
    let group: (CGPoint) -> UUID?

    /// A picture too: it opens no tab, but it can be held over one.
    static let types: [UTType] = [.url, .text, .image]

    /// A row of Lun's own is what is dragged.
    static var own: Bool { OwnDrag.underWay || GroupLanding.shared.current != nil }

    /// Whether it may be a link, as far as can be told before it is let go.
    static func opens(_ info: DropInfo) -> Bool { !own && info.hasItemsConforming(to: [.url, .text]) }

    /// What the pointer says letting go would do: ⌥ copies a group
    /// (Browser.copyTabGroup), and what would do nothing says so.
    static func proposal(_ info: DropInfo) -> DropProposal? {
        if GroupLanding.shared.current != nil {
            return NSEvent.modifierFlags.contains(.option) ? DropProposal(operation: .copy) : nil
        }
        return opens(info) ? nil : DropProposal(operation: .forbidden)
    }

    func dropEntered(info: DropInfo) { aim(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        aim(info)
        return TabsDrop.proposal(info)
    }

    func dropExited(info: DropInfo) {
        landing = false
        GroupLanding.shared.show(nil)
        SpringOpen.shared.leave()
    }

    func performDrop(info: DropInfo) -> Bool {
        landing = false
        GroupLanding.shared.show(nil)
        let point = info.location
        // In a group this drag has opened, it stays there; over any other
        // it is a new tab like the rest.
        let into = group(point).flatMap { SpringOpen.shared.opened($0) ? $0 : nil }
        SpringOpen.shared.end(in: into)
        let providers = info.itemProviders(for: [.url, .text])
        let copying = NSEvent.modifierFlags.contains(.option)
        return GroupLanding.shared.letGo(providers) { id in
            if let place = place(id, point) { GroupLanding.land(id, at: place, copying: copying, in: browser) }
        } take: {
            browser.take(providers, inGroup: into)
        }
    }

    private func aim(_ info: DropInfo) {
        let opens = TabsDrop.opens(info)
        if landing != opens { landing = opens }
        // Another window's group has no place here.
        if let carried = GroupLanding.shared.current, browser.tabGroups.contains(where: { $0.id == carried }) {
            GroupLanding.shared.show(carried, going: place(carried, info.location), in: browser)
        }
        if TabsDrop.own {
            SpringOpen.shared.over(nil, in: browser)
        } else {
            SpringOpen.shared.over(info.location, in: browser, find: spot)
        }
    }
}

extension Browser {
    /// The tabs standing at `rect` as one item of the row, `id` the first of
    /// them, and where each is: one alone, or a pair's side by side, or one
    /// over the other down the column (`stacked`), or all of a named one's.
    func standing(_ id: Tab.ID, at rect: CGRect, stacked: Bool) -> [(id: Tab.ID, rect: CGRect)] {
        guard prefs.splitView, let pair = splits.first(where: { $0.left == id }) else { return [(id, rect)] }
        // Under a name of its own it is one line (SplitNameRow), and stands
        // for the page last gone to first.
        guard pair.name == nil else {
            let front = pair.focused ?? pair.left
            return ([front] + pair.tabs.filter { $0 != front }).map { ($0, rect) }
        }
        let each = (stacked ? rect.height : rect.width) / CGFloat(pair.tabs.count)
        return pair.tabs.enumerated().map { at, id in
            (id, stacked ? CGRect(x: rect.minX, y: rect.minY + each * CGFloat(at), width: rect.width, height: each)
                : CGRect(x: rect.minX + each * CGFloat(at), y: rect.midY - SplitTabHalf.pillHeight / 2, width: each, height: SplitTabHalf.pillHeight))
        }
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
