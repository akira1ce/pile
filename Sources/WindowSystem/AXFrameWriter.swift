import Foundation
import AXSwift

/// Writes window frames through the Accessibility API on background queues.
///
/// Accessibility requests are answered by the target application's main thread, so a busy app can
/// block a write for tens or hundreds of milliseconds. Writes are serialized per process so one
/// app's windows stay ordered without holding up any other app or the display link.
@MainActor
final class AXFrameWriter {
    static let shared = AXFrameWriter()

    private var queues: [pid_t: DispatchQueue] = [:]

    private init() {}

    /// Submits a frame write. `completion` runs on the main actor with whether the write
    /// succeeded and the duration of each attribute write.
    func submit(
        pid: pid_t,
        element: UIElement,
        windowID: Int,
        from: CGRect,
        to: CGRect,
        final: Bool,
        completion: @escaping @MainActor @Sendable (Bool, [(String, TimeInterval)]) -> Void
    ) {
        let queue = queue(for: pid)
        let box = SendableElement(element)
        queue.async {
            var timings: [(String, TimeInterval)] = []
            var success = true
            do {
                if final {
                    let start = ProcessInfo.processInfo.systemUptime
                    try box.element.setFrameAcrossScreens(to)
                    timings.append(("final", ProcessInfo.processInfo.systemUptime - start))
                } else {
                    if to.size != from.size {
                        let start = ProcessInfo.processInfo.systemUptime
                        try box.element.setAttribute(.size, value: to.size)
                        timings.append(("size", ProcessInfo.processInfo.systemUptime - start))
                    }
                    if to.origin != from.origin {
                        let start = ProcessInfo.processInfo.systemUptime
                        try box.element.setAttribute(.position, value: to.origin)
                        timings.append(("position", ProcessInfo.processInfo.systemUptime - start))
                    }
                }
            } catch {
                success = false
                AKDebug("hs.window: background write failed for window \(windowID): \(error.localizedDescription)")
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    completion(success, timings)
                }
            }
        }
    }

    private func queue(for pid: pid_t) -> DispatchQueue {
        if let existing = queues[pid] {
            return existing
        }
        let queue = DispatchQueue(label: "com.akira1ce.pile.axframes.\(pid)", qos: .userInteractive)
        queues[pid] = queue
        return queue
    }
}
