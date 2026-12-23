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
        windowDiagnostic("canvas.init subscription=\(subscription != nil)")
    }

    var hasActiveState: Bool { !currentKeys.isEmpty }

    func clear() {
        states.removeAll()
        reportActiveState()
    }

    /// The current Spaces changed. Activation follows Space IDs instead of matching window
    /// signatures after a delay.
    func refreshSpaceState() {
        reportActiveState()
    }

    func enter(focused: Window, windows: [Window], geometry: ScreenGeometry) {
        var ordered = windows.sorted { lhs, rhs in
            let left = lhs.frame
            let right = rhs.frame
            return left.x == right.x ? lhs.id < rhs.id : left.x < right.x
        }
        if !ordered.contains(where: { $0.id == focused.id }) {
            ordered.insert(focused, at: 0)
        }
        guard !ordered.isEmpty else { return }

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
        windowDiagnostic("canvas.enter key=\(key.spaceID):\(key.screenUUID) windows=\(ordered.map(\.id)) active=\(focused.id) activeState=\(hasActiveState) currentSpaces=\(WindowScreens.currentSpaceIDs().map { String(describing: $0) } ?? "nil")")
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
        reportActiveState()
        let base = WindowGeometry.centeredFrame(sizeOf: active.frame, in: geometry)
        let duration = preferences.preferences.animationsEnabled ? WindowAnimator.shared.defaultDuration : 0
        var succeeded = true
        for window in windows.reversed() {
            succeeded = window.moveAndResize(base, duration: duration) && succeeded
        }
        let focused = active.focus()
        logger.info("collapse space=\(key.spaceID, privacy: .public) windows=\(windows.count, privacy: .public)")
        windowDiagnostic("canvas.collapse key=\(key.spaceID):\(key.screenUUID) active=\(active.id) activeIndex=\(activeIndex) focused=\(focused) moved=\(succeeded)")
        onStatus(succeeded ? "窗口已居中收起" : "部分窗口未能调整")
    }

    func updateWindowFrame(_ frame: WindowFrame, for windowID: Int) {
        for key in states.keys {
            states[key]?.sizes[windowID] = frame
        }
    }

    func step(reverse: Bool) {
        guard let key = preferredKey(), var state = states[key] else {
            windowDiagnostic("canvas.step.noCanvas reverse=\(reverse) states=\(states.count) currentSpaces=\(WindowScreens.currentSpaceIDs().map { String(describing: $0) } ?? "nil")")
            return
        }
        let ordered = state.windowIDs.filter { WindowStore.shared.trackedWindow(withID: $0)?.isMinimized == false }
        guard ordered.count > 1 else {
            windowDiagnostic("canvas.step.tooFew key=\(key.spaceID):\(key.screenUUID) tracked=\(ordered) state=\(state.windowIDs)")
            return
        }
        let current = ordered.firstIndex(of: state.activeWindowID) ?? 0
        let next = min(max(current + (reverse ? -1 : 1), 0), ordered.count - 1)
        guard next != current else {
            windowDiagnostic("canvas.step.atEdge current=\(current) next=\(next) ordered=\(ordered)")
            return
        }
        let previousID = state.activeWindowID
        state.activeWindowID = ordered[next]
        states[key] = state
        let focused = WindowStore.shared.trackedWindow(withID: ordered[next])?.focus() ?? false
        windowDiagnostic("canvas.step key=\(key.spaceID):\(key.screenUUID) from=\(previousID) to=\(ordered[next]) focusResult=\(focused)")
        applyLayout(key, animated: preferences.preferences.animationsEnabled)
        onStatus("画布 \(next + 1)/\(ordered.count)")
    }

    func switcherSnapshot() -> SwitcherSnapshot? {
        guard let key = preferredKey(), let state = states[key],
              let screen = screen(for: key.screenUUID) else { return nil }
        let ordered = state.windowIDs.compactMap(WindowStore.shared.trackedWindow(withID:))
            .filter { !$0.isMinimized }
        guard let active = ordered.first(where: { $0.id == state.activeWindowID }) ?? ordered.first else { return nil }
        return SwitcherSnapshot(
            screen: screen,
            orderedWindows: [active] + ordered.filter { $0.id != active.id },
            activeWindow: active
        )
    }

    func handleActivation(of window: Window) {
        guard WindowFilter.isAutoCenterCandidate(window.state, ownPID: ProcessInfo.processInfo.processIdentifier) else { return }
        if !recenterIfInCanvas(window) {
            centerIfNeeded(window)
        }
    }

    func recenterIfInCanvas(_ window: Window) -> Bool {
        windowDiagnostic("canvas.recenter.enter window=\(window.id) active=\(window.isFocused) states=\(states.keys.map { "\($0.spaceID):\($0.screenUUID)" })")
        for key in states.keys {
            guard var state = states[key],
                  let index = state.windowIDs.firstIndex(of: window.id) else {
                windowDiagnostic("canvas.recenter.notMember key=\(key.spaceID):\(key.screenUUID) window=\(window.id) members=\(states[key]?.windowIDs ?? [])")
                continue
            }
            if state.activeWindowID != window.id {
                let previousActive = state.activeWindowID
                state.activeWindowID = window.id
                states[key] = state
                windowDiagnostic("canvas.recenter.apply key=\(key.spaceID):\(key.screenUUID) oldActive=\(previousActive) newActive=\(window.id) index=\(index)")
                applyLayout(key, animated: preferences.preferences.animationsEnabled)
                onStatus("画布 \(index + 1)/\(state.windowIDs.count)")
            } else {
                windowDiagnostic("canvas.recenter.sameActive key=\(key.spaceID):\(key.screenUUID) window=\(window.id) index=\(index)")
            }
            return true
        }
        windowDiagnostic("canvas.recenter.noMatch window=\(window.id)")
        return false
    }

    private func centerIfNeeded(_ window: Window) {
        let current = window.frame
        let targetScreen = window.screenUUID.flatMap(screen(for:))
            ?? WindowScreens.screen(containing: current.cgRect)
        guard let targetScreen, let geometry = ScreenGeometry(screen: targetScreen) else {
            windowDiagnostic("canvas.center.noScreen window=\(window.id) screen=\(window.screenUUID ?? "nil")")
            return
        }
        let target = WindowGeometry.centeredFrame(sizeOf: current, in: geometry)
        guard !current.isApproximatelyEqual(to: target, tolerance: 2) else {
            windowDiagnostic("canvas.center.alreadyCentered window=\(window.id) frame=\(current)")
            return
        }
        let duration = preferences.preferences.animationsEnabled ? WindowAnimator.shared.defaultDuration : 0
        let moved = window.moveAndResize(target, duration: duration)
        windowDiagnostic("canvas.center window=\(window.id) from=\(current) to=\(target) moved=\(moved)")
    }

    private func handle(_ change: WindowStore.Change) {
        if change.events.contains(.windowFocused) || change.events.contains(.windowUnfocused)
            || change.events.contains(.windowInCurrentSpace) || change.events.contains(.windowNotInCurrentSpace)
            || change.events.contains(.windowMinimized) || change.events.contains(.windowDestroyed) {
            windowDiagnostic("canvas.change window=\(change.windowID) events=\(change.events.map(\.rawValue)) last=\(change.events.last?.rawValue ?? "nil") states=\(states.count)")
        }
        switch change.events.last {
        case .windowDestroyed, .windowMinimized:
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
        reportActiveState()
    }

    private func applyLayout(_ key: Key, animated: Bool) {
        guard let state = states[key], let geometry = geometry(for: key.screenUUID) else {
            windowDiagnostic("canvas.layout.missing key=\(key.spaceID):\(key.screenUUID) hasState=\(states[key] != nil) hasGeometry=\(geometry(for: key.screenUUID) != nil)")
            return
        }
        let windows = state.windowIDs.compactMap(WindowStore.shared.trackedWindow(withID:))
            .filter { !$0.isMinimized }
        guard !windows.isEmpty else {
            windowDiagnostic("canvas.layout.empty key=\(key.spaceID):\(key.screenUUID) members=\(state.windowIDs)")
            states.removeValue(forKey: key)
            reportActiveState()
            return
        }
        let activeIndex = WindowGeometry.canvasActiveIndex(windowIDs: windows.map(\.id), activeID: state.activeWindowID)
        let activeID = windows[activeIndex].id
        let widths = windows.map { state.sizes[$0.id]?.width ?? $0.frame.width }
        let heights = windows.map { state.sizes[$0.id]?.height ?? $0.frame.height }
        let slots = WindowGeometry.canvasSlots(widths: widths, spacing: preferences.preferences.stacked.gap)
        let visible = geometry.usableFrame
        let offset = visible.x + visible.width / 2 - slots[activeIndex] - widths[activeIndex] / 2
        let duration = animated ? WindowAnimator.shared.defaultDuration : 0
        var written = 0
        var targets: [String] = []
        for (index, window) in windows.enumerated() {
            let frame = WindowFrame(
                x: offset + slots[index],
                y: visible.y + (visible.height - heights[index]) / 2,
                width: widths[index],
                height: heights[index]
            )
            targets.append("\(window.id)@\(Int(frame.x)),\(Int(frame.y)),\(Int(frame.width)),\(Int(frame.height))")
            if window.moveAndResize(frame, duration: duration) { written += 1 }
        }
        windowDiagnostic("canvas.layout.applied key=\(key.spaceID):\(key.screenUUID) active=\(activeID) index=\(activeIndex) written=\(written)/\(windows.count) targets=\(targets.joined(separator: ";"))")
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
        windowDiagnostic("canvas.active keyCount=\(states.count) currentKeyCount=\(currentKeys.count) active=\(active) reported=\(reportedActive)")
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
