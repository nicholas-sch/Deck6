# Changelog

> **Status:** M1 and M2 done. **Next up:** M3 (Adjust mode with wiggle, move/resize, size limits, live folder updates). See `docs/SPEC.md` §15. Dev aid: run `DECK6_TRACE=1 build/Deck6.app/Contents/MacOS/Deck6` to log scroll events and stack decisions to stderr.

## [Unreleased]

### M2: The stack
- Up to 6 folders; scroll vertically to switch, with wrap-around.
- Trackpad: the stack and the images follow your fingers.
- Previous image (swipe right or Shift + wheel up), up to 50 back.
- Page dots beside the widget while scrolling; they switch like lights.
- Glass: HUD material.
- Trackpad: more travel (2× for images), lands at once on release (flick = one card; a slow drag released with a flick rolls one further; tiny flicks ignored); images roll through; scrolls catch the stack mid-animation.
- Folder cards shrink and grow with their position while scrolling (95% ↔ 80%).
- Dots stay visible while the menu is open.
- No empty or wrong images while scrolling: images move with their cards, and cards that aren't decoded yet resist instead of showing.
- Menu opens beside the widget; the header opens the folder in Finder; Remove has its own section.
- Mouse wheel: one notch = one folder at a steady pace; never runs ahead of the wheel.
- Menu regrouped; a Move [↑] [↓] row that keeps the menu open (arrows greyed at the ends); Next Image removed.
- Folders out of view catch up on their rotation before they scroll into view.

### M1: First image
- Desktop-layer widget: squircle corners, soft shadow, no Dock icon, never takes focus.
- One folder at a time: fill, display-size decoding, shuffled order, real-time rotation.
- Image change animation: the current image shrinks and slides away, the next one grows to fill.
- Right-click menu: Next Image, Show in Finder, Rotation Interval, Add Folder…, Remove, Locate…, Quit.
- Opening Deck6 again brings the widget to the current desktop with a pulse.
- Never appears on a full-screen app's Space; waits for the next regular desktop.
- Settings saved to `~/Library/Application Support/Deck6/`.
