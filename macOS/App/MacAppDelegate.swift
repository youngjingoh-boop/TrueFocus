import AppKit
import Foundation
import TrueFocusKit
import UserNotifications

@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var zoomKeys: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // ⌘= zooms in too (the menu item's ⌘+ needs Shift on most keyboards), like a browser.
        zoomKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard modifiers == .command, event.charactersIgnoringModifiers == "=" else { return event }
            TFZoom.shared.step(1)
            return nil
        }
        let controller = FocusController.shared
        // A scratch run only shows the app: no blocking, bridge, hotkeys or sync.
        guard !FocusController.isScratch else { return }
        controller.register(DistractionGuard.shared)
        controller.register(ScrollWatch.shared)
        controller.register(MacNudger.shared)
        controller.register(DriftGuard.shared)
        controller.register(FocusModeBridge.shared)
        controller.register(AudioDirector.shared)

        ExtensionBridgeServer.shared.start()
        HotKeys.shared.register()

        UNUserNotificationCenter.current().delegate = self
        MacNudger.shared.requestAuthorization()

        controller.appBecameActive()
        SyncService.shared.start()
        LoginItem.enableOnFirstLaunch()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        FocusController.shared.appBecameActive()
        guard !FocusController.isScratch else { return }
        Task { await SyncService.shared.syncNow() }
    }

    /// Clicking the Dock icon with no window open brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { WindowOpener.shared.openMain() }
        return true
    }

    /// Closing the window keeps TrueFocus alive in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeys.shared.unregister()
        ExtensionBridgeServer.shared.stop()
        DriftGuard.shared.flush()
    }

    // MARK: Notifications

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        await MainActor.run {
            WindowOpener.shared.openMain()
        }
    }
}
