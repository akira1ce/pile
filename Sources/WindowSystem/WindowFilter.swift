import AXSwift
import Foundation

/// The subset of `hs.windowfilter` used by pile. Membership and ordering stay in the same
/// `WindowState` + `WindowStore.Entry` model as Hammerspoon 2 so the rest of the store needs no
/// second cache.
@MainActor
final class WindowFilter {
    enum SortOrder {
        case focusedLast
        case focused
        case createdLast
        case created
    }

    var visible: Bool?
    var currentSpace: Bool?
    var sortOrder: SortOrder

    init(visible: Bool? = true, currentSpace: Bool? = true, sortOrder: SortOrder = .focusedLast) {
        self.visible = visible
        self.currentSpace = currentSpace
        self.sortOrder = sortOrder
    }

    func windows(sortOrder requested: SortOrder? = nil) -> [Window] {
        let order = requested ?? sortOrder
        let entries = WindowStore.shared.entries().filter { allows($0.state) }
        switch order {
        case .focusedLast:
            return entries.sorted { ($0.focusedAt, $0.state.id) > ($1.focusedAt, $1.state.id) }.map(\.window)
        case .focused:
            return entries.sorted { ($0.focusedAt, $0.state.id) < ($1.focusedAt, $1.state.id) }.map(\.window)
        case .createdLast:
            return entries.sorted { ($0.createdAt, $0.state.id) > ($1.createdAt, $1.state.id) }.map(\.window)
        case .created:
            return entries.sorted { ($0.createdAt, $0.state.id) < ($1.createdAt, $1.state.id) }.map(\.window)
        }
    }

    func isWindowAllowed(_ window: Window) -> Bool {
        guard let state = WindowStore.shared.state(of: window) else { return false }
        return allows(state)
    }

    static func isCanvasCandidate(_ state: WindowState, ownPID: pid_t) -> Bool {
        state.pid != ownPID
            && state.isVisible
            && state.isInCurrentSpace
            && !state.isFullscreen
            && state.hasTitlebar
            && state.subrole == UIElement.Role.Subrole.standardWindow.rawValue
    }

    func allows(_ state: WindowState) -> Bool {
        guard state.pid != ProcessInfo.processInfo.processIdentifier else { return false }
        if let visible, visible != state.isVisible { return false }
        if let currentSpace, currentSpace != state.isInCurrentSpace { return false }
        return state.subrole == UIElement.Role.Subrole.standardWindow.rawValue
    }
}
