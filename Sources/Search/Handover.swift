import AppKit

// What a second Lun was opened with, handed to the Lun that has its folder.
// A launch on a folder another Lun holds stops before reading or writing
// anything there (InstanceLock), but it may have been started to show
// something: a link from another app, a page double-clicked in the Finder.
// Those come as Apple Events once the app is up, not on the command line,
// so this copy takes them itself for a moment, with handlers of its own and
// none of Lun's, and passes the web addresses and files on to the Lun that
// has the folder. Nothing of the folder is touched on the way.

enum Handover {
    /// The longest a launch waits for the events it was started with. They
    /// come within a quarter of a second, a plain launch's ("open the app")
    /// too, so this is only for a busy Mac.
    static let patience: TimeInterval = 2
    /// After the first, a little longer: several links are an event each.
    static let more: TimeInterval = 0.2

    /// Only what Lun opens from outside and a launch was really handed: web
    /// addresses with a host, and files. Anything else stays behind.
    static func forwardable(_ urls: [URL]) -> [URL] {
        urls.filter { url in
            if url.isFileURL { return true }
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
            return !(url.host ?? "").isEmpty
        }
    }

    /// What to hand on, and the app to hand it to: nothing when there is
    /// nothing to pass, or no app to pass it to.
    static func plan(_ urls: [URL], to app: URL?) -> (urls: [URL], app: URL)? {
        let kept = forwardable(urls)
        guard !kept.isEmpty, let app else { return nil }
        return (kept, app)
    }

    /// The other Lun brought forward, with what this launch was asked to
    /// open. Its process is known when the lock says so; without it, nothing
    /// can be brought forward and the links stay behind, as before.
    static func forward(to running: NSRunningApplication?) {
        guard let running else { return }
        guard let (kept, app) = plan(collect(), to: running.bundleURL) else {
            _ = running.activate(options: [.activateAllWindows])
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        // LaunchServices hands them to the copy already running, not to
        // this one on its way out: tried with two of the same app open.
        let done = DispatchSemaphore(value: 0)
        NSWorkspace.shared.open(kept, withApplicationAt: app, configuration: configuration) { _, error in
            if let error { fputs("Lun: couldn't pass on what this launch was to open: \(error.localizedDescription)\n", stderr) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
    }

    /// The launch's own events, taken in before Lun would have: its handlers
    /// aren't there yet, and these stand in for them, so nothing of Lun's
    /// runs. Events are only taken off the queue, never sent on.
    static func collect() -> [URL] {
        let app = NSApplication.shared
        let collector = Collector()
        collector.install()
        let start = Date()
        var until = start.addingTimeInterval(patience)
        while Date() < until {
            _ = app.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true)
            if collector.heard, until > Date().addingTimeInterval(more) { until = Date().addingTimeInterval(more) }
        }
        return collector.urls
    }

    final class Collector: NSObject {
        private(set) var urls: [URL] = []
        /// The launch's event has come, with or without anything to open.
        private(set) var heard = false

        func install() {
            let events = NSAppleEventManager.shared()
            events.setEventHandler(self, andSelector: #selector(getURL(_:reply:)),
                                   forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
            events.setEventHandler(self, andSelector: #selector(openDocuments(_:reply:)),
                                   forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments))
            for plain in [kAEOpenApplication, kAEReopenApplication] {
                events.setEventHandler(self, andSelector: #selector(launched(_:reply:)),
                                       forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(plain))
            }
        }

        @objc func getURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
            heard = true
            if let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
               let url = Address.link(text) {
                urls.append(url)
            }
        }

        @objc func openDocuments(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
            heard = true
            guard let files = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { return }
            // One file may come bare rather than as a list of one.
            guard files.descriptorType == typeAEList else {
                if let url = files.fileURLValue { urls.append(url) }
                return
            }
            guard files.numberOfItems > 0 else { return }
            for index in 1...files.numberOfItems {
                if let url = files.atIndex(index)?.fileURLValue { urls.append(url) }
            }
        }

        @objc func launched(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) { heard = true }
    }
}
