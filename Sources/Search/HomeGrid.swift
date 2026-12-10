import SwiftUI

// A blank tab's grid: the sites of the bookmark folder called Home, each a
// tile with its saved title. On unless Settings › Tabs turns it off; nothing
// is drawn without such a folder.
struct HomeGrid: View {
    let browser: Browser
    /// The column beside it, as the field's (Omnibox.column).
    let column: (width: CGFloat, far: CGFloat, onRight: Bool)
    @ObservedObject private var typing: FieldState
    @ObservedObject private var prefs: Preferences

    init(browser: Browser, column: (width: CGFloat, far: CGFloat, onRight: Bool) = (0, 0, false)) {
        self.browser = browser
        self.column = column
        typing = browser.typing
        prefs = browser.prefs
    }

    /// How tall the grid stands under the field, nought when it isn't
    /// drawn: the open tabs an empty side of a Split View offers go under
    /// it, where they lay over its tiles (#1381).
    static func height(_ browser: Browser) -> CGFloat {
        // Settings › Site tiles on a new tab: the same folder, drawn as
        // chips with icons that can be changed there, on the field's card,
        // which they make taller (HomeTiles.swift).
        if browser.prefs.homeTiles { return HomeTiles.under(browser) }
        guard browser.prefs.homeGrid, browser.active?.isBlank == true, browser.typing.typed.isEmpty else { return 0 }
        let count = browser.bookmarks.homeSites.count
        guard count > 0 else { return 0 }
        let rows = CGFloat((count + 3) / 4)
        return rows * 50 + (rows - 1) * 8
    }

    var body: some View {
        // The switches first: off, the bookmarks aren't walked at each key.
        // With the site chips on, the card draws them (CardTiles).
        if !prefs.homeTiles, prefs.homeGrid, browser.active?.isBlank == true, typing.typed.isEmpty,
           case let sites = browser.bookmarks.homeSites, !sites.isEmpty {
            // As wide as the field and as far over, hung just under it
            // (Omnibox.place, Omnibox.under).
            GeometryReader { page in
                let place = Omnibox.place(across: page.size.width, clear: column.width, far: column.far, onRight: column.onRight)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(sites) { site in
                        // Filled in under the pointer, its name in ink,
                        // and it gives under the press: it was an outline
                        // that answered nothing.
                        Hovered { hovering in
                            Button { site.address.map(browser.openBookmark) } label: {
                                Text(site.label)
                                    .font(.system(size: 12))
                                    .foregroundStyle(hovering ? Palette.ink : Palette.muted)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .frame(maxWidth: .infinity, minHeight: 50, maxHeight: 50)
                                    .background(hovering ? Palette.fill : .clear, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                                    .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.hairline))
                                    .background(WallBacking(shape: RoundedRectangle(cornerRadius: Radius.card, style: .continuous)))
                                    .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                            }
                            .buttonStyle(Gives(to: 0.97))
                        }
                    }
                }
                .frame(width: place.width)
                .offset(x: place.shift)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, Omnibox.under(in: page.size) + 12)
            }
        }
    }
}
