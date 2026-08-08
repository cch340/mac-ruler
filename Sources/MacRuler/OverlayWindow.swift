import AppKit

enum OverlayWindow {
    /// A borderless, click-through panel covering one screen.
    ///
    /// The important bits:
    /// - `.nonactivatingPanel` + `becomesKeyOnlyIfNeeded`: never steals focus from
    ///   the app underneath, so typing in Excel keeps working.
    /// - `ignoresMouseEvents`: clicks, scrolls and drags pass straight through.
    /// - `.screenSaver` level: floats above ordinary windows, the Dock and the menu bar.
    /// - `.fullScreenAuxiliary` + `.canJoinAllSpaces`: stays visible over full-screen
    ///   apps and follows you between Spaces.
    static func make(for screen: NSScreen) -> NSPanel {
        let panel = NSPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let view = OverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        panel.setFrame(screen.frame, display: false)

        return panel
    }
}
