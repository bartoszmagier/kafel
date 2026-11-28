public struct TileCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .tile,
        help: tile_help_generated,
        flags: [
            "--window-id": windowIdSubArgParser(),
        ],
        posArgs: [newMandatoryPosArgParser(\.position, { .init(parseEnum($0.arg, Position.self), advanceBy: 1) }, placeholder: Position.unionLiteral)],
    )

    public var position: Lateinit<Position> = .uninitialized

    public enum Position: String, CaseIterable, Equatable, Sendable {
        case left, right, top, bottom, center
    }
}
