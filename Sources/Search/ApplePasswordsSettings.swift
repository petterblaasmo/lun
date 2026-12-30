import SwiftUI

/// Settings › Passwords: the switch for the Mac's Passwords app, and, once
/// on, the pairing — Connect…, the code your Mac shows typed in here, and
/// Disconnect. The code is typed into Search, never into a page. A copy of
/// Lun without the entitlement Apple's helper runs for has no pairing to
/// show: the switch's row says what it needs, and the switch keeps what it
/// was set to for a copy that has it.
struct ApplePasswordsCard: View {
    @ObservedObject var prefs: Preferences
    /// Under Settings' own row for the switch: only the pairing, once on.
    var bare = false
    @ObservedObject private var apple = ApplePasswords.shared
    @State private var code = ""
    @FocusState private var typing: Bool
    /// Its accounts hang from sign-in boxes only while Lun fills them in, so
    /// the rows say which switch that is when it is off.
    static let fillPrompt = "Turn on Save and fill passwords, in Passwords, to see Apple Passwords accounts under sign-in boxes."

    var body: some View {
        Group {
            if bare {
                if prefs.applePasswords, apple.entitled {
                    Rule()
                    pairing
                }
            } else {
                Card {
                    Line("Passwords from Apple's Passwords app",
                         apple.entitled ? "Accounts and verification codes saved in the Passwords app, under their box while Save and fill passwords is on. Unofficial: Lun talks to the helper Apple made for its Chrome extension, as that extension. Never in private tabs." : ApplePasswords.needsEntitlement) {
                        Switch(on: $prefs.applePasswords)
                    }
                    if prefs.applePasswords, apple.entitled {
                        Rule()
                        pairing
                    }
                }
            }
        }
        .onChange(of: apple.state) { _, state in
            code = ""
            if state == .code { typing = true }
        }
    }

    @ViewBuilder private var pairing: some View {
        switch apple.state {
        case .idle, .starting:
            // One row for both, its button kept and only greyed while
            // starting: a start that fails at once leaves it as it was (idea 781).
            if apple.refused {
                Line(apple.trouble ?? "Not connected", "macOS stops Apple's helper the moment Lun starts it. The iCloud Passwords extension needs that helper too.") { EmptyView() }
            } else {
                Line(ApplePasswords.title(state: apple.state, trouble: apple.trouble, connecting: apple.connecting),
                     Self.connectDetail(fillsPasswords: prefs.fillsPasswords)) {
                    Pill("Connect…") { Task { await apple.connect() } }
                        .disabled(apple.state == .starting)
                }
            }
        case .code, .checking:
            Line("Enter the code your Mac shows", apple.state == .checking ? "Checking…" : "Six digits, from the Passwords window") {
                HStack(spacing: 8) {
                    TextField("000000", text: $code)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(width: 70)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Palette.wash, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                        .focused($typing)
                        .onChange(of: code) { _, typed in
                            let digits = String(typed.filter(\.isNumber).prefix(6))
                            if digits != typed { code = digits }
                            // Six digits are the whole code: sent without OK.
                            if digits.count == 6 { send() }
                        }
                        .onSubmit(send)
                        .disabled(apple.state == .checking)
                    Pill("OK", filled: true, action: send)
                    Pill("Cancel") { apple.disconnect() }
                }
            }
        case .paired:
            Line("Connected", Self.connectedDetail(kept: apple.kept, fillsPasswords: prefs.fillsPasswords)) {
                Pill("Disconnect") { apple.disconnect() }
            }
        }
    }

    static func connectDetail(fillsPasswords: Bool) -> String {
        "Your Mac shows a code, and you type it here. It lasts until Lun has been closed for a day, or your Mac restarts. "
            + (fillsPasswords ? "You can also connect from under a sign-in box, when you first want an account." : fillPrompt)
    }

    /// `kept`: the pairing outlives a quit (AppleKeeper.swift).
    static func connectedDetail(kept: Bool, fillsPasswords: Bool) -> String {
        (kept ? "Until Lun has been closed for a day, or your Mac restarts. " : "Until Lun quits. ")
            + (fillsPasswords ? "Accounts show under sign-in boxes, marked Apple Passwords; macOS may ask for Touch ID before one is filled."
                              : fillPrompt)
    }

    private func send() {
        guard code.count == 6, apple.state == .code else { return }
        let typed = code
        code = ""
        Task { await apple.enter(typed) }
    }
}

/// Connect Apple Passwords, from under a sign-in box: a small card of
/// Search's own where the list was, that takes the code your Mac shows and
/// goes once paired, the caret back in the box. Six digits are sent as soon
/// as they are typed. Esc or Cancel stops the helper, its window with it.
struct ApplePairingCard: View {
    @ObservedObject var browser: Browser
    @ObservedObject var apple: ApplePasswords
    let pairing: Browser.ApplePairing
    @State private var code = ""
    @FocusState private var typing: Bool
    /// How the pairing stood when the card was last up. Cancel puts the card
    /// away and stops the helper in one go, and the card, fading (PaneStage),
    /// turned to "Not connected" and Try again as it went.
    @State private var last: Standing?

    private struct Standing: Equatable {
        let state: ApplePasswords.State
        let trouble: String?
        let connecting: Bool
        let refused: Bool
    }

    private var standing: Standing {
        let now = Standing(state: apple.state, trouble: apple.trouble, connecting: apple.connecting, refused: apple.refused)
        return browser.applePairing == nil ? last ?? now : now
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "key.icloud")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 22, height: 22)
                    .background(Palette.wash, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Palette.ink)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if standing.state == .code || standing.state == .checking {
                    TextField("000000", text: $code)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(width: 70)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Palette.wash, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                        .focused($typing)
                        .disabled(standing.state == .checking)
                        .onChange(of: code) { _, typed in
                            let digits = String(typed.filter(\.isNumber).prefix(6))
                            if digits != typed { code = digits }
                            if digits.count == 6 { send() }
                        }
                        .onSubmit(send)
                } else if !standing.refused, standing.state == .idle || standing.state == .starting {
                    Pill("Try again", filled: true) { Task { await apple.connect() } }
                        .disabled(standing.state == .starting)
                }
                Spacer(minLength: 0)
                Pill("Cancel") { browser.endApplePairing(paired: false) }
            }
        }
        .padding(10)
        .frame(width: max(240, min(360, pairing.spot.width)), alignment: .leading)
        .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .offset(x: pairing.spot.minX, y: pairing.spot.maxY + 6)
        .onExitCommand { browser.endApplePairing(paired: false) }
        .onAppear { if standing.state == .code { typing = true } }
        .onChange(of: standing.state) { _, state in
            code = ""
            if state == .code { typing = true }
        }
        .onChange(of: standing, initial: true) { _, now in last = now }
    }

    private var title: String {
        switch standing.state {
        case .idle: return standing.trouble ?? "Not connected"
        case .starting: return standing.connecting ? "Connecting to Apple Passwords…" : standing.trouble ?? "Connecting to Apple Passwords…"
        case .code: return "Enter the code your Mac shows"
        case .checking: return "Checking…"
        case .paired: return "Connected"
        }
    }

    private var detail: String {
        switch standing.state {
        case .starting: return "Your Mac shows a six-digit code in a moment"
        case .code, .checking: return "Six digits, from the Passwords window"
        default: return "Apple Passwords"
        }
    }

    private func send() {
        guard code.count == 6, apple.state == .code else { return }
        let typed = code
        code = ""
        Task { await apple.enter(typed) }
    }
}
