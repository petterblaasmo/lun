import Foundation

// `--profile Work` or `--profile=Work` on the command line: this launch's
// first window opens in that profile, made if there is none of that name
// (#695). One launch's choice only: the profile the app comes back to next
// time is left as it was. Web addresses after it open there, in tabs of
// that window (Links.quietly). Given to a second Lun while one is running
// (`open -n -g -a Lun --args --profile Work <url>`), they go to that one,
// quietly, and only to a profile it already has (Handover.toProfile, #1479).

enum ProfileLaunchArguments {
    enum ParseError: Error, Equatable, LocalizedError {
        case missingName
        case emptyName
        case repeated

        var errorDescription: String? {
            switch self {
            case .missingName: "--profile needs the name of a profile after it."
            case .emptyName: "--profile needs a name that isn't empty."
            case .repeated: "--profile can be given only once."
            }
        }
    }

    /// The name asked for, nil when nobody asked. The first argument is the
    /// program itself; anything that isn't --profile is left to others.
    static func parse(_ arguments: [String]) -> Result<String?, ParseError> {
        var selected: String?
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            let value: String
            if argument == "--profile" {
                // A flag right after it is a name forgotten, not a name.
                guard index + 1 < arguments.count, !arguments[index + 1].hasPrefix("-") else {
                    return .failure(.missingName)
                }
                index += 1
                value = arguments[index]
            } else if argument.hasPrefix("--profile=") {
                value = String(argument.dropFirst("--profile=".count))
            } else {
                index += 1
                continue
            }
            guard selected == nil else { return .failure(.repeated) }
            let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return .failure(.emptyName) }
            selected = name
            index += 1
        }
        return .success(selected)
    }

    /// The web addresses on the command line, in order: what
    /// `--profile NAME <url>` opens in that profile (#1479). The name after
    /// --profile is never one, nor is anything but http and https with a
    /// host.
    static func links(_ arguments: [String]) -> [URL] {
        var links: [URL] = []
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            index += argument == "--profile" ? 2 : 1
            guard let url = URL(string: argument), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", !(url.host ?? "").isEmpty else { continue }
            links.append(url)
        }
        return links
    }
}

@MainActor
enum LaunchProfile {
    /// The profile this launch's first window opens in, nil for an ordinary
    /// launch.
    private(set) static var profileID: UUID?
    /// What was wrong with the arguments: the launch says so and stops,
    /// rather than opening some other profile without a word.
    private(set) static var error: String?

    static func configure(arguments: [String]) {
        profileID = nil
        error = nil
        switch ProfileLaunchArguments.parse(arguments) {
        case .failure(let problem):
            error = problem.localizedDescription
        case .success(nil):
            break
        case .success(let name?):
            let profiles = Profiles.shared
            let profile = Profiles.named(name, in: profiles.list) ?? profiles.add(named: name)
            profileID = profile.id
        }
    }

    /// For tests: the next launch, which was given no --profile.
    static func reset() {
        profileID = nil
        error = nil
    }
}
