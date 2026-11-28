import Common
import Foundation

let configDotfileName = ".kafel.toml"
func findCustomConfigUrl() -> ConfigFile {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let xdgConfigHome = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(filePath: $0) }
        ?? home.appending(path: ".config/")
    return switch serverArgs.configLocation {
        case let configLocation?: firstExistingConfig(in: [[URL(filePath: configLocation)]])
        case nil: findCustomConfigUrl(home: home, xdgConfigHome: xdgConfigHome)
    }
}

func findCustomConfigUrl(home: URL, xdgConfigHome: URL) -> ConfigFile {
    firstExistingConfig(in: [
        [home.appending(path: configDotfileName), xdgConfigHome.appending(path: "kafel").appending(path: "kafel.toml")],
        // Kafel is a fork of AeroSpace, so an existing AeroSpace config is used until a Kafel config is created
        [home.appending(path: ".aerospace.toml"), xdgConfigHome.appending(path: "aerospace").appending(path: "aerospace.toml")],
    ])
}

private func firstExistingConfig(in candidateGroups: [[URL]]) -> ConfigFile {
    for candidates in candidateGroups {
        let existingCandidates = candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
        switch existingCandidates.count {
            case 0: continue
            case 1: return .file(existingCandidates.first.orDie())
            default: return .ambiguousConfigError(existingCandidates)
        }
    }
    return .noCustomConfigExists
}

enum ConfigFile {
    case file(URL), ambiguousConfigError(_ candidates: [URL]), noCustomConfigExists

    var urlOrNil: URL? {
        return switch self {
            case .file(let url): url
            case .ambiguousConfigError, .noCustomConfigExists: nil
        }
    }
}
