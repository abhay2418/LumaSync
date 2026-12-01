import Foundation
import AppKit
import CoreGraphics
import Combine

enum ConnectionState: Equatable {
    case connecting
    case connected
    case disconnected(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

@MainActor
final class SyncEngine: ObservableObject {
    // MARK: - Published UI State
    @Published var builtInBrightness: Double? = nil
    @Published var externalBrightness: Int = 50
    @Published var externalMax: Int = 100
    @Published var monitorName: String = "External Monitor"
    @Published var connectionState: ConnectionState = .connecting
    @Published var manualOverrideActive: Bool = false
    @Published var lastSyncedAt: Date? = nil
    @Published var statusNote: String? = nil

    @Published var syncEnabled: Bool {
        didSet {
            defaults.set(syncEnabled, forKey: Keys.syncEnabled)
            if syncEnabled {
                manualOverrideActive = false
                scheduleSync(immediate: true)
            }
            onStatusBarNeedsUpdate?()
        }
    }

    @Published var smoothTransitions: Bool {
        didSet {
            defaults.set(smoothTransitions, forKey: Keys.smoothTransitions)
        }
    }

    @Published var showPercentInMenuBar: Bool {
        didSet {
            defaults.set(showPercentInMenuBar, forKey: Keys.showPercentInMenuBar)
            onStatusBarNeedsUpdate?()
        }
    }

    @Published var mapping: BrightnessMapping {
        didSet {
            saveMapping()
            if syncEnabled && !manualOverrideActive {
                scheduleSync(immediate: true, allowSmooth: false)
            }
        }
    }

    @Published var launchAtLogin: Bool {
        didSet {
            let ok = LaunchAtLoginManager.setEnabled(launchAtLogin)
            if !ok {
                launchAtLogin = LaunchAtLoginManager.isEnabled
            }
        }
    }

    var onStatusBarNeedsUpdate: (() -> Void)?

    // MARK: - Private Services & Timers
    private let defaults = UserDefaults.standard
    private let builtInReader = BuiltInBrightnessReader()
    private let ddc = DDCController()

    private var pollTimer: Timer?
    private var debounceWorkItem: DispatchWorkItem?
    private var smoothTimer: Timer?
    private var wakeWorkItem: DispatchWorkItem?

    private var lastObservedBuiltIn: Double?
    private var lastWrittenHardwareValue: Int?
    private var smoothTargetValue: Int?
    private var hasInitializedCurve: Bool
    private var isUserDraggingSlider = false
    private var consecutiveReadFailures = 0

    private var workspaceObservers: [NSObjectProtocol] = []
    private var displayCallbackRegistered = false

    private enum Keys {
        static let syncEnabled = "LumaSync.syncEnabled"
        static let smoothTransitions = "LumaSync.smoothTransitions"
        static let showPercentInMenuBar = "LumaSync.showPercentInMenuBar"
        static let mappingData = "LumaSync.mappingData"
        static let hasInitializedCurve = "LumaSync.hasInitializedCurve"
    }

    init() {
        let defs = UserDefaults.standard
        self.syncEnabled = defs.object(forKey: Keys.syncEnabled) as? Bool ?? true
        self.smoothTransitions = defs.object(forKey: Keys.smoothTransitions) as? Bool ?? true
        self.showPercentInMenuBar = defs.object(forKey: Keys.showPercentInMenuBar) as? Bool ?? true
        self.hasInitializedCurve = defs.bool(forKey: Keys.hasInitializedCurve)
        self.launchAtLogin = LaunchAtLoginManager.isEnabled

        if let data = defs.data(forKey: Keys.mappingData),
           let decoded = try? JSONDecoder().decode(BrightnessMapping.self, from: data) {
            self.mapping = decoded
        } else {
            self.mapping = BrightnessMapping()
        }
    }

    func start() {
        refreshMonitorName()
        readBuiltInOnce()
        registerSystemNotifications()
        probeAndSync()
        startPolling()
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        smoothTimer?.invalidate()
        smoothTimer = nil
        debounceWorkItem?.cancel()
        wakeWorkItem?.cancel()

        for token in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()

        if displayCallbackRegistered {
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRemoveReconfigurationCallback(Self.displayReconfigCallback, refcon)
            displayCallbackRegistered = false
        }
    }

    // MARK: - Public Actions

    func reconnect() {
        connectionState = .connecting
        statusNote = "Probing monitor via DDC/CI..."
        ddc.invalidateCache()
        refreshMonitorName()
        probeAndSync()
    }

    func setManualExternalBrightness(_ value: Int, isDragging: Bool) {
        let clamped = min(max(value, 0), externalMax)
        isUserDraggingSlider = isDragging
        smoothTimer?.invalidate()
        smoothTimer = nil
        debounceWorkItem?.cancel()

        if syncEnabled {
            manualOverrideActive = true
        }

        externalBrightness = clamped
        onStatusBarNeedsUpdate?()

        guard connectionState.isConnected else { return }
        if lastWrittenHardwareValue != clamped {
            writeToMonitor(clamped)
        }
    }

    func endManualSliderDrag() {
        isUserDraggingSlider = false
    }

    /// Calibrates the mapping offset so the curve passes through the current
    /// (built-in brightness, external brightness) pair, and resumes syncing.
    func matchCurrentBrightness() {
        guard let mac = builtInBrightness else { return }
        let extPct = Double(externalBrightness) / Double(max(externalMax, 1)) * 100.0
        var updated = mapping
        updated.calibrateOffset(builtIn: mac, targetExternalPercent: extPct)
        manualOverrideActive = false
        mapping = updated
        if !syncEnabled {
            syncEnabled = true
        }
        statusNote = "Calibrated offset to \(Int(updated.offset.rounded()))%"
    }

    func resumeSync() {
        manualOverrideActive = false
        if !syncEnabled {
            syncEnabled = true
        } else {
            scheduleSync(immediate: true)
        }
        statusNote = nil
        onStatusBarNeedsUpdate?()
    }

    func applyPreset(_ preset: BrightnessMapping, name: String) {
        manualOverrideActive = false
        mapping = preset
        statusNote = "Applied '\(name)' preset"
    }

    func syncNow() {
        manualOverrideActive = false
        readBuiltInOnce()
        scheduleSync(immediate: true)
    }

    /// Computed target percentage for previewing the curve in the UI.
    var mappedTargetPercent: Int {
        guard let mac = builtInBrightness else { return externalBrightness }
        return Int(mapping.evaluatePercent(forBuiltIn: mac).rounded())
    }

    var externalPercent: Int {
        guard externalMax > 0 else { return externalBrightness }
        return Int((Double(externalBrightness) / Double(externalMax) * 100.0).rounded())
    }

    var builtInPercent: Int? {
        guard let mac = builtInBrightness else { return nil }
        return Int((mac * 100.0).rounded())
    }

    // MARK: - Polling & Syncing

    private func startPolling() {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollTick()
            }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func pollTick() {
        let previous = builtInBrightness
        let current = builtInReader.readBrightness()
        builtInBrightness = current

        guard let current else {
            if previous != nil {
                statusNote = "Built-in display inactive (clamshell mode) — manual control active"
            }
            return
        }

        if previous == nil && statusNote?.contains("clamshell") == true {
            statusNote = nil
        }

        // Detect meaningful brightness change from macOS ambient sensor or keyboard keys
        let delta = abs(current - (lastObservedBuiltIn ?? -1))
        if delta >= 0.004 {
            lastObservedBuiltIn = current
            if syncEnabled && !manualOverrideActive && !isUserDraggingSlider && connectionState.isConnected {
                scheduleSync(immediate: false)
            }
        }
    }

    private func readBuiltInOnce() {
        let current = builtInReader.readBrightness()
        builtInBrightness = current
        if let current {
            lastObservedBuiltIn = current
        }
    }

    private func probeAndSync() {
        connectionState = .connecting
        onStatusBarNeedsUpdate?()

        ddc.probeDisplay { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch result {
                case .success(let reading):
                    self.consecutiveReadFailures = 0
                    self.externalMax = max(reading.maximum, 1)
                    self.externalBrightness = reading.current
                    self.lastWrittenHardwareValue = reading.current
                    self.connectionState = .connected
                    self.statusNote = nil
                    self.refreshMonitorName()

                    // On very first run, calibrate the offset to match the user's current
                    // comfortable Acer brightness instead of suddenly jolting the screen.
                    if !self.hasInitializedCurve, let mac = self.builtInBrightness {
                        let extPct = Double(reading.current) / Double(max(reading.maximum, 1)) * 100.0
                        var initial = self.mapping
                        initial.calibrateOffset(builtIn: mac, targetExternalPercent: extPct)
                        self.hasInitializedCurve = true
                        self.defaults.set(true, forKey: Keys.hasInitializedCurve)
                        self.mapping = initial
                        self.statusNote = "Auto-calibrated to your current monitor brightness"
                    } else if self.syncEnabled && !self.manualOverrideActive {
                        self.scheduleSync(immediate: true)
                    }

                    self.onStatusBarNeedsUpdate?()

                case .failure(let error):
                    self.connectionState = .disconnected(error.localizedDescription)
                    self.onStatusBarNeedsUpdate?()
                }
            }
        }
    }

    private func scheduleSync(immediate: Bool, allowSmooth: Bool = true) {
        guard syncEnabled, !manualOverrideActive, !isUserDraggingSlider else { return }
        guard connectionState.isConnected, let mac = builtInBrightness else { return }

        let target = mapping.evaluateHardwareValue(forBuiltIn: mac, hardwareMax: externalMax)
        if target == lastWrittenHardwareValue {
            return
        }

        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.applyTargetBrightness(target, allowSmooth: allowSmooth)
            }
        }
        debounceWorkItem = work

        // Small debounce prevents rapid micro-writes when ambient light is fluctuating
        let delay: TimeInterval = immediate ? 0.02 : 0.28
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func applyTargetBrightness(_ target: Int, allowSmooth: Bool = true) {
        guard syncEnabled, !manualOverrideActive, !isUserDraggingSlider else { return }
        guard connectionState.isConnected else { return }

        let clamped = min(max(target, 0), externalMax)
        let current = lastWrittenHardwareValue ?? externalBrightness
        if clamped == current {
            return
        }

        let distance = abs(clamped - current)
        if !allowSmooth || !smoothTransitions || distance <= 2 {
            smoothTimer?.invalidate()
            smoothTimer = nil
            writeToMonitor(clamped)
            return
        }

        // Smoothly step in at most ~6 polite I2C updates so the monitor transitions
        // comfortably without spamming its controller or EEPROM.
        smoothTargetValue = clamped
        let stepSize = max(2, Int(ceil(Double(distance) / 6.0)))

        smoothTimer?.invalidate()
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] t in
            Task { @MainActor [weak self] in
                guard let self else {
                    t.invalidate()
                    return
                }
                guard let goal = self.smoothTargetValue,
                      self.syncEnabled,
                      !self.manualOverrideActive,
                      !self.isUserDraggingSlider,
                      self.connectionState.isConnected else {
                    t.invalidate()
                    self.smoothTimer = nil
                    return
                }

                let cur = self.lastWrittenHardwareValue ?? self.externalBrightness
                if cur == goal {
                    t.invalidate()
                    self.smoothTimer = nil
                    return
                }

                let next: Int
                if cur < goal {
                    next = min(cur + stepSize, goal)
                } else {
                    next = max(cur - stepSize, goal)
                }

                self.writeToMonitor(next)
                if next == goal {
                    t.invalidate()
                    self.smoothTimer = nil
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        smoothTimer = timer
        // Fire first step immediately
        timer.fire()
    }

    private func writeToMonitor(_ value: Int) {
        lastWrittenHardwareValue = value
        externalBrightness = value
        onStatusBarNeedsUpdate?()

        ddc.setBrightnessCoalesced(value) { [weak self] success in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if success {
                    self.consecutiveReadFailures = 0
                    self.lastSyncedAt = Date()
                } else {
                    self.consecutiveReadFailures += 1
                    if self.consecutiveReadFailures >= 3 {
                        self.connectionState = .disconnected("Lost DDC/CI connection. Click Reconnect.")
                        self.onStatusBarNeedsUpdate?()
                    }
                }
            }
        }
    }

    private func refreshMonitorName() {
        if let name = DDCController.detectExternalMonitorName() {
            monitorName = name
        } else {
            monitorName = "No External Display"
        }
    }

    private func saveMapping() {
        if let data = try? JSONEncoder().encode(mapping) {
            defaults.set(data, forKey: Keys.mappingData)
        }
    }

    // MARK: - Sleep/Wake & Hot-plug Handling

    private func registerSystemNotifications() {
        let nc = NSWorkspace.shared.notificationCenter
        let wakeHandler: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleReprobeAfterSystemEvent(delay: 2.5, reason: "Reconnecting after wake...")
            }
        }

        workspaceObservers.append(
            nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: wakeHandler)
        )
        workspaceObservers.append(
            nc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main, using: wakeHandler)
        )

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        if CGDisplayRegisterReconfigurationCallback(Self.displayReconfigCallback, refcon) == .success {
            displayCallbackRegistered = true
        }
    }

    private static let displayReconfigCallback: CGDisplayReconfigurationCallBack = { _, flags, userInfo in
        guard let userInfo else { return }
        let relevant: CGDisplayChangeSummaryFlags = [.addFlag, .removeFlag, .enabledFlag, .disabledFlag]
        guard !flags.intersection(relevant).isEmpty else { return }

        let engine = Unmanaged<SyncEngine>.fromOpaque(userInfo).takeUnretainedValue()
        Task { @MainActor in
            engine.scheduleReprobeAfterSystemEvent(delay: 1.8, reason: "Display configuration changed...")
        }
    }

    private func scheduleReprobeAfterSystemEvent(delay: TimeInterval, reason: String) {
        wakeWorkItem?.cancel()
        ddc.invalidateCache()
        statusNote = reason

        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshMonitorName()
                self.readBuiltInOnce()
                self.probeAndSync()
            }
        }
        wakeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}
