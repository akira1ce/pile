import CoreGraphics
import XCTest
@testable import pile

@MainActor
final class WindowStateTests: XCTestCase {
    func testOffscreenWindowOnCurrentSpaceIsStillVisible() {
        let state = makeState(frame: CGRect(x: -5_000, y: -4_000, width: 800, height: 600))

        XCTAssertTrue(state.isVisible)
        XCTAssertTrue(state.isInCurrentSpace)
        XCTAssertTrue(WindowFilter(visible: true, currentSpace: true).allows(state))
    }

    func testVisibleWindowOnAnotherSpaceIsExcluded() {
        let state = makeState(isOnCurrentSpace: false)

        XCTAssertTrue(state.isVisible)
        XCTAssertFalse(state.isInCurrentSpace)
        XCTAssertFalse(WindowFilter(visible: true, currentSpace: true).allows(state))
    }

    func testMinimizedAndHiddenWindowsAreNotVisible() {
        XCTAssertFalse(makeState(isMinimized: true).isVisible)
        XCTAssertFalse(makeState(isAppHidden: true).isVisible)
        XCTAssertTrue(makeState(isMinimized: true).isInCurrentSpace)
    }

    func testFilterKeepsOnlyStandardVisibleCurrentSpaceWindows() {
        let filter = WindowFilter(visible: true, currentSpace: true)
        XCTAssertTrue(filter.allows(makeState()))
        XCTAssertFalse(filter.allows(makeState(subrole: "AXDialog")))
        XCTAssertFalse(filter.allows(makeState(isMinimized: true)))
    }

    func testFilterExcludesPileOwnWindows() {
        XCTAssertFalse(WindowFilter().allows(makeState(pid: ProcessInfo.processInfo.processIdentifier)))
    }

    func testMinimizingFocusedWindowEmitsLossesBeforeTheChange() {
        let old = makeState(isFocused: true)
        let new = makeState(isMinimized: true, isFocused: false)

        XCTAssertEqual(
            HSWindowFilterEvent.changes(from: old, to: new),
            [.windowUnfocused, .windowNotOnScreen, .windowNotVisible, .windowMinimized]
        )
    }

    func testCanvasLayoutUsesRequestedActiveWindowInsteadOfFirstMember() {
        XCTAssertEqual(
            WindowGeometry.canvasActiveIndex(windowIDs: [224, 264, 2702], activeID: 264),
            1
        )
        XCTAssertEqual(
            WindowGeometry.canvasActiveIndex(windowIDs: [224, 264, 2702], activeID: 2702),
            2
        )
        XCTAssertEqual(
            WindowGeometry.canvasActiveIndex(windowIDs: [224, 264, 2702], activeID: 999),
            0
        )
    }

    func testCanvasWindowOrderMovesOneSlotAndStopsAtTheEdges() {
        XCTAssertEqual(
            WindowGeometry.movedCanvasWindowIDs([224, 264, 2702], activeID: 264, offset: -1),
            [264, 224, 2702]
        )
        XCTAssertEqual(
            WindowGeometry.movedCanvasWindowIDs([224, 264, 2702], activeID: 264, offset: 1),
            [224, 2702, 264]
        )
        XCTAssertNil(WindowGeometry.movedCanvasWindowIDs([224, 264, 2702], activeID: 224, offset: -1))
        XCTAssertNil(WindowGeometry.movedCanvasWindowIDs([224, 264, 2702], activeID: 2702, offset: 1))
        XCTAssertEqual(
            WindowGeometry.appendedCanvasWindowIDs([224, 264, 2702], windowID: 9221),
            [224, 264, 2702, 9221]
        )
        XCTAssertEqual(
            WindowGeometry.appendedCanvasWindowIDs([224, 264, 2702], windowID: 264),
            [224, 264, 2702]
        )
    }

    func testCanvasSwitcherStartsNextToTheActiveWindowInVisualOrder() {
        XCTAssertEqual(
            FocusSwitcherController.selectionIndex(windowIDs: [224, 264, 2702], anchorID: 264, step: 1),
            2
        )
        XCTAssertEqual(
            FocusSwitcherController.selectionIndex(windowIDs: [224, 264, 2702], anchorID: 264, step: -1),
            0
        )
    }

    func testFullyOffscreenCanvasWindowsKeepTenPointsInsideDisplays() {
        let screens = [
            WindowFrame(x: 0, y: 0, width: 1_710, height: 1_112),
            WindowFrame(x: 1_710, y: 0, width: 1_920, height: 1_080),
        ]
        let visible = WindowFrame(x: 1_600, y: 80, width: 1_600, height: 960)
        let right = WindowFrame(x: 4_000, y: 80, width: 1_600, height: 960)
        let left = WindowFrame(x: -2_000, y: 80, width: 1_600, height: 960)

        XCTAssertEqual(WindowGeometry.parkedCanvasFrame(visible, in: screens), visible)
        XCTAssertEqual(
            WindowGeometry.parkedCanvasFrame(right, in: screens),
            WindowFrame(x: 3_620, y: 80, width: 1_600, height: 960)
        )
        XCTAssertEqual(
            WindowGeometry.parkedCanvasFrame(left, in: screens),
            WindowFrame(x: -1_590, y: 80, width: 1_600, height: 960)
        )
    }

    func testCanvasCandidateExcludesFullscreenMinimizedNonstandardAndOtherSpaceWindows() {
        XCTAssertTrue(WindowFilter.isCanvasCandidate(makeState(), ownPID: 999))
        XCTAssertFalse(WindowFilter.isCanvasCandidate(makeState(isFullscreen: true), ownPID: 999))
        XCTAssertFalse(WindowFilter.isCanvasCandidate(makeState(isMinimized: true), ownPID: 999))
        XCTAssertFalse(WindowFilter.isCanvasCandidate(makeState(subrole: "AXDialog"), ownPID: 999))
        XCTAssertFalse(WindowFilter.isCanvasCandidate(makeState(isOnCurrentSpace: false), ownPID: 999))
        XCTAssertFalse(WindowFilter.isCanvasCandidate(makeState(hasTitlebar: false), ownPID: 999))
        XCTAssertFalse(WindowFilter.isCanvasCandidate(makeState(pid: 999), ownPID: 999))
    }

    private func makeState(
        frame: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600),
        pid: pid_t = 7,
        subrole: String = "AXStandardWindow",
        isMinimized: Bool = false,
        isAppHidden: Bool = false,
        isFullscreen: Bool = false,
        hasTitlebar: Bool = true,
        isOnCurrentSpace: Bool = true,
        isFocused: Bool = false
    ) -> WindowState {
        WindowState(
            id: 42,
            pid: pid,
            appName: "Example",
            bundleID: "com.example.app",
            title: "Window",
            subrole: subrole,
            frame: frame,
            screenUUID: "screen",
            screenName: "Display",
            isMinimized: isMinimized,
            isAppHidden: isAppHidden,
            isFullscreen: isFullscreen,
            hasTitlebar: hasTitlebar,
            isOnCurrentSpace: isOnCurrentSpace,
            isFocused: isFocused,
            isAppActive: isFocused
        )
    }
}
