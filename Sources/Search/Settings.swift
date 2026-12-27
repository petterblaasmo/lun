import LunIcon
import SwiftUI

/// Everything there is to set. Sections down the left, under a field that
/// finds any setting by its words (⌘F); one section at a time on the right,
/// in titled groups, each a card of rows. A row says what it is and, on a line
/// of plain words, what it does, the rest behind its (i). Every row of a
/// card stands at the same level, hairlines from edge to edge; a row that
/// only counts while another is on is only there while it counts. Every
/// row comes from SettingsIndex, so what the find field finds is exactly
/// what the sections hold.
struct SettingsPanel: View {
    @ObservedObject var browser: Browser
    @ObservedObject var prefs: Preferences
    /// The section the tab's address names (search://settings/privacy),
    /// when Settings is a tab: asked for again, it moves there.
    var asked: String? = nil
    /// Words already in Find a setting when it opens (previews).
    var found: String? = nil
    /// The Settings tab this is drawn in: what Find a setting holds is kept
    /// for it, as only the tab on screen is drawn and going to another tab
    /// took the panel, and the words, away (#1655).
    var tabID: UUID? = nil
    @Environment(\.asTab) private var asTab

    @ObservedObject private var updater = Updater.shared
    @ObservedObject private var shield = Shield.shared
    @ObservedObject private var sync = Sync.shared
    @ObservedObject private var icloud = ICloudSync.shared
    /// The keys rows name, as Settings › Shortcuts has them now.
    @ObservedObject private var shortcuts = ShortcutStore.shared
    @State private var isDefault = Links.isDefault
    /// Whether Search opens email links, and which app does now.
    @State private var mailDefault = Mail.isDefault
    @State private var mailHandler = Mail.handlerName
    /// Whether macOS lets Lun use its passkeys, kept here so the row that
    /// asks goes away once it has been answered: macOS says nothing when it
    /// changes.
    @State private var passkeyAccess = Passkeys.access
    /// A site shortcut being written, kept out of Preferences until it's saved.
    @State private var draft: Keyword?
    @State private var page: Page = Page.named(Store.settings.string(forKey: "settings.page") ?? "") ?? .general
    /// The chosen section's white: one, slid from row to row as the tab
    /// column slides its live tab's (Side.swift). Made again under each row
    /// picked, it was there at once while the old one slid down to meet it,
    /// so two showed for the length of the glide.
    @State private var whiteAt: Page?
    /// What is typed in Find a setting.
    @State private var query = ""
    @FocusState private var finding: Bool
    /// A row gone to from a result, lit for a moment.
    @State private var lit: String?
    /// Each time a row is gone to: its page's scroll view is made again,
    /// so it scrolls there.
    @State private var jumps = 0
    /// What Set Up Like Arc changed, for Undo.
    @ObservedObject private var likeArc = LikeArc.shared
    /// Privacy › Show Sites…: the list of what each site was answered, let
    /// down under its row. Shut again each time Settings opens.
    @State private var showsSites = false
    /// Appearance › App icon: the picker, let down under its row when
    /// asked for. Shut again each time Settings opens.
    @State private var showsIcons = false

    /// Eight entries in the rail, where there were eleven: Themes is part
    /// of Appearance, Spaces & Pins of Tabs, Passwords of Privacy, and the
    /// mouse's rows went to Browsing, which leaves Keyboard & Mouse as the
    /// list of shortcuts it mostly was. The raw values are the ones kept
    /// in addresses and in the settings file, so they stay as they were.
    enum Page: String, CaseIterable, Identifiable {
        case general, appearance, tabs, browsing, privacy, extensions, keyboard, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return "General"
            case .appearance: return "Appearance"
            case .tabs: return "Tabs & Spaces"
            case .browsing: return "Browsing"
            case .privacy: return "Privacy & Passwords"
            case .extensions: return "Extensions"
            case .keyboard: return "Shortcuts"
            case .about: return "About"
            }
        }
        var icon: String {
            switch self {
            case .general: return "gearshape"
            case .appearance: return "paintbrush"
            case .tabs: return "square.on.square"
            case .browsing: return "globe"
            case .privacy: return "hand.raised"
            case .extensions: return "puzzlepiece.extension"
            case .keyboard: return "keyboard"
            case .about: return "info.circle"
            }
        }
        /// A section by its name in an address or in the settings file,
        /// the old names included: each opens the page its rows are on now.
        static func named(_ name: String) -> Page? {
            switch name.lowercased() {
            case "downloads": return .general
            case "themes": return .appearance
            case "spaces", "pins", "profiles": return .tabs
            case "passwords": return .privacy
            case "shortcuts": return .keyboard
            case "mouse": return .browsing
            default: return Page(rawValue: name.lowercased())
            }
        }
        /// What the pages folded into this one were called, for whoever
        /// still types them (AddressCommands).
        var former: [String] {
            switch self {
            case .appearance: return ["Themes"]
            case .tabs: return ["Tabs", "Spaces & Pins"]
            case .privacy: return ["Privacy", "Passwords"]
            case .keyboard: return ["Keyboard & Mouse"]
            default: return []
            }
        }
        /// The rail's three blocks: the browser, your data and tools, About.
        static var blocks: [[Page]] {
            [[.general, .appearance, .tabs, .browsing],
             [.privacy, .extensions, .keyboard],
             [.about]]
        }
    }

    private static let rail: CGFloat = 196
    private static let between: CGFloat = 32
    /// The section's widest in a tab of its own: room for a row's words
    /// beside its control on a large window (#1681). A narrower window
    /// takes it in, past a margin.
    private static let column: CGFloat = 680
    private static let width: CGFloat = 720
    private static let height: CGFloat = 540
    /// A row's icon: the column it stands in at the row's leading edge,
    /// and the air between it and the words. The same in every row, so the
    /// icons stand in one line down a card.
    static let iconColumn: CGFloat = 18
    static let iconGap: CGFloat = 10
    /// Where a row's words start, past its icon. What goes under a row's
    /// words (lists, fields, a wide control) starts there too.
    static let textInset: CGFloat = 16 + iconColumn + iconGap
    /// The row on top of Appearance, in a card of its own: the space's
    /// colour, its field drawn in the card (see `after`).
    static let spaceColour = "space.colour"
    /// What Find a setting's results are kept under in settingsScrolls.
    static let foundKey = "found"

    var body: some View {
        let _ = Bench.count("settings")
        Group {
            if asTab { tabbed } else { card }
        }
        .onChange(of: browser.settingsFind) { _, _ in finding = true }
        // A row asked for from elsewhere (Browser.showSetting).
        .onChange(of: browser.settingsRow) { _, row in take(row) }
        // Find a setting takes the keys as Settings opens, as System
        // Settings' search does: type a setting's name at once (#1611).
        // A turn later, once the tab has taken the window's keys.
        .onAppear {
            if let found { query = found } else if let tabID, let kept = browser.settingsQueries[tabID] { query = kept }
            DispatchQueue.main.async { finding = true }
            take(browser.settingsRow)
        }
        .onChange(of: query) { _, words in
            guard let tabID else { return }
            let kept: String? = words.isEmpty ? nil : words
            // New words find other rows: their list opens at its top. The
            // words put back as the tab comes back keep their place.
            if browser.settingsQueries[tabID] != kept { browser.settingsScrolls[tabID]?[SettingsPanel.foundKey] = nil }
            browser.settingsQueries[tabID] = kept
        }
    }

    /// In a tab of its own (see InternalPages.swift): the sections down the
    /// left, the window's whole height, and the section down the middle of
    /// the rest.
    private var tabbed: some View {
        // The two together in the middle of the window, as far as it is wide
        // enough; the scrolling reaches its far edge all the same.
        GeometryReader { geometry in
            let both = SettingsPanel.rail + SettingsPanel.between + SettingsPanel.column
            HStack(spacing: 0) {
                pages
                    .padding(.leading, max(16, (geometry.size.width - both) / 2))
                content
                    .padding(.top, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { follow(asked) }
        .onChange(of: asked) { _, asked in follow(asked) }
        .onChange(of: page) { _, page in
            Store.settings.set(page.rawValue, forKey: "settings.page")
            browser.settingsMoved(to: page)
        }
    }

    private func follow(_ asked: String?) {
        guard let asked, let wanted = Page.named(asked), wanted != page else { return }
        page = wanted
    }

    private var card: some View {
        HStack(spacing: 0) {
            pages
            Rectangle().fill(Palette.hairline).frame(width: 1)
            content
        }
        .frame(width: SettingsPanel.width, height: SettingsPanel.height)
        .clipShape(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .elevated(.overlay, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous), fill: Palette.ground)
        .onChange(of: page) { _, page in Store.settings.set(page.rawValue, forKey: "settings.page") }
    }

    // MARK: - the rail

    private var hits: [SettingsItem] { SettingsIndex.find(query) }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var pages: some View {
        let counts = Dictionary(grouping: hits, by: \.page).mapValues(\.count)
        return VStack(alignment: .leading, spacing: 2) {
            FindField(text: $query, focus: $finding)
                .padding(.bottom, 10)
            ForEach(Page.blocks.flatMap { $0 }) { item in
                PageRow(page: item, on: !searching && (whiteAt ?? page) == item,
                        count: searching ? counts[item] ?? 0 : nil) {
                    // A section picked opens at its top, as before.
                    if let tabID { browser.settingsScrolls[tabID]?[item.rawValue] = nil }
                    query = ""
                    page = item
                }
                .anchorPreference(key: RowSpots.self, value: .bounds) { [item: $0] }
            }
            Spacer(minLength: 0)
        }
        .backgroundPreferenceValue(RowSpots.self) { spots in
            GeometryReader { geo in
                if let spot = spots[whiteAt ?? page] {
                    let frame = geo[spot]
                    ChosenWhite(look: browser.wash)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                        // Searching, the counts say where to look: no white.
                        .opacity(searching ? 0 : 1)
                        .animation(Motion.quick, value: searching)
                }
            }
        }
        .onAppear { whiteAt = page }
        // The white sets off, and on the same glide the words it leaves dim
        // as the ones it goes to light.
        .onChange(of: page) { _, page in withAnimation(slide) { whiteAt = page } }
        .padding(.top, asTab ? 32 : 16)
        .padding(.leading, asTab ? 0 : 16)
        .frame(width: SettingsPanel.rail + (asTab ? 0 : 16), alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// The white's move down the rail: the tab column's glide, as every
    /// selection that moves. None with Reduce Motion, and a plain ease in
    /// Low Power Mode.
    private var slide: Animation? {
        Motion.glide
    }

    /// Where each section's row is, for the white to go to.
    private struct RowSpots: PreferenceKey {
        static let defaultValue: [Page: Anchor<CGRect>] = [:]
        static func reduce(value: inout [Page: Anchor<CGRect>], nextValue: () -> [Page: Anchor<CGRect>]) {
            value.merge(nextValue()) { $1 }
        }
    }

    /// The column's ground under the space's colour, and the live tab's
    /// wash over it: with no colour, the grey it always was. The space
    /// wears it here, as the column's live tab does, and nowhere else in
    /// Settings.
    private struct ChosenWhite: View {
        let look: SpaceLook?
        @Environment(\.greys) private var greys

        var body: some View {
            ZStack {
                SpaceWash(look: look)
                greys.wash
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    /// Find a setting: the wash, the glass, ⌘F beside it until something
    /// is typed. Escape empties it, and then lets go.
    ///
    /// What is typed is the field's own, so a key redraws the field alone;
    /// the results follow once the keys pause (`settle`), or at once when
    /// it is emptied. Every key redrew the whole of Settings, up to every
    /// row with its control, and the field lagged (idea 1333).
    private struct FindField: View {
        @Binding var text: String
        var focus: FocusState<Bool>.Binding
        @State private var typed = ""
        @State private var pending: Task<Void, Never>?

        /// How long the keys pause before the results follow them.
        static let settle: Duration = .milliseconds(120)

        var body: some View {
            field
                .onAppear { typed = text }
                // Gone before the keys paused (another tab gone to): what
                // was typed is still what Settings keeps (#1655).
                .onDisappear { if typed != text { pending?.cancel(); text = typed } }
                // Emptied or filled from outside (a section picked, a kept query).
                .onChange(of: text) { _, words in
                    guard words != typed else { return }
                    pending?.cancel()
                    typed = words
                }
                .onChange(of: typed) { _, words in
                    pending?.cancel()
                    guard words != text else { return }
                    if words.trimmingCharacters(in: .whitespaces).isEmpty { text = words; return }
                    pending = Task { @MainActor in
                        try? await Task.sleep(for: Self.settle)
                        guard !Task.isCancelled else { return }
                        text = words
                    }
                }
        }

        private var field: some View {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                ZStack(alignment: .leading) {
                    if typed.isEmpty {
                        Text("Search").foregroundStyle(Palette.muted)
                    }
                    TextField("", text: $typed)
                        .textFieldStyle(.plain)
                        .foregroundStyle(Palette.ink)
                        .focused(focus)
                        // Escape empties it; empty, it lets go of the keys,
                        // for Tab and the arrows to move around Settings.
                        .onExitCommand { if typed.isEmpty { focus.wrappedValue = false } else { typed = "" } }
                        .accessibilityLabel("Find a setting")
                }
                .font(.system(size: 13))
                if !typed.isEmpty {
                    IconButton("xmark.circle.fill", label: "Clear", glyph: 11, weight: .regular, size: 16, wash: nil) { typed = "" }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .help("Find a setting   ⌘F")
        }
    }

    private struct PageRow: View {
        let page: Page
        let on: Bool
        /// While searching: how many rows of this section match.
        let count: Int?
        let act: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: act) {
                HStack(spacing: 8) {
                    Image(systemName: page.icon)
                        .font(.system(size: 13))
                        .frame(width: 16)
                    Text(page.title)
                        .font(.system(size: 13, weight: on ? .semibold : .regular))
                    Spacer(minLength: 0)
                    if let count, count > 0 {
                        Text("\(count)")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(Palette.ink)
                            .padding(.horizontal, 6)
                            .frame(height: 17)
                            .background(Palette.fill, in: Capsule())
                    }
                }
                .foregroundStyle(on ? Palette.ink : (hovering ? Palette.ink : Palette.muted))
                .opacity(count == 0 ? 0.4 : 1)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background {
                    // The white is the rail's, laid under the rows (pages).
                    // No grey where it is or is going: drawn over it, the
                    // grey covered it as it came.
                    if hovering && !on {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Palette.hover)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(Motion.quick, value: hovering)
        }
    }

    // MARK: - the page

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                // Bold and tight, as lunbrowser.com's headlines, with no
                // full stop: a page's name, not a sentence.
                Text(searching ? "Settings matching “\(query.trimmingCharacters(in: .whitespaces))”" : page.title)
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer()
                if !asTab {
                    Door(icon: "xmark", help: "Done   esc") { browser.tuning = false }
                }
            }
            .padding(.bottom, 24)
            // The mark says it there.
            .opacity(page == .about && !searching ? 0 : 1)
            .accessibilityHidden(page == .about && !searching)
            .padding(.horizontal, 16)
            .padding(.leading, SettingsPanel.between)
            .padding(.trailing, 16)
            .frame(maxWidth: asTab ? SettingsPanel.column + SettingsPanel.between + 16 : .infinity)
            .frame(maxWidth: .infinity, alignment: .leading)

            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if searching { results } else { section(page) }
                    }
                    .padding(.bottom, 24)
                    // Keep the rows narrow, not the scroll view: the empty
                    // space beside them must receive scrolling too.
                    .padding(.leading, SettingsPanel.between)
                    .padding(.trailing, 16)
                    .frame(maxWidth: asTab ? SettingsPanel.column + SettingsPanel.between + 16 : .infinity)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear { if let lit { reader.scrollTo(lit, anchor: .center) } }
                .modifier(KeepsScroll(browser: browser, tabID: tabID,
                                      key: searching ? SettingsPanel.foundKey : page.rawValue, resumes: lit == nil))
            }
            // A page of its own opens at its top. One scroll view kept for
            // them all opened Tabs as far down as General had been read.
            .id(searching ? "found" : "\(page.rawValue)-\(jumps)")
            // One page fades into the next: they changed in a frame, the
            // only screen that moved nowhere between its parts.
            .transition(.opacity)
        }
        .animation(Motion.dissolve, value: page)
        .animation(Motion.dissolve, value: searching)
        .environment(\.cardRadius, Radius.float)
        .padding(.top, 18)
        .padding(.bottom, 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func section(_ page: Page) -> some View {
        switch page {
        case .about:
            aboutHeader
            groups(of: page)
        case .keyboard:
            ShortcutsPage(browser: browser, store: .shared, prefs: prefs)
        case .extensions:
            ExtensionsPage(browser: browser)
        default:
            groups(of: page)
        }
    }

    /// A page's rows: its choices and actions, group by group, every one of
    /// them. Nothing is behind a line that opens the rest: what Lun decides
    /// has no row (RetiredSettings). Developer's are a card of their own at
    /// the bottom of About.
    @ViewBuilder
    private func groups(of page: SettingsPanel.Page) -> some View {
        // A group whose every row is left out (SettingsIndex.offered) has
        // no heading either.
        let every = SettingsIndex.groups(of: page).filter { !SettingsIndex.items(in: $0.id).isEmpty }
        let groups = every.filter { $0.id != SettingsIndex.developer }
        // The space's colour, first on its page in a card with no heading.
        let first = groups.flatMap { SettingsIndex.items(in: $0.id).filter { $0.id == SettingsPanel.spaceColour } }.filter(shown)
        if !first.isEmpty {
            Card { rows(first, searched: false) }
        }
        blocks(groups)
        trailing(page)
        let developer = SettingsIndex.items(in: SettingsIndex.developer).filter(shown)
        if let group = every.first(where: { $0.id == SettingsIndex.developer }), !developer.isEmpty {
            GroupBlock(title: group.title, icon: group.icon) {
                Card { rows(developer, searched: false) }
            }
        }
    }

    /// What a page has after its rows: the proxy,
    /// which is a form of its own and not a row of the index.
    @ViewBuilder
    private func trailing(_ page: Page) -> some View {
        if page == .privacy {
            GroupBlock(title: "Proxy", icon: "network") {
                ProxySettings()
            }
        }
    }

    /// The groups, each with its rows; one left with none has no heading
    /// either.
    private func blocks(_ groups: [SettingsGroup]) -> some View {
        ForEach(groups) { group in
            let items = SettingsIndex.items(in: group.id).filter(shown).filter(listed)
            if !items.isEmpty {
                GroupBlock(title: group.untitled ? "" : group.title, icon: group.icon) {
                    Card { rows(items, searched: false) }
                }
            }
        }
    }

    /// Every site's answer about the camera, the microphone, where you are
    /// and notifications, forgotten at once: asked first, since it can't be
    /// undone and one press did it. A site's own answers are reset one by
    /// one in the list Show Sites… lets down, where this is Forget All….
    private func forgetChoices() {
        ask(.choices) { browser.forgetCaptureChoices() }
    }

    /// Let coding agents use Lun, switched: turned off, what goes with it is
    /// asked about first, each by name (AgentsOff). At once in a test run.
    private func turnAgents(_ on: Bool) {
        guard !on, !Store.testing,
              let detail = AgentsOff.detail(remembered: AgentTrust.shared.remembered.map(\.client),
                                            profiles: AgentProfiles.shared.profiles.map(\.name),
                                            connected: AgentControl.shared.sessions.filter { !$0.peek }.count)
        else { prefs.agents = on; return }
        if Question(AgentsOff.question, detail: detail, confirm: "Turn Off", destructive: true).run() { prefs.agents = false }
    }

    /// What the row's pill says: the board's "Show Sites…" until the list
    /// is down, then what puts it away.
    static func sitesPill(shown: Bool) -> String { shown ? "Hide Sites" : "Show Sites…" }
    static func iconsPill(shown: Bool) -> String { shown ? "Done" : "Choose…" }

    /// Asks before something that can't be undone, and does it on a yes.
    /// At once in a test run, which has nobody to answer.
    private func ask(_ wiping: Wiping, then act: () -> Void) {
        guard !Store.testing else { return act() }
        if Question(wiping.question, detail: wiping.detail, confirm: wiping.yes, destructive: true).run() { act() }
    }

    /// What Settings › Privacy takes away for good, and how it asks first:
    /// each row's pill ends in "…" and one press no longer does it.
    enum Wiping: CaseIterable {
        case choices, history, cookies, cache

        var question: String {
            switch self {
            case .choices: return "Forget every site's answers?"
            // How far back is asked under it (HistoryClearing).
            case .history: return "Clear your history?"
            case .cookies: return "Sign out of every site?"
            case .cache: return "Clear the cache?"
            }
        }

        var detail: String {
            switch self {
            case .choices: return "Each site will ask again before it uses the camera, the microphone or your location, or sends notifications."
            case .history: return "The addresses you went to in that time, in every space, and the tabs Lun put away and the spaces you deleted then. Cookies and sign-ins stay. This can't be undone."
            case .cookies: return "Cookies and everything sites keep on this Mac are removed. Your saved passwords stay."
            case .cache: return "Only what was fetched to draw pages. You stay signed in, and pages take a little longer the first time."
            }
        }

        /// The button that does it, named for what it does.
        var yes: String {
            switch self {
            case .choices: return "Forget"
            case .history, .cache: return "Clear"
            case .cookies: return "Sign Out"
            }
        }
    }

    /// In its section, a dependent row is there only while it counts.
    private func shown(_ item: SettingsItem) -> Bool { SettingsIndex.applies(item, browser.layout) }

    /// In its group's card, every row but the space's colour, which has a
    /// card of its own on top of the page.
    private func listed(_ item: SettingsItem) -> Bool { item.id != SettingsPanel.spaceColour }

    private func rows(_ items: [SettingsItem], searched: Bool) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            if index > 0 { Rule() }
            row(item)
            after(item, searched: searched)
        }
    }

    private func row(_ item: SettingsItem) -> some View {
        let counts = SettingsIndex.applies(item, browser.layout)
        // The switch that swaps ⌘1–⌘9 and ⌃1–⌃9 names both as they were.
        let relabel: (String) -> String = item.id == "spaces.commandNumbers" ? { $0 } : shortcuts.relabel
        return SettingRow(
            icon: item.icon,
            title: relabel(title(of: item)),
            detail: relabel(counts ? detail(of: item) : SettingsIndex.needs(item)),
            more: counts ? item.more.map(relabel) : nil,
            wide: item.kind == .wide,
            lit: lit == item.id
        ) {
            control(item)
        }
        .disabled(!counts)
        .opacity(counts ? 1 : 0.5)
        .id(item.id)
    }

    // MARK: - found

    @ViewBuilder
    private var results: some View {
        let all = hits
        if all.isEmpty {
            Card { Nothing("No setting called that. Try other words, like dark, tabs or video") }
        }
        // What is always there and has nothing to set comes apart, after
        // the settings: among them its row with no switch read as a setting
        // gone missing (idea 483).
        let found = all.filter { $0.kind != .note }
        let always = all.filter { $0.kind == .note }
        let byGroup = Dictionary(grouping: found, by: \.group)
        ForEach(SettingsIndex.groups.filter { byGroup[$0.id] != nil }) { group in
            VStack(alignment: .leading, spacing: 8) {
                // Where the rows under it live: a link, ink and underlined
                // under the pointer, where it read as a caption.
                TextLink("\(group.page.title) › \(group.title)", symbol: "arrow.right") {
                    go(to: group.page, row: byGroup[group.id]?.first)
                }
                .padding(.leading, 16)
                .help("Open \(group.page.title) at \(group.title)")
                Card { rows(byGroup[group.id] ?? [], searched: true) }
            }
        }
        if !always.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Always on, nothing to set")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .padding(.leading, 16)
                Card { rows(always, searched: true) }
            }
        }
    }

    /// A row's page, opened at that row, lit for a moment: from a found
    /// row's group, or a row asked for from elsewhere.
    private func go(to page: Page, row: SettingsItem?) {
        if let tabID { browser.settingsScrolls[tabID]?[page.rawValue] = nil }
        query = ""
        self.page = page
        lit = row?.findOnly == false ? row?.id : nil
        // Already on that page, its scroll view is made again to go there.
        jumps += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation(Motion.quick) { lit = nil } }
    }

    private func take(_ row: String?) {
        guard let row else { return }
        DispatchQueue.main.async { browser.settingsRow = nil }
        guard let item = SettingsIndex.item(row) else { return }
        go(to: item.page, row: item)
    }

    // MARK: - words that change

    private func title(of item: SettingsItem) -> String {
        switch item.id {
        case "updates.version": return versionTitle
        // ⌃ while it picks the tabs (Settings › Spaces & Pins).
        case "tabs.shortcuts" where prefs.usesSpaces && prefs.spacesOnCommand: return "Show tab numbers while ⌃ is held"
        default: return item.title
        }
    }

    private func detail(of item: SettingsItem) -> String {
        switch item.id {
        case "general.default":
            return isDefault ? "Lun is the default browser on this Mac" : item.detail
        case "mail.default":
            if mailDefault { return "Email links from other apps open here" }
            return mailHandler.map { "Email links from other apps go to \($0) now" } ?? item.detail
        case "downloads.folder":
            return prefs.asksWhereToSave ? "Lun asks where each file goes, starting where the last one went"
                : prefs.downloads.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        case "sync": return icloud.on && !sync.on ? "Off while Sync with iCloud is on" : sync.on ? sync.summary : item.detail
        case "icloud":
            // Which profile goes up, with more than one (idea 1330): only
            // Personal's tabs, pins and bookmarks reach the iPhone.
            let summary = icloud.summary(folderSyncOn: sync.on, otherwise: item.detail)
            let front = Browsers.front.flatMap { $0.isPopup ? nil : $0 }
            let line = icloud.on && icloud.available
                ? ICloudSync.profileLine(several: Profiles.shared.several,
                                         name: Profiles.shared.profile(Profile.personalID).name,
                                         elsewhere: front.map { $0.profileID != Profile.personalID } ?? false)
                : nil
            return line.map { summary + "\n" + $0 } ?? summary
        case "search.engine": return searchDetail
        case "search.shift": return shiftDetail
        case "search.suggest": return suggestDetail
        case "search.keywords": return keywordDetail
        case "passwords.save": return savingDetail ?? item.detail
        case "passkeys":
            return !prefs.passkeysPossible
                ? "Needs an Apple entitlement this build doesn't have"
                : Passkeys.access == .denied
                ? "macOS was told no: System Settings › Privacy & Security › Passkeys"
                : item.detail
        // The same entitlement as passkeys: Apple's helper runs for no
        // browser without it, so there is nothing here to connect.
        case "passwords.apple": return ApplePasswords.shared.entitled ? item.detail : ApplePasswords.needsEntitlement
        case "shield": return shield.trouble ?? item.detail
        case "updates.version": return versionDetail
        case "arc.import": return arcHere ? item.detail : "Arc isn't on this Mac. Bring Things Over can read an export"
        default: return item.detail
        }
    }

    private var newTabPlaceTitle: String {
        switch prefs.newTabPlace {
        case .next: return "After current"
        case .top: return browser.sidebar ? "Top" : "Leftmost"
        case .end: return browser.sidebar ? "Bottom" : "Rightmost"
        }
    }

    private var arcHere: Bool { FileManager.default.fileExists(atPath: Arc.file.path) }

    // MARK: - controls

    /// Each of these draws the rows it knows and nothing for any other,
    /// so a row keeps its control whichever page it is moved to.
    @ViewBuilder
    private func control(_ item: SettingsItem) -> some View {
        if item.id == "home.theme" {
            ThemesPage(prefs: prefs, layout: browser.layout)
        } else {
            generalControl(item.id)
            appearanceControl(item.id)
            tabsControl(item.id)
            browsingControl(item.id)
            spacesControl(item.id)
            keptControl(item.id)
            otherControl(item.id)
        }
    }

    @ViewBuilder
    private func generalControl(_ id: String) -> some View {
        switch id {
        case "general.default":
            if isDefault {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 24)
            } else {
                Pill("Make Default") {
                    Links.becomeDefault { worked in
                        isDefault = Links.isDefault
                        browser.announce(worked && isDefault ? "Links now open here" : "macOS didn't change it")
                    }
                }
            }
        case "mail.webmail":
            PopUp("Email links open in", shows: prefs.webmail.title, selection: $prefs.webmail) {
                ForEach(Webmail.allCases) { mail in
                    Text(mail.title).tag(mail)
                    if mail == .none { Divider() }
                }
            }
        case "mail.default":
            if mailDefault {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 24)
            } else {
                // Only ever from this click: macOS asks to confirm.
                Pill("Make Default") {
                    Mail.becomeDefault { worked in
                        mailDefault = Mail.isDefault
                        mailHandler = Mail.handlerName
                        browser.announce(worked && mailDefault ? "Email links now open here" : "macOS didn't change it")
                    }
                }
            }
        case "general.import":
            // Coming from another browser, now or any time later: the same
            // page as File › Bring Things Over… and the Welcome's.
            Pill("Bring Things Over…") { browser.lead(to: InternalPage(.importing)) }
        case "general.exportSpaces":
            Pill("Export Spaces…") { browser.exportSpaces() }
        case "general.settingsFile":
            HStack(spacing: 6) {
                Pill("Import…") { browser.importSettings() }
                Pill("Export…") { browser.exportSettings() }
            }
        case "sync":
            // On asks for the folder first; cancelled, it stays off.
            // Never with Sync with iCloud: the two would undo each other.
            Switch(on: Binding(get: { sync.on }, set: { $0 ? sync.choose() : sync.turnOff() }))
                .disabled(icloud.on && !sync.on)
                .opacity(icloud.on && !sync.on ? 0.4 : 1)
        case "handoff": Switch(on: $prefs.handoff)
        case "icloud":
            // Off limits in a build not signed for iCloud, and while the
            // folder sync is on.
            let locked = !icloud.on && (!icloud.available || sync.on)
            Switch(on: Binding(get: { icloud.on }, set: { $0 ? icloud.turnOn() : icloud.turnOff() }))
                .disabled(locked)
                .opacity(locked ? 0.4 : 1)
        case "icloud.erase":
            Pill("Delete…") {
                let question = Question("Delete Lun's data from iCloud?",
                                        detail: "Open tabs, pins, spaces, bookmarks and settings leave iCloud for every device. What is on each device stays. Sync with iCloud turns off here and on your other devices.",
                                        confirm: "Delete", destructive: true)
                if question.run() { icloud.erase() }
            }
        case "quit.confirm": Switch(on: $prefs.confirmsQuit)
        case "downloads.folder":
            // A folder, or Ask each time: one choice where there were a
            // folder and a switch.
            PopUp("Save downloads to", shows: prefs.asksWhereToSave ? "Ask each time" : prefs.downloads.lastPathComponent,
                  selection: Binding(get: { DownloadsSaving.of(prefs) }, set: { $0.apply(to: prefs, choosing: chooseFolder) })) {
                Text(prefs.downloads.lastPathComponent).tag(DownloadsSaving.folder)
                Text("Ask each time").tag(DownloadsSaving.ask)
                Divider()
                Text("Other Folder…").tag(DownloadsSaving.other)
            }
        case "downloads.ask": Switch(on: $prefs.asksWhereToSave)
        case "downloads.button": Switch(on: $prefs.alwaysShowsDownloads)
        case "downloads.screenshots": ScreenshotsSwitch(prefs: prefs)
        case "downloads.open":
            PopUp("Open Downloads", shows: prefs.downloadsOpening.title, selection: $prefs.downloadsOpening) {
                ForEach(DownloadsOpening.allCases) { Text($0.title).tag($0) }
            }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func appearanceControl(_ id: String) -> some View {
        switch id {
        case "look":
            Segmented(options: Look.allCases.map { ($0, $0 == .system ? "Auto" : $0.title) }, selection: $prefs.look)
        case "app.icon":
            HStack(spacing: 10) {
                AppIconPicture(icon: prefs.appIcon, points: 28, wash: AppIconKeeper.shared.wash, small: false)
                Pill(SettingsPanel.iconsPill(shown: showsIcons)) { withAnimation(Motion.settle) { showsIcons.toggle() } }
            }
        case "pages.dusk": Switch(on: $prefs.darkensPages)
        case "inspector.chrome": Switch(on: $prefs.inspectorChrome)
        case "inspector.dark": Switch(on: $prefs.inspectorDark)
        case "tabs.layout":
            // Left, Right or Top. Icons only stays for whoever has it, until
            // they choose another.
            // As this window has them; chosen, every window and the default
            // take it (#502).
            Segmented(options: TabsLayout.offered(keeping: browser.layout.tabsLayout).map { ($0, $0.title) },
                      selection: Binding(
                        get: { browser.layout.tabsLayout },
                        set: { layout in withAnimation(Motion.glide) { prefs.tabsLayout = layout } }
                      ))
        case "sidebar.hides": Switch(on: $prefs.sideHides)
        case "sidebar.slides": Switch(on: $prefs.slidesColumn)
        case "sidebar.foldIcons": Switch(on: $prefs.foldsToIcons)
        case "layout.cards":
            Switch(on: Binding(
                get: { prefs.cards },
                set: { on in withAnimation(Motion.glide) { prefs.cards = on } }
            ))
        case "layout.cardsFullScreen": Switch(on: $prefs.cardsInFullScreen)
        case "address.shown":
            // Hidden, in the column or above the page: one choice where there
            // were a switch for each.
            Segmented(options: AddressBar.choices(sidebar: browser.sidebar).map { ($0, $0.title) },
                      selection: Binding(
                        get: { browser.layout.addressBar },
                        set: { bar in
                            withAnimation(Motion.glide) {
                                prefs.addressBar = bar
                                // Above the page in this window's column too,
                                // whichever way the default has the tabs.
                                if bar == .above, browser.sidebar { prefs.addressPlace = .page }
                            }
                        }
                      ))
        case "scrollbars.fade": Switch(on: $prefs.scrollbarsFade)
        case "address.width": Segmented(options: AddressWidth.allCases.map { ($0, $0.title) }, selection: $prefs.addressWidth)
        case "address.place":
            Switch(on: Binding(
                get: { prefs.addressPlace == .page },
                set: { on in withAnimation(Motion.glide) { prefs.addressPlace = on ? .page : .side } }
            ))
        case "window.glass": Switch(on: $prefs.glass)
        case "window.glass.style": Segmented(options: GlassStyle.allCases.map { ($0, $0.title) }, selection: $prefs.glassStyle)
        case "window.glass.clear": Slide(value: $prefs.glassClear).frame(width: 160).accessibilityLabel("Transparency")
        case "window.glass.grain": Slide(value: $prefs.glassGrain).frame(width: 160).accessibilityLabel("Grain")
        case "toolbar.left": Switch(on: $prefs.navigationLeft)
        case "tabs.compact":
            Switch(on: Binding(
                get: { prefs.compactStrip },
                set: { on in withAnimation(Motion.glide) { prefs.compactStrip = on } }
            ))
        case "tabs.liquid": Switch(on: $prefs.liquidTabs)
        case "sidebar.roomy":
            Switch(on: Binding(
                get: { prefs.roomyTabs },
                set: { on in withAnimation(Motion.glide) { prefs.roomyTabs = on } }
            ))
        case "sidebar.player": Switch(on: $prefs.showsPlayer)
        case "sidebar.newTabRow": Switch(on: $prefs.showsNewTabRow)
        case "sidebar.foldButton": Switch(on: $prefs.foldButton)
        case "sidebar.narrowIcons":
            Switch(on: Binding(
                get: { prefs.narrowsToIcons },
                // Off, the column has its titles back, and on again it starts
                // with them rather than as a strip from long ago.
                set: { on in withAnimation(Motion.glide) { prefs.narrowsToIcons = on; if !on { prefs.narrowed = false } } }
            ))
        case "sidebar.doorsUp":
            Switch(on: Binding(
                get: { prefs.doorsUp },
                set: { on in withAnimation(Motion.glide) { prefs.doorsUp = on } }
            ))
        case "helm.shown":
            Ticks(items: [("Back", Binding(get: { !prefs.hidesBack }, set: { on in withAnimation(Motion.glide) { prefs.hidesBack = !on } })),
                          ("Forward", Binding(get: { !prefs.hidesForward }, set: { on in withAnimation(Motion.glide) { prefs.hidesForward = !on } })),
                          ("Reload", Binding(get: { !prefs.hidesReload }, set: { on in withAnimation(Motion.glide) { prefs.hidesReload = !on } }))])
        case "foot.shown":
            Ticks(items: [("Extensions", Binding(get: { !prefs.hidesExtensionsDoor }, set: { on in withAnimation(Motion.glide) { prefs.hidesExtensionsDoor = !on } })),
                          ("Bookmarks", Binding(get: { !prefs.hidesBookmarksDoor }, set: { on in withAnimation(Motion.glide) { prefs.hidesBookmarksDoor = !on } })),
                          ("Profile", Binding(get: { !prefs.hidesProfileDoor }, set: { on in withAnimation(Motion.glide) { prefs.hidesProfileDoor = !on } }))])
        case "glyph": Segmented(options: Glyph.allCases.map { ($0, $0.title) }, selection: $prefs.glyph)
        case "tabs.highContrast": Switch(on: $prefs.highContrastText)
        case "tabs.reading": Switch(on: $prefs.showsReading)
        case "tabs.pinCounts": Switch(on: $prefs.showsPinCounts)
        case "fold.loadingLine": Switch(on: $prefs.showsLoadingLine)
        case "tabs.give": Switch(on: $prefs.tabsGive)
        case "bookmarks.bar":
            // Off, above the page, or (with the tabs down a side) in the
            // sidebar: one choice where there were two switches.
            Segmented(options: BookmarksPlace.choices(sidebar: browser.sidebar).map { ($0, $0.title) },
                      selection: Binding(
                        get: { browser.layout.bookmarksPlace },
                        set: { place in withAnimation(Motion.glide) { prefs.bookmarksPlace = place } }
                      ))
        case "bookmarks.iconsOnly": Switch(on: $prefs.bookmarksIconsOnly)
        case "bookmarks.newTabOnly": Switch(on: $prefs.bookmarksNewTabOnly)
        case "bookmarks.side":
            Switch(on: Binding(
                get: { prefs.bookmarksInSidebar },
                set: { on in withAnimation(Motion.glide) { prefs.bookmarksInSidebar = on } }
            ))
        case "motion.light": Switch(on: $prefs.lightMotion)
        case "motion.instant": Switch(on: $prefs.instantMotion)
        case "motion.downloads": Switch(on: $prefs.animatesDownloads)
        case "note.split": Always()
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func tabsControl(_ id: String) -> some View {
        switch id {
        case "tabs.newPlace":
            PopUp("New tab position", shows: newTabPlaceTitle, selection: $prefs.newTabPlace) {
                Text("After current").tag(NewTabPlace.next)
                Text(browser.sidebar ? "Top" : "Leftmost").tag(NewTabPlace.top)
                Text(browser.sidebar ? "Bottom" : "Rightmost").tag(NewTabPlace.end)
            }
        case "tabs.newAfterLast": Switch(on: $prefs.newTabAfterLast)
        case "tabs.keepWindow": Switch(on: $prefs.keepWindowAfterLast)
        case "tabs.closeWindow": Switch(on: $prefs.closesWindowWithLast)
        case "tabs.closeGoesBack": Switch(on: $prefs.closeGoesBack)
        case "field.closesTab": Switch(on: $prefs.closesTabUnderField)
        case "home.grid": Switch(on: $prefs.homeGrid)
        case "home.tiles": Switch(on: $prefs.homeTiles)
        case "tabs.undoReopens": Switch(on: $prefs.undoReopensTab)
        case "tabs.switcherBehindFirst": Switch(on: $prefs.switcherBehindFirst)
        case "tabs.switcherLeavesOutPins": Switch(on: $prefs.switcherLeavesOutPins)
        case TabKeyPins.key:
            Segmented(options: [(TabKeyPins.all, "All"), (.squares, "Squares"), (.none, "None")], selection: $prefs.tabKeyPins)
        case "tabs.frontBeside": Switch(on: $prefs.frontLinksBeside)
        case "tabs.swipeBackCloses": Switch(on: $prefs.swipeBackCloses)
        case "tabs.mirror": Switch(on: $prefs.mirrorsTabs)
        case "tabs.lazy": Switch(on: $prefs.lazyTabs)
        case "tabs.popupWindows": Switch(on: $prefs.popupWindows)
        case "tabs.sleep":
            VStack(alignment: .leading, spacing: 7) {
                Segmented(options: SleepChoice.allCases.map { ($0, $0.title) }, selection: $prefs.sleepChoice, wide: true)
                    .frame(maxWidth: 340)
                Text(prefs.sleepChoice.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
            }
        case "tabs.sleep.dim": Switch(on: $prefs.dimsSleepingTabs)
        case "tabs.close.after":
            PopUp("Close tabs you leave alone", shows: prefs.tabLife.title, selection: $prefs.tabLife) {
                ForEach(TabLife.offered(keeping: prefs.tabLife)) { life in
                    Text(life.title).tag(life)
                }
            }
        case "tabs.shortcuts": Switch(on: $prefs.showsTabShortcuts)
        case "tabs.address":
            Switch(on: Binding(
                get: { prefs.showsAddress },
                set: { on in withAnimation(Motion.glide) { prefs.showsAddress = on } }
            ))
        case "tabs.clickAddressOnly": Switch(on: $prefs.tabClickAddressOnly)
        case "tabs.clickKeepsName": Switch(on: $prefs.tabClickKeepsName)
        case "tabs.clickRenames": Switch(on: $prefs.tabClickRenames)
        case "tabs.clearKeepsFront": Switch(on: $prefs.clearKeepsFront)
        case "note.groups", "note.awake": Always()
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func browsingControl(_ id: String) -> some View {
        switch id {
        case "search.engine":
            PopUp("Search with", shows: prefs.engine.title, selection: $prefs.engine) {
                ForEach(Engine.allCases) { engine in
                    Text(engine.title).tag(engine)
                }
            }
        case "search.shift":
            PopUp("Shift-Return searches with", shows: prefs.shiftEngine?.title ?? "Off", selection: $prefs.shiftEngine) {
                Text("Off").tag(Engine?.none)
                Divider()
                ForEach(Engine.allCases) { engine in
                    Text(engine.title).tag(Engine?.some(engine))
                }
            }
        case "search.suggest": Switch(on: $prefs.engineSuggests)
        case "field.top": Switch(on: $prefs.returnTakesTop)
        case "search.keywords":
            if draft == nil {
                Pill("Add") { draft = Keyword() }
            } else {
                HStack(spacing: 6) {
                    Pill("Cancel") { draft = nil }
                    Pill("Save", filled: true) { saveDraft() }
                        .disabled(draftProblem != nil)
                        .opacity(draftProblem == nil ? 1 : 0.4)
                }
            }
        case "links.little": Switch(on: $prefs.littleLinks)
        case "links.little.tabs": Switch(on: $prefs.linksFindTabs)
        case "reader.twins": Switch(on: $prefs.readsTwins)
        case "reader.follows": Switch(on: $prefs.readerFollowsLook)
        case "float.style": Segmented(options: FloatStyle.allCases.map { ($0, $0.title) }, selection: $prefs.floatStyle)
        case "float.own":
            Segmented(options: FloatOwn.allCases.map { ($0, $0.title) }, selection: $prefs.floatOwn, wide: true)
                .frame(maxWidth: 340)
        case "float.minimize": Switch(on: $prefs.floatMinimizes)
        case "media.click":
            PopUp("Auto-play", shows: prefs.autoplay.title, selection: $prefs.autoplay) {
                ForEach(AutoplayChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
        case "video.keys": Switch(on: $prefs.videoKeys)
        case "meet.pip": Switch(on: $prefs.meetPiP)
        case "fullscreen.escapeTwice": Switch(on: $prefs.escapeTwice)
        case "fullscreen.keepsWindow": Switch(on: $prefs.keepsWindow)
        case "fullscreen.inPlace": Switch(on: $prefs.fullScreenInPlace)
        case "window.menuBarOver": Switch(on: $prefs.menuBarOverPage)
        case "translate.target":
            if PageTranslator.available { TranslateTargetPicker(prefs: prefs) }
            else { Text("Requires macOS 15").foregroundStyle(Palette.muted) }
        case "pageZoom":
            // The number itself takes it back to 100%.
            Steps(stops: Preferences.zooms, value: $prefs.pageZoom, home: 1) { "\(Int(($0 * 100).rounded()))%" }
        case "pages.120": Segmented(options: FastPages.allCases.map { ($0, $0.title) }, selection: $prefs.fastPages)
        case "pages.capture": Switch(on: $prefs.capturesPages)
        case "hiding.shapes": Switch(on: $prefs.hidingShapes)
        case "pages.capture.copyOnly": Switch(on: $prefs.copiesCapturesOnly)
        case "sites.styles": SiteStylesControl(prefs: prefs)
        case "autocorrect": Switch(on: $prefs.autocorrect)
        case "inlinePredictions": Switch(on: $prefs.inlinePredictions)
        case "note.panel", "note.translate", "note.sitesearch", "note.links", "note.flick": Always()
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func spacesControl(_ id: String) -> some View {
        switch id {
        case "arc.setup":
            if likeArc.undoable(prefs) {
                Pill("Undo") {
                    withAnimation(Motion.glide) { likeArc.undo(prefs) }
                    browser.announce("Put back as it was")
                }
            } else if prefs.looksLikeArc {
                Always(text: "Set up")
            } else {
                Pill("Set Up", filled: true) { setUpLikeArc() }
            }
        case "arc.import":
            Pill("Bring Over…") { browser.lead(to: InternalPage(.importing, "Arc")) }
                .disabled(!arcHere)
                .opacity(arcHere ? 1 : 0.4)
        case "spaces": Switch(on: $prefs.usesSpaces)
        case "spaces.commandNumbers": Switch(on: $prefs.spacesOnCommand)
        case "profiles": Pill("New Profile…") { ProfileMenu.askNew() }
        case "profiles.oneWindow": Switch(on: $prefs.profilesInOneWindow)
        case "spaces.links": Switch(on: $prefs.sendsLinksToSpaces)
        case "spaces.buttons": Switch(on: $prefs.spaceButtons)
        case "links.ask": Switch(on: $prefs.asksSpaceForLinks)
        case "pins.keep": Switch(on: $prefs.pinsKeepSite)
        case "pins.list": Switch(on: $prefs.listsPins)
        case "pins.favorites": Switch(on: $prefs.favorites)
        case "pins.preview": Switch(on: $prefs.pinPreviews)
        case "pins.colour": Switch(on: $prefs.pinColours)
        case "pins.folders": Switch(on: $prefs.pinFolders)
        case "pins.folderPeek": Switch(on: $prefs.pinFolderPeek)
        case "pins.commandNewTab": Switch(on: $prefs.pinCommandOpensTab)
        case "pins.linksNewTab": Switch(on: $prefs.pinLinksOpenTabs)
        case "newtab.floating":
            Segmented(options: [(true, "Floating field"), (false, "Tab")], selection: $prefs.floatingNewTab)
        case "tabs.newEveryTime": Switch(on: $prefs.newTabEveryTime)
        case "field.window": Switch(on: $prefs.fieldOnWindow)
        case "field.hidesPage": Switch(on: $prefs.fieldHidesPage)
        case "newtab.recent": Switch(on: $prefs.recentInNewTab)
        case "newtab.arc": Switch(on: $prefs.arcTabPopup)
        case "commandbar": Switch(on: $prefs.commandBar)
        case "start.fresh": Switch(on: $prefs.startsFresh)
        case "note.sharedpins", "note.pinback": Always()
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func keptControl(_ id: String) -> some View {
        switch id {
        case "passwords.open": Pill("Open…") { browser.lead(to: InternalPage(.passwords)) }
        case "passwords.save": Switch(on: $prefs.savesAndFillsPasswords)
        case "passwords.fill": Switch(on: $prefs.fillsPasswords)
        case "passwords.fill.prove": Switch(on: $prefs.asksBeforeFilling)
        case "passkeys": Switch(on: $prefs.passkeys)
        case "passwords.apple": Switch(on: $prefs.applePasswords)
        // Turned on, macOS is asked whether Search may read Contacts; a no,
        // or no card of yours, leaves it off and says why.
        case "contacts.fill":
            Switch(on: Binding(get: { prefs.fillsContacts }, set: { on in
                guard on else { prefs.fillsContacts = false; return }
                Task { @MainActor in
                    guard await MeCard.shared.ask() else {
                        browser.announce("Lun may not read Contacts: System Settings › Privacy & Security › Contacts")
                        return
                    }
                    guard await MeCard.shared.reload() else {
                        browser.announce("No card of yours in Contacts: pick yours there, then Card › Make This My Card")
                        return
                    }
                    prefs.fillsContacts = true
                }
            }))
        // A copy that can't keep a card in the keychain (no access group)
        // says so and stays off.
        case "cards.fill":
            Switch(on: Binding(get: { prefs.fillsCards }, set: { on in
                guard on else { prefs.fillsCards = false; return }
                guard CardKeeper.usable else {
                    browser.announce("This copy of Lun can't keep cards in the keychain")
                    return
                }
                prefs.fillsCards = true
            }))
        case "shield": Switch(on: $prefs.shielded)
        case "privacy.cookieBanners": Switch(on: $prefs.refusesCookieBanners)
        case "sites.keep": Switch(on: Binding(get: { !prefs.keepsSignIns }, set: { prefs.keepsSignIns = !$0 }))
        case "privacy.clickIDs": Switch(on: $prefs.removesClickIDs)
        case "privacy.gpc": Switch(on: $prefs.sendsPrivacySignal)
        case "privacy.httpsFirst": Switch(on: $prefs.triesHTTPSFirst)
        case "notifications.ask": Switch(on: $prefs.siteNotifications)
        // "Show Sites…", as the board has it: the list is asked for, where
        // it hung under the row as soon as one site had been answered, and
        // the pill forgot every answer at once. That is in the list now.
        case "privacy.forget":
            Pill(SettingsPanel.sitesPill(shown: showsSites)) { withAnimation(Motion.settle) { showsSites.toggle() } }
        // "Clear…" on each, as the board has it, and asked first: History
        // and Cookies went at the press, with no way back.
        // History asks how far back as well (HistoryRange.swift).
        // Export… beside it: the history saved before it is cleared
        // (HistoryExport.swift). Keep no history before both (#1244).
        case "clear.history":
            HStack(spacing: 8) {
                HistoryKeeping(prefs: prefs)
                Pill("Export…") { browser.exportHistory() }
                Pill("Clear…") { HistoryClearing.ask(in: browser) }
            }
        case "clear.cookies": Pill("Clear…") { ask(.cookies) { browser.clearSites() } }
        case "clear.cache": Pill("Clear…") { ask(.cache) { browser.clearCache() } }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func otherControl(_ id: String) -> some View {
        switch id {
        case "links.peek":
            PopUp("Peek at a link", shows: prefs.peekChoice.title, selection: $prefs.peekChoice) {
                ForEach(PeekChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
        case "links.peek.stays": Switch(on: $prefs.peekStays)
        case "links.optionSplit": Switch(on: $prefs.optionClickSplits)
        case "split.controls": Switch(on: $prefs.splitControls)
        case "keys.backspaceBack": Switch(on: $prefs.backspaceGoesBack)
        case "keys.tabLinks": Switch(on: $prefs.tabHighlightsLinks)
        case "media.keepKeys": Switch(on: $prefs.keepsMediaKeys)
        case "autoscroll": Switch(on: $prefs.autoScroll)
        case "wheel.smooth": Switch(on: $prefs.wheelGlides)
        case "pages.bounce": Switch(on: $prefs.bounces)
        case "swipe.history": Switch(on: $prefs.holdsHistory)
        case "launcher.on":
            // The key beside its switch, while it is on: one row for both.
            HStack(spacing: 10) {
                if prefs.launcher { LauncherKeyBox(prefs: prefs) }
                Switch(on: $prefs.launcher)
            }
        case "launcher.key": LauncherKeyBox(prefs: prefs)
        case "launcher.little": Switch(on: $prefs.launcherLittle)
        case "note.switcher": Always()
        case "updates.version": versionControl
        case "updates.auto": Switch(on: $prefs.installsUpdates)
        case "updates.notice": Switch(on: $prefs.showsUpdateReady)
        case "about.licences": Pill("Show Licences…") { LicencesWindow.show() }
        case "about.feedback": Pill("Send Feedback…") { Links.writeFeedback() }
        case "about.notes": Pill("What's New…") { WhatsNew.showAgain(in: browser) }
        case "developer.local": Switch(on: $prefs.developerLocal)
        case "bench": Switch(on: $prefs.bench)
        case "sites.scripts": Switch(on: $prefs.userScripts)
        case "agents": Switch(on: Binding(get: { prefs.agents }, set: { turnAgents($0) }))
        case "news.updates": OptInSettingsField(betaOnly: false) { _ = browser.open($0, foreground: true) }
        case "news.iphone": OptInSettingsField(betaOnly: true) { _ = browser.open($0, foreground: true) }
        default: EmptyView()
        }
    }

    // MARK: - what goes under a row

    // Rows here are siblings of the one above, at its level; lists sit
    // under its words, as pictures do, their hairlines still edge to edge.

    @ViewBuilder
    private func after(_ item: SettingsItem, searched: Bool) -> some View {
        switch item.id {
        case "mail.webmail":
            // Make Lun open email links, folded in: only with a webmail.
            if prefs.webmail != .none {
                Rule()
                Line("Make Lun open email links", mailDefault ? "Email links from other apps open here" : "So links from other apps open your webmail too") {
                    generalControl("mail.default")
                }
                .padding(.leading, SettingsPanel.iconColumn + SettingsPanel.iconGap)
            }
        case "tabs.layout":
            // Close button in the middle of the icon, folded in: a line, not
            // a row of its own, and only with the tabs down a side, where
            // the column narrows to icons (#778).
            if browser.sidebar {
                Rule()
                Line("Close button in the middle of the icon", "Icons only: the tab you're on shows a big × as soon as the pointer is over it") {
                    Switch(on: $prefs.iconCrossInMiddle)
                }
                .padding(.leading, SettingsPanel.iconColumn + SettingsPanel.iconGap)
                // The hidden sidebar beside the page rather than over it.
                Rule()
                Line("Page makes room for the sidebar", "With the sidebar hidden, the window's edge brings it out beside the page, not over it") {
                    Switch(on: $prefs.sideMakesRoom)
                }
                .padding(.leading, SettingsPanel.iconColumn + SettingsPanel.iconGap)
            }
        case "address.shown":
            // The row in the page's colour, folded in: a line, not a row of
            // its own, and only with the row there to take it (#1701).
            if browser.layout.toolbar {
                Rule()
                Line("In the page's colour", "The address bar takes the colour along the top of the page") {
                    Switch(on: Binding(
                        get: { prefs.pageColourAddress },
                        set: { on in withAnimation(Motion.dissolve) { prefs.pageColourAddress = on } }
                    ))
                }
                .padding(.leading, SettingsPanel.iconColumn + SettingsPanel.iconGap)
            }
        case "launcher.on":
            // Also with Lun in front, folded in: only with the key on (#776).
            if prefs.launcher {
                Rule()
                Line("Also with Lun in front", "Your key brings the same field up over Lun's window too") {
                    Switch(on: $prefs.launcherInSearch)
                }
                .padding(.leading, SettingsPanel.iconColumn + SettingsPanel.iconGap)
            }
        case "icloud":
            // Delete Lun's data from iCloud: an action under Sync. Still
            // there after a try that didn't reach iCloud.
            if icloud.on || icloud.eraseDue {
                Rule()
                Line("Delete Lun's data from iCloud", "For every device. What is on each one stays, and sync turns off here") {
                    generalControl("icloud.erase")
                }
                .padding(.leading, SettingsPanel.iconColumn + SettingsPanel.iconGap)
            }
            // For somebody who synced through a folder until that went: a
            // line of its own, as the row's two are its own words.
            if let gone = FolderSyncGone.line() {
                Rule()
                Line(FolderSyncGone.title, gone) { EmptyView() }
                    .padding(.leading, SettingsPanel.iconColumn + SettingsPanel.iconGap)
            }
        case SettingsPanel.spaceColour:
            // The space menu's Colour…, in the card rather than behind a
            // button: the same picker on the same space, so a change made
            // in either is in the other. A space of its own each time the
            // window goes to another, which opens on that one's looks.
            // With spaces off, the window's one space (its profile's home).
            if SettingsIndex.applies(item, browser.layout) {
                SpaceLookPicker(browser: browser, id: browser.space.id, wide: true)
                    .id(browser.space.id)
                    .padding(.leading, SettingsPanel.textInset)
                    .padding(.trailing, 16)
                    .padding(.bottom, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case "search.engine":
            if prefs.engine == .custom {
                templateField($prefs.customEngine, suggest: $prefs.customSuggest)
            }
            // Suggestions from the engine, folded in: what you type leaves
            // the Mac as you type it, so it stays yours to turn on.
            Rule()
            Line("Suggestions from it", suggestDetail) {
                browsingControl("search.suggest")
            }
            .padding(.leading, SettingsPanel.iconColumn + SettingsPanel.iconGap)
        case "search.shift":
            if prefs.shiftEngine == .custom { templateField($prefs.shiftCustom) }
        case "search.keywords":
            keywordEditor
            // What ⌘T opens to, and the way back after an extension took
            // it. Only there while an extension offers a page.
            if !searched { HomePageLine(profile: browser.profileID) }
        case "shield":
            if let trouble = shield.trouble {
                Rule()
                Line(trouble, "Nothing is being blocked until this clears. Try again, or restart Lun") {
                    Pill("Try again") { shield.compile() }
                }
                .under()
            }
        case "app.icon":
            // Under a found row too, as Show Sites… is: the pill is there.
            if showsIcons {
                AppIconPicker(prefs: prefs)
                    .padding(.leading, SettingsPanel.textInset)
                    .padding(.trailing, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.row(from: .top))
            }
        case "privacy.forget":
            // Under a found row too: the pill is there, and has to do
            // what it says.
            if showsSites {
                VStack(spacing: 0) {
                    PermissionSites(browser: browser, prefs: prefs, forgetAll: forgetChoices)
                    PopupSiteList(prefs: prefs)
                    AppSiteList(prefs: prefs)
                    AgentAskSiteList()
                }
                .under()
                .transition(.row(from: .top))
            }
        case "passwords.save":
            // Until macOS has been asked, the field offers no passkeys and
            // never asks (Passkeys.wait), so the question is put from here.
            // Under passwords, since passkeys have no row of their own.
            if !searched, Passkeys.asksInSettings(possible: prefs.passkeysPossible, on: prefs.passkeys, access: passkeyAccess) {
                Rule()
                SettingRow(icon: "person.badge.key", title: "Let Lun use this Mac's passkeys",
                           detail: "macOS asks once. Until then, sign-in fields offer no passkeys") {
                    Pill("Allow…") {
                        Passkeys.ask {
                            passkeyAccess = Passkeys.access
                            if passkeyAccess == .denied {
                                browser.announce("macOS was told no: System Settings › Privacy & Security › Passkeys")
                            }
                        }
                    }
                }
            }
            if !searched, !Vault.never.isEmpty {
                Rule()
                SettingRow(icon: "hand.raised.slash", title: "Sites never asked",
                           detail: "\(Vault.never.count) sites told to stop offering") {
                    Pill("Forget") {
                        Vault.never = []
                        browser.announce("Every site can ask again")
                    }
                }
            }
        case "agents":
            // The lines that connect each agent are found with the switch:
            // "claude" or "cursor" finds them as well as the switch.
            if prefs.agents {
                ConnectAgents(browser: browser)
                if !searched {
                    RememberedAgents()
                    AgentProfileList()
                }
            }
        case "sites.scripts":
            if !searched, prefs.userScripts {
                UserScriptsList()
            }
        case "devtools":
            DevToolsPackageList().under()
        case "passwords.apple":
            ApplePasswordsCard(prefs: prefs, bare: true)
                .under()
        case "contacts.fill":
            // Cards and addresses saved in Lun, a line of this row rather
            // than a row of its own (the find field still finds it alone),
            // and the list of them while it is on.
            if !searched, let cards = SettingsIndex.item("cards.fill") {
                Rule()
                SettingRow(icon: cards.icon, title: cards.title, detail: cards.detail, more: cards.more) {
                    keptControl(cards.id)
                }
                if prefs.fillsCards { SavedCardsSettings(browser: browser).under() }
            }
        case "profiles":
            // Found too: its Rename… and Delete… are what "rename profile"
            // and "delete profile" are looking for.
            ProfileList(browser: browser)
                .under()
            // Profiles in one window, folded in: only with more than one.
            if Profiles.shared.several {
                Rule()
                Line("In one window", "Every profile's spaces in one window, switched in place") {
                    spacesControl("profiles.oneWindow")
                }
                .padding(.leading, SettingsPanel.iconColumn + SettingsPanel.iconGap)
            }
        case "spaces":
            if !searched, prefs.usesSpaces {
                SpaceList(browser: browser)
                    .under()
            }
        case "spaces.links":
            if !searched, prefs.usesSpaces, prefs.sendsLinksToSpaces {
                SpaceRouteList(prefs: prefs)
                    .under()
            }
        case "pages.120":
            if !searched, PageTranslator.available, !prefs.translateAlways.isEmpty {
                TranslateLanguageList(prefs: prefs)
                    .under()
            }
        default:
            EmptyView()
        }
    }

    /// A custom engine's address, under the row that chose Custom; and, under
    /// it, where its suggestions may come from (EngineSuggest.swift).
    private func templateField(_ text: Binding<String>, suggest: Binding<String>? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            addressField(text, placeholder: "https://example.com/search?q=%s")
            if let suggest {
                Text("Suggestions address (optional)")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .padding(.leading, 10)
                    .padding(.top, 2)
                addressField(suggest, placeholder: "https://example.com/suggest?q=%s")
            }
        }
        .padding(.leading, SettingsPanel.textInset)
        .padding(.trailing, 14)
        .padding(.bottom, 11)
    }

    private func addressField(_ text: Binding<String>, placeholder: String) -> some View {
        ZStack(alignment: .leading) {
            if text.wrappedValue.isEmpty {
                Text(placeholder)
                    .foregroundStyle(Palette.muted)
            }
            TextField("", text: text)
                .textFieldStyle(.plain)
                .foregroundStyle(Palette.ink)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private var keywordEditor: some View {
        if let current = draft {
            HStack(spacing: 8) {
                // Plainly examples, not an entry already there (idea 810):
                // "word" and "address", in italics, with "e.g.".
                TextField("", text: Binding(
                    get: { current.keyword },
                    set: { draft?.keyword = $0 }
                ), prompt: Text("word").italic())
                .textFieldStyle(.plain)
                .frame(width: 50)
                Text("→").foregroundStyle(Palette.muted)
                TextField("", text: Binding(
                    get: { current.template },
                    set: { draft?.template = $0 }
                ), prompt: Text("e.g. https://youtube.com/results?search_query=%s").italic())
                .textFieldStyle(.plain)
                .onSubmit(saveDraft)
            }
            .font(.system(size: 12.5))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.leading, SettingsPanel.textInset)
            .padding(.trailing, 14)
            .padding(.bottom, 6)
        }
        // The one being changed is up in the editor, not here as well.
        ForEach(prefs.keywords.filter { $0.id != draft?.id }) { entry in
            SavedKeyword(entry: entry, change: { draft = entry }) {
                prefs.keywords.removeAll { $0.id == entry.id }
            }
        }
    }

    /// A saved shortcut: pressed, it opens in the editor to be changed,
    /// rather than deleted and written again. A button, darker under the
    /// pointer, where only a tooltip said it could be pressed; its cross has
    /// a name and more than its own glyph to land on.
    private struct SavedKeyword: View {
        let entry: Keyword
        let change: () -> Void
        let remove: () -> Void
        @State private var hovering = false

        var body: some View {
            HStack(spacing: 8) {
                Button(action: change) {
                    HStack(spacing: 8) {
                        Text(entry.keyword)
                            .frame(width: 50, alignment: .leading)
                        Text("→").foregroundStyle(Palette.muted)
                        Text(entry.template)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(Gives(to: 0.99))
                .help("Click to change")
                .accessibilityLabel("Change \(entry.keyword), \(entry.template)")
                IconButton("xmark.circle.fill", label: "Remove \(entry.keyword)", glyph: 12.5, weight: .regular, size: 16, wash: nil, action: remove)
            }
            .font(.system(size: 12.5))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(hovering ? Palette.fillHover : Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .hovers($hovering)
            .padding(.leading, SettingsPanel.textInset)
            .padding(.trailing, 14)
            .padding(.bottom, 6)
        }
    }

    /// Checked when it's saved, not as it's typed into the list: a shortcut
    /// only exists once its address is one it's safe to send words to.
    private var draftProblem: String? {
        guard let draft else { return nil }
        return Keyword.problem(word: draft.keyword, template: draft.template,
                               among: prefs.keywords.filter { $0.id != draft.id })
    }

    private var keywordDetail: String {
        guard let draft else { return SettingsIndex.item("search.keywords")?.detail ?? "" }
        if draft.keyword.isEmpty, draft.template.isEmpty {
            return "Type a word, like yt, then the site's search address with %s where the words you type go"
        }
        return draftProblem ?? "\(draft.keyword.trimmingCharacters(in: .whitespacesAndNewlines)) will search \(draft.name)"
    }

    private func saveDraft() {
        guard let current = draft, draftProblem == nil else { return }
        let saved = Keyword(
            id: current.id,
            keyword: current.keyword.trimmingCharacters(in: .whitespacesAndNewlines),
            template: Keyword.address(current.template)
        )
        // One being changed keeps its place in the list.
        if let index = prefs.keywords.firstIndex(where: { $0.id == saved.id }) {
            prefs.keywords[index] = saved
        } else {
            prefs.keywords.append(saved)
        }
        draft = nil
    }

    /// Said plainly: turned on, what you type leaves the Mac as you type it.
    private var suggestDetail: String {
        guard EngineSuggest.endpoint(for: prefs.engine, custom: prefs.customSuggest) != nil else {
            guard prefs.engine == .custom else { return "No suggestions address is set, so nothing is sent" }
            return prefs.customSuggest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "A custom engine has no suggestions until you give it an address, so nothing is sent"
                : "A custom engine's suggestions need an https address with %s, so nothing is sent"
        }
        if prefs.engine == .custom { return "What you type is sent to the suggestions address as you type" }
        let name = prefs.engine.name(custom: prefs.customEngine)
        return "What you type is sent to \(name) as you type"
    }

    private var searchDetail: String {
        guard prefs.engine == .custom else { return "Where words that aren't an address go" }
        guard Engine.accepts(Engine.written(prefs.customEngine)) else {
            return "An http or https address with %s where the words go. Until then, Google"
        }
        return "Words go to \(prefs.engine.name(custom: prefs.customEngine))"
    }

    private var shiftDetail: String {
        guard let engine = prefs.shiftEngine else {
            return SettingsIndex.item("search.shift")?.detail ?? ""
        }
        guard engine == .custom else { return "Shift-Return sends what you typed to \(engine.title)" }
        guard Engine.accepts(Engine.written(prefs.shiftCustom)) else {
            return "An http or https address with %s where the words go. Until then, Google"
        }
        return "Shift-Return sends what you typed to \(engine.name(custom: prefs.shiftCustom))"
    }

    /// Says so when a password manager extension has taken the saving over.
    private var savingDetail: String? {
        if #available(macOS 15.4, *), let name = Extensions.of(browser.profileID).passwordSavingTakenBy {
            return "\(name) does the saving; it asked Lun not to offer"
        }
        return nil
    }

    private func setUpLikeArc() {
        let changed = withAnimation(Motion.glide) { likeArc.setUp(prefs) }
        browser.announce(LikeArc.said(changed))
    }

    // MARK: - about

    private var aboutHeader: some View {
        VStack(spacing: 8) {
            Logomark()
                .fill(Palette.ink)
                .aspectRatio(Logomark.canvas.width / Logomark.canvas.height, contentMode: .fit)
                .frame(height: 50)
                .accessibilityElement()
                .accessibilityLabel("Lun")
            Text("Version \(Updater.version)")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(Palette.muted)
            Text("A small, fast, quiet browser for the Mac.")
                .font(.system(size: 13))
                .foregroundStyle(Palette.muted)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    /// The version line follows the newer build from found to fetched to
    /// in place; with none, it is simply this one.
    private var versionTitle: String {
        switch updater.stage {
        case .none: return "Updates"
        case .fetching(let next): return "Lun \(next.version) is downloading…"
        case .ready(let next): return "Lun \(next.version) is ready"
        case .offered(let next), .waiting(let next): return "Lun \(next.version) is out"
        }
    }

    private var versionDetail: String {
        switch updater.stage {
        case .none:
            return updater.lastChecked.map { "Checked \($0.formatted(.relative(presentation: .named))), every hour on its own" }
                ?? "Checked every hour on its own"
        case .fetching(let next):
            return next.notes ?? "Quietly, in the background. Nothing you have set is touched"
        case .ready(let next):
            return next.notes ?? "It's there the next time you open Lun"
        case .offered(let next):
            return next.notes ?? "Open the disk image, the same as the first time"
        case .waiting(let next):
            return next.notes ?? "Checked and put in place when you press Install"
        }
    }

    @ViewBuilder
    private var versionControl: some View {
        switch updater.stage {
        case .none:
            Pill(updater.checking ? "Checking…" : "Check now") {
                updater.check { found in
                    if found == nil { browser.announce("This is the latest one") }
                }
            }
            .disabled(updater.checking)
        case .fetching:
            Ring(size: 12)
        case .ready:
            Pill("Relaunch now", filled: true) { updater.relaunch() }
        case .offered:
            Pill(updater.fetchingDisk ? "Downloading…" : "Download", filled: true) { updater.openDisk() }
                .disabled(updater.fetchingDisk)
        case .waiting:
            Pill("Install", filled: true) { updater.install() }
        }
    }

    // MARK: - doing

    /// Whether a folder was chosen.
    private func chooseFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = prefs.downloads
        panel.prompt = "Use this folder"
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        prefs.downloads = url
        return true
    }
}

// MARK: - pieces

private extension View {
    /// A list under a row's words (sites, profiles, languages): its lines
    /// start where the row's title does.
    func under() -> some View { self }
}

/// A group of a section: its small heading, then its card.
/// No line under the heading: the rows say what they do.
struct GroupBlock<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .padding(.leading, 16)
                    .accessibilityAddTraits(.isHeader)
            }
            content()
        }
    }
}

/// One setting: its icon, what it is, one line on what it does (the rest
/// behind the (i)), and its control. A wide control goes under the words.
struct SettingRow<Control: View>: View {
    let icon: String
    let title: String
    let detail: String
    var more: String? = nil
    var wide = false
    var lit = false
    @ViewBuilder let control: () -> Control

    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(title)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            // Out in the row's margin, level with the
                            // title's line however many lines are under it
                            // and however tall the control beside them.
                            .overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                                Image(systemName: icon)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Palette.muted)
                                    .frame(width: SettingsPanel.iconColumn)
                                    .offset(x: -(SettingsPanel.iconColumn + SettingsPanel.iconGap))
                                    .accessibilityHidden(true)
                            }
                        if more != nil {
                            Button { withAnimation(Motion.quick) { open.toggle() } } label: {
                                Image(systemName: open ? "info.circle.fill" : "info.circle")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(open ? Palette.ink : Palette.muted)
                                    // Its own eleven points were all there
                                    // was to press.
                                    .padding(7)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(Gives(to: 0.85))
                            .help(more ?? "")
                            .accessibilityLabel("More about \(title)")
                            // Taken back around the button, not inside
                            // it: inside, the press still stopped at the
                            // glyph (PressTests).
                            .padding(-7)
                        }
                    }
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if open, let more {
                        Text(more)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 3)
                            .transition(.opacity)
                    }
                }
                .padding(.leading, SettingsPanel.iconColumn + SettingsPanel.iconGap)
                Spacer(minLength: 8)
                if !wide { control() }
            }
            if wide {
                control()
                    .padding(.leading, SettingsPanel.iconColumn + SettingsPanel.iconGap)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .turnsItsSwitch(title, lit: lit)
    }
}

/// For a feature that is simply there: no switch, a quiet word.
struct Always: View {
    var text = "Always on"
    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Palette.wash, in: Capsule())
    }
}

/// A row of choices in a grey track, one of them lifted out in white. The
/// white slides to the one you pick rather than appearing there.
struct Segmented<Option: Hashable>: View {
    let options: [(Option, String)]
    @Binding var selection: Option
    /// True when the control has the whole width to itself, so the choices
    /// share it evenly instead of each taking only what its word needs.
    var wide = false
    /// Symbols where the words would be (a gradient's eight directions):
    /// each option's string is then a symbol's name, and this says what it
    /// is called, for its tooltip and VoiceOver.
    var symbols: ((Option) -> String)? = nil

    @Namespace private var slide

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { option, title in
                Choice(title: title, named: symbols?(option), chosen: option == selection, wide: wide, slide: slide) {
                    withAnimation(Motion.settle) { selection = option }
                }
            }
        }
        .padding(2)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .animation(Motion.settle, value: selection)
    }

    /// One of the choices: a button, so the keyboard can press it; its
    /// words go to ink under the pointer where it isn't the chosen one,
    /// and it gives under the press.
    private struct Choice: View {
        let title: String
        /// What a symbol is called; nil where the title is words.
        let named: String?
        let chosen: Bool
        let wide: Bool
        let slide: Namespace.ID
        let pick: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: pick) {
                words
                    .foregroundStyle(chosen || hovering ? Palette.ink : Palette.muted)
                    .frame(maxWidth: wide ? .infinity : nil)
                    .padding(.horizontal, wide ? 4 : 10)
                    .frame(height: wide ? 26 : 22)
                    .background {
                        if chosen {
                            Color.clear
                                .elevated(.lift, in: RoundedRectangle(cornerRadius: 6, style: .continuous), fill: Palette.knob)
                                .matchedGeometryEffect(id: "chosen", in: slide)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(Gives(to: 0.96))
            .hovers($hovering)
            .help(named ?? "")
            .accessibilityLabel(named ?? title)
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }

        @ViewBuilder private var words: some View {
            if named != nil {
                Image(systemName: title)
                    .font(.system(size: 10, weight: .semibold))
            } else {
                Text(title)
                    .font(.system(size: 13, weight: chosen ? .medium : .regular))
                    .lineLimit(1)
                    .fixedSize(horizontal: !wide, vertical: false)
            }
        }
    }
}

/// A few things each shown or not, side by side: a tick for each
/// (Back, Forward, Reload…), in Lun's own drawing (Tick) where the Mac's
/// blue checkboxes were.
struct Ticks: View {
    let items: [(String, Binding<Bool>)]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(items.indices, id: \.self) { index in
                Ticked(items[index].0, on: items[index].1)
            }
        }
    }
}

/// On or off, in ink rather than in blue.
///
/// A button, so the keyboard and VoiceOver can press it and it says whether
/// it is on. It answers the pointer (the track a shade darker), gives under
/// the press (the knob stretches toward where it is going, as the Mac's own
/// does), and dims where it can't be changed. Its hit area is larger than
/// it looks: 32 by 18 was small to land on.
///
/// In a row that answers for it (turnsItsSwitch) a click anywhere on the row
/// turns it, and it is called what the row is.
struct Switch: View {
    @Binding var on: Bool
    @State private var hovering = false
    @State private var id = UUID()
    @Environment(\.rowSwitch) private var row
    @Environment(\.rowTitle) private var title
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        // Left with the row each time this is drawn, so it is always this
        // binding's turn the row has, and none while it can't be turned.
        // Not state: nothing is drawn from it but the row's wash, and that
        // reads it when the pointer comes.
        row?.turn = enabled ? turn : nil
        row?.owner = id
        return Button(action: turn) {
            Color.clear.frame(width: 32, height: 18)
        }
        .buttonStyle(Track(on: on, hovering: hovering))
        .hovers($hovering)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(on ? "On" : "Off")
        .modifier(Named(title: title))
        // The six points Drawn adds to land on, taken back around the
        // button so nothing moves for them. Taken back inside it, the
        // press still stopped at the capsule (PressTests).
        .padding(-Self.grown)
        .onDisappear {
            if row?.owner == id { row?.turn = nil }
        }
    }

    private func turn() {
        withAnimation(Motion.settle) { on.toggle() }
    }

    /// How much more there is to land on, every side, than is drawn.
    static var grown: CGFloat { 6 }

    /// The row's name on the switch, where it is in a row that has one.
    /// One named by its caller keeps that name: theirs is put on after.
    private struct Named: ViewModifier {
        let title: String?

        func body(content: Content) -> some View {
            if let title { content.accessibilityLabel(title) } else { content }
        }
    }

    private struct Track: ButtonStyle {
        let on: Bool
        let hovering: Bool

        func makeBody(configuration: Configuration) -> some View {
            Drawn(on: on, hovering: hovering, pressed: configuration.isPressed)
        }
    }

    private struct Drawn: View {
        let on: Bool
        let hovering: Bool
        let pressed: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            Capsule()
                .fill(on ? Palette.ink.opacity(hovering ? 0.86 : 1) : (hovering ? Palette.muted.opacity(0.55) : Palette.faint))
                .frame(width: 32, height: 18)
                .overlay(alignment: on ? .trailing : .leading) {
                    Capsule()
                        .fill(Palette.ground)
                        // Its own, not .lift: an elevation's hairline is a
                        // pale rim round a knob this small in a dark window.
                        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                        .frame(width: pressed && !Motion.reduced ? 18 : 14, height: 14)
                        .padding(2)
                }
                .opacity(enabled ? 1 : 0.4)
                // Six points more on every side to land on.
                .padding(Switch.grown)
                .contentShape(Rectangle())
                .animation(Motion.settle, value: on)
                .animation(Motion.quick, value: pressed)
        }
    }
}

/// A value moved one stop at a time: − and + either side of it, in the same
/// outlined capsule as a pill. Pressing the value itself takes it home.
struct Steps: View {
    let stops: [Double]
    @Binding var value: Double
    let home: Double
    let label: (Double) -> String

    /// The nearest stop either way — a value between stops, from before
    /// there were stops, still moves to a round one.
    private var below: Double? { stops.last { $0 < value - 0.001 } }
    private var above: Double? { stops.first { $0 > value + 0.001 } }

    var body: some View {
        HStack(spacing: 0) {
            step("minus", "Less", to: below)
            Home(title: label(value), help: "Back to \(label(home))") { value = home }
            step("plus", "More", to: above)
        }
        .padding(.horizontal, 2)
        .frame(height: 24)
        .background(Palette.ground, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
    }

    /// One stop down or up: dimmed at the end of the stops, and as tall to
    /// press as the capsule it is in.
    private func step(_ icon: String, _ label: String, to: Double?) -> some View {
        IconButton(icon, label: label, glyph: 9, weight: .semibold, size: 20, round: true, tint: Palette.ink) {
            if let to { value = to }
        }
        .disabled(to == nil)
    }

    /// The value, which is a button too: a wash under the pointer as the
    /// steps beside it have, where nothing said it could be pressed.
    private struct Home: View {
        let title: String
        let help: String
        let act: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: act) {
                Text(title)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                    .frame(minWidth: 36)
                    .frame(height: 20)
                    .background(hovering ? Palette.fillHover : .clear, in: Capsule())
                    .contentShape(Rectangle())
            }
            .buttonStyle(Gives(to: 0.94))
            .hovers($hovering)
            .help(help)
        }
    }
}

/// A small capsule that does one thing. Outlined by default; filled in ink
/// when it is the thing you came here to press.
struct Pill: View {
    let title: String
    var filled = false
    var tint: Color = Palette.ink
    /// On a card of its own, rather than at the end of a row.
    var large = false
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, filled: Bool = false, tint: Color = Palette.ink, large: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.filled = filled
        self.tint = tint
        self.large = large
        self.action = action
    }

    var body: some View {
        // One that can't be pressed doesn't light under the pointer
        // either: dimmed and lit, it still looked ready.
        let lit = hovering && enabled
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(filled ? Palette.ground : tint)
                .lineLimit(1)
                .padding(.horizontal, large ? (filled ? 18 : 14) : 12)
                .frame(height: large ? 28 : 24)
                .background(filled ? Palette.ink.opacity(lit ? 0.86 : 1) : (lit ? Palette.fillHover : Palette.fill), in: Capsule())
                .contentShape(Capsule())
        }
        // Gives under the press, and dims where it can't be pressed: one
        // that was disabled looked the same as one that wasn't.
        .buttonStyle(Gives(to: 0.96))
        .hovers($hovering)
    }
}

/// Settings › Privacy › Show Sites…: what each site was answered, reset one
/// permission at a time, or all of them at once with Forget All…. Read from
/// the answers themselves (CaptureChoices.saved); nothing else is kept.
struct PermissionSites: View {
    let browser: Browser
    @ObservedObject var prefs: Preferences
    /// Forget All…: every site's answers, asked first (SettingsPanel.Wiping).
    let forgetAll: () -> Void
    @ObservedObject private var notifications = SiteNotifications.shared
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var kind: CaptureChoices.Kind?

    /// The sites to list, by name, each with its answers: those of one
    /// permission where one is picked, and those whose address holds what
    /// was typed.
    static func listed(_ saved: [CaptureChoices.Saved], kind: CaptureChoices.Kind?, matching query: String)
        -> [(origin: String, entries: [CaptureChoices.Saved])] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let sites = Dictionary(grouping: saved.filter {
            (kind == nil || $0.kind == kind) &&
            (search.isEmpty || $0.origin.localizedCaseInsensitiveContains(search))
        }, by: \.origin)
        return sites.keys.sorted().map { ($0, sites[$0, default: []]) }
    }

    var body: some View {
        let saved = CaptureChoices.saved()
        if saved.isEmpty {
            // Asked for and empty says so: nothing let down read as a pill
            // that did nothing. The sites allowed pop-ups, and those
            // allowed to open an app, follow, if any.
            if prefs.popupSites.isEmpty && prefs.appSites.isEmpty && AgentAsk.shared.sites.isEmpty {
                Rule()
                Nothing("No site has been allowed or refused anything yet.")
            }
        } else {
            let sites = PermissionSites.listed(saved, kind: kind, matching: query)
            Rule()
            VStack(alignment: .leading, spacing: 10) {
                Text("Reset asks again next time. Devices already in use keep running.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Hunt(text: $query, prompt: "Find a site", focus: $searching)
                        .accessibilityLabel("Find a site")
                    PopUp("Filter by permission", shows: kind?.title ?? "All permissions", selection: $kind) {
                        Text("All permissions").tag(Optional<CaptureChoices.Kind>.none)
                        ForEach(CaptureChoices.listedKinds) { permission in
                            Text(permission.title).tag(Optional(permission))
                        }
                    }
                    Pill("Forget All…", action: forgetAll)
                        .help("Every site asks again")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            if sites.isEmpty { Nothing("No matching sites") }
            ForEach(sites, id: \.origin) { site in
                Rule()
                PermissionSiteRow(origin: site.origin, entries: site.entries,
                                  notificationsEnabled: prefs.siteNotifications) { entry in
                    browser.setSitePermission(nil, kind: entry.kind, origin: entry.origin)
                }
            }
        }
    }
}

private struct PermissionSiteRow: View {
    let origin: String
    let entries: [CaptureChoices.Saved]
    let notificationsEnabled: Bool
    let reset: (CaptureChoices.Saved) -> Void
    @State private var expanded = false
    @State private var hovering = false

    var body: some View {
        let count = entries.count == 1 ? "1 permission" : "\(entries.count) permissions"
        // The row opens what the site was answered: it turns its arrow,
        // gives under the press and lets the answers down, where it swapped
        // one arrow for another and the rows were there in a frame.
        Button { withAnimation(Motion.settle) { expanded.toggle() } } label: {
            HStack(spacing: 8) {
                Text(origin).font(.system(size: 13)).foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                Text(count).font(.system(size: 12)).foregroundStyle(Palette.muted)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.muted)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .padding(.leading, 16)
            .padding(.trailing, 14).frame(minHeight: 44)
            .contentShape(Rectangle())
            // Darker under the pointer on the card's grey; Palette.hover
            // was lighter than the card in the light and read as a hole.
            .background(hovering ? Palette.fillHover : .clear)
        }
        .buttonStyle(Gives(to: 0.99))
        .hovers($hovering)
        .accessibilityLabel("\(origin), \(count)")
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")

        if expanded {
            ForEach(entries) { entry in
                let action = entry.alternativeSpelling ? "Remove record" : "Reset"
                Line(entry.kind.title, detail(entry)) {
                    Pill(action) { reset(entry) }
                        .accessibilityLabel("\(action): \(entry.kind.title) for \(entry.origin)")
                }
                .transition(.row(from: .top))
            }
        }
    }

    private func detail(_ entry: CaptureChoices.Saved) -> String {
        let status = entry.alternativeSpelling
            ? "Saved \(entry.choice.title) · May differ from current permission"
            : entry.choice == .different ? "Different answers; refusal applies" : entry.choice.title
        if entry.kind == .notifications && !notificationsEnabled {
            return status + " · Notifications are off"
        }
        return status
    }
}

/// What turning off Let coding agents use Lun takes away, said before it
/// does: every agent allowed, every agent's profile with its sign-ins, and
/// the agents connected now. Nil when nothing goes.
enum AgentsOff {
    static let question = "Turn off coding agents?"

    static func detail(remembered: [String], profiles: [String], connected: Int) -> String? {
        var lines: [String] = []
        // One name each, as an agent may be kept under two programs.
        var seen = Set<String>()
        let agents = remembered.filter { seen.insert($0).inserted }
        if !agents.isEmpty {
            lines.append("Lun forgets that you allowed \(list(agents)), so \(agents.count == 1 ? "it asks" : "they ask") again next time.")
        }
        if !profiles.isEmpty {
            let named = list(profiles.map { "“\($0)”" })
            lines.append(profiles.count == 1 ? "The agent profile \(named) is deleted, with its sign-ins."
                : "The agent profiles \(named) are deleted, with their sign-ins.")
        }
        if connected > 0 {
            lines.append(connected == 1 ? "The agent connected now is stopped." : "The \(connected) agents connected now are stopped.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    /// "A", "A and B", "A, B and C".
    private static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
    }
}

/// What Settings asks before it forgets an agent or deletes its profile.
enum AgentAsks {
    static func forget(_ client: String) -> String { "Forget \(client)?" }
    static func forgetDetail(_ client: String) -> String {
        "Lun asks you again the next time \(client) wants to use it."
    }
    static func delete(_ profile: String) -> String { "Delete the profile “\(profile)”?" }
    static let deleteDetail = "Its sign-ins and everything else it kept are deleted, and its pages close. This can't be undone."
}

/// The line that connects each kind of agent to this copy of Lun
/// (AgentSetup), with Copy. Under "Let coding agents use Lun", while it is on.
private struct ConnectAgents: View {
    let browser: Browser

    var body: some View {
        let helper = AgentSetup.helper
        if AgentSetup.hasHelper {
            // Each app once: a line to copy, or Add for an app installed here
            // that adds Lun itself, after asking you.
            ForEach(AgentSetup.ways(helper: helper.path, installed: { AgentSetup.installed($0) != nil })) { way in
                Rule()
                switch way {
                case .copy(let client):
                    SettingRow(icon: client.id == "other" ? "curlybraces" : "terminal", title: client.name,
                               detail: client.text, more: client.more) {
                        Pill("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(client.text, forType: .string)
                            browser.announce("Copied: paste it into \(client.paste)")
                        }
                    }
                case .add(let installer):
                    SettingRow(icon: "plus.app", title: installer.name,
                               detail: "Opens \(installer.name), which asks before it adds Lun", more: installer.more) {
                        Pill("Add…") {
                            do {
                                try AgentSetup.install(installer, helper: helper.path)
                                browser.announce("\(installer.name) asks you before it adds Lun")
                            } catch {
                                browser.announce("Couldn't hand Lun to \(installer.name): \(error.localizedDescription)")
                            }
                        }
                    }
                }
            }
        } else {
            // A copy built without its helper: said for whoever has one.
            Rule()
            SettingRow(icon: "exclamationmark.triangle", title: "This copy of Lun can't connect agents",
                       detail: "A part of it is missing. Download Lun again from lunbrowser.com") { EmptyView() }
        }
    }
}

/// Agents' kept profiles (AgentProfiles): each one's name, when it was last
/// used and by which agent, and Delete, which closes its pages and takes
/// every sign-in it kept. Under "Let coding agents use Lun".
private struct AgentProfileList: View {
    @ObservedObject private var profiles = AgentProfiles.shared

    var body: some View {
        ForEach(profiles.profiles) { profile in
            Rule()
            SettingRow(icon: "person.crop.square", title: "Profile “\(profile.name)”",
                       detail: "Last used by \(profile.usedBy) \(RememberedAgents.when(profile.used)) · kept since \(RememberedAgents.day(profile.created))",
                       more: "An agent's own cookies and storage, kept on this Mac between connections so a sign-in lasts. Never your browsing data. Delete closes its pages and takes everything it kept; turning off Let coding agents use Lun deletes every profile.") {
                Pill("Delete…") {
                    // Its sign-ins go for good: asked first.
                    guard Store.testing || Question(AgentAsks.delete(profile.name), detail: AgentAsks.deleteDetail,
                                                    confirm: "Delete", destructive: true).run() else { return }
                    Task { @MainActor in await profiles.delete(profile.id) }
                }
            }
        }
    }
}

/// The coding agents you allowed, remembered (AgentTrust), each with
/// when it was last let in, and Forget. Under "Let coding agents use Lun".
private struct RememberedAgents: View {
    @ObservedObject private var trust = AgentTrust.shared

    var body: some View {
        ForEach(trust.remembered) { entry in
            Rule()
            SettingRow(icon: "checkmark.shield", title: entry.client,
                       detail: "Allowed · last used \(Self.when(entry.used))",
                       more: "Lun asks again after \(Self.day(entry.expires)), or once it goes unused for a week."
                           + (entry.path.isEmpty ? "" : " Started by \(AgentLauncher.called(entry.path)), signed by \(entry.signer) (\(entry.identifier), team \(entry.team)), last seen at \(entry.path). Let in without asking only while that program still passes its code signature and it calls itself “\(entry.client)”.")) {
                Pill("Forget…") {
                    guard Store.testing || Question(AgentAsks.forget(entry.client), detail: AgentAsks.forgetDetail(entry.client),
                                                    confirm: "Forget").run() else { return }
                    trust.forget(entry.id)
                }
            }
        }
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated))
    }

    static func when(_ date: Date) -> String {
        let format = RelativeDateTimeFormatter()
        format.unitsStyle = .full
        return Date().timeIntervalSince(date) < 60 ? "just now" : format.localizedString(for: date, relativeTo: Date())
    }
}

/// Where a Settings tab was scrolled to, kept as it is read and set again
/// when the tab is gone back to (#488): only the tab on screen is drawn, so
/// going to another tab took the scroll view, and the place, away. The
/// scroll view is made again for each section, so the place is read as it
/// is made. macOS 15 says where a scroll view is; on 14 a section opens at
/// its top, as before.
private struct KeepsScroll: ViewModifier {
    let browser: Browser
    let tabID: UUID?
    let key: String
    /// Off when a found row is being shown instead.
    let resumes: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15, *), let tabID {
            content.modifier(Kept(browser: browser, tabID: tabID, key: key,
                                  from: resumes ? browser.settingsScrolls[tabID]?[key] : nil))
        } else {
            content
        }
    }

    @available(macOS 15, *)
    private struct Kept: ViewModifier {
        let browser: Browser
        let tabID: UUID
        let key: String
        @State private var position: ScrollPosition

        init(browser: Browser, tabID: UUID, key: String, from y: CGFloat?) {
            self.browser = browser
            self.tabID = tabID
            self.key = key
            _position = State(initialValue: y.map { ScrollPosition(y: $0) } ?? ScrollPosition(edge: .top))
        }

        func body(content: Content) -> some View {
            content
                .scrollPosition($position)
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, y in
                    browser.settingsScrolls[tabID, default: [:]][key] = y > 1 ? y : nil
                }
        }
    }
}
