import Combine
import Foundation
import SwiftUI

// What a page of a site wears from its Boost (Boost.swift): the controls'
// rules and your own CSS, as one stylesheet; its colour, by Lun's own
// script (BoostColours.swift); and dark, by Darken This Site (Dusk). Lun
// never runs script you type into a page.
//
// Kept by site the way hidden elements are (no www.), in boosts.json beside
// hidden.json, and put in the same way: a stylesheet before the page has
// drawn, so nothing is seen changing. A site's CSS from before Boost, in
// styles.json, is read once into the site's own CSS; styles.json is left
// as it was. `on` is Settings' old switch, fixed on now (RetiredSettings):
// off, every page goes without and every Boost is kept.
//
// CSS for every site (#1480, Safari's Style Sheet) is Boost's Code too,
// kept under `everySite` in the same file: first on every website's page,
// so a site's own CSS wins over it, and not on a site whose Boost is off.

@MainActor
final class SiteStyles: ObservableObject {
    static let shared = SiteStyles(file: Store.file("boosts.json"), legacy: Store.file("styles.json"))

    /// The element the sheet lives in, apart from the one that hides things.
    static let element = "office-style"

    /// The key CSS for every site is kept under: no website's host.
    static let everySite = "*"

    /// Off, pages get nothing at all.
    var on = false {
        didSet { if on != oldValue { changed.send(nil) } }
    }

    @Published private(set) var byHost: [String: Boost] = [:]

    /// A site whose Boost changed, for every window to pass on to its open
    /// pages of that site; nil for all of them, when the switch moved.
    let changed = PassthroughSubject<String?, Never>()

    /// A colour being dragged on the pad: on the site's open pages as it
    /// moves, kept nowhere until it is let go (`set`).
    let previewed = PassthroughSubject<(host: String, tint: Tint?), Never>()

    private let file: URL
    private var saving = false

    /// `legacy`: styles.json, CSS by site, read when there is no `file` yet.
    init(file: URL, legacy: URL? = nil) {
        self.file = file
        load(legacy: legacy)
    }

    /// The same host hidden elements and dark pages are kept by: no www., and
    /// only for a website.
    static func host(of url: URL?) -> String? { Dusk.host(of: url) }

    /// What a page of this site is to wear: CSS for every site, then the
    /// site's own. Nothing while the switch is off, and nothing at all on a
    /// site whose Boost is off.
    func css(on host: String?) -> String? {
        guard on, let host, host != Self.everySite, !isOff(host) else { return nil }
        let sheet = [byHost[Self.everySite]?.css ?? "", byHost[host]?.sheet ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return sheet.isEmpty ? nil : sheet
    }

    /// The CSS written for a site, on or off; `everySite`, for every one.
    func written(on host: String) -> String { byHost[host]?.css ?? "" }

    /// Whether there is CSS for every site.
    var styledEverywhere: Bool { !written(on: Self.everySite).isEmpty }

    /// The colour a page of this site is taken toward: none while the
    /// switch is off, or the site's Boost is.
    func tint(on host: String?) -> Tint? {
        guard on, let host, let boost = byHost[host], !boost.off else { return nil }
        return boost.colour
    }

    /// Whether the site's Boost has it dark (Dusk.boosted).
    func darkens(_ host: String) -> Bool {
        guard on, let boost = byHost[host], !boost.off else { return false }
        return boost.dark
    }

    /// The site darkened by its Boost, or let go: the other way from how
    /// it shows now. Whether it is dark now. A Boost kept but not worn is
    /// worn again, as any change on Boost's pad does.
    @discardableResult
    func toggleDark(on host: String) -> Bool {
        let dark = !darkens(host)
        var boost = boost(on: host)
        boost.dark = dark
        boost.off = false
        set(boost, on: host)
        return dark
    }

    /// Whether the site's Boost is kept but not worn: nothing of it shows,
    /// what is hidden on the site included (Curtain).
    func isOff(_ host: String?) -> Bool {
        guard let host else { return false }
        return byHost[host]?.off ?? false
    }

    /// A colour on the site's open pages, not kept.
    func preview(_ tint: Tint?, on host: String) {
        previewed.send((host, tint?.kept))
    }

    /// A site's Boost; an empty one for a site with none.
    func boost(on host: String) -> Boost { byHost[host] ?? Boost() }

    /// Whether a site has anything changed by its Boost, and worn.
    func boosted(_ host: String?) -> Bool { host.map { byHost[$0].map { !$0.off } ?? false } ?? false }

    /// The sites with a Boost, not the CSS for every site.
    var hosts: [String] { byHost.keys.filter { $0 != Self.everySite }.sorted() }

    /// Nothing but whitespace is no CSS.
    func set(_ css: String, on host: String) {
        var boost = boost(on: host)
        boost.css = css
        set(boost, on: host)
    }

    /// A Boost that changes nothing is none, and the site is forgotten,
    /// its name with it.
    func set(_ boost: Boost, on host: String) {
        let kept = boost.isEmpty ? nil : boost.kept
        guard byHost[host] != kept else { return }
        byHost[host] = kept
        save()
        changed.send(host == Self.everySite ? nil : host)
    }

    func remove(on host: String) { set(Boost(), on: host) }

    // MARK: - into the page

    /// Puts the sheet in, or empties it. Last in the document once there is
    /// one, so a rule of yours wins over the site's own of the same weight
    /// without needing !important. Text in a style element, never markup:
    /// nothing in it can close the element and become something else.
    private static let apply = """
    function (css) {
      var sheet = document.getElementById('\(element)');
      if (!sheet) {
        if (!css) return;
        sheet = document.createElement('style');
        sheet.id = '\(element)';
      }
      sheet.textContent = css;
      var last = function () { document.documentElement.appendChild(sheet); };
      last();
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', last, { once: true });
    }
    """

    /// For a page about to load: the sheet as a string the script can't be
    /// broken out of, whatever quotes, backticks or `${` it holds.
    static func script(_ css: String) -> String {
        "(\(apply))(\(literal(css)));"
    }

    /// For the page up now, where the CSS travels as an argument and is
    /// never part of the source (see Tab.callInSearch).
    static let live = "(\(apply))(css);"

    /// A JavaScript string literal: JSON's, with the two line separators and
    /// `<` spelled out as well.
    nonisolated static func literal(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed]),
              let json = String(data: data, encoding: .utf8)
        else { return "\"\"" }
        return json
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
            .replacingOccurrences(of: "<", with: "\\u003c")
    }

    // MARK: - the file

    /// The file as Boost writes it; or, before it, CSS by site, as
    /// styles.json has it, which becomes each site's own CSS and is written
    /// out as Boosts at once. A damaged file is set aside, never written
    /// over (#1401), and an empty one put in its place: with none there, the
    /// next launch would wear the old CSS of styles.json again.
    private func load(legacy: URL?) {
        let files = FileManager.default
        let there = files.fileExists(atPath: file.path)
        byHost = Store.read(file, Self.decode) ?? [:]
        if there {
            if !files.fileExists(atPath: file.path) { writeNow() }
            return
        }
        guard let legacy, let data = try? Data(contentsOf: legacy), let found = Self.decode(data), !found.isEmpty else { return }
        byHost = found
        writeNow()
    }

    nonisolated static func decode(_ data: Data) -> [String: Boost]? {
        if let boosts = try? JSONDecoder().decode([String: Boost].self, from: data) { return boosts }
        guard let styles = try? JSONDecoder().decode([String: String].self, from: data) else { return nil }
        return styles.reduce(into: [:]) { found, pair in
            let boost = Boost(css: pair.value)
            if !boost.isEmpty { found[pair.key] = boost.kept }
        }
    }

    /// Typing writes a few times a second; the file is written once it stops.
    private func save() {
        guard !saving else { return }
        saving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            saving = false
            let snapshot = byHost
            let file = file
            DispatchQueue.global(qos: .utility).async { Self.write(snapshot, to: file) }
        }
    }

    /// Now rather than in a moment, for a test.
    func writeNow() { Self.write(byHost, to: file) }

    nonisolated private static func write(_ boosts: [String: Boost], to file: URL) {
        guard Store.mayWrite(file) else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(boosts) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

/// The setting's switch, and beside it the sites that have a style, each to
/// take off for good. Their styles are kept while the switch is off.
struct SiteStylesControl: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject private var styles = SiteStyles.shared

    var body: some View {
        HStack(spacing: 10) {
            if !styles.hosts.isEmpty {
                Menu(styles.hosts.count == 1 ? "1 site" : "\(styles.hosts.count) sites") {
                    ForEach(styles.hosts, id: \.self) { host in
                        Menu(host) {
                            Button("Remove Boost") { styles.remove(on: host) }
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            Switch(on: $prefs.sitesStyles)
        }
    }
}
