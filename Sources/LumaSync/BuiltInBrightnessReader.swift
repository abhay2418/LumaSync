import Foundation
import CoreGraphics

/// Reads the live brightness (0.0...1.0) of the Mac's built-in display,
/// including automatic adjustments made by macOS's ambient light sensor.
final class BuiltInBrightnessReader: @unchecked Sendable {
    private typealias DSGetBrightnessFunc = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32

    private let getBrightnessSymbol: DSGetBrightnessFunc?

    init() {
        if let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
           let sym = dlsym(handle, "DisplayServicesGetBrightness") {
            self.getBrightnessSymbol = unsafeBitCast(sym, to: DSGetBrightnessFunc.self)
        } else {
            self.getBrightnessSymbol = nil
        }
    }

    /// Returns the online built-in display ID, or nil if running in clamshell mode (lid closed).
    func builtInDisplayID() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else {
            return nil
        }
        for i in 0..<Int(count) {
            if CGDisplayIsBuiltin(displays[i]) != 0 {
                return displays[i]
            }
        }
        return nil
    }

    /// Reads the current perceptual brightness in [0.0, 1.0].
    func readBrightness() -> Double? {
        guard let fn = getBrightnessSymbol,
              let displayID = builtInDisplayID() else {
            return nil
        }
        var value: Float = -1
        let status = fn(displayID, &value)
        guard status == 0, value.isFinite, value >= 0, value <= 1.05 else {
            return nil
        }
        return Double(min(max(value, 0), 1))
    }
}
