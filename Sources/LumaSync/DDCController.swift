import Foundation
import AppKit
import CoreGraphics
import IOKit

struct DDCReading: Sendable, Equatable {
    let current: Int
    let maximum: Int
}

struct ExternalDisplayInfo: Sendable, Equatable {
    let name: String
    let isConnected: Bool
    let ddcSupported: Bool
    let hardwareMax: Int
}

/// Thread-safe Apple Silicon DDC/CI controller built on IOKit's IOAVService.
/// All I2C operations are serialized on a dedicated utility queue to avoid bus contention.
final class DDCController: @unchecked Sendable {
    private typealias IOAVServiceCreateWithServiceFunc = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<AnyObject>?
    private typealias IOAVServiceReadI2CFunc = @convention(c) (AnyObject, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private typealias IOAVServiceWriteI2CFunc = @convention(c) (AnyObject, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let vcpLuminance: UInt8 = 0x10
    private static let ddcChipAddress: UInt32 = 0x37
    private static let ddcDataAddress: UInt32 = 0x51

    private let queue = DispatchQueue(label: "com.lumasync.ddc", qos: .utility)

    private let createAVService: IOAVServiceCreateWithServiceFunc?
    private let readI2C: IOAVServiceReadI2CFunc?
    private let writeI2C: IOAVServiceWriteI2CFunc?

    private var cachedAVService: AnyObject?
    private var lastWriteTime: Date = .distantPast
    private var pendingTarget: Int?
    private var writeScheduled = false

    init() {
        if let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
           let createSym = dlsym(iokit, "IOAVServiceCreateWithService"),
           let readSym = dlsym(iokit, "IOAVServiceReadI2C"),
           let writeSym = dlsym(iokit, "IOAVServiceWriteI2C") {
            self.createAVService = unsafeBitCast(createSym, to: IOAVServiceCreateWithServiceFunc.self)
            self.readI2C = unsafeBitCast(readSym, to: IOAVServiceReadI2CFunc.self)
            self.writeI2C = unsafeBitCast(writeSym, to: IOAVServiceWriteI2CFunc.self)
        } else {
            self.createAVService = nil
            self.readI2C = nil
            self.writeI2C = nil
        }
    }

    /// Re-discovers the external display's IOAVService and reads its current hardware brightness.
    func probeDisplay(completion: @escaping @Sendable (Result<DDCReading, Error>) -> Void) {
        queue.async {
            self.cachedAVService = self.findExternalAVService()
            guard let service = self.cachedAVService else {
                completion(.failure(DDCError.noExternalService))
                return
            }
            if let reading = self.getVCP(service: service, code: Self.vcpLuminance) {
                completion(.success(reading))
            } else {
                completion(.failure(DDCError.ddcReadFailed))
            }
        }
    }

    /// Reads the current hardware brightness using the cached service (or re-discovers if needed).
    func readBrightness(completion: @escaping @Sendable (Result<DDCReading, Error>) -> Void) {
        queue.async {
            if self.cachedAVService == nil {
                self.cachedAVService = self.findExternalAVService()
            }
            guard let service = self.cachedAVService else {
                completion(.failure(DDCError.noExternalService))
                return
            }
            if let reading = self.getVCP(service: service, code: Self.vcpLuminance) {
                completion(.success(reading))
            } else {
                // Retry once after re-acquiring the IOAVService handle (e.g. after sleep/wake)
                self.cachedAVService = self.findExternalAVService()
                if let refreshed = self.cachedAVService,
                   let reading = self.getVCP(service: refreshed, code: Self.vcpLuminance) {
                    completion(.success(reading))
                } else {
                    completion(.failure(DDCError.ddcReadFailed))
                }
            }
        }
    }

    /// Schedules a coalesced hardware brightness write.
    /// Rapid updates collapse into the latest target value to keep the monitor responsive and protect EEPROM longevity.
    func setBrightnessCoalesced(_ value: Int, completion: (@Sendable (Bool) -> Void)? = nil) {
        queue.async {
            self.pendingTarget = value
            guard !self.writeScheduled else { return }
            self.writeScheduled = true

            let minInterval: TimeInterval = 0.08
            let elapsed = Date().timeIntervalSince(self.lastWriteTime)
            let delay = max(0, minInterval - elapsed)

            self.queue.asyncAfter(deadline: .now() + delay) {
                self.writeScheduled = false
                guard let target = self.pendingTarget else { return }
                self.pendingTarget = nil
                let ok = self.performWriteBrightness(target)
                self.lastWriteTime = Date()
                completion?(ok)
            }
        }
    }

    /// Synchronous helper for CLI self-test or direct writes.
    func setBrightnessSync(_ value: Int) -> Bool {
        queue.sync {
            let ok = self.performWriteBrightness(value)
            self.lastWriteTime = Date()
            return ok
        }
    }

    func readBrightnessSync() -> DDCReading? {
        queue.sync {
            if self.cachedAVService == nil {
                self.cachedAVService = self.findExternalAVService()
            }
            guard let service = self.cachedAVService else { return nil }
            return self.getVCP(service: service, code: Self.vcpLuminance)
        }
    }

    func invalidateCache() {
        queue.async {
            self.cachedAVService = nil
        }
    }

    // MARK: - Private IOKit & DDC/CI implementation

    private func performWriteBrightness(_ value: Int) -> Bool {
        if cachedAVService == nil {
            cachedAVService = findExternalAVService()
        }
        guard let service = cachedAVService else { return false }

        if setVCP(service: service, code: Self.vcpLuminance, value: UInt16(clamping: value)) {
            return true
        }

        // Re-acquire service once in case monitor woke or reconnected
        cachedAVService = findExternalAVService()
        guard let refreshed = cachedAVService else { return false }
        return setVCP(service: refreshed, code: Self.vcpLuminance, value: UInt16(clamping: value))
    }

    private func findExternalAVService() -> AnyObject? {
        guard let createAV = createAVService else { return nil }

        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iter) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iter) }

        var fallback: AnyObject?
        var service = IOIteratorNext(iter)
        while service != 0 {
            let currentService = service
            service = IOIteratorNext(iter)
            defer { IOObjectRelease(currentService) }

            let location = IORegistryEntryCreateCFProperty(
                currentService,
                "Location" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? String

            if location == "External",
               let av = createAV(kCFAllocatorDefault, currentService)?.takeRetainedValue() {
                // Prefer the first external service that actually responds to DDC
                if getVCP(service: av, code: Self.vcpLuminance, attempts: 1) != nil {
                    if service != 0 { IOObjectRelease(service) }
                    return av
                }
                if fallback == nil {
                    fallback = av
                }
            }
        }
        return fallback
    }

    private func getVCP(service: AnyObject, code: UInt8, attempts: Int = 3) -> DDCReading? {
        guard let write = writeI2C, let read = readI2C else { return nil }

        var packet: [UInt8] = [0x82, 0x01, code, 0x00]
        var checksum: UInt8 = 0x6E ^ 0x51
        for i in 0..<3 { checksum ^= packet[i] }
        packet[3] = checksum

        for attempt in 0..<attempts {
            if attempt > 0 {
                usleep(45_000)
            }
            // Apple Silicon IOAVService I2C-over-DP-AUX requires sending the write frame twice
            // with a short gap so the monitor's DDC controller latches the request reliably.
            var writeOK = false
            for _ in 0..<2 {
                let wkr = write(service, Self.ddcChipAddress, Self.ddcDataAddress, &packet, UInt32(packet.count))
                if wkr == KERN_SUCCESS { writeOK = true }
                usleep(10_000)
            }
            guard writeOK else { continue }

            usleep(45_000)

            var reply = [UInt8](repeating: 0, count: 12)
            let rkr = read(service, Self.ddcChipAddress, 0x00, &reply, UInt32(reply.count))
            guard rkr == KERN_SUCCESS else { continue }

            // Validate VCP feature reply header and checksum
            guard reply[0] == 0x6E,
                  reply[2] == 0x02,
                  reply[3] == 0x00,
                  reply[4] == code else {
                continue
            }

            var expectedChecksum: UInt8 = 0x50
            for i in 0..<10 { expectedChecksum ^= reply[i] }
            guard expectedChecksum == reply[10] else {
                continue
            }

            let maximum = (Int(reply[6]) << 8) | Int(reply[7])
            let current = (Int(reply[8]) << 8) | Int(reply[9])
            guard maximum > 0, current <= maximum else { continue }
            return DDCReading(current: current, maximum: maximum)
        }
        return nil
    }

    private func setVCP(service: AnyObject, code: UInt8, value: UInt16, attempts: Int = 3) -> Bool {
        guard let write = writeI2C else { return false }

        let hi = UInt8((value >> 8) & 0xFF)
        let lo = UInt8(value & 0xFF)
        var packet: [UInt8] = [0x84, 0x03, code, hi, lo, 0x00]
        var checksum: UInt8 = 0x6E ^ 0x51
        for i in 0..<5 { checksum ^= packet[i] }
        packet[5] = checksum

        for attempt in 0..<attempts {
            if attempt > 0 {
                usleep(35_000)
            }
            var successCount = 0
            for _ in 0..<2 {
                let wkr = write(service, Self.ddcChipAddress, Self.ddcDataAddress, &packet, UInt32(packet.count))
                if wkr == KERN_SUCCESS { successCount += 1 }
                usleep(10_000)
            }
            if successCount > 0 {
                usleep(20_000)
                return true
            }
        }
        return false
    }

    @MainActor
    static func detectExternalMonitorName() -> String? {
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                let did = CGDirectDisplayID(num.uint32Value)
                if CGDisplayIsBuiltin(did) == 0 {
                    return screen.localizedName
                }
            }
        }
        return nil
    }
}

enum DDCError: LocalizedError {
    case noExternalService
    case ddcReadFailed

    var errorDescription: String? {
        switch self {
        case .noExternalService:
            return "No external DisplayPort/USB-C monitor found."
        case .ddcReadFailed:
            return "Monitor did not respond to DDC/CI. Check that DDC/CI is enabled in its on-screen menu."
        }
    }
}
