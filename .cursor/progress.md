# Progress

## Goal
Phase 1 — Recognition and edit clarity (failed-hold cue, hand cursors, undo-includes-moves).

## Exit Condition
- [x] Failed-hold snap cue (pulse + haptic + menu-bar blip)
- [x] Open/closed hand cursors on selection hover/drag
- [x] DrawingState command stack: undo covers add + whole-drag moves
- [x] Recognition tests (failed-hold policy, scribble≠triangle, box corners); no gate rewrite needed
- [x] Report + progress updated; `swift run ScreenDrawStateTests` passes

## Phased roadmap
### Phase 1 (this pass) — done
Failed-hold feedback, hand cursors, move undo, targeted recog tests.

### Phase 2 — later
Redo, multi-step/eraser grouping, stroke UUIDs, multi-select, nudge, resize-after-commit.

### Phase 3 — later
TestFlight/store, icons/About, multi-display, install version badge, stylus pressure.

## Verify
```sh
swift run ScreenDrawStateTests
./build-app.sh
```

## Notes
- Erase/clear/fade wipe the undo stack (indices would otherwise break until UUIDs in Phase 2).
- Keep Snap hold-only product decision.
