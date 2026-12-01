import Foundation

/// Manages a user LaunchAgent plist so LumaSync starts automatically at login
/// without requiring notarization for local ad-hoc signed builds.
enum LaunchAtLoginManager {
    static let label = "com.lumasync.app"

    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func currentExecutablePath() -> String {
        // Prefer the installed /Applications copy if we are running inside it,
        // otherwise use the currently executing binary path.
        if let execPath = Bundle.main.executablePath, !execPath.isEmpty {
            return execPath
        }
        return CommandLine.arguments[0]
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        let fm = FileManager.default
        if enabled {
            let dir = plistURL.deletingLastPathComponent()
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let plist: [String: Any] = [
                    "Label": label,
                    "ProgramArguments": [currentExecutablePath()],
                    "RunAtLoad": true,
                    "KeepAlive": false,
                    "ProcessType": "Interactive"
                ]
                let data = try PropertyListSerialization.data(
                    fromPropertyList: plist,
                    format: .xml,
                    options: 0
                )
                try data.write(to: plistURL, options: .atomic)
                return true
            } catch {
                return false
            }
        } else {
            guard fm.fileExists(atPath: plistURL.path) else { return true }
            do {
                try fm.removeItem(at: plistURL)
                return true
            } catch {
                return false
            }
        }
    }
}
