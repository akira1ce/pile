import AppKit
import OSLog

/// Owns expanded horizontal canvas state, keyed by the real Space and display that hold it.
/// Membership changes arrive from `WindowStore`; this type never discovers windows itself.
@MainActor
final class CanvasManager {
    struct SwitcherSnapshot {
        let screen: NSScreen
        let orderedWindows: [Window]
        let activeWindow: Window
    }

    private struct Key: Hashable {
        let spaceID: Int
        let screenUUID: String
    }

    private struct State {
        var windowIDs: [Int]
        var activeWindowID: Int
        var sizes: [Int: WindowFrame]
    }

    private let preferences: PreferencesStore
    private let onStatus: @MainActor (String) -> Void
    private let onActiveChanged: @MainActor (Bool) -> Void
    private let logger = Logger(subsystem: "com.akira1ce.pile", category: "Canvas")
    private var states: [Key: State] = [:]
    private var subscription: WindowStore.Subscription?
    private var pendingCanvasInsertions: Set<Int> = []
    private var reportedActive = false

    init(
        preferences: PreferencesStore,
        onStatus: @escaping @MainActor (String) -> Void,
        onActiveChanged: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.preferences = preferences
        self.onStatus = onStatus
        self.onActiveChanged = onActiveChanged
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
        pendingCanvasInsertions.removeAll()
        reportActiveState()
    }

    /// The current Spaces changed. Activation follows Space IDs instead of matching window
    /// signatures after a delay.
    func refreshSpaceState() {
        reportActiveState()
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
        var sizes: [Int: WindowFrame] = [:]
        for window in ordered {
            sizes[window.id] = window.frame
        }
        states[key] = State(windowIDs: ordered.map(\.id), activeWindowID: focused.id, sizes: sizes)
        WindowStore.shared.startIfNeeded()
        applyLayout(key, animated: preferences.preferences.animationsEnabled)
        reportActiveState()
        logger.info("enter space=\(key.spaceID, privacy: .public) screen=\(key.screenUUID, privacy: .public) windows=\(ordered.count, privacy: .public)")
        onStatus("窗口已排成画布")
    }

    func collapseActive() {
        guard let key = preferredKey(), let state = states[key],
              let geometry = geometry(for: key.screenUUID) else { return }
        let windows = state.windowIDs.compactMap(WindowStore.shared.trackedWindow(withID:))
            .filter { !$0.isMinimized }
        guard !windows.isEmpty else {
            states.removeValue(forKey: key)
            reportActiveState()
            return
        }
        let activeIndex = WindowGeometry.canvasActiveIndex(windowIDs: windows.map(\.id), activeID: state.activeWindowID)
        let active = windows[activeIndex]

        states.removeValue(forKey: key)
        if states.isEmpty { pendingCanvasInsertions.removeAll() }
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

    func updateWindowFrame(_ frame: WindowFrame, for windowID: Int) {
        for key in states.keys {
            states[key]?.sizes[windowID] = frame
        }
    }

    func step(reverse: Bool) {
        guard let key = preferredKey(), var state = states[key] else {
            return
        }
        let ordered = state.windowIDs.filter { WindowStore.shared.trackedWindow(withID: $0)?.isMinimized == false }
        guard ordered.count > 1 else {
            return
        }
        let current = ordered.firstIndex(of: state.activeWindowID) ?? 0
        let next = min(max(current + (reverse ? -1 : 1), 0), ordered.count - 1)
        guard next != current else {
            return
        }
        state.activeWindowID = ordered[next]
        states[key] = state
        _ = WindowStore.shared.trackedWindow(withID: ordered[next])?.focus()
        applyLayout(key, animated: preferences.preferences.animationsEnabled)
        onStatus("画布 \(next + 1)/\(ordered.count)")
    }

    func moveActive(reverse: Bool) {
        guard let key = preferredKey(), var state = states[key] else { return }
        guard let moved = WindowGeometry.movedCanvasWindowIDs(
            state.windowIDs,
            activeID: state.activeWindowID,
            offset: reverse ? -1 : 1
        ) else {
            onStatus(reverse ? "当前窗口已在画布最左侧" : "当前窗口已在画布最右侧")
            return
        }
        state.windowIDs = moved
        states[key] = state
        applyLayout(key, animated: preferences.preferences.animationsEnabled)
        let position = (moved.firstIndex(of: state.activeWindowID) ?? 0) + 1
        onStatus("画布 \(position)/\(moved.count)")
    }

    func switcherSnapshot() -> SwitcherSnapshot? {
        guard let key = preferredKey(), let state = states[key],
              let screen = screen(for: key.screenUUID) else { return nil }
        let ordered = state.windowIDs.compactMap(WindowStore.shared.trackedWindow(withID:))
            .filter { !$0.isMinimized }
        guard let active = ordered.first(where: { $0.id == state.activeWindowID }) ?? ordered.first else { return nil }
        return SwitcherSnapshot(
            screen: screen,
            orderedWindows: ordered,
            activeWindow: active
        )
    }

    func handleActivation(of window: Window) {
        _ = recenterIfInCanvas(window)
    }

    func recenterIfInCanvas(_ window: Window) -> Bool {
        for key in states.keys {
            guard var state = states[key],
                  let index = state.windowIDs.firstIndex(of: window.id) else {
                continue
            }
            if state.activeWindowID != window.id {
                state.activeWindowID = window.id
                states[key] = state
                applyLayout(key, animated: preferences.preferences.animationsEnabled)
                onStatus("画布 \(index + 1)/\(state.windowIDs.count)")
            }
            return true
        }
        return false
    }

    private func handle(_ change: WindowStore.Change) {
        if change.events.contains(.windowCreated), !currentKeys.isEmpty {
            pendingCanvasInsertions.insert(change.windowID)
        }
        if pendingCanvasInsertions.contains(change.windowID),
           insertIntoCanvasIfEligible(change.window) {
            pendingCanvasInsertions.remove(change.windowID)
        }
        switch change.events.last {
        case .windowDestroyed, .windowMinimized:
            pendingCanvasInsertions.remove(change.windowID)
            removeWindow(change.windowID)
        case .windowFocused:
            handleActivation(of: change.window)
        default:
            break
        }
        if change.events.contains(where: {
            $0 == .windowInCurrentSpace || $0 == .windowNotInCurrentSpace
        }) {
            reportActiveState()
            if change.new?.hasFocus == true {
                handleActivation(of: change.window)
            }
        }
    }

    private func insertIntoCanvasIfEligible(_ window: Window) -> Bool {
        guard isCanvasWindow(window),
              let screenUUID = window.screenUUID,
              let key = currentKeys.first(where: { $0.screenUUID == screenUUID }),
              var state = states[key] else {
            return false
        }
        guard !state.windowIDs.contains(window.id) else { return true }

        state.windowIDs = WindowGeometry.appendedCanvasWindowIDs(state.windowIDs, windowID: window.id)
        state.sizes[window.id] = window.frame
        if window.state.hasFocus {
            state.activeWindowID = window.id
        }
        states[key] = state
        applyLayout(key, animated: preferences.preferences.animationsEnabled)
        let position = (state.windowIDs.firstIndex(of: state.activeWindowID) ?? 0) + 1
        onStatus("画布 \(position)/\(state.windowIDs.count)")
        return true
    }

    private func isCanvasWindow(_ window: Window) -> Bool {
        WindowFilter.isCanvasCandidate(window.state, ownPID: ProcessInfo.processInfo.processIdentifier)
            && WindowServerSnapshot.isNormalLayer(window.id)
    }

    private func removeWindow(_ id: Int) {
        var changedKeys: [Key] = []
        for key in Array(states.keys) {
            guard var state = states[key], let index = state.windowIDs.firstIndex(of: id) else { continue }
            state.windowIDs.remove(at: index)
            state.sizes.removeValue(forKey: id)
            if state.windowIDs.isEmpty {
                states.removeValue(forKey: key)
            } else {
                if state.activeWindowID == id {
                    state.activeWindowID = state.windowIDs[min(index, state.windowIDs.count - 1)]
                }
                states[key] = state
                changedKeys.append(key)
            }
        }
        for key in changedKeys {
            applyLayout(key, animated: preferences.preferences.animationsEnabled)
        }
        if states.isEmpty { pendingCanvasInsertions.removeAll() }
        reportActiveState()
    }

    private func applyLayout(_ key: Key, animated: Bool) {
        guard let state = states[key], let geometry = geometry(for: key.screenUUID) else {
            return
        }
        let windows = state.windowIDs.compactMap(WindowStore.shared.trackedWindow(withID:))
            .filter { !$0.isMinimized }
        guard !windows.isEmpty else {
            states.removeValue(forKey: key)
            reportActiveState()
            return
        }
        let activeIndex = WindowGeometry.canvasActiveIndex(windowIDs: windows.map(\.id), activeID: state.activeWindowID)
        let widths = windows.map { state.sizes[$0.id]?.width ?? $0.frame.width }
        let heights = windows.map { state.sizes[$0.id]?.height ?? $0.frame.height }
        let slots = WindowGeometry.canvasSlots(widths: widths, spacing: preferences.preferences.stacked.gap)
        let visible = geometry.usableFrame
        let offset = visible.x + visible.width / 2 - slots[activeIndex] - widths[activeIndex] / 2
        let screenFrames = NSScreen.screens.compactMap(ScreenGeometry.init(screen:)).map(\.screenFrame)
        let duration = animated ? WindowAnimator.shared.defaultDuration : 0
        for (index, window) in windows.enumerated() {
            let logical = WindowFrame(
                x: offset + slots[index],
                y: visible.y + (visible.height - heights[index]) / 2,
                width: widths[index],
                height: heights[index]
            )
            let frame = WindowGeometry.parkedCanvasFrame(logical, in: screenFrames)
            _ = window.moveAndResize(frame, duration: duration)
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
