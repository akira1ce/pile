import AppKit
import QuartzCore
import SwiftUI

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let hotKeys = HotKeyManager()
    private let preferences = PreferencesStore()
    private let updates = UpdateController()
    private let actionHUD = ActionHUDController()
    private lazy var canvas = CanvasManager(
        preferences: preferences,
        onStatus: { [weak self] message in
            self?.reportStatus(message)
        },
        onActiveChanged: { [weak self] active in
            self?.updateCanvasHotKeys(active: active)
        }
    )
    private lazy var focusSwitcher: FocusSwitcherController = {
        let controller = FocusSwitcherController { [weak self] message in
            self?.reportStatus(message)
        }
        controller.onChoose = { [weak self] window, needsFocus in
            guard let self else { return }
            if needsFocus {
                window.focus()
            }
            self.canvas.handleActivation(of: window)
        }
        return controller
    }()
    private var focusMonitor: OptionTabMonitor?
    private var statusItem: NSStatusItem?
    private var permissionWindow: NSWindow?
    private var preferencesWindow: NSWindow?
    private var isSettingsClosePromptPresented = false
    private var captureTargetProcessID: pid_t?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var isReady = false
    private var suppressWindowPresentation = false
    private var statusMessage = "正在检查辅助功能权限"
    private var pendingHUDKeys: [String]?

    func applicationDidFinishLaunching(_ notification: Notification) {
        updates.start()
        WindowSystem.start()
        preferences.onChange = { [weak self] oldValue, newValue in
            guard let self else { return }
            let hotKeyConfigurationChanged = oldValue.modifier != newValue.modifier
                || oldValue.presets.count != newValue.presets.count
            if self.isReady && hotKeyConfigurationChanged {
                self.registerConfiguredHotKeys()
            }
            self.rebuildMenu()
        }
        configureMainMenu()
        configureStatusItem()
        observeSystemChanges()
        // A login-item launch should stay in the menu bar instead of throwing the
        // permission guide or settings window in the user's face.
        suppressWindowPresentation = Self.launchedAsLoginItem
        refreshPermissionState(showGuideIfNeeded: !suppressWindowPresentation)
        suppressWindowPresentation = false
    }

    private static var launchedAsLoginItem: Bool {
        NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem))?
            .booleanValue == true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows else { return true }
        if WindowSystem.isTrusted() {
            openPreferencesWindow()
        } else {
            showPermissionGuide()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeys.unregisterAll()
        focusMonitor?.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === preferencesWindow {
            preferencesWindow = nil
            captureTargetProcessID = nil
        }
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let appIcon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
                .flatMap(NSImage.init(contentsOf:))
            let image = appIcon ?? NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: "pile")
            image?.size = NSSize(width: 16, height: 16)
            image?.isTemplate = false
            button.image = image
            button.imageScaling = .scaleProportionallyDown
            button.imagePosition = .imageOnly
            button.toolTip = "pile"
        }
        statusItem = item
        rebuildMenu()
    }

    private func configureMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let about = NSMenuItem(
            title: "关于 pile",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        about.target = NSApplication.shared
        appMenu.addItem(about)
        appMenu.addItem(updates.makeMenuItem())
        appMenu.addItem(.separator())

        let settings = NSMenuItem(title: "设置…", action: #selector(openPreferences), keyEquivalent: ",")
        settings.keyEquivalentModifierMask = [.command]
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 pile", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let windowMenuItem = NSMenuItem(title: "窗口", action: nil, keyEquivalent: "")
        let windowMenu = NSMenu()
        let close = NSMenuItem(
            title: "关闭窗口",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        close.keyEquivalentModifierMask = [.command]
        windowMenu.addItem(close)
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApplication.shared.mainMenu = mainMenu
        NSApplication.shared.windowsMenu = windowMenu
    }

    private func rebuildMenu() {
        guard let statusItem else { return }
        let buildStart = PerfLog.isEnabled ? ProcessInfo.processInfo.systemUptime : 0
        defer {
            if PerfLog.isEnabled {
                PerfLog.shared.recordMenuRebuild(duration: ProcessInfo.processInfo.systemUptime - buildStart)
            }
        }
        let menu = NSMenu()
        if statusMessage != shortcutsEnabledMessage {
            let status = NSMenuItem(title: statusMessage, action: nil, keyEquivalent: "")
            status.isEnabled = false
            menu.addItem(status)
            menu.addItem(.separator())
        }

        if WindowSystem.isTrusted() {
            for preset in preferences.layoutPresets {
                let item = NSMenuItem(
                    title: presetMenuTitle(for: preset.number),
                    action: #selector(selectPreset(_:)),
                    keyEquivalent: String(preset.number)
                )
                item.keyEquivalentModifierMask = menuModifierFlags(for: preferences.preferences.modifier)
                item.target = self
                item.tag = preset.number
                menu.addItem(item)
            }

            menu.addItem(.separator())
            let pile = NSMenuItem(
                title: "画布 / 收起",
                action: #selector(togglePile),
                keyEquivalent: "·"
            )
            pile.keyEquivalentModifierMask = menuModifierFlags(for: preferences.preferences.modifier)
            pile.target = self
            menu.addItem(pile)

            let cycle = NSMenuItem(
                title: "切换窗口",
                action: #selector(selectCycleFocus),
                keyEquivalent: "\t"
            )
            cycle.keyEquivalentModifierMask = menuModifierFlags(for: preferences.preferences.modifier)
            cycle.target = self
            menu.addItem(cycle)
        } else {
            let item = NSMenuItem(title: "打开权限引导…", action: #selector(openPermissionGuide), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let settings = NSMenuItem(title: "设置…", action: #selector(openPreferences), keyEquivalent: ",")
        settings.keyEquivalentModifierMask = [.command]
        settings.target = self
        menu.addItem(settings)

        menu.addItem(updates.makeMenuItem())

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
    }

    private func presetMenuTitle(for number: Int) -> String {
        let numerals = ["一", "二", "三", "四", "五"]
        guard numerals.indices.contains(number - 1) else { return "居中 \(number)" }
        return "居中\(numerals[number - 1])"
    }

    private func menuModifierFlags(for modifier: HotKeyModifier) -> NSEvent.ModifierFlags {
        switch modifier {
        case .option: .option
        case .control: .control
        case .shift: .shift
        }
    }

    private func observeSystemChanges() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissionState(showGuideIfNeeded: false)
            }
        })
        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.canvas.clear()
            }
        })
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.canvas.refreshSpaceState()
            }
        })
    }

    private func refreshPermissionState(showGuideIfNeeded: Bool) {
        if WindowSystem.isTrusted() {
            enterReadyState()
        } else {
            leaveReadyState()
            statusMessage = "需要辅助功能权限"
            rebuildMenu()
            if showGuideIfNeeded || permissionWindow != nil {
                showPermissionGuide()
            }
        }
    }

    private func enterReadyState() {
        if isReady {
            statusMessage = shortcutsEnabledMessage
            rebuildMenu()
            closePermissionGuide()
            return
        }
        registerConfiguredHotKeys()
        closePermissionGuide()
        guard !suppressWindowPresentation else { return }
        if preferencesWindow == nil {
            openPreferencesWindow()
        }
    }

    @discardableResult
    private func registerConfiguredHotKeys() -> Bool {
        let current = preferences.preferences
        let succeeded = hotKeys.registerAll(
            count: current.presets.count,
            modifier: current.modifier,
            handlers: HotKeyHandlers(
                preset: { [weak self] presetNumber in
                    self?.center(presetNumber: presetNumber)
                },
                pile: { [weak self] in
                    self?.pile()
                }
            )
        )
        if succeeded && canvas.hasActiveState {
            updateCanvasHotKeys(active: true)
        }
        isReady = succeeded
        let monitorInstalled = succeeded && installFocusSwitcherMonitor()
        if succeeded {
            statusMessage = monitorInstalled ? shortcutsEnabledMessage : "快捷键已启用，窗口切换监听失败"
        } else {
            statusMessage = "快捷键注册失败"
        }
        rebuildMenu()
        return succeeded
    }

    private var shortcutsEnabledMessage: String {
        let modifier = preferences.preferences.modifier.symbol
        return "快捷键已启用（\(modifier)）"
    }

    private func updateCanvasHotKeys(active: Bool) {
        if active {
            _ = hotKeys.registerCanvasNavigation(
                modifier: preferences.preferences.modifier,
                previous: { [weak self] in self?.canvasStep(reverse: true) },
                next: { [weak self] in self?.canvasStep(reverse: false) },
                movePrevious: { [weak self] in self?.canvasMove(reverse: true) },
                moveNext: { [weak self] in self?.canvasMove(reverse: false) },
                tabPrevious: { [weak self] in self?.canvasTabStep(reverse: true) },
                tabNext: { [weak self] in self?.canvasTabStep(reverse: false) },
                toggleTabs: { [weak self] in self?.canvasToggleTabs() },
                cycleWidth: { [weak self] in self?.canvasCycleWidth() },
                toggleFullWidth: { [weak self] in self?.canvasToggleFullWidth() }
            )
        } else {
            hotKeys.unregisterCanvasNavigation()
        }
    }

    private func leaveReadyState() {
        guard isReady else { return }
        hotKeys.unregisterLayoutHotKeys()
        focusSwitcher.cancel()
        focusMonitor?.stop()
        focusMonitor = nil
        canvas.clear()
        actionHUD.hide()
        isReady = false
    }

    @discardableResult
    private func installFocusSwitcherMonitor() -> Bool {
        let monitor = focusMonitor ?? OptionTabMonitor()
        focusMonitor = monitor
        return monitor.start(
            modifier: preferences.preferences.modifier,
            isSwitching: { [weak self] in self?.focusSwitcher.isActive ?? false },
            containsPoint: { [weak self] point in self?.focusSwitcher.contains(point) ?? false },
            onStep: { [weak self] reverse in self?.focusSwitchStep(reverse: reverse) },
            onCommit: { [weak self] in self?.focusSwitcher.commit() },
            onCancel: { [weak self] in self?.focusSwitcher.cancel() }
        )
    }

    private func showPermissionGuide() {
        if let permissionWindow {
            NSApplication.shared.activate(ignoringOtherApps: true)
            permissionWindow.makeKeyAndOrderFront(nil)
            return
        }

        let view = PermissionOnboardingView(
            onRequestAccess: { [weak self] in self?.requestAccessibilityAccess() },
            onOpenSettings: { [weak self] in self?.openSystemSettings() },
            onCheckAgain: { [weak self] in self?.refreshPermissionState(showGuideIfNeeded: true) },
            onQuit: { NSApplication.shared.terminate(nil) }
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 530),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.title = "pile 权限设置"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.center()
        permissionWindow = window
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func closePermissionGuide() {
        permissionWindow?.orderOut(nil)
        permissionWindow = nil
    }

    private func openPreferencesWindow() {
        if let preferencesWindow {
            NSApplication.shared.activate(ignoringOtherApps: true)
            preferencesWindow.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 760),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "pile 设置"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: SettingsView(
            store: preferences,
            updates: updates,
            onPreferredContentSizeChange: { [weak self] size in
                self?.resizePreferencesWindow(to: size)
            },
            onCaptureWindowSize: { [weak self] apply in
                self?.captureWindowSize(apply)
            }
        ))
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            captureTargetProcessID = frontmost.processIdentifier
        }
        window.center()
        preferencesWindow = window
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func captureWindowSize(_ apply: @escaping @MainActor (Double, Double) -> Void) {
        guard WindowSystem.isTrusted() else { return }
        guard let focused = focusedWindow(preferredProcessID: captureTargetProcessID),
              focused.isStandard,
              !focused.isFullScreen,
              !focused.isMinimized,
              let screen = Self.screen(for: focused),
              let geometry = ScreenGeometry(screen: screen),
              geometry.usableFrame.width > 0,
              geometry.usableFrame.height > 0 else { return }
        let width = focused.frame.width / geometry.usableFrame.width * 100
        let height = focused.frame.height / geometry.usableFrame.height * 100
        apply(
            min(100, max(1, (width / 5).rounded() * 5)),
            min(100, max(1, (height / 5).rounded() * 5))
        )
    }

    private func resizePreferencesWindow(to size: CGSize) {
        guard let window = preferencesWindow else { return }
        let centerX = window.frame.midX
        let top = window.frame.maxY
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        if let visibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            frame.size.width = min(frame.width, visibleFrame.width)
            frame.size.height = min(frame.height, visibleFrame.height)
            frame.origin.x = min(max(centerX - frame.width / 2, visibleFrame.minX), visibleFrame.maxX - frame.width)
            frame.origin.y = min(max(top - frame.height, visibleFrame.minY), visibleFrame.maxY - frame.height)
        } else {
            frame.origin = NSPoint(x: centerX - frame.width / 2, y: top - frame.height)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        }
    }

    @objc private func requestAccessibilityAccess() {
        if WindowSystem.isTrusted(prompt: true) {
            enterReadyState()
        } else {
            statusMessage = "请在系统设置中允许窗口管理"
            rebuildMenu()
        }
    }

    private func openSystemSettings() {
        let pane = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
            ? "com.apple.preference.security?Privacy_Accessibility"
            : "com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        if let url = URL(string: "x-apple.systempreferences:\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func selectPreset(_ sender: NSMenuItem) {
        center(presetNumber: sender.tag)
    }

    @objc private func togglePile() {
        pile()
    }

    @objc private func selectCycleFocus() {
        focusSwitchStep(reverse: false)
    }

    @objc private func openPermissionGuide() {
        showPermissionGuide()
    }

    @objc private func openPreferences() {
        openPreferencesWindow()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    private func center(presetNumber: Int) {
        guard let preset = preferences.layoutPreset(number: presetNumber) else { return }
        pendingHUDKeys = shortcutKeys([], String(presetNumber))
        defer { pendingHUDKeys = nil }
        withAdjustableWindow { focused, screen, geometry in
            let detached = canvas.detachWindow(focused.id)
            let frame = WindowGeometry.targetFrame(for: preset, in: geometry)
            let duration = preferences.preferences.animationsEnabled ? WindowAnimator.shared.defaultDuration : 0
            let succeeded = focused.moveAndResize(frame, duration: duration)
            reportStatus(
                succeeded ? (detached ? "窗口已居中并移出画布" : "窗口已居中") : "窗口未能调整",
                on: screen
            )
        }
    }

    private func pile() {
        guard !promptToCloseSettingsWindow() else { return }
        guard WindowSystem.isTrusted() else {
            leaveReadyState()
            statusMessage = "需要辅助功能权限"
            rebuildMenu()
            showPermissionGuide()
            return
        }
        pendingHUDKeys = shortcutKeys([], "·")
        defer { pendingHUDKeys = nil }
        if canvas.hasActiveState {
            canvas.collapseActive()
            return
        }
        withAdjustableWindow { focused, _, geometry in
            let windows = canvas.initialWindows()
            canvas.enter(focused: focused, windows: windows, geometry: geometry)
        }
    }

    private func canvasStep(reverse: Bool) {
        guard !promptToCloseSettingsWindow() else { return }
        pendingHUDKeys = shortcutKeys(["⌘"], reverse ? "←" : "→")
        defer { pendingHUDKeys = nil }
        canvas.step(reverse: reverse)
    }

    private func canvasMove(reverse: Bool) {
        guard !promptToCloseSettingsWindow() else { return }
        pendingHUDKeys = shortcutKeys(["⇧"], reverse ? "←" : "→")
        defer { pendingHUDKeys = nil }
        canvas.moveActive(reverse: reverse)
    }

    private func canvasTabStep(reverse: Bool) {
        guard !promptToCloseSettingsWindow() else { return }
        pendingHUDKeys = shortcutKeys([], reverse ? "↑" : "↓")
        defer { pendingHUDKeys = nil }
        canvas.stepTab(reverse: reverse)
    }

    private func canvasToggleTabs() {
        guard !promptToCloseSettingsWindow() else { return }
        pendingHUDKeys = shortcutKeys([], "T")
        defer { pendingHUDKeys = nil }
        canvas.toggleTabs()
    }

    private func canvasCycleWidth() {
        guard !promptToCloseSettingsWindow() else { return }
        pendingHUDKeys = shortcutKeys([], ".")
        defer { pendingHUDKeys = nil }
        canvas.cycleWidth()
    }

    private func canvasToggleFullWidth() {
        guard !promptToCloseSettingsWindow() else { return }
        pendingHUDKeys = shortcutKeys(["⇧"], "F")
        defer { pendingHUDKeys = nil }
        canvas.toggleFullWidth()
    }

    /// Opens the switcher on the first step and only moves its highlight after
    /// that; committing belongs to the switcher so repeated presses don't raise
    /// intermediate windows. Unlike the layout actions it doesn't need a focused
    /// window, so it works from an empty desktop.
    private func focusSwitchStep(reverse: Bool) {
        if focusSwitcher.isActive {
            focusSwitcher.advance(reverse: reverse)
            return
        }
        pendingHUDKeys = shortcutKeys([], "Tab")
        defer { pendingHUDKeys = nil }
        if let snapshot = canvas.switcherSnapshot() {
            let focused = focusedWindow()
            let anchor = focused.flatMap { Self.isSwitcherAnchor($0) ? $0 : nil } ?? snapshot.activeWindow
            let screen = Self.screen(for: anchor) ?? snapshot.screen
            focusSwitcher.begin(
                anchor: anchor,
                screen: screen,
                animationsEnabled: preferences.preferences.animationsEnabled,
                initialStep: reverse ? -1 : 1,
                preferredOrder: snapshot.orderedWindowIDs
            )
            return
        }
        guard WindowSystem.isTrusted() else {
            leaveReadyState()
            statusMessage = "需要辅助功能权限"
            rebuildMenu()
            showPermissionGuide()
            return
        }
        let focused = focusedWindow()
        let anchor = focused.flatMap { Self.isSwitcherAnchor($0) ? $0 : nil }
        guard let screen = anchor.flatMap(Self.screen(for:))
            ?? Self.screenUnderMouse()
            ?? NSScreen.main else { return }
        focusSwitcher.begin(
            anchor: anchor,
            screen: screen,
            animationsEnabled: preferences.preferences.animationsEnabled,
            initialStep: anchor == nil ? 0 : (reverse ? -1 : 1)
        )
    }

    private static func isSwitcherAnchor(_ window: Window) -> Bool {
        window.isStandard && !window.isFullScreen && !window.isMinimized
    }

    private static func screen(for window: Window) -> NSScreen? {
        if let uuid = window.screenUUID,
           let screen = NSScreen.screens.first(where: { WindowScreens.uuid(of: $0) == uuid }) {
            return screen
        }
        return WindowScreens.screen(containing: window.frame.cgRect)
    }

    private static func screenUnderMouse() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(location) }
    }

    /// Updates the menu status and shows the shortcut tip, pairing the message with
    /// the keys of the action currently being handled (if any).
    private func reportStatus(_ message: String, on screen: NSScreen? = nil) {
        statusMessage = message
        rebuildMenu()
        let keys = pendingHUDKeys ?? []
        pendingHUDKeys = nil
        actionHUD.show(
            keys: keys,
            message: message,
            on: screen ?? hudScreen(),
            animationsEnabled: preferences.preferences.animationsEnabled
        )
    }

    private func hudScreen() -> NSScreen? {
        if let focused = focusedWindow(), let screen = Self.screen(for: focused) {
            return screen
        }
        return Self.screenUnderMouse() ?? NSScreen.main
    }

    private func shortcutKeys(_ extra: [String] = [], _ key: String) -> [String] {
        let modifier = preferences.preferences.modifier.symbol
        return [modifier] + extra.filter { $0 != modifier } + [key]
    }

    /// Runs `body` with the focused window and its screen once permission and
    /// window checks pass, reporting through the status item when they don't.
    private func withAdjustableWindow(
        _ body: @MainActor (Window, NSScreen, ScreenGeometry) -> Void
    ) {
        guard !promptToCloseSettingsWindow() else { return }

        guard WindowSystem.isTrusted() else {
            leaveReadyState()
            statusMessage = "需要辅助功能权限"
            rebuildMenu()
            showPermissionGuide()
            return
        }

        guard let focused = focusedWindow(),
              focused.isStandard,
              !focused.isFullScreen,
              !focused.isMinimized,
              let screen = Self.screen(for: focused),
              let geometry = ScreenGeometry(screen: screen) else {
            reportStatus("当前没有可调整的窗口")
            return
        }
        body(focused, screen, geometry)
    }

    private func focusedWindow(preferredProcessID: pid_t? = nil) -> Window? {
        WindowSystem.start()
        if let preferredProcessID,
           let app = NSRunningApplication(processIdentifier: preferredProcessID),
           let id = WindowStore.focusedWindowID(of: app) {
            return WindowStore.shared.window(forID: id)
        }
        return WindowStore.focusedWindow()
    }

    private func promptToCloseSettingsWindow() -> Bool {
        guard let window = preferencesWindow, window.isVisible else { return false }
        guard !isSettingsClosePromptPresented else { return true }

        let previousStatusMessage = statusMessage
        isSettingsClosePromptPresented = true
        statusMessage = "请先关闭 pile 设置窗口"
        rebuildMenu()

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "请先关闭 pile 设置窗口"
        alert.informativeText = "关闭设置窗口后，再使用居中或展开快捷键。"
        alert.addButton(withTitle: "关闭设置")
        alert.addButton(withTitle: "取消")
        NSApplication.shared.activate(ignoringOtherApps: true)
        alert.beginSheetModal(for: window) { [weak self, weak window] response in
            Task { @MainActor [weak self, weak window] in
                guard let self else { return }
                self.isSettingsClosePromptPresented = false
                if response == .alertFirstButtonReturn {
                    window?.performClose(nil)
                }
                self.statusMessage = previousStatusMessage
                self.rebuildMenu()
            }
        }
        return true
    }

}
