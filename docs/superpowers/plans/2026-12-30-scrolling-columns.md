# 画布滚动列 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把 pile 的画布模式换成 Niri 式滚动列：全高列、列宽预设、可合并成重叠 tab 组、自动接纳新窗口。

**Architecture:** 纯布局/列操作函数放在 `WindowGeometry.swift` 便于单测；`CanvasManager` 持有列状态并在布局时调用这些函数；tab 条是独立的非激活 `NSPanel` 叠层；`HotKeyManager`/`AppController` 只负责接线。

**Tech Stack:** Swift 6, AppKit, SwiftUI (tab 条), Carbon hot keys, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-30-scrolling-columns-design.md`

## Global Constraints

- macOS 26+，Swift 6，4 空格缩进；跟随周围代码风格。
- 不加新依赖，不加新设置项（gap 用 `preferences.preferences.stacked.gap`）。
- 不改画布外 `⌥1/2/3` 行为、不改 `⌥\`` 进出画布、不改收起行为。
- 不做焦点描边、不做相机滑动动画、不做鼠标拖拽调宽、不做 `⌥⇧↑/↓` 换序。
- 不做 git commit / push（用户未要求）。
- 构建：`swift build`；测试：`swift test --filter ...`。

---

### Task 1: 纯列模型与布局函数 + 单测

**Files:**
- Modify: `Sources/Layout/WindowGeometry.swift`
- Test: `Tests/pileTests/CanvasLayoutTests.swift`（新建）

**Interfaces:**
- Produces:
  - `struct CanvasColumn: Equatable, Sendable { var windowIDs: [Int]; var activeWindowID: Int; var widthRatio: Double; var previousWidthRatio: Double?; var isTabGroup: Bool }`
  - `WindowGeometry.canvasTabBarHeight = 36.0`
  - `WindowGeometry.canvasDefaultWidthRatio = 0.5`
  - `WindowGeometry.canvasWidthPresets: [Double] = [1.0/3.0, 0.5, 2.0/3.0]`
  - `WindowGeometry.canvasColumnWidth(ratio:usableWidth:) -> Double`
  - `WindowGeometry.canvasStripWidth(columns:usableWidth:gap:) -> Double`
  - `WindowGeometry.canvasColumnFrames(columns:usableFrame:gap:cameraX:) -> [WindowFrame]`
  - `WindowGeometry.canvasCameraX(activeIndex:current:columns:usableFrame:gap:) -> Double`
  - `WindowGeometry.canvasCycledWidthRatio(after:) -> Double`
  - `WindowGeometry.canvasToggledFullWidth(_:) -> CanvasColumn`
  - `WindowGeometry.canvasNextTabIndex(count:current:offset:) -> Int`
  - `WindowGeometry.canvasActiveColumnIndex(columns:activeWindowID:) -> Int`
  - `WindowGeometry.canvasMergedOrSplit(columns:activeWindowID:) -> ([CanvasColumn], Int)?`
  - `WindowGeometry.canvasMovedActive(columns:activeWindowID:offset:) -> ([CanvasColumn], Int)?`

- [ ] **Step 1: Write the failing tests** in `Tests/pileTests/CanvasLayoutTests.swift`:

```swift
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
        XCTAssertEqual(frames[0], WindowFrame(x: 0, y: 0, width: 600, height: 800))
        XCTAssertEqual(frames[1], WindowFrame(x: 610, y: 36, width: 600, height: 764))
    }

    func testCameraScrollsMinimallyToShowActiveColumnAndClampsAtEnds() {
        let columns = [column([1]), column([2])] // total 1210, usable 1200
        XCTAssertEqual(
            WindowGeometry.canvasCameraX(activeIndex: 0, current: 0, columns: columns, usableFrame: usable, gap: 10),
            0
        )
        XCTAssertEqual(
            WindowGeometry.canvasCameraX(activeIndex: 1, current: 0, columns: columns, usableFrame: usable, gap: 10),
            10
        )
        XCTAssertEqual(
            WindowGeometry.canvasCameraX(activeIndex: 0, current: 10, columns: columns, usableFrame: usable, gap: 10),
            0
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
        XCTAssertEqual(full.widthRatio, 1.0)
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
        XCTAssertEqual(split?.0.count, 2)
        XCTAssertEqual(split?.0[0].windowIDs, [2])
        XCTAssertEqual(split?.0[0].activeWindowID, 2)
        XCTAssertEqual(split?.0[1].windowIDs, [1])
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
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter CanvasLayoutTests`
Expected: compile failure (`CanvasColumn` / functions not defined).

- [ ] **Step 3: Implement in `Sources/Layout/WindowGeometry.swift`**

Add near `WindowFrame`:

```swift
struct CanvasColumn: Equatable, Sendable {
    var windowIDs: [Int]
    var activeWindowID: Int
    var widthRatio: Double
    var previousWidthRatio: Double?

    var isTabGroup: Bool { windowIDs.count > 1 }
}
```

Inside `enum WindowGeometry` add:

```swift
    static let canvasTabBarHeight = 36.0
    static let canvasMinColumnWidth = 240.0
    static let canvasDefaultWidthRatio = 0.5
    static let canvasWidthPresets: [Double] = [1.0 / 3.0, 0.5, 2.0 / 3.0]

    static func canvasColumnWidth(ratio: Double, usableWidth: Double) -> Double {
        let clampedRatio = min(max(ratio, 0), 1)
        let raw = usableWidth * clampedRatio
        let minWidth = min(canvasMinColumnWidth, usableWidth)
        return min(max(raw, minWidth), usableWidth)
    }

    static func canvasStripWidth(columns: [CanvasColumn], usableWidth: Double, gap: Double) -> Double {
        guard !columns.isEmpty else { return 0 }
        let widths = columns.map { canvasColumnWidth(ratio: $0.widthRatio, usableWidth: usableWidth) }
        return widths.reduce(0, +) + gap * Double(columns.count - 1)
    }

    static func canvasColumnFrames(
        columns: [CanvasColumn],
        usableFrame: WindowFrame,
        gap: Double,
        cameraX: Double
    ) -> [WindowFrame] {
        var slotX = 0.0
        return columns.map { column in
            let width = canvasColumnWidth(ratio: column.widthRatio, usableWidth: usableFrame.width)
            let topInset = column.isTabGroup ? canvasTabBarHeight : 0
            defer { slotX += width + gap }
            return WindowFrame(
                x: usableFrame.x + slotX - cameraX,
                y: usableFrame.y + topInset,
                width: width,
                height: max(0, usableFrame.height - topInset)
            )
        }
    }

    static func canvasCameraX(
        activeIndex: Int,
        current cameraX: Double,
        columns: [CanvasColumn],
        usableFrame: WindowFrame,
        gap: Double
    ) -> Double {
        guard columns.indices.contains(activeIndex) else { return cameraX }
        let total = canvasStripWidth(columns: columns, usableWidth: usableFrame.width, gap: gap)
        let maxCamera = max(0, total - usableFrame.width)
        let clamped = min(max(0, cameraX), maxCamera)
        var slotX = 0.0
        for index in 0..<activeIndex {
            slotX += canvasColumnWidth(ratio: columns[index].widthRatio, usableWidth: usableFrame.width) + gap
        }
        let width = canvasColumnWidth(ratio: columns[activeIndex].widthRatio, usableWidth: usableFrame.width)
        if slotX < clamped {
            return min(max(0, slotX), maxCamera)
        }
        if slotX + width > clamped + usableFrame.width {
            return min(max(0, slotX + width - usableFrame.width), maxCamera)
        }
        return clamped
    }

    static func canvasCycledWidthRatio(after current: Double) -> Double {
        canvasWidthPresets.first(where: { $0 > current + 0.001 }) ?? canvasWidthPresets[0]
    }

    static func canvasToggledFullWidth(_ column: CanvasColumn) -> CanvasColumn {
        var column = column
        if column.widthRatio >= 1 - 0.001 {
            column.widthRatio = column.previousWidthRatio ?? canvasDefaultWidthRatio
            column.previousWidthRatio = nil
        } else {
            column.previousWidthRatio = column.widthRatio
            column.widthRatio = 1.0
        }
        return column
    }

    static func canvasNextTabIndex(count: Int, current: Int, offset: Int) -> Int {
        guard count > 0 else { return 0 }
        let next = (current + offset) % count
        return next >= 0 ? next : next + count
    }

    static func canvasActiveColumnIndex(columns: [CanvasColumn], activeWindowID: Int) -> Int {
        columns.firstIndex { $0.windowIDs.contains(activeWindowID) } ?? 0
    }

    static func canvasMergedOrSplit(columns: [CanvasColumn], activeWindowID: Int) -> ([CanvasColumn], Int)? {
        guard let index = columns.firstIndex(where: { $0.windowIDs.contains(activeWindowID) }) else { return nil }
        var columns = columns
        var active = columns[index]
        guard let tabIndex = active.windowIDs.firstIndex(of: activeWindowID) else { return nil }

        if active.isTabGroup {
            active.windowIDs.remove(at: tabIndex)
            if active.activeWindowID == activeWindowID {
                active.activeWindowID = active.windowIDs[min(tabIndex, active.windowIDs.count - 1)]
            }
            columns[index] = active
            let split = CanvasColumn(
                windowIDs: [activeWindowID],
                activeWindowID: activeWindowID,
                widthRatio: canvasDefaultWidthRatio,
                previousWidthRatio: nil
            )
            columns.insert(split, at: index + 1)
            return (columns, activeWindowID)
        }

        guard index + 1 < columns.count else { return nil }
        var neighbor = columns[index + 1]
        if neighbor.isTabGroup {
            neighbor.windowIDs.append(activeWindowID)
            neighbor.activeWindowID = activeWindowID
            columns[index + 1] = neighbor
            columns.remove(at: index)
            return (columns, activeWindowID)
        }
        active.windowIDs.append(neighbor.windowIDs[0])
        active.activeWindowID = activeWindowID
        columns[index] = active
        columns.remove(at: index + 1)
        return (columns, activeWindowID)
    }

    static func canvasMovedActive(columns: [CanvasColumn], activeWindowID: Int, offset: Int) -> ([CanvasColumn], Int)? {
        guard offset == -1 || offset == 1,
              let index = columns.firstIndex(where: { $0.windowIDs.contains(activeWindowID) }) else { return nil }
        var columns = columns
        var column = columns[index]
        guard let tabIndex = column.windowIDs.firstIndex(of: activeWindowID) else { return nil }

        if column.isTabGroup {
            column.windowIDs.remove(at: tabIndex)
            if column.activeWindowID == activeWindowID {
                column.activeWindowID = column.windowIDs[min(tabIndex, column.windowIDs.count - 1)]
            }
            let moved = CanvasColumn(
                windowIDs: [activeWindowID],
                activeWindowID: activeWindowID,
                widthRatio: canvasDefaultWidthRatio,
                previousWidthRatio: nil
            )
            columns[index] = column
            columns.insert(moved, at: offset > 0 ? index + 1 : index)
            return (columns, activeWindowID)
        }

        let neighborIndex = index + offset
        guard columns.indices.contains(neighborIndex) else { return nil }
        var neighbor = columns[neighborIndex]
        if neighbor.isTabGroup {
            neighbor.windowIDs.append(activeWindowID)
            neighbor.activeWindowID = activeWindowID
            columns[neighborIndex] = neighbor
            columns.remove(at: index)
            return (columns, activeWindowID)
        }
        columns.swapAt(index, neighborIndex)
        return (columns, activeWindowID)
    }
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter CanvasLayoutTests`
Expected: PASS.

---

### Task 2: CanvasManager 换成列模型

**Files:**
- Modify: `Sources/Layout/CanvasManager.swift`（整体重写状态与布局逻辑）
- Modify: `Sources/App/AppController.swift`（`center(presetNumber:)` 画布内拦截、移除 `updateWindowFrame` 调用）

**Interfaces:**
- Consumes: Task 1 的 `CanvasColumn` 与 `WindowGeometry.canvas*` 函数。
- Produces（供 Task 3/4 使用）:
  - `CanvasManager.step(reverse:)`：切列
  - `CanvasManager.moveActive(reverse:)`：移动/并入/移出
  - `CanvasManager.stepTab(reverse:)`
  - `CanvasManager.toggleTabs()`
  - `CanvasManager.cycleWidth()`
  - `CanvasManager.toggleFullWidth()`
  - `CanvasManager.hasActiveState`、`enter`、`collapseActive`、`clear`、`refreshSpaceState`、`switcherSnapshot`、`handleActivation` 签名不变

- [ ] **Step 1: 重写 `CanvasManager` 状态与布局**

```swift
private struct State {
    var columns: [CanvasColumn]
    var activeWindowID: Int
    var cameraX: Double
}
```

`enter(focused:windows:geometry:)`：按 x 排序后每窗口一列：

```swift
let columns = ordered.map {
    CanvasColumn(windowIDs: [$0.id], activeWindowID: $0.id, widthRatio: WindowGeometry.canvasDefaultWidthRatio, previousWidthRatio: nil)
}
states[key] = State(columns: columns, activeWindowID: focused.id, cameraX: 0)
WindowStore.shared.startIfNeeded()
applyLayout(key, animated: preferences.preferences.animationsEnabled)
```

`applyLayout(_:animated:)`：

```swift
guard let state = states[key], let geometry = geometry(for: key.screenUUID) else { return }
guard !state.columns.isEmpty else {
    states.removeValue(forKey: key)
    reportActiveState()
    return
}
let activeIndex = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
let gap = preferences.preferences.stacked.gap
let cameraX = WindowGeometry.canvasCameraX(
    activeIndex: activeIndex,
    current: state.cameraX,
    columns: state.columns,
    usableFrame: geometry.usableFrame,
    gap: gap
)
states[key]?.cameraX = cameraX
let frames = WindowGeometry.canvasColumnFrames(
    columns: state.columns,
    usableFrame: geometry.usableFrame,
    gap: gap,
    cameraX: cameraX
)
let screenFrames = NSScreen.screens.compactMap(ScreenGeometry.init(screen:)).map(\.screenFrame)
let duration = animated ? WindowAnimator.shared.defaultDuration : 0
for (index, column) in state.columns.enumerated() {
    let frame = WindowGeometry.parkedCanvasFrame(frames[index], in: screenFrames)
    for windowID in column.windowIDs {
        guard let window = WindowStore.shared.trackedWindow(withID: windowID), !window.isMinimized else { continue }
        _ = window.moveAndResize(frame, duration: duration)
    }
}
```

- 删掉 `updateWindowFrame`。
- `collapseActive`：把窗口列表改为按列展开（`state.columns.flatMap(\.windowIDs)`），其余不变；活跃窗口取 `state.activeWindowID`。
- `step(reverse:)`：在列之间移动指针（现有 clamp 逻辑），把 `state.activeWindowID` 设为目标列的 `activeWindowID`，applyLayout，`onStatus("画布 \(next+1)/\(count)")`，并让活跃窗口 `focus()`。
- `moveActive(reverse:)`：调用 `WindowGeometry.canvasMovedActive(columns: state.columns, activeWindowID: state.activeWindowID, offset: reverse ? -1 : 1)`；nil 时按 `reverse` 提示“当前窗口已在画布最左侧/最右侧”；成功则写回 `state.columns` 与返回的 active id，applyLayout，`onStatus("画布 \(position)/\(count)")`。
- 新增：

```swift
func stepTab(reverse: Bool) {
    guard let key = preferredKey(), var state = states[key] else { return }
    let columnIndex = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
    guard state.columns[columnIndex].isTabGroup else {
        onStatus("当前列只有一个窗口")
        return
    }
    let column = state.columns[columnIndex]
    guard let current = column.windowIDs.firstIndex(of: state.activeWindowID) else { return }
    let next = WindowGeometry.canvasNextTabIndex(count: column.windowIDs.count, current: current, offset: reverse ? -1 : 1)
    state.columns[columnIndex].activeWindowID = column.windowIDs[next]
    state.activeWindowID = column.windowIDs[next]
    states[key] = state
    applyLayout(key, animated: preferences.preferences.animationsEnabled)
    _ = WindowStore.shared.trackedWindow(withID: state.activeWindowID)?.focus()
    onStatus("标签 \(next + 1)/\(column.windowIDs.count)")
}

func toggleTabs() {
    guard let key = preferredKey(), var state = states[key] else { return }
    let wasGroup = state.columns[WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)].isTabGroup
    guard let result = WindowGeometry.canvasMergedOrSplit(columns: state.columns, activeWindowID: state.activeWindowID) else {
        onStatus("右侧没有可合并的窗口")
        return
    }
    state.columns = result.0
    state.activeWindowID = result.1
    states[key] = state
    applyLayout(key, animated: preferences.preferences.animationsEnabled)
    onStatus(wasGroup ? "已拆出标签" : "已合并为标签组")
}

func cycleWidth() {
    guard let key = preferredKey(), var state = states[key] else { return }
    let index = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
    state.columns[index].widthRatio = WindowGeometry.canvasCycledWidthRatio(after: state.columns[index].widthRatio)
    state.columns[index].previousWidthRatio = nil
    states[key] = state
    applyLayout(key, animated: preferences.preferences.animationsEnabled)
    let percent = Int((state.columns[index].widthRatio * 100).rounded())
    onStatus("列宽 \(percent)%")
}

func toggleFullWidth() {
    guard let key = preferredKey(), var state = states[key] else { return }
    let index = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
    state.columns[index] = WindowGeometry.canvasToggledFullWidth(state.columns[index])
    states[key] = state
    applyLayout(key, animated: preferences.preferences.animationsEnabled)
    onStatus(state.columns[index].widthRatio >= 0.999 ? "整屏宽" : "已恢复列宽")
}
```

- `recenterIfInCanvas(_:)`：找到含该窗口的列，若该窗口不是该列活跃 tab，则更新 `column.activeWindowID` 和 `state.activeWindowID`，applyLayout，`onStatus("画布 \(columnIndex+1)/\(state.columns.count)")`。
- `removeWindow(_ id:)`：从所有状态所有列移除；列空则删列；若删掉的是列内活跃 tab 或状态活跃窗口，按 spec 选择同列下一个/上一个窗口，列删掉时由相邻列接替；随后对变化的 key applyLayout。
- `handle(_:)`：
  - 保留原本 `.windowDestroyed/.windowMinimized`、`.windowFocused`、Space 变化逻辑。
  - 新增：若 `change.events.contains(.windowAllowed)`, let window = change.window, states 非空, `isCanvasWindow(window)`, 且不在任何列中 → 调 `addWindow(window)`：选 key（优先 `currentKeys.first(where: { $0.screenUUID == window.state.screenUUID })` 否则 `preferredKey()`），插到活跃列右侧（`activeIndex + 1`），默认宽 0.5，设为活跃窗口，applyLayout；提示“新窗口已入列”。
- `switcherSnapshot()`：`orderedWindows` 按列展开过滤最小化。

- [ ] **Step 2: `AppController.center(presetNumber:)` 画布内拦截**

```swift
private func center(presetNumber: Int) {
    guard !canvas.hasActiveState else {
        statusMessage = "先收起画布再使用居中预设"
        rebuildMenu()
        return
    }
    guard let preset = preferences.layoutPreset(number: presetNumber) else { return }
    withAdjustableWindow { focused, _, geometry in
        let frame = WindowGeometry.targetFrame(for: preset, in: geometry)
        let duration = preferences.preferences.animationsEnabled ? WindowAnimator.shared.defaultDuration : 0
        let succeeded = focused.moveAndResize(frame, duration: duration)
        statusMessage = succeeded ? "窗口已居中" : "窗口未能调整"
        rebuildMenu()
    }
}
```

- [ ] **Step 3: 构建验证**

Run: `swift build`
Expected: 编译通过（新方法已存在但热键尚未注册）。

---

### Task 3: 热键注册与接线

**Files:**
- Modify: `Sources/Input/HotKeyManager.swift`
- Modify: `Sources/App/AppController.swift`

**Interfaces:**
- Consumes: Task 2 的 `CanvasManager.stepTab/toggleTabs/cycleWidth/toggleFullWidth`。
- Produces: 画布激活期间注册 `⌥↑/↓`、`⌥T`、`⌥.`、`⌥⇧F`，收起时注销。

- [ ] **Step 1: `HotKeyManager`**

新增 identifier：

```swift
private static let canvasTabPreviousIdentifier: UInt32 = 104
private static let canvasTabNextIdentifier: UInt32 = 105
private static let canvasToggleTabsIdentifier: UInt32 = 106
private static let canvasCycleWidthIdentifier: UInt32 = 107
private static let canvasFullWidthIdentifier: UInt32 = 108
```

`registerCanvasNavigation` 增加参数：

```swift
tabPrevious: @escaping @MainActor @Sendable () -> Void,
tabNext: @escaping @MainActor @Sendable () -> Void,
toggleTabs: @escaping @MainActor @Sendable () -> Void,
cycleWidth: @escaping @MainActor @Sendable () -> Void,
toggleFullWidth: @escaping @MainActor @Sendable () -> Void
```

注册：

```swift
registerFixed(keyCode: UInt32(kVK_UpArrow), identifier: Self.canvasTabPreviousIdentifier, flags: UInt32(optionKey), handler: tabPrevious),
registerFixed(keyCode: UInt32(kVK_DownArrow), identifier: Self.canvasTabNextIdentifier, flags: UInt32(optionKey), handler: tabNext),
registerFixed(keyCode: UInt32(kVK_ANSI_T), identifier: Self.canvasToggleTabsIdentifier, flags: UInt32(optionKey), handler: toggleTabs),
registerFixed(keyCode: UInt32(kVK_ANSI_Period), identifier: Self.canvasCycleWidthIdentifier, flags: UInt32(optionKey), handler: cycleWidth),
registerFixed(keyCode: UInt32(kVK_ANSI_F), identifier: Self.canvasFullWidthIdentifier, flags: UInt32(optionKey | shiftKey), handler: toggleFullWidth)
```

失败时 `unregisterCanvasNavigation()` 并返回 false（与现有 guard 链合并）；`unregisterCanvasNavigation` 的 identifier 列表加上 104...108。

- [ ] **Step 2: `AppController` 接线**

`updateCanvasHotKeys(active:)` 传入新回调：

```swift
canvasTabStep(reverse: true) / false
canvasToggleTabs
canvasCycleWidth
canvasToggleFullWidth
```

新增：

```swift
private func canvasTabStep(reverse: Bool) {
    guard !promptToCloseSettingsWindow() else { return }
    canvas.stepTab(reverse: reverse)
}

private func canvasToggleTabs() {
    guard !promptToCloseSettingsWindow() else { return }
    canvas.toggleTabs()
}

private func canvasCycleWidth() {
    guard !promptToCloseSettingsWindow() else { return }
    canvas.cycleWidth()
}

private func canvasToggleFullWidth() {
    guard !promptToCloseSettingsWindow() else { return }
    canvas.toggleFullWidth()
}
```

- [ ] **Step 3: 构建验证**

Run: `swift build`
Expected: 编译通过。

---

### Task 4: tab 条叠层

**Files:**
- Create: `Sources/Layout/CanvasTabBar.swift`
- Modify: `Sources/Layout/CanvasManager.swift`

**Interfaces:**
- Consumes: `CanvasColumn`、`Window.title`、`ScreenGeometry.appKitFrame(from:)`。
- Produces:
  - `CanvasTabBarController.update(entries:)`，`clear()`
  - `entry = CanvasTabBarController.Entry(windowIDs: [Int], titles: [String], activeWindowID: Int, frame: WindowFrame)`（`frame` 为 AppKit 坐标）

- [ ] **Step 1: 新建 `CanvasTabBar.swift`**

```swift
import AppKit
import SwiftUI

struct CanvasTabBarItem: Identifiable {
    let id: Int
    let title: String
    let isActive: Bool
}

final class CanvasTabBarPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 32),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        animationBehavior = .none
        isFloatingPanel = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct CanvasTabBarView: View {
    let items: [CanvasTabBarItem]
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items) { item in
                Button { onSelect(item.id) } label: {
                    Text(item.title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(item.isActive ? Color.white : Color.secondary)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(item.isActive ? Color.accentColor.opacity(0.85) : Color.black.opacity(0.25))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.35)))
    }
}

@MainActor
final class CanvasTabBarController {
    struct Entry {
        let key: Int
        let items: [CanvasTabBarItem]
        let frame: WindowFrame
    }

    var onSelect: ((Int) -> Void)?
    private var panels: [Int: (CanvasTabBarPanel, [CanvasTabBarItem])] = [:]

    func update(entries: [Entry]) {
        let keys = Set(entries.map(\.key))
        for key in panels.keys where !keys.contains(key) {
            panels.removeValue(forKey: key)?.0.orderOut(nil)
        }
        for entry in entries {
            let panel = panels[entry.key]?.0 ?? {
                let panel = CanvasTabBarPanel()
                panels[entry.key] = (panel, [])
                return panel
            }()
            panels[entry.key] = (panel, entry.items)
            panel.setFrame(entry.frame.cgRect, display: true)
            panel.contentView = FirstMouseHostingView(rootView: CanvasTabBarView(
                items: entry.items,
                onSelect: { [weak self] windowID in self?.onSelect?(windowID) }
            ))
            panel.orderFrontRegardless()
        }
    }

    func clear() {
        for (panel, _) in panels.values {
            panel.orderOut(nil)
        }
        panels.removeAll()
    }
}
```

- [ ] **Step 2: `CanvasManager` 接入 tab 条**

- 属性：`private let tabBars = CanvasTabBarController()`；init 里 `tabBars.onSelect = { [weak self] windowID in self?.selectTab(windowID) }`。
- `applyLayout` 末尾调用 `updateTabBars(for: key, state: state, frames: frames, geometry: geometry)`：
  - 只给 `column.isTabGroup` 且列 frame 与 `geometry.usableFrame` 水平相交的列生成 Entry；`key = column.windowIDs.first ?? 0`；
  - `items`：`column.windowIDs` 中能取到 `WindowStore.shared.trackedWindow` 的，`title = window.title`，`isActive = id == column.activeWindowID`；
  - tab 条 accessibility frame：`WindowFrame(x: frames[index].x, y: geometry.usableFrame.y, width: frames[index].width, height: WindowGeometry.canvasTabBarHeight - 2)`，用 `geometry.appKitFrame(from:)` 转成 AppKit 坐标；
  - 调用 `tabBars.update(entries:)`；当 `states[key]` 不存在时 `tabBars.clear()`。
- `selectTab(_ windowID: Int)`：找到含该窗口的 state/列；把列和 state 的 active 设为该窗口，applyLayout，窗口 `focus()`。
- `clear()` 和 `collapseActive()` 清空时调用 `tabBars.clear()`。
- `handle(_:)` 里 `.windowTitleChanged` 事件触发 `if let key = preferredKey() { applyLayout(key, animated: false) }` 刷新标题（保持位置不变，只刷新叠层与窗口 frame 幂等）。
- `refreshSpaceState()` 末尾：`if let key = preferredKey() { applyLayout(key, animated: false) } else { tabBars.clear() }`。

- [ ] **Step 3: 构建验证**

Run: `swift build`
Expected: 编译通过；`FirstMouseHostingView` 来自 `FocusSwitcher.swift`，可直接使用。

---

### Task 5: 验证

**Files:** 无新增

- [ ] **Step 1: 单元测试**

Run: `swift test`
Expected: 既有测试 + 新增 `CanvasLayoutTests` 全部通过。

- [ ] **Step 2: 手工构建 app**

Run: `./Scripts/build-app.sh debug`
Expected: 成功产出 `build/pile.app`。

- [ ] **Step 3: 手工检查清单**（需要辅助功能权限；不能自动验证）
1. `⌥\`` 进入画布：窗口变成全高列，默认每列半屏宽，两列正好拼满。
2. `⌥⌘←/→` 切列，活跃列完整可见；`⌥.` 循环 1/3、1/2、2/3；`⌥⇧F` 整屏/恢复。
3. `⌥T` 把当前列与右列合并为 tab 组：两窗口重叠、顶部出现 tab 条、点击可切、`⌥↑/↓` 可切。
4. 在普通列上 `⌥⇧←/→` 邻接组时并入；在组内 `⌥⇧←/→` 把当前窗口移出成独立列；普通列之间交换位置。
5. 画布中新开窗口自动成为活跃列右侧的新列。
6. 关闭/最小化活跃 tab 后同组下一个接替；关闭整列后相邻列接替。
7. 画布内 `⌥1/2/3` 提示先收起画布；收起画布后单窗口居中预设仍正常。
8. 收起画布、切 Space、多屏下 tab 条不残留。
