import AppKit
import Common

struct ResizeCommand: Command {
    let args: ResizeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }

        let candidates = target.windowOrNil?.parentsWithSelf
            .filter { ($0.parent as? TilingContainer).map { $0.layout == .tiles || $0.layout.defaultRatio != nil } == true }
            ?? []

        let orientation: Orientation?
        let parent: TilingContainer?
        let node: TreeNode?
        switch args.dimension.val {
            case .width:
                orientation = .h
                node = candidates.first(where: { ($0.parent as? TilingContainer)?.orientation == orientation })
                parent = node?.parent as? TilingContainer
            case .height:
                orientation = .v
                node = candidates.first(where: { ($0.parent as? TilingContainer)?.orientation == orientation })
                parent = node?.parent as? TilingContainer
            case .smart:
                node = candidates.first
                parent = node?.parent as? TilingContainer
                orientation = parent?.orientation
            case .smartOpposite:
                orientation = (candidates.first?.parent as? TilingContainer)?.orientation.opposite
                node = candidates.first(where: { ($0.parent as? TilingContainer)?.orientation == orientation })
                parent = node?.parent as? TilingContainer
        }
        guard let parent else {
            if target.windowOrNil?.parent is TilingContainer {
                return .fail(io.err("No resizable container in this direction. Accordion and grid layouts can't be resized"))
            }
            return .fail(io.err("resize command doesn't support floating windows yet https://github.com/nikitabobko/AeroSpace/issues/9"))
        }
        guard let orientation else { return .fail }
        guard let node else { return .fail }
        if parent.layout.isComputed {
            return resizeComputedLayout(parent, node, orientation, args.units.val)
        }
        let diff: CGFloat = switch args.units.val {
            case .set(let unit): CGFloat(unit) - node.getWeight(orientation)
            case .add(let unit): CGFloat(unit)
            case .subtract(let unit): -CGFloat(unit)
        }

        guard let childDiff = diff.div(parent.children.count - 1) else { return .fail }
        parent.children.lazy
            .filter { $0 != node }
            .forEach { $0.setWeight(parent.orientation, $0.getWeight(parent.orientation) - childDiff) }

        node.setWeight(orientation, node.getWeight(orientation) + diff)
        return .succ
    }
}

@MainActor
private func resizeComputedLayout(_ parent: TilingContainer, _ node: TreeNode, _ orientation: Orientation, _ units: ResizeCmdArgs.Units) -> BinaryExitCode {
    let size = (parent.lastAppliedLayoutPhysicalRect ?? parent.nodeWorkspace?.workspaceMonitor.visibleRectPaddedByOuterGaps)?
        .getDimension(orientation)
    guard let size, size > 0 else { return .fail }
    let isPrimary = node.ownIndex == 0
    let share = isPrimary ? 1 : -parent.secondaryShareCount
    let current = parent.effectiveRatio
    let newRatio: CGFloat = switch units {
        case .set(let unit): isPrimary ? CGFloat(unit) / size : 1 + share * CGFloat(unit) / size
        case .add(let unit): current + share * CGFloat(unit) / size
        case .subtract(let unit): current - share * CGFloat(unit) / size
    }
    parent.ratio = newRatio.coerce(in: computedLayoutRatioRange)
    return .succ
}
