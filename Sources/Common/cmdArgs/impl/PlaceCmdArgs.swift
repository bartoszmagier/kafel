public struct PlaceCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .place,
        help: place_help_generated,
        flags: [
            "--window-id": windowIdSubArgParser(),
            "--size": singleValueSubArgParser(\.size, "<width>x<height>", PlacementSize.parse),
        ],
        posArgs: [newMandatoryPosArgParser(\.regions, parseRegions, placeholder: "<region>...")],
    )

    public var regions: Lateinit<[PlacementRegion]> = .uninitialized
    public var size: PlacementSize? = nil

    public init(rawArgs: [String], regions: [PlacementRegion]) {
        self.commonState = .init(rawArgs.slice)
        self.regions = .initialized(regions)
    }
}

private func parseRegions(input: PosArgParserInput) -> ParsedCliArgs<[PlacementRegion]> {
    let args = input.nonFlagArgs()
    var result: [PlacementRegion] = []
    for (i, arg) in args.enumerated() {
        switch PlacementRegion.parse(arg) {
            case .success(let region): result.append(region)
            case .failure(let msg): return .fail(msg, advanceBy: i + 1)
        }
    }
    return .succ(result, advanceBy: args.count)
}
