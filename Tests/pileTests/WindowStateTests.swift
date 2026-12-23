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

    private func makeState(
        frame: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600),
        pid: pid_t = 7,
        subrole: String = "AXStandardWindow",
        isMinimized: Bool = false,
        isAppHidden: Bool = false,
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
            isFullscreen: false,
            hasTitlebar: true,
            isOnCurrentSpace: isOnCurrentSpace,
            isFocused: isFocused,
            isAppActive: isFocused
        )
    }
}
