import SwiftUI

/// The first time. Four short pages over the window, in the app's own
/// language: what this is, what to bring over, how to hold it, and whether
/// links from other apps should come here — and a fifth, until an email has
/// been given once, offering the iPhone beta and news by email (OptIn.swift).
/// Nothing is asked twice, and every page can be skipped.
///
/// Each page is one thing, down the middle: a heading, a line under it, what
/// there is to choose, and one button that does it. Where that button does
/// something (brings things over, asks macOS for the default), "Not now"
/// under it goes on without. Nothing is written smaller than can be read, or
/// in the grey kept for rules and switches.
///
/// The first page also holds Sync with iCloud and Handoff, on for a new
/// install (SyncDefault.swift): there, before Skip or Get Started, so nobody
/// leaves without having seen them. They take effect when the welcome is
/// left, however it is; nothing goes anywhere while it is up.
struct WelcomePanel: View {
    @ObservedObject var browser: Browser
    @ObservedObject var prefs: Preferences

    @State private var page = 0
    // Sync with iCloud and Handoff, as they will be once the welcome is
    // left (SyncDefault.starts).
    @State private var syncs = SyncDefault.startsNow().sync
    @State private var handsOff = SyncDefault.startsNow().handoff
    @State private var forward = true

    // Bringing things over. The browsers are looked for when their page is
    // first reached: finding them goes through each one's folders, and as an
    // initial value that ran every time the panel was made, the first
    // window's included, for a page that isn't showing yet.
    @State private var sources: [ImportSource] = []
    @State private var unreadable: [String] = []
    @State private var looked = false
    /// The ones to bring from, by id: any number of them. Nil until one is
    /// pressed, which means the first.
    @State private var chosen: Set<String>?
    /// The ones already brought from, which aren't brought twice.
    @State private var done: Set<String> = []
    /// Each one's profiles and what its sidebar holds, counted off the main
    /// thread once the page is there (WelcomeSpaces.swift).
    @State private var finds: [String: WelcomeFind] = [:]
    /// The ones being brought from, or the last that were: their rows stay
    /// once nothing more is picked.
    @State private var queue: [ImportSource] = []
    @State private var wantsSpaces = true
    @State private var wantsPasswords = true
    @State private var wantsHistory = true
    @State private var wantsBookmarks = true
    @State private var bringing = false
    /// What came, kind by kind, from the last time Bring Over was pressed.
    @State private var haul: Haul?

    // The default browser.
    @State private var isDefault = Links.isDefault
    @State private var asked = false
    /// The browser there is to go back to, once its page is reached.
    @State private var had: String?

    private var picks: [ImportSource] {
        let ids = chosen ?? Set(sources.first.map { [$0.id] } ?? [])
        return sources.filter { ids.contains($0.id) && !done.contains($0.id) }
    }
    private var importsPasswords: Bool { picks.contains(where: \.importsPasswords) }
    /// What is known of the browsers the page is about: the ones picked, or
    /// the ones just brought from.
    private var found: [WelcomeFind] { (choosing ? picks : queue).compactMap { finds[$0.id] } }
    private var bringsSpaces: Bool { wantsSpaces && found.contains(where: \.bringsSpaces) }
    /// The first page's words, in after its mark has been written.
    @State private var said = false
    private var bringsSomething: Bool { bringsSpaces || (importsPasswords && wantsPasswords) || wantsHistory || wantsBookmarks }

    /// Read once: the email page stays to the end once it is there, for
    /// its thanks.
    @State private var offersEmail = OptIn.offered()
    /// For pictures: the page to open at, the browsers picked there, and
    /// the email page's state.
    var startPage = 0
    var startChosen: Set<String>?
    var optInStart: OptInForm.Phase = .idle
    var optInEmail = ""
    @State private var began = false

    /// Set Up Like Arc from the welcome: what it turned on, for its line
    /// and Undo. Nothing changes unless it is pressed.
    @State private var arcSaid: String?
    @ObservedObject private var likeArc = LikeArc.shared

    private var pages: Int { offersEmail ? 5 : 4 }

    /// How wide a page is: a line of the text under a heading is read at a
    /// glance at this width, and two window drawings fit side by side.
    private static let column: CGFloat = 460
    /// The page with the two window drawings is wider: they are what is
    /// chosen between there, and have to be read as windows.
    private static let wide: CGFloat = 640

    var body: some View {
        ZStack {
            Palette.ground.ignoresSafeArea()

            VStack(spacing: 0) {
                // A short window scrolls the page rather than pushing the
                // button off its bottom edge.
                ZStack {
                    ViewThatFits(in: .vertical) {
                        current
                        ScrollView(showsIndicators: false) { current.padding(.vertical, 12) }
                    }
                    .frame(maxWidth: page == 2 ? WelcomePanel.wide : WelcomePanel.column, maxHeight: .infinity)
                    // ViewThatFits places what it picks by itself, and the
                    // page coming in faded where it stood while the one
                    // leaving slid: as one piece it takes the slide too.
                    .geometryGroup()
                    .id(page)
                    // Under Reduce Motion one page fades into the next where
                    // it stands, which is what that setting asks for in
                    // place of a slide.
                    .transition(Motion.reduced ? .opacity.animation(Motion.dissolve) : .page(forward: forward))
                }
                foot
            }
            // Clear of the window's own buttons, which stay over this.
            .padding(.top, 44)
            .padding(.horizontal, 32)
            .padding(.bottom, 26)
        }
        .animation(Motion.glide, value: page)
        .transition(.opacity)
        .onAppear {
            guard !began else { return }
            began = true
            if let startChosen { chosen = startChosen }
            go(to: min(startPage, pages - 1))
        }
    }

    @ViewBuilder
    private var current: some View {
        switch page {
        case 0: welcome
        case 1: bring
        case 2: hold
        case 3: links
        default: early
        }
    }

    // MARK: - the pages

    private var welcome: some View {
        VStack(spacing: 0) {
            Wordmark(height: 88)
                .accessibilityElement()
                .accessibilityLabel("Lun")
            Group {
                Text("A small, fast, quiet browser for the Mac.")
                    .font(.system(size: 19, weight: .medium))
                    .tracking(-0.2)
                    .foregroundStyle(Palette.ink)
                    .padding(.top, 28)
                devices
                    .padding(.top, 40)
            }
            .opacity(said ? 1 : 0)
            .offset(y: said ? 0 : 8)
        }
        .onAppear {
            // After the mark, which takes about a second to write.
            withAnimation(Motion.slow?.delay(0.85)) { said = true }
        }
    }

    /// Sync with iCloud and Handoff, in sight before anything starts.
    private var devices: some View {
        VStack(spacing: 12) {
            Box {
                Choice("Sync with iCloud", "Open tabs, pins, spaces, bookmarks and a few settings, on your iPhone and other Macs. End-to-end encrypted, in your own iCloud.", on: $syncs)
                Rule(inset: 0)
                Choice("Handoff", "The page in front shows up on your iPhone and iPad.", on: $handsOff)
            }
            Text("Nothing starts until you leave this welcome. Both are in Settings › General.")
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var bring: some View {
        // Closer than the other pages' 24: Arc with two profiles, every row
        // there, still stands whole in the window a new install opens.
        VStack(spacing: 20) {
            heading("Bring your things over.",
                    sources.isEmpty ? "Spaces, pins, passwords, bookmarks and history from the browser you're coming from."
                                    : sources.count > 1 ? "Pick the browsers you're coming from. Nothing in them changes."
                                                        : "From the browser you're coming from. Nothing in it changes.")

            if sources.isEmpty {
                if unreadable.isEmpty {
                    Box {
                        Text("No other browser found on this Mac, so there is nothing to bring.")
                            .font(.system(size: 14))
                            .foregroundStyle(Palette.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                VStack(spacing: 10) {
                    browsers
                    if found.contains(where: \.several) {
                        WelcomeProfiles(finds: found) { finds[$0]?.chosen = $1 }
                            .disabled(!choosing)
                            .transition(.opacity)
                    }
                }

                Box {
                    // First, and only for a browser that keeps some: what
                    // someone coming from Arc is looking for.
                    if found.contains(where: \.keepsSpaces) {
                        kind(.spaces, "Spaces and pins", spacesLine, on: $wantsSpaces, offered: found.contains(where: \.bringsSpaces))
                        Rule(inset: 0)
                    }
                    kind(.passwords, "Passwords", passwordsLine, on: $wantsPasswords, offered: importsPasswords || picks.isEmpty)
                    Rule(inset: 0)
                    kind(.bookmarks, "Bookmarks", "Folders and all, behind the bookmark button.", on: $wantsBookmarks)
                    Rule(inset: 0)
                    kind(.history, "History", "The last few thousand places, for finishing addresses.", on: $wantsHistory)
                }
                .disabled(choosing && picks.isEmpty)
                .opacity(choosing && picks.isEmpty ? 0.5 : 1)

                if let haul, !bringing, !haul.troubles.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 11.5, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(haul.troubles.joined(separator: "\n"))
                            .font(.system(size: 13.5))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Palette.ink)
                    .transition(.opacity)
                }
            }

            if !unreadable.isEmpty {
                Text(unreadable.joined(separator: "\n"))
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Safari, a browser on another Mac, one Lun can't read: what it
            // exported, bookmarks, passwords or Safari's own ZIP.
            Quiet(sources.isEmpty ? "Bring in a file another browser exported…" : "Or bring in a file another browser exported…") {
                browser.importFile()
            }
        }
        .animation(Motion.settle, value: haul)
        .animation(Motion.settle, value: bringing)
        .animation(Motion.settle, value: picks.map(\.id))
    }

    /// Whether the kinds are still to choose. Not while they are coming
    /// over, nor once they are here, until another browser is picked.
    private var choosing: Bool { !bringing && (haul == nil || !picks.isEmpty) }

    /// One kind's row: its switch while there is something to choose, and
    /// how it is going from when Bring Over is pressed. One that wasn't
    /// asked for steps back then.
    private func kind(_ kind: Haul.Kind, _ title: String, _ detail: String, on: Binding<Bool>, offered: Bool = true) -> some View {
        let line = haul?.lines[kind]
        return HStack(spacing: 14) {
            // Spaces, pins and tabs are three numbers, in the line under the title.
            Said(title, detail, count: kind == .spaces ? nil
                 : line.flatMap { $0.stage == .refused || ($0.stage == .coming && $0.count == 0) ? nil : $0.count })
            if choosing {
                if offered {
                    Switch(on: on)
                        .accessibilityLabel(title)
                        .transition(.opacity)
                }
            } else if let line {
                Came(stage: line.stage)
            }
        }
        .opacity(choosing || line != nil ? 1 : 0.5)
        // What came of the spaces is in the line under them, with where the
        // other profiles' are.
        .modifier(Heard(line: choosing ? nil : haul?.said(kind).map {
            "\(title), " + (kind == .spaces && line?.stage == .here ? detail.replacingOccurrences(of: "\n", with: " ") : $0)
        }))
    }

    /// What the spaces row says: what is there while there is something to
    /// choose, and what came once it has (WelcomeFind.lines).
    private var spacesLine: String {
        let took = !choosing && haul?.lines[.spaces]?.stage == .here ? haul?.took : nil
        return WelcomeFind.lines(found, alone: found.count == 1, took: took).joined(separator: "\n")
    }

    /// What the passwords row says of the browsers picked: where they go,
    /// what macOS will ask, and which of them can't give theirs.
    private var passwordsLine: String {
        let without = picks.filter { !$0.importsPasswords }
        guard importsPasswords else {
            if without.count == 1, let one = without.first {
                return one.passwordsInPasswordsApp
                    ? "\(one.name) keeps them in the Passwords app: export them there, then bring in the file."
                    : "Not from \(one.name) yet."
            }
            guard without.isEmpty else { return "Not from these yet." }
            let locked = haul.map(\.undecrypted) ?? 0
            return "Into your Mac's keychain." + (locked > 0 ? " \(locked.formatted()) couldn't be decrypted." : "")
        }
        let with = picks.filter(\.importsPasswords)
        let key = with.count == 1 ? "\(with[0].name)'s key" : "each browser's key"
        let rest = without.isEmpty ? "" : " Not from \(ImportSource.listed(without.map(\.name))) yet."
        return "Into your Mac's keychain. macOS asks once for \(key).\(rest)"
    }

    /// The browsers found on this Mac, each under its own icon: any number
    /// of them can be picked, and are brought from one after another. One
    /// with several profiles is asked about under them; sign-ins, extensions
    /// and the open tabs of a browser without spaces are in the full page
    /// (File › Bring Things Over…).
    private var browsers: some View {
        let picked = Set(picks.map(\.id))
        let row = HStack(spacing: 10) {
            ForEach(sources) { one in
                Source(name: one.name, icon: one.icon, chosen: picked.contains(one.id), done: done.contains(one.id)) {
                    guard !bringing else { return }
                    var now = chosen ?? Set(sources.first.map { [$0.id] } ?? [])
                    if now.contains(one.id) { now.remove(one.id) } else { now.insert(one.id) }
                    chosen = now
                }
            }
        }
        // The chosen one's shadow, which a scroll view would cut.
        .padding(.vertical, 4)
        return ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal, showsIndicators: false) { row.padding(.horizontal, 2) }
        }
    }

    private var hold: some View {
        VStack(spacing: 24) {
            heading("Tabs on the side, or on top.", "Change your mind any time with ⇧⌘S.")
            HStack(spacing: 14) {
                Way(title: "Sidebar", sidebar: true, glyph: prefs.glyph, chosen: browser.sidebar) {
                    withAnimation(Motion.glide) { prefs.defaultSidebar = true }
                }
                Way(title: "Tab strip", sidebar: false, glyph: prefs.glyph, chosen: !browser.sidebar) {
                    withAnimation(Motion.glide) { prefs.defaultSidebar = false }
                }
            }
            Box {
                HStack(spacing: 12) {
                    Said("Tabs wear", "A site's own icon, or its first letter.")
                    Segmented(options: Glyph.allCases.map { ($0, $0.title) }, selection: $prefs.glyph)
                        .fixedSize()
                }
                Rule(inset: 0)
                arc
            }
            .frame(maxWidth: WelcomePanel.column)
        }
    }

    /// Coming from Arc? One button for Arc's way (LikeArc), optional like
    /// everything here: Continue goes on without it.
    private var arc: some View {
        HStack(spacing: 12) {
            // With spaces brought over a page ago, it doesn't offer them again.
            Said("Coming from Arc?", arcSaid ?? (prefs.usesSpaces ? "Your spaces are here. This adds tabs on the left, the same in every window, and Arc's habits: tabs that close after 12 hours, peek, floating video."
                : "Tabs on the left, the same in every window, spaces, pinned rows, and Arc's habits: tabs that close after 12 hours, peek, floating video."))
            if arcSaid != nil, likeArc.undoable(prefs) {
                Pill("Undo", large: true) {
                    withAnimation(Motion.glide) { likeArc.undo(prefs) }
                    arcSaid = nil
                }
            } else if prefs.looksLikeArc {
                if arcSaid == nil {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
                        Text("Set up like Arc").font(.system(size: 12.5))
                    }
                    .foregroundStyle(Palette.muted)
                    .fixedSize()
                }
            } else {
                Pill("Set Up Like Arc", large: true) {
                    arcSaid = LikeArc.said(withAnimation(Motion.glide) { likeArc.setUp(prefs) })
                }
            }
        }
        .animation(Motion.settle, value: arcSaid)
    }

    private var links: some View {
        VStack(spacing: 24) {
            if let icon = NSImage(named: NSImage.applicationIconName) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 84, height: 84)
                    .accessibilityHidden(true)
            }
            heading(isDefault ? "Lun is your default browser." : "Make Lun your default browser.",
                    "Links you click in Mail, Slack and other apps open here.")
            if let aside {
                Text(aside)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .contentTransition(.opacity)
                    .transition(.opacity)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Worth knowing")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .padding(.leading, 4)
                Box(spacing: 11) {
                    Key("⌘T", "A new tab. Type a place, or words to search.")
                    Key("⌘K", "Every open tab, by name.")
                    Key("⌥⌘N", "Two pages side by side.")
                    Key("⌘,", "Settings. ⌘F there finds any of them.")
                }
            }
            .padding(.top, 6)
        }
        .animation(Motion.settle, value: isDefault)
        .animation(Motion.settle, value: asked)
    }

    /// The line under the heading: the week to try Lun in, what macOS does
    /// at the press, and what comes of it. One line for all three, so the
    /// page stays where it is as they follow each other.
    private var aside: String? {
        if isDefault { return DefaultForAWeek.shared.note.map { "After a week, Lun asks if you want \($0.had.name) back." } }
        if asked { return "macOS asks in its own dialog." }
        return had.map { "Try it for a week. Lun remembers you had \($0)." }
    }

    /// Light, and skippable like every page: Start Browsing goes on
    /// without it (OptIn.swift).
    private var early: some View {
        OptInWelcomePage(start: optInStart, startEmail: optInEmail) { url in
            finish()
            _ = browser.open(url, foreground: true)
        }
    }

    // MARK: - the bottom edge

    /// What the page's one button says and does.
    private var main: (title: String, act: () -> Void) {
        switch page {
        case 0:
            return ("Get Started", next)
        case 1 where bringing:
            return ("Bringing…", {})
        case 1 where !picks.isEmpty:
            let from = picks.count > 2 ? "\(picks.count) Browsers" : ImportSource.listed(picks.map(\.name))
            return ("Bring Over from \(from)", bringAll)
        case 3 where !isDefault:
            return ("Make Lun the Default", {
                asked = true
                DefaultForAWeek.shared.tryLun { isDefault = $0 }
            })
        default:
            return (page < pages - 1 ? "Continue" : "Start Browsing", next)
        }
    }

    /// The way on without the page's button, where that button does
    /// something; on the first page, the way out of all of it.
    private var second: (title: String, act: () -> Void)? {
        switch page {
        case 0: return ("Skip", finish)
        case 1 where !picks.isEmpty && !bringing: return ("Not now", next)
        case 3 where !isDefault: return ("Not now", next)
        default: return nil
        }
    }

    private var foot: some View {
        VStack(spacing: 0) {
            Big(main.title, busy: bringing, act: main.act)
                .disabled(bringing || (page == 1 && !picks.isEmpty && !bringsSomething))
                .keyboardShortcut(.defaultAction)
            // Its room is kept where there is none, so the button stays put
            // from page to page.
            Quiet(second?.title ?? " ") { second?.act() }
                .opacity(second == nil ? 0 : 1)
                .disabled(second == nil)
                .accessibilityHidden(second == nil)
                .padding(.top, 12)
            ZStack {
                Steps(pages: pages, at: page)
                    .accessibilityElement()
                    .accessibilityLabel("Page \(page + 1) of \(pages)")
                if page > 0 {
                    HStack {
                        Quiet("Back", glyph: "chevron.left") { turn(to: page - 1, forward: false) }
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 22)
        }
        .padding(.top, 20)
    }

    // MARK: - doing

    private func next() {
        if page < pages - 1 { turn(to: page + 1, forward: true) } else { finish() }
    }

    /// To another page, sliding the way it lies. A page goes out the way it
    /// was last drawn to go: turning round, it is drawn once more before it
    /// leaves, or it slid out on the side the next one came in from.
    private func turn(to target: Int, forward on: Bool) {
        guard on != forward else { return go(to: target) }
        forward = on
        DispatchQueue.main.async { go(to: target) }
    }

    private func go(to target: Int) {
        if target == 1, !looked {
            looked = true
            sources = ImportSource.installed()
            unreadable = Chromium.unreadable().map(\.message)
            for source in sources { finds[source.id] = WelcomeFind(source) }
            count()
        }
        if target == 3 { had = DefaultForAWeek.shared.previous?.name }
        page = target
    }

    /// Each browser's profiles by name and what its sidebar holds, off the
    /// main thread, one after another, the one picked first: the page
    /// stands as it is and the numbers come into it.
    private func count() {
        let sources = sources
        DispatchQueue.global(qos: .userInitiated).async {
            for source in sources {
                let read = WelcomeFind.Read(source)
                DispatchQueue.main.async { finds[source.id]?.took(read) }
            }
        }
    }

    /// From each browser picked, one after another (Browser.bringOver).
    /// What came is added up on each kind's own row (Haul); what went wrong
    /// is said under them, by browser.
    private func bringAll() {
        guard !picks.isEmpty else { return }
        var kinds: Set<Haul.Kind> = []
        if bringsSpaces { kinds.insert(.spaces) }
        if wantsPasswords { kinds.insert(.passwords) }
        if wantsBookmarks { kinds.insert(.bookmarks) }
        if wantsHistory { kinds.insert(.history) }
        queue = picks
        bringing = true
        // The profile used most recently, unless another was picked.
        let from = queue.map { source in
            Browser.Bring(source: source, profile: finds[source.id]?.known == true ? finds[source.id]?.profile : source.usual)
        }
        browser.bringOver(from, kinds, now: { haul = $0 }, read: { done.insert($0.id) }, done: { came in
            bringing = false
            // Heard as well as seen: nothing else says it is over.
            AccessibilityNotification.Announcement(came.said).post()
        })
    }

    private func finish() {
        SyncDefault.welcomeLeft(sync: syncs, handoff: handsOff, prefs: prefs, icloud: ICloudSync.shared)
        prefs.welcomed = true
        withAnimation(Motion.settle) { browser.welcoming = false }
    }

    private func heading(_ title: String, _ line: String) -> some View {
        VStack(spacing: 10) {
            Text(title)
                .font(.system(size: 28, weight: .semibold))
                .tracking(-0.4)
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(line)
                .font(.system(size: 15))
                .foregroundStyle(Palette.muted)
                .lineSpacing(3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - pieces

    /// The mark alone, at whatever height the page wants — no plate behind
    /// it, the same as everywhere else it's drawn. Here it is written as
    /// the page comes, l then u then n, unless motion is reduced.
    private struct Wordmark: View {
        let height: CGFloat
        @State private var drawn: CGFloat = Motion.reduced ? 1 : 0

        var body: some View {
            LogomarkWritten(drawn: drawn)
                .frame(height: height)
                .onAppear {
                    guard drawn < 1 else { return }
                    withAnimation(Motion.drawn?.delay(0.1)) { drawn = 1 }
                }
        }
    }

    /// Where you are, at the foot: a sign for each page, joined by a line.
    /// Those behind you are ticked and the line to them is inked in, the one
    /// you're on is lit, the ones ahead wait. Every sign keeps its place
    /// whatever its state, so nothing beside it moves.
    private struct Steps: View {
        let pages: Int
        let at: Int

        /// iCloud, bringing over, the two ways, links, the iPhone.
        private static let signs = ["icloud", "square.and.arrow.down", "sidebar.left", "link", "iphone"]

        var body: some View {
            HStack(spacing: 5) {
                ForEach(0..<pages, id: \.self) { i in
                    if i > 0 {
                        Capsule()
                            .fill(Palette.faint)
                            .overlay { Capsule().fill(Palette.ink).scaleEffect(x: i <= at ? 1 : 0, anchor: .leading) }
                            .frame(width: 18, height: 1.5)
                    }
                    sign(i)
                }
            }
        }

        private func sign(_ i: Int) -> some View {
            ZStack {
                Circle().fill(i == at ? Palette.ink : i < at ? Palette.fillHover : Palette.fill)
                if i < at {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .transition(.pop)
                } else {
                    Image(systemName: Steps.signs[i])
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(i == at ? Palette.ground : Palette.muted)
                        .transition(.pop)
                }
            }
            .frame(width: 26, height: 26)
            .scaleEffect(i == at ? 1 : 0.85)
        }
    }

    /// How a kind is coming over, where its switch was: turning, ticked, or
    /// marked where the browser wouldn't give it.
    private struct Came: View {
        let stage: Haul.Stage

        var body: some View {
            ZStack {
                switch stage {
                case .coming:
                    Ring(size: 13).transition(.opacity)
                case .here:
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Palette.ground)
                        .frame(width: 18, height: 18)
                        .background(Palette.ink, in: Circle())
                        .transition(.pop)
                case .refused:
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .transition(.pop)
                }
            }
            // The switch's own room, so the words beside it stay as they are.
            .frame(width: 32, height: 18)
        }
    }

    /// A row said as one line to VoiceOver, once it has nothing to press.
    private struct Heard: ViewModifier {
        let line: String?

        func body(content: Content) -> some View {
            if let line {
                content.accessibilityElement(children: .ignore).accessibilityLabel(line)
            } else {
                content
            }
        }
    }

    /// The page's one button: wide, and the same place on every page.
    private struct Big: View {
        let title: String
        var busy = false
        let act: () -> Void
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        init(_ title: String, busy: Bool = false, act: @escaping () -> Void) {
            self.title = title
            self.busy = busy
            self.act = act
        }

        var body: some View {
            Button(action: act) {
                HStack(spacing: 9) {
                    if busy { Ring(size: 11) }
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(Palette.ground)
                .padding(.horizontal, 28)
                .frame(minWidth: 240)
                .frame(height: 42)
                .background(Palette.ink.opacity(enabled || busy ? (hovering ? 0.86 : 1) : 0.35), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(Motion.quick, value: hovering)
        }
    }

    /// Words to press, with no ground of their own: the way on without, the
    /// way back, a file instead.
    private struct Quiet: View {
        let title: String
        var glyph: String?
        let act: () -> Void
        @State private var hovering = false

        init(_ title: String, glyph: String? = nil, act: @escaping () -> Void) {
            self.title = title
            self.glyph = glyph
            self.act = act
        }

        var body: some View {
            Button(action: act) {
                HStack(spacing: 5) {
                    if let glyph {
                        Image(systemName: glyph).font(.system(size: 10.5, weight: .semibold))
                    }
                    Text(title).font(.system(size: 13.5))
                }
                .foregroundStyle(hovering ? Palette.ink : Palette.muted)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(Motion.quick, value: hovering)
        }
    }

    /// A box of rows, as Settings groups its own.
    private struct Box<Content: View>: View {
        var spacing: CGFloat = 13
        @ViewBuilder let content: () -> Content

        var body: some View {
            VStack(alignment: .leading, spacing: spacing) { content() }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
    }

    /// A row's two lines: what it is, and what it means for you.
    private struct Said: View {
        let title: String
        let detail: String
        /// How many came, at the end of the title's own line: beside the two
        /// it would take width from the detail, which then broke anew.
        var count: Int?
        init(_ title: String, _ detail: String, count: Int? = nil) { self.title = title; self.detail = detail; self.count = count }

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.ink)
                    if let count {
                        Spacer(minLength: 0)
                        Text(count.formatted())
                            .font(.system(size: 14).monospacedDigit())
                            .foregroundStyle(Palette.ink)
                            .contentTransition(.numericText(value: Double(count)))
                            .transition(.opacity)
                    }
                }
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.muted)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private struct Choice: View {
        let title: String
        let detail: String
        @Binding var on: Bool

        init(_ title: String, _ detail: String, on: Binding<Bool>) {
            self.title = title
            self.detail = detail
            _on = on
        }

        var body: some View {
            HStack(spacing: 14) {
                Said(title, detail)
                Switch(on: $on)
                    .accessibilityLabel(title)
            }
        }
    }

    /// The ground of something chosen among others, and of the others: the
    /// chosen one lifted off the page as the tab you're on is, ringed and
    /// ticked so it is the one in the dark as well.
    private struct Pick: ViewModifier {
        let chosen: Bool
        let hovering: Bool
        /// Already brought from: ticked still, and no longer to press.
        var done = false
        var radius: CGFloat = 14
        /// Where the tick stands: the top corner, unless something is drawn
        /// right up to it.
        var tick: Alignment = .topTrailing

        func body(content: Content) -> some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            content
                .background {
                    if chosen {
                        Color.clear.elevated(.lift, in: shape)
                    } else {
                        shape.fill(hovering ? Palette.fillHover : Palette.fill)
                    }
                }
                .overlay { if chosen { shape.strokeBorder(Palette.ink, lineWidth: 1.5) } }
                .overlay(alignment: tick) {
                    if chosen || done {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Palette.ground)
                            .frame(width: 17, height: 17)
                            .background(done ? Palette.muted : Palette.ink, in: Circle())
                            .padding(7)
                            .transition(.pop)
                    }
                }
                .contentShape(shape)
        }
    }

    /// One browser to come from, under its own icon.
    private struct Source: View {
        let name: String
        let icon: ImportSource.Icon
        let chosen: Bool
        var done = false
        let pick: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: pick) {
                VStack(spacing: 9) {
                    BrowserIcon(icon: icon, size: 44)
                    Text(name)
                        .font(.system(size: 13, weight: chosen ? .medium : .regular))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                }
                .opacity(done ? 0.55 : 1)
                .frame(width: 104, height: 100)
                .modifier(Pick(chosen: chosen, hovering: hovering && !done, done: done))
            }
            .buttonStyle(.plain)
            .disabled(done)
            .onHover { hovering = $0 }
            .animation(Motion.quick, value: hovering)
            .animation(Motion.settle, value: chosen)
            .animation(Motion.settle, value: done)
            .accessibilityLabel(done ? "\(name), brought over" : name)
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }

    /// One of the two ways, as a small drawing of the window.
    private struct Way: View {
        let title: String
        let sidebar: Bool
        let glyph: Glyph
        let chosen: Bool
        let pick: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: pick) {
                VStack(spacing: 10) {
                    Group {
                        if sidebar {
                            HStack(spacing: 0) {
                                VStack(alignment: .leading, spacing: 3) {
                                    lights.padding(.bottom, 5)
                                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Palette.fill)
                                        .frame(height: 15)
                                        .padding(.bottom, 5)
                                    ForEach(0..<4, id: \.self) { tab($0) }
                                }
                                .padding(8)
                                .frame(width: 96)
                                .frame(maxHeight: .infinity, alignment: .top)
                                sheet.padding([.vertical, .trailing], 6)
                            }
                        } else {
                            VStack(spacing: 0) {
                                HStack(spacing: 3) {
                                    lights.padding(.trailing, 5)
                                    ForEach(0..<4, id: \.self) { tab($0) }
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 32)
                                sheet.padding([.horizontal, .bottom], 6)
                            }
                        }
                    }
                    .frame(height: 178)
                    .background(Palette.frame)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
                    Text(title)
                        .font(.system(size: 13.5, weight: chosen ? .medium : .regular))
                        .foregroundStyle(Palette.ink)
                }
                .padding(10)
                .modifier(Pick(chosen: chosen, hovering: hovering, tick: .bottomTrailing))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(Motion.quick, value: hovering)
            .animation(Motion.settle, value: chosen)
            .accessibilityLabel(title)
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }

        private var lights: some View {
            HStack(spacing: 3.5) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(Palette.faint).frame(width: 6, height: 6) }
            }
        }

        /// A tab, the first one lifted off the rest as the tab you're on is.
        private func tab(_ i: Int) -> some View {
            HStack(spacing: 5) {
                Wear(glyph: glyph, tab: i)
                Capsule().fill(i == 0 ? Palette.faint : Palette.fillHover).frame(height: 4)
            }
            .padding(.horizontal, 5)
            .frame(height: 20)
            .background {
                if i == 0 {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Palette.raised)
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.5))
                }
            }
        }

        /// The page on its card, as Lun lays it in the window: a heading, a
        /// picture and some lines.
        private var sheet: some View {
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(Palette.faint).frame(width: 62, height: 6)
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Palette.fill)
                    .frame(maxHeight: .infinity)
                    .padding(.vertical, 3)
                Capsule().fill(Palette.fillHover).frame(height: 4)
                Capsule().fill(Palette.fillHover).frame(height: 4).padding(.trailing, 34)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.ground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.5))
        }
    }

    /// What a tab wears in the two small pictures, as Tabs wear has it: a
    /// letter in a faint square, as Mark draws one, or a patch of colour
    /// where a site's own icon would be. Seen before it is chosen: letters
    /// were taken for icons that hadn't loaded (#1271).
    private struct Wear: View {
        let glyph: Glyph
        let tab: Int

        private static let letters = ["G", "M", "Y", "W"]
        private static let tints: [NSColor] = [.systemRed, .systemBlue, .systemGreen, .systemOrange]

        var body: some View {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(glyph == .icons ? Color(nsColor: Wear.tints[tab]).opacity(0.7) : Palette.ink.opacity(0.06))
                .frame(width: 10, height: 10)
                .overlay {
                    if glyph == .letters {
                        Text(Wear.letters[tab])
                            .font(.system(size: 6.5, weight: .medium))
                            .foregroundStyle(Palette.muted)
                    }
                }
                .animation(Motion.quick, value: glyph)
        }
    }

    private struct Key: View {
        let keys: String
        let what: String
        init(_ keys: String, _ what: String) { self.keys = keys; self.what = what }
        var body: some View {
            HStack(spacing: 12) {
                Text(keys)
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundStyle(Palette.ink)
                    .frame(minWidth: 34)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Palette.fillHover, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(what)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// What bringing things over has come to so far, kind by kind, for the
/// welcome's rows: each is under way until every browser picked has been read
/// for it, and what they gave is added up as it lands.
struct Haul: Equatable {
    enum Kind: CaseIterable { case spaces, passwords, bookmarks, history }

    enum Stage { case coming, here, refused }

    struct Line: Equatable {
        /// The browsers still to be read for it.
        var left: Int
        var count = 0
        /// One of them wouldn't give it, or gave it only in part.
        var refused = false

        /// Refused only where nothing came at all: something from one
        /// browser is something here, and the other is said under the rows.
        var stage: Stage { left > 0 ? .coming : refused && count == 0 ? .refused : .here }
    }

    /// Only the kinds asked for: one switched off, or that no browser picked
    /// can give, has no line.
    private(set) var lines: [Kind: Line] = [:]
    private(set) var troubles: [String] = []
    /// Passwords that came without being readable.
    var undecrypted = 0
    /// What came of their spaces, which one number can't say.
    private(set) var took = SidebarTook()

    /// How many browsers each kind is to come from.
    init(spaces: Int = 0, passwords: Int, bookmarks: Int, history: Int) {
        for (kind, left) in [(Kind.spaces, spaces), (.passwords, passwords), (.bookmarks, bookmarks), (.history, history)] where left > 0 {
            lines[kind] = Line(left: left)
        }
    }

    /// One browser read for one kind: what it gave, and what went wrong.
    mutating func landed(_ kind: Kind, _ count: Int = 0, trouble: String? = nil) {
        lines[kind]?.left -= 1
        lines[kind]?.count += count
        if let trouble {
            lines[kind]?.refused = true
            troubles.append(trouble)
        }
    }

    /// One browser's spaces, with their pins and open tabs, brought in.
    mutating func landed(_ took: SidebarTook, trouble: String? = nil) {
        self.took = self.took + took
        landed(.spaces, took.total, trouble: trouble)
    }

    /// Something left behind that isn't a kind of its own.
    mutating func note(_ trouble: String) { troubles.append(trouble) }

    /// One kind in words, for VoiceOver: nil for one not asked for.
    func said(_ kind: Kind) -> String? {
        guard let line = lines[kind] else { return nil }
        switch line.stage {
        case .coming: return "bringing"
        case .refused: return "not brought over"
        case .here:
            let one = switch kind {
            case .spaces: ""
            case .passwords: "password"
            case .bookmarks: "bookmark"
            case .history: "place"
            }
            return kind == .spaces ? took.said : "\(line.count.formatted()) \(line.count == 1 ? one : one + "s")"
        }
    }

    /// All of it in a line, for VoiceOver as it ends.
    var said: String {
        let came = Kind.allCases.compactMap { lines[$0]?.stage == .here ? said($0) : nil }
        return ([came.joined(separator: " · ")] + troubles).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
