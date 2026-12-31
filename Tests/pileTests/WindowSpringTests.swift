import XCTest
@testable import pile

final class WindowSpringTests: XCTestCase {
    func testSpringSettlesAtTarget() {
        var spring = WindowSpring(value: 0, target: 100)
        for _ in 0..<600 {
            spring.step(dt: 1.0 / 120.0, frequency: 16)
        }
        XCTAssertEqual(spring.value, 100, accuracy: 0.001)
        XCTAssertEqual(spring.velocity, 0, accuracy: 0.001)
        XCTAssertTrue(spring.isSettled)
    }

    func testRetargetKeepsVelocity() {
        var spring = WindowSpring(value: 0, target: 100)
        spring.step(dt: 1.0 / 60.0, frequency: 16)
        XCTAssertGreaterThan(spring.velocity, 0)
        let velocityBefore = spring.velocity
        spring.retarget(0)
        XCTAssertEqual(spring.velocity, velocityBefore)
        XCTAssertEqual(spring.target, 0)
    }

    func testSpringFrequencyScalesWithDuration() {
        XCTAssertEqual(WindowAnimator.springFrequency(for: 0), 0)
        XCTAssertEqual(WindowAnimator.springFrequency(for: 0.2), 16, accuracy: 0.001)
    }
}
