import AppKit

/// The devices an agent can name for a headless page (open_tab, emulate,
/// and screenshots' widths): a size and the user agent it sends. WebKit has
/// no public way to change devicePixelRatio or to send touch events, so
/// that is all a device is here; the page still sees a Mac's screen and
/// mouse.
@MainActor
enum AgentDevices {
    /// Whose user agent a device sends.
    enum Sends: Equatable {
        /// Lun's own, the Mac's Safari.
        case own
        case iPhone, iPad, android
    }

    struct Device: Equatable {
        let name: String
        let width: Int
        let height: Int
        let sends: Sends
    }

    /// Every device, in CSS pixels, portrait unless it says.
    static let all: [Device] = [
        Device(name: "iPhone", width: 393, height: 852, sends: .iPhone),
        Device(name: "iPhone SE", width: 375, height: 667, sends: .iPhone),
        Device(name: "Android phone", width: 412, height: 915, sends: .android),
        Device(name: "iPad", width: 820, height: 1180, sends: .iPad),
        Device(name: "iPad landscape", width: 1180, height: 820, sends: .iPad),
        Device(name: "laptop", width: 1280, height: 800, sends: .own),
        Device(name: "desktop", width: 1440, height: 900, sends: .own),
        Device(name: "1080p", width: 1920, height: 1080, sends: .own),
        Device(name: "1440p", width: 2560, height: 1440, sends: .own),
        Device(name: "4K", width: 3840, height: 2160, sends: .own),
    ]

    static var names: String { all.map(\.name).joined(separator: ", ") }

    /// The device a name means, whatever its case, spaces, hyphens or
    /// underscores: "iphone-se" is the iPhone SE.
    static func named(_ text: String) -> Device? {
        let key = folded(text)
        return all.first { folded($0.name) == key }
    }

    private static func folded(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
    }

    /// What a request's device is: nil when it names none, .some(nil) for
    /// "none" or "" (Lun's own user agent and size back).
    static func requested(_ value: Any?) throws -> Device?? {
        guard let value else { return nil }
        guard let text = value as? String else { throw unknown }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.lowercased() == "none" { return .some(nil) }
        guard let device = named(trimmed) else { throw unknown }
        return .some(device)
    }

    private static var unknown: AgentRefusal {
        AgentRefusal(code: "bad_request", message: "device is one of \(names), or none")
    }

    // MARK: - user agents

    /// What a device's Safari or Chrome says it is, from the Safari this Mac's
    /// WebKit belongs to (as Lun's own user agent is, see Web.userAgentName)
    /// and the Chrome Lun tells extensions it is: a fixed number goes stale
    /// with every release. nil: Lun's own.
    static func userAgent(_ sends: Sends, safari: String = Web.safariVersion, chrome: String = Crx.chromeVersion) -> String? {
        let version = release(safari)
        let os = iOSToken(safari)
        switch sends {
        case .own:
            return nil
        case .iPhone:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS \(os) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
                + "Version/\(version) Mobile/15E148 Safari/604.1"
        case .iPad:
            return "Mozilla/5.0 (iPad; CPU OS \(os) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
                + "Version/\(version) Mobile/15E148 Safari/604.1"
        case .android:
            // Chrome's reduced user agent: Android 10 and model K, whatever
            // the phone, are what Chrome itself sends.
            return "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) "
                + "Chrome/\(chrome) Mobile Safari/537.36"
        }
    }

    /// Safari's major and minor version, as iOS Safari's Version/ says it.
    static func release(_ safari: String) -> String {
        let parts = safari.split(separator: ".").prefix(2).map(String.init)
        return parts.count == 2 ? parts.joined(separator: ".") : "\(parts.first ?? "18").0"
    }

    /// The iOS version in an iPhone's or iPad's user agent. From Safari 26
    /// it says 18_6 whatever the iOS (WebKit bug 298260): many sites read
    /// a two-digit iOS as older than 18.
    static func iOSToken(_ safari: String) -> String {
        let major = Int(safari.split(separator: ".").first ?? "") ?? 18
        return major >= 26 ? "18_6" : release(safari).replacingOccurrences(of: ".", with: "_")
    }

    // MARK: - a request

    /// What open_tab or emulate is asked to show a page as. Each is nil when
    /// left as it is; a user agent or device of .some(nil) puts Lun's own
    /// back, or no device's name.
    struct Shown: Equatable {
        var size: NSSize?
        var userAgent: String??
        var device: String??
    }

    /// A request's device, width, height and user_agent, `now` being the
    /// page's size: a device sets its size and user agent, and a width,
    /// height or user_agent given too wins over the device's. A size or user
    /// agent changed without a device is no device any more.
    static func shown(_ request: [String: Any], now: NSSize) throws -> Shown {
        var out = Shown()
        let device = try requested(request["device"])
        let sized = request["width"] != nil || request["height"] != nil
        if let device {
            let base = device.map { NSSize(width: $0.width, height: $0.height) } ?? AgentRules.viewport(width: nil, height: nil)
            out.size = AgentRules.viewport(width: request["width"] ?? Double(base.width),
                                           height: request["height"] ?? Double(base.height))
            out.userAgent = .some(device.flatMap { userAgent($0.sends) })
            out.device = .some(device?.name)
        } else if sized {
            out.size = AgentRules.viewport(width: request["width"] ?? Double(now.width),
                                           height: request["height"] ?? Double(now.height))
            out.device = .some(nil)
        }
        if let given = request["user_agent"] {
            guard let text = given as? String, text.count <= 1000, !AgentRules.controlled(text) else {
                throw AgentRefusal(code: "bad_request", message: "user_agent is one line of text, up to 1000 characters")
            }
            out.userAgent = .some(text.isEmpty ? nil : text)
            if device == nil { out.device = .some(nil) }
        }
        return out
    }
}
