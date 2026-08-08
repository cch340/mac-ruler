# Mac Ruler

A screen-wide ruler / reading guide that floats on top of every other app. Point it
at a spreadsheet row and it stays out of your way — clicks, scrolls and typing all
pass straight through to whatever is underneath.

Built for the "am I reading row 47 or row 48?" problem in Excel, Numbers and Google
Sheets, but it works over any app: PDFs, long log files, code review diffs, dashboards.

## What it does

- **Row / column / crosshair** bands that follow the pointer.
- **Focus dimming** — everything outside the band is darkened, so a single row is all
  that's lit.
- **Lock** the guide in place and nudge it a point at a time, for when you want a
  fixed reading line rather than one chasing the mouse.
- **Snap to the focused cell** (optional) — reads the selected cell through the
  Accessibility API and sizes the band to the actual row, so it tracks your keyboard
  navigation rather than your pointer.
- Multi-display aware, follows you across Spaces, and stays visible over full-screen
  apps.
- Menu bar only. No Dock icon.

## Build

Requires macOS 13+ and the Xcode command line tools.

```bash
./Scripts/build-app.sh
open build/MacRuler.app
```

`swift run` also works for a quick iteration loop, but you'll get a Dock icon and
"Open at Login" won't work — those need the real bundle.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌥⌘R` | Show / hide the ruler |
| `⌥⌘L` | Lock / unlock the position |
| `⌥⌘M` | Cycle row → column → crosshair |
| `⌥⌘D` | Toggle focus dimming |
| `⌥⌘` + arrows | Nudge by 1 pt while locked (add `⇧` for 10 pt) |

## Permissions

**None required for the default setup.** Pointer tracking uses a global
`NSEvent` mouse monitor, which macOS does not gate — only *keyboard* monitoring
does. Hotkeys go through Carbon's `RegisterEventHotKey`, which is also
permission-free. No screen recording permission either; the overlay draws on top of
the screen, it never captures it.

**Accessibility access** is only needed if you turn on *Snap to Focused Cell*. Grant
it in System Settings → Privacy & Security → Accessibility.

## How it works

The whole thing is one borderless `NSPanel` per screen (`Sources/MacRuler/OverlayWindow.swift`):

| Setting | Why |
| --- | --- |
| `ignoresMouseEvents = true` | Clicks pass through to the app below. Without this you'd have a screen-sized click blocker. |
| `.nonactivatingPanel` + `becomesKeyOnlyIfNeeded` | The overlay never steals focus, so typing in Excel keeps working. |
| `level = .screenSaver` | Floats above ordinary windows, the Dock and the menu bar. |
| `.canJoinAllSpaces, .stationary, .fullScreenAuxiliary` | Follows you between Spaces and stays up over full-screen apps. |
| `backgroundColor = .clear`, `isOpaque = false` | Only the band is visible. |

Drawing is done with plain `CALayer`s rather than `draw(_:)`
(`Sources/MacRuler/OverlayView.swift`). A full-screen redraw on every pointer move
is far too expensive on a 5K display; moving solid-colour layers inside a
non-animating `CATransaction` costs essentially nothing.

The dimming trick: the complement of (row band ∪ column band) inside a rectangle is
always **exactly four corner rectangles**, so spotlight mode needs four solid layers
and no mask or even-odd path. When one axis is off, its strip collapses to zero and
two of the four rectangles vanish on their own.

## Snap to Focused Cell — what to expect

`Sources/MacRuler/CellSnapper.swift` asks the frontmost app for its focused element,
then walks up to six levels of the accessibility tree looking for `AXSelectedCells`.
The result is converted from AX coordinates (top-left origin, y down) to AppKit's
(bottom-left origin of the primary display, y up).

- **Native grids work well.** Excel, Numbers, Finder list view and similar expose a
  real `AXTable` / `AXCell` tree, and the band ends up exactly the height of the
  selected row.
- **Google Sheets in a browser mostly doesn't.** Sheets renders its grid into a
  `<canvas>`; there are no per-cell accessibility elements to find. The app asks
  Chrome/Electron apps to switch on their AX tree (`AXManualAccessibility`), which
  helps with page chrome but not the grid itself. **Use Follow Pointer for Sheets** —
  that's the honest answer, and it's why pointer tracking is the default.

Lookups run on a background queue at ~8 Hz. AX calls are cross-process IPC and can
stall if the target app is busy, so they must never touch the main thread.

## Distribution notes

- **Not sandboxed.** Reading another app's accessibility tree needs an entitlement
  Apple does not grant to App Store apps, so the snap-to-cell feature rules out the
  Mac App Store. If you drop that feature, the pointer-following version sandboxes
  cleanly and could ship on the App Store.
- **Signing.** macOS ties the Accessibility grant to the code signature. The build
  script ad-hoc signs by default, which means every rebuild looks like a brand new
  app and you have to re-approve it. Set `MACRULER_SIGN_IDENTITY` to a Developer ID
  certificate to keep the grant stable, and notarize before distributing.

## Known limits

- A handful of full-screen apps — games using their own display capture, and some
  DRM video players — can still draw over the overlay. There's no window level above
  that.
- Secure input contexts (password fields) don't affect the overlay, since it never
  reads keystrokes.
- The guide is shown only on the display containing the anchor point. Dimming
  affects that display alone.

## Possible next steps

- `AXObserver` notifications for selected-cell changes, replacing the poll.
- Per-app profiles (thicker band in Excel, off in Photoshop).
- Snap the band to a detected row height by sampling the screen, which would make
  Google Sheets work properly — it needs Screen Recording permission, which is a
  real tradeoff.
- Configurable hotkeys.
