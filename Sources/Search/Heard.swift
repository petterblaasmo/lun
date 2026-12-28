import AppKit

// The window as VoiceOver meets it, for a test run's `welcome` and `spoken`
// (Bench). Read inside the app, from the elements it hands out: VoiceOver is
// never turned on for it, and macOS is never asked to let anything watch.

/// One element with something to say.
@MainActor
struct Heard {
    let element: NSObject
    let role: String
    let label: String
    let value: String
    let enabled: Bool

    /// SwiftUI makes its elements only once something listens.
    static func listen() {
        let listening = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        if NSApp.responds(to: listening) { NSApp.perform(listening, with: true as NSNumber, with: "AXEnhancedUserInterface") }
    }

    /// SwiftUI's elements answer by name without saying they are
    /// NSAccessibility.
    private static func ask(_ one: NSObject, _ name: String) -> Any? {
        one.responds(to: NSSelectorFromString(name)) ? one.value(forKey: name) : nil
    }

    /// Everything under `root` with a label or a value, in the order it is
    /// met.
    static func under(_ root: NSObject) -> [Heard] {
        var heard: [Heard] = []
        func walk(_ one: NSObject, _ depth: Int) {
            guard depth < 60 else { return }
            let role = (ask(one, "accessibilityRole") as? String) ?? ""
            let label = [ask(one, "accessibilityLabel"), ask(one, "accessibilityTitle")].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
            let value = ask(one, "accessibilityValue").map { "\($0)" } ?? ""
            if !label.isEmpty || !value.isEmpty {
                let on = one.responds(to: NSSelectorFromString("isAccessibilityEnabled")) ? one.value(forKey: "accessibilityEnabled") as? Bool ?? true : true
                heard.append(Heard(element: one, role: role, label: label, value: value, enabled: on))
            }
            for child in ask(one, "accessibilityChildren") as? [NSObject] ?? [] { walk(child, depth + 1) }
        }
        walk(root, 0)
        return heard
    }

    var subrole: String { Self.ask(element, "accessibilitySubrole") as? String ?? "" }

    /// By either of the two ways an element can say so: the newer method,
    /// or the attribute it stands for.
    var selected: Bool {
        if element.responds(to: NSSelectorFromString("isAccessibilitySelected")),
           element.value(forKey: "accessibilitySelected") as? Bool == true { return true }
        let read = NSSelectorFromString("accessibilityAttributeValue:")
        guard (Self.ask(element, "accessibilityAttributeNames") as? [String])?.contains("AXSelected") == true,
              element.responds(to: read) else { return false }
        return element.perform(read, with: "AXSelected")?.takeUnretainedValue() as? Bool == true
    }

    /// What it can be asked to do: the standard ones by their AX names, its
    /// own by the names VoiceOver reads out.
    var actions: [String] {
        var names: [String] = []
        if answers("accessibilityPerformPress") { names.append("AXPress") }
        if answers("accessibilityPerformShowMenu") { names.append("AXShowMenu") }
        let own = named.map { Self.plain($0) } + custom.map { $0.name }
        for name in own where !names.contains(name) { names.append(name) }
        return names
    }

    /// Whether it takes this one: every element has the methods, and says
    /// apart which of them it means.
    private func answers(_ name: String) -> Bool {
        let selector = NSSelectorFromString(name)
        guard element.responds(to: selector) else { return false }
        let allowed = NSSelectorFromString("isAccessibilitySelectorAllowed:")
        guard element.responds(to: allowed) else { return true }
        typealias Ask = @convention(c) (NSObject, Selector, Selector) -> Bool
        return unsafeBitCast(element.method(for: allowed), to: Ask.self)(element, allowed, selector)
    }

    private var custom: [NSAccessibilityCustomAction] {
        Self.ask(element, "accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? []
    }

    private var named: [String] { Self.ask(element, "accessibilityActionNames") as? [String] ?? [] }

    /// An action of an element's own goes by "Name:Close Tab", with its
    /// target and selector on the lines after.
    private static func plain(_ name: String) -> String {
        guard name.hasPrefix("Name:") else { return name }
        return String(name.dropFirst(5).prefix { !$0.isNewline })
    }

    func press() { element.perform(NSSelectorFromString("accessibilityPerformPress")) }

    /// One of its own actions, by name; false when it has none by it.
    func act(_ name: String) -> Bool {
        if let action = custom.first(where: { $0.name == name }) {
            if let handler = action.handler { return handler() }
            guard let target = action.target, let selector = action.selector else { return false }
            _ = target.perform(selector, with: action)
            return true
        }
        let perform = NSSelectorFromString("accessibilityPerformAction:")
        guard let raw = named.first(where: { Self.plain($0) == name }), element.responds(to: perform) else { return false }
        element.perform(perform, with: raw)
        return true
    }

    /// Where it is, in points from the window's top left; empty for nowhere.
    func frame(in window: NSWindow) -> [Double] {
        guard let screen = (Self.ask(element, "accessibilityFrame") as? NSValue)?.rectValue else { return [] }
        let frame = window.convertFromScreen(screen)
        let told = [Double(frame.minX), Double(window.frame.height - frame.maxY), Double(frame.width), Double(frame.height)]
        // One laid out nowhere has no numbers JSON can hold.
        return told.allSatisfy { $0.isFinite } ? told : []
    }
}
