import AppKit
import Combine

// Restart to Update, Relaunch now and the update bubble's Restart quit Lun
// as ⌘Q does, and ⌘Q asks first when a download is coming in
// (Links.shouldQuit). They didn't: a large download was stopped at once,
// without a word, and so were a private window's tabs, which never come
// back. Now they ask too, and can wait: Lun restarts by itself once the
// downloads are in. A download stopped halfway and what a full disk keeps
// from being saved go with a restart as well, and are asked about too.

/// What a restart now would take away, and the question about it.
struct RestartLoss: Equatable {
    var download = false
    /// One paused or cut off, that Resume would go on with.
    var halfway = false
    var privateTabs = false
    /// Why some of it isn't saved (Disk.unsaved).
    var unsaved: Disk.Trouble?

    var isNone: Bool { self == RestartLoss() }

    @MainActor static var now: RestartLoss {
        RestartLoss(download: Links.downloading(), halfway: stoppedHalfway(), privateTabs: Browsers.privateTabsOpen(), unsaved: Links.unsaved())
    }

    @MainActor static var stoppedHalfway: () -> Bool = { Shared.fetches.entries.contains { $0.canResume } }

    var detail: String {
        var said = [unsaved?.loss].compactMap { $0 }
        switch (download, privateTabs) {
        case (true, true): said.append("A download is still coming in, and a private window is open. Restarting now stops the download, and the private tabs don't come back.")
        case (true, false): said.append("A download is still coming in. Restarting now stops it.")
        case (false, true): said.append("A private window is open. Its tabs don't come back after a restart." + (unsaved == nil ? " Your other windows and tabs do." : ""))
        case (false, false): break
        }
        if halfway { said.append("A download that stopped halfway can't go on after a restart.") }
        return said.isEmpty ? "Your windows and tabs open again." : said.joined(separator: " ")
    }

    /// With a download, Return waits for it: only a click on Restart Now
    /// stops it, as only a click on Quit does.
    @MainActor func question() -> Question {
        download
            ? Question("Restart Lun?", detail: detail, confirm: "When It's Done", other: "Restart Now")
            : Question("Restart Lun?", detail: detail, confirm: "Restart", destructive: unsaved != nil, returnCancels: true)
    }
}

extension Browsers {
    /// A private window with a page in it. An empty one has nothing to lose.
    static var privateTabsOpen: () -> Bool = {
        all.contains { $0.isPrivate && $0.isOpen && $0.tabs.contains { $0.pageAddress != nil } }
    }
}

/// A restart that waits for the downloads: asked for with When It's Done,
/// and given up when one of them doesn't arrive, because the half that is
/// there, and Resume, live only as long as this Lun does.
@MainActor
final class RestartWhenDone {
    private let fetches: Fetches
    /// Paused or failed before: not what is waited for.
    private let before: Set<UUID>
    /// What the question said would go. A private window opened since wasn't
    /// spoken of, so the restart isn't made over it; nor over what isn't
    /// saved, spoken of or not: that takes a click.
    private let told: RestartLoss
    private let done: @MainActor (Bool) -> Void
    private var watch: AnyCancellable?

    /// From the last byte to the restart: the file is put in its place, and
    /// the list of downloads written.
    static let after: TimeInterval = 1

    /// `done` once: true to restart now, false when it won't be.
    init(_ fetches: Fetches, told: RestartLoss, then done: @escaping @MainActor (Bool) -> Void) {
        self.fetches = fetches
        self.told = told
        self.done = done
        before = Set(fetches.entries.filter { $0.state == .paused || $0.state == .failed }.map(\.id))
        // Published as it changes, read once it has.
        watch = fetches.$done.map { _ in }.merge(with: fetches.$showing.map { _ in })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.look() } }
    }

    private func look() {
        guard watch != nil, !fetches.downloading else { return }
        guard fetches.done, !fetches.entries.contains(where: { !before.contains($0.id) }) else { return end(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.after) { [weak self] in
            MainActor.assumeIsolated {
                // Another one begun meanwhile is waited for too.
                guard let self, self.watch != nil, !self.fetches.downloading else { return }
                let now = RestartLoss.now
                self.end(now.unsaved == nil && (!now.privateTabs || self.told.privateTabs) && (!now.halfway || self.told.halfway))
            }
        }
    }

    private func end(_ restarts: Bool) {
        watch = nil
        done(restarts)
    }
}
