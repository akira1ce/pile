import XCTest
@testable import pile

final class CanvasLayoutTests: XCTestCase {
    private let usable = WindowFrame(x: 0, y: 0, width: 1200, height: 800)

    private func column(_ ids: [Int], active: Int? = nil, ratio: Double = 0.5) -> CanvasColumn {
        CanvasColumn(windowIDs: ids, activeWindowID: active ?? ids[0], widthRatio: ratio, previousWidthRatio: nil)
    }

    func testColumnFramesReserveTabBarHeightForGroups() {
        let frames = WindowGeometry.canvasColumnFrames(
            columns: [column([1]), column([2, 3], active: 2)],
            usableFrame: usable,
            gap: 10,
            cameraX: 0
        )
        XCTAssertEqual(frames[0], WindowFrame(x: 0, y: 20, width: 600, height: 760))
        XCTAssertEqual(frames[1], WindowFrame(x: 610, y: 56, width: 600, height: 724))
    }

    func testCameraCentersActiveColumn() {
        let columns = [column([1]), column([2])]
        XCTAssertEqual(
            WindowGeometry.canvasCameraX(activeIndex: 0, current: 0, columns: columns, usableFrame: usable, gap: 10),
            -300
        )
        XCTAssertEqual(
            WindowGeometry.canvasCameraX(activeIndex: 1, current: 0, columns: columns, usableFrame: usable, gap: 10),
            310
        )
        XCTAssertEqual(
            WindowGeometry.canvasCameraX(activeIndex: 0, current: 0, columns: [column([1])], usableFrame: usable, gap: 10),
            -300
        )
    }

    func testColumnWidthClampsToMinimum() {
        XCTAssertEqual(WindowGeometry.canvasColumnWidth(ratio: 1.0 / 3.0, usableWidth: 1200), 400)
        XCTAssertEqual(WindowGeometry.canvasColumnWidth(ratio: 0.1, usableWidth: 1200), 240)
    }

    func testWidthCycleAndFullWidthToggle() {
        XCTAssertEqual(WindowGeometry.canvasCycledWidthRatio(after: 1.0 / 3.0), 0.5)
        XCTAssertEqual(WindowGeometry.canvasCycledWidthRatio(after: 0.5), 2.0 / 3.0)
        XCTAssertEqual(WindowGeometry.canvasCycledWidthRatio(after: 2.0 / 3.0), 1.0 / 3.0)
        XCTAssertEqual(WindowGeometry.canvasCycledWidthRatio(after: 1.0), 1.0 / 3.0)

        let full = WindowGeometry.canvasToggledFullWidth(column([1], ratio: 0.5))
        XCTAssertEqual(full.widthRatio, 0.95)
        XCTAssertEqual(full.previousWidthRatio, 0.5)
        let restored = WindowGeometry.canvasToggledFullWidth(full)
        XCTAssertEqual(restored.widthRatio, 0.5)
        XCTAssertNil(restored.previousWidthRatio)
    }

    func testTabIndexWraps() {
        XCTAssertEqual(WindowGeometry.canvasNextTabIndex(count: 3, current: 0, offset: -1), 2)
        XCTAssertEqual(WindowGeometry.canvasNextTabIndex(count: 3, current: 2, offset: 1), 0)
    }

    func testMergeAndSplitWithTabKey() {
        let standalone = [column([1], ratio: 0.5), column([2], ratio: 1.0 / 3.0)]
        let merged = WindowGeometry.canvasMergedOrSplit(columns: standalone, activeWindowID: 1)
        XCTAssertEqual(merged?.0.count, 1)
        XCTAssertEqual(merged?.0[0].windowIDs, [1, 2])
        XCTAssertEqual(merged?.0[0].activeWindowID, 1)
        XCTAssertEqual(merged?.0[0].widthRatio, 0.5)
        XCTAssertEqual(merged?.1, 1)

        let joinGroup = [column([1]), column([2, 3], active: 3)]
        let joined = WindowGeometry.canvasMergedOrSplit(columns: joinGroup, activeWindowID: 1)
        XCTAssertEqual(joined?.0.count, 1)
        XCTAssertEqual(joined?.0[0].windowIDs, [2, 3, 1])
        XCTAssertEqual(joined?.0[0].activeWindowID, 1)

        let group = [column([1, 2], active: 1), column([3])]
        let split = WindowGeometry.canvasMergedOrSplit(columns: group, activeWindowID: 1)
        XCTAssertEqual(split?.0.count, 3)
        XCTAssertEqual(split?.0.map(\.windowIDs), [[2], [1], [3]])
        XCTAssertEqual(split?.0[0].activeWindowID, 2)
        XCTAssertEqual(split?.0[1].activeWindowID, 1)
        XCTAssertNil(WindowGeometry.canvasMergedOrSplit(columns: [column([1])], activeWindowID: 1))
    }

    func testMoveActiveSwapsJoinsAndLeavesGroups() {
        let swapped = WindowGeometry.canvasMovedActive(columns: [column([1]), column([2])], activeWindowID: 1, offset: 1)
        XCTAssertEqual(swapped?.0.map(\.windowIDs), [[2], [1]])
        XCTAssertEqual(swapped?.1, 1)

        let joined = WindowGeometry.canvasMovedActive(
            columns: [column([1]), column([2, 3], active: 3)],
            activeWindowID: 1,
            offset: 1
        )
        XCTAssertEqual(joined?.0.count, 1)
        XCTAssertEqual(joined?.0[0].windowIDs, [2, 3, 1])
        XCTAssertEqual(joined?.0[0].activeWindowID, 1)

        let leftOut = WindowGeometry.canvasMovedActive(
            columns: [column([1, 2], active: 1), column([3])],
            activeWindowID: 1,
            offset: -1
        )
        XCTAssertEqual(leftOut?.0.map(\.windowIDs), [[1], [2], [3]])
        XCTAssertEqual(leftOut?.0[1].activeWindowID, 2)

        let rightOut = WindowGeometry.canvasMovedActive(
            columns: [column([1, 2], active: 1), column([3])],
            activeWindowID: 1,
            offset: 1
        )
        XCTAssertEqual(rightOut?.0.map(\.windowIDs), [[2], [1], [3]])

        XCTAssertNil(WindowGeometry.canvasMovedActive(columns: [column([1])], activeWindowID: 1, offset: -1))
    }

    func testDetachWindowRemovesColumnOrTabAndPicksNextActive() {
        let columns = [column([1]), column([2]), column([3])]
        let detached = WindowGeometry.canvasDetachedWindow(columns: columns, windowID: 2)
        XCTAssertEqual(detached?.columns.map(\.windowIDs), [[1], [3]])
        XCTAssertEqual(detached?.activeWindowID, 3)

        let group = [column([1, 2], active: 1), column([3])]
        let fromGroup = WindowGeometry.canvasDetachedWindow(columns: group, windowID: 1)
        XCTAssertEqual(fromGroup?.columns.map(\.windowIDs), [[2], [3]])
        XCTAssertEqual(fromGroup?.activeWindowID, 2)

        let single = WindowGeometry.canvasDetachedWindow(columns: [column([1])], windowID: 1)
        XCTAssertEqual(single?.columns.count, 0)
        XCTAssertNil(single?.activeWindowID)
        XCTAssertNil(WindowGeometry.canvasDetachedWindow(columns: columns, windowID: 99))
    }
}
