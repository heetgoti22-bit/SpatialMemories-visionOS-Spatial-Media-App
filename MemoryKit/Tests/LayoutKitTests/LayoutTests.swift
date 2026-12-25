import XCTest
@testable import LayoutKit

private func length(_ v: SIMD3<Float>) -> Float { dot(v, v).squareRoot() }

private func assertClose(_ a: SIMD3<Float>, _ b: SIMD3<Float>, accuracy: Float = 1e-4,
                         file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertLessThan(length(a - b), accuracy, "\(a) is not \(b)", file: file, line: line)
}

private func assertValidAxes(_ pose: CardPose, file: StaticString = #filePath, line: UInt = #line) {
    assertClose(cross(pose.right, pose.up), pose.forward, file: file, line: line)
    for axis in [pose.right, pose.up, pose.forward] { XCTAssertEqual(length(axis), 1, accuracy: 1e-4, file: file, line: line) }
}

final class ArcLayoutTests: XCTestCase {
    private let layout = ArcLayout()

    func testAFewCardsStayInFrontOfTheUser() {
        let angles = layout.placements(count: 2).map { atan2($0.position.x, -$0.position.z) * 180 / .pi }
        XCTAssertEqual(angles[0], -10, accuracy: 0.01)
        XCTAssertEqual(angles[1], 10, accuracy: 0.01)
    }

    func testCount() {
        for count in [0, 1, 2, 8, 9, 16, 40] { XCTAssertEqual(layout.placements(count: count).count, count) }
        XCTAssertTrue(layout.placements(count: -1).isEmpty)
    }

    func testSingleCardIsStraightAhead() {
        assertClose(layout.placements(count: 1)[0].position, SIMD3(0, layout.height, -layout.radius))
    }

    func testRadiusSpanAndFacing() {
        let poses = layout.placements(count: 7)
        for pose in poses {
            assertValidAxes(pose)
            var flat = pose.position
            flat.y = 0
            XCTAssertEqual(length(flat), layout.radius, accuracy: 1e-4)
            assertClose(pose.forward, -flat / layout.radius)
        }
        XCTAssertEqual(poses[0].yaw, .pi / 3, accuracy: 1e-4)
    }

    func testSymmetry() {
        let poses = layout.placements(count: 6)
        for (a, b) in zip(poses, poses.reversed()) {
            assertClose(a.position, b.position * SIMD3(-1, 1, 1))
        }
    }

    func testRowsAreBalancedAndCentred() {
        let heights = layout.placements(count: 9).map(\.position.y)
        XCTAssertEqual(heights.filter { $0 > layout.height }.count, 5)
        XCTAssertEqual(heights.filter { $0 < layout.height }.count, 4)
        XCTAssertEqual(heights.max()! + heights.min()!, 2 * layout.height, accuracy: 1e-4)
    }
}

final class WallLayoutTests: XCTestCase {
    func testTimelineReadsLeftToRightThenDown() {
        let wall = Surface.virtualWall()
        let poses = WallLayout().placements(count: 7, on: wall)
        XCTAssertEqual(poses.count, 7)
        XCTAssertLessThan(poses[0].position.x, poses[1].position.x)
        XCTAssertLessThan(poses[5].position.y, poses[0].position.y)
        for pose in poses {
            assertValidAxes(pose)
            assertClose(pose.forward, SIMD3(0, 0, 1))
            XCTAssertEqual(pose.position.z, wall.center.z + 0.01, accuracy: 1e-4)
        }
    }

    func testNarrowWallUsesFewerColumns() {
        let wall = Surface(kind: .wall, center: .zero, axisX: SIMD3(1, 0, 0), axisY: SIMD3(0, 1, 0),
                           extent: SIMD2(0.8, 2), viewer: SIMD3(0, 0, 1))!
        let columns = Set(WallLayout().placements(count: 6, on: wall).map { ($0.position.x * 1000).rounded() })
        XCTAssertEqual(columns.count, 2)
        XCTAssertTrue(WallLayout().placements(count: 0, on: wall).isEmpty)
    }
}

final class StackLayoutTests: XCTestCase {
    func testFrontCardIsNearestAndRestIsHidden() throws {
        let layout = StackLayout()
        let poses = layout.placements(count: 6, front: 4)
        XCTAssertEqual(poses.map { $0 != nil }, [true, true, false, false, true, true])
        let front = try XCTUnwrap(poses[4]), next = try XCTUnwrap(poses[5]), wrapped = try XCTUnwrap(poses[0])
        XCTAssertGreaterThan(front.position.z, next.position.z)
        XCTAssertGreaterThan(next.position.z, wrapped.position.z)
        XCTAssertEqual(front.yaw, 0)
    }

    func testWrapsInBothDirections() {
        let layout = StackLayout()
        XCTAssertEqual(layout.placements(count: 5, front: -1), layout.placements(count: 5, front: 4))
        XCTAssertTrue(layout.placements(count: 0, front: 0).isEmpty)
    }
}

final class PagerTests: XCTestCase {
    func testPages() {
        var pager = Pager(count: 20, pageSize: 8)
        XCTAssertEqual(pager.pageCount, 3)
        XCTAssertEqual(pager.range, 0..<8)
        XCTAssertFalse(pager.hasPrevious)
        pager.go(to: 99)
        XCTAssertEqual(pager.range, 16..<20)
        XCTAssertFalse(pager.hasNext)
        XCTAssertEqual(Pager(count: 0, pageSize: 8).range, 0..<0)
        XCTAssertEqual(LayoutStyle.allCases.map(\.title).count, Set(LayoutStyle.allCases.map(\.title)).count)
        XCTAssertTrue(LayoutStyle.allCases.allSatisfy { $0.pageSize > 0 && $0.id == $0.rawValue })
    }
}

final class SurfaceTests: XCTestCase {
    private let viewer = SIMD3<Float>(0, 1.4, 0)

    private func wall(flipped: Bool = false) -> Surface {
        Surface(kind: .wall, center: SIMD3(0, 1.5, -2), axisX: SIMD3(flipped ? -1 : 1, 0, 0),
                axisY: SIMD3(0, 1, 0), extent: SIMD2(2, 2), viewer: viewer)!
    }

    private var table: Surface {
        Surface(kind: .table, center: SIMD3(0, 0.7, -1), axisX: SIMD3(1, 0, 0), axisY: SIMD3(0, 0, -1),
                extent: SIMD2(1, 0.6), viewer: viewer)!
    }

    func testNormalPointsIntoTheRoomEitherWay() {
        assertClose(wall().normal, SIMD3(0, 0, 1))
        assertClose(wall(flipped: true).normal, SIMD3(0, 0, 1))
        XCTAssertNil(Surface(kind: .wall, center: .zero, axisX: .zero, axisY: SIMD3(0, 1, 0), extent: SIMD2(1, 1), viewer: viewer))
    }

    func testWallSnap() throws {
        let pose = try XCTUnwrap(SurfaceSnapper().snap(SIMD3(0.4, 1.2, -1.8), to: [table, wall()], viewer: viewer))
        assertClose(pose.position, SIMD3(0.4, 1.2, -1.99))
        assertClose(pose.forward, SIMD3(0, 0, 1))
        assertClose(pose.up, SIMD3(0, 1, 0))
        assertValidAxes(pose)
    }

    func testTableSnapLiesFlatWithTopAwayFromViewer() throws {
        let pose = try XCTUnwrap(SurfaceSnapper().snap(SIMD3(0, 0.85, -1.1), to: [table, wall()], viewer: viewer))
        assertClose(pose.position, SIMD3(0, 0.71, -1.1))
        assertClose(pose.forward, SIMD3(0, 1, 0))
        assertClose(pose.up, SIMD3(0, 0, -1))
        assertValidAxes(pose)
    }

    func testTableDirectlyBelowViewer() throws {
        let pose = try XCTUnwrap(table.cardPose(at: SIMD3(0, 0.7, 0), viewer: viewer))
        assertValidAxes(pose)
        assertClose(pose.forward, SIMD3(0, 1, 0))
    }

    func testCardStaysInsideTheEdges() throws {
        let pose = try XCTUnwrap(SurfaceSnapper().snap(SIMD3(1.2, 1.5, -2), to: [wall()], viewer: viewer))
        XCTAssertEqual(pose.position.x, 1, accuracy: 1e-4)
    }

    func testTooFarAwayDoesNotSnap() {
        XCTAssertNil(SurfaceSnapper().snap(SIMD3(0, 1.4, -1), to: [wall(), table], viewer: viewer))
        XCTAssertNil(SurfaceSnapper().snap(.zero, to: [], viewer: viewer))
    }
}

final class GridMeshTests: XCTestCase {
    private let mesh = GridMesh(side: 9, size: SIMD2(0.3, 0.2))

    func testCountsAndCorners() {
        let shape = mesh.displaced(depthScale: 0.04) { _, _ in 1 }
        XCTAssertEqual(shape.positions.count, mesh.vertexCount)
        XCTAssertEqual(mesh.indices().count, mesh.indexCount)
        XCTAssertLessThan(mesh.indices().max()!, UInt32(mesh.vertexCount))
        assertClose(shape.positions[0], SIMD3(-0.15, 0.1, 0.04))
        assertClose(shape.positions[80], SIMD3(0.15, -0.1, 0.04))
        XCTAssertEqual(mesh.textureCoordinates()[0], SIMD2(0, 1))
        XCTAssertEqual(mesh.textureCoordinates()[80], SIMD2(1, 0))
    }

    func testEveryTriangleFacesTheUser() {
        let positions = mesh.displaced(depthScale: 0) { _, _ in 0 }.positions
        let indices = mesh.indices().map(Int.init)
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = positions[indices[i]], b = positions[indices[i + 1]], c = positions[indices[i + 2]]
            XCTAssertGreaterThan(cross(b - a, c - a).z, 0)
        }
    }

    func testNormalsMatchASlope() {
        // Depth rises towards the right and the top, so normals lean left and down.
        let shape = mesh.displaced(depthScale: 0.03) { u, v in u + 1 - v }
        for normal in shape.normals { assertClose(normal, normalized(SIMD3(-0.1, -0.15, 1))!, accuracy: 1e-3) }
    }
}
