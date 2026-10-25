# Screen Draw — Project Status Report

**Product:** Screen Draw  
**Owner:** North  
**Platform:** macOS 13+ (native AppKit overlay)  
**Repository:** `NorthHavenLLC/on-screen-draw-tool`  
**Report date:** September 2026  
**Audience:** Internal product and engineering handoff  

---

## 1. Overview

Screen Draw is a native macOS overlay for **live screen annotation**. Users mark up whatever is already on screen — slides, demos, documents — without capturing or uploading pixels.

**Positioning**

- Local-only: no account, no cloud, no screen recording permission
- Lightweight: menu-bar presence, optional Dock icon, compact floating toolbar
- Presentation-friendly: cursor halo and spotlight work even when Draw mode is off (click-through)

**Privacy stance**

Screen Draw never requests Screen Recording or Accessibility. Exported PNGs contain only the user’s marks, not a screenshot of the display. Launch at Login is optional and off by default.

**Identity**

- Bundle ID: `com.northhaven.screendraw`
- About / copyright: © 2026 North

---

## 2. Product capabilities

### Drawing tools

| Tool | Behavior |
|------|----------|
| Pen | Freehand ink; optional hold-to-snap |
| Highlighter | Wider, translucent stroke; same snap path |
| Arrow | Drag shaft to place; freehand shaft+V can snap to arrow |
| Text | Click to type a label; click existing text to re-edit |
| Eraser | Removes nearby strokes under a circular brush |

### Global and drawing shortcuts

| Shortcut | Action |
|----------|--------|
| ⌃⌥D | Start or stop drawing (customizable) |
| ⌃⌥H | Toggle cursor halo |
| ⌘Z / right-click | Undo last stroke (see undo policy below) |
| Middle-click | Select a stroke |
| Left-drag (while selected) | Move selected stroke |
| Esc | Deselect, reject in-progress snap, or exit Draw |
| ⌘⇧C | Clear all annotations |
| ⌘⇧S | Export transparent PNG of annotations only |
| P / H / A / T / E | Pen, highlighter, arrow, text, eraser while drawing |

### Toolbar extras

- **Halo** — demonstration bubble around the pointer; usable with Draw off  
- **Spotlight** — dims the screen except around the pointer; does not record  
- **Auto-fade** — strokes disappear after a few seconds  
- **Snap** — GoodNotes-style shape recognition (on by default)

### Shape snap (hold to snap)

1. Draw with pen or highlighter (Snap on).  
2. Pause without releasing (~⅓ second).  
3. Stroke morphs into a clean shape.  
4. Keep holding and drag to **scale** (primary) or **rotate** (damped); near the center, drag **moves** the shape.  
5. Release to commit. Lift early → freehand. Esc while adjusting → reject snap, keep freehand.

**Recognized:** circles, ovals, triangles, boxes/squares, lines, arrows, open polylines (e.g. L / `[`). Open shapes can snap endpoints to nearby anchors (~14 pt).

---

## 3. Architecture

Screen Draw splits **UI / overlay** from **pure geometry and recognition** so recognition and transforms stay testable without AppKit event delivery.

```mermaid
flowchart TB
  subgraph app [ScreenDraw app target]
    main[main.swift AppDelegate toolbar hotkeys]
    view[DrawingView gestures render]
    overlay[PresentationOverlay halo spotlight]
    prefs[Preferences]
  end
  subgraph core [ScreenDrawCore]
    state[DrawingState Stroke]
    recog[ShapeRecognizer]
    xform[ShapeTransform EndpointSnap]
    geom[StrokeGeometry]
  end
  tests[ScreenDrawStateTests]
  main --> view
  view --> state
  view --> recog
  view --> xform
  state --> geom
  tests --> core
```

### Key modules

| Path | Role |
|------|------|
| `Sources/ScreenDraw/main.swift` | App lifecycle, toolbar, menu bar, global hotkeys, About |
| `Sources/ScreenDraw/DrawingView.swift` | Ink input, hold-to-snap, selection/move, undo, export render |
| `Sources/ScreenDraw/PresentationOverlay.swift` | Halo / spotlight overlay |
| `Sources/ScreenDrawCore/ShapeRecognizer.swift` | Freehand → `RecognizedShape` |
| `Sources/ScreenDrawCore/ShapeTransform.swift` | Scale/rotate/translate, commit policy, right-click undo policy, adjust math |
| `Sources/ScreenDrawCore/DrawingState.swift` | Stroke list, undo, hit-test, move |
| `Sources/ScreenDrawCore/StrokeGeometry.swift` | Distance / hit testing, `Stroke.translated` |
| `Tests/ScreenDrawTests/main.swift` | Executable self-tests (`swift run ScreenDrawStateTests`) |

### Build artifacts

- Daily: `./build-app.sh` → `ScreenDraw.app` in the project root  
- Runtime expectation: copy to `/Applications/ScreenDraw.app` (Dock/Login Item often point there)  
- Store / TestFlight: open `ScreenDraw.xcodeproj` in full Xcode, sign, Archive  

---

## 4. Shape recognition and gestures

### Hold-to-snap pipeline

```mermaid
flowchart LR
  draw[Draw samples] --> hold[Hold 0.35s]
  hold --> recog[recognize]
  recog -->|shape| morph[Morph 0.15s]
  recog -->|nil| freehand[Stay freehand]
  morph --> adjust[Drag scale rotate move]
  adjust --> commit[Release commit]
  adjust --> esc[Esc reject]
```

Recognition order (simplified): line → arrow → soft candidates (circle / ellipse / rectangle) → segment / polygon fits (with triangle close and **triangle fallback**) → best soft fit if segments fail.

### Adjust while holding

- **Scale-primary:** radial distance drives size; rotation is dead-zoned and damped so expanding a box does not spin it by accident.  
- **Near-pivot move:** dragging close to the geometric center translates the in-progress shape.  
- **Axis snap:** tiny residual rotations snap to zero.  
- Endpoint diagram-snap runs on **commit**, not during every drag sample.

### Selection and move (committed strokes)

1. Middle-click (scroll wheel) hits the topmost stroke within pick radius → selection halo.  
2. Left-drag on the selected stroke → `Stroke.translated` / `DrawingState.moveStroke`.  
3. Empty click, middle-click empty, or Esc → deselect.  
4. Selection clears on undo, clear, erase, and fade expiry when the index is invalid.

### Right-click undo policy

Previously, every `rightMouseDown` cleared in-progress ink **and** popped a committed stroke — often feeling like “two undos.” Current policy (`RightClickUndoPolicy`):

- In-progress stroke / snap → **cancel only** (no stack pop)  
- Idle → undo **one** committed stroke  
- Debounce (~250 ms), `clickCount == 1`, ignore right-drag travel  

---

## 5. Recent improvements (shipped)

Summarized from work through commit `64ae707` (September 2026):

| Area | Change |
|------|--------|
| Square vs circle | Corner residual evidence; prefer boxes/segments; equal-side near-squares |
| Circle vs oval | Near-round ellipses force equal radii (aspect threshold ~1.18) |
| Triangle vs freehand / lines | Near-open close tolerance; dedicated `fitTriangle` fallback with looser gates |
| Hold adjust | Scale-primary, safer start distance, near-center translate |
| Right-click | Cancel-in-progress vs undo-one; debounce; act on mouse-up |
| Editing | Middle-click select + left-drag move; selection highlight |
| Tests | Misclass, triangle, undo policy, adjust math, translate/hit-index coverage |
| Docs | README controls updated for Snap, undo, and middle-click move |

---

## 6. Improvements roadmap

This section is the dedicated backlog for the next product and engineering passes. Items are ordered by **user impact vs cost**, not by chronological wish-list.

### P1 — Highest leverage

#### Recognition reliability and feedback

| Item | Why | Notes |
|------|-----|--------|
| Failed-hold cue | Hold with Snap on that returns `nil` is silent today — stroke stays freehand with no explanation | Brief flash, haptic, or status toast: “Couldn’t snap — keep freehand” |
| Triangle reliability in the field | Fallback improved lab cases; real hands still vary | Log/instrument hard failures; tighten or loosen gates from real strokes |
| Recognition confidence | Soft circle vs box vs triangle still compete on messy ink | Prefer explicit corner evidence over soft fallthrough when both are weak |

#### Editing after commit

| Item | Why | Notes |
|------|-----|--------|
| Hand cursors on selection | Middle-click move is discoverable but cursor stays crosshair | Open-hand on selected hover; closed-hand while dragging |
| Undo includes moves | Moves mutate stroke in place; ⌘Z only pops last *stroke*, not last *move* | Command stack: add / erase / move / clear |
| Resize after commit | Hold-adjust only works before release | **Deferred to Phase 2** — selected shape + modifier-drag or handles |

### P2 — Workflow depth

#### Undo / history

| Item | Why | Notes |
|------|-----|--------|
| Redo (⌘⇧Z) | Expected on Mac productivity apps | Needs a proper undo stack |
| Multi-step undo | `DrawingState.undo` is `removeLast` only | Same stack as move/erase |
| Undo grouping | Rapid erase brush currently removes many strokes as separate list mutations | Group one eraser gesture |

#### Selection

| Item | Why | Notes |
|------|-----|--------|
| Multi-select | Presenters often reposition a cluster | Shift-middle-click or marquee; translate all |
| Keyboard nudge | Fine placement without mouse jitter | Arrow keys while selected |
| Stable stroke identity | Selection uses array index; fade/undo can invalidate | UUID per stroke |

### P3 — Ship and platform

#### Distribution polish

| Item | Why | Notes |
|------|-----|--------|
| TestFlight / App Store pass | Xcode project exists; store assets and review notes still thin | Privacy nutrition, screenshots, review account notes |
| Icon / brand consistency | Multiple icon assets landed; light/dark variants | Verify Dock, About, menu bar glyph in both appearances |
| About / credit | Already © North; keep consistent in all surfaces | Avoid reintroducing LLC naming in UI |

#### Platform edge cases

| Item | Why | Notes |
|------|-----|--------|
| Multi-display | Overlay coordinate spaces and toolbar placement | Menu bar extra + fullscreen spaces |
| `/Applications` vs project build | Stale Dock binary caused “my fix isn’t there” confusion | Prefer install script or version badge in About |
| Stylus / pressure | Nice-to-have for tablet Macs | Width from pressure; do not block mouse path |

### Explicitly out of roadmap (for now)

- Cloud sync, accounts, or analytics  
- Screen recording or system-wide Accessibility capture  
- Multi-stroke “compose a triangle from three lines”  
- Separate Move tool in the toolbar (middle-click is the intentional gesture)

### Suggested sequencing

1. **Phase 1 (in progress / shipping):** Failed-hold feedback + hand cursors + undo stack covering moves; targeted recognition tests  
2. **Phase 2:** Redo, eraser grouping, stroke UUIDs, multi-select, nudge, **resize after commit**  
3. **Phase 3:** Store / TestFlight polish, multi-display, install/version badge when edit/recognition feel demo-stable  

```mermaid
flowchart LR
  p1[Phase1_feedback_cursors_undoMoves]
  p2[Phase2_redo_multiSelect_resize]
  p3[Phase3_ship_multiDisplay]
  p1 --> p2 --> p3
```

---

## 7. Risks and open questions

| Risk | Impact | Mitigation |
|------|--------|------------|
| Silent `recognize` → nil on hold | User thinks Snap is broken | P1 failed-hold cue |
| Selection by index | Wrong stroke after fade/undo | Stroke UUID |
| Algebraic circle on incomplete arcs | Center drift on nearly-open circles | Prefer PCA center when coverage is low (partially addressed) |
| Stale `/Applications` binary | Testing wrong build | Document install; optional build number in About |
| Soft recognition vs polylines | Aggressive triangle fallback could mis-snap arcs | Keep arc/scribble negatives in tests; watch field reports |
| No redo | Accidental undo is painful mid-demo | P2 undo stack |

**Open product questions**

- Should Snap ever fire on mouse-up without a hold (GoodNotes-adjacent “finish” behavior)? Current product answer: **no** — hold only.  
- Should middle-click drag (hold middle and move) also move without a prior select? Current answer: **select then left-drag** for clarity.  

---

## 8. How to build and verify

### Daily build

```sh
./build-app.sh
cp -R ScreenDraw.app /Applications/
open /Applications/ScreenDraw.app
```

Use the **/Applications** copy for Dock and Launch at Login.

### Tests

```sh
swift run ScreenDrawStateTests
```

Covers recognition regressions, transform/adjust math, undo policy helpers, translate/hit-index, and commit policy.

### Store archive

1. `open ScreenDraw.xcodeproj` in full Xcode  
2. Signing & Capabilities → Team (`com.northhaven.screendraw`)  
3. Product → Archive  

If `xcodebuild` points at Command Line Tools only:

```sh
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

---

## Appendix A — Document map

| Doc | Purpose |
|-----|---------|
| `README.md` | Short user-facing install and controls |
| `docs/ScreenDraw-Project-Report.md` | This status report and improvements roadmap |
| `.cursor/progress.md` | Session-level agent handoff notes |

## Appendix B — Print tip

In Cursor or GitHub, open this file and use **Print → Save as PDF** for a multi-page PDF handout. Heading hierarchy is designed so each major section starts a readable page break when printed with default margins.

---

*End of report.*
