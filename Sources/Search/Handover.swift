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

    /// The parameter of a link's Apple Event that names the profile it opens
    /// in, by its id: Lun's own ('LPrf'). A link with it opens there
    /// quietly (Links.quietly).
    static let profileKeyword: AEKeyword = 0x4C50_7266

    /// `--profile NAME` and web addresses on this launch's command line,
    /// with another Lun running (#1479): `open -n -g -a Lun --args --profile
    /// Work <url>` from a script. `open` hands a running app nothing after
    /// --args, so it takes -n, which starts this second Lun to pass them on.
    /// Each address goes to the running Lun in an Apple Event of its own
    /// with the profile's id (send), which brings nothing forward; that Lun opens it in the profile and comes to the
    /// front for none of it. A profile the running Lun doesn't have is an
    /// error, and nothing opens: never in some other profile, and never one
    /// made for it, as a launch's --profile would (that is for a launch's
    /// window, this for a sign-in that must land where it belongs). Read
    /// from the folder's list, only read. Nil when the command line asks
    /// for none of this; otherwise how this launch ends. `alerts` off for
    /// the unit tests, where a modal alert would wait for a click forever.
    static func toProfile(arguments: [String], folder: URL, running: NSRunningApplication?, alerts: Bool = true) -> Int32? {
        let links = ProfileLaunchArguments.links(arguments)
        guard !links.isEmpty else { return nil }
        let id: UUID
        switch ProfileLaunchArguments.parse(arguments) {
        case .success(nil):
            return nil
        case .failure(let problem):
            return refuse(problem.localizedDescription, alert: alerts)
        case .success(let name?):
            guard let profile = Profiles.named(name, in: Profiles.listed(in: folder)) else {
                return refuse("There is no profile called “\(name)”. Nothing was opened.", alert: alerts)
            }
            id = profile.id
        }
        guard let running, let app = running.bundleURL else { return refuse("The Lun that is running couldn't be found.", alert: alerts) }
        var failed = false
        for link in links where !send(link, profile: id, to: running.processIdentifier, app: app) { failed = true }
        return failed ? EXIT_FAILURE : EXIT_SUCCESS
    }

    /// One link to the running Lun: straight to its process, which is the
    /// one sure way to reach it. Started by `open -n`, this Lun is an
    /// instance of the app to LaunchServices too, and an event handed to
    /// LaunchServices for "the app" came back here, to be lost as this
    /// one stops. Should the straight way be refused, LaunchServices
    /// after all, which finds the other when this Lun was started from
    /// its executable. Neither brings anything forward.
    private static func send(_ link: URL, profile: UUID, to pid: pid_t, app: URL) -> Bool {
        do {
            _ = try event(link, profile: profile, to: pid).sendEvent(options: [.waitForReply, .neverInteract], timeout: 5)
            return true
        } catch {
            let refused = (error as NSError).code
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            configuration.promptsUserIfNeeded = false
            configuration.appleEvent = event(link, profile: profile)
            var passed = false
            let done = DispatchSemaphore(value: 0)
            NSWorkspace.shared.openApplication(at: app, configuration: configuration) { opened, error in
                if let error {
                    fputs("Lun: couldn't pass \(link.absoluteString) on (\(refused)): \(error.localizedDescription)\n", stderr)
                } else if opened?.processIdentifier == getpid() {
                    fputs("Lun: couldn't pass \(link.absoluteString) on (\(refused)): it came back to this Lun\n", stderr)
                } else {
                    passed = true
                }
                done.signal()
            }
            return done.wait(timeout: .now() + 5) == .success && passed
        }
    }

    /// A link's Apple Event, as another app sends it, and the profile it is
    /// for: to the process `pid`, or with no address, for LaunchServices.
    static func event(_ link: URL, profile: UUID, to pid: pid_t? = nil) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kInternetEventClass), eventID: AEEventID(kAEGetURL),
                                           targetDescriptor: pid.map(NSAppleEventDescriptor.init(processIdentifier:)),
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: link.absoluteString), forKeyword: AEKeyword(keyDirectObject))
        event.setParam(NSAppleEventDescriptor(string: profile.uuidString), forKeyword: profileKeyword)
        return event
    }

    /// Said on stderr, for the script, and in an alert, as a launch's
    /// --profile given wrongly is (Links.applicationWillFinishLaunching):
    /// `open` shows nobody this launch's stderr. A test run's is stderr alone.
    private static func refuse(_ problem: String, alert shown: Bool) -> Int32 {
        fputs("Lun: \(problem)\n", stderr)
        if shown, !Store.testing {
            let alert = NSAlert()
            alert.messageText = "Lun couldn't open the link in the profile asked for"
            alert.informativeText = problem
            alert.alertStyle = .warning
            alert.runModal()
        }
        return EXIT_FAILURE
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
