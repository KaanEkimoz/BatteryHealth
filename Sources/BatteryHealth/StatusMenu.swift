import AppKit
import BatteryKit

/// Right-click (or Control-click) on the menu bar icon shows a short menu
/// with the common switches, Settings and Quit. A left click still opens the
/// panel. MenuBarExtra has no API for this, so the click is caught on the
/// status bar window before SwiftUI sees it.
@MainActor
final class StatusMenu: NSObject {
    static let shared = StatusMenu()
    private weak var model: AppModel?
    private var monitor: Any?
    private weak var statusButton: NSView?

    func attach(_ model: AppModel) {
        self.model = model
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
            MainActor.assumeIsolated { StatusMenu.shared.handle(event) }
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let window = event.window,
              String(describing: type(of: window)).contains("NSStatusBarWindow"),
              let view = window.contentView else { return event }
        statusButton = view
        let wantsMenu = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        guard wantsMenu, let model else { return event }
        NSMenu.popUpContextMenu(makeMenu(model), with: event, for: view)
        return nil
    }

    /// Opens the panel as if the icon had been clicked.
    private func openPanel() {
        // macOS 27: the button has no action; clicks reach MenuBarExtra as an
        // "expanded interface" request on the status item, so ask for one.
        let request = NSSelectorFromString("_requestExpandedInterfaceSession")
        let windows = NSApp.windows.filter { String(describing: type(of: $0)).contains("NSStatusBarWindow") }
        for w in windows where w.responds(to: NSSelectorFromString("statusItem")) {
            if let item = w.value(forKey: "statusItem") as? NSStatusItem, item.button != nil, item.responds(to: request) {
                item.perform(request)
                return
            }
        }
        guard let view = statusButton ?? statusBarContentView() else { return }
        Self.firstButton(in: view)?.performClick(nil)
    }

    /// The status bar button; on macOS 27 it sits a level deeper than before.
    static func firstButton(in view: NSView) -> NSButton? {
        if let b = view as? NSButton { return b }
        for s in view.subviews { if let b = firstButton(in: s) { return b } }
        return nil
    }

    private func statusBarContentView() -> NSView? {
        NSApp.windows.first { String(describing: type(of: $0)).contains("NSStatusBarWindow") }?.contentView
    }

    private func makeMenu(_ model: AppModel) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let c = model.config
        let b = model.battery
        let onAC = b?.externalConnected == true
        let ready = model.daemon != nil

        if let b {
            let header = NSMenuItem(title: L("Battery \(pct(b.percent))"), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(.separator())
        }

        let limit = model.effectiveLimit
        if model.macOSManaged {
            // macOS 27: the limit lives in System Settings.
            let title = L("Charge Limit") + ": " + (limit.map(pct) ?? L("Off"))
            menu.addItem(ClosureItem(title + "…", enabled: ready) { model.openBatterySettings() })
        } else {
            let limitItem = NSMenuItem(title: L("Charge Limit"), action: nil, keyEquivalent: "")
            let limits = NSMenu()
            limits.autoenablesItems = false
            limits.addItem(ClosureItem(L("Off"), checked: !c.limitEnabled) {
                model.update { $0.limitEnabled = false }
            })
            limits.addItem(.separator())
            for v in stride(from: ChargeConfig.limitRange.lowerBound, through: ChargeConfig.limitRange.upperBound, by: 5) {
                limits.addItem(ClosureItem(pct(v), checked: c.limitEnabled && c.upperLimit == v) {
                    model.update { $0.limitEnabled = true; $0.upperLimit = v }
                })
            }
            limitItem.submenu = limits
            limitItem.isEnabled = ready
            menu.addItem(limitItem)

            menu.addItem(ClosureItem(L("Top Up to \(pct(100)) Once"), checked: c.topUpToFull,
                                     enabled: ready && onAC && limit != nil) {
                model.update { $0.topUpToFull.toggle(); if $0.topUpToFull { $0.dischargeToLimit = false } }
            })
        }
        if let limit {
            menu.addItem(ClosureItem(L("Discharge to \(pct(limit))"), checked: c.dischargeToLimit,
                                     enabled: ready && onAC && (b?.percent ?? 0) > limit && model.daemon?.adapterKey != nil) {
                model.update { $0.dischargeToLimit.toggle(); if $0.dischargeToLimit { $0.topUpToFull = false } }
            })
        }
        if !model.macOSManaged {
            menu.addItem(ClosureItem(L("Heat Guard"), checked: c.heatProtection, enabled: ready) {
                model.update { $0.heatProtection.toggle() }
            })
        }
        menu.addItem(ClosureItem(L("MagSafe LED Shows Limit"), checked: c.controlMagSafeLED, enabled: ready) {
            model.update { $0.controlMagSafeLED.toggle() }
        })

        menu.addItem(.separator())
        menu.addItem(ClosureItem(L("Open at Login"), checked: model.launchAtLogin) {
            model.setLaunchAtLogin(!model.launchAtLogin)
        })
        if Updater.shared.isAvailable {
            menu.addItem(ClosureItem(L("Check for Updates…"), enabled: Updater.shared.canCheck) {
                Updater.shared.checkForUpdates()
            })
        }
        menu.addItem(ClosureItem(L("Settings…")) { [weak self] in
            model.pendingSettings = true
            self?.openPanel()
        })
        menu.addItem(ClosureItem(L("Report a Problem…")) {
            Feedback.open(.problem, model: model)
        })

        menu.addItem(.separator())
        menu.addItem(ClosureItem(L("Quit Battery Health"), key: "q") {
            NSApplication.shared.terminate(nil)
        })
        return menu
    }
}

/// A menu item that runs a closure.
private final class ClosureItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, checked: Bool = false, enabled: Bool = true, key: String = "", action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        state = checked ? .on : .off
        isEnabled = enabled
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}
