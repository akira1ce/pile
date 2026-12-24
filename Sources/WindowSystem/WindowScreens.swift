import AppKit
import CoreGraphics

@MainActor
enum WindowScreens {
    static func currentSpaceIDs() -> Set<Int>? {
        guard let skyLight = HSSkyLight.shared else { return nil }
        return Set(skyLight.managedDisplays().compactMap(\.currentSpace).map { Int($0) })
    }

    static func currentSpaceID(for screenUUID: String) -> Int? {
        let displays = HSSkyLight.shared?.managedDisplays() ?? []
        if let display = displays.first(where: { $0.identifier == screenUUID }), let current = display.currentSpace {
            return Int(current)
        }
        if displays.count == 1, displays[0].identifier == HSSkyLight.sharedSpacesDisplayIdentifier {
            return displays[0].currentSpace.map { Int($0) }
        }
        // With “Displays have separate Spaces” off, SkyLight reports one display named “Main”.
        guard let first = NSScreen.screens.first, uuid(of: first) == screenUUID else { return nil }
        return displays.first.flatMap(\.currentSpace).map { Int($0) }
    }

    static func screen(containing axFrame: CGRect) -> NSScreen? {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return nil }
        let appKitFrame = CGRect(x: axFrame.minX,
                                 y: primary.frame.height - axFrame.maxY,
                                 width: axFrame.width,
                                 height: axFrame.height)
        return screens.max { lhs, rhs in
            let left = lhs.frame.intersection(appKitFrame)
            let right = rhs.frame.intersection(appKitFrame)
            let leftArea = left.isNull ? 0 : left.width * left.height
            let rightArea = right.isNull ? 0 : right.width * right.height
            if leftArea == rightArea {
                return lhs.frame.origin.x * lhs.frame.origin.x + lhs.frame.origin.y * lhs.frame.origin.y
                    < rhs.frame.origin.x * rhs.frame.origin.x + rhs.frame.origin.y * rhs.frame.origin.y
            }
            return leftArea < rightArea
        }
    }

    static func uuid(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let displayID = CGDirectDisplayID(number.uint32Value)
        guard let displayUUID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return String(number.uint32Value)
        }
        return CFUUIDCreateString(nil, displayUUID) as String?
    }

    static func onScreenZOrder() -> [Int: Int] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var result: [Int: Int] = [:]
        for (index, entry) in info.enumerated() {
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let id = entry[kCGWindowNumber as String] as? Int else { continue }
            result[id] = index
        }
        return result
    }
}
