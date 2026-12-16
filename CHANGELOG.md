# Changelog

> **Status:** v1.0.5 released. **Later:** a second widget, shapes, a release workflow. See `docs/SPEC.md` §15. Dev aid: run `DECK6_TRACE=1 build/Deck6.app/Contents/MacOS/Deck6` to log scroll events and stack decisions to stderr.

## [1.0.5] – 2026-12-16

- Switch direction mid-landing: a sideways swipe while a folder is still landing (or an up/down swipe during an image change) catches it smoothly instead of being ignored. The landing card glides into the new swipe; the others carry on and fade out.
- A moving stack is grabbed early only when the swipe is clearly in its direction, so a sideways swipe no longer gets stuck going up and down.
- Right-clicking while a folder is still landing opens the menu for that folder.

## [1.0.4] – 2026-12-16

- "Change Image" is now "Image Change Frequency", so it reads as a setting.
- The menu header reads "Inspo – 12 of 48".

## [1.0.3] – 2026-12-16

- No Adjust item in the menu: press and hold the widget to move or resize it.
- The folder name at the top of the menu opens it in Finder on a single click (now a standard menu item).

## [1.0.2] – 2026-12-16

- The DMG window shows how to open Deck6 the first time: Move it to Applications, then right-click → Open.
- The README says the same right under the download link.
- No Open at Login item: Deck6 starts at login from the first launch (remove it in System Settings → Login Items).

## [1.0.1] – 2026-12-16

- The menu item is now just "About".
- The folder name at the top of the menu opens it in Finder on a single click.

## [1.0.0] – 2026-12-16

First release.

### M4: Polish
- Rounder corners: 46 pt, 38 pt at the smallest size.
- About Deck6 in the menu, with a link to this page.
- README with a demo GIF; the DMG opens with Deck6 beside an Applications shortcut.
- A hidden Demo (hold ⌥ on About) that plays a short tour for screen recordings.
- Open at Login, on from the first launch (macOS shows its own one-time notice); a menu item turns it off.
- Transparent images sit right on the desktop: the glass and the widget's shadow fade out as soon as one lands, and fade back while swiping. No square card shadow under them.
- Folders above and below start smaller (55%), and so does the image waiting underneath (60%).
- Accessibility: VoiceOver reads "Deck6, Inspo, image 12 of 48"; Increase Contrast strengthens the page dots; with Reduce Motion, stepping back works too.
- Shapes moved to after v1.0; the delayed resize cursor is dropped (the corner handle does its job).

### M3: Widget behavior
- Adjust mode: press and hold; the widget shrinks and wiggles, with a corner handle tinted from the image. Ends on an outside click, a right-click, 7 s without input, a desktop switch, sleep, lock or a display change. Reduce Motion: shrink, no wiggle.
- Move in Adjust mode, across displays; corner resizing with five fixed sizes (170–440 pt) that stick magnetically; size limits per display; 24 pt safe margin; magnetic margins on release.
- Fixed 36 pt corners at every size; Deck6 draws its own soft shadow.
- Remembers the home display and stands in on the main display while it's missing.
- Live folder updates (one FSEvents stream): new and deleted images, the current image deleted, renamed or moved folders, Trash and back, drives coming and going. Changes wait for a scroll, move or resize to finish.
- After wake, unlock or launch, the visible folder keeps its old image ~1.5 s, then changes with the animation.
- Add several folders at once (⌘-click); the same folder can be added twice. The widget scrolls to the new folder.
- First-launch guide: "Right-click to add Folder", plus tips when the widget is big enough.
- App icon.

#### P0 and performance check (2026-12-16)
Tested with 6 folders of 4032 px JPEGs, one of them with 9,000 files, on the dev Mac (x86_64 build).

| §11 metric | Target | Measured |
|---|---|---|
| CPU when idle | 0% | 0.0% over 60 s (CPU time flat) |
| Memory | < 40 MB, 80 MB ceiling | 20–24 MB on screen, 48 MB peak during launch decoding |
| Wake-ups when idle | one per image change | ~5 per minute, none from a Deck6 timer (next change was 30 min away) |
| CPU during an image change | "Low" energy | 6.6% peak for the second it plays |
| Launch to widget on screen | < 0.5 s, 1 s ceiling | 0.39–0.43 s empty or with 5 normal folders; ~0.58 s with the 9,000-file folder (read before the window shows); 1.3 s on the first launch after a build |
| Download size | < 5 MB | 1.1 MB DMG, universal |
| Live update | 1–2 s | picked up within 3 s; rereading the 9,000-file folder costs ~0.2 s CPU once |

Checked: rename (bookmark follows), Trash and back, current image deleted (moves on), new images joining the round.
Fixed after the check: folder changes now also wait for a move or resize (§6.5), and Add Folder… scrolls the stack to the new folder (§6.1).
Still to confirm by eye: 60 fps while scrolling and resizing.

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
