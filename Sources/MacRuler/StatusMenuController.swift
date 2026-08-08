import AppKit
import Combine
import ServiceManagement

/// The menu bar item and its menu. Rebuilt lazily each time it opens so
/// checkmarks always reflect current preferences.
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let prefs: Preferences
    private let settingsWindow: SettingsWindowController
    private var statusItem: NSStatusItem?

    init(prefs: Preferences, settingsWindow: SettingsWindowController) {
        self.prefs = prefs
        self.settingsWindow = settingsWindow
        super.init()
        install()
    }

    private func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "ruler", accessibilityDescription: "Mac Ruler")
        item.button?.image?.isTemplate = true

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // No key equivalents on the toggles: a menu key equivalent only fires while
        // the menu is open, and showing "⌘R" here would misrepresent the real
        // system-wide ⌥⌘R hotkey.
        menu.addItem(check("Show Ruler", isOn: prefs.enabled, key: "", action: #selector(toggleEnabled)))
        menu.addItem(check("Dim Outside Guide", isOn: prefs.dimEnabled, key: "", action: #selector(toggleDim)))
        menu.addItem(.separator())

        let shapeItem = NSMenuItem(title: "Shape", action: nil, keyEquivalent: "")
        let shapeMenu = NSMenu()
        for mode in RulerMode.allCases {
            let entry = NSMenuItem(title: mode.title, action: #selector(selectMode(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = mode.rawValue
            entry.state = (prefs.mode == mode) ? .on : .off
            shapeMenu.addItem(entry)
        }
        shapeItem.submenu = shapeMenu
        menu.addItem(shapeItem)

        let trackItem = NSMenuItem(title: "Track", action: nil, keyEquivalent: "")
        let trackMenu = NSMenu()
        for source in TrackingSource.allCases {
            let entry = NSMenuItem(title: source.title, action: #selector(selectTracking(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = source.rawValue
            entry.state = (prefs.tracking == source) ? .on : .off
            if source == .focusedCell && !CellSnapper.isTrusted {
                entry.title += " (needs permission)"
            }
            trackMenu.addItem(entry)
        }
        trackItem.submenu = trackMenu
        menu.addItem(trackItem)

        menu.addItem(.separator())
        menu.addItem(plain("Settings…", key: ",", action: #selector(openSettings)))
        menu.addItem(check("Open at Login", isOn: launchAtLoginEnabled, key: "", action: #selector(toggleLaunchAtLogin)))
        menu.addItem(.separator())
        menu.addItem(plain("Quit Mac Ruler", key: "q", action: #selector(quit)))
    }

    // MARK: - Item builders

    private func plain(_ title: String, key: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func check(_ title: String, isOn: Bool, key: String, action: Selector) -> NSMenuItem {
        let item = plain(title, key: key, action: action)
        item.state = isOn ? .on : .off
        return item
    }

    // MARK: - Actions

    @objc private func toggleEnabled() {
        prefs.enabled.toggle()
    }

    @objc private func toggleDim() {
        prefs.dimEnabled.toggle()
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = RulerMode(rawValue: raw) else { return }
        prefs.mode = mode
    }

    @objc private func selectTracking(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let source = TrackingSource(rawValue: raw) else { return }
        if source == .focusedCell && !CellSnapper.isTrusted {
            CellSnapper.requestPermission()
        }
        prefs.tracking = source
    }

    @objc private func openSettings() {
        settingsWindow.show(prefs: prefs)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Launch at login

    private var launchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if launchAtLoginEnabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            // Only works for a real, signed .app bundle — fails when running the
            // bare executable straight out of `swift build`.
            let alert = NSAlert()
            alert.messageText = "Couldn't change the login item"
            alert.informativeText = "\(error.localizedDescription)\n\nThis needs Mac Ruler to be running from a built .app bundle."
            alert.alertStyle = .warning
            alert.runModal()
        }
    }
}
