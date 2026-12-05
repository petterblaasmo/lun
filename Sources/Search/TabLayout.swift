import AppKit

/// One window's tabs as that window lays them out: down a side or across
/// the top (#502). Two windows can differ, one on a laptop with its tabs
/// across the top and one on a wide screen with the column, so everything
/// that follows from where the tabs are is read from here, with the window's
/// own `sidebar`, and every other setting from Preferences as it was.
@MainActor
@dynamicMemberLookup
struct TabLayout {
    /// Titles down a side in this window (Browser.sidebar).
    let sidebar: Bool
    let prefs: Preferences

    subscript<Value>(dynamicMember path: KeyPath<Preferences, Value>) -> Value { prefs[keyPath: path] }

    /// Whether ⌘S does that as things are set: with the tabs down a side,
    /// and not with the column kept folded, where ⌘S is what brings it out
    /// to stay (see Fold.swift).
    var shrinks: Bool { sidebar && prefs.foldsToIcons && !prefs.sideHides }
    /// The strip it narrows to: the column of icons, without back, forward
    /// and reload, its buttons where Buttons at the top puts them.
    var narrowStrip: Bool { sidebar && !prefs.sideIcons && prefs.narrowsToIcons && prefs.narrowed }
    /// Whether the column is showing as icons now: down a side, and asked
    /// for, or pulled narrow enough to become the strip.
    var iconColumn: Bool { sidebar && prefs.sideIcons || narrowStrip }
    /// The column's width as drawn: fixed with icons only, pulled by its
    /// edge otherwise (the width pulled is kept for when titles come back),
    /// and never under the least width while narrowing to the strip is on.
    var columnWidth: CGFloat {
        iconColumn ? Metrics.iconColumn
            : prefs.narrowsToIcons ? max(Metrics.sideMin, prefs.sideWidth) : prefs.sideWidth
    }
    /// One tab's line in the column.
    var sideRow: CGFloat { iconColumn ? Metrics.iconTile : prefs.roomyTabs ? 40 : 32 }
    /// The row above the page is drawn: the address in sight, put there,
    /// with the tabs down a side. Across the top, the address has its row
    /// under the tabs whatever this says (AddressRow).
    var toolbar: Bool { prefs.addressLine && sidebar && prefs.addressPlace == .page }
    /// How many of back, forward and reload sit in the lights' row: none
    /// once the row above the page has them.
    var rowHelmDoors: Int { toolbar ? 0 : prefs.helmDoors }
    /// The puzzle at the column's foot: not hidden, and not gone up to the
    /// row above the page with the pinned extensions.
    var footPuzzle: Bool { !prefs.hidesExtensionsDoor && !toolbar }
    /// Downloads at the column's foot: gone up to the row above the page
    /// too, which is still there with the column folded away.
    var footDownloads: Bool { !toolbar }
    /// Whether the tab you're on says where its page is: not while the
    /// address bar does.
    var saysAddressOnTab: Bool { prefs.showsAddress && !(prefs.addressLine && !iconColumn) }
    /// Whether the bookmarks bar is in the column now: the bar shown, asked
    /// for there, and the tabs down a side. With the bar hidden it is hidden
    /// in the column too (Show Bookmarks Bar still says where it is); with
    /// the tabs across the top it stays above the page, where it always was.
    var sideBookmarks: Bool { sidebar && prefs.bookmarksBar && prefs.bookmarksInSidebar }
    /// Whether the pinned rows are drawn as rows: asked for, and with the
    /// tabs down the side. Across the top every pin is a square.
    var showsPinRows: Bool { prefs.listsPins && sidebar }
    /// Whether the pinned rows are drawn in their folders.
    var showsPinFolders: Bool { prefs.pinFolders && showsPinRows }
    /// Whether the squares are drawn as Favorites' large tiles: asked for,
    /// in the column with its titles. The column of icons keeps its tiles
    /// one width, and across the top a pin is a tab the strip's height.
    var showsFavoriteTiles: Bool { prefs.favorites && sidebar && !iconColumn }
    /// The tab strip's height (Metrics.strip): the column keeps the full
    /// band, as its first row shares it.
    var strip: CGFloat { Metrics.strip(sidebar: sidebar, compact: prefs.compactStrip) }

    /// Settings' merged choices as this window shows them (see TabsLayout,
    /// AddressBar and BookmarksPlace).
    var tabsLayout: TabsLayout {
        !sidebar ? .top : prefs.sideIcons ? .icons : (prefs.sidePosition == .right ? .right : .left)
    }
    var addressBar: AddressBar {
        !prefs.addressLine ? .hidden : (!sidebar || prefs.addressPlace == .page ? .above : .column)
    }
    /// With the tabs across the top there is no sidebar to put it in, so a
    /// bar kept for the sidebar shows above the page, and reads so.
    var bookmarksPlace: BookmarksPlace { !prefs.bookmarksBar ? .off : (sideBookmarks ? .side : .above) }
}

extension Preferences {
    /// The layout every window starts from, for what has no window of its
    /// own to ask (Settings' rows, the welcome).
    var defaultLayout: TabLayout { TabLayout(sidebar: defaultSidebar, prefs: self) }
}
