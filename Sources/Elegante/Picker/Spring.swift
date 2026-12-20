import Foundation

/// A critically damped spring, stepped analytically so any frame time is stable.
struct Spring {
    var value: Double
    var target: Double
    var velocity = 0.0
    var omega: Double

    init(_ value: Double, omega: Double) {
        self.value = value
        self.target = value
        self.omega = omega
    }

    var isSettled: Bool { value == target && velocity == 0 }

    mutating func step(_ dt: Double) {
        guard !isSettled else { return }
        let x = value - target
        let temp = (velocity + omega * x) * dt
        let decay = exp(-omega * dt)
        value = target + (x + temp) * decay
        velocity = (velocity - omega * temp) * decay
        if abs(value - target) < 0.001 && abs(velocity) < 0.01 {
            value = target
            velocity = 0
        }
    }
}
