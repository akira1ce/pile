import AppKit
import CoreGraphics
import Foundation

struct WindowFrame: Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var maxX: Double { x + width }
    var maxY: Double { y + height }

    func isApproximatelyEqual(to other: WindowFrame, tolerance: Double = 4) -> Bool {
        abs(x - other.x) <= tolerance
            && abs(y - other.y) <= tolerance
            && abs(width - other.width) <= tolerance
            && abs(height - other.height) <= tolerance
    }

    static func from(_ rect: CGRect) -> WindowFrame {
        WindowFrame(
            x: rect.origin.x,
            y: rect.origin.y,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

struct LayoutPreset: Equatable, Sendable {
    let number: Int
    let widthPercent: Double
    let heightPercent: Double

    var widthScale: Double { widthPercent / 100 }
    var heightScale: Double { heightPercent / 100 }

    func shortcutTitle(for modifier: HotKeyModifier) -> String {
        "\(modifier.symbol) + \(number)"
    }

    var actionTitle: String {
        "居中 \(Self.format(widthPercent))% × \(Self.format(heightPercent))%"
    }

    private static func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}

struct ScreenGeometry: Sendable {
    let uuid: String
    let usableFrame: WindowFrame
    let screenFrame: WindowFrame
    let mainScreenHeight: Double

    init?(screen: NSScreen) {
        guard let uuid = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        let displayID = CGDirectDisplayID(uuid.uint32Value)
        if let displayUUID = CGDisplayCreateUUIDFromDisplayID(displayID) {
            let value = displayUUID.takeRetainedValue()
            self.uuid = CFUUIDCreateString(nil, value) as String? ?? String(uuid.uint32Value)
        } else {
            self.uuid = String(uuid.uint32Value)
        }
        let mainHeight = Double(NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY)
        let visibleFrame = screen.visibleFrame
        self.usableFrame = WindowFrame.from(CGRect(
            x: visibleFrame.minX,
            y: CGFloat(mainHeight) - visibleFrame.maxY,
            width: visibleFrame.width,
            height: visibleFrame.height
        ))
        let fullFrame = screen.frame
        self.screenFrame = WindowFrame.from(CGRect(
            x: fullFrame.minX,
            y: CGFloat(mainHeight) - fullFrame.maxY,
            width: fullFrame.width,
            height: fullFrame.height
        ))
        self.mainScreenHeight = mainHeight
    }

    init(uuid: String, usableFrame: WindowFrame) {
        self.uuid = uuid
        self.usableFrame = usableFrame
        self.screenFrame = usableFrame
        self.mainScreenHeight = 0
    }

    func accessibilityFrame(from appKitFrame: CGRect) -> CGRect {
        return CGRect(
            x: appKitFrame.origin.x,
            y: mainScreenHeight - appKitFrame.maxY,
            width: appKitFrame.width,
            height: appKitFrame.height
        )
    }

    func appKitFrame(from accessibilityFrame: CGRect) -> CGRect {
        return CGRect(
            x: accessibilityFrame.origin.x,
            y: mainScreenHeight - accessibilityFrame.maxY,
            width: accessibilityFrame.width,
            height: accessibilityFrame.height
        )
    }
}

enum LayoutMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case collapsed
    case stacked
    case vertical
    case horizontal

    var id: String { rawValue }

    static var expandModes: [LayoutMode] { [.stacked, .vertical, .horizontal] }

    var title: String {
        switch self {
        case .collapsed: "收起"
        case .stacked: "阶梯"
        case .vertical: "纵向"
        case .horizontal: "横向"
        }
    }

    var symbol: String {
        switch self {
        case .collapsed: "square.stack.3d.down.right"
        case .stacked: "square.3.layers.3d"
        case .vertical: "arrow.down"
        case .horizontal: "arrow.right"
        }
    }

    var completedMessage: String {
        switch self {
        case .collapsed: "窗口已居中收起"
        case .stacked: "窗口已阶梯排列"
        case .vertical: "窗口已纵向排列"
        case .horizontal: "窗口已横向排列"
        }
    }
}

struct CanvasColumn: Equatable, Sendable {
    var windowIDs: [Int]
    var activeWindowID: Int
    var widthRatio: Double
    var previousWidthRatio: Double?

    var isTabGroup: Bool { windowIDs.count > 1 }
}

enum WindowGeometry {
    static let canvasGap = 10.0
    static let canvasTabBarHeight = 36.0
    static let canvasMinColumnWidth = 240.0
    static let canvasDefaultWidthRatio = 0.5
    static let canvasFullWidthRatio = 0.95
    static let canvasHeightRatio = 0.95
    static let canvasWidthPresets: [Double] = [1.0 / 3.0, 0.5, 2.0 / 3.0]

    static func targetFrame(for preset: LayoutPreset, in screen: ScreenGeometry) -> WindowFrame {
        let visible = screen.usableFrame
        let width = visible.width * preset.widthScale
        let height = visible.height * preset.heightScale
        return WindowFrame(
            x: visible.x + (visible.width - width) / 2,
            y: visible.y + (visible.height - height) / 2,
            width: width,
            height: height
        )
    }

    /// Keeps a frame's size but recenters it on the screen, which is what the pile
    /// action uses: the focused window's current size becomes the pile's size.
    static func centeredFrame(sizeOf frame: WindowFrame, in screen: ScreenGeometry) -> WindowFrame {
        let visible = screen.usableFrame
        return WindowFrame(
            x: visible.x + (visible.width - frame.width) / 2,
            y: visible.y + (visible.height - frame.height) / 2,
            width: frame.width,
            height: frame.height
        )
    }

    /// Left-to-right slot positions for a horizontal strip of windows.
    static func canvasSlots(widths: [Double], spacing: Double) -> [Double] {
        var x = 0.0
        return widths.map { width in
            defer { x += width + spacing }
            return x
        }
    }

    static func canvasActiveIndex(windowIDs: [Int], activeID: Int) -> Int {
        windowIDs.firstIndex(of: activeID) ?? 0
    }

    static func movedCanvasWindowIDs(_ windowIDs: [Int], activeID: Int, offset: Int) -> [Int]? {
        guard let index = windowIDs.firstIndex(of: activeID) else { return nil }
        let destination = index + offset
        guard windowIDs.indices.contains(destination) else { return nil }
        var moved = windowIDs
        moved.swapAt(index, destination)
        return moved
    }

    static func canvasColumnWidth(ratio: Double, usableWidth: Double) -> Double {
        let clampedRatio = min(max(ratio, 0), 1)
        let raw = usableWidth * clampedRatio
        let minWidth = min(canvasMinColumnWidth, usableWidth)
        return min(max(raw, minWidth), usableWidth)
    }

    static func canvasStripWidth(columns: [CanvasColumn], usableWidth: Double, gap: Double) -> Double {
        guard !columns.isEmpty else { return 0 }
        let widths = columns.map { canvasColumnWidth(ratio: $0.widthRatio, usableWidth: usableWidth) }
        return widths.reduce(0, +) + gap * Double(columns.count - 1)
    }

    static func canvasColumnFrames(
        columns: [CanvasColumn],
        usableFrame: WindowFrame,
        gap: Double,
        cameraX: Double
    ) -> [WindowFrame] {
        var slotX = 0.0
        let blockHeight = (usableFrame.height * canvasHeightRatio).rounded()
        let blockY = (usableFrame.y + (usableFrame.height - blockHeight) / 2).rounded()
        return columns.map { column in
            let width = canvasColumnWidth(ratio: column.widthRatio, usableWidth: usableFrame.width).rounded()
            let topInset = column.isTabGroup ? canvasTabBarHeight : 0
            defer { slotX += width + gap }
            return WindowFrame(
                x: (usableFrame.x + slotX - cameraX).rounded(),
                y: (blockY + topInset).rounded(),
                width: width,
                height: max(0, blockHeight - topInset)
            )
        }
    }

    static func canvasCameraX(
        activeIndex: Int,
        current cameraX: Double,
        columns: [CanvasColumn],
        usableFrame: WindowFrame,
        gap: Double
    ) -> Double {
        guard columns.indices.contains(activeIndex) else { return cameraX }
        var slotX = 0.0
        for index in 0..<activeIndex {
            slotX += canvasColumnWidth(ratio: columns[index].widthRatio, usableWidth: usableFrame.width) + gap
        }
        let width = canvasColumnWidth(ratio: columns[activeIndex].widthRatio, usableWidth: usableFrame.width)
        return slotX + width / 2 - usableFrame.width / 2
    }

    static func canvasCycledWidthRatio(after current: Double) -> Double {
        canvasWidthPresets.first(where: { $0 > current + 0.001 }) ?? canvasWidthPresets[0]
    }

    static func canvasToggledFullWidth(_ column: CanvasColumn) -> CanvasColumn {
        var column = column
        if column.widthRatio >= canvasFullWidthRatio - 0.001 {
            column.widthRatio = column.previousWidthRatio ?? canvasDefaultWidthRatio
            column.previousWidthRatio = nil
        } else {
            column.previousWidthRatio = column.widthRatio
            column.widthRatio = canvasFullWidthRatio
        }
        return column
    }

    static func canvasNextTabIndex(count: Int, current: Int, offset: Int) -> Int {
        guard count > 0 else { return 0 }
        let next = (current + offset) % count
        return next >= 0 ? next : next + count
    }

    static func canvasActiveColumnIndex(columns: [CanvasColumn], activeWindowID: Int) -> Int {
        columns.firstIndex { $0.windowIDs.contains(activeWindowID) } ?? 0
    }

    static func canvasMergedOrSplit(columns: [CanvasColumn], activeWindowID: Int) -> ([CanvasColumn], Int)? {
        guard let index = columns.firstIndex(where: { $0.windowIDs.contains(activeWindowID) }) else { return nil }
        var columns = columns
        var active = columns[index]
        guard let tabIndex = active.windowIDs.firstIndex(of: activeWindowID) else { return nil }

        if active.isTabGroup {
            active.windowIDs.remove(at: tabIndex)
            if active.activeWindowID == activeWindowID {
                active.activeWindowID = active.windowIDs[min(tabIndex, active.windowIDs.count - 1)]
            }
            columns[index] = active
            let split = CanvasColumn(
                windowIDs: [activeWindowID],
                activeWindowID: activeWindowID,
                widthRatio: canvasDefaultWidthRatio,
                previousWidthRatio: nil
            )
            columns.insert(split, at: index + 1)
            return (columns, activeWindowID)
        }

        guard index + 1 < columns.count else { return nil }
        var neighbor = columns[index + 1]
        if neighbor.isTabGroup {
            neighbor.windowIDs.append(activeWindowID)
            neighbor.activeWindowID = activeWindowID
            columns[index + 1] = neighbor
            columns.remove(at: index)
            return (columns, activeWindowID)
        }
        active.windowIDs.append(neighbor.windowIDs[0])
        active.activeWindowID = activeWindowID
        columns[index] = active
        columns.remove(at: index + 1)
        return (columns, activeWindowID)
    }

    static func canvasDetachedWindow(columns: [CanvasColumn], windowID: Int) -> (columns: [CanvasColumn], activeWindowID: Int?)? {
        guard let columnIndex = columns.firstIndex(where: { $0.windowIDs.contains(windowID) }) else { return nil }
        var columns = columns
        var column = columns[columnIndex]
        guard let tabIndex = column.windowIDs.firstIndex(of: windowID) else { return nil }
        column.windowIDs.remove(at: tabIndex)
        if column.windowIDs.isEmpty {
            columns.remove(at: columnIndex)
            guard !columns.isEmpty else { return (columns, nil) }
            let next = columns[min(columnIndex, columns.count - 1)]
            return (columns, next.activeWindowID)
        }
        if column.activeWindowID == windowID {
            column.activeWindowID = column.windowIDs[min(tabIndex, column.windowIDs.count - 1)]
        }
        columns[columnIndex] = column
        return (columns, column.activeWindowID)
    }

    static func canvasMovedActive(columns: [CanvasColumn], activeWindowID: Int, offset: Int) -> ([CanvasColumn], Int)? {
        guard offset == -1 || offset == 1,
              let index = columns.firstIndex(where: { $0.windowIDs.contains(activeWindowID) }) else { return nil }
        var columns = columns
        var column = columns[index]
        guard let tabIndex = column.windowIDs.firstIndex(of: activeWindowID) else { return nil }

        if column.isTabGroup {
            column.windowIDs.remove(at: tabIndex)
            if column.activeWindowID == activeWindowID {
                column.activeWindowID = column.windowIDs[min(tabIndex, column.windowIDs.count - 1)]
            }
            let moved = CanvasColumn(
                windowIDs: [activeWindowID],
                activeWindowID: activeWindowID,
                widthRatio: canvasDefaultWidthRatio,
                previousWidthRatio: nil
            )
            columns[index] = column
            columns.insert(moved, at: offset > 0 ? index + 1 : index)
            return (columns, activeWindowID)
        }

        let neighborIndex = index + offset
        guard columns.indices.contains(neighborIndex) else { return nil }
        var neighbor = columns[neighborIndex]
        if neighbor.isTabGroup {
            neighbor.windowIDs.append(activeWindowID)
            neighbor.activeWindowID = activeWindowID
            columns[neighborIndex] = neighbor
            columns.remove(at: index)
            return (columns, activeWindowID)
        }
        columns.swapAt(index, neighborIndex)
        return (columns, activeWindowID)
    }

    static func parkedCanvasFrame(_ frame: WindowFrame, in screens: [WindowFrame], visibleInset: Double = 5) -> WindowFrame {
        guard !screens.isEmpty else { return frame }
        let intersectsAnyScreen = screens.contains { screen in
            min(frame.maxX, screen.maxX) > max(frame.x, screen.x)
                && min(frame.maxY, screen.maxY) > max(frame.y, screen.y)
        }
        if intersectsAnyScreen { return frame }

        let outerMinX = screens.map(\.x).min() ?? 0
        let outerMaxX = screens.map(\.maxX).max() ?? 0
        if frame.maxX <= outerMinX {
            return WindowFrame(
                x: outerMinX - frame.width + visibleInset,
                y: frame.y,
                width: frame.width,
                height: frame.height
            )
        }
        if frame.x >= outerMaxX {
            return WindowFrame(x: outerMaxX - visibleInset, y: frame.y, width: frame.width, height: frame.height)
        }

        let center = frame.x + frame.width / 2
        let candidates = screens.flatMap { screen in
            [screen.x - frame.width + visibleInset, screen.maxX - visibleInset]
        }
        let parkedX = candidates.min { abs($0 + frame.width / 2 - center) < abs($1 + frame.width / 2 - center) } ?? frame.x
        return WindowFrame(x: parkedX, y: frame.y, width: frame.width, height: frame.height)
    }

}
