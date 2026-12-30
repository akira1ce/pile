import AppKit
import SwiftUI

struct CanvasTabBarItem: Identifiable {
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
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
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

    var onSelect: ((Int) -> Void)?
    private var panels: [Int: CanvasTabBarPanel] = [:]

    func update(entries: [Entry]) {
        let keys = Set(entries.map(\.key))
        for key in panels.keys where !keys.contains(key) {
            panels.removeValue(forKey: key)?.orderOut(nil)
        }
        for entry in entries {
            let panel: CanvasTabBarPanel
            if let existing = panels[entry.key] {
                panel = existing
            } else {
                panel = CanvasTabBarPanel()
                panels[entry.key] = panel
            }
            panel.setFrame(entry.frame.cgRect, display: true)
            panel.contentView = FirstMouseHostingView(rootView: CanvasTabBarView(
                items: entry.items,
                onSelect: { [weak self] windowID in self?.onSelect?(windowID) }
            ))
            panel.orderFrontRegardless()
        }
    }

    func clear() {
        for panel in panels.values {
            panel.orderOut(nil)
        }
        panels.removeAll()
    }
}
