import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

// The Library, as Arc's (#1236, upstream Search #2213): what you fetched and
// what Lun put away, as the page before the column's first space. Two
// fingers sideways past that space bring it, following the fingers as a
// space does (SpaceSwipe), and so does the door at the column's foot, from
// any space. Nothing new is kept for it: the files are the downloads list
// (Loot.kept) and whatever else lies in the Downloads folder, the tabs are
// the archive's (Archive). The Downloads page and Archived Tabs are still
// where each is managed; this is the place to find one again quickly.

/// The Library's places, along its top.
enum LibraryPlace: String, CaseIterable, Identifiable {
    /// The pictures and films among the files, large.
    case media
    case downloads
    /// The tabs Lun put away (Archive.swift).
    case archive

    var id: Self { self }

    var title: String {
        switch self {
        case .media: return "Media"
        case .downloads: return "Downloads"
        case .archive: return "Archive"
        }
    }

    /// Its sign along the top: in a column 248 points wide the three
    /// names don't fit side by side, and "Downloads" was cut short.
    var symbol: String {
        switch self {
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

/// The door at the column's foot that brings the Library in.
struct LibraryDoor: View {
    let browser: Browser
    @ObservedObject private var slide: LibrarySlide

    init(browser: Browser) {
        self.browser = browser
        slide = browser.librarySlide
    }

    var body: some View {
        Door(icon: "square.stack", on: slide.coming, help: "Library") { browser.toggleLibrary() }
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
    /// False in the column of icons, which has no Library.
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

    /// The downloads list and the folder, read when it comes in and again
    /// as the list changes.
    @State private var files: [Keep] = []
    @State private var hunt = ""
    @FocusState private var hunting: Bool

    init(browser: Browser) {
        self.browser = browser
        loot = browser.loot
        archive = browser.archive
    }

    private var place: Binding<LibraryPlace> {
        Binding(get: { browser.libraryPlace }, set: { browser.libraryPlace = $0 })
    }

    private func close() { SpaceSwipe.shared.closeLibrary(browser) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                Text("Library")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Door(icon: "folder", help: "Open the Downloads Folder") {
                    NSWorkspace.shared.open(browser.downloadsFolder)
                }
            }
            .padding(.leading, 8)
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
        .onExitCommand(perform: close)
        .task(id: loot.kept.map(\.path) + [browser.downloadsFolder.path]) {
            let kept = loot.kept
            let folder = browser.downloadsFolder
            files = await Task.detached(priority: .userInitiated) {
                Library.files(kept: kept, folder: Library.folder(folder))
            }.value
        }
    }

    @ViewBuilder
    private var shown: some View {
        switch browser.libraryPlace {
        case .media: media
        case .downloads: downloads
        case .archive: archived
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

    private var archived: some View {
        let listed = archive.listed(matching: hunt)
        return Group {
            if listed.isEmpty {
                Nothing(!hunt.isEmpty ? "Nothing matches."
                        : browser.prefs.tabLife.interval == nil ? "Tabs never close by themselves (Settings › Tabs & Spaces)."
                        : "Tabs Lun closes for you land here.")
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(listed) { tab in
                        TabRow(tab: tab) {
                            browser.reopen(tab)
                            close()
                        }
                        .contextMenu {
                            Button("Open Again") {
                                browser.reopen(tab)
                                close()
                            }
                            Divider()
                            Button("Remove") { archive.remove(tab.id) }
                        }
                    }
                }
            }
        }
    }

    /// A tab put away: its site's icon, its title, its site and when.
    private struct TabRow: View {
        let tab: Archived
        let open: () -> Void

        var body: some View {
            RowButton(ground: true, action: open) {
                HStack(spacing: 10) {
                    RowIcon(url: tab.url, size: 16)
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        FadingLine(text: tab.label)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.ink)
                        Text("\(tab.site) · \(When.said(tab.closed))")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 40)
            }
            .help("Open again in this space")
        }
    }
}
