import SwiftUI

// What plays in another tab, at the foot of the sidebar: the track its page
// says it plays, with its cover and artist, or else the tab's icon and
// title; its pause, and a click on it to go there. Under the pointer, the
// page's own Previous and Next too, where it takes them. Paused from here,
// it stays, with its play and a cross to put it away, until it plays again,
// its page goes or the tab sleeps.
//
// On unless turned off in Settings › Appearance › Tabs, and only with the
// tabs down the side, titles and all: a sidebar of icons alone has no room
// for its title and buttons. Off, nothing of it reaches a page. On, a page
// carries one small script that keeps the handlers it gives for Next and
// Previous, and does nothing in a page that gives none; what it plays is
// read only while its tab has a row (both in PlayerTrack.swift). The pause
// is two lines of script run in Search's world when it is pressed, and
// never before.
//
// A row for each tab making a sound out of sight, the newest at the top:
// not the page on screen, nor the other page of a pair on screen, nor one
// out in the floating window or in macOS's picture in picture, which have
// their own controls, nor one that may be on its way there (PlayerHolds).
// A tab left playing in another space keeps playing (see Spaces.swift) and
// has its row too; a click on it goes to its space.
//
// The pause looks in the page and in each frame below it that played (the
// frames MediaKeys keeps), pauses what plays and remembers it; then WebKit
// suspends whatever a script can't reach — a player in a shadow root, one
// never put in the page, as on most music sites. The play lifts that
// suspension, which resumes only what it held, and plays what was
// remembered. So the row always stays, with its play. Gone to, put away
// with its cross, or its page leaving, the pause is handed to the page: the
// suspended players paused as by their own buttons and the suspension
// lifted, so the page plays as it would and the next page holds nothing.

enum Player {
    /// What plays here, paused and remembered: the page sees its media
    /// paused, as by its own button, and nothing of who did it. How many.
    static let still = """
    (function () {
      var held = [];
      document.querySelectorAll('audio, video').forEach(function (el) {
        if (el.paused) return;
        held.push(el);
        el.pause();
      });
      window.__officeStilled = held;
      return held.length;
    })()
    """

    /// What `still` paused, playing again: whatever the page played again
    /// itself, or took out of the page, is left as it is.
    static let again = """
    (function () {
      var held = window.__officeStilled || [];
      window.__officeStilled = null;
      held.forEach(function (el) {
        if (!el.paused || !el.isConnected) return;
        var played = el.play();
        if (played && played.catch) played.catch(function () {});
      });
      return held.length;
    })()
    """
}

/// The rows that wait. A tab left playing is out of sight before WebKit has
/// said whether its video can float, a tenth of a second or two: its row came
/// up at the foot of the sidebar and went again as the little window opened.
/// So each time a page is asked, its tab's row waits for the answer, and the
/// other page's of a pair, as either can be the one that floats. By the ask,
/// not by the tab: a quick switch back and away leaves two unanswered, and
/// the first answer lets go of its own alone, once.
struct PlayerHolds {
    /// The longest a row waits. A page that is stuck answers late or never,
    /// and what it plays is still heard: its row is then the only way to
    /// pause it, and comes a little late.
    static let longest: TimeInterval = 2

    private var asks: [UUID: Set<Tab.ID>] = [:]

    mutating func begin(_ tabs: Set<Tab.ID>) -> UUID {
        let ask = UUID()
        asks[ask] = tabs
        return ask
    }

    /// Nothing for one let go of already.
    mutating func end(_ ask: UUID) { asks[ask] = nil }

    func held(_ id: Tab.ID) -> Bool { asks.values.contains { $0.contains(id) } }
}

extension Browser {
    /// The rows of `tabs` wait for what a page has just been asked, until
    /// `releasePlayers` or the longest a row waits.
    func holdPlayers(_ tabs: [Tab?]) -> UUID {
        let ask = playerHolds.begin(Set(tabs.compactMap { $0?.id }))
        DispatchQueue.main.asyncAfter(deadline: .now() + PlayerHolds.longest) { [weak self] in
            MainActor.assumeIsolated { self?.releasePlayers(ask) }
        }
        return ask
    }

    func releasePlayers(_ ask: UUID?) {
        guard let ask else { return }
        // The window is drawn again only for a row that waited.
        if prefs.showsPlayer, sounding.contains(where: playerHolds.held) { objectWillChange.send() }
        playerHolds.end(ask)
    }

    /// The tabs the player is for: every one making a sound out of sight,
    /// pinned or not, in this space or left playing in another, the newest
    /// first. Each has its own row (idea 1332: only the newest showed, so
    /// three of four playing tabs had no row). Empty with the switch off,
    /// with the tabs across the top, or with the sidebar as icons only.
    var players: [Tab] {
        guard prefs.showsPlayer, layout.sidebar, !layout.iconColumn, !sounding.isEmpty else { return [] }
        let shown = visibleTabIDs
        let all = tabs + parkedTabs
        return sounding.reversed().compactMap { id in
            guard !shown.contains(id), id != floating, !playerHolds.held(id) else { return nil }
            return all.first { $0.id == id && !$0.inPictureInPicture }
        }
    }

    /// The newest of them.
    var player: Tab? { players.first }

    /// A tab from the player, wherever it is: its space comes on screen
    /// first when it was left playing in another.
    func goToPlayer(_ tab: Tab) {
        if !tabs.contains(where: { $0.id == tab.id }),
           let space = parked.first(where: { $0.value.tabs.contains { $0.id == tab.id } })?.key {
            switchSpace(to: space)
        }
        guard let tab = tabs.first(where: { $0.id == tab.id }) else { return }
        select(tab)
    }

    /// A tab's sound started or stopped, or the player paused it or let it
    /// go. Started, it is the newest; quiet and not paused from the player,
    /// nor on its way to another track, it has nothing to show.
    func heard(_ tab: Tab, noisy: Bool, stilled: Bool) {
        if noisy {
            guard sounding.last != tab.id else { return }
            sounding.removeAll { $0 == tab.id }
            sounding.append(tab.id)
        } else if !stilled, !tab.track.skipping {
            sounding.removeAll { $0 == tab.id }
        }
    }
}

/// The row itself, above the doors at the foot of the sidebar. A card's
/// hairline rather than a tab's ground, so it never reads as one more tab.
struct PlayerRow: View {
    @Environment(\.greys) private var greys
    @ObservedObject var browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    @ObservedObject var prefs: Preferences
    @ObservedObject var tab: Tab
    /// What its page says it plays (PlayerTrack.swift).
    @ObservedObject private var track: PlayerTrack

    @State private var hovering = false
    /// Each row's answer to the pointer, on a test run.
    static var hovers: [Tab.ID: (Bool) -> Void] = [:]

    init(browser: Browser, prefs: Preferences, tab: Tab) {
        self.browser = browser
        self.prefs = prefs
        self.tab = tab
        track = tab.track
    }

    var body: some View {
        HStack(spacing: 8) {
            Mark(icon: track.art ?? tab.icon, letter: tab.monogram, size: prefs.roomyTabs ? 17 : 15)
            line
                .font(.system(size: prefs.sideTitle))
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityLabel(track.now.artist.isEmpty ? title : "\(title), \(track.now.artist)")
                // The buttons are there only under the pointer.
                .accessibilityActions {
                    ForEach(Playing.Step.allCases.filter(track.now.takes.contains), id: \.self) { step in
                        Button(step.label) { track.press(step) }
                    }
                }
            Spacer(minLength: 0)
            // The one at the end is where it is at rest: the pointer comes
            // over it from the page, and a click meant for the pause would
            // have landed on what had come in its place. The rest come in
            // beside it, over the end of the title.
            if tab.stilled && hovering {
                // Paused from here and not wanted again: the row goes until
                // the tab plays again.
                PlayerButton(symbol: "xmark", help: "Put Away") { track.putAway() }
                    .transition(.opacity)
            }
            if hovering {
                ForEach(PlayerRow.steps(track.now.takes, in: layout.columnWidth - 2 * Metrics.sideInset), id: \.self) { step in
                    PlayerButton(symbol: step.symbol, help: step.label) { track.press(step) }
                        .transition(.opacity)
                }
            }
            PlayerButton(symbol: tab.stilled ? "play.fill" : "pause.fill", help: tab.stilled ? "Play" : "Pause") {
                if tab.stilled { tab.playAgain() } else { tab.still() }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 7)
        .frame(height: layout.sideRow)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering ? greys.hover : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        // The buttons take their own clicks; the rest of the row is the way
        // to the tab.
        .pressed { browser.goToPlayer(tab) }
        .onHover { hovering = $0 }
        .help("Go to the tab")
        .animation(Motion.quick, value: hovering)
        .animation(Motion.quick, value: tab.stilled)
        // Read as the row comes, and again when the tab gives a sign of
        // another track. The page's own word comes by itself.
        .onAppear {
            track.shown()
            // A hidden probe has no pointer (bench `player`, "hover").
            if Store.testing { PlayerRow.hovers[tab.id] = { hovering = $0 } }
        }
        .onDisappear {
            track.gone()
            if Store.testing { PlayerRow.hovers[tab.id] = nil }
        }
        .onChange(of: tab.title) { track.read() }
        .onChange(of: tab.noisy) { track.read() }
    }

    private var title: String { track.now.title.isEmpty ? tab.label : track.now.title }

    /// The title, and the artist after it, quieter: one line, so in a narrow
    /// column the artist is what is cut first.
    private var line: Text {
        let artist = track.now.artist
        guard !artist.isEmpty else {
            return Text(verbatim: title).foregroundStyle(hovering ? Palette.ink : Palette.muted)
        }
        return Text(verbatim: title).foregroundStyle(Palette.ink) + Text(verbatim: "  " + artist).foregroundStyle(greys.muted)
    }

    /// The buttons there is room for in a row this wide, of those the page
    /// takes, with some of the title still there to read: in a narrow column
    /// Previous goes first, then Next. The same playing and paused, with room
    /// for the cross either way: it came where Next had been, under a pointer
    /// on its way there.
    static func steps(_ takes: Set<Playing.Step>, in width: CGFloat) -> [Playing.Step] {
        // The icon, the ends and the gaps, the pause and the cross; each
        // button more is 15 wide and a gap.
        let title = width - 73 - 23
        let most = max(0, Int((title - 40) / 23))
        let wanted = [Playing.Step.nexttrack, .previoustrack].filter(takes.contains).prefix(most)
        return Playing.Step.allCases.filter(wanted.contains)
    }
}

/// One of the row's buttons, drawn as the tab's speaker is: a symbol, with
/// the cross's faint disc behind it under the pointer.
private struct PlayerButton: View {
    let symbol: String
    let help: String
    let act: () -> Void

    var body: some View {
        IconButton(symbol, label: help, glyph: 8, weight: .semibold, size: 15, hit: 22, round: true, wash: Palette.fill, action: act)
    }
}
