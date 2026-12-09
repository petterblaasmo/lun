import SwiftUI

/// Settings › Spaces and profiles: the window's profile's spaces under the
/// Spaces row, in the order the swipe, ⌃1–⌃9 and the space menu follow, with
/// arrows to move each one and a handle to carry it. Both go through the
/// column's own move, so the order is kept, synced and followed by every
/// window of the profile.
struct SpaceList: View {
    @ObservedObject var browser: Browser
    @State private var dragging: UUID?

    var body: some View {
        if browser.spaces.count > 1 {
            VStack(spacing: 0) {
                ForEach(Array(browser.spaces.enumerated()), id: \.element.id) { index, space in
                    SpaceRow(space: space, index: index, count: browser.spaces.count, dragging: $dragging) { step in
                        withAnimation(Motion.settle) { browser.moveSpace(space.id, by: step) }
                    }
                    .onDrop(of: [.text], delegate: SpaceOrderDrop(browser: browser, target: space.id, dragging: $dragging))
                }
            }
        }
    }
}

/// One space: its icon, name and sign-ins, the arrows and the handle. One
/// view per space, so a change of order moves the row.
private struct SpaceRow: View {
    let space: Space
    let index: Int
    let count: Int
    @Binding var dragging: UUID?
    let move: (Int) -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            Rule()
            // In the rows' own icon column, so the names start where the
            // rows' titles do.
            HStack(alignment: .center, spacing: SettingsPanel.iconGap) {
                Image(systemName: space.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(space.tint ?? Palette.muted)
                    .frame(width: SettingsPanel.iconColumn)
                VStack(alignment: .leading, spacing: 4) {
                    Text(space.name)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                    Text(Spaces.ownsStore(space.id)
                         ? "Signed out, with its own cookies"
                         : "Signed in with your other spaces")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    OrderButtons(name: space.name, index: index, count: count, move: move)
                    handle
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .opacity(dragging == space.id ? 0.45 : 1)
        }
    }

    /// Carried up or down the list; the rows it passes make room as it
    /// comes. Two columns of three dots: SF Symbols has no 2×3 grip.
    private var handle: some View {
        HStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 2.5) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle()
                            .fill(hovering ? Palette.ink : Palette.muted)
                            .frame(width: 2.5, height: 2.5)
                    }
                }
            }
        }
        .frame(width: 24, height: 24)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hovering ? Palette.fillHover : .clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: hovering)
        .help("Drag to reorder")
        .accessibilityLabel("Reorder \(space.name)")
        .onDrag {
            dragging = space.id
            return NSItemProvider(object: space.id.uuidString as NSString)
        } preview: {
            HStack(spacing: 8) {
                Image(systemName: space.symbol)
                    .foregroundStyle(space.tint ?? Palette.muted)
                Text(space.name)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Palette.ground, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        }
    }
}

/// A space carried over another takes its place as it comes, as a tab
/// carried over another row does.
private struct SpaceOrderDrop: DropDelegate {
    let browser: Browser
    let target: UUID
    @Binding var dragging: UUID?

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target,
              let to = browser.spaces.firstIndex(where: { $0.id == target }) else { return }
        withAnimation(Motion.settle) { browser.moveSpace(dragging, to: to) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: dragging == nil ? .forbidden : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        withAnimation(Motion.quick) { dragging = nil }
        return true
    }
}
