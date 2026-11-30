import AppKit
import UniformTypeIdentifiers

// Your settings saved to a file and read back: File › Export Settings… and
// File › Import Settings…, and the same in Settings beside Export Spaces
// (#309). For setting up Lun on another Mac, or after a reinstall, and for
// sending with a bug report.
//
// The file is a property list, which any text editor opens and `defaults`
// and plutil read: each setting under the key it has in Lun's own settings,
// as `defaults read` shows it, so a file sent with a report says what the
// settings file would. Only what `lines` names goes in, each as it is now,
// whether chosen or left at its default, so the Mac that reads it ends up
// set as the one that wrote it. What isn't a choice stays out (`leftOut`):
// how wide the column was dragged and where windows were, what the welcome
// and the updater noted, the switches behind a mark in the keychain, and
// anything that only means something on this Mac. Nothing secret is kept in
// the settings, so nothing secret is in the file.
//
// Read back, each line goes through its setting on Preferences, as a click
// in Settings does, so it takes at once and does what its switch does. A
// line of the wrong kind, a choice this build doesn't have, or a key it
// doesn't know is passed over; a setting the file has no line for is left
// as it is, so a file from an older Lun changes only what it says.

@MainActor
enum SettingsFile {
    /// What the file says it is, to be told from any other property list.
    static let format = "lun-settings"
    static let version = 1
    /// The size no settings file comes near.
    static let limit = 1 << 20

    /// One setting: its key, and how it goes into the file and comes back.
    struct Line {
        let key: String
        /// The setting as the file has it, a property list value.
        let read: @MainActor (Preferences) -> Any
        /// What the file's value would do: nil when it is of the wrong kind
        /// or not one this build has; else nothing, when it is what the
        /// setting already is, or the change.
        let offer: @MainActor (Preferences, Any) -> Offer?
    }

    enum Offer {
        case same
        case change(@MainActor () -> Void)
    }

    /// Every setting the file carries, in the order Settings has them,
    /// roughly. The ones Lun retired are not here: they have no row, and
    /// launch puts each back where it is fixed (RetiredSettings).
    static let lines: [Line] = [
        // General.
        choice("mail.webmail", \.webmail),
        bool("handoff", \.handoff),
        bool(Preferences.confirmQuitKey, \.confirmsQuit),
        bool(Preferences.freshKey, \.startsFresh),
        bool("downloads.ask", \.asksWhereToSave),
        bool(Screenshots.key, \.screenshotsInDownloads),
        bool(Updater.installKey, \.installsUpdates),
        // Appearance.
        choice("look", \.look),
        choice("home.theme", \.homeTheme),
        coded("home.tuning", \.homeTuning),
        bool("home.shuffle", \.homeShuffle),
        bool("home.grid", \.homeGrid),
        bool("home.tiles", \.homeTiles),
        bool("pages.dusk", \.darkensPages),
        bool("window.glass", \.glass),
        number("window.glass.grain", \.glassGrain, in: 0...1),
        number("window.glass.clear", \.glassClear, in: 0...1),
        bool("motion.downloads", \.animatesDownloads),
        // The tabs and the column.
        bool("sidebar", \.sidebar),
        choice("sidebar.position", \.sidePosition),
        bool("sidebar.icons", \.sideIcons),
        bool("sidebar.hides", \.sideHides),
        bool("sidebar.newTabRow", \.showsNewTabRow),
        bool("layout.cards", \.cards),
        bool("address.shown", \.addressLine),
        choice("address.place", \.addressPlace),
        bool("bookmarks.bar", \.bookmarksBar),
        bool("bookmarks.side", \.bookmarksInSidebar),
        bool("bookmarks.iconsOnly", \.bookmarksIconsOnly),
        bool("fold.loadingLine", \.showsLoadingLine),
        choice("tabs.newPlace", \.newTabPlace),
        bool("tabs.sleep", \.sleepsTabs),
        choice(SleepPace.key, \.sleepPace),
        sites("tabs.awakeSites", \.awakeSites),
        line("tabs.close.after", \.tabLife, out: { $0.rawValue }, in: { Plist.int($0).flatMap(TabLife.init) }),
        bool("tabs.clickRenames", \.tabClickRenames),
        bool("field.closesTab", \.closesTabUnderField),
        bool("tabs.mirror", \.mirrorsTabs),
        bool("tabs.closeWindow", \.closesWindowWithLast),
        bool("newtab.floating", \.floatingNewTab),
        bool("tabs.switcherLeavesOutPins", \.switcherLeavesOutPins),
        // Spaces, profiles and pins.
        bool("spaces", \.usesSpaces),
        bool(Preferences.spacesOnCommandKey, \.spacesOnCommand),
        bool("profiles.oneWindow", \.profilesInOneWindow),
        bool(SpaceRoutes.key, \.sendsLinksToSpaces),
        bool("links.ask", \.asksSpaceForLinks),
        bool("pins.list", \.listsPins),
        bool("pins.favorites", \.favorites),
        bool("pins.preview", \.pinPreviews),
        bool("pins.colour", \.pinColours),
        // Search.
        choice("search.engine", \.engine),
        text("search.custom", \.customEngine),
        text("search.customSuggest", \.customSuggest),
        bool("search.suggest", \.engineSuggests),
        bool("field.top", \.returnTakesTop),
        coded("search.keywords", \.keywords),
        bool("launcher.on", \.launcher),
        codedOrNone("launcher.key", \.launcherKey),
        // Pages, links and video.
        number("pageZoom", \.pageZoom, in: 0.5...3),
        bool("pages.capture", \.capturesPages),
        bool("pages.capture.copyOnly", \.copiesCapturesOnly),
        bool("hiding.shapes", \.hidingShapes),
        bool("links.show", \.showsLinks),
        bool("links.peek", \.peeksLinks),
        choice("links.peekClick", \.peekClick),
        bool("split.controls", \.splitControls),
        bool("autoscroll", \.autoScroll),
        bool("autocorrect", \.autocorrect),
        bool("inlinePredictions", \.inlinePredictions),
        text("translate.target", \.translateTarget),
        sites(PageTranslator.alwaysKey, \.translateAlways),
        text("panel.site", \.panelSite),
        bool("float.flicks", \.floatFlicks),
        bool("float.leave", \.floatsOnLeave),
        bool("float.away", \.floatsAway),
        bool(Preferences.waitsKey, \.waitsForPlay),
        bool("meet.pip", \.meetPiP),
        bool("fullscreen.inPlace", \.fullScreenInPlace),
        // Privacy and passwords.
        bool("shield", \.shielded),
        bool("privacy.cookieBanners", \.refusesCookieBanners),
        bool("sites.keep", \.keepsSignIns),
        sites("privacy.popupSites", \.popupSites),
        bool("notifications.ask", \.siteNotifications),
        bool("passwords.save", \.savesPasswords),
        bool("passwords.fill", \.fillsPasswords),
        bool("passwords.fill.prove", \.asksBeforeFilling),
        bool("passwords.apple", \.applePasswords),
        bool("contacts.fill", \.fillsContacts),
        // For developers.
        bool("inspector.chrome", \.inspectorChrome),
        bool("inspector.dark", \.inspectorDark),
        bool("sites.styles", \.sitesStyles),
        bool(DevMode.localKey, \.developerLocal),
    ]

    static let keys = Set(lines.map(\.key))

    /// What Preferences keeps that the file leaves out, and why. Every key
    /// Prefs.swift writes is in `lines`, here, or retired (SettingsFileTests),
    /// so a setting added later is a choice made for it too.
    static let leftOut: Set<String> = [
        // Scripting the browser, and agents driving it: each needs its mark
        // in the keychain as well, given in Settings on this Mac, and a file
        // must never be the way they are turned on.
        "bench", "agents",
        // Notes the app keeps, not choices: the welcome walked through, what
        // a launch settled once, the kind of build passkeys were last set
        // under, the update hidden from the window.
        "welcomed", SidebarDefault.settledKey, "passkeys.for", "passkeys.entitled", UpdateNotice.hiddenKey,
        // Where things were left: the column narrowed to its strip, the
        // widths the column and the side panel were dragged to, the last
        // answers to Which Space.
        "sidebar.narrowed", "sidebar.width", "sidepanel.width", "links.ask.last",
        // This Mac's own: the downloads folder, the picture behind new tabs
        // (a copy in Lun's folder), and the rules that send links to spaces,
        // which name this Mac's spaces by their ids, with the sites whose
        // offer of one was answered Not Now.
        "downloads", "home.theme.image", SpaceRoutes.rulesKey, SpaceRoutes.otherKey, SpaceRoutes.declinedKey,
        // The assistant, which this build doesn't have (AI.shipped).
        "ai", "ai.provider", "ai.models",
        // Read once from before and never written: how the tabs were held
        // when there were four ways, and what tabs wore (RetiredSettings).
        "manner", "glyph", "pages.120", "inspector",
        // WebKit's and AppKit's own copies of autocorrect and inline
        // predictions, written from those two settings.
        Preferences.autocorrectKey, Preferences.inlinePredictionsKey,
    ]

    // MARK: - The file

    /// What the file holds: the settings, your shortcuts, and which Lun
    /// wrote it, for whoever reads it.
    static func contents(_ prefs: Preferences, shortcuts: ShortcutStore) -> [String: Any] {
        [
            "format": format,
            "version": version,
            "app": "Lun \(Updater.version)",
            "exported": Date(),
            "settings": Dictionary(uniqueKeysWithValues: lines.map { ($0.key, $0.read(prefs)) }),
            "shortcuts": shortcuts.fileValue,
        ]
    }

    static func data(_ prefs: Preferences, shortcuts: ShortcutStore) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: contents(prefs, shortcuts: shortcuts), format: .xml, options: 0)
    }

    /// What a file would change, read against the settings as they are.
    struct Reading {
        /// The settings that would change, in the order of `lines`.
        var changes: [(key: String, apply: @MainActor () -> Void)] = []
        /// How many shortcuts would change, and the change, when the file
        /// has them.
        var shortcuts: (count: Int, apply: @MainActor () -> Void)?
        /// Lines passed over: keys this Lun doesn't take from a file, and
        /// values of the wrong kind.
        var ignored: [String] = []

        var shortcutCount: Int { shortcuts?.count ?? 0 }
        var count: Int { changes.count + shortcutCount }

        @MainActor func apply() {
            for change in changes { change.apply() }
            if shortcutCount > 0 { shortcuts?.apply() }
        }
    }

    /// Nil when the data isn't a Lun settings file.
    static func read(_ data: Data, against prefs: Preferences, shortcuts: ShortcutStore) -> Reading? {
        guard data.count <= limit,
              let top = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              top["format"] as? String == format
        else { return nil }
        var reading = Reading()
        let settings = top["settings"] as? [String: Any] ?? [:]
        for line in lines {
            guard let value = settings[line.key] else { continue }
            switch line.offer(prefs, value) {
            case nil: reading.ignored.append(line.key)
            case .same: break
            case .change(let apply): reading.changes.append((line.key, apply))
            }
        }
        reading.ignored += settings.keys.filter { !keys.contains($0) }.sorted()
        if let value = top["shortcuts"] {
            if let offer = shortcuts.offer(value) { reading.shortcuts = offer } else { reading.ignored.append("shortcuts") }
        }
        return reading
    }

    /// "12 settings and 3 shortcuts".
    static func said(_ reading: Reading) -> String {
        func count(_ n: Int, _ one: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(one)s" }
        let parts = [reading.changes.isEmpty ? nil : count(reading.changes.count, "setting"),
                     reading.shortcutCount == 0 ? nil : count(reading.shortcutCount, "shortcut")].compactMap { $0 }
        return parts.joined(separator: " and ")
    }

    /// The rows that would change, by the names Settings gives them, and
    /// what was passed over.
    static func details(_ reading: Reading) -> String {
        var names: [String] = []
        for change in reading.changes {
            let name = SettingsIndex.items.first { $0.keys.contains(change.key) || $0.id == change.key }?.title ?? change.key
            if !names.contains(name) { names.append(name) }
        }
        if reading.shortcutCount > 0 { names.append("Shortcuts") }
        let shown = names.prefix(6).joined(separator: ", ")
        var said = names.count > 6 ? "\(shown) and \(names.count - 6) more." : shown + "."
        if !reading.ignored.isEmpty {
            let n = reading.ignored.count
            said += n == 1 ? " One line this Lun doesn't take is left out." : " \(n) lines this Lun doesn't take are left out."
        }
        return said
    }

    // MARK: - Lines

    private static func line<T: Equatable>(_ key: String, _ setting: ReferenceWritableKeyPath<Preferences, T>,
                                           out: @escaping (T) -> Any, in read: @escaping (Any) -> T?) -> Line {
        Line(key: key, read: { out($0[keyPath: setting]) }, offer: { prefs, value in
            guard let new = read(value) else { return nil }
            return new == prefs[keyPath: setting] ? .same : .change { prefs[keyPath: setting] = new }
        })
    }

    private static func bool(_ key: String, _ setting: ReferenceWritableKeyPath<Preferences, Bool>) -> Line {
        line(key, setting, out: { $0 }, in: Plist.bool)
    }

    private static func text(_ key: String, _ setting: ReferenceWritableKeyPath<Preferences, String>) -> Line {
        line(key, setting, out: { $0 }, in: { $0 as? String })
    }

    private static func number(_ key: String, _ setting: ReferenceWritableKeyPath<Preferences, Double>,
                               in range: ClosedRange<Double>) -> Line {
        line(key, setting, out: { $0 }, in: { Plist.double($0).flatMap { range.contains($0) ? $0 : nil } })
    }

    /// One of a setting's choices, by the name its line has in the settings.
    private static func choice<T: RawRepresentable & Equatable>(
        _ key: String, _ setting: ReferenceWritableKeyPath<Preferences, T>
    ) -> Line where T.RawValue == String {
        line(key, setting, out: { $0.rawValue }, in: { ($0 as? String).flatMap(T.init) })
    }

    /// Sites, sorted, as the settings keep them.
    private static func sites(_ key: String, _ setting: ReferenceWritableKeyPath<Preferences, Set<String>>) -> Line {
        line(key, setting, out: { $0.sorted() }, in: { ($0 as? [String]).map(Set.init) })
    }

    /// A setting the settings keep as JSON, in the file as a property list
    /// of its own, which reads better than JSON in a string.
    private static func coded<T: Codable & Equatable>(_ key: String, _ setting: ReferenceWritableKeyPath<Preferences, T>) -> Line {
        line(key, setting, out: { Plist.encode($0) ?? "" }, in: { Plist.decode($0) })
    }

    /// The same for a setting that can be nothing: an empty string, as a
    /// property list has no nil.
    private static func codedOrNone<T: Codable & Equatable>(
        _ key: String, _ setting: ReferenceWritableKeyPath<Preferences, T?>
    ) -> Line {
        line(key, setting, out: { $0.flatMap(Plist.encode) ?? "" }, in: { value -> T?? in
            if (value as? String) == "" { return .some(nil) }
            return (Plist.decode(value) as T?).map { .some($0) }
        })
    }

    /// Property list values read strictly: a number is no switch and a
    /// switch no number, though Foundation hands both over as NSNumber.
    enum Plist {
        static func bool(_ value: Any) -> Bool? {
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
            return number.boolValue
        }

        static func double(_ value: Any) -> Double? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite else { return nil }
            return number.doubleValue
        }

        static func int(_ value: Any) -> Int? {
            double(value).flatMap { Int(exactly: $0) }
        }

        static func encode<T: Encodable>(_ value: T) -> Any? {
            guard let data = try? PropertyListEncoder().encode(value) else { return nil }
            return try? PropertyListSerialization.propertyList(from: data, format: nil)
        }

        static func decode<T: Decodable>(_ value: Any) -> T? {
            guard PropertyListSerialization.propertyList(value, isValidFor: .binary),
                  let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
            else { return nil }
            return try? PropertyListDecoder().decode(T.self, from: data)
        }
    }
}

extension Browser {
    /// File › Export Settings….
    func exportSettings() {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.directoryURL = downloadsFolder
        panel.nameFieldStringValue = "Lun Settings.plist"
        panel.allowedContentTypes = [.propertyList]
        panel.message = "Your settings and shortcuts, to bring into Lun on another Mac."
        let save: (NSApplication.ModalResponse) -> Void = { [weak self] answer in
            guard answer == .OK, let file = panel.url, let self else { return }
            self.announce(self.exportSettings(to: file), file: file)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: save) } else { save(panel.runModal()) }
    }

    /// Writes the file and says so.
    @discardableResult
    func exportSettings(to file: URL) -> String {
        do {
            try SettingsFile.data(prefs, shortcuts: .shared).write(to: file, options: .atomic)
        } catch {
            return "Couldn't save the settings: \(error.localizedDescription)"
        }
        return "Settings exported"
    }

    /// File › Import Settings…: a settings file chosen, then what it would
    /// change, taken only once you say so.
    func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "A file from Export Settings…, in Lun on this Mac or another."
        let open: (NSApplication.ModalResponse) -> Void = { [weak self] answer in
            guard answer == .OK, let file = panel.url, let self else { return }
            // After the panel has gone: a sheet can't open while another
            // is still on its way out.
            DispatchQueue.main.async { self.askToImportSettings(from: file) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: open) } else { open(panel.runModal()) }
    }

    /// What the file would change here. Nil for any other file.
    func readSettings(_ file: URL) -> SettingsFile.Reading? {
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= SettingsFile.limit,
              let data = try? Data(contentsOf: file)
        else { return nil }
        return SettingsFile.read(data, against: prefs, shortcuts: .shared)
    }

    /// Takes what the file would change and says what it took.
    @discardableResult
    func takeSettings(_ reading: SettingsFile.Reading) -> String {
        reading.apply()
        return "\(SettingsFile.said(reading)) imported"
    }

    private func askToImportSettings(from file: URL) {
        guard let reading = readSettings(file) else { return announce("That isn't a Lun settings file") }
        guard reading.count > 0 else { return announce("Those are your settings already") }
        let alert = NSAlert()
        alert.messageText = "Import \(SettingsFile.said(reading))?"
        alert.informativeText = SettingsFile.details(reading)
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        let answered: (NSApplication.ModalResponse) -> Void = { [weak self] answer in
            guard answer == .alertFirstButtonReturn, let self else { return }
            self.announce(self.takeSettings(reading))
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: answered) } else { answered(alert.runModal()) }
    }
}
