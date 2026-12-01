import Foundation

/// Tunable transfer curve that maps built-in Mac brightness (0.0...1.0)
/// to an external monitor's hardware DDC brightness (0...maxValue).
struct BrightnessMapping: Codable, Equatable, Sendable {
    /// Minimum external brightness percentage (0...95)
    var minBrightness: Double = 10.0
    /// Maximum external brightness percentage (5...100)
    var maxBrightness: Double = 100.0
    /// Additive offset percentage (-40...+40)
    var offset: Double = 0.0
    /// Curve exponent (0.4...2.5). < 1 boosts midtones, > 1 dims midtones.
    var gamma: Double = 1.0

    static let linear = BrightnessMapping(minBrightness: 0, maxBrightness: 100, offset: 0, gamma: 1.0)
    static let balanced = BrightnessMapping(minBrightness: 10, maxBrightness: 100, offset: 10, gamma: 0.9)
    static let softNight = BrightnessMapping(minBrightness: 5, maxBrightness: 75, offset: -5, gamma: 1.25)

    /// Evaluates the mapped external brightness percentage in [0, 100].
    func evaluatePercent(forBuiltIn builtIn: Double) -> Double {
        let clampedIn = min(max(builtIn, 0.0), 1.0)
        let safeGamma = min(max(gamma, 0.4), 2.5)
        let low = min(max(minBrightness, 0.0), 95.0)
        let high = min(max(maxBrightness, low + 5.0), 100.0)

        let curved = pow(clampedIn, safeGamma)
        let ranged = low + curved * (high - low)
        let shifted = ranged + offset
        return min(max(shifted, low), high)
    }

    /// Evaluates the integer hardware value scaled to the monitor's DDC max (typically 100).
    func evaluateHardwareValue(forBuiltIn builtIn: Double, hardwareMax: Int = 100) -> Int {
        let pct = evaluatePercent(forBuiltIn: builtIn)
        let scaled = (pct / 100.0) * Double(max(hardwareMax, 1))
        return min(max(Int(scaled.rounded()), 0), hardwareMax)
    }

    /// Adjusts `offset` so that the curve passes through `(builtIn, targetExternalPercent)`.
    mutating func calibrateOffset(builtIn: Double, targetExternalPercent: Double) {
        let clampedIn = min(max(builtIn, 0.0), 1.0)
        let safeGamma = min(max(gamma, 0.4), 2.5)
        let low = min(max(minBrightness, 0.0), 95.0)
        let high = min(max(maxBrightness, low + 5.0), 100.0)

        let base = low + pow(clampedIn, safeGamma) * (high - low)
        let neededOffset = targetExternalPercent - base
        self.offset = min(max(neededOffset.rounded(), -40.0), 40.0)

        // Expand bounds gently if the target sits outside [minBrightness, maxBrightness]
        if targetExternalPercent < minBrightness {
            self.minBrightness = max(0, floor(targetExternalPercent))
        }
        if targetExternalPercent > maxBrightness {
            self.maxBrightness = min(100, ceil(targetExternalPercent))
        }
    }
}
