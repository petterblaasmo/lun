import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

// The Library, as Arc's (#1236, upstream Search #2213): what you fetched and
// what Lun put away, in one card over the column, opened from the door at
// its foot. Nothing new is kept for it: the files are the downloads list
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

extension Browser {
    /// The door at the foot: the Library in, or out again.
    func toggleLibrary() {
        if !libraryOpen, bookmarksOpen { bookmarksOpen = false }
        libraryOpen.toggle()
    }
}

/// The door at the column's foot that brings the Library in.
struct LibraryDoor: View {
    @ObservedObject var browser: Browser

    var body: some View {
        Door(icon: "square.stack", on: browser.libraryOpen, help: "Library") { browser.toggleLibrary() }
    }
}

/// The Library itself: a card over the column, as tall as the column has
/// room for between its top row and its foot. Its places along the top,
/// the field under them, and what the place holds.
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

    private func close() { browser.libraryOpen = false }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                // The place shown; the door below says Library.
                Text(browser.libraryPlace.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Door(icon: "folder", help: "Open the Downloads Folder") {
                    NSWorkspace.shared.open(browser.downloadsFolder)
                }
                Door(icon: "xmark", help: "Close", act: close)
            }
            .padding(.leading, 6)
            Segmented(options: LibraryPlace.allCases.map { ($0, $0.symbol) }, selection: place, wide: true, symbols: \.title)
            Hunt(text: $hunt, prompt: "Search", focus: $hunting)
            ScrollView {
                shown
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 4)
            }
            .scrollIndicators(.never)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.float, style: .continuous))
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
