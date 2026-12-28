import SwiftUI

// "Lun can't save: the disk is full", at the foot of the window. Tabs,
// history and bookmarks are saved as they change, and on a full disk none
// of it reached the disk and nothing said so: a day's tabs were missing at
// the next launch, with no way to know until then.
//
// There for as long as it is true and no longer (Disk.trouble): it comes once
// a save has failed and the try after it too, and goes by itself when one
// gets through. Nothing to press, since there is nothing Lun can do about it
// that it isn't doing: clicks go through to the page. In every browser window,
// a private one too, whose bookmarks and downloads are saved as any other's,
// and in the small window for a link; not in a site's own pop-up, which is
// often just big enough for what it asks, nor over a page filling the screen.

/// What the windows show of Disk.trouble, on the main thread.
@MainActor
final class SavingTrouble: ObservableObject {
    static let shared = SavingTrouble()
    @Published private(set) var trouble: Disk.Trouble?

    func follow(_ now: Disk.Trouble?) {
        guard now != trouble else { return }
        let new = trouble == nil
        trouble = now
        // From here and not from a line, which every window has one of. Once,
        // as it comes: another reason for the same trouble isn't news.
        if new, let now { AccessibilityNotification.Announcement(now.words).post() }
    }
}

extension Disk.Trouble {
    var words: String {
        switch self {
        case .full: "Lun can't save: the disk is full"
        case .other: "Lun can't save its tabs and history"
        }
    }

    /// What goes with it, for the question before a quit.
    var loss: String {
        let lost = "couldn't save your latest tabs and changes. They're lost if it closes now."
        return switch self {
        case .full: "The disk is full, so Lun \(lost) Make some room, and they're saved by themselves."
        case .other: "Lun \(lost)"
        }
    }
}

struct SavingLine: View {
    @ObservedObject private var saving = SavingTrouble.shared

    var body: some View {
        Group {
            if let trouble = saving.trouble { SavingPill(trouble: trouble).transition(.bar(.bottom)) }
        }
        // Outside the `if`: on the line itself nothing carried it in.
        .animation(Motion.settle, value: saving.trouble)
        .allowsHitTesting(false)
    }
}

/// The line itself, apart from the window. As low and as quiet as the one
/// that says where a link goes (LinkBubble): it may be there for hours.
struct SavingPill: View {
    let trouble: Disk.Trouble

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.unsafe)
                .accessibilityHidden(true)
            Text(trouble.words)
                .font(.system(size: 12))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .frame(height: 26)
        .elevated(.lift, in: Capsule())
    }
}
