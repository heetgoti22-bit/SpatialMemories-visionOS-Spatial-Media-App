import Foundation

/// The three interaction designs compared in the user study.
public enum LayoutStyle: String, CaseIterable, Identifiable, Sendable {
    /// Cards on a curve in front of the user.
    case arc
    /// A timeline pinned to a real wall.
    case wall
    /// One memory at a time, pinch to flip.
    case stack

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .arc: "Arc"
        case .wall: "Wall timeline"
        case .stack: "Stack"
        }
    }

    /// How many cards one page holds.
    public var pageSize: Int {
        switch self {
        case .arc: 16
        case .wall: 15
        case .stack: 12
        }
    }
}

/// Splits a long list into pages.
public struct Pager: Sendable, Equatable {
    public let count: Int
    public let pageSize: Int
    public private(set) var page = 0

    public init(count: Int, pageSize: Int, page: Int = 0) {
        self.count = max(0, count)
        self.pageSize = max(1, pageSize)
        go(to: page)
    }

    public var pageCount: Int { max(1, (count + pageSize - 1) / pageSize) }
    public var range: Range<Int> { min(page * pageSize, count)..<min((page + 1) * pageSize, count) }
    public var hasNext: Bool { page + 1 < pageCount }
    public var hasPrevious: Bool { page > 0 }

    public mutating func go(to newPage: Int) { page = min(max(newPage, 0), pageCount - 1) }
}

/// Cards on one or more rows of a curve around the user, who stands at the origin.
public struct ArcLayout: Sendable {
    /// Metres from the user.
    public var radius: Float = 1.6
    /// Eye level; the origin is on the floor.
    public var height: Float = 1.35
    public var spanDegrees: Float = 120
    /// A few cards stay together in front of the user and do not spread to the edges, where nobody would see them.
    public var maxStepDegrees: Float = 20
    /// A longer list continues on another row.
    public var maxPerRow = 8
    public var rowSpacing: Float = 0.34

    public init() {}

    /// Rows fill from the top and are centred on `height`. Every card faces the user.
    public func placements(count: Int) -> [CardPose] {
        guard count > 0 else { return [] }
        let perRow = max(1, maxPerRow)
        let rows = (count + perRow - 1) / perRow
        // Spread the cards evenly, so the last row is not left with a single card.
        let base = count / rows, extra = count % rows
        return (0..<rows).flatMap { row -> [CardPose] in
            let inRow = base + (row < extra ? 1 : 0)
            let y = height + (Float(rows - 1) / 2 - Float(row)) * rowSpacing
            let span = min(spanDegrees, maxStepDegrees * Float(inRow - 1)) * .pi / 180
            return (0..<inRow).map { i in
                let t: Float = inRow == 1 ? 0.5 : Float(i) / Float(inRow - 1)
                let angle = -span / 2 + t * span
                return CardPose(position: SIMD3(radius * sin(angle), y, -radius * cos(angle)), yaw: -angle)
            }
        }
    }
}

/// A timeline on a flat wall: oldest at the left, wrapping onto further rows.
public struct WallLayout: Sendable {
    public var cardSize = SIMD2<Float>(0.32, 0.24)
    public var spacing: Float = 0.06
    public var maxColumns = 5
    /// How far cards float off the wall, so they do not flicker into it.
    public var gap: Float = 0.01

    public init() {}

    public func placements(count: Int, on wall: Surface) -> [CardPose] {
        guard count > 0, let centre = wall.cardPose(at: wall.center, gap: gap) else { return [] }
        let step = cardSize + SIMD2(repeating: spacing)
        // Never wider than the wall itself.
        let fitting = Int((wall.extent.x + spacing) / step.x)
        let columns = max(1, min(maxColumns, fitting, count))
        let rows = (count + columns - 1) / columns
        return (0..<count).map { i in
            let x = (Float(i % columns) - Float(columns - 1) / 2) * step.x
            let y = (Float(rows - 1) / 2 - Float(i / columns)) * step.y
            var pose = centre
            pose.position += pose.right * x + pose.up * y
            return pose
        }
    }
}

/// One card at a time, with the next few waiting behind it.
public struct StackLayout: Sendable {
    public var distance: Float = 1.1
    public var height: Float = 1.3
    public var depthSpacing: Float = 0.06
    public var rise: Float = 0.035
    /// Cards visible at once, including the front one.
    public var visibleCount = 4

    public init() {}

    /// One entry per card; `nil` means the card is hidden. After the last card the stack starts again.
    public func placements(count: Int, front: Int) -> [CardPose?] {
        guard count > 0 else { return [] }
        return (0..<count).map { i in
            let depth = ((i - front) % count + count) % count
            guard depth < visibleCount else { return nil }
            return CardPose(position: SIMD3(0, height + Float(depth) * rise, -distance - Float(depth) * depthSpacing))
        }
    }
}
