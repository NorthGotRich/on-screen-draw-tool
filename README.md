# Screen Draw

Draw on your screen. Nothing leaves your Mac.

Screen Draw is a native macOS overlay for live annotation: pen, highlighter, arrows, text, and a cursor halo. No account, no cloud, no screen recording.

## Install

Requires macOS 13 or later and Xcode Command Line Tools.

```sh
./build-app.sh
cp -R ScreenDraw.app /Applications/
open /Applications/ScreenDraw.app
```

Use the copy in **/Applications**, not the one in this folder. Keep it in the Dock, and turn on **Launch at Login** in the menu-bar **Draw** menu so it comes back after reboot.

For TestFlight and the Mac App Store, open `ScreenDraw.xcodeproj` in **full Xcode** (not only Command Line Tools):

1. `open ScreenDraw.xcodeproj`
2. Select the **ScreenDraw** target → Signing & Capabilities
3. Choose your Team (bundle ID is `com.northhaven.screendraw`)
4. Product → Archive

If `xcodebuild` says the developer directory is Command Line Tools, switch it once:

```sh
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

Daily builds can still use `./build-app.sh`.

There is no shortcut that *launches* Screen Draw. **⌃⌥D** only starts drawing once the app is already running.

On launch a compact toolbar appears near the bottom of the screen, a **Draw** item is added to the menu bar, and a red halo follows the pointer. Click **Draw**, then mark up anything on screen. Press **Esc** to stop drawing.

**✕** hides the toolbar; Screen Draw stays in the menu bar. **Show Toolbar** (or the Dock icon) brings it back. **Quit Screen Draw** in the menu actually quits.

## Controls

- **⌃⌥D** (Control + Option + D) — start or stop drawing (change this under **Drawing Shortcut…**)
- **⌃⌥H** — toggle the cursor halo
- **⌘Z** or **right-click** — undo
- **Middle-click** (scroll wheel) — select a stroke; **left-drag** to move it; click empty space or **Esc** to deselect
- **⌘⇧C** — clear
- **⌘⇧S** — export a transparent PNG of the annotations only
- **P / H / A / T / E** — pen, highlighter, arrow, text, eraser while drawing

Toolbar extras:

- **Halo** — demonstration bubble around the pointer. Works with Draw off, so you can click through slides.
- **Spotlight** — dims the rest of the screen except around the pointer. Does not record the display.
- **Auto-fade** — strokes disappear after a few seconds
- **Snap** — on by default (GoodNotes-style). Draw a shape, then **hold still** (~⅓ second) without releasing. The stroke morphs into a clean shape; keep holding and **drag to scale or rotate**, then release to commit. Lift without holding and the stroke stays freehand.

  Recognizes: **circles, ovals, triangles, boxes/squares, lines, arrows, and open polylines** (e.g. `L` / `[`). Open shapes also snap their ends to nearby existing corners within ~14pt. Press **Esc** while adjusting to reject the snap and keep freehand. Turn Snap off to disable recognition entirely.

Click with the **text** tool to type a label. Drag with the **arrow** tool to place an arrow. Freehand a shaft with a V at the end, then hold to snap it into an arrow.

## Privacy

Screen Draw never asks for Screen Recording or Accessibility. Exported PNGs contain only your marks, not a screenshot. Launch at Login is optional and off until you turn it on.

## Project report

For architecture, recent changes, and an improvements roadmap, see [docs/ScreenDraw-Project-Report.md](docs/ScreenDraw-Project-Report.md).
