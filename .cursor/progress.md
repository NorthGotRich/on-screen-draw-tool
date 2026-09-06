# Progress

## Goal
Ship Screen Draw as a local-only Mac annotation app: real Dock icon, cursor halo, highlighter, arrows, text, customizable hotkey, spotlight, and auto-fade — then leave a running `.app` open.

## Exit Condition
- State tests pass
- `./build-app.sh` produces `ScreenDraw.app` with a custom icns
- App launches and stays open
- Toolbar exposes pen, highlighter, arrow, text, eraser, halo, and spotlight

## Current Plan
- [x] Red cursor halo
- [x] Replace Dock icon with the attached cream pencil logo
- [x] Custom chisel-tip highlighter glyph in the toolbar
- [x] Core: stroke kinds, arrow shape, highlighter/text/fade models + tests
- [x] Click-through halo + spotlight overlay (no Screen Recording)
- [x] DrawingView tools: highlighter, arrow drag, text, fade
- [x] Customizable drawing hotkey
- [x] Rebuild, test, relaunch

## Completed
- [x] Programmatic full-bleed pencil icon at `Resources/AppIcon.icns` (cream field, diagonal pencil). Bundle `CFBundleIconFile=AppIcon`.
- [x] `RecognizedShape.arrow`, freehand V-head snap, polyline-wing snap; tests pass.
- [x] Highlighter, dedicated arrow drag, click-to-type text, auto-fade.
- [x] Click-through halo (default on) + spotlight at window level 1001; toolbar 1002; drawing overlay 1000.
- [x] Drawing shortcut is customizable; default still ⌃⌥D. Halo toggle ⌃⌥H.
- [x] `swift run ScreenDrawStateTests` → passed.
- [x] `./build-app.sh` → `ScreenDraw.app`.
- [x] Halo colour is system red (fill 0.18 / stroke 0.92).
- [x] Enlarged Dock icon: crop pencil from cream field and scale to 84% of 1024 (299×312 → 824×860). Bundle version 4.
- [x] Toolbar/menu highlighter is a custom chisel-tip marker template image.

## Blockers / Open Questions
- MAS packaging (Xcode project, sandbox, privacy policy) is **not** this pass
- Zoom, whiteboard, and Sidecar remain out of scope
- Dock may cache the old generic icon until the app is reopened from Finder or the Dock is restarted

## Session Notes
- Price/pitch already decided: $9.99, local-only, no cloud/AI/Screen Recording
- Halo works with Draw off (click-through overlay)
- Arrows: dedicated drag tool + freehand snap to arrowhead
- Highlighter first-select from default red switches the colour to yellow
