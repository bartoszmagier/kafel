public struct ApplyPresetCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .applyPreset,
        help: apply_preset_help_generated,
        flags: [
            "--workspace": workspaceSubArgParser(),
        ],
        posArgs: [newMandatoryPosArgParser(\.presetName, consumeStrCliArg, placeholder: "<preset-name>")],
    )

    public var presetName: Lateinit<String> = .uninitialized
}
