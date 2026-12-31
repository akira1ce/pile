// Adapted from Hammerspoon 2 (2.0.0-rc.2), MIT License.
// Copyright © 2026 Chris Jones and various authors. See docs/refactor/Hammerspoon2-LICENSE.txt.

//
//  WindowAnimator.swift
//  Hammerspoon 2
//

import AppKit
import AXSwift
import QuartzCore

/// Animates changes to other applications' window frames.
///
/// macOS has no public way to animate another process's window, so the animator moves each window
/// through the Accessibility API from a display-link tick. Motion is a critically damped spring:
/// retargeting keeps the current velocity, so pressing a navigation key again mid-flight continues
/// from where the window is heading instead of restarting an ease from rest.
///
/// - `AXEnhancedUserInterface` is turned off once per application while its windows animate.
/// - Each step only writes the attributes that changed, so a move doesn't resize the window, and a
///   resize along one edge doesn't move it.
///
/// Animations are keyed by window ID. A window's frame reads as the frame it's animating to, so
/// code that reads a frame while a window animates acts on where the window is going.
@MainActor
final class WindowAnimator: NSObject {
    static let shared = WindowAnimator()

    /// The duration a frame change takes when the caller doesn't give one.
    static let standardDuration: TimeInterval = 0.2

    /// The duration, in seconds, of frame changes that don't give one. 0 doesn't animate.
    var defaultDuration: TimeInterval = WindowAnimator.standardDuration {
        didSet {
            if !defaultDuration.isFinite || defaultDuration < 0 {
                defaultDuration = 0
            }
        }
    }

    /// Converts a requested duration into a critically damped spring frequency.
    nonisolated static func springFrequency(for duration: TimeInterval) -> Double {
        guard duration > 0, duration.isFinite else { return 0 }
        return min(60, max(6, 3.2 / duration))
    }

    private struct Animation {
        var element: UIElement
        var pid: pid_t
        let movable: Bool
        let resizable: Bool
        let suppressesEnhancedUI: Bool
        var target: CGRect
        var frequency: Double
        var x: WindowSpring
        var y: WindowSpring
        var width: WindowSpring
        var height: WindowSpring
        /// The frame most recently written to the window
        var written: CGRect

        var isSettled: Bool {
            x.isSettled && y.isSettled && width.isSettled && height.isSettled
        }
    }

    private var animations: [Int: Animation] = [:]
    private var steppers: [UUID: @MainActor (Double) -> Bool] = [:]
    /// The number of running animations for each application whose `AXEnhancedUserInterface` they turned off
    private var enhancedUISuppressions: [pid_t: Int] = [:]
    private var link: CADisplayLink?
    private var lastTick: TimeInterval?

    private override init() {
        super.init()
    }

    // MARK: - Queries

    /// The frame a window is animating to, or nil if it isn't animating
    func targetFrame(forWindowID windowID: Int) -> CGRect? {
        animations[windowID]?.target
    }

    /// Whether any window or stepper is animating
    var isAnimating: Bool {
        !animations.isEmpty || !steppers.isEmpty
    }

    // MARK: - Animating

    /// Starts animating a window to `target`, taking over from any animation it already has.
    /// - Parameters:
    ///   - element: The window's accessibility element
    ///   - pid: The process ID of the application that owns the window
    ///   - windowID: The window's ID, which must be positive
    ///   - target: The window's new frame
    ///   - duration: How long the animation should roughly take, in seconds
    /// - Throws: An `AXError` if the window's frame can't be read, or it can be neither moved nor resized
    func animate(element: UIElement, pid: pid_t, windowID: Int, to target: CGRect, duration: TimeInterval) throws(AXError) {
        precondition(windowID > 0, "Only windows with an ID can be animated")

        let frequency = Self.springFrequency(for: duration)

        if let previous = animations[windowID] {
            // Retarget the existing springs: their current position and velocity carry over, so
            // rapid key presses stay continuous without another round trip to the application.
            let reachable = CGRect(
                origin: previous.movable ? target.origin : previous.target.origin,
                size: previous.resizable ? target.size : previous.target.size
            )
            var animation = previous
            animation.element = element
            animation.pid = pid
            animation.target = reachable
            animation.frequency = frequency
            animation.x.retarget(Double(reachable.minX))
            animation.y.retarget(Double(reachable.minY))
            animation.width.retarget(Double(reachable.width))
            animation.height.retarget(Double(reachable.height))
            animations[windowID] = animation
            startLinkIfNeeded()
            return
        }

        // Read where the window really is when starting from rest: the application may not have
        // given it the last frame that was asked for (e.g. it has a minimum size).
        guard let start: CGRect = try? element.attribute(.frame) else {
            throw AXError.noValue
        }
        let movable = (try? element.attributeIsSettable(.position)) ?? false
        let resizable = (try? element.attributeIsSettable(.size)) ?? false
        guard movable || resizable else {
            throw AXError.attributeUnsupported
        }

        // A window that can't be resized (or moved) refuses any size (or position), even its own,
        // so animate only what can change.
        let reachable = CGRect(origin: movable ? target.origin : start.origin,
                               size: resizable ? target.size : start.size)
        guard reachable != start else { return }

        let suppresses = suppressEnhancedUI(pid: pid)
        animations[windowID] = Animation(
            element: element,
            pid: pid,
            movable: movable,
            resizable: resizable,
            suppressesEnhancedUI: suppresses,
            target: reachable,
            frequency: frequency,
            x: WindowSpring(value: Double(start.minX), target: Double(reachable.minX)),
            y: WindowSpring(value: Double(start.minY), target: Double(reachable.minY)),
            width: WindowSpring(value: Double(start.width), target: Double(reachable.width)),
            height: WindowSpring(value: Double(start.height), target: Double(reachable.height)),
            written: start
        )
        startLinkIfNeeded()
    }

    /// Ends a window's animation, if it has one.
    /// - Parameters:
    ///   - windowID: The window's ID
    ///   - snap: `true` to move the window straight to the frame it was animating to, `false` to leave it where it is
    func finish(windowID: Int, snap: Bool) {
        guard let animation = animations.removeValue(forKey: windowID) else { return }
        if snap {
            writeFinalFrame(of: animation)
        }
        release(animation)
        stopLinkIfIdle()
    }

    /// Ends every animation, e.g. when the configuration is reloaded.
    /// - Parameter snap: `true` to move each window straight to the frame it was animating to
    func finishAll(snap: Bool) {
        for windowID in Array(animations.keys) {
            finish(windowID: windowID, snap: snap)
        }
    }

    // MARK: - Shared display-link steppers

    /// Runs `stepper` on the same display-link tick as window animations. Return `false` when it
    /// has nothing left to animate. Used by overlays (such as tab bars) that move with windows.
    func addStepper(_ stepper: @escaping @MainActor (Double) -> Bool) -> UUID {
        let id = UUID()
        steppers[id] = stepper
        startLinkIfNeeded()
        return id
    }

    func removeStepper(_ id: UUID) {
        steppers.removeValue(forKey: id)
        stopLinkIfIdle()
    }

    // MARK: - Display link

    private func startLinkIfNeeded() {
        guard link == nil, !animations.isEmpty || !steppers.isEmpty else { return }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let displayLink = screen.displayLink(target: self, selector: #selector(displayLinkFired(_:)))
        displayLink.add(to: .main, forMode: .common)
        link = displayLink
        lastTick = nil
    }

    private func stopLinkIfIdle() {
        guard animations.isEmpty, steppers.isEmpty else { return }
        link?.invalidate()
        link = nil
        lastTick = nil
    }

    @objc private func displayLinkFired(_ displayLink: CADisplayLink) {
        let now = displayLink.timestamp
        let dt: Double
        if let lastTick {
            dt = min(max(now - lastTick, 0), 0.034)
        } else {
            dt = 1.0 / 60.0
        }
        lastTick = now
        step(dt: dt)
    }

    private func step(dt: Double) {
        for windowID in Array(animations.keys) {
            guard var animation = animations[windowID] else { continue }
            animation.x.step(dt: dt, frequency: animation.frequency)
            animation.y.step(dt: dt, frequency: animation.frequency)
            animation.width.step(dt: dt, frequency: animation.frequency)
            animation.height.step(dt: dt, frequency: animation.frequency)
            if animation.isSettled {
                animations[windowID] = animation
                finish(windowID: windowID, snap: true)
                continue
            }

            let frame = CGRect(
                x: animation.x.value.rounded(),
                y: animation.y.value.rounded(),
                width: max(0, animation.width.value.rounded()),
                height: max(0, animation.height.value.rounded())
            )
            guard frame != animation.written else { continue }
            do {
                if frame.size != animation.written.size {
                    try animation.element.setAttribute(.size, value: frame.size)
                }
                if frame.origin != animation.written.origin {
                    try animation.element.setAttribute(.position, value: frame.origin)
                }
                animation.written = frame
                animations[windowID] = animation
            } catch {
                // Most likely the window has closed.
                AKDebug("hs.window: stopped animating window \(windowID): \(error.localizedDescription)")
                finish(windowID: windowID, snap: false)
            }
        }

        for id in Array(steppers.keys) {
            guard let stepper = steppers[id] else { continue }
            if !stepper(dt) {
                steppers.removeValue(forKey: id)
            }
        }
        stopLinkIfIdle()
    }

    private func writeFinalFrame(of animation: Animation) {
        do {
            try animation.element.setFrameAcrossScreens(animation.target)
        } catch {
            AKError("Failed to set frame: \(error.localizedDescription)")
        }
    }

    /// Turns off an application's `AXEnhancedUserInterface` while it has windows animating.
    /// - Returns: `true` if it's off because of an animation, and so must be turned back on afterwards
    private func suppressEnhancedUI(pid: pid_t) -> Bool {
        if let count = enhancedUISuppressions[pid] {
            enhancedUISuppressions[pid] = count + 1
            return true
        }

        let appElement = UIElement(AXUIElementCreateApplication(pid))
        let enhanced: Bool? = try? appElement.attribute(.enhancedUserInterface)
        guard enhanced == true, (try? appElement.setAttribute(.enhancedUserInterface, value: false)) != nil else {
            return false
        }
        enhancedUISuppressions[pid] = 1
        return true
    }

    private func release(_ animation: Animation) {
        guard animation.suppressesEnhancedUI, let count = enhancedUISuppressions[animation.pid] else { return }
        if count > 1 {
            enhancedUISuppressions[animation.pid] = count - 1
            return
        }

        enhancedUISuppressions[animation.pid] = nil
        let appElement = UIElement(AXUIElementCreateApplication(animation.pid))
        do {
            try appElement.setAttribute(.enhancedUserInterface, value: true)
        } catch {
            AKError("Failed to restore AXEnhancedUserInterface for pid \(animation.pid): \(error.localizedDescription)")
        }
    }
}
