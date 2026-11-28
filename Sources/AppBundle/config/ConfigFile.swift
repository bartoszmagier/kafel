import Common
import Foundation

let configDotfileName = ".kafel.toml"
func findCustomConfigUrl() -> ConfigFile {
    switch serverArgs.configLocation {
        case let configLocation?: existingConfig(among: [URL(filePath: configLocation)])
        case nil: findCustomConfigUrl(home: FileManager.default.homeDirectoryForCurrentUser, xdgConfigHome: xdgConfigHome())
    }
}

private func xdgConfigHome() -> URL {
    ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(filePath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/")
}

func findCustomConfigUrl(home: URL, xdgConfigHome: URL) -> ConfigFile {
    existingConfig(among: [home.appending(path: configDotfileName), xdgConfigFileUrl(xdgConfigHome)])
}

private func xdgConfigFileUrl(_ xdgConfigHome: URL) -> URL {
    xdgConfigHome.appending(path: "kafel").appending(path: "kafel.toml")
}

/// The config file to edit. If there is none yet, the default config is copied to ~/.config/kafel/kafel.toml first
func customConfigUrlCreatingIfNeeded() -> URL? {
    switch findCustomConfigUrl() {
        case .file(let url): return url
        case .ambiguousConfigError: return nil
        case .noCustomConfigExists:
            let url = serverArgs.configLocation.map { URL(filePath: $0) } ?? xdgConfigFileUrl(xdgConfigHome())
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? FileManager.default.copyItem(at: defaultConfigUrl, to: url)) != nil else { return nil }
            return url
    }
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
