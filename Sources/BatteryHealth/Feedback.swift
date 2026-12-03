import AppKit
import BatteryKit

/// Bug reports and feature requests go to GitHub issues: the app opens a
/// prefilled "new issue" page and the user reviews it before submitting.
/// Nothing leaves the Mac until they press Submit on GitHub.
@MainActor
enum Feedback {
    enum Kind { case problem, idea }

    static let repo = "https://github.com/KaanEkimoz/BatteryHealth"
    static let logPath = "/var/log/batteryhealthd.log"

    static func open(_ kind: Kind, model: AppModel) {
        // GitHub rejects very long URLs, so fewer log lines if the body is too big.
        for logLines in [20, 8, 0] {
            if let url = issueURL(kind, model: model, logLines: logLines), url.absoluteString.count <= 7000 {
                NSWorkspace.shared.open(url)
                return
            }
        }
    }

    /// Debug aid: `BatteryHealth --feedback-url problem|idea` prints the URL.
    static func printURL(_ kind: Kind, model: AppModel) {
        for logLines in [20, 8, 0] {
            if let url = issueURL(kind, model: model, logLines: logLines), url.absoluteString.count <= 7000 {
                print(url.absoluteString)
                return
            }
        }
    }

    private static func issueURL(_ kind: Kind, model: AppModel, logLines: Int) -> URL? {
        let body: String
        let label: String
        switch kind {
        case .problem:
            label = "bug"
            body = """
            **What happened?**


            **What did you expect instead?**


            <details><summary>Diagnostics</summary>

            ```
            \(diagnostics(model: model, logLines: logLines))
            ```
            </details>
            """
        case .idea:
            label = "enhancement"
            body = """
            **What would you like Battery Health to do?**


            **Why would it help you?**


            ---
            \(summaryLine(model: model))
            """
        }
        var c = URLComponents(string: "\(repo)/issues/new")
        c?.queryItems = [URLQueryItem(name: "labels", value: label), URLQueryItem(name: "body", value: body)]
        return c?.url
    }

    /// Full report for pasting anywhere (email, chat).
    static func copyDiagnostics(model: AppModel) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(diagnostics(model: model, logLines: 60), forType: .string)
    }

    static func summaryLine(model: AppModel) -> String {
        "Battery Health \(appVersion) · macOS \(osVersion) · \(macModel)"
    }

    static func diagnostics(model: AppModel, logLines: Int) -> String {
        var lines = [
            "App:      Battery Health \(appVersion) (\(appBuild))",
            "macOS:    \(osVersion)",
            "Mac:      \(macModel)",
            "Language: \(Bundle.main.preferredLocalizations.first ?? "?")",
        ]
        let c = model.config
        lines.append("Config:   limit \(c.limitEnabled ? "\(c.upperLimit)%" : "off")\(c.holdsAtLimit ? " (hold)" : ""), "
                     + "heat \(c.heatProtection ? "\(Int(c.heatLimitC))°C" : "off"), topUp \(c.topUpToFull), "
                     + "discharge \(c.dischargeToLimit), LED \(c.controlMagSafeLED)")
        if let b = model.battery {
            lines.append("Battery:  \(b.percent)% (gauge \(b.gaugePercent.map(String.init) ?? "?")%), "
                         + "\(b.isCharging ? "charging" : "not charging"), \(b.externalConnected ? "on AC" : "on battery"), "
                         + "\(b.cycleCount) cycles, \(String(format: "%.1f", b.temperatureC))°C")
            lines.append("Power:    charger \(b.adapterWatts.map { "\($0) W" } ?? "?"), "
                         + String(format: "in %.1f W, battery %+.1f W, system %.1f W", b.adapterInW, b.batteryW, b.systemLoadW))
        }
        if let limit = model.macOSLimit { lines.append("macOS limit: \(limit)% (conflicts with Battery Health)") }
        if let d = model.daemon {
            let range = d.firmwareRange.map { "\($0.active ? "active" : "off") \($0.lower)–\($0.upper)%" } ?? "n/a"
            lines.append("Service:  v\(d.daemonVersion)\(model.needsDaemonUpdate ? " (update available)" : ""), "
                         + "\(d.backend.rawValue), range \(range), heat hold \(d.heatHold)")
            lines.append("State:    \(d.state)")
            if let e = d.lastError { lines.append("Error:    \(e)") }
        } else {
            lines.append("Service:  \(model.installed ? "not responding" : "not set up")")
            if let e = model.daemonError { lines.append("Error:    \(e)") }
        }
        if logLines > 0, let log = try? String(contentsOfFile: logPath, encoding: .utf8) {
            lines.append("")
            lines.append("Last \(logLines) log lines:")
            lines.append(contentsOf: log.split(separator: "\n").suffix(logLines).map(String.init))
        }
        return lines.joined(separator: "\n")
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
    private static var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }
    private static var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
    private static var macModel: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }
}
