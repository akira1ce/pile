import ApplicationServices
import Foundation
import OSLog

/// Listens for focused-window changes of the apps currently in a canvas.
@MainActor
final class WindowFocusObserver {
    private final class Context: @unchecked Sendable {
        let handler: @MainActor (pid_t) -> Void

        init(handler: @escaping @MainActor (pid_t) -> Void) {
            self.handler = handler
        }
    }

    private var observers: [pid_t: AXObserver] = [:]
    private var contexts: [pid_t: Context] = [:]
    private let logger = Logger(subsystem: "com.akira1ce.pile", category: "Canvas")
    private let onFocusChange: @MainActor (pid_t) -> Void

    init(onFocusChange: @escaping @MainActor (pid_t) -> Void) {
        self.onFocusChange = onFocusChange
    }

    func update(processIDs: Set<pid_t>) {
        let current = Set(observers.keys)
        for pid in current.subtracting(processIDs) {
            remove(pid)
        }
        for pid in processIDs.subtracting(current) {
            add(pid)
        }
    }

    func stopAll() {
        for pid in Array(observers.keys) {
            remove(pid)
        }
    }

    private func add(_ pid: pid_t) {
        var observer: AXObserver?
        let callback: AXObserverCallback = { _, element, _, refcon in
            guard let refcon else { return }
            var focusedPID: pid_t = 0
            guard AXUIElementGetPid(element, &focusedPID) == .success else { return }
            let context = Unmanaged<Context>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated {
                context.handler(focusedPID)
            }
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else {
            logger.info("observer create failed pid=\(pid, privacy: .public)")
            return
        }
        let context = Context(handler: onFocusChange)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.35)
        let result = AXObserverAddNotification(
            observer,
            app,
            kAXFocusedWindowChangedNotification as CFString,
            Unmanaged.passUnretained(context).toOpaque()
        )
        guard result == .success else {
            logger.info("observer add failed pid=\(pid, privacy: .public) error=\(result.rawValue, privacy: .public)")
            return
        }
        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(observer),
            .commonModes
        )
        observers[pid] = observer
        contexts[pid] = context
    }

    private func remove(_ pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(observer),
            .commonModes
        )
        contexts.removeValue(forKey: pid)
    }
}
