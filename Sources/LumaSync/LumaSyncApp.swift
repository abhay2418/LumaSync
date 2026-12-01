import Foundation
import AppKit
import SwiftUI

@main
struct LumaSyncMain {
    static func main() {
        // Quick CLI diagnostic modes: `LumaSync --probe` or `LumaSync --verify-write`
        if CommandLine.arguments.contains("--probe") {
            runDiagnosticProbe()
            return
        }
        if CommandLine.arguments.contains("--verify-write") {
            runWriteRoundTripTest()
            return
        }

        // Prevent duplicate menu bar instances
        let bundleID = Bundle.main.bundleIdentifier ?? "com.lumasync.app"
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if !running.isEmpty {
            fputs("LumaSync is already running (pid \(running.first!.processIdentifier)).\n", stderr)
            exit(0)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    private static func runDiagnosticProbe() {
        let builtIn = BuiltInBrightnessReader().readBrightness()
        let ddc = DDCController()
        let reading = ddc.readBrightnessSync()

        if let b = builtIn {
            print(String(format: "Built-in brightness: %.1f%% (%.4f)", b * 100.0, b))
        } else {
            print("Built-in brightness: unavailable (clamshell mode or no built-in display)")
        }

        if let r = reading {
            print("External DDC/CI luminance (VCP 0x10): \(r.current) / \(r.maximum)")
            exit(0)
        } else {
            print("External DDC/CI luminance: no response")
            exit(1)
        }
    }

    private static func runWriteRoundTripTest() {
        let ddc = DDCController()
        guard let initial = ddc.readBrightnessSync() else {
            print("FAIL: could not read initial DDC brightness")
            exit(1)
        }
        let testVal = initial.current > 1 ? initial.current - 1 : min(initial.current + 1, initial.maximum)
        print("Initial brightness: \(initial.current)/\(initial.maximum). Testing write -> \(testVal)...")
        guard ddc.setBrightnessSync(testVal) else {
            print("FAIL: DDC write \(testVal) failed")
            exit(1)
        }
        usleep(120_000)
        let afterTest = ddc.readBrightnessSync()
        print("Readback after test write: \(afterTest?.current ?? -1)/\(afterTest?.maximum ?? -1)")

        let restored = ddc.setBrightnessSync(initial.current)
        usleep(120_000)
        let afterRestore = ddc.readBrightnessSync()
        print("Restored to \(initial.current): ok=\(restored), readback=\(afterRestore?.current ?? -1)/\(afterRestore?.maximum ?? -1)")

        if afterTest?.current == testVal && afterRestore?.current == initial.current {
            print("PASS: DDC hardware brightness write + restore verified!")
            exit(0)
        } else {
            print("WARN: Write succeeded but readback differed")
            exit(2)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private let engine = SyncEngine()
    private var eventMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            button.action = #selector(handleStatusItemClick(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let hosting = NSHostingController(rootView: PopoverView(engine: engine))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting

        engine.onStatusBarNeedsUpdate = { [weak self] in
            self?.updateStatusItemAppearance()
        }

        engine.start()
        updateStatusItemAppearance()
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopOutsideClickMonitor()
        engine.stop()
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }
        if event.type == .rightMouseUp {
            showContextMenu(sender)
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            closePopover()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            startOutsideClickMonitor()
        }
    }

    private func closePopover() {
        popover.performClose(nil)
        stopOutsideClickMonitor()
    }

    func popoverDidClose(_ notification: Notification) {
        stopOutsideClickMonitor()
    }

    private func startOutsideClickMonitor() {
        stopOutsideClickMonitor()
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                if self?.popover.isShown == true {
                    self?.closePopover()
                }
            }
        }
    }

    private func stopOutsideClickMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    private func showContextMenu(_ sender: NSStatusBarButton) {
        closePopover()
        let menu = NSMenu()

        let syncTitle = engine.syncEnabled ? "Pause Auto-Sync" : "Resume Auto-Sync"
        let syncItem = NSMenuItem(title: syncTitle, action: #selector(toggleSyncFromMenu), keyEquivalent: "")
        syncItem.target = self
        menu.addItem(syncItem)

        let matchItem = NSMenuItem(title: "Match Current Brightness", action: #selector(matchFromMenu), keyEquivalent: "")
        matchItem.target = self
        matchItem.isEnabled = engine.builtInBrightness != nil && engine.connectionState.isConnected
        menu.addItem(matchItem)

        let reconnectItem = NSMenuItem(title: "Reconnect Monitor", action: #selector(reconnectFromMenu), keyEquivalent: "")
        reconnectItem.target = self
        menu.addItem(reconnectItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit LumaSync", action: #selector(quitFromMenu), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        sender.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func toggleSyncFromMenu() {
        engine.syncEnabled.toggle()
    }

    @objc private func matchFromMenu() {
        engine.matchCurrentBrightness()
    }

    @objc private func reconnectFromMenu() {
        engine.reconnect()
    }

    @objc private func quitFromMenu() {
        NSApplication.shared.terminate(nil)
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem.button else { return }

        let symbolName: String
        switch engine.connectionState {
        case .connected:
            symbolName = (engine.syncEnabled && !engine.manualOverrideActive) ? "sun.max.fill" : "sun.max"
        case .connecting:
            symbolName = "sun.dust"
        case .disconnected:
            symbolName = "exclamationmark.triangle"
        }

        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "LumaSync")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading

        if engine.showPercentInMenuBar && engine.connectionState.isConnected {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            let attrs: [NSAttributedString.Key: Any] = [.font: font]
            button.attributedTitle = NSAttributedString(string: " \(engine.externalPercent)%", attributes: attrs)
        } else {
            button.attributedTitle = NSAttributedString(string: "")
        }

        let macStr = engine.builtInPercent.map { "\($0)%" } ?? "inactive"
        let extStr = engine.connectionState.isConnected ? "\(engine.externalPercent)%" : "disconnected"
        button.toolTip = "LumaSync — MacBook: \(macStr) → \(engine.monitorName): \(extStr)"
    }
}
