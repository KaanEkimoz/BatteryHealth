import AppKit
import os

/// Keeps the menu bar on screen while the panel is open. In a full-screen
/// space macOS hides the menu bar as soon as the pointer leaves it, which
/// otherwise leaves the panel floating under an empty strip.
@MainActor
final class MenuBarKeeper {
    static let shared = MenuBarKeeper()
    private let log = Logger(subsystem: "com.kaanusta.batteryhealth", category: "menubar")
    private var observers: [NSObjectProtocol] = []
    private var holding = false

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SetOverride = @convention(c) (Int32, CGDirectDisplayID, Bool) -> Int32
    private let mainConnection: MainConnection?
    private let setOverride: SetOverride?

    private init() {
        let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        mainConnection = dlsym(sky, "SLSMainConnectionID").map { unsafeBitCast($0, to: MainConnection.self) }
        setOverride = dlsym(sky, "SLSSetMenuBarVisibilityOverrideOnDisplay").map { unsafeBitCast($0, to: SetOverride.self) }
    }

    func start() {
        let nc = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification,
                     NSWindow.willCloseNotification, NSWindow.didResignKeyNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { MenuBarKeeper.shared.update() }
            })
        }
    }

    private func panelWindow() -> NSWindow? {
        NSApp.windows.first { String(describing: type(of: $0)).contains("MenuBarExtra") && $0.isVisible }
    }

    private func update() {
        let open = panelWindow() != nil
        guard open != holding else { return }
        holding = open
        apply(open)
    }

    private func apply(_ visible: Bool) {
        guard let cid = mainConnection?(), let setOverride else { return }
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { continue }
            let err = setOverride(cid, id, visible)
            log.notice("menu bar override \(visible) on \(id): \(err) active=\(NSApp.isActive)")
        }
    }
}
