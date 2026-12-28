import Foundation

/// The addresses the field knows from the start: somewhere to begin on the
/// first day, before there is any history to go on. Ranked below anything
/// actually visited, and each is dropped from the list the moment you have
/// been there yourself (History.suggestions).
///
/// The same list for everyone, and a few more by the country the Mac is set
/// to: its news, its classifieds, its weather, its shop. leboncoin.fr is the
/// first thing "leb" means in France and nothing at all in Norway. Read from
/// the Mac's own settings; nothing is asked of anybody and nothing is told.
enum KnownSites {
    typealias Site = (host: String, title: String)

    static func list(in region: Locale.Region?) -> [Site] {
        everywhere + (region.flatMap { regional[$0] } ?? [])
    }

    /// What a site is called, by its host without www: any country's, also
    /// where the field wouldn't offer it.
    static func name(of host: String) -> String? {
        (everywhere + regional.values.joined()).first { $0.host == host }?.title
    }

    /// Hosts without their www, as History keeps the ones visited.
    static let everywhere: [Site] = [
        ("google.com", "Google"), ("mail.google.com", "Gmail"),
        ("drive.google.com", "Google Drive"), ("calendar.google.com", "Google Calendar"),
        ("maps.google.com", "Google Maps"), ("youtube.com", "YouTube"),
        ("github.com", "GitHub"), ("figma.com", "Figma"), ("vercel.com", "Vercel"),
        ("notion.so", "Notion"), ("linear.app", "Linear"), ("slack.com", "Slack"),
        ("discord.com", "Discord"), ("x.com", "X"), ("linkedin.com", "LinkedIn"),
        ("instagram.com", "Instagram"), ("reddit.com", "Reddit"),
        ("news.ycombinator.com", "Hacker News"), ("stackoverflow.com", "Stack Overflow"),
        ("claude.ai", "Claude"), ("chatgpt.com", "ChatGPT"),
        ("dribbble.com", "Dribbble"), ("behance.net", "Behance"),
        ("awwwards.com", "Awwwards"), ("mobbin.com", "Mobbin"),
        ("siteinspire.com", "SiteInspire"), ("are.na", "Are.na"),
        ("pinterest.com", "Pinterest"), ("framer.com", "Framer"),
        ("webflow.com", "Webflow"), ("developer.apple.com", "Apple Developer"),
        ("swift.org", "Swift"), ("npmjs.com", "npm"), ("supabase.com", "Supabase"),
        ("stripe.com", "Stripe"), ("shopify.com", "Shopify"),
        ("cloudflare.com", "Cloudflare"), ("netlify.com", "Netlify"),
        ("apple.com", "Apple"), ("spotify.com", "Spotify"), ("netflix.com", "Netflix"),
        ("wikipedia.org", "Wikipedia"), ("deepl.com", "DeepL"), ("loom.com", "Loom"),
    ]

    /// Three to five for a country, the ones nobody there has to be told
    /// about. A country that isn't here has the list above.
    static let regional: [Locale.Region: [Site]] = [
        .norway: [("vg.no", "VG"), ("nrk.no", "NRK"), ("finn.no", "FINN.no"), ("yr.no", "Yr")],
        .sweden: [("svt.se", "SVT"), ("aftonbladet.se", "Aftonbladet"), ("blocket.se", "Blocket"), ("smhi.se", "SMHI")],
        .denmark: [("dr.dk", "DR"), ("tv2.dk", "TV 2"), ("dba.dk", "DBA"), ("dmi.dk", "DMI")],
        .finland: [("yle.fi", "Yle"), ("hs.fi", "Helsingin Sanomat"), ("tori.fi", "Tori")],
        .germany: [("tagesschau.de", "tagesschau"), ("kleinanzeigen.de", "Kleinanzeigen"), ("bahn.de", "Deutsche Bahn"),
                   ("amazon.de", "Amazon")],
        .netherlands: [("nos.nl", "NOS"), ("nu.nl", "NU.nl"), ("marktplaats.nl", "Marktplaats"), ("bol.com", "bol")],
        .france: [("lemonde.fr", "Le Monde"), ("leboncoin.fr", "leboncoin"), ("amazon.fr", "Amazon")],
        .unitedKingdom: [("bbc.co.uk", "BBC"), ("gov.uk", "GOV.UK"), ("nhs.uk", "NHS"), ("amazon.co.uk", "Amazon")],
        .unitedStates: [("amazon.com", "Amazon"), ("ebay.com", "eBay"), ("espn.com", "ESPN")],
    ]
}
