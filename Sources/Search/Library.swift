import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

// The Library, as Arc's (#1236, upstream Search #2213): what you fetched and
// what left the column, as the page before the column's first space. Two
// fingers sideways past that space bring it, following the fingers as a
// space does (SpaceSwipe), and so does the door at the column's foot, from
// any space. The column of icons is too narrow for it: there it hangs off
// its door, over the page, as the bookmarks list does (LibraryHang).
// Nothing new is kept for it: the files are the downloads list
// (Loot.kept) and whatever else lies in the Downloads folder, the closed
// tabs are the archive's (Archive) and the groups PutAwayGroups'. The
// Downloads and Archive pages are still where each is managed; this is the
// place to find one again quickly.

/// The Library's places, along its top.
enum LibraryPlace: String, CaseIterable, Identifiable {
    case bookmarks
    case downloads
    /// The pictures and films among the files, large.
    case media
    /// The tabs that closed and the groups put away (Archive.swift).
    case archive

    var id: Self { self }

    /// The place last shown, in any window: where the Library opens.
    /// Remembered as a plain key, not a setting: it is chosen in the
    /// Library itself (as BookmarksLayout is).
    static let key = "library.place"

    static var kept: LibraryPlace {
        get { Store.settings.string(forKey: key).flatMap(LibraryPlace.init) ?? .downloads }
        set { Store.settings.set(newValue.rawValue, forKey: key) }
    }

    var title: String {
        switch self {
        case .bookmarks: return "Bookmarks"
        case .media: return "Media"
        case .downloads: return "Downloads"
        case .archive: return "Archive"
        }
    }

    /// Its sign along the top: in a column 248 points wide the four
    /// names don't fit side by side, and "Downloads" was cut short.
    var symbol: String {
        switch self {
        case .bookmarks: return "bookmark"
        case .media: return "photo.on.rectangle"
        case .downloads: return "arrow.down.circle"
        case .archive: return "archivebox"
        }
    }
}

enum Library {
    /// Files listed at most: the folder of someone who never empties it
    /// holds thousands, and nobody scrolls back that far in a column.
    static let most = 300

    /// What the folder holds, as the downloads list's entries: its files
    /// and packages (an app), not its folders, hidden files or a download
    /// still coming in. Read off the main thread.
    static func folder(_ url: URL) -> [Keep] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isPackageKey, .addedToDirectoryDateKey, .contentModificationDateKey]
        guard let names = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        else { return [] }
        return names.compactMap { file in
            guard let values = try? file.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true || values.isPackage == true,
                  !["download", "crdownload", "part"].contains(file.pathExtension.lowercased())
            else { return nil }
            let date = values.addedToDirectoryDate ?? values.contentModificationDate ?? .distantPast
            return Keep(name: file.lastPathComponent, from: "", path: file.path, date: date)
        }
    }

    /// The downloads list and the folder together, newest first: a file in
    /// both is the list's, which knows where it came from. Only files still
    /// there; `exists` asks the disk, off the main thread.
    static func files(kept: [Keep], folder: [Keep], exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [Keep] {
        var seen = Set<String>()
        var all: [Keep] = []
        for keep in kept + folder {
            let path = URL(fileURLWithPath: keep.path).standardizedFileURL.path
            guard seen.insert(path).inserted, exists(keep.path) else { continue }
            all.append(keep)
        }
        return Array(all.sorted { $0.date > $1.date }.prefix(most))
    }

    /// A picture or a film, by its name: what Media shows.
    static func isMedia(_ name: String) -> Bool {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .audiovisualContent)
    }

    /// The files with every word typed in their name or where they came from.
    static func matching(_ files: [Keep], _ hunt: String) -> [Keep] {
        let words = hunt.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return files }
        return files.filter { keep in
            let text = (keep.name + " " + keep.from).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }
}

/// Where the Library stands in a window's column. Kept apart from the
/// browser, for the few views that show it: published there, each swipe to
/// it drew the whole window again as the fingers set off.
final class LibrarySlide: ObservableObject {
    enum Place {
        case away
        /// In sight and moving, a page before the rows: where the fingers
        /// or the slide have them (Browser.spaceSwipe).
        case moving
        /// In the rows' place, them out of sight.
        case open
    }

    @Published fileprivate(set) var place = Place.away
    /// Open, or on its way to be: what the door at the foot shows and its
    /// next press turns round.
    @Published fileprivate(set) var coming = false
    /// Hanging off its door, in the column of icons (LibraryHang).
    @Published var hangs = false

    /// The bookmark folders open in it, kept from one time it is in to the
    /// next; nil before the first.
    var folders: Set<Bookmark.ID>?
}

extension Browser {
    /// The Library in the column's place, or on its way there. Set, it is
    /// there or gone at once (toggleLibrary slides it).
    var libraryOpen: Bool {
        get { librarySlide.coming }
        set {
            librarySlide.coming = newValue
            // A slide or a stroke on its way there goes no further.
            let moving = librarySlide.place == .moving
            if moving { SwipeGlide.pause() }
            placeLibrary(newValue ? .open : .away)
            if moving { spaceSwipe = 0 }
        }
    }

    /// The door at the foot: the Library in, or out again.
    func toggleLibrary() {
        if layout.iconColumn { return librarySlide.hangs.toggle() }
        if librarySlide.coming { SpaceSwipe.shared.closeLibrary(self) } else { SpaceSwipe.shared.openLibrary(self) }
    }

    func libraryComes(_ comes: Bool) {
        if librarySlide.coming != comes { librarySlide.coming = comes }
    }

    func placeLibrary(_ place: LibrarySlide.Place) {
        let was = librarySlide.place
        guard place != was else { return }
        librarySlide.place = place
        // Moving, it has the place before the rows, which from any space but
        // the first is another space's in the map (mapSlot): out of its way,
        // and back once it stands. Not told from the first, where nothing is
        // there: the map drawn again held the rows back from the fingers.
        guard was == .moving || place == .moving, spaces.first?.id != spaceID || profileBeyond(-1) != nil else { return }
        mapDrawn.value += 1
        besideDrawn.value += 1
    }
}

/// The door at the column's foot that brings the Library in. It stands for
/// what the Library took in too: a file coming in is drawn round it, and
/// resting on it brings the downloads card (FetchDoor), and the card ⇧⌘B
/// opens for a bookmark hangs off it.
struct LibraryDoor: View {
    let browser: Browser
    @ObservedObject private var slide: LibrarySlide
    /// The downloads it shows; nil where they have a button of their own.
    private let fetches: Fetches?
    private let edge: Edge
    private let live: Bool

    init(browser: Browser, fetches: Fetches? = nil, arrowEdge edge: Edge = .bottom, live: Bool = true) {
        self.browser = browser
        slide = browser.librarySlide
        self.fetches = fetches
        self.edge = edge
        self.live = live
    }

    var body: some View {
        if let fetches {
            FetchDoor(browser: browser, fetches: fetches, arrowEdge: edge, live: live, library: slide.coming || slide.hangs)
        } else {
            Door(icon: "square.stack", on: slide.coming || slide.hangs, help: "Library") { browser.toggleLibrary() }
        }
    }
}

/// The Library off its door in the column of icons: the panel the wide
/// column shows, over the page, a little wider than it has it there.
struct LibraryHang: ViewModifier {
    let browser: Browser
    @ObservedObject var slide: LibrarySlide
    let edge: Edge

    init(browser: Browser, edge: Edge) {
        self.browser = browser
        slide = browser.librarySlide
        self.edge = edge
    }

    func body(content: Content) -> some View {
        content
            .popover(isPresented: $slide.hangs, hangingFrom: edge) { Self.panel(browser) }
            // Its door gone with the column of icons: not up again with the next.
            .onDisappear { slide.hangs = false }
    }

    /// As wide as the bookmarks list.
    static func panel(_ browser: Browser) -> some View {
        LibraryPanel(browser: browser)
            .padding(12)
            .frame(width: 280, height: 440)
    }
}

/// The Library's own sign, and round it how far the files coming in have
/// got: the ring the downloads button fills with, outside the sign so it is
/// the same button all along. A check in its place a moment once they are in.
struct LibraryGlyph: View {
    @ObservedObject var fetches: Fetches
    var tint: Color
    var check = false

    private var coming: Bool { fetches.showing && !fetches.done }

    var body: some View {
        ZStack {
            if check {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.soft)
                    .transition(.opacity)
            } else {
                Image(systemName: "square.stack")
                    .font(.system(size: 12.5))
                    .foregroundStyle(tint)
                    .scaleEffect(coming ? 0.78 : 1)
                    .transition(.opacity)
            }
            if coming {
                if let fraction = fetches.fraction {
                    ZStack {
                        Circle()
                            .stroke(Palette.muted.opacity(0.3), lineWidth: 1.5)
                        Circle()
                            .trim(from: 0, to: max(0.02, fraction))
                            .stroke(Palette.soft, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(Motion.quick, value: fraction)
                    }
                    .frame(width: 20, height: 20)
                    .transition(.opacity)
                } else {
                    // No size given: turning, on Core Animation's time.
                    Ring(size: 20)
                        .transition(.opacity)
                }
            }
        }
        .frame(width: 20, height: 20)
        .animation(Motion.quick, value: coming)
    }
}

/// Content made again only as the Library comes and goes.
struct LibrarySided<Content: View>: View {
    @ObservedObject var slide: LibrarySlide
    @ViewBuilder var content: (LibrarySlide.Place) -> Content

    var body: some View { content(slide.place) }
}

/// The column's own rows, out of sight and out of reach while the Library
/// stands in their place. On its way, the swipe has them in the map
/// (SwipeHides).
struct LibraryHides: ViewModifier {
    @ObservedObject var slide: LibrarySlide
    /// False in the column of icons, whose Library hangs off its door.
    let shows: Bool

    func body(content: Content) -> some View {
        let hidden = shows && slide.place == .open
        content
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
    }
}

/// The Library as a page of the column: a page before the rows while they
/// move, in their place once it is open.
struct LibraryPage: View {
    let browser: Browser
    @ObservedObject var slide: LibrarySlide
    let width: CGFloat
    let inset: CGFloat

    var body: some View {
        if slide.place != .away {
            LibraryPanel(browser: browser)
                .padding(.horizontal, inset)
                // A long list is cut short of the foot's buttons.
                .padding(.bottom, 8)
                .frame(width: width)
                .modifier(LibraryShift(offset: browser.spaceSwipeOffset, slide: slide, width: width))
                // Let a press through while it moves: to the fingers.
                .allowsHitTesting(slide.place == .open)
                // With Reduce Motion it fades, as nothing slides.
                .transition(Motion.reduced ? .opacity : .identity)
        }
    }
}

/// Moved with the rows, its own page's width before them.
private struct LibraryShift: ViewModifier {
    @ObservedObject var offset: SwipeOffset
    @ObservedObject var slide: LibrarySlide
    let width: CGFloat
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        // On the screen's own pixels, as the rows are (SwipeShift).
        content.offset(x: slide.place == .moving ? ((offset.value - width) * scale).rounded() / scale : 0)
    }
}

/// The Library itself, straight on the column's ground as a space's rows
/// are: its places along the top, the field under them, and what the place
/// holds.
struct LibraryPanel: View {
    @ObservedObject var browser: Browser
    @ObservedObject var loot: Loot
    @ObservedObject var archive: Archive
    @ObservedObject private var away = PutAwayGroups.shared

    /// The downloads list and the folder, read when it comes in and again
    /// as the list changes.
    @State private var files: [Keep] = []
    /// The bookmark folders open in the list.
    @State private var expanded: Set<Bookmark.ID>
    @State private var hunt = ""
    @FocusState private var hunting: Bool

    init(browser: Browser) {
        self.browser = browser
        loot = browser.loot
        archive = browser.archive
        _expanded = State(initialValue: browser.librarySlide.folders ?? BookmarksDropdown.opening(browser.bookmarks.roots))
    }

    private var place: Binding<LibraryPlace> {
        Binding(get: { browser.libraryPlace }, set: { browser.libraryPlace = $0 })
    }

    private func close() {
        if browser.librarySlide.hangs { browser.librarySlide.hangs = false } else { SpaceSwipe.shared.closeLibrary(browser) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                Text("Library")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                tools
            }
            .padding(.leading, 8)
            .frame(height: 26)
            Segmented(options: LibraryPlace.allCases.map { ($0, $0.symbol) }, selection: place, wide: true, symbols: \.title)
            Hunt(text: $hunt, prompt: "Search", focus: $hunting)
            ScrollView {
                shown
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 4)
            }
            .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Library")
        .asksSitesForIcons(in: browser)
        .onExitCommand(perform: close)
        .task(id: loot.kept.map(\.path) + [browser.downloadsFolder.path]) {
            let kept = loot.kept
            let folder = browser.downloadsFolder
            files = await Task.detached(priority: .userInitiated) {
                Library.files(kept: kept, folder: Library.folder(folder))
            }.value
        }
    }

    /// What the place can do beyond its list, beside the title.
    @ViewBuilder
    private var tools: some View {
        switch browser.libraryPlace {
        case .bookmarks:
            // The page in front kept, or the card for it if it was already:
            // it hangs off the Library's door, below. Hanging itself, the
            // Library goes for it, and for the page of bookmarks.
            if let tab = browser.active {
                BookmarkDoor.Watched(bookmarks: browser.bookmarks, tab: tab) { kept in
                    Door(icon: kept ? "bookmark.fill" : "bookmark", help: kept ? "Edit This Bookmark\u{2026}" : "Add This Page") {
                        browser.librarySlide.hangs = false
                        browser.bookmarkCurrent()
                    }
                }
            }
            Door(icon: "square.and.pencil", help: "Manage Bookmarks\u{2026}") {
                browser.librarySlide.hangs = false
                browser.bookmarking = true
            }
        case .downloads, .media:
            Door(icon: "folder", help: "Open the Downloads Folder") {
                NSWorkspace.shared.open(browser.downloadsFolder)
            }
        case .archive:
            EmptyView()
        }
    }

    @ViewBuilder
    private var shown: some View {
        switch browser.libraryPlace {
        case .bookmarks: bookmarked
        case .media: media
        case .downloads: downloads
        case .archive: archived
        }
    }

    // MARK: - bookmarks

    /// The same list the bookmark button opens where there is one, folders
    /// and all; searched, the sites found, each with where it is kept.
    @ViewBuilder
    private var bookmarked: some View {
        let bookmarks = browser.bookmarks
        if bookmarks.isEmpty {
            Nothing("Pages you bookmark show here.")
        } else if hunt.allSatisfy(\.isWhitespace) {
            BookmarkOutline(bookmarks: bookmarks, expanded: $expanded, browser: browser) { pick($0) } openInNewTab: {
                browser.pickBookmark($0, inNewTab: true)
            }
            .onChange(of: expanded) { _, now in browser.librarySlide.folders = now }
        } else {
            let found = bookmarks.matches(hunt).filter { !$0.node.isFolder }
            if found.isEmpty {
                Nothing("Nothing matches.")
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(found, id: \.node.id) { hit in
                        BookmarkRow(node: hit.node, path: hit.path) {
                            if let url = hit.node.url.flatMap(URL.init(string:)) { pick(url) }
                        }
                    }
                }
            }
        }
    }

    /// A bookmark opened where you are, and the tabs back to see it among.
    private func pick(_ url: URL) {
        browser.pickBookmark(url)
        close()
    }

    /// A bookmark found: its site's icon, its name, and its folders and site.
    private struct BookmarkRow: View {
        let node: Bookmark
        let path: [String]
        let open: () -> Void

        private var about: String {
            [path.joined(separator: " \u{203A} "), node.host ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        }

        var body: some View {
            RowButton(ground: true, action: open) {
                HStack(spacing: 10) {
                    RowIcon(url: node.address, size: 16)
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        FadingLine(text: node.label)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.ink)
                        Text(about)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 40)
            }
            .help(node.url ?? node.label)
        }
    }

    // MARK: - media

    private var media: some View {
        let pictures = Library.matching(files.filter { Library.isMedia($0.name) }, hunt)
        return Group {
            if pictures.isEmpty {
                Nothing(hunt.isEmpty ? "Pictures and videos you download show here." : "Nothing matches.")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], alignment: .leading, spacing: 10) {
                    ForEach(pictures) { file in
                        Tile(file: file) { loot.open(file) }
                            .contextMenu { fileMenu(file) }
                    }
                }
            }
        }
    }

    /// One picture or film, square, its name under it.
    private struct Tile: View {
        let file: Keep
        let open: () -> Void
        @State private var image: NSImage?
        @State private var hovering = false
        @Environment(\.displayScale) private var scale

        var body: some View {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 4) {
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            ZStack {
                                Palette.fill
                                if let image {
                                    Image(nsImage: image).resizable().scaledToFill()
                                } else {
                                    Image(nsImage: file.icon).resizable().frame(width: 32, height: 32)
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                        // Under the pointer the picture gets an edge, as the
                        // Downloads page's pictures do.
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                                .strokeBorder(hovering ? Palette.ring : .clear, lineWidth: 1)
                        )
                    FadingLine(text: file.name).font(.system(size: 12)).foregroundStyle(Palette.ink)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(Gives())
            .hovers($hovering)
            .help(file.name)
            .onDrag { file.dragged ?? NSItemProvider() }
            .task(id: file.path) {
                image = await Tile.thumbnail(of: file.url, side: 160, scale: scale)
            }
        }

        /// The Mac's own picture of the file, a film's first frame
        /// included, at the size it is drawn. Kept while Lun runs, so
        /// scrolling back or coming in again draws it at once.
        @MainActor private static var made: [String: NSImage] = [:]

        @MainActor static func thumbnail(of url: URL, side: CGFloat, scale: CGFloat) async -> NSImage? {
            if let image = made[url.path] { return image }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: scale,
                                                       representationTypes: .thumbnail)
            guard let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            else { return nil }
            if made.count > Library.most { made.removeAll() }
            made[url.path] = image
            return image
        }
    }

    // MARK: - downloads

    private var downloads: some View {
        let listed = Library.matching(files, hunt)
        return Group {
            if listed.isEmpty {
                Nothing(hunt.isEmpty ? "Nothing in \(browser.downloadsFolder.lastPathComponent) yet." : "Nothing matches.")
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(listed) { file in
                        FileRow(file: file) { loot.open(file) }
                            .contextMenu { fileMenu(file) }
                    }
                }
            }
        }
    }

    /// A file a line: the Mac's icon for it, its name, and where it came
    /// from and when under that.
    private struct FileRow: View {
        let file: Keep
        let open: () -> Void

        private var about: String {
            [file.from, When.said(file.date)].filter { !$0.isEmpty }.joined(separator: " · ")
        }

        var body: some View {
            RowButton(ground: true, action: open) {
                HStack(spacing: 10) {
                    Image(nsImage: file.icon)
                        .resizable()
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(file.name)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(about)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 40)
            }
            .onDrag { file.dragged ?? NSItemProvider() }
            .help(file.name)
        }
    }

    @ViewBuilder
    private func fileMenu(_ file: Keep) -> some View {
        Button("Open") { loot.open(file) }
        Button("Show in Finder") { loot.reveal(file) }
        if loot.kept.contains(where: { $0.id == file.id }) {
            Divider()
            Button("Remove from List") { loot.forget(file) }
        }
    }

    // MARK: - archive

    /// What left the column: the tabs that closed, yours and Lun's, and the
    /// groups put away, a day at a time.
    private var archived: some View {
        let days = ArchiveDay.all(browser.archiveLines(archive, matching: hunt))
        return Group {
            if days.isEmpty {
                Nothing(hunt.isEmpty ? browser.archiveAwaits : "Nothing matches.")
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(days) { day in
                        Text(day.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.top, day.id == days.first?.id ? 4 : 12)
                            .padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(day.lines) { line in
                            ArchiveRow(line: line, back: { back(line) }, remove: { browser.letGo(line, from: archive) })
                        }
                    }
                }
            }
        }
    }

    /// A line opened again, and the tabs back to see it among.
    private func back(_ line: ArchiveLine) {
        browser.bringBack(line)
        close()
    }

    /// A tab that closed or a group put away: its sign, its name, and under
    /// it its site or how much it holds, and when; or that Lun closed it,
    /// which you may not have seen.
    private struct ArchiveRow: View {
        let line: ArchiveLine
        let back: () -> Void
        let remove: () -> Void

        var body: some View {
            RowButton(ground: true, action: back) {
                HStack(spacing: 10) {
                    ArchiveSign(line: line)
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        FadingLine(text: line.label)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.ink)
                        HStack(spacing: 4) {
                            // The site gives way first, at its end.
                            Text(line.about).lineLimit(1).truncationMode(.tail)
                            Text("· \(line.byLun ? "Closed by Lun" : When.clock(line.at))").fixedSize()
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 40)
            }
            .accessibilityAction(named: "Remove", remove)
            .contextMenu { ArchiveMenu(line: line, back: back, remove: remove) }
            .help(line.help)
        }
    }
}
