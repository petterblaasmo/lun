import Foundation

/// How Lun comes back after Restart (Updater.relaunch): a shell, started
/// before the quit, that waits for this process to be gone and then asks
/// macOS to open the bundle again. Foundation only, so the relaunch probe
/// (Tests/relaunch_probe.sh) compiles this very file into a throwaway app.
///
/// Waiting for the process alone wasn't enough: LaunchServices can still
/// list an app for a moment after it has exited, and `open` in that moment
/// talks to the app that is gone. It fails with -600 (procNotFound) and
/// nothing opens, or it says it worked and nothing opens. So the shell also
/// waits for LaunchServices to let go of it (`lsappinfo`, five seconds at
/// most), then opens the bundle and looks for the app to be listed again,
/// trying `open` again, five times at most, while it isn't. Another `open`
/// does no harm: an app that is running, or starting, only comes forward.
enum Relaunch {
    /// $1 is the pid to outlive, $2 the bundle identifier to see come back
    /// (empty: not looked for); the rest is the `open` command, run as given
    /// and never through the shell's parser.
    static let script = """
        pid=$1; id=$2; shift 2
        while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done
        n=0
        while [ $n -lt 50 ] && [ -n "$(/usr/bin/lsappinfo find pid="$pid" 2>/dev/null)" ]; do sleep 0.1; n=$((n+1)); done
        n=0
        while :; do
          if "$@"; then
            [ -z "$id" ] && exit 0
            m=0
            while [ $m -lt 30 ]; do
              [ -n "$(/usr/bin/lsappinfo find bundleid="$id" 2>/dev/null)" ] && exit 0
              sleep 0.1; m=$((m+1))
            done
          fi
          n=$((n+1)); [ $n -ge 5 ] && exit 1
          sleep 0.5
        done
        """

    /// `/bin/sh`'s arguments. `alone`: no other Lun is running. With one
    /// running (a folder of its own, --user-data-dir), its being listed says
    /// nothing of this one, so only `open` itself is asked.
    static func arguments(pid: Int32, bundleIdentifier: String?, alone: Bool, open command: [String]) -> [String] {
        ["-c", script, "sh", String(pid), alone ? bundleIdentifier ?? "" : ""] + command
    }

    /// `open` and what to give it: the bundle, and for a test run the
    /// variables that made it one, since `open` starts from a fresh
    /// environment and a relaunch must not land on the real data.
    /// - `alone`: see `arguments`. With another Lun running, a plain `open`
    ///   only brings that one forward, and this one stayed away: `-n` starts
    ///   it anyway. The lock on its folder (InstanceLock) keeps it to one.
    /// - `background`: Lun wasn't in front when it quit, so it doesn't come
    ///   back over what is.
    /// - `root`: a Lun with a folder of its own comes back to that folder.
    static func open(bundle: String, environment: [String: String], root: String? = nil,
                     alone: Bool = true, background: Bool = false) -> [String] {
        var arguments = ["/usr/bin/open"]
        if !alone { arguments.append("-n") }
        if background { arguments.append("-g") }
        for key in ["SEARCH_PROBE", "SEARCH_FEED"] {
            if let value = environment[key] { arguments += ["--env", "\(key)=\(value)"] }
        }
        arguments.append(bundle)
        if let root { arguments += ["--args", "--user-data-dir", root] }
        return arguments
    }
}
