public struct CommandBarCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .commandBar,
        help: command_bar_help_generated,
        flags: [:],
        posArgs: [],
    )
}
