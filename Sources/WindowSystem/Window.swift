import AppKit
import ApplicationServices
import AXSwift
import CoreGraphics

private typealias SetFrontProcessWithWindowFn = @convention(c) (
    UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32
) -> CGError
private typealias PostEventRecordToFn = @convention(c) (
    UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>
) -> CGError
private typealias GetProcessForPIDFn = @convention(c) (
    pid_t, UnsafeMutablePointer<ProcessSerialNumber>
) -> OSStatus

private nonisolated let setFrontProcessWithWindow: SetFrontProcessWithWindowFn? = {
    guard let handle = unsafe dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
          let symbol = unsafe dlsym(handle, "_SLPSSetFrontProcessWithOptions") else { return nil }
    return unsafe unsafeBitCast(symbol, to: SetFrontProcessWithWindowFn.self)
}()

private nonisolated let postEventRecordTo: PostEventRecordToFn? = {
    guard let handle = unsafe dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
          let symbol = unsafe dlsym(handle, "SLPSPostEventRecordTo") else { return nil }
    return unsafe unsafeBitCast(symbol, to: PostEventRecordToFn.self)
}()

private nonisolated let getProcessForPID: GetProcessForPIDFn? = {
    guard let handle = unsafe dlopen(nil, RTLD_LAZY),
          let symbol = unsafe dlsym(handle, "GetProcessForPID") else { return nil }
    return unsafe unsafeBitCast(symbol, to: GetProcessForPIDFn.self)
}()

@MainActor
final class Window: Hashable {
    let id: Int
    let pid: pid_t
    var element: UIElement
    private(set) var state: WindowState

    init(state: WindowState, element: UIElement) {
        self.id = state.id
        self.pid = state.pid
        self.state = state
        self.element = element
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    nonisolated static func == (lhs: Window, rhs: Window) -> Bool {
        lhs.id == rhs.id
    }

    func update(state: WindowState) {
        self.state = state
    }

    var title: String { state.title }
    var processID: pid_t { pid }
    var appName: String { state.appName }
    var screenUUID: String? { state.screenUUID }
    var isMinimized: Bool { state.isMinimized }
    var isFullScreen: Bool { state.isFullscreen }
    var isStandard: Bool { state.subrole == UIElement.Role.Subrole.standardWindow.rawValue }
    var isFocused: Bool { state.hasFocus }

    var frame: WindowFrame {
        WindowFrame.from(currentFrame ?? state.frame)
    }

    var currentFrame: CGRect? {
        if let target = WindowAnimator.shared.targetFrame(forWindowID: id) { return target }
        return (try? element.attribute(.frame)) ?? state.frame
    }

    /// Matches `HSWindow.moveAndResize`: use the shared animator for timed changes, otherwise
    /// write size, position, size so a cross-screen move isn't clipped by the old screen.
    @discardableResult
    func moveAndResize(_ frame: WindowFrame, duration: TimeInterval = .nan, completion: ((Bool) -> Void)? = nil) -> Bool {
        moveAndResize(frame.cgRect, duration: duration, completion: completion)
    }

    @discardableResult
    func moveAndResize(_ frame: CGRect, duration: TimeInterval = .nan, completion: ((Bool) -> Void)? = nil) -> Bool {
        let duration = duration.isNaN ? WindowAnimator.shared.defaultDuration : duration
        if duration > 0, duration.isFinite, id > 0 {
            do {
                try WindowAnimator.shared.animate(element: element, pid: pid, windowID: id, to: frame, duration: duration)
                completion?(true)
                return true
            } catch {
                AKError("Failed to animate frame: \(error.localizedDescription)")
                completion?(false)
                return false
            }
        }

        WindowAnimator.shared.finish(windowID: id, snap: false)
        do {
            try withEnhancedUserInterfaceDisabled {
                try element.setFrameAcrossScreens(frame)
            }
            completion?(true)
            return true
        } catch {
            AKError("Failed to set frame: \(error.localizedDescription)")
            completion?(false)
            return false
        }
    }

    @discardableResult
    func minimize() -> Bool {
        WindowAnimator.shared.finish(windowID: id, snap: true)
        do {
            try element.setAttribute(.minimized, value: true)
            return true
        } catch {
            AKError("Failed to minimize window: \(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    func unminimize() -> Bool {
        do {
            try element.setAttribute(.minimized, value: false)
            return true
        } catch {
            AKError("Failed to unminimize window: \(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    func raise() -> Bool {
        do {
            try element.performAction(.raise)
            return true
        } catch {
            AKError("Failed to raise window: \(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    func close() -> Bool {
        WindowAnimator.shared.finish(windowID: id, snap: false)
        do {
            if let closeButton: UIElement = try? element.attribute(.closeButton) {
                try closeButton.performAction(.press)
                return true
            }
            try element.performAction(.cancel)
            return true
        } catch {
            AKError("Failed to close window: \(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    func focus() -> Bool {
        let previousMainID = NSRunningApplication(processIdentifier: pid).flatMap(WindowStore.focusedWindowID(of:))
        windowDiagnostic("window.focus.start id=\(id) pid=\(pid) previousMain=\(previousMainID.map(String.init) ?? "nil")")
        let madeMain = becomeMain()
        let broughtToFront = bringToFront()
        windowDiagnostic("window.focus.action id=\(id) madeMain=\(madeMain) broughtToFront=\(broughtToFront)")

        Self.focusReassertion?.cancel()
        Self.focusReassertion = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            Self.focusReassertion = nil
            if let current = NSRunningApplication(processIdentifier: self.pid).flatMap(WindowStore.focusedWindowID(of:)),
               current != self.id, current != previousMainID {
                windowDiagnostic("window.focus.reassert.skipped id=\(self.id) current=\(current) previousMain=\(previousMainID.map(String.init) ?? "nil")")
                return
            }
            _ = self.becomeMain()
            if self.id > 0, NSRunningApplication(processIdentifier: self.pid)?.isActive == true {
                let keyed = Self.makeKey(pid: self.pid, windowID: CGWindowID(self.id))
                windowDiagnostic("window.focus.reassert id=\(self.id) keyed=\(keyed)")
            }
        }
        _ = becomeMain()
        let focused = madeMain && broughtToFront
        windowDiagnostic("window.focus.return id=\(id) focused=\(focused)")
        return focused
    }

    private static var focusReassertion: Task<Void, Never>?

    private func becomeMain() -> Bool {
        do {
            try element.setAttribute(.main, value: true)
            return true
        } catch {
            AKError("Failed to make window main: \(error.localizedDescription)")
            return false
        }
    }

    private func bringToFront() -> Bool {
        if id > 0, Self.bringToFront(pid: pid, windowID: CGWindowID(id)) {
            _ = Self.makeKey(pid: pid, windowID: CGWindowID(id))
            _ = raise()
            return true
        }

        let app = AXUIElementCreateApplication(pid)
        let element = element.element
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        return AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success
    }

    private static func processSerialNumber(for pid: pid_t) -> ProcessSerialNumber? {
        var psn = ProcessSerialNumber()
        guard let getProcessForPID, unsafe getProcessForPID(pid, &psn) == noErr else { return nil }
        return psn
    }

    private static func bringToFront(pid: pid_t, windowID: CGWindowID) -> Bool {
        guard var psn = processSerialNumber(for: pid), let setFrontProcessWithWindow else { return false }
        return unsafe setFrontProcessWithWindow(&psn, windowID, 0x200) == .success
    }

    private static func makeKey(pid: pid_t, windowID: CGWindowID) -> Bool {
        guard var psn = processSerialNumber(for: pid), let postEventRecordTo else { return false }
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        bytes.replaceSubrange(0x20..<0x30, with: repeatElement(0xff, count: 0x10))
        withUnsafeBytes(of: windowID) { source in
            bytes.replaceSubrange(0x3c..<(0x3c + source.count), with: source)
        }
        bytes[0x08] = 0x01
        guard unsafe postEventRecordTo(&psn, &bytes) == .success else { return false }
        bytes[0x08] = 0x02
        return unsafe postEventRecordTo(&psn, &bytes) == .success
    }

    private func withEnhancedUserInterfaceDisabled(_ body: () throws -> Void) rethrows {
        let appElement = UIElement(AXUIElementCreateApplication(pid))
        let enhanced: Bool? = try? appElement.attribute(.enhancedUserInterface)
        let wasEnhanced = enhanced ?? false
        if wasEnhanced {
            try? appElement.setAttribute(.enhancedUserInterface, value: false)
        }
        defer {
            if wasEnhanced {
                do {
                    try appElement.setAttribute(.enhancedUserInterface, value: true)
                } catch {
                    AKError("Failed to restore AXEnhancedUserInterface for pid \(pid): \(error.localizedDescription)")
                }
            }
        }
        try body()
    }
}
