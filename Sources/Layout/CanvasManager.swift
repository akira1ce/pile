import AppKit
import OSLog

/// Owns expanded horizontal canvas state per screen and desktop, and all movement.
@MainActor
final class CanvasManager {
    struct SwitcherSnapshot {
        let screen: NSScreen
        let orderedWindows: [WindowIdentity]
        let activeWindow: WindowIdentity
    }

    private struct State {
        let orderedWindowIDs: [String]
        var activeWindowID: String
    }

    private let accessibility: AccessibilityWindowService
    private let preferences: PreferencesStore
    private let onStatus: @MainActor (String) -> Void
    private let onActiveChanged: @MainActor (Bool) -> Void
    private let logger = Logger(subsystem: "com.akira1ce.pile", category: "Canvas")
    private var statesByScreen: [String: [String: State]] = [:]
    private var windowsBySignature: [String: [WindowIdentity]] = [:]
    private var activeSignatureByScreen: [String: String] = [:]
    private var spaceChangeGeneration = 0
    private lazy var focusObserver = WindowFocusObserver { [weak self] pid in
        self?.handleFocusedWindowChange(processID: pid)
    }

    init(
        accessibility: AccessibilityWindowService,
        preferences: PreferencesStore,
        onStatus: @escaping @MainActor (String) -> Void,
        onActiveChanged: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.accessibility = accessibility
        self.preferences = preferences
        self.onStatus = onStatus
        self.onActiveChanged = onActiveChanged
    }

    var hasActiveState: Bool { !activeSignatureByScreen.isEmpty }

    func clear() {
        let wasActive = hasActiveState
        spaceChangeGeneration += 1
        focusObserver.stopAll()
        statesByScreen.removeAll()
        windowsBySignature.removeAll()
        activeSignatureByScreen.removeAll()
        if wasActive { onActiveChanged(false) }
    }

    /// Re-activates whichever stored canvas belongs to the desktop we just switched to.
    func handleSpaceChange() {
        spaceChangeGeneration += 1
        let generation = spaceChangeGeneration
        let wasActive = hasActiveState
        activeSignatureByScreen.removeAll()
        focusObserver.stopAll()
        if wasActive { onActiveChanged(false) }

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard let self, generation == self.spaceChangeGeneration else { return }
            var matched: [(String, String)] = []
            for screen in NSScreen.screens {
                guard let geometry = ScreenGeometry(screen: screen) else { continue }
                let visible = self.accessibility.visibleWindowIDs(on: screen)
                if let signature = self.bestMatchingSignature(for: geometry.uuid, visibleIDs: visible) {
                    self.activeSignatureByScreen[geometry.uuid] = signature
                    matched.append((geometry.uuid, signature))
                }
            }
            self.logger.info("spaceChange matched=\(matched.count, privacy: .public) visible=\(NSScreen.screens.count, privacy: .public)")
            guard !self.activeSignatureByScreen.isEmpty else { return }
            self.refreshFocusObservers()
            self.onActiveChanged(true)
        }
    }

    func enter(
        focused: WindowIdentity,
        windows: [WindowIdentity],
        geometry: ScreenGeometry
    ) {
        let ordered = windows.sorted { lhs, rhs in
            lhs.frame.x == rhs.frame.x ? lhs.id < rhs.id : lhs.frame.x < rhs.frame.x
        }
        guard let activeIndex = ordered.firstIndex(where: { $0.id == focused.id }) else { return }
        let screenUUID = geometry.uuid
        let signature = Self.signature(for: ordered.map(\.id))
        let wasActive = hasActiveState
        statesByScreen[screenUUID, default: [:]][signature] = State(
            orderedWindowIDs: ordered.map(\.id),
            activeWindowID: focused.id
        )
        windowsBySignature[signature] = ordered
        activeSignatureByScreen[screenUUID] = signature
        refreshFocusObservers()
        if !wasActive { onActiveChanged(true) }
        applyLayout(screenUUID: screenUUID, signature: signature, activeIndex: activeIndex)
        logger.info("enter screen=\(screenUUID, privacy: .public) windows=\(ordered.count, privacy: .public) active=\(activeIndex, privacy: .public)")
        onStatus("窗口已排成画布")
    }

    /// Collapses whichever canvas is active (used by the pile shortcut).
    func collapseActive() {
        guard let screenUUID = preferredScreenUUID(),
              let signature = activeSignatureByScreen[screenUUID],
              let state = statesByScreen[screenUUID]?[signature],
              let stored = windowsBySignature[signature],
              let active = stored.first(where: { $0.id == state.activeWindowID }),
              let screen = NSScreen.screens.first(where: { ScreenGeometry(screen: $0)?.uuid == screenUUID }),
              let geometry = ScreenGeometry(screen: screen) else { return }
        removeActiveState(screenUUID: screenUUID, signature: signature)
        logger.info("collapse screen=\(screenUUID, privacy: .public) windows=\(stored.count, privacy: .public)")
        // Use the live frame so a preset applied while expanded determines the collapsed size.
        accessibility.currentFrame(of: active) { [weak self] liveFrame in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let base = WindowGeometry.centeredFrame(sizeOf: liveFrame ?? active.frame, in: geometry)
                let updates = stored.reversed().map {
                    WindowFrameUpdate(window: $0, frame: base)
                }
                self.accessibility.setFrames(
                    updates,
                    animated: self.preferences.preferences.animationsEnabled
                ) { [weak self] result in
                    Task { @MainActor [weak self] in
                        guard let self, result != .cancelled else { return }
                        self.onStatus(result == .completed ? "窗口已居中收起" : "部分窗口未能调整")
                        self.accessibility.raise(active) { _ in }
                    }
                }
            }
        }
    }

    /// Updates the cached size of a canvas window after an external resize (e.g. a preset).
    func updateWindowFrame(_ frame: WindowFrame, for windowID: String) {
        for (signature, windows) in windowsBySignature where windows.contains(where: { $0.id == windowID }) {
            windowsBySignature[signature] = windows.map { window in
                window.id == windowID ? window.withFrame(frame) : window
            }
        }
    }

    func step(reverse: Bool) {
        guard let screenUUID = preferredScreenUUID(),
              let signature = activeSignatureByScreen[screenUUID],
              let state = statesByScreen[screenUUID]?[signature],
              let stored = windowsBySignature[signature] else { return }
        let ordered = state.orderedWindowIDs
        guard ordered.count > 1 else { return }
        let currentIndex = ordered.firstIndex(of: state.activeWindowID) ?? 0
        let nextIndex = min(max(currentIndex + (reverse ? -1 : 1), 0), ordered.count - 1)
        guard nextIndex != currentIndex else { return }
        let nextActive = stored.first(where: { $0.id == ordered[nextIndex] })
        statesByScreen[screenUUID]?[signature]?.activeWindowID = ordered[nextIndex]
        if let nextActive {
            accessibility.focus(nextActive) { _ in }
        }
        applyLayout(screenUUID: screenUUID, signature: signature, activeIndex: nextIndex)
        logger.info("step screen=\(screenUUID, privacy: .public) from=\(currentIndex, privacy: .public) to=\(nextIndex, privacy: .public)")
        onStatus("画布 \(nextIndex + 1)/\(ordered.count)")
    }

    /// Context for the Option+Tab switcher while a canvas is expanded.
    func switcherSnapshot() -> SwitcherSnapshot? {
        guard let screenUUID = preferredScreenUUID(),
              let signature = activeSignatureByScreen[screenUUID],
              let state = statesByScreen[screenUUID]?[signature],
              let stored = windowsBySignature[signature],
              let screen = NSScreen.screens.first(where: { ScreenGeometry(screen: $0)?.uuid == screenUUID }) else {
            return nil
        }
        let byID = Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0) })
        let ordered = state.orderedWindowIDs.compactMap { byID[$0] }
        guard let active = ordered.first(where: { $0.id == state.activeWindowID }) ?? ordered.first else { return nil }
        let rotated = [active] + ordered.filter { $0.id != active.id }
        return SwitcherSnapshot(screen: screen, orderedWindows: rotated, activeWindow: active)
    }

    /// Recenters if the focused window belongs to an expanded canvas.
    func recenterIfInCanvas(_ window: WindowIdentity) -> Bool {
        for (screenUUID, signature) in activeSignatureByScreen {
            guard let state = statesByScreen[screenUUID]?[signature],
                  let stored = windowsBySignature[signature],
                  stored.contains(where: { $0.id == window.id }),
                  let index = state.orderedWindowIDs.firstIndex(of: window.id) else { continue }
            if state.activeWindowID != window.id {
                statesByScreen[screenUUID]?[signature]?.activeWindowID = window.id
                applyLayout(screenUUID: screenUUID, signature: signature, activeIndex: index)
                onStatus("画布 \(index + 1)/\(state.orderedWindowIDs.count)")
            }
            return true
        }
        return false
    }

    private func handleFocusedWindowChange(processID: pid_t) {
        logger.info("focusObserver pid=\(processID, privacy: .public) activeScreens=\(self.activeSignatureByScreen.count, privacy: .public)")
        for (screenUUID, signature) in activeSignatureByScreen {
            guard let stored = windowsBySignature[signature] else { continue }
            let candidates = stored.filter { $0.processID == processID }
            guard !candidates.isEmpty else { continue }
            accessibility.focusedWindow(processID: processID, among: candidates) { [weak self] matched in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard self.activeSignatureByScreen[screenUUID] == signature else { return }
                    guard let matched,
                          let state = self.statesByScreen[screenUUID]?[signature],
                          state.activeWindowID != matched.id,
                          let index = state.orderedWindowIDs.firstIndex(of: matched.id) else {
                        self.logger.info("focusObserver no change pid=\(processID, privacy: .public)")
                        return
                    }
                    self.statesByScreen[screenUUID]?[signature]?.activeWindowID = matched.id
                    self.applyLayout(screenUUID: screenUUID, signature: signature, activeIndex: index)
                    self.logger.info("focusObserver matched pid=\(processID, privacy: .public) active=\(index, privacy: .public) count=\(state.orderedWindowIDs.count, privacy: .public)")
                    self.onStatus("画布 \(index + 1)/\(state.orderedWindowIDs.count)")
                }
            }
        }
    }

    /// Handles app activation (Dock, Cmd+Tab, clicking another app, URL opens).
    /// Unlike focused-window changes, app activation may keep the same app-focused window.
    func handleAppActivation(processID: pid_t) {
        guard processID != ProcessInfo.processInfo.processIdentifier else { return }
        for (screenUUID, signature) in activeSignatureByScreen {
            guard let stored = windowsBySignature[signature] else { continue }
            let candidates = stored.filter { $0.processID == processID }
            guard !candidates.isEmpty else { continue }
            logger.info("appActivated pid=\(processID, privacy: .public) candidates=\(candidates.count, privacy: .public)")
            accessibility.focusedWindow(processID: processID, among: candidates) { [weak self] matched in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard self.activeSignatureByScreen[screenUUID] == signature else { return }
                    guard let matched,
                          let state = self.statesByScreen[screenUUID]?[signature],
                          state.activeWindowID != matched.id,
                          let index = state.orderedWindowIDs.firstIndex(of: matched.id) else {
                        self.logger.info("appActivated no change pid=\(processID, privacy: .public)")
                        return
                    }
                    self.statesByScreen[screenUUID]?[signature]?.activeWindowID = matched.id
                    self.applyLayout(screenUUID: screenUUID, signature: signature, activeIndex: index)
                    self.logger.info("appActivated matched pid=\(processID, privacy: .public) active=\(index, privacy: .public) count=\(state.orderedWindowIDs.count, privacy: .public)")
                    self.onStatus("画布 \(index + 1)/\(state.orderedWindowIDs.count)")
                }
            }
        }
    }

    private func removeActiveState(screenUUID: String, signature: String) {
        activeSignatureByScreen.removeValue(forKey: screenUUID)
        statesByScreen[screenUUID]?.removeValue(forKey: signature)
        if statesByScreen[screenUUID]?.isEmpty == true {
            statesByScreen.removeValue(forKey: screenUUID)
        }
        windowsBySignature.removeValue(forKey: signature)
        let stillActive = hasActiveState
        refreshFocusObservers()
        if !stillActive { onActiveChanged(false) }
    }

    private func refreshFocusObservers() {
        let windows = activeSignatureByScreen.values.flatMap { windowsBySignature[$0] ?? [] }
        let pids = Set(windows.map(\.processID))
        if pids.isEmpty {
            focusObserver.stopAll()
        } else {
            focusObserver.update(processIDs: pids)
        }
    }

    private func preferredScreenUUID() -> String? {
        if activeSignatureByScreen.count == 1 { return activeSignatureByScreen.keys.first }
        let location = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(location) }),
           let geometry = ScreenGeometry(screen: screen),
           activeSignatureByScreen[geometry.uuid] != nil {
            return geometry.uuid
        }
        return activeSignatureByScreen.keys.first
    }

    private func bestMatchingSignature(for screenUUID: String, visibleIDs: Set<String>) -> String? {
        guard let states = statesByScreen[screenUUID] else { return nil }
        var best: (signature: String, overlap: Int)?
        for (signature, state) in states {
            let overlap = Set(state.orderedWindowIDs).intersection(visibleIDs).count
            // A single shared window (e.g. a window pinned to all desktops) is not
            // enough evidence to treat this desktop as the stored canvas.
            let required = min(2, state.orderedWindowIDs.count)
            guard overlap >= required else { continue }
            if overlap > (best?.overlap ?? 0) {
                best = (signature, overlap)
            }
        }
        return best?.signature
    }

    private func applyLayout(screenUUID: String, signature: String, activeIndex: Int, animated: Bool? = nil) {
        guard let state = statesByScreen[screenUUID]?[signature],
              let stored = windowsBySignature[signature],
              let screen = NSScreen.screens.first(where: { ScreenGeometry(screen: $0)?.uuid == screenUUID }),
              let geometry = ScreenGeometry(screen: screen) else { return }
        let byID = Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0) })
        let ordered = state.orderedWindowIDs.compactMap { byID[$0] }
        guard ordered.indices.contains(activeIndex) else { return }
        let visible = geometry.usableFrame
        let widths = ordered.map(\.frame.width)
        let slots = WindowGeometry.canvasSlots(
            widths: widths,
            spacing: preferences.preferences.stacked.gap
        )
        let targetOffset = visible.x + visible.width / 2
            - slots[activeIndex]
            - widths[activeIndex] / 2
        let frames = ordered.enumerated().map { index, window in
            WindowFrame(
                x: targetOffset + slots[index],
                y: visible.y + (visible.height - window.frame.height) / 2,
                width: window.frame.width,
                height: window.frame.height
            )
        }
        if animated ?? preferences.preferences.animationsEnabled {
            accessibility.animateCanvas(windows: ordered, frames: frames)
        } else {
            accessibility.moveCanvas(windows: ordered, frames: frames)
        }
        windowsBySignature[signature] = zip(ordered, frames).map { window, frame in
            window.withFrame(frame)
        }
    }

    private static func signature(for ids: [String]) -> String {
        ids.sorted().joined(separator: "|")
    }
}
