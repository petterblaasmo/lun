import SwiftUI

// A pin folder's heading among the pinned rows (see PinFolders.swift): a
// fold mark, a folder and its name, set in by how deep it is. A click folds
// or opens it; its menu renames, nests, makes one inside, or deletes it.
// With icons only, the name's first letter and the fold mark, the name in
// its tooltip, as a group's heading has it.

struct PinFolderHeading: View {
    @Environment(\.greys) private var greys
    @ObservedObject var browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    /// For the row's size: a tab's own, the larger ones and all.
    @ObservedObject var prefs: Preferences
    let folder: PinFolder
    let depth: Int
    var compact = false
    /// Not to be pressed: another space's rows passing in a swipe.
    var interactive = true
    /// A pin carried over it would go in.
    var target = false

    /// A test run's solid colour in place of a folder's glyph, so a picture
    /// tells the headings apart (Bench layershot's "paintFolders").
    @MainActor static var painted: [UUID: NSColor] = [:]

    @State private var draft = ""
    @State private var hovering = false
    @State private var spot = FolderPeek.Spot()
    @FocusState private var focused: Bool

    /// A heading's height: a tab row's, so a folder sits among the pins as
    /// one more of them; with icons only, a group heading's.
    static func height(_ prefs: TabLayout, compact: Bool) -> CGFloat {
        compact ? GroupHeading.compactHeight : prefs.sideRow
    }

    /// The width a tab row gives its site's icon (SideRow's Mark).
    private var mark: CGFloat { prefs.sideMark - 1 }

    private var editing: Bool { interactive && browser.editingPinFolder == folder.id }

    /// Folded or opened from its heading, by a click or its menu: with
    /// motion, as a group's heading folds; at once under Reduce Motion.
    /// From the menu it used to be at once (#1324). Opening, its lines grow
    /// in (AnyTransition.folded). Folding, they close up while still laid
    /// out (foldingPinFolders), and the folder folds once they have: a line
    /// taken out is laid out no more, and the lines under it slid up
    /// through it as it faded where it stood.
    static func fold(_ id: UUID, in browser: Browser) {
        guard let folder = browser.pinFolders.first(where: { $0.id == id }) else { return }
        let motion = Motion.settle
        if folder.collapsed || motion == nil {
            browser.foldingPinFolders.remove(id)
            withAnimation(motion) { browser.togglePinFolder(id) }
        } else if browser.foldingPinFolders.contains(id) {
            // Pressed again while it folds: it opens back out.
            withAnimation(motion) { _ = browser.foldingPinFolders.remove(id) }
        } else {
            withAnimation(motion, completionCriteria: .logicallyComplete) {
                _ = browser.foldingPinFolders.insert(id)
            } completion: { [weak browser] in
                guard let browser, browser.foldingPinFolders.contains(id) else { return }
                browser.foldingPinFolders.remove(id)
                browser.setPinFolderFolded(id, true)
            }
        }
    }

    /// Folded, or folding.
    private var shut: Bool { folder.collapsed || browser.foldingPinFolders.contains(folder.id) }

    var body: some View {
        if interactive {
            controls(Group { if compact { short } else { long } }.background(ground))
        } else {
            // One of the map's: only its picture (see SideRow's body).
            Group { if compact { shortFace } else { longFace } }.background(ground)
        }
    }

    private var ground: some View {
        RoundedRectangle(cornerRadius: compact ? 6 : 9, style: .continuous)
            .fill(target ? greys.wash : (hovering ? (compact ? greys.tileHover : greys.hover) : (compact ? greys.tile : .clear)))
    }

    private func controls(_ content: some View) -> some View {
        content
        .contentShape(RoundedRectangle(cornerRadius: compact ? 6 : 9, style: .continuous))
        .onTapGesture { if !editing { Self.fold(folder.id, in: browser) } }
        .onHover { on in
            hovering = on
            // A look inside, folded, when it is asked for (FolderPeek.swift).
            if measured { FolderPeek.hover(on, folder: folder.id, view: spot.view, in: browser) }
        }
        .hoverGround(hovering)
        // Only while it can open: off, the heading is what it always was.
        .background { if measured { FolderPeek.Holder(spot: spot) } }
        .onDisappear { if measured { FolderPeek.gone(folder.id, from: browser) } }
        // With icons only the name is typed beside it, not in it.
        .modifier(SpokenHeading(kind: .folder, name: folder.name, folded: shut, editing: editing && !compact) { Self.fold(folder.id, in: browser) })
        .contextMenu { menu }
    }

    private var shortFace: some View {
        HStack(spacing: 2) {
            Text(folder.name.first.map { String($0).uppercased() } ?? "•")
                .font(.system(size: 9.5, weight: .semibold))
            Image(systemName: "chevron.down")
                .font(.system(size: 6.5, weight: .bold))
                .rotationEffect(.degrees(shut ? -90 : 0))
        }
        .foregroundStyle(titleColour(hovering: hovering))
        .frame(maxWidth: .infinity)
        .frame(height: GroupHeading.compactHeight)
    }

    private var short: some View {
        shortFace
        // The peek says its name, and more.
        .help(peeks ? "" : folder.collapsed ? "\(folder.name) — folded" : (tip.isEmpty ? folder.name : "\(folder.name) — \(tip)"))
        .popover(isPresented: Binding(get: { editing }, set: { if !$0 { browser.editingPinFolder = nil } }),
                 hangingFrom: browser.prefs.sidePosition == .right ? .leading : .trailing) {
            field
                .frame(width: 160)
                .padding(10)
                .onAppear {
                    draft = folder.name
                    DispatchQueue.main.async { focused = true }
                }
        }
    }

    private var longFace: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: prefs.roomyTabs ? 9.5 : 8.5, weight: .semibold))
                .rotationEffect(.degrees(shut ? 0 : 90))
                .frame(width: 10)
            HStack(spacing: 8) {
                // The folder where a tab's icon is, as large; its name as a tab's title.
                if Store.testing, let paint = Self.painted[folder.id] {
                    Rectangle().fill(Color(nsColor: paint)).frame(width: mark, height: mark)
                } else {
                    Image(systemName: glyph)
                        .font(.system(size: mark * 0.8))
                        .frame(width: mark, height: mark)
                }
                if editing {
                    field
                } else {
                    Text(folder.name)
                        .font(.system(size: prefs.sideTitle, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(titleColour(hovering: false))
        .padding(.horizontal, 10)
        .padding(.leading, Metrics.nestInset(depth))
        .frame(height: Self.height(layout, compact: false))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var long: some View {
        longFace
        .help(tip)
        .onChange(of: editing) { _, now in
            if now {
                draft = folder.name
                DispatchQueue.main.async { focused = true }
            }
        }
        .onAppear {
            if editing {
                draft = folder.name
                DispatchQueue.main.async { focused = true }
            }
        }
    }

    /// List a folded folder's pages on, for a heading that is pressed: where it
    /// is, for its list (FolderPeek.swift).
    private var measured: Bool { interactive && prefs.pinFolderPeek }

    /// Its list can open, folded with pages of its own: the list names it.
    private var peeks: Bool { measured && !browser.folderPeek(folder.id).isEmpty }

    /// A live folder's mark is the feed's, open or folded alike.
    private var glyph: String {
        if folder.isLive { return "dot.radiowaves.up.forward" }
        return shut ? "folder" : "folder.fill"
    }

    /// As a group's heading (GroupHeading.titleColour): the ground's soft
    /// grey; full ink with Settings › Appearance › Tabs › High contrast text.
    private func titleColour(hovering: Bool) -> Color {
        if prefs.highContrastText { return Palette.ink }
        return hovering ? Palette.ink : greys.muted
    }

    /// A live folder's feed, or that its last fetch failed: nothing louder.
    private var tip: String {
        guard let feed = folder.feed else { return "" }
        if LiveFolders.failed.contains(folder.id) { return "Couldn’t refresh" }
        return feed.host() ?? feed.absoluteString
    }

    private var field: some View {
        TextField("Folder name", text: $draft)
            .textFieldStyle(.plain)
            .font(.system(size: prefs.sideTitle, weight: .medium))
            .focused($focused)
            .onSubmit(commit)
            .onExitCommand { browser.editingPinFolder = nil }
    }

    private func commit() {
        browser.renamePinFolder(folder.id, to: draft)
        browser.editingPinFolder = nil
    }

    @ViewBuilder
    private var menu: some View {
        let folders = browser.pinFolders
        Button("Rename Folder") { browser.editingPinFolder = folder.id }
        Button(shut ? "Expand Folder" : "Collapse Folder") { Self.fold(folder.id, in: browser) }
        if folder.isLive {
            Button("Refresh") { LiveFolders.refresh(folder.id, in: browser.spaceID) }
        } else {
            Button("New Folder Inside") { browser.newPinFolder(in: folder.id) }
                .disabled(!PinTree.canMake(in: folder.id, in: folders))
            Button("New Live Folder Inside…") { LiveFolders.ask(for: browser, in: folder.id) }
                .disabled(!PinTree.canMake(in: folder.id, in: folders))
        }
        Menu("Move Folder To") {
            Button("Top of Pinned Rows") { browser.movePinFolder(folder.id, into: nil) }
                .disabled(folder.parent == nil)
            let others = PinFolderMenu.entries(folders).filter { $0.folder.id != folder.id }
            if !others.isEmpty { Divider() }
            ForEach(others, id: \.folder.id) { entry in
                Button(entry.title) { browser.movePinFolder(folder.id, into: entry.folder.id) }
                    .disabled(folder.parent == entry.folder.id || !PinTree.canMove(folder.id, into: entry.folder.id, in: folders))
            }
        }
        // The whole folder into another space, still a folder there, as
        // Move Group to Space takes a group (#1471).
        if browser.showsSpaces {
            Menu("Move Folder to Space") {
                ForEach(browser.spaces.filter { $0.id != browser.spaceID }) { space in
                    Button {
                        browser.move(pinFolder: folder.id, toSpace: space.id)
                    } label: {
                        Label(space.name, systemImage: space.symbol)
                    }
                }
                if browser.spaces.count > 1 { Divider() }
                Button("New Space…") {
                    browser.askForSpace { space in
                        browser.move(pinFolder: folder.id, toSpace: space.id) {
                            browser.switchSpace(to: space.id, keepsPin: false)
                        }
                    }
                }
            }
            .help("Pages moved to a Space with different sign-ins reopen there.")
        }
        Divider()
        Button("Delete Folder") { browser.deletePinFolder(folder.id) }
        if !folder.isLive && browser.hasPins(inFolder: folder.id) {
            Button("Delete Folder and Pins") { browser.deletePinFolder(folder.id, deletingPins: true) }
        }
    }
}

/// One post of a live folder (LiveFolders.swift): its title, set in under
/// the folder's heading. A click opens it in a new tab; it is never a pin,
/// and nothing carries it. With icons only, a tile with the post's title in
/// its tooltip.
struct FeedItemRow: View {
    @Environment(\.greys) private var greys
    let browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    @ObservedObject var prefs: Preferences
    let item: FeedItem
    let depth: Int
    var compact = false
    var interactive = true

    @State private var hovering = false

    var body: some View {
        if interactive {
            face
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .pressed { browser.openFeedItem(item) }
                .onHover { hovering = $0 }
                .help(compact ? item.title : item.link.absoluteString)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(.isLink)
        } else {
            // One of the map's: only its picture (see SideRow's body).
            face
        }
    }

    private var face: some View {
        Group {
            if compact {
                Image(systemName: "doc.text")
                    .font(.system(size: 11))
                    .frame(width: Metrics.iconTile, height: Metrics.iconTile)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text")
                        .font(.system(size: prefs.sideTitle - 3))
                        .frame(width: prefs.sideMark - 1)
                    Text(item.title)
                        .font(.system(size: prefs.sideTitle))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.leading, Metrics.nestInset(depth))
                .frame(height: layout.sideRow)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(prefs.highContrastText || hovering ? Palette.ink : Palette.soft)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hovering ? greys.hover : .clear))
    }
}

/// The folders as a menu lists them: in drawn order, each set in under the
/// one that holds it.
enum PinFolderMenu {
    struct Entry { let folder: PinFolder; let title: String }

    /// A live folder is left out: nothing is moved into one. Set in four
    /// spaces a level, up to as many levels as the column sets in
    /// (Metrics.nestDeepest), so a deep folder's name isn't pushed off a
    /// menu's edge.
    static func entries(_ folders: [PinFolder]) -> [Entry] {
        let open = folders.filter { !$0.isLive }.map { folder -> PinFolder in
            var folder = folder
            folder.collapsed = false
            return folder
        }
        return PinTree.lines(pins: [], folders: open).compactMap { line in
            guard case .folder(let folder, let depth) = line else { return nil }
            return Entry(folder: folder, title: String(repeating: "    ", count: min(depth, Metrics.nestDeepest)) + folder.name)
        }
    }
}

/// Where a carried pin would go beside another: a thin line over or under
/// that row.
struct PinFolderMark: View {
    @Environment(\.spaceTint) private var tint

    var body: some View {
        Capsule()
            .fill(Palette.accent(tint))
            .frame(height: 2)
            .padding(.horizontal, 6)
            .allowsHitTesting(false)
    }
}

/// Where each line of the pinned rows was drawn, for where a pin let go
/// among them goes. Kept outside SwiftUI's state: measuring redraws nothing.
final class PinLineFrames {
    var rects: [UUID: CGRect] = [:]
    /// The lines' frames as they were when a row was picked up to carry
    /// among them, until it is let go (SideBar.measuredPinLines).
    var rest: [UUID: CGRect]?
}

/// Where a pin folder carried by its heading would go (SideBar.foldered):
/// as tall as it and all it holds, its name at the top, faint, as a
/// carried row's ghost is (RowGhost).
struct FolderGhost: View {
    @Environment(\.greys) private var greys
    let folder: PinFolder
    let height: CGFloat
    /// Its heading's height, where the name stands.
    let heading: CGFloat
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let mark = RowGhost.mark(size)
        HStack(spacing: 8) {
            Image(systemName: "folder")
                .font(.system(size: mark * 0.8))
                .frame(width: mark, height: mark)
            Text(folder.name)
                .font(.system(size: size))
                .lineLimit(1)
                .foregroundStyle(Palette.muted)
            Spacer(minLength: 0)
        }
        .opacity(0.6)
        .padding(.leading, 10)
        .frame(height: heading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(height: height)
        .background(shape.fill(greys.hover))
        .overlay { shape.strokeBorder(Palette.drop, lineWidth: 1) }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}
