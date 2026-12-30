import AppKit
import SwiftUI

struct FocusSwitcherItem: Identifiable {
    let id: Int
    let title: String
    let appName: String
    let icon: NSImage
    let window: Window
}

@MainActor
final class FocusSwitcherModel: ObservableObject {
    @Published var items: [FocusSwitcherItem]
    @Published var selection: Int

    init(items: [FocusSwitcherItem], selection: Int) {
        self.items = items
        self.selection = selection
    }
}

/// Shows the current desktop's visible standard windows while the user holds the modifier.
/// Window membership comes from `WindowFilter`; `WindowStore` events update the list live.
@MainActor
final class FocusSwitcherController {
    private let filter = WindowFilter(visible: true, currentSpace: true)
    private let onStatus: (String) -> Void
    var onChoose: ((Window, Bool) -> Void)?

    private let model = FocusSwitcherModel(items: [], selection: 0)
    private var panel: FocusSwitcherPanel?
    private var isPresented = false
    private var refreshScheduled = false
    private var anchorWindowID: Int?
    private var presentationDisplayID: CGDirectDisplayID?
    private var pendingSteps = 0
    private var animationsEnabled = true
    private var preferredOrder: [Int]?
    private var subscription: WindowStore.Subscription?

    init(onStatus: @escaping (String) -> Void) {
        self.onStatus = onStatus
        subscription = WindowStore.shared.subscribe { [weak self] change in
            self?.windowsDidChange(change)
        }
        preparePanel()
    }

    var isActive: Bool { isPresented }

    /// Uses AppKit screen coordinates, matching CGEvent's unflipped location.
    func contains(_ screenPoint: CGPoint) -> Bool {
        guard isPresented, let panel else { return false }
        return panel.frame.contains(screenPoint)
    }

    func begin(
        anchor: Window?,
        screen: NSScreen,
        animationsEnabled: Bool,
        initialStep: Int = 0,
        overrideWindows: [Window]? = nil
    ) {
        guard !isActive else { return }
        self.animationsEnabled = animationsEnabled
        anchorWindowID = anchor?.id
        pendingSteps = initialStep
        preferredOrder = overrideWindows?.map(\.id)
        let windows = ordered(overrideWindows ?? availableWindows(), around: anchor?.id)
        present(windows: windows, displayID: Self.displayID(of: screen))
    }

    func advance(reverse: Bool) {
        guard isPresented, !model.items.isEmpty else { return }
        model.selection = Self.wrap(model.selection + (reverse ? -1 : 1), count: model.items.count)
    }

    func pick(_ index: Int) {
        guard isPresented, model.items.indices.contains(index) else { return }
        model.selection = index
        commit()
    }

    func close(_ index: Int) {
        guard isPresented, model.items.indices.contains(index) else { return }
        if !model.items[index].window.close() {
            onStatus("未能关闭窗口")
        }
    }

    func minimize(_ index: Int) {
        guard isPresented, model.items.indices.contains(index) else { return }
        if !model.items[index].window.minimize() {
            onStatus("未能最小化窗口")
        }
    }

    func commit() {
        guard isPresented, model.items.indices.contains(model.selection) else {
            cancel()
            return
        }
        let chosen = model.items[model.selection]
        let needsFocus = chosen.window.id != anchorWindowID
        dismiss()
        if let onChoose {
            onChoose(chosen.window, needsFocus)
        } else if needsFocus {
            chosen.window.focus()
        }
    }

    func cancel() {
        dismiss()
    }

    private func availableWindows() -> [Window] {
        WindowStore.shared.startIfNeeded()
        return filter.windows().filter { !$0.isFullScreen }
    }

    private func ordered(_ windows: [Window], around anchorID: Int?) -> [Window] {
        let byID = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0) })
        var result: [Window] = []
        var used = Set<Int>()
        if let preferredOrder {
            for id in preferredOrder {
                if let window = byID[id], used.insert(id).inserted { result.append(window) }
            }
        }
        if let anchorID, let anchor = byID[anchorID], used.insert(anchorID).inserted {
            result.append(anchor)
        }
        result.append(contentsOf: windows.filter { used.insert($0.id).inserted })
        return result
    }

    private func present(windows: [Window], displayID: CGDirectDisplayID?) {
        guard !windows.isEmpty else {
            onStatus("当前桌面没有可切换的窗口")
            return
        }
        guard let target = displayID.flatMap(Self.screen(for:)) ?? NSScreen.main else { return }
        let items = windows.map(Self.item(for:))
        let selection = Self.selectionIndex(
            windowIDs: items.map(\.id),
            anchorID: anchorWindowID,
            step: pendingSteps
        )
        pendingSteps = 0
        present(items: items, selection: selection, on: target)
    }

    private func preparePanel() {
        guard panel == nil else { return }
        let panel = FocusSwitcherPanel()
        panel.contentView = FirstMouseHostingView(rootView: FocusSwitcherView(
            model: model,
            onPick: { [weak self] index in self?.pick(index) },
            onClose: { [weak self] index in self?.close(index) },
            onMinimize: { [weak self] index in self?.minimize(index) }
        ))
        self.panel = panel
    }

    private func present(items: [FocusSwitcherItem], selection: Int, on screen: NSScreen) {
        preparePanel()
        guard let panel else { return }
        presentationDisplayID = Self.displayID(of: screen)
        model.items = items
        model.selection = selection
        layoutPanel(panel, itemCount: items.count, on: screen)
        panel.alphaValue = animationsEnabled ? 0 : 1
        panel.orderFrontRegardless()
        isPresented = true

        if animationsEnabled {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
    }

    private func windowsDidChange(_ change: WindowStore.Change) {
        guard isPresented, !refreshScheduled else { return }
        refreshScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(20))
            guard let self else { return }
            self.refreshScheduled = false
            self.refreshWindows()
        }
    }

    private func refreshWindows() {
        guard isPresented else { return }
        let selectedID = model.items.indices.contains(model.selection)
            ? model.items[model.selection].id
            : nil
        let windows = ordered(availableWindows(), around: anchorWindowID)
        guard !windows.isEmpty else {
            dismiss()
            return
        }
        model.items = windows.map(Self.item(for:))
        if let selectedID, let selected = model.items.firstIndex(where: { $0.id == selectedID }) {
            model.selection = selected
        } else {
            model.selection = min(model.selection, max(0, model.items.count - 1))
        }
        guard let panel, let displayID = presentationDisplayID,
              let screen = Self.screen(for: displayID) else { return }
        layoutPanel(panel, itemCount: model.items.count, on: screen)
    }

    /// Sizes and centers the panel for the current item count without recreating its content.
    private func layoutPanel(_ panel: NSPanel, itemCount: Int, on screen: NSScreen) {
        let itemWidth: CGFloat = 92
        let spacing: CGFloat = 10
        let horizontalPadding: CGFloat = 24
        let height: CGFloat = 108

        let idealWidth = CGFloat(itemCount) * itemWidth
            + CGFloat(max(itemCount - 1, 0)) * spacing
            + horizontalPadding
        let width = min(idealWidth, screen.visibleFrame.width * 0.82)

        panel.setContentSize(NSSize(width: width, height: height))
        panel.setFrameOrigin(NSPoint(
            x: screen.visibleFrame.midX - width / 2,
            y: screen.visibleFrame.midY - height / 2
        ))
    }

    private func dismiss() {
        pendingSteps = 0
        preferredOrder = nil
        presentationDisplayID = nil
        isPresented = false
        panel?.orderOut(nil)
    }

    private static func item(for window: Window) -> FocusSwitcherItem {
        let app = NSRunningApplication(processIdentifier: window.pid)
        let icon = app?.icon
            ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 64, height: 64))
        return FocusSwitcherItem(
            id: window.id,
            title: window.title,
            appName: app?.localizedName ?? "",
            icon: icon,
            window: window
        )
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private static func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { displayID(of: $0) == id }
    }

    private static func wrap(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let remainder = index % count
        return remainder >= 0 ? remainder : remainder + count
    }

    static func selectionIndex(windowIDs: [Int], anchorID: Int?, step: Int) -> Int {
        let anchorIndex = anchorID.flatMap { id in
            windowIDs.firstIndex(of: id)
        } ?? 0
        return wrap(anchorIndex + step, count: windowIDs.count)
    }
}

/// The panel never becomes key, so clicks have to be accepted on the first press.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Borderless non-activating panel: it shows above every app without stealing focus.
final class FocusSwitcherPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 108),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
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
