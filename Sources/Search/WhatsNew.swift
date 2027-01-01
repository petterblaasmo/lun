import SwiftUI

// What's new, once, after an update.
//
// The first time a newer version opens, lunbrowser.com/changelog opens by
// itself in a tab behind the one you are on, at that version, with a line at
// the foot of the page naming it once, and doesn't come back for it. Not
// after a fresh install: the welcome is for that. The page is asked for
// first: offline, or before the site has the version (it is written after
// the release is out), nothing opens and the next launch asks again.
//
// Search › What's New…, the About window's button and Settings › About ›
// What's new open the same page.
//
// The page is written from `releases` below (lunbrowser.com's
// scripts/changelog.mjs reads this file as it stands, with CHANGELOG.md and
// the paintings in WhatsNew/ at the checkout's root): a release fills in its
// own entry, its headline, lead, painting, three features and the "And
// more." line. Keep `static let releases: [Release] = [` and the labels as
// they are, for the site to read them.

enum WhatsNew {
    /// A picture in WhatsNew/, one for a light window and one for a dark.
    struct Picture {
        let light: String
        let dark: String

        func name(dark: Bool) -> String { dark ? self.dark : light }
    }

    /// What a feature's pill opened, from when its entry was a card in the
    /// window. Kept with the entries as they were written; nothing reads it.
    enum Opening: Equatable {
        /// The space's Colour… popover, as the space's menu opens it.
        case spaceColour
        /// Settings, at the page with this row (SettingsIndex's id).
        case settings(String)
    }

    /// The pill at the end of a feature's row, from when the entry was a
    /// card. Each says which row of Settings it stands for, so a pill is
    /// only ever written for a choice Settings still has.
    enum Action {
        /// The same switch as in Settings. "Turn on"; once on, the pill
        /// says so, and a second press turns it off again. Read and set
        /// on the main actor, where the preferences live.
        case turnOn(row: String, get: @MainActor (Preferences) -> Bool, set: @MainActor (Preferences, Bool) -> Void)
        /// Where the feature is chosen, under a word of its own.
        case open(String, row: String, Opening)

        var row: String {
            switch self {
            case .turnOn(let row, _, _), .open(_, let row, _): return row
            }
        }
    }

    /// One of a release's few things worth knowing.
    struct Feature {
        /// An SF Symbol for it, as its menu item or Settings row has one.
        let symbol: String
        let title: String
        /// The keys that do it, drawn as keycaps before `line`.
        var keys: [String] = []
        let line: String
        var action: Action? = nil
    }

    /// A version, and what its card says.
    struct Release {
        let version: String
        /// When it came out, as its painting's pill says it; 0.1.0 has none.
        var date: String? = nil
        var headline = ""
        var lead = ""
        /// One of the site's paintings, in WhatsNew/ at the checkout's root.
        var painting = ""
        /// The headline feature as Lun draws it, floating on the painting.
        /// Without one, the painting carries the version and its date.
        var hero: Picture? = nil
        var features: [Feature] = []
        /// After "And more.": each a few words, the full stop added.
        var more: [String] = []

        /// Whether there is anything for its card to say.
        var says: Bool { !headline.isEmpty }
    }

    /// Newest first: the card opens on the first and ‹ goes down the list.
    static let releases: [Release] = [
        Release(
            version: "0.7.6",
            date: "1 January",
            headline: "Agents that need you less.",
            lead: "Allow a coding agent once and for good. It finds the right space, shows only there, and signs in without seeing your password.",
            painting: "balke-moonlight-900.webp",
            features: [
                Feature(symbol: "checkmark.shield", title: "Always Allow", line: "Lun asks about an agent once, until you remove it in Settings"),
                Feature(symbol: "square.stack", title: "The right space", line: "Where you're signed in, and your other spaces stay quiet"),
                Feature(symbol: "key", title: "Saved passwords", line: "An agent can sign in with one, but never sees it"),
            ],
            more: ["Esc, ⌘W or another tab takes you back from an agent's page", "Agents keep files in Downloads, in Lun Agents"]
        ),
        Release(
            version: "0.7.5",
            date: "31 December",
            headline: "Move a space, sign-ins and all.",
            lead: "Give a space to another profile, or make it one of its own. Its tabs, pins, sign-ins and history come along.",
            painting: "hertervig-coast-900.webp",
            features: [
                Feature(symbol: "person.crop.square", title: "Move to Profile", line: "Right-click a space that has sign-ins of its own"),
                Feature(symbol: "arrow.clockwise", title: "Pull to reload", line: "On macOS 27, pull a page down past its top"),
                Feature(symbol: "text.magnifyingglass", title: "More of a page", line: "On macOS 27, find and saved passwords reach further in"),
            ],
            more: ["Undo puts a moved space back", "Syncing through a folder is gone, and your files are kept"]
        ),
        Release(
            version: "0.7.4",
            date: "30 December",
            headline: "Pins and spaces stay put.",
            lead: "A pin stays where you let it go, and one you keep in every space stays in front as you change space.",
            painting: "dahl-birch-900.webp",
            features: [
                Feature(symbol: "pin", title: "Pinned tabs", line: "Out of a folder or in among your favourites, where you drop them"),
                Feature(symbol: "square.stack.3d.up", title: "A pin in every space", line: "Stays in front when you change space"),
                Feature(symbol: "circle.fill", title: "Tab groups", line: "A dot in their colour, where a folder has its icon"),
            ],
            more: ["⌘W closes a tab in a group at once", "Ad lists kept fresh every week", "What's New opens behind your tab",
                   "New spaces and profiles say what each keeps to itself"]
        ),
        Release(
            version: "0.7.3",
            date: "30 December",
            headline: "Arc's spaces, found again.",
            lead: "For some, importing from Arc brought one empty space. Now the real ones come, with their pins, folders and tabs.",
            painting: "baade-clouds-900.webp",
            features: [
                Feature(symbol: "square.stack", title: "Import from Arc", line: "Finds your spaces past an empty one Arc left behind"),
                Feature(symbol: "arrow.clockwise", title: "Only an empty space came?", line: "Choose File › Import from Another Browser… again"),
                Feature(symbol: "doc", title: "Very large sidebars", line: "Come over whole"),
            ],
            more: ["What came over before isn't added twice"]
        ),
        Release(
            version: "0.7.2",
            date: "30 December",
            headline: "Calls that come with you.",
            lead: "Leave the tab of a video call, and the person you're talking to comes along in Lun's little window.",
            painting: "eckersberg-sunset-900.webp",
            features: [
                Feature(symbol: "video", title: "Video calls", line: "With buttons for your microphone and camera"),
                Feature(symbol: "slider.horizontal.below.rectangle", title: "The floating video", line: "Click or drag its line to go anywhere in it"),
                Feature(symbol: "hand.tap", title: "Force click a link", line: "Peek at it, as Shift-click does"),
            ],
            more: ["Move the window by a site's own header"]
        ),
        Release(
            version: "0.7.1",
            date: "30 December",
            headline: "Sites and extensions, fixed.",
            lead: "A click on a video player no longer opens ads, Vimium finds what you type, and ChatGPT's copy buttons copy.",
            painting: "kielland-peat-900.webp",
            features: [
                Feature(symbol: "shield", title: "Video players", line: "A click opens no ad tabs"),
                Feature(symbol: "puzzlepiece.extension", title: "Extensions", line: "Vimium's find works, and a closed popup counts as closed"),
                Feature(symbol: "doc.on.doc", title: "Copy buttons", line: "Work when they answer a moment late"),
            ],
            more: ["Safe Links go to the right space", "No empty files in Downloads"]
        ),
        Release(
            version: "0.7.0",
            date: "29 December",
            headline: "All your tabs, one pinch away.",
            lead: "Pinch in, and the page shrinks into its card among your tabs. Far more ads are blocked, and a deleted space can come back.",
            painting: "balke-vardohus-900.webp",
            features: [
                Feature(symbol: "rectangle.split.1x2", title: "Split View", line: "Pages one above the other, too"),
                Feature(symbol: "shield", title: "Block ads and trackers", line: "Now with EasyList and EasyPrivacy"),
                Feature(symbol: "clock.arrow.circlepath", title: "Bring Back a Space", line: "For a week after you delete it, in the File menu"),
            ],
            more: ["A year of history", "Mute a whole site", "Watch part of a page for changes", "Arc's spaces, tabs and Boosts come along", "18% smaller to download"]
        ),
        Release(
            version: "0.6.14",
            date: "27 December",
            headline: "Say it on the page.",
            lead: "Click anything on a page and write what you want changed. Your coding agent gets every note with your next message.",
            painting: "baade-winter-900.webp",
            features: [
                Feature(symbol: "plus.bubble", title: "Notes for your agent", keys: ["⌃", "⌥", "⌘", "N"], line: ", or right-click what you mean"),
                Feature(symbol: "rectangle.split.2x1", title: "Compare", line: "Your dev page, before and after the agent"),
                Feature(symbol: "bolt", title: "Faster agents", line: "An answer as soon as the page is done"),
            ],
            more: ["Asks beside the button it submits with", "A page you take over fills the window", "One line for Developer Mode and agents"]
        ),
        Release(
            version: "0.6.13",
            date: "25 December",
            headline: "Play stays with your video.",
            lead: "Look at another app for a moment, and Play/Pause still resumes the video you paused in Lun, not Apple Music.",
            painting: "skredsvig-snow-900.webp",
            features: [
                Feature(symbol: "playpause", title: "Play/Pause", line: "Stays with a paused video for ten seconds away"),
                Feature(symbol: "hammer", title: "Developer Mode's hammer", line: "Opens Developer Tools, if you've installed them"),
                Feature(symbol: "macwindow", title: "Web Inspector", line: "No longer comes back by itself"),
            ],
            more: ["Developer Tools 1.4"]
        ),
        Release(
            version: "0.6.12",
            date: "24 December",
            headline: "Your words stay put.",
            lead: "What you type in the address field stays where you typed it. A sidebar bookmark goes to the tab it already has open.",
            painting: "gude-inlet-900.webp",
            features: [
                Feature(symbol: "character.cursor.ibeam", title: "Address field", line: "Words and picks stay in the field they're from"),
                Feature(symbol: "bookmark", title: "Sidebar bookmarks", line: "Go to the open tab, not another one"),
                Feature(symbol: "circle.lefthalf.filled", title: "Toggle Dark Mode", line: "In the View menu and the address field"),
            ],
            more: ["iCloud bookmarks merged one by one", "The next folded folder's tabs show as well"]
        ),
        Release(
            version: "0.6.11",
            date: "24 December",
            headline: "Downloads that finish.",
            lead: "A download that failed resumes or retries as one file. What you write on a darkened site keeps its own colours.",
            painting: "balke-stetind-900.jpg",
            features: [
                Feature(symbol: "arrow.clockwise", title: "Failed downloads", line: "Resume or Retry, with no second file"),
                Feature(symbol: "folder", title: "Choosing a folder", line: "Asked for again if the server hung up"),
                Feature(symbol: "paintbrush", title: "Darkened sites", line: "Text keeps the site's colours, in an email too"),
            ],
            more: ["Pictures copied from a darkened site as they are"]
        ),
        Release(
            version: "0.6.10",
            date: "23 December",
            headline: "Room for the sidebar.",
            lead: "The page can make room for the sidebar at the window's edge. After an update, what's new opens by itself.",
            painting: "hertervig-borgoya-900.webp",
            features: [
                Feature(symbol: "sidebar.left", title: "Page makes room", line: "The sidebar beside the page, not over it"),
                Feature(symbol: "gearshape", title: "Your choice", line: "Settings › Appearance › Tabs, off at first"),
                Feature(symbol: "sparkles", title: "What's new", line: "Opens by itself after an update"),
            ],
            more: ["A smaller app, without the paintings"]
        ),
        Release(
            version: "0.6.9",
            date: "23 December",
            headline: "An address bar in colour.",
            lead: "The address bar can take the page's colour. The sidebar is over the page again, and 1Password unlocks in more places.",
            painting: "astrup-moonlight-900.webp",
            features: [
                Feature(symbol: "paintpalette", title: "Address bar", line: "In the page's colour",
                        action: .open("Choose", row: "address.shown", .settings("address.shown"))),
                Feature(symbol: "sidebar.left", title: "Sidebar at the edge", line: "Over the page again"),
                Feature(symbol: "key", title: "1Password", line: "In Peek and small windows too"),
            ],
            more: ["Bookmarks scroll with your tabs", "A dark layer for Glass", "Agents of one name told apart"]
        ),
        Release(
            version: "0.6.8",
            date: "21 December",
            headline: "The sidebar makes room.",
            lead: "At the window's edge the sidebar comes out beside the page. Claude's live tabs have your extensions and logins.",
            painting: "kittelsen-sledge-900.webp",
            features: [
                Feature(symbol: "sidebar.left", title: "Sidebar at the edge", line: "Beside the page, not over it"),
                Feature(symbol: "keyboard", title: "Then ⌘S", line: "Keeps it where it is"),
                Feature(symbol: "puzzlepiece.extension", title: "Claude's live tabs", line: "Your extensions and logins"),
            ],
            more: ["Tabs on top still come out over the page"]
        ),
        Release(
            version: "0.6.7",
            date: "21 December",
            headline: "Split View in every space.",
            lead: "A pinned Split View can be kept in every space, with its pane sizes. Settings in a tab is wider on a large window.",
            painting: "thaulow-night-900.webp",
            features: [
                Feature(symbol: "rectangle.split.2x1", title: "Split View everywhere", line: "Keep in Every Space on its pin"),
                Feature(symbol: "arrow.left.and.right", title: "Pane sizes", line: "The same in every space"),
                Feature(symbol: "gearshape", title: "Settings in a tab", line: "Wider on a large window"),
            ],
            more: ["Only in This Space takes both pages back"]
        ),
        Release(
            version: "0.6.6",
            date: "21 December",
            headline: "Extensions for each profile.",
            lead: "Each profile keeps its own extensions, signed in to its own accounts. A website in the side panel is spared its ads.",
            painting: "munthe-evening-900.webp",
            features: [
                Feature(symbol: "person.2", title: "Extensions per profile", line: "Each with its own settings"),
                Feature(symbol: "shield.lefthalf.filled", title: "The side panel", line: "Ads blocked there too"),
                Feature(symbol: "key", title: "pCloud Pass", line: "Fills the login you pick"),
            ],
            more: ["A deleted profile's extensions go with it"]
        ),
        Release(
            version: "0.6.5",
            date: "19 December",
            headline: "A proxy for each space.",
            lead: "Each space can send its pages through a proxy of its own. A button's click may open another site's tab again.",
            painting: "ekenaes-laundry-900.webp",
            features: [
                Feature(symbol: "network", title: "Proxy per space", line: "In the space's menu"),
                Feature(symbol: "hand.tap", title: "Pop-ups", line: "A button's click opens them"),
                Feature(symbol: "speaker.wave.2", title: "Sound", line: "Back on sites that mirror mute"),
            ],
            more: ["Picture in Picture when a window leaves the screen", "http:// when a site has no https"]
        ),
        Release(
            version: "0.6.4",
            date: "19 December",
            headline: "Extensions that hold.",
            lead: "1Password's worker no longer crashes and starts again on older macOS. A website in the side panel wears its Boost.",
            painting: "wentzel-evening-900.webp",
            features: [
                Feature(symbol: "key", title: "1Password", line: "Its worker stays up"),
                Feature(symbol: "sidebar.right", title: "The side panel", line: "A site's Boost there too"),
                Feature(symbol: "puzzlepiece.extension", title: "Extension settings", line: "Kept after a reinstall"),
            ],
            more: ["Bitwarden and other apps found beside more browsers"]
        ),
        Release(
            version: "0.6.3",
            date: "18 December",
            headline: "Where you are, and what it is.",
            lead: "The address field says the page's name beside its site. Close the last tab, and only the floating field is left.",
            painting: "borgen-evening-900.webp",
            features: [
                Feature(symbol: "character.cursor.ibeam", title: "The address field", line: "The page's name beside its site"),
                Feature(symbol: "plus.square.on.square", title: "The floating new tab", line: "No New Tab row beside it"),
                Feature(symbol: "macwindow.on.rectangle", title: "Little Lun", line: "⇧⌘O opens its spaces"),
            ],
            more: ["Lighter resizing with many tabs"]
        ),
        Release(
            version: "0.6.2",
            date: "17 December",
            headline: "Dark pages, all the way in.",
            lead: "Darken a site, and what it embeds goes dark with it. Zotero Connector saves articles whole, with their PDF.",
            painting: "sohlberg-akershus-900.webp",
            features: [
                Feature(symbol: "moon", title: "Darkened sites", line: "Comments and forms go dark too"),
                Feature(symbol: "text.book.closed", title: "Zotero Connector", line: "Articles come with their PDF"),
                Feature(symbol: "folder", title: "The save panel", line: "Opens in the folder you last used"),
            ],
            more: ["Your last folder, after a relaunch too"]
        ),
        Release(
            version: "0.6.1",
            date: "17 December",
            headline: "Your spaces, by their icons.",
            lead: "Each space shows its icon under the sidebar, easy to find at a glance. A small window keeps its keys to itself.",
            painting: "kittelsen-road-900.webp",
            features: [
                Feature(symbol: "square.grid.2x2", title: "Icons for spaces", line: "The one you're in wears its colour"),
                Feature(symbol: "macwindow.on.rectangle", title: "Small windows", line: "⇧⌘W closes only the small one"),
                Feature(symbol: "square.and.pencil", title: "Half-filled forms", line: "Lun asks before a move loses one"),
            ],
            more: ["Paste and Go in small windows", "One question for many tabs"]
        ),
        Release(
            version: "0.6.0",
            date: "16 December",
            headline: "The Library, a swipe away.",
            lead: "Swipe past your first space for bookmarks, downloads and pictures. Copy a tab as you drag it, and take a split back.",
            painting: "astrup-kollen-900.webp",
            features: [
                Feature(symbol: "sidebar.left", title: "A smoother sidebar", line: "The page moves along on ⌘S"),
                Feature(symbol: "plus.square.on.square", title: "Copy a tab or group", line: "Hold ⌥ as you drop it"),
                Feature(symbol: "arrow.uturn.backward", title: "Undo a split", line: "⌘Z, and every tab stays open"),
            ],
            more: ["Brave's current bookmarks", "Addresses with æ, ø and å", "Voice search on pages"]
        ),
        Release(
            version: "0.5.3",
            date: "16 December",
            headline: "Sign-ins that keep up.",
            lead: "The right account as you type, and extensions that take less memory, block more and keep their downloads' names.",
            painting: "backer-blue-900.webp",
            features: [
                Feature(symbol: "person.text.rectangle", title: "Accounts as you type", line: "Only those that match"),
                Feature(symbol: "puzzlepiece.extension", title: "Better extensions", line: "Bitwarden, uBlock Origin Lite"),
                Feature(symbol: "gauge.with.needle", title: "Video Speed Controller", line: "On videos that load later"),
            ],
            more: ["Extensions' downloads keep their names", "Less memory in long-open pages"]
        ),
        Release(
            version: "0.5.2",
            date: "16 December",
            headline: "Stuck pages come back.",
            lead: "Reload revives a page that stopped answering, crashed peeks load again, and ⌘Q asks before quitting.",
            painting: "balke-lighthouse-900.webp",
            features: [
                Feature(symbol: "arrow.clockwise", title: "Reload a stuck page", line: "It starts afresh"),
                Feature(symbol: "power", title: "Quit asks first", line: "No more stray ⌘Q"),
                Feature(symbol: "video", title: "Calls keep going", line: "Through a calendar's alert"),
            ],
            more: ["⌘T brings back a minimised window", "PDFs fit the window", "Spaces stay when one's last tab closes"]
        ),
        Release(
            version: "0.5.1",
            date: "14 December",
            headline: "A Library, and no history kept.",
            lead: "Downloads, pictures and archived tabs in one Library, a history you can stop keeping, and CSS for every site.",
            painting: "backer-lamplight-900.webp",
            features: [
                Feature(symbol: "photo.on.rectangle", title: "Library", line: "Media, downloads, archived tabs"),
                Feature(symbol: "clock.badge.xmark", title: "Keep no history", line: "And stay signed in"),
                Feature(symbol: "paintbrush", title: "CSS for every site", line: "In Boost's Code"),
            ],
            more: ["Open a link in a profile from a script"]
        ),
        Release(
            version: "0.5.0",
            date: "14 December",
            headline: "Groups put away, folders moved.",
            lead: "Put a tab group away and bring it back later, move a pin folder to another space, and see where a dragged group lands.",
            painting: "munch-winter-900.webp",
            features: [
                Feature(symbol: "tray.and.arrow.down", title: "Put groups away", line: "Back from Put-Away Groups"),
                Feature(symbol: "folder", title: "Folders between spaces", line: "Move Folder to Space"),
                Feature(symbol: "hand.tap", title: "Three-finger tap", line: "Closes the tab under it"),
            ],
            more: ["A line where a dragged group lands", "Manage Profiles…", "⌘K goes to the page first"]
        ),
        Release(
            version: "0.4.11",
            date: "13 December",
            headline: "Signed in, wherever the box is.",
            lead: "Passwords are offered in a same-site sign-in frame, extension managers switch extensions, and big source maps load quietly.",
            painting: "fearnley-winter-900.webp",
            features: [
                Feature(symbol: "key", title: "Sign-in frames", line: "Suggestions on App Store Connect"),
                Feature(symbol: "puzzlepiece.extension", title: "Extension managers", line: "Switch extensions on and off"),
                Feature(symbol: "curlybraces", title: "Big source maps", line: "Read without stalling Lun"),
            ],
            more: ["Fills only the frame it came from", "A fetched source map loads"]
        ),
        Release(
            version: "0.4.10",
            date: "13 December",
            headline: "The video comes with you.",
            lead: "Videos in embedded players float too, to another tab or another Lun window, and YouTube's sponsored rows are gone.",
            painting: "dahl-sognefjord-900.webp",
            features: [
                Feature(symbol: "pip", title: "Embeds float too", keys: ["⇧", "⌘", "P"], line: "for any video on the page"),
                Feature(symbol: "macwindow.on.rectangle", title: "Across windows", line: "Floats on leaving the window"),
                Feature(symbol: "nosign", title: "Fewer YouTube ads", line: "Sponsored rows hidden"),
            ],
            more: ["Discord's video floats alone", "A floating window when PiP is refused"]
        ),
        Release(
            version: "0.4.9",
            date: "11 December",
            headline: "See what you're closing.",
            lead: "The tab steps back when you point at its ×, pages that hold gigabytes sleep sooner, and bookmark menus stay open.",
            painting: "thaulow-river-900.webp",
            features: [
                Feature(symbol: "xmark.square", title: "A key under the ×", line: "And an × on every icon"),
                Feature(symbol: "memorychip", title: "Heavy pages let go", line: "Asleep after five minutes unseen"),
                Feature(symbol: "bookmark", title: "Menus that stay open", keys: ["⌘"], line: "click opens one after another"),
            ],
            more: ["A fix for quitting on macOS 26", "Larger back and forward", "Calmer Liquid Glass", "History menus from the keys"]
        ),
        Release(
            version: "0.4.8",
            date: "10 December",
            headline: "Each account, its own count.",
            lead: "Two mail tabs no longer wear each other's unread count, a PDF saves whole, and Return opens the address you see.",
            painting: "thaulow-aker-900.jpg",
            features: [
                Feature(symbol: "envelope.badge", title: "Counts kept apart", line: "One for each profile's account"),
                Feature(symbol: "doc.text", title: "PDFs, saved whole", line: "Save Page As… gives every page"),
                Feature(symbol: "return", title: "Return, as shown", line: "The row's own address, www and all"),
            ],
            more: ["Video follows you across displays", "Bookmarks stay with the address", "Empty spaces swipe in cleanly", "Damaged files are set aside"]
        ),
        Release(
            version: "0.4.7",
            date: "10 December",
            headline: "Links open as they were sent.",
            lead: "Little Lun shows the page or says why not, unsubscribe links know who you are, and Copy Address takes every tab you picked.",
            painting: "nielsen-hvaler-900.jpg",
            features: [
                Feature(symbol: "macwindow", title: "Little Lun, not white", line: "The page, or why it isn't there"),
                Feature(symbol: "envelope.open", title: "Unsubscribe works", line: "The link keeps the ID it needs"),
                Feature(symbol: "doc.on.doc", title: "Copy picked tabs", line: "⇧⌘C takes them all, one to a line"),
            ],
            more: ["Window buttons stay with the address", "A PDF exports whole", "Extensions run once per page", "Clear History takes Recently Closed"]
        ),
        Release(
            version: "0.4.6",
            date: "9 December",
            headline: "Exactly what you typed.",
            lead: "⌘Return in ⌘T's field opens just what it says, a Meet call is one click away again, and Vimium and Backpack do their work.",
            painting: "sohlberg-roros-900.jpg",
            features: [
                Feature(symbol: "return", title: "⌘Return, as typed", line: "No suggestion taken, in a new tab"),
                Feature(symbol: "pip.exit", title: "Back to the call", line: "A button on Meet's mini window"),
                Feature(symbol: "puzzlepiece.extension", title: "Vimium and Backpack", line: "yy copies, and Connect is answered"),
            ],
            more: ["A launch fix for macOS 14", "No tab numbers in screenshots", "⇧⌘B takes the field's address", "Groups kept in every window"]
        ),
        Release(
            version: "0.4.5",
            date: "9 December",
            headline: "Downloads, a rest away.",
            lead: "Rest the pointer on the downloads button to see them, take your history with you, and make a space from the + beside the others.",
            painting: "jorde-christmas-900.jpg",
            features: [
                Feature(symbol: "arrow.down.circle", title: "Downloads on hover", line: "Rest on the button, as Arc's shelf"),
                Feature(symbol: "clock.arrow.circlepath", title: "Export History", line: "Saved as Safari's history file"),
                Feature(symbol: "plus.circle", title: "A + for spaces", line: "Right after the last space"),
            ],
            more: ["New Tab first in ⌘T", "Reopen on a right-click", "Clear Site Data and Reload", "Order spaces in Settings", "Folders fold smoothly", "LastPass stays signed in"]
        ),
        Release(
            version: "0.4.4",
            date: "9 December",
            headline: "Thousands of pins, no waiting.",
            lead: "A big Arc import no longer holds Lun up, Reload reloads the tabs you picked, and a darkened Google Sheet takes edits again.",
            painting: "hansteen-snow-900.jpg",
            features: [
                Feature(symbol: "pin", title: "Thousands of pins", line: "A space of them switches in under a second"),
                Feature(symbol: "arrow.clockwise", title: "Reload what you picked", line: "Tabs picked with ⌘-click, in place"),
                Feature(symbol: "tablecells", title: "Sheets, darkened", line: "Cells take edits again with ⇧⌘D"),
            ],
            more: ["Claude in Chrome keeps its tab group", "A script's tab signs in as its window", "No grey frame as a space lands", "Renaming a New Tab site keeps its address"]
        ),
        Release(
            version: "0.4.3",
            date: "9 December",
            headline: "Agents, ready out of the box.",
            lead: "Claude Code gets Lun in every project, an agent can ask to turn agents on, and tabs you drag land where the gap shows.",
            painting: "munthe-snow-900.jpg",
            features: [
                Feature(symbol: "terminal", title: "Lun in every project", line: "One line installs Claude Code's plugin"),
                Feature(symbol: "arrow.up.arrow.down", title: "Smoother drags", line: "Rows land where their gap shows"),
                Feature(symbol: "bookmark", title: "Bookmark All Tabs", line: "The window's pages as a folder"),
            ],
            more: ["An agent can ask to turn agents on", "One Lun for agents that call at once", "No swipe disc over a panned canvas", "⌘S holds the page still", "Arc's renamed tabs keep their names", "Proton Pass's popup wakes its worker"]
        ),
        Release(
            version: "0.4.2",
            date: "8 December",
            headline: "Return goes where you meant.",
            lead: "The new tab field searches what you typed instead of guessing at a typo, and an agent's pages stay out of your way.",
            painting: "wentzel-thaw-900.jpg",
            features: [
                Feature(symbol: "magnifyingglass", title: "Your words first", line: "Smootify is Smootify, not Spotify"),
                Feature(symbol: "eye.slash", title: "Agents out of sight", line: "Their pages never cover your work"),
                Feature(symbol: "checklist", title: "Clear keeps your picks", line: "Tabs picked with ⌘-click stay"),
            ],
            more: ["Open tabs picked only on a clear match"]
        ),
        Release(
            version: "0.4.1",
            date: "7 December",
            headline: "Extensions that behave.",
            lead: "Extensions stop piling up memory and keep what you set, Vimium C works again, and Google Docs pastes without formatting.",
            painting: "sinding-reine-900.jpg",
            features: [
                Feature(symbol: "puzzlepiece.extension", title: "Lighter extensions", line: "No more gigabytes from an open extension page"),
                Feature(symbol: "keyboard", title: "Vimium C works again", line: "Link hints and keys on every page"),
                Feature(symbol: "doc.text", title: "Paste without formatting", line: "In Google Docs, and Paste from Markdown"),
            ],
            more: ["VisitMark keeps its colour", "Proton VPN gets to its sign-in", "Each profile's own Gmail count", "Renamed tabs come back with ⇧⌘T", "A shortcut for Add Page to Split View", "The agent's bar under the title bar"]
        ),
        Release(
            version: "0.4.0",
            date: "7 December",
            headline: "Your agent, in your window.",
            lead: "Watch a coding agent's pages in your own window, allow it once, and read in plain words what it did.",
            painting: "collett-mesna-900.jpg",
            features: [
                Feature(symbol: "macwindow", title: "Watched in your window", line: "Pick its page under its card"),
                Feature(symbol: "checkmark.shield", title: "Allowed once", line: "Remembered, and asked again if you say no"),
                Feature(symbol: "text.bubble", title: "Plain words", line: "What it does, and a short summary when done"),
            ],
            more: ["Quieter agent card, pill and Developer Mode line", "A count on the Dock icon when an agent needs you", "Coding agent settings on the General page", "The Agent Lab window is gone"]
        ),
        Release(
            version: "0.3.11",
            date: "7 December",
            headline: "Quicker clicks, smoother drags.",
            lead: "Tabs across the top switch as you press, dragging tabs is smoother, and auto-play gets Safari's three choices.",
            painting: "eckersberg-valley-900.jpg",
            features: [
                Feature(symbol: "hand.tap", title: "Tabs switch on press", line: "Across the top, the moment you click"),
                Feature(symbol: "arrow.up.arrow.down", title: "Smoother tab drags", line: "The column moves once, when you let go"),
                Feature(symbol: "play.slash", title: "Auto-play, three ways", line: "Allow all, stop sound, or never"),
            ],
            more: ["A quieter mark for dev sites", "The Agent Lab stays behind your windows"]
        ),
        Release(
            version: "0.3.10",
            date: "7 December",
            headline: "Type at once, stay in Lun.",
            lead: "Type right after ⌘T, links stay in Lun instead of a Safari web app, and Arc spaces import in Arc's order.",
            painting: "backer-einabu-900.jpg",
            features: [
                Feature(symbol: "keyboard", title: "Type after ⌘T", line: "No click first with the field in the middle"),
                Feature(symbol: "link", title: "Links stay in Lun", line: "Not handed to a Safari web app"),
                Feature(symbol: "square.and.arrow.down", title: "Arc spaces import right", line: "Pages and folders in Arc's order"),
            ],
            more: ["Arc pages land in their own folder"]
        ),
        Release(
            version: "0.3.9",
            date: "6 December",
            headline: "Empty spaces stay tidy.",
            lead: "Switching through spaces with no tabs no longer leaves an empty new tab behind in each one.",
            painting: "ulfsten-harbour-900.jpg",
            features: [
                Feature(symbol: "square.stack.3d.up.slash", title: "No pile of new tabs", line: "Empty spaces you pass keep none behind"),
                Feature(symbol: "plus.square", title: "Fresh when you come back", line: "An empty space opens on a new tab"),
                Feature(symbol: "character.cursor.ibeam", title: "Words you typed stay", line: "A new tab with a search in it is kept"),
            ],
            more: ["Pinned and split tabs untouched"]
        ),
        Release(
            version: "0.3.8",
            date: "6 December",
            headline: "Fewer ads, fewer questions.",
            lead: "A stray click no longer opens an ad tab, a trusted site opens its app without asking, and you can bookmark a page you aren't on.",
            painting: "gloersen-vagsli-900.jpg",
            features: [
                Feature(symbol: "hand.raised", title: "No pop-under ads", line: "A click on the page stays on the page"),
                Feature(symbol: "arrow.up.forward.app", title: "Always allow an app", line: "Meeting links open Zoom without asking"),
                Feature(symbol: "bookmark", title: "New Bookmark…", line: "Save an address you aren't on"),
            ],
            more: ["A Stop for each coding agent", "Agents say where they'll work"]
        ),
        Release(
            version: "0.3.7",
            date: "6 December",
            headline: "Quicker videos, lighter memory.",
            lead: "YouTube starts in seconds with Shield on, extensions stop swelling Lun's memory, and folder sync stops stuttering.",
            painting: "baade-moonlight-900.jpg",
            features: [
                Feature(symbol: "play.rectangle", title: "Videos start", line: "No more black wait on YouTube with Shield"),
                Feature(symbol: "memorychip", title: "Lighter with extensions", line: "Ones for some sites stay small"),
                Feature(symbol: "arrow.triangle.2.circlepath", title: "Smooth sync", line: "No stutter after each change"),
            ],
            more: ["Glass on the ⌘L field and ⌃Tab", "No empty row in full screen"]
        ),
        Release(
            version: "0.3.6",
            date: "6 December",
            headline: "Steadier, with fewer snags.",
            lead: "iCloud signs in with Hide My Email, Lun no longer quits on macOS 15, and the floating video stays on screen.",
            painting: "cappelen-holden-900.jpg",
            features: [
                Feature(symbol: "icloud", title: "iCloud signs in", line: "With a Hide My Email extension installed"),
                Feature(symbol: "checkmark.shield", title: "Steady on macOS 15", line: "No more quitting while switching tabs"),
                Feature(symbol: "pip", title: "Video stays put", line: "The floating video stops at the screen's edge"),
            ],
            more: ["No hang switching big spaces", "Extensions keep the microphone", "Pinned extensions with icons only",
                   "⌘Return in a tab's address", "⇧⌘J closes Downloads", "Always allow OpenCode"]
        ),
        Release(
            version: "0.3.5",
            date: "6 December",
            headline: "Who's watching, on the tab.",
            lead: "A tab using the camera or microphone says so and pauses either, tabs drag out into windows, and cards fill in.",
            painting: "kittelsen-sprite-900.jpg",
            features: [
                Feature(symbol: "video", title: "Camera and mic", line: "Marked on their tab, each to pause"),
                Feature(symbol: "macwindow.on.rectangle", title: "Drag a tab out", line: "Let go over the page for a window of its own"),
                Feature(symbol: "creditcard", title: "Saved cards", line: "Filled in after Touch ID, once turned on"),
            ],
            more: ["Your own page scripts", "Peek into folded pin folders", "A column down to 120", "A smoother mouse wheel",
                   "1Password stays connected", "Full screen on ProMotion"]
        ),
        Release(
            version: "0.3.4",
            date: "6 December",
            headline: "Your agent, in your tab.",
            lead: "A coding agent opening your dev server works in the tab you already have on it, signed in as you are, not a copy of its own.",
            painting: "heyerdahl-mill-900.jpg",
            features: [
                Feature(symbol: "hammer", title: "Your dev tab", line: "localhost opens in the tab you have"),
                Feature(symbol: "person.crop.circle", title: "Signed in", line: "Your session, not a blank copy"),
                Feature(symbol: "plus.square.on.square", title: "Its own", line: "Only when it asks for one"),
            ],
            more: ["localhost and 127.0.0.1 are one server", "lun check and lun shot keep their own tab"]
        ),
        Release(
            version: "0.3.3",
            date: "5 December",
            headline: "Watch your agent work.",
            lead: "A coding agent in your tabs says what it's doing, asks before it submits, and offers to close its tabs when it's done.",
            painting: "krohg-leiv-900.jpg",
            features: [
                Feature(symbol: "list.bullet.rectangle", title: "Agent line", line: "What it's doing, its steps, and Stop"),
                Feature(symbol: "hand.raised", title: "Ask first", line: "Nothing sent until you say Submit"),
                Feature(symbol: "rectangle.split.2x1", title: "Watch it", line: "Follow it, or keep its tab beside yours"),
            ],
            more: ["Its tabs grouped and closed in one go", "A summary of what it changed", "Where it acts, outlined", "A notification when it needs you"]
        ),
        Release(
            version: "0.3.2",
            date: "5 December",
            headline: "Your dev server, at home.",
            lead: "A localhost page gets the Agent Lab's status line: its errors and requests, a device to try it on, and a wait while it restarts.",
            painting: "backer-evening-900.jpg",
            features: [
                Feature(symbol: "hammer", title: "Status line", line: "Errors, requests and tools under the page"),
                Feature(symbol: "ladybug", title: "Problems", line: "Errors and failed requests, copied in a click"),
                Feature(symbol: "iphone", title: "Try it on", line: "A phone's size, dark, or a slow network"),
            ],
            more: ["Waits while the server restarts", "Recorded without an agent", "Records again after you come back", "What's New has more room"]
        ),
        Release(
            version: "0.3.1",
            date: "4 December",
            headline: "Diagrams, PDFs and more.",
            lead: "Markdown shows its Mermaid diagrams, a PDF gets a column of its pages, and history follows you between your Macs.",
            painting: "egedius-storm-900.jpg",
            features: [
                Feature(symbol: "flowchart", title: "Diagrams", line: "Mermaid in Markdown, in Lun's own greys"),
                Feature(symbol: "doc.richtext", title: "PDF pages", line: "Thumbnails and contents beside a PDF"),
                Feature(symbol: "icloud", title: "History in iCloud", line: "Places from your other Macs as you type"),
            ],
            more: ["Drag bookmarks along the bar", "Settings keeps your place", "Share a page as a QR code", "Full screen keeps the page still", "Agents work in your localhost tabs"]
        ),
        Release(
            version: "0.3.0",
            date: "4 December",
            headline: "Every tab at a glance.",
            lead: "Show All Tabs lays out every open tab in the space, and a folded folder keeps its open pins in view.",
            painting: "skredsvig-grez-900.jpg",
            features: [
                Feature(symbol: "square.grid.3x3", title: "Show All Tabs", keys: ["⇧", "⌘", "\\"], line: " shows every tab in the space"),
                Feature(symbol: "folder", title: "Folded folders", line: "Open pins stay in view under a folded folder"),
                Feature(symbol: "arrow.up.arrow.down", title: "By keys", line: "Arrows move, Return picks, Escape closes"),
            ],
            more: ["More than ten tabs scroll", "It opens on the tab you are on", "One live page per tab across windows", "⇧⌘S changes only this window"]
        ),
        Release(
            version: "0.2.2",
            date: "4 December",
            headline: "A browser for your agent.",
            lead: "Coding agents get the Agent Lab: a window on a display of its own, any screen size at true scale, and your keyboard left alone.",
            painting: "normann-fishing-village-900.jpg",
            features: [
                Feature(symbol: "macwindow", title: "Agent Lab", line: "Its own display, and never your keyboard or mouse"),
                Feature(symbol: "iphone", title: "Devices", line: "iPhone to 4K by name, shown at true scale"),
                Feature(symbol: "pin", title: "Keep Open", line: "A localhost hub that keeps its sign-ins"),
            ],
            more: ["Open Lun in a profile", "One Lun per data folder", "Agent files in a folder you pick", "The agent card rests when idle"]
        ),
        Release(
            version: "0.2.1",
            date: "4 December",
            headline: "Wi-Fi that asks you in.",
            lead: "A café's Wi-Fi shows its sign-in page, not a certificate warning, and Docs and Sheets go dark with the page.",
            painting: "munthe-courtyard-900.jpg",
            features: [
                Feature(symbol: "wifi", title: "Sign-in Wi-Fi",
                        line: "The network's sign-in page, not a certificate warning"),
                Feature(symbol: "circle.lefthalf.filled", title: "Darker Docs",
                        line: "Google Sheets and Docs darken with the page"),
                Feature(symbol: "trash", title: "Clear one site",
                        line: "Site Information empties one site's cookies and data"),
            ],
            more: ["Extensions can set the proxy", "Superhuman's web app opens"]
        ),
        Release(
            version: "0.2.0",
            date: "4 December",
            headline: "Every tab in ⌘K.",
            lead: "⌘K lists every open tab, a key a site takes is Lun's on a second press, and a tab moves by dropping it on a space.",
            painting: "werenskiold-september-900.jpg",
            features: [
                Feature(symbol: "magnifyingglass", title: "Search Tabs", keys: ["⌘", "K"],
                        line: " lists every open tab"),
                Feature(symbol: "keyboard", title: "Press again",
                        line: "A key a site took runs Lun's command on a second press"),
                Feature(symbol: "rectangle.stack", title: "Tabs to spaces",
                        line: "Drop a tab on a space's button; pins and folders in any order"),
            ],
            more: ["Escape stops a loading page", "⌘T keeps what you typed", "⌘-click Back for a new tab",
                   "One Pin in the tab's menu", "Agents see pages as shown"]
        ),
        Release(
            version: "0.1.13",
            date: "3 December",
            headline: "Profiles, side by side.",
            lead: "Swipe from one profile's space to the next in one slide, pages run faster, and iCloud keeps every space.",
            painting: "hertervig-tarn-900.jpg",
            features: [
                Feature(symbol: "arrow.left.arrow.right", title: "Across profiles",
                        line: "One slide to the next profile's space, and the window keeps its size"),
                Feature(symbol: "speedometer", title: "Faster pages",
                        line: "Speedometer 3.1 among them"),
                Feature(symbol: "icloud", title: "Sync with iCloud",
                        line: "Spaces and colours made on two Macs are both kept"),
            ],
            more: ["A new tab lets the Mac rest", "Videos stay in Lun's full screen", "The space menu opens at its button"]
        ),
        Release(
            version: "0.1.12",
            date: "3 December",
            headline: "Little Lun, for everyone.",
            lead: "Links from other apps open in Little Lun unless you turn it off, ⇧⌘D darkens a site, and Zen's tabs keep their spaces.",
            painting: "peterssen-summer-900.jpg",
            features: [
                Feature(symbol: "rectangle.on.rectangle", title: "Little Lun, on",
                        line: "Opens where you left it; turn it off in Settings › Browsing"),
                Feature(symbol: "moon", title: "Darken this site", keys: ["⇧", "⌘", "D"],
                        line: ", and again to let it go"),
                Feature(symbol: "square.and.arrow.down", title: "From Zen",
                        line: "Open tabs land in their own space, beside its pins"),
            ],
            more: ["A ✕ on the screen-sharing pill", "Copy Image Address on a linked picture", "Pins light up under the pointer",
                   "The page keeps still as you pull the column", "Site search kept apart by port"]
        ),
        Release(
            version: "0.1.11",
            date: "3 December",
            headline: "Little Lun.",
            lead: "Links from other apps can open in a little window, coding agents can use Lun, and you can pick from 37 app icons.",
            painting: "sohlberg-rondane-900.jpg",
            features: [
                Feature(symbol: "rectangle.on.rectangle", title: "Little Lun",
                        line: "A small window for links from other apps: Settings › Browsing"),
                Feature(symbol: "cursorarrow.rays", title: "Coding agents",
                        line: "Claude Code, Codex and others browse and test in tabs of their own"),
                Feature(symbol: "dock.rectangle", title: "App icons",
                        line: "37 to choose from in Settings › Appearance"),
            ],
            more: ["Links stay in your full-screen window", "MetaMask gets past loading", "A tab dragged into the pins stays put",
                   "Extension rules stay in their tab", "Allow all sites from an extension's page"]
        ),
        Release(
            version: "0.1.10",
            date: "2 December",
            headline: "Passkeys, asked for.",
            lead: "Lun asks the Mac for its passkeys from Settings, adds one even where a site asks for proof, and ⌘R reloads Google Sheets.",
            painting: "kittelsen-soria-900.jpg",
            features: [
                Feature(symbol: "person.badge.key", title: "This Mac's passkeys",
                        line: "Allow them once in Privacy & Passwords; mathjobs.org and the like work too"),
                Feature(symbol: "arrow.clockwise", title: "Reload", keys: ["⌘", "R"],
                        line: ", even in Google Sheets"),
                Feature(symbol: "speaker.slash", title: "Quiet when you close",
                        line: "Closing the last window stops the sound in its tabs"),
            ],
            more: ["A paused player keeps its place", "Smoother scrolling on power", "A sharper Peek",
                   "⇧Return finds backwards", "Pin every picked tab", "⌘V in Settings"]
        ),
        Release(
            version: "0.1.9",
            date: "2 December",
            headline: "Stay signed in.",
            lead: "Sites keep you signed in after you quit, a playlist behind goes on by itself, and the address field shows only what you need.",
            painting: "thaulow-simoa-900.jpg",
            features: [
                Feature(symbol: "person.badge.key", title: "Signed in, still",
                        line: "After you quit Lun, after a crash and when a tab wakes from sleep"),
                Feature(symbol: "play.rectangle", title: "Playlists play on",
                        line: "In a tab behind, or with Lun behind another app"),
                Feature(symbol: "link", title: "A quieter address field",
                        line: "Site controls and extensions appear when you point at it"),
            ],
            more: ["Hot key apps keep working after a password", "Teams' Shared tab", "Meet with Lun covered",
                   "Missed updates, listed", "No pile of Bitwarden helpers"]
        ),
        Release(
            version: "0.1.8",
            date: "1 December",
            headline: "Make any site yours.",
            lead: "Boost recolours a site, makes it dark, changes its type or hides what's in the way, and keeps it for that site.",
            painting: "astrup-midsummer-900.jpg",
            features: [
                Feature(symbol: "paintbrush", title: "Boost", keys: ["⌥", "⌘", "B"],
                        line: ", or Boost in the site's controls"),
                Feature(symbol: "arrow.up.forward.app", title: "Links from other apps",
                        line: "Always show their page, with Lun hidden, in full screen or on another desktop"),
                Feature(symbol: "macwindow", title: "Lun's own pages",
                        line: "History, Downloads and Lun's questions look like Settings"),
            ],
            more: ["Pins stay in their space", "A smoother colour picker", "Sleeping tabs look awake",
                   "No stray New Tab", "Site icons in History and Downloads", "Translate, redrawn"]
        ),
        Release(
            version: "0.1.7",
            date: "1 December",
            headline: "Fewer settings, better ones.",
            lead: "Settings opens on the few choices that matter, with your space's colour first. Lun decides the rest.",
            painting: "fearnley-labro-900.jpg",
            features: [
                Feature(symbol: "paintpalette", title: "Your space's colour, in Settings",
                        line: "Colour, strength and grain on Appearance, with or without Spaces",
                        action: .open("Choose", row: "space.colour", .spaceColour)),
                Feature(symbol: "rectangle.bottomthird.inset.filled", title: "A calmer column foot",
                        line: "Bookmarks on the left, your spaces in the middle, Downloads on the right"),
                Feature(symbol: "puzzlepiece.extension", title: "Extensions by the address",
                        line: "Pinned extensions and the puzzle sit beside the address, as in Arc"),
            ],
            more: ["Address and bookmarks bars, one choice each", "An icon on every setting", "A card for every version"]
        ),
        Release(
            version: "0.1.6",
            date: "30 November",
            headline: "A window that keeps nothing.",
            lead: "Private browsing now has a window of its own. Close it, and every page, cookie and search in it is gone.",
            painting: "gude-bridal-900.webp",
            features: [
                Feature(symbol: "eye.slash", title: "Private windows", keys: ["⇧", "⌘", "N"],
                        line: ", or Open in Private Window on any link"),
                Feature(symbol: "star.square.on.square", title: "Favorites",
                        line: "The squares at the top are large tiles, the same in every space",
                        action: .turnOn(row: "pins.favorites", get: { $0.favorites }, set: { $0.favorites = $1 })),
                Feature(symbol: "paintpalette", title: "A colour for each space",
                        line: "One colour or a gradient, with its own strength and grain",
                        action: .open("Choose", row: "space.colour", .spaceColour)),
            ],
            more: ["Folders in folders", "Clear history by the hour", "Share and AirDrop", "Previews on rows", "Passkeys on Meta"]
        ),
        Release(
            version: "0.1.5",
            date: "29 November",
            headline: "Your settings, anywhere.",
            lead: "Export your settings and shortcuts to one file, and bring them to another Mac or a fresh start.",
            painting: "kielland-summer-900.webp",
            features: [
                Feature(symbol: "square.and.arrow.down.on.square", title: "Export and import settings",
                        line: "File › Export Settings…, and Import Settings… says what changes first"),
                Feature(symbol: "sidebar.squares.left", title: "Peek at the hidden column",
                        line: "A key of your own brings it out over the page"),
                Feature(symbol: "moon.zzz", title: "Put to Sleep",
                        line: "Go back to the tab before, and the one you left sleeps"),
            ],
            more: ["Every profile on the space buttons", "Pinned extensions in your order", "Remove a closed pin with ×",
                   "Picture in Picture fixes"]
        ),
        Release(
            version: "0.1.4",
            date: "29 November",
            headline: "On every Mac.",
            lead: "Lun runs on Intel Macs too, and can keep your tabs, pins and spaces in your own iCloud.",
            painting: "gude-winter-900.webp",
            features: [
                Feature(symbol: "cpu", title: "Intel Macs",
                        line: "A second download, Lun-Intel.dmg, that keeps itself up to date"),
                Feature(symbol: "icloud", title: "Sync with iCloud",
                        line: "Open tabs, pins, spaces and bookmarks, between your Macs",
                        action: .turnOn(row: "icloud", get: { _ in ICloudSync.shared.on },
                                        set: { _, on in on ? ICloudSync.shared.turnOnOrWait() : ICloudSync.shared.turnOff() })),
                Feature(symbol: "arrow.down.circle", title: "Downloads, always in reach",
                        line: "The button is always there, even before your first download"),
            ],
            more: ["Dia import fixed", "Steadier ⌘S", "Video frames no longer linger", "Redirect rules with choices"]
        ),
        Release(
            version: "0.1.3",
            date: "28 November",
            headline: "No to cookie banners.",
            lead: "Lun can answer a site's cookie pop-up for you, and bring your sign-ins over from Chrome.",
            painting: "dahl-stalheim-900.webp",
            features: [
                Feature(symbol: "hand.raised", title: "Refuse cookie banners",
                        line: "Answered No and closed, with rules that come with Lun"),
                Feature(symbol: "person.badge.key", title: "Sign-ins come over",
                        line: "Bring Things Over brings a Chromium browser's cookies too"),
                Feature(symbol: "square.stack.3d.up", title: "Spaces",
                        line: "Drag a space's button to move it; its colour follows a swipe",
                        action: .turnOn(row: "spaces", get: { $0.usesSpaces }, set: { $0.usesSpaces = $1 })),
            ],
            more: ["The address bar above the page", "Full screen in place", "A pin that plays on across spaces",
                   "Updates at the column's foot", "FrankerFaceZ on Twitch"]
        ),
        Release(
            version: "0.1.2",
            date: "28 November",
            headline: "Lighter at rest.",
            lead: "After launch Lun rests in one process, at about 40 MB instead of 66, and the column draws only the rows in sight.",
            painting: "nielsen-hellesund-900.webp",
            features: [
                Feature(symbol: "hammer", title: "Developer Mode", keys: ["⇧", "⌥", "⌘", "I"],
                        line: ", or from a site's card: the whole address and Web Inspector"),
                Feature(symbol: "square.and.arrow.up", title: "Export your spaces",
                        line: "File › Export Spaces, and spaces come over from Ardia, Yab and Dia"),
                Feature(symbol: "rectangle.and.text.magnifyingglass", title: "The address field from any app",
                        line: "Return opens the top suggestion",
                        action: .open("Choose a key", row: "launcher.on", .settings("launcher.on"))),
            ],
            more: ["Hide everything that looks the same", "A floating video for any player", "Pins that say they play",
                   "Paste and Go", "Sites that come back by themselves"]
        ),
        Release(
            version: "0.1.1",
            date: "26 November",
            headline: "Sites load the first time.",
            lead: "Try HTTPS first is off again, so a site without HTTPS no longer hangs until it times out.",
            painting: "balke-nordkapp-900.webp",
            features: [
                Feature(symbol: "book", title: "Bookmarks, a page of their own",
                        line: "Folders in a tree beside a table or a grid, with drag and drop"),
                Feature(symbol: "key", title: "Check your passwords",
                        line: "Reused and easy-to-guess ones, found on this Mac only"),
                Feature(symbol: "rectangle.split.2x1", title: "Hold a tab over another",
                        line: "The two split, and Scroll Together keeps them in step"),
            ],
            more: ["Links from other apps in a tab", "Back and Forward at the top edge", "A pinch sizes the floating video",
                   "Clear history, cookies and cache", "Lun's own controls everywhere"]
        ),
        Release(
            version: "0.1.0",
            headline: "The first Lun.",
            lead: "A new look for the column, the tabs, Settings and every page, light and dark, under a name of its own.",
            painting: "munch-starry-900.webp",
            features: [
                Feature(symbol: "magnifyingglass", title: "The address where it stands",
                        line: "One card with its suggestions, and a larger one for a new tab"),
                Feature(symbol: "gearshape", title: "Settings in 74 rows",
                        line: "Eight pages, each opening on the few most people come for"),
                Feature(symbol: "puzzlepiece.extension", title: "Extensions, a page of their own",
                        line: "A new extension's button is pinned from the start"),
            ],
            more: ["One motion for everything", "Its own name and icon", "Updates from Lun's own releases",
                   "Send Feedback opens a draft issue"]
        ),
    ]

    /// This version's entry, when it has one.
    static var current: Release? { releases.first { $0.version == Updater.version && $0.says } }

    /// Version strings in order: 0.1.10 after 0.1.9.
    static func older(_ one: String, than other: String) -> Bool {
        let a = one.split(separator: ".").compactMap { Int($0) }
        let b = other.split(separator: ".").compactMap { Int($0) }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    static let seenKey = "whatsnew.seen"

    /// lunbrowser.com's changelog, at VERSION's entry.
    static func page(for version: String = Updater.version) -> URL {
        var parts = URLComponents(string: "https://lunbrowser.com/changelog")!
        parts.fragment = version
        return parts.url!
    }

    /// Whether the changelog is yet to be opened for VERSION. Not on a fresh
    /// install (the welcome is up, and this version counts as seen), nor in
    /// a test world; otherwise once per version that has an entry with
    /// something in it to say. Noted as seen only once it opens (`arrive`).
    ///
    /// The version last seen is only ever asked whether it is this one,
    /// never which of the two is later: a Lun before 0.1.4 kept none, and
    /// a number left by upstream (1.0.x, later than any of Lun's) is no
    /// version of Lun's, so both get this version's.
    @MainActor static func due(welcoming: Bool, version: String = Updater.version,
                               store: UserDefaults = Store.settings, testing: Bool = Store.testing) -> Bool {
        guard let release = releases.first(where: { $0.version == version }), !testing else { return false }
        if welcoming { store.set(version, forKey: seenKey) }
        return !welcoming && release.says && store.string(forKey: seenKey) != version
    }

    /// At launch: the changelog, once after an update, when the site has it.
    @MainActor static func openIfDue(in browser: Browser) {
        guard due(welcoming: browser.welcoming) else { return }
        Task { @MainActor [weak browser] in
            guard await isOut(), let browser else { return }
            arrive(in: browser)
        }
    }

    /// The changelog in a tab behind the one you are on, and this version
    /// noted as seen. It came in front, which someone who restarts daily got
    /// almost daily, over whatever they had opened Lun to do. The line says
    /// what the new tab is, and goes to it; up longer than most, as the
    /// window has only just come.
    @MainActor static func arrive(in browser: Browser, version: String = Updater.version,
                                  store: UserDefaults = Store.settings) {
        store.set(version, forKey: seenKey)
        let tab = browser.open(page(for: version), foreground: false)
        browser.announce("Updated to Lun \(version)", tab: tab.id, going: "What's new", stay: 8)
    }

    /// No cookies, no cache, no credentials kept: nothing of the request
    /// stays on disk. Through the proxy in Settings, made again when that
    /// changes; no space's route, as it is sent for none.
    static var session: URLSession {
        ProxyNetwork.kept("changelog") {
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCache = nil
            config.urlCredentialStorage = nil
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 20
            config.waitsForConnectivity = false
            ProxyNetwork.stamp(config)
            return URLSession(configuration: config)
        }
    }

    /// Whether the site's changelog has VERSION's entry. Asked with fixed
    /// words, where CFNetwork would put the app's build, the Darwin version
    /// and the Mac's languages, and nothing kept (`session`).
    static func isOut(_ version: String = Updater.version, session: URLSession = WhatsNew.session) async -> Bool {
        var request = URLRequest(url: page(for: version))
        request.httpShouldHandleCookies = false
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.setValue("Lun", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        guard let (data, response) = try? await session.data(for: request) else { return false }
        return lists(version, status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }

    static func lists(_ version: String, status: Int, body: Data) -> Bool {
        status == 200 && String(decoding: body, as: UTF8.self).contains("id=\"\(version)\"")
    }

    /// Search › What's New…, the About window's button (idea 968) and
    /// Settings › About › What's new: the changelog, at this version, in a
    /// new tab in front.
    @MainActor static func showAgain(in browser: Browser) {
        _ = browser.open(page(), foreground: true)
    }
}
