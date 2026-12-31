import Foundation
import BatteryKit

/// Installs / removes the root daemon with a single macOS admin prompt.
enum Installer {
    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: BatteryHealthIDs.daemonPath) &&
            (FileManager.default.fileExists(atPath: BatteryHealthIDs.plistPath) ||
                FileManager.default.fileExists(atPath: BatteryHealthIDs.legacyPlistPath))
    }

    private static func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Stops the service under its current and its pre-1.6 label, and waits until
    /// launchd has let go of it: starting it again too early fails.
    private static let stopService = """
        for l in \(BatteryHealthIDs.legacyDaemonLabel) \(BatteryHealthIDs.daemonLabel); do
          launchctl bootout system/$l 2>/dev/null || true
          for i in 1 2 3 4 5 6 7 8 9 10; do
            launchctl print system/$l >/dev/null 2>&1 || break
            sleep 0.5
          done
        done
        rm -f \(q(BatteryHealthIDs.legacyPlistPath))
        """

    static func install() -> String? {
        guard let res = Bundle.main.resourcePath else { return "No app bundle" }
        let daemon = res + "/batteryhealthd"
        let plist = res + "/\(BatteryHealthIDs.daemonLabel).plist"
        guard FileManager.default.fileExists(atPath: daemon), FileManager.default.fileExists(atPath: plist) else {
            return "Daemon files are missing from the app bundle – build with scripts/build.sh"
        }
        let script = """
        set -e
        \(stopService)
        install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
        install -o root -g wheel -m 755 \(q(daemon)) \(q(BatteryHealthIDs.daemonPath))
        install -o root -g wheel -m 644 \(q(plist)) \(q(BatteryHealthIDs.plistPath))
        install -d -o root -g wheel -m 755 \(q(BatteryHealthIDs.configDir))
        launchctl bootstrap system \(q(BatteryHealthIDs.plistPath))
        """
        return runAsAdmin(script, prompt: L("Battery Health wants to set up charge control."))
    }

    static func uninstall() -> String? {
        let script = """
        \(q(BatteryHealthIDs.daemonPath)) reset >/dev/null 2>&1 || true
        \(stopService)
        rm -f \(q(BatteryHealthIDs.plistPath)) \(q(BatteryHealthIDs.daemonPath))
        """
        return runAsAdmin(script, prompt: L("Battery Health wants to remove charge control."))
    }

    private static func runAsAdmin(_ shell: String, prompt: String) -> String? {
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges with prompt \"\(prompt)\""
        var err: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&err)
        if let err {
            if (err[NSAppleScript.errorNumber] as? Int) == -128 { return L("Cancelled") }
            return err[NSAppleScript.errorMessage] as? String ?? "Admin script failed"
        }
        return nil
    }
}
