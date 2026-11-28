import AppKit
import Common

struct CommandBarCommand: Command {
    let args: CommandBarCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        await CommandBarPanel.shared.open()
        return .succ
    }
}
