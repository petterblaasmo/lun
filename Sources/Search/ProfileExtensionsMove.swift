import Foundation

// Lun has no switch for separate extensions (upstream's "profiles.extensions",
// off by default): each profile always has its own (Extensions.separate).
// Before, every profile ran Personal's. So the first launch that keeps them
// apart gives each profile there was then a copy of Personal's: the list,
// as it was switched on and off, and the packages, with what you chose for
// each in Lun (where it runs, private tabs, the new tab page, what you
// granted it since, its place in the toolbar). Not what the extensions keep
// themselves: their storage starts afresh in each profile, signed out —
// which is the point, a 1Password signed in to another account in each.
// Personal keeps its own folder and storage as they were. A profile made
// after this starts with none, as upstream's do.
//
// Once per folder of settings: the pass is skipped as soon as it has run
// (`doneKey`), and each profile's copy is made beside its place and moved
// into it whole, so a profile's folder being there says it has its copy —
// a pass cut short is finished by the next, with no profile copied twice.

@available(macOS 15.4, *)
@MainActor
enum ProfileExtensionsMove {
    static let doneKey = "extensions.perProfile.moved"

    /// Per extension: what you chose for it in Lun, kept under its id.
    static func keys(for id: String) -> [String] {
        [SiteAccess.key(id), "extensions.private.\(id)", "extensions.newtab.\(id)",
         "extensions.granted.\(id)", ExtensionOptionalGrants.key(id), ExtensionCapture.key(id)]
    }

    static let sharedKeys = ["extensions.pinnedOrder"]

    /// Before the first profile's extensions are made: cheap once done.
    static func runOnce(settings: UserDefaults = Store.settings) {
        guard !settings.bool(forKey: doneKey) else { return }
        let others = Profiles.shared.list.map(\.id).filter { $0 != Profile.personalID }
        var failed = false
        run(profiles: others, from: Extensions.folder, settings: settings,
            root: Extensions.root, defaults: { UserDefaults(suiteName: Extensions.suite($0)) },
            failed: { _ in failed = true })
        // A profile whose copy failed is tried again next launch, rather
        // than left with no extensions for good.
        if !failed { settings.set(true, forKey: doneKey) }
    }

    /// Copies Personal's list and packages in `from` to each profile's own
    /// `root` that isn't there yet, and Lun's choices from `settings` to
    /// the profile's `defaults`. Returns the profiles copied to.
    @discardableResult
    static func run(profiles: [UUID], from personal: URL, settings: UserDefaults,
                                root: (UUID) -> URL, defaults: (UUID) -> UserDefaults?,
                                failed: (UUID) -> Void = { _ in }) -> [UUID] {
        let files = FileManager.default
        let list = personal.appendingPathComponent("installed.json")
        // Nothing installed, or a list that doesn't read: nothing to copy,
        // and nothing is written that a later pass would have to undo.
        guard let data = try? Data(contentsOf: list),
              let items = try? JSONDecoder().decode([Installed].self, from: data), !items.isEmpty else { return [] }
        var copied: [UUID] = []
        for profile in profiles {
            let target = root(profile)
            guard !files.fileExists(atPath: target.path) else { continue }
            let parent = target.deletingLastPathComponent()
            let staged = parent.appendingPathComponent(".moving-\(profile.uuidString)-\(UUID().uuidString)", isDirectory: true)
            do {
                try files.createDirectory(at: staged, withIntermediateDirectories: true)
                // Only the packages the list names: never a staging folder
                // or one a removal left behind. Cloned, on APFS.
                for item in items {
                    let package = personal.appendingPathComponent(item.id, isDirectory: true)
                    guard files.fileExists(atPath: package.path) else { continue }
                    try files.copyItem(at: package, to: staged.appendingPathComponent(item.id, isDirectory: true))
                }
                try data.write(to: staged.appendingPathComponent("installed.json"), options: .atomic)
                // Before the folder lands, which says the copy is done: set
                // again by a pass that finishes one cut short, never lost.
                if let own = defaults(profile) {
                    for key in items.flatMap({ keys(for: $0.id) }) + sharedKeys {
                        if let value = settings.object(forKey: key) { own.set(value, forKey: key) }
                    }
                }
                try files.moveItem(at: staged, to: target)
            } catch {
                try? files.removeItem(at: staged)
                NSLog("Lun: couldn't copy the extensions to a profile: %@", error.localizedDescription)
                failed(profile)
                continue
            }
            copied.append(profile)
        }
        return copied
    }
}
