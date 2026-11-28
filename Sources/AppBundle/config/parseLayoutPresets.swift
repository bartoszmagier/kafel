import AppKit
import Common

struct LayoutPreset: ConvenienceMutable, Equatable, Sendable {
    var layout: Layout? = nil
    var orientation: Orientation? = nil
    var ratio: CGFloat? = nil
    /// App bundle ids in the order their windows are tiled. Windows of other apps follow, keeping their relative order
    var order: [String] = []
    /// App bundle id to the region its windows are floated into
    var place: [String: PlacementRegion] = [:]
}

private let layoutPresetParser: [String: any ParserProtocol<LayoutPreset>] = [
    "layout": Parser(\.layout) { raw, backtrace in parseLayout(raw, backtrace).map(Optional.init) },
    "orientation": Parser(\.orientation, parsePresetOrientation),
    "ratio": Parser(\.ratio, parsePresetRatio),
    "order": Parser(\.order, parseArrayOfStrings),
    "place": Parser(\.place, parsePresetPlacements),
]

func parseLayoutPresets(_ raw: OrderedJson, _ backtrace: ConfigBacktrace, _ c: inout ConfigParserContext) -> [String: LayoutPreset] {
    guard let rawTable = raw.asDictOrNil else {
        c.errors += [expectedActualTypeDiagnostic(expected: .table, actual: raw.tomlType, backtrace)]
        return [:]
    }
    var result: [String: LayoutPreset] = [:]
    for (name, rawPreset) in rawTable {
        result[name] = parseTable(rawPreset, LayoutPreset(), layoutPresetParser, backtrace + .key(name), &c)
    }
    return result
}

func parseWorkspacePresets(_ raw: OrderedJson, _ backtrace: ConfigBacktrace, _ c: inout ConfigParserContext) -> [String: String] {
    guard let rawTable = raw.asDictOrNil else {
        c.errors += [expectedActualTypeDiagnostic(expected: .table, actual: raw.tomlType, backtrace)]
        return [:]
    }
    var result: [String: String] = [:]
    for (workspace, rawPreset) in rawTable {
        if let preset = parseString(rawPreset, backtrace + .key(workspace)).getOrNil(appendErrorTo: &c.errors) {
            result[workspace] = preset
        }
    }
    return result
}

/// Runs after the whole config is parsed, because TOML tables can come in any order
func validateWorkspacePresets(_ config: Config, _ c: inout ConfigParserContext) {
    for (workspace, preset) in config.workspacePresets.sorted(by: { $0.key < $1.key }) where config.layoutPresets[preset] == nil {
        c.errors.append(.init(.rootKey("workspace-presets") + .key(workspace), "Unknown layout preset '\(preset)'. Define it in [layout-presets.\(preset)]"))
    }
}

private func parsePresetOrientation(_ raw: OrderedJson, _ backtrace: ConfigBacktrace) -> ResOrConfigParseDiagnostic<Orientation?> {
    parseString(raw, backtrace).flatMap {
        switch $0 {
            case "horizontal": .success(.h)
            case "vertical": .success(.v)
            default: .failure(.init(backtrace, "Can't parse orientation '\($0)'. Possible values: (horizontal|vertical)"))
        }
    }
}

private func parsePresetRatio(_ raw: OrderedJson, _ backtrace: ConfigBacktrace) -> ResOrConfigParseDiagnostic<CGFloat?> {
    let fraction: Double? = if let percent = raw.asIntOrNil {
        Double(percent) / 100
    } else if let string = raw.asStringOrNil {
        parseFraction(string)
    } else {
        nil
    }
    guard let fraction else {
        return .failure(.init(backtrace, "Can't parse ratio. Use a percentage, like 65 or '65%', or a fraction, like '0.65'"))
    }
    let range = computedLayoutRatioRange
    guard range.contains(CGFloat(fraction)) else {
        return .failure(.init(backtrace, "ratio must be between \(Int(range.lowerBound * 100))% and \(Int(range.upperBound * 100))%"))
    }
    return .success(CGFloat(fraction))
}

private func parsePresetPlacements(
    _ raw: OrderedJson,
    _ backtrace: ConfigBacktrace,
    _ c: inout ConfigParserContext,
) -> [String: PlacementRegion] {
    guard let rawTable = raw.asDictOrNil else {
        c.errors += [expectedActualTypeDiagnostic(expected: .table, actual: raw.tomlType, backtrace)]
        return [:]
    }
    var result: [String: PlacementRegion] = [:]
    for (appId, rawRegion) in rawTable {
        let backtrace = backtrace + .key(appId)
        let region = parseString(rawRegion, backtrace).flatMap { PlacementRegion.parse($0).toParsedConfig(backtrace) }
        if let region = region.getOrNil(appendErrorTo: &c.errors) {
            result[appId] = region
        }
    }
    return result
}
