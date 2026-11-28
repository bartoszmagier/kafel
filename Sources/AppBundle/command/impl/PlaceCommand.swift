import AppKit
import Common

struct PlaceCommand: Command {
    let args: PlaceCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
        switch window.windowParentCases {
            case .floatingWindowsContainer, .tilingContainer: break
            case .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer, .macosMinimizedWindowsContainer:
                return .fail(io.err("Can't place macOS fullscreen, minimized windows or windows of hidden apps"))
            case .macosPopupWindowsContainer, .unbound:
                return .fail(io.err(bugPrompt()))
        }
        let regions = args.size.map { size in args.regions.val.map { .sized($0, width: size.width, height: size.height) } }
            ?? args.regions.val
        let monitor = target.workspace.workspaceMonitor
        let windowSize = await window.sizeForPlacement()
        let candidates = regions.map { $0.rect(on: monitor, windowSize: windowSize) }
        // Tiling windows always start the cycle from the first region, even if their tiled frame happens to match one
        let currentRect = window.isFloating ? try? await window.getAxRect(.nonCancellable) : nil
        let currentIndex = currentRect.flatMap { current in candidates.firstIndex(where: { $0?.isApproximately(current) == true }) }
        let nextIndex = currentIndex.map { ($0 + 1) % regions.count } ?? 0
        guard let rect = candidates[nextIndex] else {
            return .fail(io.err("Can't center the window: its size is unknown"))
        }
        window.place(regions[nextIndex], rect, on: target.workspace)
        return .succ
    }
}

extension Window {
    @MainActor
    func sizeForPlacement() async -> CGSize? {
        let current = try? await getAxSize(.nonCancellable)
        return isFloating ? current : (lastFloatingSize ?? current)
    }

    @MainActor
    func place(_ region: PlacementRegion, _ rect: Rect, on workspace: Workspace) {
        if parent !== workspace.floatingWindowsContainer {
            bindAsFloatingWindow(to: workspace)
        }
        placement = region
        setAxFrame(rect.topLeftCorner, rect.size)
    }
}

extension PlacementRegion {
    @MainActor
    func rect(on monitor: Monitor, windowSize: CGSize?) -> Rect? {
        let area = monitor.visibleRectPaddedByOuterGaps
        if case .sized(let region, let width, let height) = self {
            let size = CGSize(width: min(width, area.width), height: min(height, area.height))
            return region.rect(on: monitor, windowSize: size)?.aligning(size, towardEdgesOf: area)
        }
        if let f = fractions {
            let region = Rect(
                topLeftX: area.minX + area.width * f.x,
                topLeftY: area.minY + area.height * f.y,
                width: area.width * f.width,
                height: area.height * f.height,
            )
            let gaps = ResolvedGaps(gaps: config.gaps, monitor: monitor)
            return applyInnerGaps([region], container: area, horizontal: CGFloat(gaps.inner.horizontal), vertical: CGFloat(gaps.inner.vertical))
                .first
        }
        guard let windowSize else { return nil }
        let width = min(windowSize.width, area.width)
        let height = min(windowSize.height, area.height)
        return Rect(
            topLeftX: area.minX + (area.width - width) / 2,
            topLeftY: area.minY + (area.height - height) / 2,
            width: width,
            height: height,
        )
    }
}

extension Rect {
    /// A rect of `size` inside this one, pushed against the edges of `area` that this rect touches, and centered otherwise
    func aligning(_ size: CGSize, towardEdgesOf area: Rect) -> Rect {
        func start(_ min: CGFloat, _ max: CGFloat, _ areaMin: CGFloat, _ areaMax: CGFloat, _ length: CGFloat) -> CGFloat {
            let touchesStart = abs(min - areaMin) < 0.5
            let touchesEnd = abs(max - areaMax) < 0.5
            if touchesStart && !touchesEnd { return min }
            if touchesEnd && !touchesStart { return max - length }
            return min + (max - min - length) / 2
        }
        return Rect(
            topLeftX: start(minX, maxX, area.minX, area.maxX, size.width),
            topLeftY: start(minY, maxY, area.minY, area.maxY, size.height),
            width: size.width,
            height: size.height,
        )
    }

    /// Apps like terminals snap their size to a character grid, so exact equality never holds after a resize
    func isApproximately(_ other: Rect, tolerance: CGFloat = 20) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance &&
            abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}
