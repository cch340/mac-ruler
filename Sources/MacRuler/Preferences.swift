import AppKit
import Combine

/// What shape the guide takes.
enum RulerMode: String, CaseIterable, Identifiable {
    case row
    case column
    case crosshair

    var id: String { rawValue }

    var title: String {
        switch self {
        case .row: return "Row (horizontal)"
        case .column: return "Column (vertical)"
        case .crosshair: return "Crosshair (both)"
        }
    }

    var showsRow: Bool { self != .column }
    var showsColumn: Bool { self != .row }
}

/// What the guide anchors itself to.
enum TrackingSource: String, CaseIterable, Identifiable {
    /// Follows the pointer. No permissions needed, works in every app.
    case mouse
    /// Frozen wherever it was when you locked it.
    case locked
    /// Snaps to the focused cell/element reported by the Accessibility API.
    case focusedCell

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mouse: return "Follow Pointer"
        case .locked: return "Locked in Place"
        case .focusedCell: return "Snap to Focused Cell"
        }
    }
}

/// Observable, UserDefaults-backed settings. Every mutation republishes so the
/// overlay controller can re-render immediately.
final class Preferences: ObservableObject {
    static let shared = Preferences()

    private enum Key {
        static let enabled = "enabled"
        static let mode = "mode"
        static let tracking = "tracking"
        static let rowThickness = "rowThickness"
        static let columnThickness = "columnThickness"
        static let bandColor = "bandColor"
        static let bandOpacity = "bandOpacity"
        static let showEdges = "showEdges"
        static let edgeWidth = "edgeWidth"
        static let edgeOpacity = "edgeOpacity"
        static let dimEnabled = "dimEnabled"
        static let dimOpacity = "dimOpacity"
    }

    private let defaults = UserDefaults.standard

    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: Key.enabled) } }
    @Published var mode: RulerMode { didSet { defaults.set(mode.rawValue, forKey: Key.mode) } }
    @Published var tracking: TrackingSource { didSet { defaults.set(tracking.rawValue, forKey: Key.tracking) } }

    /// Height of the horizontal band, in points.
    @Published var rowThickness: Double { didSet { defaults.set(rowThickness, forKey: Key.rowThickness) } }
    /// Width of the vertical band, in points.
    @Published var columnThickness: Double { didSet { defaults.set(columnThickness, forKey: Key.columnThickness) } }

    @Published var bandColor: NSColor { didSet { defaults.set(bandColor.rulerHex, forKey: Key.bandColor) } }
    @Published var bandOpacity: Double { didSet { defaults.set(bandOpacity, forKey: Key.bandOpacity) } }

    @Published var showEdges: Bool { didSet { defaults.set(showEdges, forKey: Key.showEdges) } }
    @Published var edgeWidth: Double { didSet { defaults.set(edgeWidth, forKey: Key.edgeWidth) } }
    @Published var edgeOpacity: Double { didSet { defaults.set(edgeOpacity, forKey: Key.edgeOpacity) } }

    /// "Spotlight" mode — everything outside the band gets darkened.
    @Published var dimEnabled: Bool { didSet { defaults.set(dimEnabled, forKey: Key.dimEnabled) } }
    @Published var dimOpacity: Double { didSet { defaults.set(dimOpacity, forKey: Key.dimOpacity) } }

    private init() {
        // Local, not `self.defaults`: a class initializer may not touch `self`
        // until every stored property has a value.
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            Key.enabled: true,
            Key.mode: RulerMode.row.rawValue,
            Key.tracking: TrackingSource.mouse.rawValue,
            Key.rowThickness: 28.0,
            Key.columnThickness: 90.0,
            Key.bandColor: "FFD60A",
            Key.bandOpacity: 0.18,
            Key.showEdges: true,
            Key.edgeWidth: 1.0,
            Key.edgeOpacity: 0.75,
            Key.dimEnabled: false,
            Key.dimOpacity: 0.35,
        ])

        enabled = defaults.bool(forKey: Key.enabled)
        mode = RulerMode(rawValue: defaults.string(forKey: Key.mode) ?? "") ?? .row
        tracking = TrackingSource(rawValue: defaults.string(forKey: Key.tracking) ?? "") ?? .mouse
        rowThickness = defaults.double(forKey: Key.rowThickness)
        columnThickness = defaults.double(forKey: Key.columnThickness)
        bandColor = NSColor(rulerHex: defaults.string(forKey: Key.bandColor) ?? "") ?? NSColor(srgbRed: 1.0, green: 0.839, blue: 0.039, alpha: 1)
        bandOpacity = defaults.double(forKey: Key.bandOpacity)
        showEdges = defaults.bool(forKey: Key.showEdges)
        edgeWidth = defaults.double(forKey: Key.edgeWidth)
        edgeOpacity = defaults.double(forKey: Key.edgeOpacity)
        dimEnabled = defaults.bool(forKey: Key.dimEnabled)
        dimOpacity = defaults.double(forKey: Key.dimOpacity)
    }

    // MARK: - Derived colors

    var resolvedBandColor: NSColor {
        bandColor.withAlphaComponent(CGFloat(bandOpacity))
    }

    var resolvedEdgeColor: NSColor {
        bandColor.withAlphaComponent(CGFloat(edgeOpacity))
    }

    var resolvedDimColor: NSColor {
        NSColor(srgbRed: 0, green: 0, blue: 0, alpha: CGFloat(dimOpacity))
    }

    // MARK: - Actions used by the menu and hotkeys

    func cycleMode() {
        let all = RulerMode.allCases
        let index = all.firstIndex(of: mode) ?? 0
        mode = all[(index + 1) % all.count]
    }

    func toggleLock() {
        tracking = (tracking == .locked) ? .mouse : .locked
    }
}

// MARK: - Color <-> hex

extension NSColor {
    /// Six-digit sRGB hex. Alpha is stored separately so the UI can expose it as its own slider.
    var rulerHex: String {
        guard let c = usingColorSpace(.sRGB) else { return "FFD60A" }
        let r = Int((c.redComponent * 255).rounded())
        let g = Int((c.greenComponent * 255).rounded())
        let b = Int((c.blueComponent * 255).rounded())
        return String(format: "%02X%02X%02X", r, g, b)
    }

    convenience init?(rulerHex: String) {
        var hex = rulerHex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    /// `cgColor` on a dynamic/named NSColor can resolve unpredictably; force sRGB first.
    var rulerCGColor: CGColor {
        (usingColorSpace(.sRGB) ?? self).cgColor
    }
}
