import AppKit
import SwiftUI

struct CanvasTabBarItem: Identifiable, Equatable {
    let id: Int
    let title: String
    let isActive: Bool
}

/// Borderless non-activating panel above a tab column; never steals focus.
final class CanvasTabBarPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 32),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        level = .normal
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        animationBehavior = .none
        isFloatingPanel = true
        collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct CanvasTabBarView: View {
    let items: [CanvasTabBarItem]
    let onSelect: (Int) -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var barBackground: Color { isDark ? Color.black.opacity(0.78) : Color.white.opacity(0.94) }
    private var barStroke: Color { isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.10) }
    private var idleFill: Color { isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.06) }
    private var idleText: Color { isDark ? Color.white.opacity(0.92) : Color.black.opacity(0.85) }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items) { item in
                Button {
                    onSelect(item.id)
                } label: {
                    Text(item.title)
                        .font(.system(size: 12, weight: item.isActive ? .semibold : .medium))
                        .lineLimit(1)
                        .foregroundStyle(item.isActive ? Color.white : idleText)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(item.isActive ? Color.accentColor : idleFill)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(barBackground)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(barStroke, lineWidth: 1))
        )
    }
}

@MainActor
final class CanvasTabBarController {
    struct Entry {
        let key: Int
        let items: [CanvasTabBarItem]
        let frame: WindowFrame
    }

    private struct PanelAnimation {
        var x: WindowSpring
        var y: WindowSpring
        var width: WindowSpring
        var height: WindowSpring
        var target: CGRect
        var frequency: Double

        var isSettled: Bool {
            x.isSettled && y.isSettled && width.isSettled && height.isSettled
        }
    }

    var onSelect: ((Int) -> Void)?
    private var panels: [Int: CanvasTabBarPanel] = [:]
    private var itemsByKey: [Int: [CanvasTabBarItem]] = [:]
    private var animations: [Int: PanelAnimation] = [:]
    private var stepperID: UUID?

    func update(entries: [Entry], duration: TimeInterval = 0) {
        let keys = Set(entries.map(\.key))
        for key in panels.keys where !keys.contains(key) {
            panels.removeValue(forKey: key)?.orderOut(nil)
            itemsByKey.removeValue(forKey: key)
            animations.removeValue(forKey: key)
        }
        for entry in entries {
            let isNew = panels[entry.key] == nil
            let panel: CanvasTabBarPanel
            if let existing = panels[entry.key] {
                panel = existing
            } else {
                panel = CanvasTabBarPanel()
                panels[entry.key] = panel
            }
            if itemsByKey[entry.key] != entry.items {
                itemsByKey[entry.key] = entry.items
                panel.contentView = FirstMouseHostingView(rootView: CanvasTabBarView(
                    items: entry.items,
                    onSelect: { [weak self] windowID in self?.onSelect?(windowID) }
                ))
            }
            let target = entry.frame.cgRect
            let frequency = WindowAnimator.springFrequency(for: duration)
            if isNew || duration <= 0 || !panel.isVisible || frequency <= 0 {
                animations.removeValue(forKey: entry.key)
                panel.setFrame(target, display: true)
            } else if panel.frame != target {
                if var animation = animations[entry.key] {
                    animation.x.retarget(Double(target.minX))
                    animation.y.retarget(Double(target.minY))
                    animation.width.retarget(Double(target.width))
                    animation.height.retarget(Double(target.height))
                    animation.target = target
                    animation.frequency = frequency
                    animations[entry.key] = animation
                } else {
                    let frame = panel.frame
                    animations[entry.key] = PanelAnimation(
                        x: WindowSpring(value: Double(frame.minX), target: Double(target.minX)),
                        y: WindowSpring(value: Double(frame.minY), target: Double(target.minY)),
                        width: WindowSpring(value: Double(frame.width), target: Double(target.width)),
                        height: WindowSpring(value: Double(frame.height), target: Double(target.height)),
                        target: target,
                        frequency: frequency
                    )
                }
                startStepperIfNeeded()
            } else {
                animations.removeValue(forKey: entry.key)
            }
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        }
        stopStepperIfIdle()
    }

    func clear() {
        if let stepperID {
            WindowAnimator.shared.removeStepper(stepperID)
            self.stepperID = nil
        }
        animations.removeAll()
        for panel in panels.values {
            panel.orderOut(nil)
        }
        panels.removeAll()
        itemsByKey.removeAll()
    }

    private func startStepperIfNeeded() {
        guard stepperID == nil else { return }
        stepperID = WindowAnimator.shared.addStepper { [weak self] dt in
            guard let self else { return false }
            let active = self.step(dt: dt)
            if !active {
                self.stepperID = nil
            }
            return active
        }
    }

    private func stopStepperIfIdle() {
        guard animations.isEmpty, let stepperID else { return }
        WindowAnimator.shared.removeStepper(stepperID)
        self.stepperID = nil
    }

    private func step(dt: Double) -> Bool {
        for key in Array(animations.keys) {
            guard let panel = panels[key], var animation = animations[key] else {
                animations.removeValue(forKey: key)
                continue
            }
            animation.x.step(dt: dt, frequency: animation.frequency)
            animation.y.step(dt: dt, frequency: animation.frequency)
            animation.width.step(dt: dt, frequency: animation.frequency)
            animation.height.step(dt: dt, frequency: animation.frequency)
            if animation.isSettled {
                panel.setFrame(animation.target, display: true)
                animations.removeValue(forKey: key)
            } else {
                let frame = CGRect(
                    x: animation.x.value.rounded(),
                    y: animation.y.value.rounded(),
                    width: max(0, animation.width.value.rounded()),
                    height: max(0, animation.height.value.rounded())
                )
                panel.setFrame(frame, display: true)
                animations[key] = animation
            }
        }
        return !animations.isEmpty
    }
}
