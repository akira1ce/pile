import Foundation

/// Critically damped spring with an exact step, used to drive window and tab-bar animation
/// frames. Retargeting keeps the current velocity, so rapid direction changes stay continuous.
nonisolated struct WindowSpring: Sendable {
    var value: Double
    var target: Double
    var velocity: Double = 0

    init(value: Double, target: Double? = nil) {
        self.value = value
        self.target = target ?? value
    }

    var isSettled: Bool {
        abs(target - value) < 0.25 && abs(velocity) < 12
    }

    mutating func retarget(_ newTarget: Double) {
        target = newTarget
    }

    mutating func step(dt: Double, frequency: Double) {
        guard dt > 0, frequency > 0 else { return }
        if value == target, velocity == 0 { return }
        let delta = value - target
        let decay = exp(-frequency * dt)
        let impulse = (velocity + frequency * delta) * dt
        value = target + (delta + impulse) * decay
        velocity = (velocity - (velocity + frequency * delta) * frequency * dt) * decay
        if isSettled {
            value = target
            velocity = 0
        }
    }
}
