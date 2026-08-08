import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let prefs = Preferences.shared
    private let settingsWindow = SettingsWindowController()
    private var overlayController: OverlayController?
    private var statusMenu: StatusMenuController?
    private var hotKeys: HotKeyManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only — no Dock icon, no app switcher entry.
        NSApp.setActivationPolicy(.accessory)

        overlayController = OverlayController(prefs: prefs)
        statusMenu = StatusMenuController(prefs: prefs, settingsWindow: settingsWindow)
        registerHotKeys()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func registerHotKeys() {
        let manager = HotKeyManager()

        manager.register(.optionCommand(kVK_ANSI_R)) { [weak self] in
            self?.prefs.enabled.toggle()
        }
        manager.register(.optionCommand(kVK_ANSI_L)) { [weak self] in
            self?.prefs.toggleLock()
        }
        manager.register(.optionCommand(kVK_ANSI_M)) { [weak self] in
            self?.prefs.cycleMode()
        }
        manager.register(.optionCommand(kVK_ANSI_D)) { [weak self] in
            self?.prefs.dimEnabled.toggle()
        }

        // Fine positioning while locked.
        let nudges: [(Int, CGFloat, CGFloat)] = [
            (kVK_UpArrow, 0, 1),
            (kVK_DownArrow, 0, -1),
            (kVK_LeftArrow, -1, 0),
            (kVK_RightArrow, 1, 0),
        ]
        for (keyCode, dx, dy) in nudges {
            manager.register(.optionCommand(keyCode)) { [weak self] in
                self?.overlayController?.nudge(dx: dx, dy: dy)
            }
            manager.register(.optionCommandShift(keyCode)) { [weak self] in
                self?.overlayController?.nudge(dx: dx * 10, dy: dy * 10)
            }
        }

        hotKeys = manager
    }
}
