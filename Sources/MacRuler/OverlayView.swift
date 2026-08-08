import AppKit

/// Everything the view needs for one frame. Coordinates are in *view* space
/// (origin bottom-left, matching AppKit's unflipped default).
struct RulerState: Equatable {
    var showRow: Bool = true
    var showColumn: Bool = false
    var center: CGPoint = .zero
    var rowThickness: CGFloat = 28
    var columnThickness: CGFloat = 90
    var bandColor: NSColor = .yellow
    var edgeColor: NSColor = .yellow
    var edgeWidth: CGFloat = 1
    var showEdges: Bool = true
    var dimEnabled: Bool = false
    var dimColor: NSColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35)
}

/// Draws the guide with plain CALayers rather than `draw(_:)`.
///
/// A full-screen `draw(_:)` on a 5K display is far too expensive to run on every
/// pointer move; repositioning solid-color layers inside a non-animating
/// CATransaction is essentially free.
final class OverlayView: NSView {
    private let rowBand = CALayer()
    private let columnBand = CALayer()
    private let rowEdgeTop = CALayer()
    private let rowEdgeBottom = CALayer()
    private let columnEdgeLeft = CALayer()
    private let columnEdgeRight = CALayer()

    /// The complement of (row band ∪ column band) inside the screen is always
    /// exactly four corner rectangles, so spotlight dimming needs no masking.
    private let dimCorners = [CALayer(), CALayer(), CALayer(), CALayer()]

    private var state = RulerState()
    private var hasRendered = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setUpLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUpLayers()
    }

    private func setUpLayers() {
        wantsLayer = true
        if layer == nil { layer = CALayer() }
        layerContentsRedrawPolicy = .never

        guard let root = layer else { return }
        root.backgroundColor = NSColor.clear.cgColor

        // Dim goes underneath so the band tint reads on top of it.
        for corner in dimCorners {
            corner.actions = noImplicitAnimations
            root.addSublayer(corner)
        }
        for band in [rowBand, columnBand, rowEdgeTop, rowEdgeBottom, columnEdgeLeft, columnEdgeRight] {
            band.actions = noImplicitAnimations
            root.addSublayer(band)
        }
    }

    /// CALayer animates position/bounds/backgroundColor by default; for a guide
    /// that chases the pointer that lag is very visible.
    private var noImplicitAnimations: [String: CAAction] {
        let null = NSNull()
        return [
            "position": null, "bounds": null, "frame": null,
            "backgroundColor": null, "hidden": null, "opacity": null,
        ]
    }

    override var isOpaque: Bool { false }

    func apply(_ newState: RulerState) {
        // `hasRendered` matters: a first state that happens to equal the default
        // would otherwise be skipped and nothing would ever be drawn.
        guard newState != state || !hasRendered else { return }
        state = newState
        updateLayers()
    }

    override func layout() {
        super.layout()
        updateLayers()
    }

    private func updateLayers() {
        let bounds = self.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        hasRendered = true

        // A disabled axis collapses to a zero-height/width strip at the origin,
        // which makes the four corner rects below degrade to the correct two.
        let rowHalf = state.rowThickness / 2
        let y0 = state.showRow ? clamp(state.center.y - rowHalf, 0, bounds.height) : 0
        let y1 = state.showRow ? clamp(state.center.y + rowHalf, 0, bounds.height) : 0

        let columnHalf = state.columnThickness / 2
        let x0 = state.showColumn ? clamp(state.center.x - columnHalf, 0, bounds.width) : 0
        let x1 = state.showColumn ? clamp(state.center.x + columnHalf, 0, bounds.width) : 0

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        rowBand.isHidden = !state.showRow
        rowBand.frame = CGRect(x: 0, y: y0, width: bounds.width, height: y1 - y0)
        rowBand.backgroundColor = state.bandColor.rulerCGColor

        columnBand.isHidden = !state.showColumn
        columnBand.frame = CGRect(x: x0, y: 0, width: x1 - x0, height: bounds.height)
        columnBand.backgroundColor = state.bandColor.rulerCGColor

        let edge = state.edgeWidth
        let edgeColor = state.edgeColor.rulerCGColor

        rowEdgeBottom.isHidden = !(state.showRow && state.showEdges)
        rowEdgeBottom.frame = CGRect(x: 0, y: y0, width: bounds.width, height: edge)
        rowEdgeBottom.backgroundColor = edgeColor

        rowEdgeTop.isHidden = !(state.showRow && state.showEdges)
        rowEdgeTop.frame = CGRect(x: 0, y: y1 - edge, width: bounds.width, height: edge)
        rowEdgeTop.backgroundColor = edgeColor

        columnEdgeLeft.isHidden = !(state.showColumn && state.showEdges)
        columnEdgeLeft.frame = CGRect(x: x0, y: 0, width: edge, height: bounds.height)
        columnEdgeLeft.backgroundColor = edgeColor

        columnEdgeRight.isHidden = !(state.showColumn && state.showEdges)
        columnEdgeRight.frame = CGRect(x: x1 - edge, y: 0, width: edge, height: bounds.height)
        columnEdgeRight.backgroundColor = edgeColor

        updateDim(bounds: bounds, x0: x0, x1: x1, y0: y0, y1: y1)

        CATransaction.commit()
    }

    private func updateDim(bounds: CGRect, x0: CGFloat, x1: CGFloat, y0: CGFloat, y1: CGFloat) {
        // Dimming with no band at all would black out the whole screen.
        let active = state.dimEnabled && (state.showRow || state.showColumn)
        guard active else {
            dimCorners.forEach { $0.isHidden = true }
            return
        }

        let rects = [
            CGRect(x: 0, y: y1, width: x0, height: bounds.height - y1),                     // above-left
            CGRect(x: x1, y: y1, width: bounds.width - x1, height: bounds.height - y1),     // above-right
            CGRect(x: 0, y: 0, width: x0, height: y0),                                      // below-left
            CGRect(x: x1, y: 0, width: bounds.width - x1, height: y0),                      // below-right
        ]

        let color = state.dimColor.rulerCGColor
        for (layer, rect) in zip(dimCorners, rects) {
            layer.isHidden = rect.width <= 0 || rect.height <= 0
            layer.frame = rect
            layer.backgroundColor = color
        }
    }

    private func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        min(max(value, lower), upper)
    }
}
