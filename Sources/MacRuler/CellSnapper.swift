import AppKit
import ApplicationServices

/// Reads the frontmost app's focused cell/element through the Accessibility API
/// so the guide can sit exactly on the selected spreadsheet row instead of
/// wherever the pointer happens to be.
///
/// This is best-effort by design. Native AppKit apps (Excel, Numbers, Finder
/// lists, Xcode) expose a proper `AXTable`/`AXCell` tree and snap precisely.
/// Canvas-rendered grids — Google Sheets in a browser is the notable one — expose
/// almost nothing useful, so callers must be ready for `nil` and fall back to the
/// pointer.
enum CellSnapper {

    /// Attribute names as raw strings. The `kAX…` constants are `CFSTR` macros and
    /// only some of them survive the Swift importer; raw strings always work.
    private enum Attr {
        static let role = "AXRole" as CFString
        static let position = "AXPosition" as CFString
        static let size = "AXSize" as CFString
        static let focusedUIElement = "AXFocusedUIElement" as CFString
        static let selectedCells = "AXSelectedCells" as CFString
        static let parent = "AXParent" as CFString
        /// Chrome and Electron keep their AX tree switched off until an assistive
        /// client asks for it.
        static let manualAccessibility = "AXManualAccessibility" as CFString
    }

    struct Snap {
        /// In AppKit global coordinates (origin bottom-left of the primary display).
        var frame: CGRect
        var appName: String?
    }

    /// Apps we've already opted into manual accessibility, so we only pay for it once.
    private static var primedPIDs = Set<pid_t>()
    private static let primedLock = NSLock()

    // MARK: - Permission

    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Shows the system "grant Accessibility access" prompt. Safe to call repeatedly;
    /// macOS only surfaces the dialog once per app version.
    static func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        if let url { NSWorkspace.shared.open(url) }
    }

    // MARK: - Lookup

    /// Blocking — AX calls are cross-process IPC and can stall if the target app is
    /// busy. Always call this off the main thread.
    static func focusedCell() -> Snap? {
        guard AXIsProcessTrusted() else { return nil }
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }

        let pid = app.processIdentifier
        let axApp = AXUIElementCreateApplication(pid)
        primeIfNeeded(axApp, pid: pid)

        guard let focused = element(axApp, Attr.focusedUIElement) else { return nil }

        // 1. The focused element is itself a cell — the common case in Excel/Numbers.
        if role(of: focused) == "AXCell", let rect = frame(of: focused) {
            return Snap(frame: axToAppKit(rect), appName: app.localizedName)
        }

        // 2. Walk up looking for a table that can name its selected cells. Excel
        //    focuses the grid rather than the cell when you navigate with the keyboard.
        var current: AXUIElement? = focused
        var depth = 0
        while let element = current, depth < 6 {
            if let cells = elements(element, Attr.selectedCells), let first = cells.first,
               let rect = frame(of: first) {
                let merged = cells
                    .compactMap { frame(of: $0) }
                    .reduce(rect) { $0.union($1) }
                return Snap(frame: axToAppKit(merged), appName: app.localizedName)
            }
            current = self.element(element, Attr.parent)
            depth += 1
        }

        // 3. Nothing cell-shaped in reach; the focused element's own bounds are
        //    still a better anchor than the pointer for text fields and list rows.
        if let rect = frame(of: focused), rect.width > 1, rect.height > 1 {
            return Snap(frame: axToAppKit(rect), appName: app.localizedName)
        }

        return nil
    }

    // MARK: - AX plumbing

    private static func primeIfNeeded(_ axApp: AXUIElement, pid: pid_t) {
        primedLock.lock()
        let alreadyPrimed = primedPIDs.contains(pid)
        if !alreadyPrimed { primedPIDs.insert(pid) }
        primedLock.unlock()

        guard !alreadyPrimed else { return }
        AXUIElementSetAttributeValue(axApp, Attr.manualAccessibility, kCFBooleanTrue)
    }

    private static func element(_ element: AXUIElement, _ attribute: CFString) -> AXUIElement? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value else { return nil }
        guard CFGetTypeID(value as CFTypeRef) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func elements(_ element: AXUIElement, _ attribute: CFString) -> [AXUIElement]? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let array = value as? [AnyObject] else { return nil }
        let cells = array.compactMap { item -> AXUIElement? in
            guard CFGetTypeID(item as CFTypeRef) == AXUIElementGetTypeID() else { return nil }
            return (item as! AXUIElement)
        }
        return cells.isEmpty ? nil : cells
    }

    private static func role(of element: AXUIElement) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, Attr.role, &value) == .success else { return nil }
        return value as? String
    }

    /// Returns the element's bounds in *AX* coordinates: origin top-left of the
    /// primary display, y growing downward.
    private static func frame(of element: AXUIElement) -> CGRect? {
        var positionValue: AnyObject?
        var sizeValue: AnyObject?
        guard AXUIElementCopyAttributeValue(element, Attr.position, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, Attr.size, &sizeValue) == .success,
              let positionValue, let sizeValue,
              CFGetTypeID(positionValue as CFTypeRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue as CFTypeRef) == AXValueGetTypeID()
        else { return nil }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        else { return nil }

        return CGRect(origin: origin, size: size)
    }

    /// AX uses a top-left origin on the primary display; AppKit uses bottom-left.
    private static func axToAppKit(_ rect: CGRect) -> CGRect {
        let screens = NSScreen.screens
        let primary = screens.first(where: { $0.frame.origin == .zero }) ?? screens.first
        guard let primary else { return rect }
        return CGRect(
            x: rect.origin.x,
            y: primary.frame.maxY - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }
}
