import Common
import Foundation

let configDotfileName = ".kafel.toml"
func findCustomConfigUrl() -> ConfigFile {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let xdgConfigHome = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(filePath: $0) }
        ?? home.appending(path: ".config/")
    return switch serverArgs.configLocation {
        case let configLocation?: existingConfig(among: [URL(filePath: configLocation)])
        case nil: findCustomConfigUrl(home: home, xdgConfigHome: xdgConfigHome)
    }
}

func findCustomConfigUrl(home: URL, xdgConfigHome: URL) -> ConfigFile {
    existingConfig(among: [home.appending(path: configDotfileName), xdgConfigHome.appending(path: "kafel").appending(path: "kafel.toml")])
}

private func existingConfig(among candidates: [URL]) -> ConfigFile {
    let existingCandidates = candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
    return switch existingCandidates.count {
        case 0: .noCustomConfigExists
        case 1: .file(existingCandidates.first.orDie())
        default: .ambiguousConfigError(existingCandidates)
    }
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
