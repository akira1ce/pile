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

    private struct Animation {
        let start: CGRect
        let target: CGRect
        let startTime: TimeInterval
        let duration: TimeInterval
    }

    var onSelect: ((Int) -> Void)?
    private var panels: [Int: CanvasTabBarPanel] = [:]
    private var itemsByKey: [Int: [CanvasTabBarItem]] = [:]
    private var animations: [Int: Animation] = [:]
    private var timer: Timer?

    func update(entries: [Entry], duration: TimeInterval = 0) {
        let keys = Set(entries.map(\.key))
        for key in panels.keys where !keys.contains(key) {
            panels.removeValue(forKey: key)?.orderOut(nil)
            itemsByKey.removeValue(forKey: key)
            animations.removeValue(forKey: key)
        }
        let now = ProcessInfo.processInfo.systemUptime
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
            if isNew || duration <= 0 || !panel.isVisible {
                animations.removeValue(forKey: entry.key)
                panel.setFrame(target, display: true)
            } else if panel.frame != target {
                animations[entry.key] = Animation(
                    start: panel.frame,
                    target: target,
                    startTime: now,
                    duration: duration
                )
            }
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        }
        stopTimerIfIdle()
    }

    func clear() {
        animations.removeAll()
        timer?.invalidate()
        timer = nil
        for panel in panels.values {
            panel.orderOut(nil)
        }
        panels.removeAll()
        itemsByKey.removeAll()
    }

    private func step() {
        let now = ProcessInfo.processInfo.systemUptime
        var finished: [Int] = []
        for (key, animation) in animations {
            guard let panel = panels[key] else {
                finished.append(key)
                continue
            }
            let progress = WindowAnimator.progress(
                elapsed: now - animation.startTime,
                duration: animation.duration
            )
            if progress >= 1 {
                panel.setFrame(animation.target, display: true)
                finished.append(key)
            } else {
                let frame = WindowAnimator.frame(
                    from: animation.start,
                    to: animation.target,
                    progress: progress
                )
                panel.setFrame(frame, display: true)
            }
        }
        for key in finished {
            animations.removeValue(forKey: key)
        }
        stopTimerIfIdle()
    }

    private func stopTimerIfIdle() {
        if animations.isEmpty {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: WindowAnimator.stepInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.step()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
