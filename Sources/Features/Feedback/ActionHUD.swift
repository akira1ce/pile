import AppKit
import SwiftUI

/// Borderless non-activating panel for the shortcut feedback tip; never steals focus.
final class ActionHUDPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 30),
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
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct ActionHUDView: View {
    let keys: [String]
    let message: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            if !keys.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(keys.enumerated()), id: \.offset) { index, key in
                        if index > 0 {
                            Text("+")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.primary.opacity(0.45))
                        }
                        Text(key)
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.primary.opacity(0.85))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                Color.primary.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                            )
                    }
                }
            }
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Color.primary.opacity(0.68))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(colorScheme == .dark ? Color.black.opacity(0.78) : Color.white.opacity(0.94))
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(
                            colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.10),
                            lineWidth: 1
                        )
                )
        )
    }
}

/// Small transient tip at the bottom of the action's screen; repeated actions replace its text.
@MainActor
final class ActionHUDController {
    private lazy var panel = ActionHUDPanel()
    private var hideTask: Task<Void, Never>?
    private var animationsEnabled = true

    func show(keys: [String], message: String, on screen: NSScreen?, animationsEnabled: Bool) {
        guard !message.isEmpty else { return }
        self.animationsEnabled = animationsEnabled
        hideTask?.cancel()
        hideTask = nil

        let hosting = NSHostingView(rootView: ActionHUDView(keys: keys, message: message))
        let fitted = hosting.fittingSize
        let size = NSSize(width: max(fitted.width, 44), height: max(fitted.height, 26))
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        panel.setContentSize(size)
        if let target = screen ?? NSScreen.main {
            let visible = target.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: (visible.midX - size.width / 2).rounded(),
                y: (visible.minY + 12).rounded()
            ))
        }

        if animationsEnabled {
            if !panel.isVisible {
                panel.alphaValue = 0
            }
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }

        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled, let self else { return }
            self.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        guard panel.isVisible else { return }
        guard animationsEnabled else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, let self else { return }
            self.panel.orderOut(nil)
            self.hideTask = nil
        }
    }
}
