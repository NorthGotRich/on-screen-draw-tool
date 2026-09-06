# Screen Draw

Draw on your screen. Nothing leaves your Mac.

Screen Draw is a native macOS overlay for live annotation: pen, highlighter, arrows, text, and a cursor halo. No account, no cloud, no screen recording.

## Run

Requires macOS 13 or later and Xcode Command Line Tools.

```sh
./build-app.sh
open ScreenDraw.app
```

On launch a compact toolbar appears near the bottom of the screen, a **Draw** item is added to the menu bar, and a yellow halo follows the pointer. Click **Draw**, then mark up anything on screen. Press **Esc** to stop.

The toolbar can be dragged. **✕** quits. Bring the toolbar back from the Dock icon or **Show Toolbar** in the menu bar.

## Controls

- **⌃⌥D** — start or stop drawing (change this under **Drawing Shortcut…**)
- **⌃⌥H** — toggle the cursor halo
- **⌘Z** or **right-click** — undo
- **⌘⇧C** — clear
- **⌘⇧S** — export a transparent PNG of the annotations only
- **P / H / A / T / E** — pen, highlighter, arrow, text, eraser while drawing

Toolbar extras:

- **Halo** — demonstration bubble around the pointer. Works with Draw off, so you can click through slides.
- **Spotlight** — dims the rest of the screen except around the pointer. Does not record the display.
- **Auto-fade** — strokes disappear after a few seconds
- **Snap** — hold still after drawing a shape and it cleans up (lines, arrows, circles, boxes)

Click with the **text** tool to type a label. Drag with the **arrow** tool to place an arrow. Freehand a shaft with a V at the end and snap will also turn it into an arrow.

## Privacy

Screen Draw never asks for Screen Recording or Accessibility. Exported PNGs contain only your marks, not a screenshot. Launch at Login is optional and off until you turn it on.
