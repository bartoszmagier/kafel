import AppKit
import Common

let computedLayoutRatioRange: ClosedRange<CGFloat> = 0.1 ... 0.9

extension Layout {
    /// Computed layouts derive every child's rect from the child's index instead of from per-child weights
    var isComputed: Bool {
        switch self {
            case .tiles, .accordion: false
            case .masterStack, .centeredMaster, .dwindle, .grid: true
        }
    }

    var defaultRatio: CGFloat? {
        switch self {
            case .masterStack: 0.6
            case .centeredMaster: 0.5
            case .dwindle: 0.5
            case .tiles, .accordion, .grid: nil
        }
    }
}

extension TilingContainer {
    var effectiveRatio: CGFloat {
        (ratio ?? layout.defaultRatio ?? 0.5).coerce(in: computedLayoutRatioRange)
    }

    /// How many columns (rows) share the space that the primary child doesn't take
    var secondaryShareCount: CGFloat {
        layout == .centeredMaster && children.count >= 3 ? 2 : 1
    }

    func computedRects(in rect: Rect) -> [Rect] {
        computedLayoutRects(layout, orientation, count: children.count, ratio: effectiveRatio, in: rect)
    }

    /// Index of the sibling that `direction` leads to from the child at `index`, or nil if there is none in this container
    @MainActor
    func neighborIndex(of index: Int, _ direction: CardinalDirection) -> Int? {
        if layout.isComputed {
            return mostRecent(among: computedLayoutNeighbors(of: index, direction, rects: computedRects(in: neighborSearchRect)))
        }
        let target = index + direction.focusOffset
        return orientation == direction.orientation && children.indices.contains(target) ? target : nil
    }

    /// The child whose rect touches the container's edge in `direction`, preferring the most recent one
    @MainActor
    func computedChild(snappedTo direction: CardinalDirection) -> TreeNode? {
        let rects = computedRects(in: neighborSearchRect)
        let distanceFromEdge: (Rect) -> CGFloat = switch direction {
            case .left: { $0.minX }
            case .right: { neighborSearchRect.maxX - $0.maxX }
            case .up: { $0.minY }
            case .down: { neighborSearchRect.maxY - $0.maxY }
        }
        let touching = rects.indices.filter { distanceFromEdge(rects[$0]) < 0.5 }
        return mostRecent(among: touching).map { children[$0] }
    }

    @MainActor
    private func mostRecent(among indices: [Int]) -> Int? {
        if indices.count <= 1 { return indices.first }
        return mruChildren.first(where: { indices.contains($0.ownIndex ?? -1) })?.ownIndex ?? indices.first
    }
}

// Computed layouts are scale-invariant, so neighbors can be resolved on a fixed rect without touching AX
private let neighborSearchRect = Rect(topLeftX: 0, topLeftY: 0, width: 1000, height: 1000)

func computedLayoutRects(_ layout: Layout, _ orientation: Orientation, count: Int, ratio: CGFloat, in rect: Rect) -> [Rect] {
    if count <= 0 { return [] }
    if count == 1 { return [rect] }
    switch layout {
        case .masterStack:
            let (master, stack) = rect.split(orientation, at: ratio)
            return [master] + stack.divide(orientation.opposite, into: count - 1)
        case .centeredMaster:
            if count == 2 {
                return computedLayoutRects(.masterStack, orientation, count: count, ratio: ratio, in: rect)
            }
            let side = (1 - ratio) / 2
            let (before, rest) = rect.split(orientation, at: side)
            let (master, after) = rest.split(orientation, at: ratio / (1 - side))
            let afterCount = count / 2
            let beforeCount = count - 1 - afterCount
            var afterRects = after.divide(orientation.opposite, into: afterCount)[...]
            var beforeRects = before.divide(orientation.opposite, into: beforeCount)[...]
            var result = [master]
            for i in 1 ..< count {
                result.append((i % 2 == 1 ? afterRects.popFirst() : beforeRects.popFirst()).orDie())
            }
            return result
        case .dwindle:
            var result: [Rect] = []
            var remaining = rect
            var splitOrientation = orientation
            for i in 0 ..< count - 1 {
                let (first, second) = remaining.split(splitOrientation, at: i == 0 ? ratio : 0.5)
                result.append(first)
                remaining = second
                splitOrientation = splitOrientation.opposite
            }
            return result + [remaining]
        case .grid:
            let cellsPerLine = Int(Double(count).squareRoot().rounded(.up))
            let lineCount = Int((Double(count) / Double(cellsPerLine)).rounded(.up))
            return rect.divide(orientation.opposite, into: lineCount).enumerated().flatMap { (lineIndex, line) in
                let cellsInThisLine = min(cellsPerLine, count - lineIndex * cellsPerLine)
                return line.divide(orientation, into: cellsInThisLine)
            }
        case .tiles, .accordion:
            return rect.divide(orientation, into: count)
    }
}

/// Insets every rect by half of the inner gap on each edge that touches another rect, but not on the container's outer edges
func applyInnerGaps(_ rects: [Rect], container: Rect, horizontal: CGFloat, vertical: CGFloat) -> [Rect] {
    let epsilon: CGFloat = 0.5
    return rects.map { r in
        let left = r.minX > container.minX + epsilon ? horizontal / 2 : 0
        let right = r.maxX < container.maxX - epsilon ? horizontal / 2 : 0
        let top = r.minY > container.minY + epsilon ? vertical / 2 : 0
        let bottom = r.maxY < container.maxY - epsilon ? vertical / 2 : 0
        return Rect(topLeftX: r.minX + left, topLeftY: r.minY + top, width: r.width - left - right, height: r.height - top - bottom)
    }
}

/// Indices of rects that lie in `direction` from `rects[index]` and overlap it on the perpendicular axis,
/// keeping only the closest ones with the largest overlap
func computedLayoutNeighbors(of index: Int, _ direction: CardinalDirection, rects: [Rect]) -> [Int] {
    guard let origin = rects.getOrNil(atIndex: index) else { return [] }
    let epsilon: CGFloat = 0.5
    let scored: [(index: Int, distance: CGFloat, overlap: CGFloat)] = rects.enumerated().compactMap { (i, r) in
        if i == index { return nil }
        let distance: CGFloat = switch direction {
            case .left: origin.minX - r.maxX
            case .right: r.minX - origin.maxX
            case .up: origin.minY - r.maxY
            case .down: r.minY - origin.maxY
        }
        let overlap: CGFloat = switch direction.orientation {
            case .h: min(origin.maxY, r.maxY) - max(origin.minY, r.minY)
            case .v: min(origin.maxX, r.maxX) - max(origin.minX, r.minX)
        }
        return distance > -epsilon && overlap > epsilon ? (i, distance, overlap) : nil
    }
    guard let minDistance = scored.map(\.distance).min() else { return [] }
    let closest = scored.filter { $0.distance - minDistance < epsilon }
    let maxOverlap = closest.map(\.overlap).max().orDie()
    return closest.filter { maxOverlap - $0.overlap < epsilon }.map(\.index)
}

extension Rect {
    func split(_ orientation: Orientation, at fraction: CGFloat) -> (Rect, Rect) {
        switch orientation {
            case .h:
                let firstWidth = width * fraction
                return (
                    Rect(topLeftX: minX, topLeftY: minY, width: firstWidth, height: height),
                    Rect(topLeftX: minX + firstWidth, topLeftY: minY, width: width - firstWidth, height: height),
                )
            case .v:
                let firstHeight = height * fraction
                return (
                    Rect(topLeftX: minX, topLeftY: minY, width: width, height: firstHeight),
                    Rect(topLeftX: minX, topLeftY: minY + firstHeight, width: width, height: height - firstHeight),
                )
        }
    }

    func divide(_ orientation: Orientation, into parts: Int) -> [Rect] {
        if parts <= 0 { return [] }
        let step = getDimension(orientation) / CGFloat(parts)
        return (0 ..< parts).map { i in
            switch orientation {
                case .h: Rect(topLeftX: minX + CGFloat(i) * step, topLeftY: minY, width: step, height: height)
                case .v: Rect(topLeftX: minX, topLeftY: minY + CGFloat(i) * step, width: width, height: step)
            }
        }
    }
}
