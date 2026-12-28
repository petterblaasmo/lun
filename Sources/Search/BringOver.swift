import Foundation

// What the welcome's Bring Over does, away from its page: from each browser
// picked, one after another, since macOS asks for one keychain key at a time,
// and within one every kind at once. What came is told as it lands, kind by
// kind (Haul, in Welcome.swift), and so is what went wrong.

extension Haul {
    /// How many of `sources` have each kind asked for to give.
    init(from sources: [ImportSource], _ kinds: Set<Kind>) {
        func count(_ kind: Kind, _ can: (ImportSource) -> Bool = { _ in true }) -> Int {
            kinds.contains(kind) ? sources.filter(can).count : 0
        }
        self.init(spaces: count(.spaces, \.hasSidebar), passwords: count(.passwords, \.importsPasswords),
                  bookmarks: count(.bookmarks), history: count(.history))
    }
}

extension Browser {
    /// One browser to bring from, and which of its profiles: a folder's
    /// name, or nil for every one.
    struct Bring {
        let source: ImportSource
        let profile: String?
    }

    /// `now`: how it stands, at once and after each thing that lands.
    /// `read`: one browser over with. `done`: all of them.
    func bringOver(_ from: [Bring], _ kinds: Set<Haul.Kind>, now: @escaping (Haul) -> Void,
                   read: @escaping (ImportSource) -> Void = { _ in }, done: @escaping (Haul) -> Void) {
        var haul = Haul(from: from.map(\.source), kinds) { didSet { now(haul) } }
        now(haul)

        func bring(_ index: Int) {
            guard index < from.count else {
                done(haul)
                relist()
                return
            }
            let source = from[index].source, profile = from[index].profile
            let group = DispatchGroup()
            if kinds.contains(.spaces) && source.hasSidebar {
                // Off the main thread, where macOS asks for Dia's key: once,
                // with the passwords (Chromium.storageKey).
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let sidebar = source.arcSidebar(profile: profile)
                    let boosts = source.keepsBoosts ? ArcBoosts.read() : nil
                    DispatchQueue.main.async {
                        var took = SidebarTook(), trouble: String?
                        if let sidebar {
                            took = self.takeSidebar(sidebar, from: source, profile: profile)
                        } else if source.sidebarAsksKey {
                            // Its tile can't be pressed again: it says where to go.
                            trouble = "\(source.name)'s spaces: macOS didn't hand over the key. Allow it, and bring them in from File › Import from Another Browser…"
                        } else if case .mozilla = source {
                            // A Zen with no spaces made has none to bring.
                        } else {
                            trouble = "\(source.name)'s spaces: nothing readable."
                        }
                        // Arc's Boosts with them. One of the two that can't
                        // be read is said, and holds nothing else back.
                        let worn = boosts.map { self.takeBoosts($0) }
                        took.boosts = worn?.brought ?? 0
                        haul.landed(took, trouble: trouble)
                        if let aside = worn?.trouble { haul.note(aside) }
                        group.leave()
                    }
                }
            }
            if kinds.contains(.passwords) && source.importsPasswords {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let outcome = Result { try source.read(profile: profile) }
                    DispatchQueue.main.async {
                        switch outcome {
                        case .success(let found):
                            let kept = self.keep(found)
                            ImportRecords.note(source.name, passwords: kept)
                            haul.undecrypted += found.undecrypted
                            haul.landed(.passwords, kept)
                        case .failure(Chromium.Trouble.noPassphrase):
                            haul.landed(.passwords, trouble: "\(source.name)'s passwords: macOS didn't hand over the key. Allow it and try again.")
                        case .failure(Mozilla.Trouble.primaryPassword):
                            haul.landed(.passwords, trouble: "\(source.name) has a primary password: export its passwords and bring in the CSV.")
                        case .failure:
                            haul.landed(.passwords, trouble: "\(source.name)'s passwords: nothing readable.")
                        }
                        group.leave()
                    }
                }
            }
            if kinds.contains(.bookmarks) {
                // Off the main thread: Brave's are behind its key, and macOS
                // asks for it once, with the passwords.
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let read = source.bookmarkRead(profile: profile)
                    DispatchQueue.main.async {
                        let added = self.takeBookmarks(from: source, profile: profile, read: read).added
                        haul.landed(.bookmarks, added, trouble: read.locked
                            ? "\(source.name)'s bookmarks: macOS didn't hand over the key. Allow it and try again." : nil)
                        group.leave()
                    }
                }
            }
            if kinds.contains(.history) {
                group.enter()
                takePlaces(from: source, profile: profile) { count in
                    haul.landed(.history, count)
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                read(source)
                bring(index + 1)
            }
        }
        bring(0)
    }

    /// Its spaces, pins and open tabs, into the window the welcome stands over: the
    /// profile picked there is this window's own (takeArc's `main`), so they
    /// are what is on screen when it is left. Spaces on first, for one space
    /// as for many: it comes as the space it was, with its name and picture
    /// at the top of the column, not as pins in a window that has none.
    private func takeSidebar(_ sidebar: ArcSidebar, from source: ImportSource, profile: String?) -> SidebarTook {
        if !sidebar.spaces.isEmpty, !prefs.usesSpaces { prefs.usesSpaces = true }
        let took = takeArc(sidebar, from: source, profile: profile, main: profile)
        ImportRecords.note(source.name, took: took)
        return took
    }
}
