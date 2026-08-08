import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var prefs: Preferences
    @State private var accessibilityTrusted = CellSnapper.isTrusted

    var body: some View {
        Form {
            Section("Guide") {
                Toggle("Show ruler", isOn: $prefs.enabled)

                Picker("Shape", selection: $prefs.mode) {
                    ForEach(RulerMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Picker("Track", selection: $prefs.tracking) {
                    ForEach(TrackingSource.allCases) { source in
                        Text(source.title).tag(source)
                    }
                }

                if prefs.tracking == .focusedCell {
                    accessibilityNotice
                }
            }

            Section("Size") {
                if prefs.mode.showsRow {
                    LabeledContent("Row height") {
                        HStack {
                            Slider(value: $prefs.rowThickness, in: 4...200)
                            Text("\(Int(prefs.rowThickness)) pt")
                                .monospacedDigit()
                                .frame(width: 50, alignment: .trailing)
                        }
                    }
                }
                if prefs.mode.showsColumn {
                    LabeledContent("Column width") {
                        HStack {
                            Slider(value: $prefs.columnThickness, in: 4...400)
                            Text("\(Int(prefs.columnThickness)) pt")
                                .monospacedDigit()
                                .frame(width: 50, alignment: .trailing)
                        }
                    }
                }
                if prefs.tracking == .focusedCell {
                    Text("Size is taken from the focused cell while snapping is on.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Appearance") {
                ColorPicker("Highlight colour", selection: bandColorBinding, supportsOpacity: false)

                LabeledContent("Highlight opacity") {
                    HStack {
                        Slider(value: $prefs.bandOpacity, in: 0...1)
                        Text(percent(prefs.bandOpacity))
                            .monospacedDigit()
                            .frame(width: 50, alignment: .trailing)
                    }
                }

                Toggle("Show edge lines", isOn: $prefs.showEdges)

                if prefs.showEdges {
                    LabeledContent("Edge width") {
                        HStack {
                            Slider(value: $prefs.edgeWidth, in: 0.5...6)
                            Text(String(format: "%.1f pt", prefs.edgeWidth))
                                .monospacedDigit()
                                .frame(width: 50, alignment: .trailing)
                        }
                    }
                    LabeledContent("Edge opacity") {
                        HStack {
                            Slider(value: $prefs.edgeOpacity, in: 0...1)
                            Text(percent(prefs.edgeOpacity))
                                .monospacedDigit()
                                .frame(width: 50, alignment: .trailing)
                        }
                    }
                }
            }

            Section("Focus") {
                Toggle("Dim everything outside the guide", isOn: $prefs.dimEnabled)
                if prefs.dimEnabled {
                    LabeledContent("Dim strength") {
                        HStack {
                            Slider(value: $prefs.dimOpacity, in: 0...0.9)
                            Text(percent(prefs.dimOpacity))
                                .monospacedDigit()
                                .frame(width: 50, alignment: .trailing)
                        }
                    }
                }
            }

            Section("Shortcuts") {
                shortcutRow("Toggle ruler", "⌥⌘R")
                shortcutRow("Lock / unlock position", "⌥⌘L")
                shortcutRow("Cycle shape", "⌥⌘M")
                shortcutRow("Toggle dimming", "⌥⌘D")
                Text("While locked, ⌥⌘↑ / ↓ / ← / → nudge the guide by one point (hold ⇧ for ten).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 620)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityTrusted = CellSnapper.isTrusted
        }
    }

    private var accessibilityNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            if accessibilityTrusted {
                Label("Accessibility access granted.", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
                    .font(.caption)
            } else {
                Label("Needs Accessibility access to read the focused cell.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.caption)
                HStack {
                    Button("Request Access") {
                        CellSnapper.requestPermission()
                    }
                    Button("Open Settings") {
                        CellSnapper.openAccessibilitySettings()
                    }
                }
                .controlSize(.small)
            }
            Text("Works best in Excel, Numbers and other native grids. Browser-based sheets draw their grid on a canvas and usually can't be read — use Follow Pointer there.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func shortcutRow(_ title: String, _ keys: String) -> some View {
        LabeledContent(title) {
            Text(keys).monospaced().foregroundStyle(.secondary)
        }
    }

    private func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    /// SwiftUI's ColorPicker speaks `Color`; preferences store `NSColor`.
    private var bandColorBinding: Binding<Color> {
        Binding(
            get: { Color(nsColor: prefs.bandColor) },
            set: { prefs.bandColor = NSColor($0).usingColorSpace(.sRGB) ?? prefs.bandColor }
        )
    }
}

/// Hosts `SettingsView` in a normal window. The app runs as an accessory (no Dock
/// icon), so opening the window has to activate the app explicitly.
final class SettingsWindowController {
    private var window: NSWindow?

    func show(prefs: Preferences) {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(prefs: prefs))
            let window = NSWindow(contentViewController: hosting)
            window.title = "Mac Ruler Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
