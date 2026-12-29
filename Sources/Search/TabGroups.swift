import SwiftUI
import AppKit

/// Unshifted heading and member frames in the layout's named coordinate space.
struct GroupDropFrame: Equatable {
    let group: UUID
    var tab: UUID? = nil
    let rect: CGRect
}

struct GroupDropTarget: Equatable {
    let group: UUID
    var member: UUID? = nil
    var after = false
}

struct GroupDropFrames: PreferenceKey {
    static var defaultValue: [UUID: GroupDropFrame] = [:]

    static func reduce(value: inout [UUID: GroupDropFrame], nextValue: () -> [UUID: GroupDropFrame]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }

    static func resolve(_ point: CGPoint, frames: [UUID: GroupDropFrame],
                        groups: [TabGroup], excluding source: UUID, vertical: Bool) -> GroupDropTarget? {
        // Model group order gives overlapping regions a deterministic priority.
        for group in groups {
            let heading = frames[group.id]?.rect
            let members = frames.values.filter { $0.group == group.id && $0.tab != nil && $0.tab != source }
                .sorted { vertical ? $0.rect.minY < $1.rect.minY : $0.rect.minX < $1.rect.minX }
            let extent = members.reduce(heading ?? .null) { $0.union($1.rect) }
            guard extent.contains(point) else { continue }
            if heading?.contains(point) == true || group.collapsed || members.isEmpty {
                return GroupDropTarget(group: group.id)
            }
            let position = vertical ? point.y : point.x
            if let next = members.first(where: { position < (vertical ? $0.rect.midY : $0.rect.midX) }) {
                return GroupDropTarget(group: group.id, member: next.tab)
            }
            return GroupDropTarget(group: group.id, member: members.last?.tab, after: true)
        }
        return nil
    }
}

/// Where each tab in no group is drawn, in the row's space, for where a tab
/// carried out of its group lands among them (#1009), and for where one
/// carried off the row across the top comes back to. Written as the rows
/// are laid out and read once, when the tab is let go: a box rather than a
/// preference, so a row that moves redraws nothing (see ColumnFrames).
final class LooseFrames {
    var rects: [UUID: CGRect] = [:]
    /// What of the row shows, its tabs scrolled in it when they don't fit.
    var run: CGRect = .zero
    /// The row's own space in the window's.
    var origin: CGPoint = .zero
}

/// A tab of a group let go outside every group: in front of the tab in no
/// group it lands before, or after them all.
struct LooseDrop: Equatable {
    var before: UUID? = nil
}

extension GroupDropFrames {
    /// Where a tab carried out of its group lands, or nil when it stays:
    /// let go anywhere along its own group's run, its own place included
    /// (a hand that barely moved leaves nothing), level with another
    /// group's, or off to the side of the row. `loose` is the tabs in no
    /// group, by where they are drawn.
    static func leaving(_ point: CGPoint, frames: [UUID: GroupDropFrame], loose: [UUID: CGRect],
                        groups: [TabGroup], source: UUID, vertical: Bool) -> LooseDrop? {
        guard frames[source]?.tab == source else { return nil }
        let drawn = frames.values.map(\.rect) + Array(loose.values)
        let row = drawn.reduce(CGRect.null) { $0.union($1) }
        guard !row.isNull,
              vertical ? (row.minX...row.maxX).contains(point.x) : (row.minY...row.maxY).contains(point.y)
        else { return nil }
        let position = vertical ? point.y : point.x
        for group in groups {
            let run = frames.values.filter { $0.group == group.id }.reduce(CGRect.null) { $0.union($1.rect) }
            if !run.isNull, (vertical ? run.minY...run.maxY : run.minX...run.maxX).contains(position) { return nil }
        }
        let next = loose.filter { position < (vertical ? $0.value.midY : $0.value.midX) }
            .min { vertical ? $0.value.minY < $1.value.minY : $0.value.minX < $1.value.minX }
        return LooseDrop(before: next?.key)
    }
}

/// A group's mark: a dot in its colour, or a ring in `quiet` for one without
/// a colour. A pin folder has a folder there, so the two are told apart at a
/// glance (#1950). Decoration: what is said of a group is said in words.
/// With Increase Contrast on the dot has the ring too: orange on white, or
/// any of them on its own colour's wash, is too faint an edge by itself.
struct GroupMark: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let colour: Int?
    let size: CGFloat
    let quiet: Color

    var body: some View {
        let coloured = colour.map { $0 > 0 && Spaces.colours.indices.contains($0) } ?? false
        ZStack {
            if let colour, coloured { Circle().fill(Spaces.colours[colour]) }
            if !coloured || contrast == .increased { Circle().strokeBorder(quiet, lineWidth: 1.25) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A quiet name above the tabs it contains, in either layout.
struct GroupHeading: View {
    @Environment(\.greys) private var greys
    @ObservedObject var browser: Browser
    let group: TabGroup
    var horizontal = false
    var dragSpace: String? = nil
    /// In the column of icons (SideIcons.swift): the name's first letter in
    /// a short heading, the name itself in its tooltip.
    var compact = false

    @State private var draft = ""
    @State private var hovering = false
    @State private var dropping = false
    @FocusState private var focused: Bool
    /// Drawn in the map of every space's rows, not the column: renamed only
    /// in the column, or a second field takes the keys (see SideRow's editing).
    @Environment(\.inSpaceMap) private var inMap

    private var editing: Bool { !inMap && browser.editingGroupID == group.id }

    /// The ground's soft grey, as a tab's title is, so a space's Vivid colour
    /// leaves it over 4.5:1 where the opaque grey fell under 4; full ink with
    /// Settings › Appearance › Tabs › High contrast text.
    private func titleColour(hovering: Bool) -> Color {
        if browser.prefs.highContrastText { return Palette.ink }
        return hovering ? Palette.ink : greys.muted
    }

    /// Its height in the column, a little under a tab's.
    static let height: CGFloat = 24
    /// And in the column of icons.
    static let compactHeight: CGFloat = 18

    /// A test run's stand-in for a name drawn wider than measured here, as on
    /// another macOS (TabBar.measures): taken off every heading's width.
    static var testShortfall: CGFloat = 0

    /// Measured once a name: the row asks for every heading's on every redraw.
    private static var measured: [String: CGFloat] = [:]
    private static let font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
    static func width(for name: String, numbered: Bool = false) -> CGFloat {
        let text: CGFloat
        if let known = measured[name] {
            text = known
        } else {
            text = ceil((name as NSString).size(withAttributes: [.font: font]).width)
            if measured.count > 500 { measured.removeAll() }
            measured[name] = text
        }
        return text + 20 + (numbered ? 23 : 0) - testShortfall
    }

    var body: some View {
        if inMap {
            // Another space's, ready for a swipe: only its picture (see
            // SideRow's body).
            if compact { shortFace } else { longFace }
        } else {
            if compact { short } else { long }
        }
    }

    /// The column of icons' heading: the letter, a fold mark beside it.
    private var shortFace: some View {
        HStack(spacing: 2) {
            Text(group.name.first.map { String($0).uppercased() } ?? "•")
                .font(.system(size: 9.5, weight: .semibold))
            Image(systemName: "chevron.down")
                .font(.system(size: 6.5, weight: .bold))
                .rotationEffect(.degrees(group.collapsed ? -90 : 0))
        }
        .foregroundStyle(titleColour(hovering: hovering))
        .frame(maxWidth: .infinity)
        .frame(height: Self.compactHeight)
        .background { if !inMap { browser.warmth(on: group.id, corner: 6) } }
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(dropping ? greys.wash : (hovering ? greys.tileHover : greys.tile)))
    }

    private var short: some View {
        shortFace
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onTapGesture(perform: fold)
        .help(group.collapsed ? "\(group.name) — folded" : group.name)
        .modifier(SpokenHeading(kind: .group, name: group.name, folded: group.collapsed, fold: fold))
        .modifier(GroupHeadingShared(browser: browser, group: group, dragSpace: dragSpace, dropping: $dropping,
                                     height: Self.compactHeight))
        .onHover { hovering = $0 }
        .hoverGround(hovering)
        // Rename Group: no room for the name here, so it is typed beside.
        .popover(isPresented: Binding(get: { editing }, set: { if !$0 { browser.editingGroupID = nil } }),
                 hangingFrom: browser.prefs.sidePosition == .right ? .leading : .trailing) {
            TextField("Group name", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 160)
                .padding(10)
                .focused($focused)
                .onSubmit(commit)
                .onExitCommand { browser.editingGroupID = nil }
                .onAppear {
                    draft = group.name
                    DispatchQueue.main.async { focused = true }
                }
        }
    }

    /// In the column its mark stands where a pin folder has its folder, over
    /// its own tabs' icons, and its name over their titles. The fold mark
    /// comes under the pointer where a folder's is, so it takes no room of
    /// the name's. Across the top the band says which tabs are the group's.
    private var longFace: some View {
        HStack(spacing: 8) {
            if !horizontal {
                GroupMark(colour: group.colour, size: browser.prefs.sideMark / 2, quiet: titleColour(hovering: false))
                    .frame(width: browser.prefs.sideMark, height: browser.prefs.sideMark)
            }
            if editing {
                TextField("Group name", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: horizontal ? 12.5 : browser.prefs.sideTitle - 0.5, weight: .medium))
                    .frame(width: horizontal ? max(60, Self.width(for: group.name) - 20) : nil)
                    .focused($focused)
                    .onSubmit(commit)
                    .onExitCommand { browser.editingGroupID = nil }
            } else {
                Text(group.name)
                    .font(.system(size: horizontal ? 12.5 : browser.prefs.sideTitle - 1, weight: horizontal ? .medium : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if !horizontal { Spacer(minLength: 0) }
            if !editing, group.collapsed {
                // Under the rows' own numbers, 28 points from the edge.
                TabNumber(numbers: browser.tabNumbers, id: group.id, trailing: horizontal ? 0 : 18,
                          keepsRoom: horizontal && browser.prefs.showsTabShortcuts)
            }
        }
        .foregroundStyle(titleColour(hovering: false))
        .padding(.leading, horizontal ? 0 : Metrics.nestStep)
        .overlay(alignment: .leading) {
            if !editing && !horizontal {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .rotationEffect(.degrees(group.collapsed ? -90 : 0))
                    .frame(width: 10)
                    .foregroundStyle(titleColour(hovering: false))
                    .opacity(hovering ? 1 : 0)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: horizontal ? 28 : Self.height)
        .frame(maxWidth: horizontal ? nil : .infinity, alignment: .leading)
        .fixedSize(horizontal: horizontal, vertical: false)
        .background { if !inMap { browser.warmth(on: group.id) } }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(dropping ? greys.wash : (hovering ? greys.hover : .clear)))
    }

    private var long: some View {
        longFace
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture { if !editing { fold() } }
        .modifier(SpokenHeading(kind: .group, name: group.name, folded: group.collapsed, editing: editing, fold: fold))
        .modifier(GroupHeadingShared(browser: browser, group: group, dragSpace: dragSpace, dropping: $dropping,
                                     horizontal: horizontal, height: horizontal ? 28 : Self.height))
        .onHover { hovering = $0 }
        .hoverGround(hovering)
        .onChange(of: editing) { _, now in
            if now {
                draft = group.name
                DispatchQueue.main.async { focused = true }
            }
        }
        .onAppear {
            if editing {
                draft = group.name
                DispatchQueue.main.async { focused = true }
            }
        }
    }

    /// A click on the heading, and what it answers VoiceOver with.
    private func fold() {
        withAnimation(Motion.settle) { browser.toggleTabGroup(group.id) }
    }

    private func commit() {
        browser.renameTabGroup(group.id, to: draft)
        browser.editingGroupID = nil
    }
}

/// A group carried by its heading down the column (#1487), and where it
/// would land: a line over or under a group, drawn by that group's block
/// (GroupLandingLine), not its heading, so it stands under all it holds.
/// Apart from the browser, so only the lines redraw as the hand moves.
@MainActor
final class GroupLanding: ObservableObject {
    static let shared = GroupLanding()

    struct Line: Equatable {
        let group: UUID
        let below: Bool
    }

    @Published fileprivate(set) var line: Line?
    /// The group picked up by its heading: a system drag says what it
    /// carries only once let go, and the line needs it before.
    var carried: UUID? {
        didSet { session = nil }
    }
    /// The drag pasteboard's count when the drag that picked it up was
    /// first over a heading (its own, as it starts): a later drag of a
    /// link, with `carried` left from one let go elsewhere, is not it.
    private var session: Int?
    private init() {}

    /// The group carried in the drag under way, if it is one.
    var current: UUID? {
        guard let carried else { return nil }
        let count = NSPasteboard(name: .drag).changeCount
        if session == nil { session = count }
        return session == count ? carried : nil
    }

    func show(_ line: Line?) {
        if self.line != line { withAnimation(Motion.settle) { self.line = line } }
    }

    /// The line where `id` would go, none where it would stay.
    func show(_ id: UUID, going place: GroupPlace?, in browser: Browser) {
        let line = place.flatMap {
            GroupTree.landingLine(of: id, parent: $0.parent, before: $0.before, shown: browser.shownTabGroups,
                                  in: browser.tabGroups, copying: NSEvent.modifierFlags.contains(.option))
        }
        show(line.map { Line(group: $0.group, below: $0.below) })
    }

    /// `id` let go at `place`, or with ⌥ a copy of it.
    static func land(_ id: UUID, at place: GroupPlace, copying: Bool, in browser: Browser) {
        withAnimation(Motion.settle) {
            if copying {
                browser.copyTabGroup(id, into: place.parent, before: place.before)
            } else {
                browser.nestTabGroup(id, into: place.parent, before: place.before)
            }
        }
    }

    private static let mark = "search-group:"

    /// What a group's heading puts on the pasteboard as it is dragged.
    static func mark(_ id: UUID) -> String { mark + id.uuidString }

    /// The group a dragged heading carries, if `text` is its mark.
    static func group(in text: String) -> UUID? {
        guard text.hasPrefix(mark) else { return nil }
        return UUID(uuidString: String(text.dropFirst(mark.count)))
    }

    /// Something let go: the group a heading's drag carries handed to
    /// `land`, anything else to `take`. What it is is read only then.
    func letGo(_ providers: [NSItemProvider], land: @escaping (UUID) -> Void, take: @escaping () -> Bool) -> Bool {
        guard carried != nil,
              let provider = providers.first(where: { $0.canLoadObject(ofClass: String.self) }) else { return take() }
        carried = nil
        _ = provider.loadObject(ofClass: String.self) { text, _ in
            DispatchQueue.main.async {
                // Not a group after all, its drag let go elsewhere.
                if let id = text.flatMap(GroupLanding.group(in:)) { land(id) } else { _ = take() }
            }
        }
        return true
    }
}

/// The line a group carried by its heading would land at, on the group's
/// block in the column (SideBar.groupBlock): in the gap over or under it.
struct GroupLandingLine: View {
    let group: UUID
    @ObservedObject private var landing = GroupLanding.shared

    var body: some View {
        if let line = landing.line, line.group == group {
            PinFolderMark()
                .offset(y: (line.below ? 1 : -1) * 2)
                .frame(maxHeight: .infinity, alignment: line.below ? .bottom : .top)
        }
    }
}

/// A heading let go on another: across the top, in its place; down the
/// column, before, into or after it by the third of the heading the hand
/// is on (GroupTree.dropPlace). Down the column the line shows where
/// before and after are, and the heading's wash only into. A link let go on
/// it goes in it; held over it, folded, it opens (SpringOpen).
private struct GroupHeadingDrop: DropDelegate {
    let browser: Browser
    let group: TabGroup
    let horizontal: Bool
    let height: CGFloat
    @Binding var dropping: Bool

    func dropEntered(info: DropInfo) { aim(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        aim(info)
        return TabsDrop.proposal(info)
    }

    func dropExited(info: DropInfo) {
        dropping = false
        GroupLanding.shared.show(nil)
        SpringOpen.shared.leave()
    }

    func performDrop(info: DropInfo) -> Bool {
        dropping = false
        GroupLanding.shared.show(nil)
        SpringOpen.shared.end(in: group.id)
        let location = info.location
        let copying = NSEvent.modifierFlags.contains(.option)
        let providers = info.itemProviders(for: [.url, .text])
        return GroupLanding.shared.letGo(providers) { id in
            guard let index = browser.tabGroups.firstIndex(where: { $0.id == group.id }) else { return }
            // Across the top, where groups are drawn flat, it
            // takes this one's place, as it always has.
            if horizontal {
                if copying {
                    guard id != group.id else { return }
                    browser.copyTabGroup(id, into: group.parent, before: group.id)
                } else {
                    browser.moveTabGroup(id, to: index)
                }
            } else if let place = GroupTree.dropPlace(of: id, at: location.y, height: height, on: group, in: browser.tabGroups) {
                GroupLanding.land(id, at: place, copying: copying, in: browser)
            }
        } take: {
            // A link let go on its name goes in it.
            browser.take(providers, inGroup: group.id)
        }
    }

    private func aim(_ info: DropInfo) {
        let groups = browser.tabGroups
        guard !horizontal, let carried = GroupLanding.shared.current, groups.contains(where: { $0.id == carried }) else {
            dropping = GroupLanding.shared.current != nil || TabsDrop.opens(info)
            SpringOpen.shared.over(TabsDrop.own ? nil : .group(group.id), in: browser)
            return
        }
        let place = GroupTree.dropPlace(of: carried, at: info.location.y, height: height, on: group, in: groups)
        let into = place.map { $0.parent == group.id && $0.before == nil } ?? false
        dropping = into
        GroupLanding.shared.show(carried, going: into ? nil : place, in: browser)
    }
}

/// What both headings answer to: their place for a drop, a tab or a
/// group let go on them, being picked up, and their menu.
private struct GroupHeadingShared: ViewModifier {
    @ObservedObject var browser: Browser
    let group: TabGroup
    let dragSpace: String?
    @Binding var dropping: Bool
    /// Across the top, where its colour is the group's band (GroupBand):
    /// the swatches hang below the name.
    var horizontal = false
    /// The heading's height, for where on it another group is let go.
    var height: CGFloat = GroupHeading.height
    @State private var choosingColour = false

    func body(content: Content) -> some View {
        content
            .background {
                if let dragSpace {
                    GeometryReader { geometry in
                        Color.clear.preference(key: GroupDropFrames.self,
                                               value: [group.id: GroupDropFrame(group: group.id, rect: geometry.frame(in: .named(dragSpace)))])
                    }
                }
            }
            .onDrop(of: TabsDrop.types, delegate: GroupHeadingDrop(browser: browser, group: group, horizontal: horizontal,
                                                                   height: height, dropping: $dropping))
            .onDrag {
                GroupLanding.shared.carried = group.id
                return OwnDrag.carry(GroupLanding.mark(group.id))
            }
            .contextMenu {
                // First, as Chrome has it: a tab at the group's end, in front.
                Button("New Tab in Group") { browser.newTab(inGroup: group.id) }
                Divider()
                Button("Rename Group") { browser.editingGroupID = group.id }
                Button(group.collapsed ? "Expand Group" : "Collapse Group") { withAnimation(Motion.settle) { browser.toggleTabGroup(group.id) } }
                Button("Colour…") { choosingColour = true }
                // Into another group, set in under the one holding it, as
                // Move Folder To lists folders; out into the one around it.
                if browser.tabGroups.count > 1 {
                    Menu("Move Group Into") {
                        ForEach(browser.tabGroups.filter { $0.id != group.id }) { other in
                            Button(String(repeating: "    ", count: min(browser.groupDepth(other.id), Metrics.nestDeepest)) + other.name) {
                                withAnimation(Motion.settle) { browser.nestTabGroup(group.id, into: other.id) }
                            }
                            .disabled(group.parent == other.id
                                      || !GroupTree.canNest(group.id, into: other.id, in: browser.tabGroups))
                        }
                    }
                }
                if group.parent != nil {
                    Button("Move Out of Group") { withAnimation(Motion.settle) { browser.moveTabGroupOut(group.id) } }
                }
                // The whole group into another space, still a group there: Arc's
                // folders came in wherever Arc had them.
                if browser.prefs.usesSpaces, browser.spaces.count > 1 {
                    Menu("Move Group to Space") {
                        ForEach(browser.spaces.filter { $0.id != browser.spaceID }) { space in
                            Button {
                                browser.move(group: group.id, toSpace: space.id)
                            } label: {
                                Label(space.name, systemImage: space.symbol)
                            }
                        }
                    }
                }
                Divider()
                Button("Ungroup Tabs") { browser.removeTabGroup(group.id) }
                // Its pages pinned, in a folder of its name among the rows.
                if browser.canKeepAsFolder(group.id) {
                    Button("Keep as Folder") { withAnimation(Motion.settle) { browser.keepAsFolder(group.id) } }
                }
                // Out of the row with its pages let go, kept to bring back
                // from the Archive (#1407).
                Button("Archive Group") { browser.putGroupAway(group.id) }
                Button("Close Group") { browser.closeTabGroup(group.id) }
            }
            .popover(isPresented: $choosingColour,
                     hangingFrom: horizontal ? .bottom : (browser.prefs.sidePosition == .right ? .leading : .trailing)) {
                let index = group.colour ?? 0
                ColourSwatches(selected: Spaces.colours.indices.contains(index) ? index : 0) {
                    browser.setTabGroupColour(group.id, to: $0)
                }
                .padding(16)
            }
    }
}

/// An open group across the top, shown as one quiet band from its name to
/// its last tab, as the column shows a coloured group (#921). Each piece is
/// drawn behind its own heading or tab, under the place it is laid out at:
/// nothing extra in the row, nothing that moves as it scrolls, and a tab
/// carried by hand leaves its piece where its place is. Every piece but the
/// last reaches over the gap after it, so the band has no seams; only its
/// ends are round. The group's colour at the column's strength, or without
/// one the faint grey a pinned tab wears.
struct GroupBand: View {
    @Environment(\.greys) private var greys
    @Environment(\.colorScheme) private var scheme
    @Environment(\.recordsBands) private var records
    let group: TabGroup
    /// The heading or tab it is drawn behind, for the bench.
    let piece: UUID
    var first = false
    var last = false

    static let radius: CGFloat = 9
    /// A tab's height and a heading's: a pair in Split View is laid out as
    /// tall as the strip, and its piece would stand out above and below.
    static let height: CGFloat = 28

    private var fill: Color {
        if let colour = group.colour, let opacity = Spaces.wash(colour, dark: scheme == .dark) {
            return Spaces.colours[colour].opacity(opacity)
        }
        return greys.tile
    }

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: first ? Self.radius : 0,
                                           bottomLeadingRadius: first ? Self.radius : 0,
                                           bottomTrailingRadius: last ? Self.radius : 0,
                                           topTrailingRadius: last ? Self.radius : 0,
                                           style: .continuous)
        if records {
            shape.fill(fill)
                .frame(height: Self.height)
                // Inside the padding the piece itself, reaching over the
                // gap; outside it, what it is drawn behind.
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("strip")) }) { rect in
                    TabBar.drawnBands[piece, default: .init(group: group.id)].band = rect
                }
                .padding(.trailing, last ? 0 : -Metrics.tabGap)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("strip")) }) { rect in
                    TabBar.drawnBands[piece, default: .init(group: group.id)].item = rect
                }
                .allowsHitTesting(false)
        } else {
            shape.fill(fill)
                .frame(height: Self.height)
                .padding(.trailing, last ? 0 : -Metrics.tabGap)
                .allowsHitTesting(false)
        }
    }

    /// The open groups in `groups` that something follows in the row:
    /// another group, or with `looseAfter` the tabs in none. Their bands end
    /// with more air than a tab's gap (Air), so a tab after one, ⌘T's
    /// (#1151), plainly isn't in it. A folded group, or one last in the row,
    /// is spaced as before.
    static func spaced(_ groups: [TabGroup], looseAfter: Bool) -> Set<UUID> {
        Set(groups.enumerated().filter { index, group in
            !group.collapsed && (looseAfter || index < groups.count - 1)
        }.map(\.element.id))
    }

    /// The air after a band: with the row's gap on either side, `space`
    /// more than between two tabs, 10 points in all.
    struct Air: View {
        static let space: CGFloat = 8
        var body: some View {
            Color.clear
                .frame(width: Self.space - Metrics.tabGap, height: 1)
                .allowsHitTesting(false)
        }
    }

    /// What one piece was drawn over, and the piece itself, in the row's space.
    struct Drawn {
        var group: UUID
        var item: CGRect = .zero
        var band: CGRect = .zero
    }
}

/// Set on a row drawn off screen for the bench: its band pieces say where
/// they were drawn (TabBar.drawnBands). Never on the window's own row.
private struct RecordsBandsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var recordsBands: Bool {
        get { self[RecordsBandsKey.self] }
        set { self[RecordsBandsKey.self] = newValue }
    }
}
