public struct ApplyPresetCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .applyPreset,
        help: apply_preset_help_generated,
        flags: [
            "--workspace": workspaceSubArgParser(),
        ],
        posArgs: [newOptionalPosArgParser(\.presetName, consumeStrCliArg)],
    )

    /// nil applies the preset that `[workspace-presets]` maps to the workspace
    public var presetName: String? = nil
}
