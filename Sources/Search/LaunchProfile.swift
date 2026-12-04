import Foundation

// `--profile Work` or `--profile=Work` on the command line: this launch's
// first window opens in that profile, made if there is none of that name
// (#695). One launch's choice only: the profile the app comes back to next
// time is left as it was.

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
            let profile = profiles.list.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
                ?? profiles.add(named: name)
            profileID = profile.id
        }
    }

    /// For tests: the next launch, which was given no --profile.
    static func reset() {
        profileID = nil
        error = nil
    }
}
