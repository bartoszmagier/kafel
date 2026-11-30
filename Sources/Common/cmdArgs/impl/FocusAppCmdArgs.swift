public struct FocusAppCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .focusApp,
        help: focus_app_help_generated,
        flags: [:],
        posArgs: [newMandatoryPosArgParser(\.appBundleId, consumeStrCliArg, placeholder: "<app-bundle-id>")],
    )

    public var appBundleId: Lateinit<String> = .uninitialized
}
