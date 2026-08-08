import AppKit
import Combine

/// Owns one overlay panel per screen and keeps them in sync with the pointer,
/// the locked position, or the focused spreadsheet cell.
final class OverlayController {

    private struct ScreenOverlay {
        let panel: NSPanel
        let view: OverlayView
        var screenFrame: CGRect
    }

    /// Where the guide should sit, in AppKit global coordinates.
    private struct Anchor {
        var point: CGPoint
        /// Set when the source knows the real extent (a cell), so the band can
        /// match the row height exactly instead of using the configured thickness.
        var rowThickness: CGFloat?
        var columnThickness: CGFloat?
    }

    private let prefs: Preferences
    private var overlays: [ScreenOverlay] = []
    private var cancellables = Set<AnyCancellable>()

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var safetyTimer: Timer?
    private var cellTimer: Timer?

    private var lastPointer: CGPoint = .zero
    private var lockedPoint: CGPoint?
    private var latestSnap: CellSnapper.Snap?
    private var panelsOrderedIn = false
    private var cellTimerRunning = false

    /// AX lookups are IPC and must not block the pointer; they run here.
    private let cellQueue = DispatchQueue(label: "com.macruler.cell-snapper", qos: .userInitiated)
    private var cellLookupInFlight = false

    init(prefs: Preferences = .shared) {
        self.prefs = prefs
        lastPointer = NSEvent.mouseLocation

        rebuildOverlays()
        startTracking()
        observeScreenChanges()
        observePreferences()
        render()
    }

    deinit {
        stopTracking()
    }

    // MARK: - Screens

    private func observeScreenChanges() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildOverlays()
            self?.render()
        }
    }

    private func rebuildOverlays() {
        for overlay in overlays {
            overlay.panel.orderOut(nil)
            overlay.panel.contentView = nil
        }
        panelsOrderedIn = false
        overlays = NSScreen.screens.map { screen in
            let panel = OverlayWindow.make(for: screen)
            let view = panel.contentView as! OverlayView
            return ScreenOverlay(panel: panel, view: view, screenFrame: screen.frame)
        }
    }

    // MARK: - Tracking

    private func startTracking() {
        // Global monitors see events delivered to *other* apps. Mouse-moved events
        // need no special permission (only keyboard monitoring does).
        let mouseEvents: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        ]

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseEvents) { [weak self] _ in
            self?.pointerMoved()
        }
        // The global monitor is silent while the pointer is over our own windows.
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseEvents) { [weak self] event in
            self?.pointerMoved()
            return event
        }

        // Event monitors can be starved while another app runs a modal tracking
        // loop. A cheap low-frequency poll keeps the guide honest without the cost
        // of driving everything from a timer.
        safetyTimer = scheduleCommonModeTimer(interval: 0.2, tolerance: 0.1) { [weak self] in
            self?.pointerMoved()
        }

        restartCellTimerIfNeeded()
    }

    private func stopTracking() {
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        globalMouseMonitor = nil
        localMouseMonitor = nil
        safetyTimer?.invalidate()
        safetyTimer = nil
        cellTimer?.invalidate()
        cellTimer = nil
        cellTimerRunning = false
    }

    private func pointerMoved() {
        let point = NSEvent.mouseLocation
        guard abs(point.x - lastPointer.x) > 0.5 || abs(point.y - lastPointer.y) > 0.5 else { return }
        lastPointer = point
        // Cell-snapping falls back to the pointer whenever the AX lookup comes up
        // empty, so it still needs pointer-driven redraws in that case.
        let followsPointer = prefs.tracking == .mouse
            || (prefs.tracking == .focusedCell && latestSnap == nil)
        guard followsPointer else { return }
        render()
    }

    /// Timers created with `scheduledTimer` only run in the default run loop mode,
    /// so they stall while a menu is open or a slider is being dragged. The guide
    /// needs to keep updating during both.
    private func scheduleCommonModeTimer(interval: TimeInterval, tolerance: TimeInterval, block: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in block() }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func restartCellTimerIfNeeded() {
        // Only react to the two settings that matter here — otherwise dragging an
        // opacity slider would restart the AX poll on every frame.
        let wanted = prefs.enabled && prefs.tracking == .focusedCell
        guard wanted != cellTimerRunning else { return }
        cellTimerRunning = wanted

        cellTimer?.invalidate()
        cellTimer = nil
        guard wanted else {
            latestSnap = nil
            return
        }
        // The AX tree has no cheap change notification that works across every app,
        // so poll — slowly enough to stay invisible in Activity Monitor.
        cellTimer = scheduleCommonModeTimer(interval: 0.12, tolerance: 0.05) { [weak self] in
            self?.pollFocusedCell()
        }
        pollFocusedCell()
    }

    private func pollFocusedCell() {
        guard !cellLookupInFlight else { return }
        cellLookupInFlight = true
        cellQueue.async { [weak self] in
            let snap = CellSnapper.focusedCell()
            DispatchQueue.main.async {
                guard let self else { return }
                self.cellLookupInFlight = false
                guard self.prefs.tracking == .focusedCell else { return }
                if self.latestSnap?.frame != snap?.frame {
                    self.latestSnap = snap
                    self.render()
                } else {
                    self.latestSnap = snap
                }
            }
        }
    }

    // MARK: - Preferences

    private func observePreferences() {
        prefs.objectWillChange
            // DispatchQueue, not RunLoop.main: `objectWillChange` fires *before* the
            // value lands, so delivery has to be deferred — and a RunLoop hop would
            // stall while a settings slider is mid-drag, killing the live preview.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.restartCellTimerIfNeeded()
                if self.prefs.tracking == .locked && self.lockedPoint == nil {
                    self.lockedPoint = self.lastPointer
                }
                if self.prefs.tracking != .locked {
                    self.lockedPoint = nil
                }
                self.render()
            }
            .store(in: &cancellables)
    }

    // MARK: - Rendering

    /// Nudges the locked guide; used by the arrow-key hotkeys.
    func nudge(dx: CGFloat, dy: CGFloat) {
        guard prefs.tracking == .locked else { return }
        var point = lockedPoint ?? lastPointer
        point.x += dx
        point.y += dy
        lockedPoint = point
        render()
    }

    private func currentAnchor() -> Anchor {
        switch prefs.tracking {
        case .mouse:
            return Anchor(point: lastPointer, rowThickness: nil, columnThickness: nil)

        case .locked:
            return Anchor(point: lockedPoint ?? lastPointer, rowThickness: nil, columnThickness: nil)

        case .focusedCell:
            guard let snap = latestSnap else {
                // No usable AX data (canvas grids, unfocused apps) — the pointer is
                // a better guess than freezing in the last known spot.
                return Anchor(point: lastPointer, rowThickness: nil, columnThickness: nil)
            }
            return Anchor(
                point: CGPoint(x: snap.frame.midX, y: snap.frame.midY),
                rowThickness: max(snap.frame.height, 2),
                columnThickness: max(snap.frame.width, 2)
            )
        }
    }

    func render() {
        guard prefs.enabled else {
            if panelsOrderedIn {
                for overlay in overlays { overlay.panel.orderOut(nil) }
                panelsOrderedIn = false
            }
            return
        }

        // Ordering a window front is a window-server round trip; do it on the
        // transition only, not on every pointer move.
        if !panelsOrderedIn {
            for overlay in overlays { overlay.panel.orderFrontRegardless() }
            panelsOrderedIn = true
        }

        let anchor = currentAnchor()

        for overlay in overlays {
            let frame = overlay.screenFrame
            guard frame.contains(anchor.point) else {
                // Hiding the content view is cheaper than ordering the panel out,
                // and avoids churn every time the pointer crosses a display edge.
                if !overlay.view.isHidden { overlay.view.isHidden = true }
                continue
            }
            if overlay.view.isHidden { overlay.view.isHidden = false }

            let local = CGPoint(x: anchor.point.x - frame.minX, y: anchor.point.y - frame.minY)
            overlay.view.apply(
                RulerState(
                    showRow: prefs.mode.showsRow,
                    showColumn: prefs.mode.showsColumn,
                    center: local,
                    rowThickness: anchor.rowThickness ?? CGFloat(prefs.rowThickness),
                    columnThickness: anchor.columnThickness ?? CGFloat(prefs.columnThickness),
                    bandColor: prefs.resolvedBandColor,
                    edgeColor: prefs.resolvedEdgeColor,
                    edgeWidth: CGFloat(prefs.edgeWidth),
                    showEdges: prefs.showEdges,
                    dimEnabled: prefs.dimEnabled,
                    dimColor: prefs.resolvedDimColor
                )
            )
        }
    }
}
