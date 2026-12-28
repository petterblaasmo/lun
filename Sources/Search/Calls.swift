import Foundation

// Whether any tab is on a call: its page has the camera or the microphone
// (Tab.capture), live, muted in the call or paused from the tab, which is a
// call still going. Every window, space, peek, small window and private tab
// counts, as each tab says it for itself. For what had better wait until
// it's over: the update's bubble (UpdateNotice).
//
// A tab on a call keeps a Hold, and its call ends as the Hold goes: let go
// of by the tab (the page stopped, went elsewhere, was closed or put to
// sleep), or gone with a tab nobody closed. So no dead tab can stay on a
// call for good.

@MainActor
final class Calls: ObservableObject {
    static let shared = Calls()

    /// Said only as the answer changes: the column draws again with it.
    @Published private(set) var on = false

    /// How long after the last call it is over. People hang up and join
    /// again, and a page lets go of the microphone for a second to change
    /// to another: ten seconds is past both, and not long to wait for what
    /// waited all the call. Settable for tests.
    var grace: Duration

    private var held = 0
    /// Runs once after a call and not otherwise.
    private var ending: Task<Void, Never>?

    init(grace: Duration = .seconds(10)) {
        self.grace = grace
    }

    /// A tab is on a call, for as long as it keeps what it gets.
    func hold() -> Hold {
        held += 1
        ending?.cancel()
        ending = nil
        if !on { on = true }
        return Hold(self)
    }

    private func letGo() {
        held -= 1
        guard held == 0 else { return }
        ending = Task { [weak self, grace] in
            try? await Task.sleep(for: grace)
            guard !Task.isCancelled else { return }
            self?.ending = nil
            self?.on = false
        }
    }

    final class Hold {
        private let calls: Calls

        fileprivate init(_ calls: Calls) { self.calls = calls }

        // A tab can be freed off the main thread.
        deinit {
            let calls = calls
            Task { @MainActor in calls.letGo() }
        }
    }
}
