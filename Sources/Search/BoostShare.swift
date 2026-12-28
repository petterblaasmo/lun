import AppKit
import SwiftUI
import UniformTypeIdentifiers

// A Boost to give someone: a small file Lun opens, with no server between.
// Share in the panel saves one or sends it (AirDrop, Mail, Messages);
// opening one, from the Finder or Boost's own menu, asks first: “Add this
// boost for <site>?”, as Zen's receive dialog does.
//
// What came from someone else is taken in the way Zen takes a shared boost
// (BoostTint.swift): the site must be a plain host, the CSS can load
// nothing (no url(), image(), @import), and each hidden thing is one
// selector and nothing more. Fonts, sizes and cases are Lun's own lists, so
// a value it doesn't know is read as none.

struct BoostFile: Codable, Equatable {
    /// The file's extension, and the type build.sh declares for it.
    static let fileExtension = "lunboost"
    static let typeIdentifier = "com.lunbrowser.lun.boost"
    static var contentType: UTType {
        UTType(typeIdentifier) ?? UTType(filenameExtension: fileExtension, conformingTo: .json) ?? .json
    }

    /// What says the file is one of these, and of which version.
    var format = "lun-boost"
    var version = 1
    var site: String
    var boost: Boost
    var hidden: [Hidden] = []

    /// One thing hidden on the site, as Zap took it off.
    struct Hidden: Codable, Equatable {
        var selector: String
        var label: String
    }

    /// A site's Boost as it is given: on, whatever it is here.
    static func make(site: String, boost: Boost, veils: [Veil]) -> BoostFile {
        var given = boost.kept
        given.off = false
        return BoostFile(site: site, boost: given, hidden: veils.map { Hidden(selector: $0.selector, label: $0.label) })
    }

    var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(self)) ?? Data()
    }

    /// The most a file may hold; more is someone else's mistake, or worse.
    static let mostBytes = 512 * 1024
    static let mostHidden = 500
    static let mostCSS = 64 * 1024

    /// A file's Boost made safe to wear, or nil if it isn't one.
    static func read(_ data: Data) -> BoostFile? {
        guard data.count <= mostBytes, let file = try? JSONDecoder().decode(BoostFile.self, from: data),
              file.format == "lun-boost" else { return nil }
        return file.safe
    }

    static func read(at url: URL) -> BoostFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return read(data)
    }

    /// As it came from someone else, taken in: see the top of this file.
    var safe: BoostFile? {
        guard let site = Self.plainSite(site) else { return nil }
        var boost = boost.kept
        boost.off = false
        boost.css = String(ZenTint.sanitizeSharedCSS(boost.css).prefix(Self.mostCSS))
        let made = BoostFile(site: site, boost: boost, hidden: Self.plain(hidden))
        return made.boost.isEmpty && made.hidden.isEmpty ? nil : made
    }

    /// A site as Boosts are kept by it, no www.: a plain host, or nil.
    static func plainSite(_ text: String) -> String? {
        var site = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if site.hasPrefix("www.") { site = String(site.dropFirst(4)) }
        return ZenTint.isValidSharedDomain(site) && site.contains(".") ? site : nil
    }

    /// Only the things that are one selector and nothing more.
    static func plain(_ hidden: [Hidden]) -> [Hidden] {
        hidden
            .filter { ZenTint.isSafeSharedSelector($0.selector) && $0.selector.count <= 2000 }
            .prefix(mostHidden)
            .map { Hidden(selector: $0.selector, label: String($0.label.prefix(120))) }
    }

    /// The file's name: the Boost's, or the site's.
    var fileName: String {
        let title = boost.title(for: site)
        let clean = title.components(separatedBy: CharacterSet(charactersIn: "/\\?%*|\"<>:")).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (clean.isEmpty ? "Boost" : clean) + "." + Self.fileExtension
    }

    /// Written where Share's Send can hand it on, fresh each time.
    func temporaryFile() -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Boosts", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName)
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        return url
    }

    /// What it changes, in a few words each: the summary on both cards.
    var parts: [String] {
        var out: [String] = []
        if boost.colour != nil { out.append("Colour") }
        if boost.dark { out.append("Dark") }
        if boost.font != .site { out.append(boost.font.title) }
        if boost.size != 100 { out.append("\(boost.size)% text") }
        if boost.textCase != .none { out.append(boost.textCase.title) }
        if !hidden.isEmpty { out.append(hidden.count == 1 ? "1 hidden" : "\(hidden.count) hidden") }
        if !boost.css.isEmpty { out.append("CSS") }
        return out
    }
}

// MARK: - the cards

/// A Boost as both cards show it: the site, the name, its colour taking a
/// little page, and what it changes.
struct BoostSummary: View {
    let file: BoostFile

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            miniature
            VStack(alignment: .leading, spacing: 3) {
                Text(file.boost.title(for: file.site))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(file.site)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            if !file.parts.isEmpty {
                Text(file.parts.joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A page in little: a bar, a heading and lines of writing, in the
    /// colours the Boost would give a plain white page, in its face.
    private var miniature: some View {
        let tint = file.boost.colour
        func shown(_ hex: String) -> Color { Color(hex: tint?.recolour(hex) ?? hex) }
        let dark = file.boost.dark
        let ground = shown(dark ? "#1f1f1f" : "#ffffff"), bar = shown(dark ? "#2a2a2a" : "#f1f1f1")
        let ink = shown(dark ? "#e6e6e6" : "#1a1a1a"), soft = shown(dark ? "#8a8a8a" : "#9a9a9a")
        return VStack(alignment: .leading, spacing: 7) {
            RoundedRectangle(cornerRadius: 3).fill(bar).frame(height: 10)
            Text("Aa")
                .font(BoostPanel.sample(file.boost.font, size: 18))
                .foregroundStyle(ink)
            ForEach(0..<3, id: \.self) { line in
                Capsule().fill(soft).frame(width: [150, 170, 110][line], height: 4)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ground, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

/// Opening a Boost file: what it is and where it goes, and a yes or no.
struct BoostReceiveCard: View {
    let file: BoostFile
    /// The site's own Boost, which this would take the place of.
    let replaces: Bool
    let add: () -> Void
    let close: () -> Void

    var body: some View {
        Plate("Add this boost for \(file.site)?", width: 360, close: close) {
            VStack(alignment: .leading, spacing: 14) {
                BoostSummary(file: file)
                Text("A boost changes how a site looks, with colours, a font, CSS and things hidden. It can't run code or send anything anywhere, and only goes on \(file.site).")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if replaces {
                    Text("Takes the place of your boost for this site.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.ink)
                }
            }
        } foot: {
            HStack(spacing: 8) {
                Spacer()
                Pill("Not Now", action: close)
                    .keyboardShortcut(.cancelAction)
                Pill("Add Boost", filled: true, action: add)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// Share, in the panel: the Boost as it will arrive, and two ways to give
/// it.
struct BoostSharePage: View {
    let file: BoostFile
    @State private var sendable: URL?
    @State private var saved: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            BoostSummary(file: file)
            Text("Anyone you give the file to can open it in Lun and add the boost for \(file.site). Changes you make after aren't sent.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Pill("Save File…", action: save)
                if let sendable {
                    ShareLink(item: sendable) {
                        Text("Send…")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Palette.ground)
                            .padding(.horizontal, 12)
                            .frame(height: 24)
                            .background(Palette.ink, in: Capsule())
                    }
                    .buttonStyle(Gives(to: 0.96))
                }
                Spacer(minLength: 0)
            }
            if let saved {
                Text(saved)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .onAppear { sendable = file.temporaryFile() }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.fileName
        panel.allowedContentTypes = [BoostFile.contentType]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try file.data.write(to: url, options: .atomic)
            saved = "Saved as \(url.lastPathComponent)"
        } catch {
            saved = "Couldn't save the file"
        }
    }
}
