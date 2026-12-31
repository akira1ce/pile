import AppKit
import OSLog

/// Owns expanded horizontal canvas state, keyed by the real Space and display that hold it.
/// Membership changes arrive from `WindowStore`; this type never discovers windows itself.
@MainActor
final class CanvasManager {
    struct SwitcherSnapshot {
        let screen: NSScreen
        let orderedWindowIDs: [Int]
        let activeWindow: Window
    }

    private struct Key: Hashable {
        let spaceID: Int
        let screenUUID: String
    }

    private struct State {
        var columns: [CanvasColumn]
        var activeWindowID: Int
        var cameraX: Double
    }

    private let preferences: PreferencesStore
    private let onStatus: @MainActor (String) -> Void
    private let onActiveChanged: @MainActor (Bool) -> Void
    private let logger = Logger(subsystem: "com.akira1ce.pile", category: "Canvas")
    private let tabBars = CanvasTabBarController()
    private var states: [Key: State] = [:]
    private var subscription: WindowStore.Subscription?
    private var reportedActive = false

    init(
        preferences: PreferencesStore,
        onStatus: @escaping @MainActor (String) -> Void,
        onActiveChanged: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.preferences = preferences
        self.onStatus = onStatus
        self.onActiveChanged = onActiveChanged
        tabBars.onSelect = { [weak self] windowID in
            self?.selectTab(windowID)
        }
        subscription = WindowStore.shared.subscribe { [weak self] change in
            self?.handle(change)
        }
    }

    var hasActiveState: Bool { !currentKeys.isEmpty }

    func initialWindows() -> [Window] {
        WindowStore.shared.startIfNeeded()
        return WindowFilter(visible: true, currentSpace: true).windows().filter(isCanvasWindow)
    }

    func clear() {
        states.removeAll()
        tabBars.clear()
        reportActiveState()
    }

    /// The current Spaces changed. Activation follows Space IDs instead of matching window
    /// signatures after a delay.
    func refreshSpaceState() {
        reportActiveState()
        tabBars.clear()
    }

    func enter(focused: Window, windows: [Window], geometry: ScreenGeometry) {
        let ordered = windows.sorted { lhs, rhs in
            let left = lhs.frame
            let right = rhs.frame
            return left.x == right.x ? lhs.id < rhs.id : left.x < right.x
        }
        guard ordered.contains(where: { $0.id == focused.id }) else { return }

        let key = Key(spaceID: WindowScreens.currentSpaceID(for: geometry.uuid) ?? 0,
                      screenUUID: geometry.uuid)
        let columns = ordered.map {
            CanvasColumn(
                windowIDs: [$0.id],
                activeWindowID: $0.id,
                widthRatio: WindowGeometry.canvasDefaultWidthRatio,
                previousWidthRatio: nil
            )
        }
        states[key] = State(columns: columns, activeWindowID: focused.id, cameraX: 0)
        WindowStore.shared.startIfNeeded()
        applyLayout(key, animated: preferences.preferences.animationsEnabled, action: "enter")
        reportActiveState()
        logger.info("enter space=\(key.spaceID, privacy: .public) screen=\(key.screenUUID, privacy: .public) columns=\(columns.count, privacy: .public)")
        onStatus("窗口已排成画布")
    }

    func collapseActive() {
        guard let key = preferredKey(), let state = states[key],
              let geometry = geometry(for: key.screenUUID) else { return }
        let windows = state.columns.flatMap(\.windowIDs)
            .compactMap(WindowStore.shared.trackedWindow(withID:))
            .filter { !$0.isMinimized }
        guard !windows.isEmpty else {
            states.removeValue(forKey: key)
            reportActiveState()
            return
        }
        let active = WindowStore.shared.trackedWindow(withID: state.activeWindowID) ?? windows[0]

        states.removeValue(forKey: key)
        refreshTabBars(animated: false)
        reportActiveState()
        let base = WindowGeometry.centeredFrame(sizeOf: active.frame, in: geometry)
        let duration = preferences.preferences.animationsEnabled ? WindowAnimator.shared.defaultDuration : 0
        var succeeded = true
        for window in windows.reversed() {
            succeeded = window.moveAndResize(base, duration: duration) && succeeded
        }
        _ = active.focus()
        logger.info("collapse space=\(key.spaceID, privacy: .public) windows=\(windows.count, privacy: .public)")
        onStatus(succeeded ? "窗口已居中收起" : "部分窗口未能调整")
    }

    func step(reverse: Bool) {
        guard let key = preferredKey(), var state = states[key] else {
            return
        }
        let count = state.columns.count
        guard count > 1 else {
            onStatus("当前只有一列")
            return
        }
        let current = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
        let next = min(max(current + (reverse ? -1 : 1), 0), count - 1)
        guard next != current else {
            onStatus(reverse ? "已在最左列" : "已在最右列")
            return
        }
        state.activeWindowID = state.columns[next].activeWindowID
        states[key] = state
        applyLayout(key, animated: preferences.preferences.animationsEnabled, action: "step")
        _ = WindowStore.shared.trackedWindow(withID: state.activeWindowID)?.focus()
        onStatus("画布 \(next + 1)/\(count)")
    }

    func moveActive(reverse: Bool) {
        guard let key = preferredKey(), var state = states[key] else { return }
        guard let result = WindowGeometry.canvasMovedActive(
            columns: state.columns,
            activeWindowID: state.activeWindowID,
            offset: reverse ? -1 : 1
        ) else {
            onStatus(reverse ? "当前窗口已在画布最左侧" : "当前窗口已在画布最右侧")
            return
        }
        state.columns = result.0
        state.activeWindowID = result.1
        states[key] = state
        applyLayout(key, animated: preferences.preferences.animationsEnabled, action: "move")
        let position = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID) + 1
        onStatus("画布 \(position)/\(state.columns.count)")
    }

    func stepTab(reverse: Bool) {
        guard let key = preferredKey(), var state = states[key] else { return }
        let columnIndex = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
        guard state.columns.indices.contains(columnIndex) else { return }
        let column = state.columns[columnIndex]
        guard column.isTabGroup,
              let current = column.windowIDs.firstIndex(of: state.activeWindowID) else {
            onStatus("当前列只有一个窗口")
            return
        }
        let next = WindowGeometry.canvasNextTabIndex(count: column.windowIDs.count, current: current, offset: reverse ? -1 : 1)
        state.columns[columnIndex].activeWindowID = column.windowIDs[next]
        state.activeWindowID = column.windowIDs[next]
        states[key] = state
        refreshTabBars(animated: false)
        _ = WindowStore.shared.trackedWindow(withID: state.activeWindowID)?.focus()
        onStatus("标签 \(next + 1)/\(column.windowIDs.count)")
    }

    func toggleTabs() {
        guard let key = preferredKey(), var state = states[key] else { return }
        let columnIndex = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
        let wasGroup = state.columns.indices.contains(columnIndex) && state.columns[columnIndex].isTabGroup
        guard let result = WindowGeometry.canvasMergedOrSplit(columns: state.columns, activeWindowID: state.activeWindowID) else {
            onStatus("右侧没有可合并的窗口")
            return
        }
        state.columns = result.0
        state.activeWindowID = result.1
        states[key] = state
        applyLayout(key, animated: preferences.preferences.animationsEnabled, action: "tabs")
        onStatus(wasGroup ? "已拆出标签" : "已合并为标签组")
    }

    func cycleWidth() {
        guard let key = preferredKey(), var state = states[key] else { return }
        let index = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
        guard state.columns.indices.contains(index) else { return }
        state.columns[index].widthRatio = WindowGeometry.canvasCycledWidthRatio(after: state.columns[index].widthRatio)
        state.columns[index].previousWidthRatio = nil
        states[key] = state
        applyLayout(key, animated: preferences.preferences.animationsEnabled, action: "width")
        let percent = Int((state.columns[index].widthRatio * 100).rounded())
        onStatus("列宽 \(percent)%")
    }

    func toggleFullWidth() {
        guard let key = preferredKey(), var state = states[key] else { return }
        let index = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
        guard state.columns.indices.contains(index) else { return }
        state.columns[index] = WindowGeometry.canvasToggledFullWidth(state.columns[index])
        states[key] = state
        applyLayout(key, animated: preferences.preferences.animationsEnabled, action: "fullWidth")
        onStatus(state.columns[index].widthRatio >= WindowGeometry.canvasFullWidthRatio - 0.001 ? "整屏宽" : "已恢复列宽")
    }

    func switcherSnapshot() -> SwitcherSnapshot? {
        guard let key = preferredKey(), let state = states[key],
              let screen = screen(for: key.screenUUID) else { return nil }
        let ordered = state.columns.flatMap(\.windowIDs).compactMap(WindowStore.shared.trackedWindow(withID:))
            .filter { !$0.isMinimized }
        guard let active = ordered.first(where: { $0.id == state.activeWindowID }) ?? ordered.first else { return nil }
        return SwitcherSnapshot(
            screen: screen,
            orderedWindowIDs: ordered.map(\.id),
            activeWindow: active
        )
    }

    /// Removes a window from the canvas without changing window focus, reflowing the remaining
    /// columns. Returns whether the window was a canvas member.
    @discardableResult
    func detachWindow(_ windowID: Int) -> Bool {
        var changedKeys: [Key] = []
        var detached = false
        for key in Array(states.keys) {
            guard var state = states[key],
                  let result = WindowGeometry.canvasDetachedWindow(columns: state.columns, windowID: windowID) else {
                continue
            }
            detached = true
            let wasActive = state.activeWindowID == windowID
            state.columns = result.columns
            if state.columns.isEmpty {
                states.removeValue(forKey: key)
            } else {
                if wasActive {
                    state.activeWindowID = result.activeWindowID ?? state.activeWindowID
                }
                states[key] = state
                changedKeys.append(key)
            }
        }
        guard detached else { return false }
        for key in changedKeys {
            applyLayout(key, animated: preferences.preferences.animationsEnabled, action: "detach")
        }
        reportActiveState()
        if changedKeys.isEmpty {
            refreshTabBars(animated: false)
        }
        return true
    }

    func handleActivation(of window: Window) {
        _ = recenterIfInCanvas(window)
    }

    func recenterIfInCanvas(_ window: Window) -> Bool {
        for key in states.keys {
            guard var state = states[key],
                  let columnIndex = state.columns.firstIndex(where: { $0.windowIDs.contains(window.id) }) else {
                continue
            }
            if state.columns[columnIndex].activeWindowID != window.id || state.activeWindowID != window.id {
                let activeColumnIndex = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
                state.columns[columnIndex].activeWindowID = window.id
                state.activeWindowID = window.id
                states[key] = state
                if activeColumnIndex == columnIndex {
                    refreshTabBars(animated: false)
                } else {
                    applyLayout(key, animated: preferences.preferences.animationsEnabled, action: "focus")
                }
                onStatus("画布 \(columnIndex + 1)/\(state.columns.count)")
            }
            return true
        }
        return false
    }

    private func handle(_ change: WindowStore.Change) {
        switch change.events.last {
        case .windowDestroyed, .windowMinimized:
            removeWindow(change.windowID)
        case .windowFocused:
            handleActivation(of: change.window)
        default:
            break
        }
        if change.events.contains(.windowTitleChanged) {
            refreshTabBars(animated: false)
        }
        if !change.isSilent,
           change.events.contains(where: {
               $0 == .windowCreated || $0 == .windowOnScreen || $0 == .windowInCurrentSpace
           }) {
            addWindow(change.window)
        }
        if change.events.contains(where: {
            $0 == .windowInCurrentSpace || $0 == .windowNotInCurrentSpace
        }) {
            reportActiveState()
            if change.new?.hasFocus == true {
                handleActivation(of: change.window)
            }
            refreshTabBars(animated: false)
        }
    }

    private func isCanvasWindow(_ window: Window) -> Bool {
        !window.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && WindowFilter.isCanvasCandidate(window.state, ownPID: ProcessInfo.processInfo.processIdentifier)
            && WindowServerSnapshot.isNormalLayer(window.id)
    }

    private func addWindow(_ window: Window) {
        guard preferences.preferences.autoAddNewWindows,
              !states.isEmpty, isCanvasWindow(window),
              !states.values.contains(where: { state in
                  state.columns.contains { $0.windowIDs.contains(window.id) }
              }) else { return }
        let key = currentKeys.first(where: { $0.screenUUID == window.state.screenUUID }) ?? preferredKey()
        guard let key, var state = states[key], !state.columns.isEmpty else { return }
        let activeIndex = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
        let column = CanvasColumn(
            windowIDs: [window.id],
            activeWindowID: window.id,
            widthRatio: WindowGeometry.canvasDefaultWidthRatio,
            previousWidthRatio: nil
        )
        state.columns.insert(column, at: min(activeIndex + 1, state.columns.count))
        state.activeWindowID = window.id
        states[key] = state
        applyLayout(key, animated: preferences.preferences.animationsEnabled, action: "newWindow")
        onStatus("新窗口已入列")
    }

    private func removeWindow(_ id: Int) {
        var changedKeys: [Key] = []
        for key in Array(states.keys) {
            guard var state = states[key],
                  let columnIndex = state.columns.firstIndex(where: { $0.windowIDs.contains(id) }) else { continue }
            var column = state.columns[columnIndex]
            guard let tabIndex = column.windowIDs.firstIndex(of: id) else { continue }
            column.windowIDs.remove(at: tabIndex)
            state.columns.remove(at: columnIndex)
            if column.windowIDs.isEmpty {
                if state.activeWindowID == id {
                    if !state.columns.isEmpty {
                        let next = state.columns[min(columnIndex, state.columns.count - 1)]
                        state.activeWindowID = next.activeWindowID
                    }
                }
            } else {
                if column.activeWindowID == id {
                    column.activeWindowID = column.windowIDs[min(tabIndex, column.windowIDs.count - 1)]
                }
                state.columns.insert(column, at: columnIndex)
                if state.activeWindowID == id {
                    state.activeWindowID = column.activeWindowID
                }
            }
            if state.columns.isEmpty {
                states.removeValue(forKey: key)
            } else {
                states[key] = state
                changedKeys.append(key)
            }
        }
        for key in changedKeys {
            applyLayout(key, animated: preferences.preferences.animationsEnabled, action: "removeWindow")
        }
        reportActiveState()
        if changedKeys.isEmpty {
            refreshTabBars(animated: false)
        }
    }

    private func applyLayout(_ key: Key, animated: Bool, action: String = "layout") {
        guard let state = states[key], let geometry = geometry(for: key.screenUUID) else {
            refreshTabBars(animated: false)
            return
        }
        guard !state.columns.isEmpty else {
            states.removeValue(forKey: key)
            reportActiveState()
            refreshTabBars(animated: false)
            return
        }
        let activeIndex = WindowGeometry.canvasActiveColumnIndex(columns: state.columns, activeWindowID: state.activeWindowID)
        let gap = WindowGeometry.canvasGap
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
        let layoutStart = PerfLog.isEnabled ? ProcessInfo.processInfo.systemUptime : 0
        var windowCount = 0
        var moved = 0
        var skipped = 0
        for (index, column) in state.columns.enumerated() {
            let frame = WindowGeometry.parkedCanvasFrame(frames[index], in: screenFrames)
            for windowID in column.windowIDs {
                guard let window = WindowStore.shared.trackedWindow(withID: windowID), !window.isMinimized else { continue }
                windowCount += 1
                if window.frame.isApproximatelyEqual(to: frame, tolerance: 1) {
                    skipped += 1
                    continue
                }
                _ = window.moveAndResize(frame, duration: duration)
                moved += 1
            }
        }
        if PerfLog.isEnabled {
            PerfLog.shared.recordLayout(
                action: action,
                columns: state.columns.count,
                windows: windowCount,
                moved: moved,
                skipped: skipped,
                duration: ProcessInfo.processInfo.systemUptime - layoutStart
            )
        }
        refreshTabBars(animated: animated)
    }

    private func refreshTabBars(animated: Bool) {
        var entries: [CanvasTabBarController.Entry] = []
        for key in currentKeys {
            guard let state = states[key], let geometry = geometry(for: key.screenUUID) else { continue }
            let frames = WindowGeometry.canvasColumnFrames(
                columns: state.columns,
                usableFrame: geometry.usableFrame,
                gap: WindowGeometry.canvasGap,
                cameraX: state.cameraX
            )
            for (index, column) in state.columns.enumerated() where column.isTabGroup {
                let frame = frames[index]
                guard frame.maxX > geometry.usableFrame.x, frame.x < geometry.usableFrame.maxX else { continue }
                let items = column.windowIDs.compactMap { windowID -> CanvasTabBarItem? in
                    guard let window = WindowStore.shared.trackedWindow(withID: windowID) else { return nil }
                    return CanvasTabBarItem(
                        id: windowID,
                        title: window.title,
                        isActive: windowID == column.activeWindowID
                    )
                }
                guard items.count > 1 else { continue }
                let tabFrame = WindowFrame(
                    x: frame.x + 2,
                    y: frame.y - WindowGeometry.canvasTabBarHeight + 1,
                    width: max(0, frame.width - 4),
                    height: WindowGeometry.canvasTabBarHeight - 2
                )
                let appKitRect = geometry.appKitFrame(from: tabFrame.cgRect)
                entries.append(CanvasTabBarController.Entry(
                    key: column.windowIDs.first ?? 0,
                    items: items,
                    frame: WindowFrame.from(appKitRect)
                ))
            }
        }
        let duration = animated && preferences.preferences.animationsEnabled
            ? WindowAnimator.shared.defaultDuration
            : 0
        tabBars.update(entries: entries, duration: duration)
    }

    private func selectTab(_ windowID: Int) {
        for key in states.keys {
            guard var state = states[key],
                  let columnIndex = state.columns.firstIndex(where: { $0.windowIDs.contains(windowID) }) else {
                continue
            }
            state.columns[columnIndex].activeWindowID = windowID
            state.activeWindowID = windowID
            states[key] = state
            refreshTabBars(animated: false)
            _ = WindowStore.shared.trackedWindow(withID: windowID)?.focus()
            let position = (state.columns[columnIndex].windowIDs.firstIndex(of: windowID) ?? 0) + 1
            onStatus("标签 \(position)/\(state.columns[columnIndex].windowIDs.count)")
            return
        }
    }

    private var currentKeys: [Key] {
        guard let spaces = WindowScreens.currentSpaceIDs() else { return Array(states.keys) }
        return states.keys.filter { spaces.contains($0.spaceID) }
    }

    private func preferredKey() -> Key? {
        let current = currentKeys
        guard !current.isEmpty else { return nil }
        let location = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(location) }),
           let uuid = WindowScreens.uuid(of: screen),
           let match = current.first(where: { $0.screenUUID == uuid }) {
            return match
        }
        return current.first
    }

    private func reportActiveState() {
        let active = hasActiveState
        guard active != reportedActive else { return }
        reportedActive = active
        onActiveChanged(active)
    }

    private func geometry(for screenUUID: String) -> ScreenGeometry? {
        screen(for: screenUUID).flatMap(ScreenGeometry.init(screen:))
    }

    private func screen(for screenUUID: String) -> NSScreen? {
        NSScreen.screens.first { WindowScreens.uuid(of: $0) == screenUUID }
    }

}
