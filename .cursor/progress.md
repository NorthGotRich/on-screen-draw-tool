# Progress

## Goal
Middle-click (scroll wheel) selects a stroke; left-drag moves it; empty click / Esc deselects.

## Exit Condition
- Select + drag works for freehand and snapped shapes
- Hit test prefers topmost stroke
- Tests green; `/Applications/ScreenDraw.app` matches build; README documents the gesture

## Current Plan
- [x] `Stroke.translated`, `DrawingState.hitIndex` / `moveStroke`
- [x] DrawingView middle-click select, left-drag move, selection halo
- [x] Tests, README, rebuild / install / relaunch

## Session Notes
- Selection highlight: dashed white/black halo around selected stroke.
- Selection cleared on undo, clear, erase, fade expiry, Esc, and empty click.

## Prior (still true)
- Triangle snap fallback; right-click undo fix; adjust UX; shape misclass fixes.
