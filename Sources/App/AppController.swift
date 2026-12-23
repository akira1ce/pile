import AppKit
import QuartzCore
import SwiftUI

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let accessibility = AccessibilityWindowService()
    private let hotKeys = HotKeyManager()
    private let layouts = LayoutCoordinator()
    private let preferences = PreferencesStore()
    private let updates = UpdateController()
    private lazy var canvas = CanvasManager(
        accessibility: accessibility,
        preferences: preferences,
        onStatus: { [weak self] message in
            guard let self else { return }
            self.statusMessage = message
            self.rebuildMenu()
        },
        onActiveChanged: { [weak self] active in
            self?.updateCanvasHotKeys(active: active)
        }
    )
    private lazy var focusSwitcher: FocusSwitcherController = {
        let controller = FocusSwitcherController(accessibility: accessibility) { [weak self] message in
            guard let self else { return }
            self.statusMessage = message
            self.rebuildMenu()
        }
        controller.onChoose = { [weak self] window, needsFocus in
            guard let self else { return }
            if needsFocus {
                self.accessibility.focus(window) { _ in }
            }
            _ = self.canvas.recenterIfInCanvas(window)
        }
        return controller
    }()
    private var focusMonitor: OptionTabMonitor?
    private var statusItem: NSStatusItem?
    private var permissionWindow: NSWindow?
    private var preferencesWindow: NSWindow?
    private var featureTourWindow: NSWindow?
    private static let featureTourSeenKey = "pile.onboarding.featureTourSeen"
    private var isSettingsClosePromptPresented = false
    private var captureTargetProcessID: pid_t?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var isReady = false
    private var suppressWindowPresentation = false
    private var statusMessage = "正在检查辅助功能权限"

    func applicationDidFinishLaunching(_ notification: Notification) {
        updates.start()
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
        if accessibility.isTrusted() {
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
        if window === featureTourWindow {
            featureTourWindow = nil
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
        let menu = NSMenu()
        if statusMessage != shortcutsEnabledMessage {
            let status = NSMenuItem(title: statusMessage, action: nil, keyEquivalent: "")
            status.isEnabled = false
            menu.addItem(status)
            menu.addItem(.separator())
        }

        if accessibility.isTrusted() {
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

        let tour = NSMenuItem(title: "功能介绍", action: #selector(openFeatureTour), keyEquivalent: "")
        tour.target = self
        menu.addItem(tour)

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
                self?.layouts.clearState()
                self?.canvas.clear()
            }
        })
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.layouts.clearState()
                self?.canvas.handleSpaceChange()
            }
        })
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            Task { @MainActor [weak self] in
                self?.canvas.handleAppActivation(processID: app.processIdentifier)
            }
        })
    }

    private func refreshPermissionState(showGuideIfNeeded: Bool) {
        if accessibility.isTrusted() {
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
        if !UserDefaults.standard.bool(forKey: Self.featureTourSeenKey) {
            UserDefaults.standard.set(true, forKey: Self.featureTourSeenKey)
            showFeatureTour(openSettingsWhenDone: true)
        } else if preferencesWindow == nil {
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
                previous: { [weak self] in self?.canvasStep(reverse: true) },
                next: { [weak self] in self?.canvasStep(reverse: false) }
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
        layouts.clearState()
        canvas.clear()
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
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 520),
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
        guard accessibility.isTrusted() else { return }
        accessibility.focusedWindow(preferredProcessID: captureTargetProcessID) { focused in
            Task { @MainActor in
                guard let focused,
                      focused.isStandard,
                      !focused.isFullScreen,
                      !focused.isMinimized,
                      let screen = NSScreen.screens.first(where: {
                          ScreenGeometry(screen: $0)?.uuid == focused.screenUUID
                      }),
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
        }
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

    private func showFeatureTour(openSettingsWhenDone: Bool) {
        if let featureTourWindow {
            NSApplication.shared.activate(ignoringOtherApps: true)
            featureTourWindow.makeKeyAndOrderFront(nil)
            return
        }
        let view = FeatureTourView(
            modifierSymbol: preferences.preferences.modifier.symbol,
            presetCount: preferences.preferences.presets.count,
            finishTitle: openSettingsWhenDone ? "前往设置" : "开始使用"
        ) { [weak self] in
            guard let self else { return }
            self.featureTourWindow?.close()
            if openSettingsWhenDone, self.preferencesWindow == nil {
                self.openPreferencesWindow()
            }
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 620),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "认识 pile"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: view)
        window.center()
        featureTourWindow = window
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func openFeatureTour() {
        showFeatureTour(openSettingsWhenDone: false)
    }

    @objc private func requestAccessibilityAccess() {
        if accessibility.isTrusted(prompt: true) {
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
        withAdjustableWindow { [weak self] focused, _, geometry in
            guard let self else { return }
            let frame = WindowGeometry.targetFrame(for: preset, in: geometry)
            self.canvas.updateWindowFrame(frame, for: focused.id)
            // Only the focused window is touched, so this skips the screen-wide
            // enumeration the pile action needs.
            self.apply(
                self.layouts.centerCommand(
                    focusedWindowID: focused.id,
                    preset: preset,
                    screen: geometry
                ),
                windows: [focused],
                focused: focused
            )
        }
    }

    private func pile() {
        guard !promptToCloseSettingsWindow() else { return }
        guard accessibility.isTrusted() else {
            leaveReadyState()
            statusMessage = "需要辅助功能权限"
            rebuildMenu()
            showPermissionGuide()
            return
        }
        if canvas.hasActiveState {
            canvas.collapseActive()
            return
        }
        withAdjustableWindow { [weak self] focused, screen, _ in
            guard let self else { return }
            let screenUUID = focused.screenUUID
            self.accessibility.windows(on: screen, focusedWindowID: focused.id) { [weak self] visibleWindows in
                Task { @MainActor [weak self] in
                    guard let self,
                          let current = NSScreen.screens.first(where: {
                              ScreenGeometry(screen: $0)?.uuid == screenUUID
                          }),
                          let geometry = ScreenGeometry(screen: current) else { return }
                    var windows = visibleWindows
                    if !windows.contains(where: { $0.id == focused.id }) {
                        windows.insert(focused, at: 0)
                    }
                    windows = windows.filter {
                        $0.isStandard && !$0.isFullScreen && !$0.isMinimized && $0.screenUUID == screenUUID
                    }
                    self.canvas.enter(focused: focused, windows: windows, geometry: geometry)
                }
            }
        }
    }

    private func canvasStep(reverse: Bool) {
        guard !promptToCloseSettingsWindow() else { return }
        canvas.step(reverse: reverse)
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
        if let snapshot = canvas.switcherSnapshot() {
            focusSwitcher.begin(
                anchor: snapshot.activeWindow,
                screen: snapshot.screen,
                animationsEnabled: preferences.preferences.animationsEnabled,
                initialStep: reverse ? -1 : 1,
                overrideWindows: snapshot.orderedWindows
            )
            return
        }
        guard accessibility.isTrusted() else {
            leaveReadyState()
            statusMessage = "需要辅助功能权限"
            rebuildMenu()
            showPermissionGuide()
            return
        }
        accessibility.focusedWindow { [weak self] focused in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Another press can land while the window list is still being built.
                if self.focusSwitcher.isActive {
                    self.focusSwitcher.advance(reverse: reverse)
                    return
                }
                let anchor = focused.flatMap {
                    Self.isSwitcherAnchor($0) ? $0 : nil
                }
                guard let screen = anchor.flatMap(Self.screen(for:))
                    ?? Self.screenUnderMouse()
                    ?? NSScreen.main else { return }
                self.focusSwitcher.begin(
                    anchor: anchor,
                    screen: screen,
                    animationsEnabled: self.preferences.preferences.animationsEnabled,
                    initialStep: anchor == nil ? 0 : (reverse ? -1 : 1)
                )
            }
        }
    }

    private static func isSwitcherAnchor(_ window: WindowIdentity) -> Bool {
        window.isStandard && !window.isFullScreen && !window.isMinimized
    }

    private static func screen(for window: WindowIdentity) -> NSScreen? {
        NSScreen.screens.first {
            ScreenGeometry(screen: $0)?.uuid == window.screenUUID
        }
    }

    private static func screenUnderMouse() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(location) }
    }

    /// Runs `body` with the focused window and its screen once permission and
    /// window checks pass, reporting through the status item when they don't.
    private func withAdjustableWindow(
        _ body: @escaping @MainActor (WindowIdentity, NSScreen, ScreenGeometry) -> Void
    ) {
        guard !promptToCloseSettingsWindow() else { return }

        guard accessibility.isTrusted() else {
            leaveReadyState()
            statusMessage = "需要辅助功能权限"
            rebuildMenu()
            showPermissionGuide()
            return
        }

        accessibility.focusedWindow { [weak self] focused in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let focused,
                      focused.isStandard,
                      !focused.isFullScreen,
                      !focused.isMinimized,
                      let screen = NSScreen.screens.first(where: {
                        ScreenGeometry(screen: $0)?.uuid == focused.screenUUID
                      }),
                      let geometry = ScreenGeometry(screen: screen) else {
                    self.statusMessage = "当前没有可调整的窗口"
                    self.rebuildMenu()
                    return
                }
                body(focused, screen, geometry)
            }
        }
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

    private func apply(_ command: LayoutCommand, windows: [WindowIdentity], focused: WindowIdentity) {
        let windowsByID = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0) })
        switch command {
        case let .center(focusedWindowID, frame):
            guard let window = windowsByID[focusedWindowID] else { return }
            accessibility.setFrames(
                [WindowFrameUpdate(window: window, frame: frame)],
                animated: preferences.preferences.animationsEnabled
            ) { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch result {
                    case .completed:
                        self.statusMessage = "窗口已居中"
                    case .failed:
                        self.statusMessage = "窗口未能调整"
                    case .cancelled:
                        return
                    }
                    self.rebuildMenu()
                }
            }
        case let .arrange(targets, resultingState):
            let updates = targets.reversed().compactMap { target -> WindowFrameUpdate? in
                guard let window = windowsByID[target.windowID] else { return nil }
                return WindowFrameUpdate(window: window, frame: target.frame)
            }
            guard updates.count == targets.count else { return }
            accessibility.setFrames(
                updates,
                animated: preferences.preferences.animationsEnabled
            ) { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch result {
                    case .completed:
                        self.layouts.recordApplied(resultingState)
                        let focusedWindow = windowsByID[focused.id] ?? focused
                        self.accessibility.raise(focusedWindow) { _ in }
                        self.statusMessage = resultingState.mode.completedMessage
                    case .failed:
                        self.statusMessage = "部分窗口未能调整"
                    case .cancelled:
                        return
                    }
                    self.rebuildMenu()
                }
            }
        }
    }
}
