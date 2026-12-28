import Foundation
import WebKit

// Source maps in the Sources panel, as Chrome DevTools reads them: a
// compiled script (or stylesheet) names its map, the map names the authored
// files it came from and how each position in the compiled file lines up
// with one in them. The navigator lists the authored files beside the
// compiled ones, the debugger shows a paused frame where it is in them, and
// a breakpoint set in one goes where its line landed in the compiled file.

// MARK: - The session's maps

/// The maps of the page's scripts and stylesheets, for one DevTools
/// session: found as scripts parse (Debugger.scriptParsed's sourceMapURL),
/// from the hidden frontend for scripts already there, and from the comment
/// at the end of a file opened in the editor. Read through the same
/// protocol load WebKit's own frontend uses (Network.loadResource), else
/// fetched with the page's cookies.
@MainActor
final class DeveloperSourceMaps {
    /// Settings › Preferences › Sources, both on by default as in Chrome.
    nonisolated static let javaScriptKey = "DeveloperJavaScriptSourceMaps"
    nonisolated static let cssKey = "DeveloperCSSSourceMaps"
    static var javaScriptEnabled: Bool { DevDefaults.store.object(forKey: javaScriptKey) as? Bool ?? true }
    static var cssEnabled: Bool { DevDefaults.store.object(forKey: cssKey) as? Bool ?? true }

    /// The editor and navigator's type for an authored file.
    nonisolated static let authoredType = "Authored"
    /// The most a map (or an authored file fetched on its own) may be.
    nonisolated static let byteLimit = 64 << 20

    /// The navigator's and tab's symbol for an authored file.
    nonisolated static func icon(for url: String) -> String {
        let path = url.prefix { $0 != "?" && $0 != "#" }.lowercased()
        let style = [".css", ".scss", ".sass", ".less", ".styl"].contains { path.hasSuffix($0) }
        return style ? "paintbrush" : "curlybraces"
    }

    private weak var session: DeveloperToolsSession?

    /// A map attached to a compiled file.
    struct Attached {
        let url: String
        let css: Bool
        /// Where the file starts in its document (an inline script), 0-based.
        let startLine: Int
        let startColumn: Int
        let map: DeveloperSourceMap
    }

    private struct Script {
        let id: String
        let url: String
        let targetID: String?
        let mapURL: String
        let startLine: Int
        let startColumn: Int
    }

    /// By compiled address without query or fragment.
    private(set) var attached: [String: Attached] = [:]
    private var scripts: [String: Script] = [:]
    private var loading = Set<String>()
    private var seeded = Set<String>()
    private var fetched: [String: String] = [:]
    /// Bumped when the page navigates, so a map read for the old page is dropped.
    private var generation = 0
    /// The page's map reads, cancelled when it navigates or the tools
    /// close, so the queue skips their maps rather than parse them for no
    /// one. A finished one is dropped as it ends.
    private var reads: [UUID: Task<Void, Never>] = [:]
    /// Every load made, for the Developer resources drawer tool.
    let resourceLog = DeveloperResourceLog()

    init(session: DeveloperToolsSession) {
        self.session = session
    }

    /// The page navigated or the tools closed: the reads under way are
    /// cancelled, and what they bring back is dropped.
    func stop() {
        generation += 1
        reads.values.forEach { $0.cancel() }
        reads = [:]
    }

    /// A read kept until it ends, for `stop` to cancel.
    private func track(_ work: @escaping @MainActor () async -> Void) {
        let id = UUID()
        reads[id] = Task { [weak self] in
            await work()
            self?.reads[id] = nil
        }
    }

    private static func key(_ url: String) -> String {
        String(url.prefix { $0 != "?" && $0 != "#" })
    }

    private func enabled(_ entry: Attached) -> Bool { entry.css ? Self.cssEnabled : Self.javaScriptEnabled }

    // MARK: Events

    func handle(_ method: String, params: [String: Any], targetID: String?) {
        switch method {
        case "Debugger.scriptParsed":
            guard let id = params["scriptId"] as? String,
                  let url = [params["url"], params["sourceURL"]].compactMap({ $0 as? String }).first(where: { !$0.isEmpty }),
                  let map = params["sourceMapURL"] as? String, !map.isEmpty else { return }
            let script = Script(id: id, url: url, targetID: targetID, mapURL: map,
                                startLine: params["startLine"] as? Int ?? 0, startColumn: params["startColumn"] as? Int ?? 0)
            scripts[(targetID ?? "") + "\n" + id] = script
            if Self.javaScriptEnabled { load(script) }
        case "Page.frameNavigated":
            guard let frame = params["frame"] as? [String: Any], (frame["parentId"] as? String)?.isEmpty != false else { return }
            // A new document: its scripts parse again and bring their maps.
            stop()
            attached = [:]
            scripts = [:]
            loading = []
            seeded = []
            fetched = [:]
            resourceLog.removeAll()
            changed()
        default:
            break
        }
    }

    /// A setting turned on: the maps already named load now.
    func settingsChanged() {
        if Self.javaScriptEnabled { for script in scripts.values { load(script) } }
        changed()
    }

    /// Scripts that parsed before DevTools listened: the hidden frontend
    /// keeps each one's sourceMapURL.
    func noteResources(_ resources: [SourceResource]) {
        guard Self.javaScriptEnabled, let session else { return }
        let urls = resources.filter { $0.type == "Script" && seeded.insert($0.url).inserted }.map(\.url).prefix(300)
        guard !urls.isEmpty else { return }
        let generation = generation
        Task { [weak self] in
            let found = try? await session.evaluateInFrontend("""
                const out = [];
                for (const url of urls) {
                    let scripts = [];
                    try { scripts = WI.debuggerManager?.scriptsForURL?.(url, WI.mainTarget) ?? []; } catch {}
                    for (const script of scripts.slice(0, 8)) {
                        // WI.Script keeps the comment's address as sourceMappingURL.
                        const map = script?.sourceMappingURL ?? script?.sourceMapURL;
                        if (typeof map === "string" && map && map.length <= 67108864)
                            out.push({scriptId: String(script.id), url, sourceMapURL: map,
                                      startLine: script.range?.startLine ?? 0, startColumn: script.range?.startColumn ?? 0});
                    }
                }
                return out;
                """, ["urls": Array(urls)]) as? [[String: Any]]
            guard let self, self.generation == generation else { return }
            for item in found ?? [] {
                guard let id = item["scriptId"] as? String, let url = item["url"] as? String,
                      let map = item["sourceMapURL"] as? String else { continue }
                let script = Script(id: id, url: url, targetID: nil, mapURL: map,
                                    startLine: item["startLine"] as? Int ?? 0, startColumn: item["startColumn"] as? Int ?? 0)
                if self.scripts.values.contains(where: { $0.url == url }) { continue }
                self.scripts["\n" + id] = script
                self.load(script)
            }
        }
    }

    /// A compiled file opened in the editor: the map its last comment
    /// names, for one the debugger didn't report (a stylesheet).
    func noteSource(_ resource: SourceResource, text: String) {
        let css = resource.type == "Stylesheet"
        guard css ? Self.cssEnabled : (resource.type == "Script" && Self.javaScriptEnabled),
              attached[Self.key(resource.url)] == nil, !loading.contains(Self.key(resource.url)) else { return }
        let generation = generation
        track { [weak self] in
            // Off the main thread, but not behind the page's maps on their queue.
            guard let reference = await Task.detached(priority: .userInitiated, operation: {
                      DeveloperSourceMapURL.comment(in: String(text.suffix(4_000_000)))
                  }).value, let self, self.generation == generation else { return }
            self.load(url: resource.url, reference: reference, css: css, startLine: 0, startColumn: 0)
        }
    }

    /// The editor's Add source map…: the map at an address the user gave
    /// (resolved against the file's), attached to the file in place of any
    /// it had. A failure is said in the status line, as for a map the
    /// file names itself.
    func addSourceMap(_ reference: String, to url: String, css: Bool) {
        let reference = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reference.isEmpty, !url.isEmpty else { return }
        let key = Self.key(url)
        let script = scripts.values.first { Self.key($0.url) == key }
        if attached.removeValue(forKey: key) != nil { changed() }
        loading.remove(key)
        load(url: url, reference: reference, css: css, startLine: script?.startLine ?? 0,
             startColumn: script?.startColumn ?? 0)
    }

    private func load(_ script: Script) {
        // A whole data: URL isn't lowercased to see it isn't the bare scheme.
        if script.mapURL.utf8.count == 5, script.mapURL.lowercased() == "data:" {
            // The event stream keeps no data: URL's body; the script's own
            // last comment has it.
            let key = Self.key(script.url)
            guard attached[key] == nil, !loading.contains(key), let session else { return }
            let generation = generation
            track { [weak self] in
                let reply = try? await session.command("Debugger.getScriptSource", ["scriptId": script.id],
                                                       targetID: script.targetID)
                guard let self, self.generation == generation,
                      let text = reply?["scriptSource"] as? String else { return }
                // The script is as large as the map it carries: searched off the main thread.
                guard let reference = await DeveloperSourceMapQueue.shared.run({
                          Task.isCancelled ? nil : DeveloperSourceMapURL.comment(in: String(text.suffix(64 << 20)))
                      }), self.generation == generation else { return }
                self.load(url: script.url, reference: reference, css: false,
                          startLine: script.startLine, startColumn: script.startColumn)
            }
            return
        }
        load(url: script.url, reference: script.mapURL, css: false, startLine: script.startLine, startColumn: script.startColumn)
    }

    private func load(url: String, reference: String, css: Bool, startLine: Int, startColumn: Int) {
        let key = Self.key(url)
        guard attached[key] == nil, loading.insert(key).inserted else { return }
        let generation = generation
        // An inline map's address is the whole map: only its scheme is lowercased.
        let isData = reference.prefix(5).lowercased() == "data:"
        let record = resourceLog.begin(url: isData ? reference : DeveloperSourceMapURL.resolve(reference, against: url),
                                       initiator: url, kind: .sourceMap)
        track { [weak self] in
            guard let self else { return }
            defer { if self.generation == generation { self.loading.remove(key) } }
            var read: Int?
            do {
                var fetched: String?
                var mapURL: String?
                if !isData {
                    let address = DeveloperSourceMapURL.resolve(reference, against: url)
                    fetched = try await self.fetch(address)
                    mapURL = address
                    guard self.generation == generation else { return }
                }
                // Decoded and parsed off the main thread, one map at a time.
                let decoded = await DeveloperSourceMapQueue.shared.run { [fetched, mapURL] () -> (Int, Result<DeveloperSourceMap, Error>)? in
                    // A page that navigated cancelled this read: its map isn't wanted.
                    guard !Task.isCancelled, let text = fetched ?? DeveloperSourceMapURL.decodeData(reference),
                          !Task.isCancelled else { return nil }
                    return (text.utf8.count, Result { try DeveloperSourceMap(text: text, mapURL: mapURL, scriptURL: url) })
                }
                // The page may have navigated while it parsed.
                guard self.generation == generation else { return }
                guard let (bytes, parsed) = decoded else {
                    self.resourceLog.fail(record, error: "The data: URL couldn’t be decoded.")
                    return
                }
                read = bytes
                let map = try parsed.get()
                self.resourceLog.finish(record, bytes: bytes)
                guard !map.sources.isEmpty else { return }
                self.attached[key] = Attached(url: url, css: css, startLine: startLine, startColumn: startColumn, map: map)
                self.changed()
                self.session?.debugger.sourceMapLoaded(Set(map.sources))
                // Its third-party and ignore-listed sources are stepped over.
                if !css { self.session?.debugger.scriptMapLoaded(url: url, map: map, startLine: startLine, startColumn: startColumn) }
            } catch {
                self.resourceLog.fail(record, error: error.localizedDescription, bytes: read)
                // A map that won't load leaves the compiled file as it is;
                // Chrome says so in Console, Search in the status line.
                if self.generation == generation, self.session?.panel == .sources {
                    self.session?.message = "Could not load the source map for \(SourceTree.fileName(url)): \(error.localizedDescription)"
                }
            }
        }
    }

    private func changed() { session?.objectWillChange.send() }

    // MARK: Fetching

    /// A map or authored file, requested by the package itself
    /// (DeveloperResourceRequest): never through the page, never with its
    /// cookies.
    private func fetch(_ address: String) async throws -> String {
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil else {
            throw DeveloperDebugger.DebuggerError("\(address) can’t be loaded.")
        }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        try Task.checkCancellation()
        let (data, response) = try await DeveloperResourceRequest.data(for: request, on: session?.web)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw DeveloperDebugger.DebuggerError("The server answered \(status).")
        }
        guard data.count <= Self.byteLimit else { throw DeveloperDebugger.DebuggerError("The file is too large.") }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Lookups

    /// The authored files, as the navigator and ⌘P list them.
    var authoredResources: [SourceResource] {
        var seen = Set<String>()
        return attached.values.filter { enabled($0) }.flatMap(\.map.sources)
            .filter { seen.insert($0).inserted }
            .sorted()
            .map { SourceResource(frame: "authored", url: $0, type: Self.authoredType) }
    }

    private func entry(forGenerated url: String) -> Attached? {
        guard !url.isEmpty, let entry = attached[Self.key(url)], enabled(entry) else { return nil }
        return entry
    }

    /// The compiled files an authored one came from.
    private func entries(forOriginal url: String) -> [Attached] {
        attached.values.filter { enabled($0) && $0.map.sources.contains(url) }.sorted { $0.url < $1.url }
    }

    func isAuthored(_ url: String) -> Bool { !entries(forOriginal: url).isEmpty }

    /// Whether an authored file is a script's, so breakpoints can go in it.
    func isAuthoredScript(_ url: String) -> Bool { entries(forOriginal: url).contains { !$0.css } }

    /// A compiled position (0-based, in the document's lines) where the
    /// authored file has it.
    func original(url: String, line: Int, column: Int) -> DeveloperSourceMap.Original? {
        guard let entry = entry(forGenerated: url) else { return nil }
        let inLine = line - entry.startLine
        guard inLine >= 0 else { return nil }
        return entry.map.original(line: inLine, column: inLine == 0 ? max(0, column - entry.startColumn) : column)
    }

    /// A Console link (1-based line and column, as WebKit's messages and
    /// stack traces give them) moved to its authored file, as Chrome's
    /// links read; unchanged when the script has no map.
    func linked(url: String, line: Int?, column: Int?) -> (url: String, line: Int?) {
        guard let line, line > 0,
              let original = original(url: url, line: line - 1, column: max(0, (column ?? 1) - 1)) else { return (url, line) }
        return (original.url, original.line + 1)
    }

    /// Where an authored line (0-based) runs in a compiled script: the
    /// first place it landed. Nil when no script's map has it.
    func generated(url: String, line: Int, column: Int? = nil) -> (url: String, line: Int, column: Int)? {
        for entry in entries(forOriginal: url) where !entry.css {
            guard let first = entry.map.generated(source: url, line: line, column: column).first else { continue }
            return (entry.url, first.line + entry.startLine, first.line == 0 ? first.column + entry.startColumn : first.column)
        }
        return nil
    }

    /// The compiled file an authored one came from, for the editor's
    /// "From bundle.js" link back to it.
    func compiledFile(for url: String) -> String? { entries(forOriginal: url).first?.url }

    /// The map a script file names, for Performance's Duplicated and Legacy
    /// JavaScript insights: none for a stylesheet's, or an inline script's,
    /// whose lines aren't the file's.
    func scriptMap(for url: String) -> DeveloperSourceMap? {
        guard let entry = entry(forGenerated: url), !entry.css, entry.startLine == 0, entry.startColumn == 0 else { return nil }
        return entry.map
    }

    /// How many authored files a compiled one has, for its status line.
    func authoredCount(for url: String) -> Int { entry(forGenerated: url)?.map.sources.count ?? 0 }

    /// An authored file's text: from the map's sourcesContent, else read
    /// from its address when that is on the web.
    func content(of url: String) async -> String {
        switch await text(of: url) {
        case let .success(text): return text
        case let .failure(missing): return missing.note
        }
    }

    /// An authored file's text for Sources › Search: nil when there is
    /// none to read, rather than the editor's note saying so.
    func searchableContent(of url: String) async -> String? {
        try? await text(of: url).get()
    }

    private struct Missing: Error {
        let note: String
    }

    private func text(of url: String) async -> Result<String, Missing> {
        for entry in entries(forOriginal: url) {
            if let text = entry.map.content(of: url) { return .success(text) }
        }
        if let text = fetched[url] { return .success(text) }
        guard url.lowercased().hasPrefix("http") || url.lowercased().hasPrefix("file:") else {
            return .failure(Missing(note: "// The source map has no content for \(url)."))
        }
        let generation = generation
        let record = resourceLog.begin(url: url, initiator: compiledFile(for: url) ?? "", kind: .authored)
        do {
            let text = try await fetch(url)
            resourceLog.finish(record, bytes: text.utf8.count)
            if self.generation == generation { fetched[url] = text }
            return .success(text)
        } catch {
            resourceLog.fail(record, error: error.localizedDescription)
            return .failure(Missing(note: "// Could not load \(url): \(error.localizedDescription)"))
        }
    }
}
