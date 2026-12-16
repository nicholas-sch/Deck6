---
title: "Deck6 — Product & Technical Spec"
status: final draft
version: 1.5
updated: 2026-12-16
platform: macOS 13+
tags:
  - project
  - spec
---

# Deck6 — Product & Technical Spec

> [!NOTE]
> **Priorities:** `P0` = first working version (MVP) · `P1` = public v1.0 · **Later** = after v1.0.

## 1. Overview

Deck6 puts a rounded picture widget on your Mac desktop that works like an iPhone widget stack. It holds up to six **folders**, and each folder shuffles through its images on its own schedule. Scroll vertically to flip between folders, horizontally to flip between images. Right-click for everything else.

It has no Dock icon and no menu bar icon, never steals focus, and uses almost no CPU or memory.

**GitHub one-liner:** *An iPhone-style widget stack for your Mac desktop: up to six image folders, native and featherweight.*

## 2. Goals & non-goals

**Goals**
- Feels like Apple made it: native menus, native blur, Apple's corner shape, Apple-style limits.
- Featherweight: smooth on a 2017 MacBook Pro with 8 GB of RAM.
- Set and forget: add folders once; it starts at login and keeps going.
- Ships properly: a download on GitHub that anyone can install from the README.

**Non-goals**
- Not a photo manager or editor. It never changes your files.
- No internet, accounts or online sources.
- No videos or GIFs.
- No settings window. The right-click menu is the only settings UI.
- macOS only.

## 3. Terms

| Term | Meaning |
|---|---|
| **Widget** | The rounded picture window on your desktop |
| **Folder** | A folder on your Mac that the widget shows. One folder per page, up to 6 per widget |
| **Image** | A picture file inside a folder |
| **Page dots** | The small dots beside the widget that show which folder you're on |
| **Shape** | The widget's aspect ratio: Square, Portrait, Landscape, Tall or Wide |
| **Usable screen area** | The screen minus the menu bar and the Dock |
| **Safe margin** | The 24 pt gap (the menu bar's height) the widget always keeps from the edges of the usable screen area |
| **pt** | macOS screen points. On Retina screens, 1 pt = 2 pixels |

## 4. Platform

- **Swift + AppKit** (Apple's own app framework), built with **Swift Package Manager** and Apple's **Command Line Tools**. No Xcode, no third-party libraries.
- **macOS 13 Ventura or later**, Intel and Apple Silicon, as one universal app.
- **Why native:** it's the only option with real macOS menus, the real system blur and Apple's exact corner shape, and it's the lightest: roughly 20–40 MB of memory and ~0% CPU when idle.
- **Why not a "real" macOS widget:** Apple's desktop widgets need macOS 14 and can't do custom scroll animations or free resizing. Deck6 is a tiny app that behaves like a widget.

### 4.1 Dev Mac & toolchain
- MacBook Pro 13" 2017 (A1708): dual-core Intel Core i5, Intel Iris Plus 640, 8 GB RAM, macOS 13.7.8.
- Command Line Tools installed, **Swift 5.8.1**. All code must compile with Swift 5.8.
- No editor needed: Claude Code (the **Code** tab in the Claude desktop app) writes, builds and runs the app.
- Fallback: GitHub Actions (free cloud Macs for public repos) can build the app if local builds ever fail.

## 5. The widget

### 5.1 Presence
- `P0` Sits on the **desktop layer**: above the wallpaper and desktop icons, below every app window.
- `P0` **No Dock icon, no menu bar icon.** Not in ⌘-Tab or the ⌘-` window cycle.
- `P0` **Never steals focus.** Scrolling, dragging or right-clicking it leaves your current app active.
- `P0` **Lives on one desktop (Space)**: the one you put it on. It doesn't appear on your other desktops.
- `P0` Stays visible with Show Desktop and stays in place in Mission Control. Not shown over full-screen apps.
- `P0` **Never joins a full-screen app's Space.** If Deck6 starts, or is opened again, while a full-screen app is in front, the widget waits and appears on the next regular desktop you switch to.
- `P0` **Open Deck6 again** (from Spotlight, Launchpad or Finder) to bring the widget to the desktop you're on, with a short pulse. This is how you find it, or move it to another desktop. From a full-screen app it does nothing. *(Moved up from `P1`; done in M1.)*
- After a restart, the widget appears on the desktop that's active when Deck6 starts (usually Desktop 1). macOS doesn't let apps choose a desktop.
- `P0` Only one copy of Deck6 runs at a time.

### 5.2 Look
- `P0` **Apple's rounded-square shape** (the "squircle"): corners ease into the edges with continuous curvature, like app icons and widgets.
- `P0` **Fixed corner radius: 46 pt at every size (38 pt at the smallest, 170)**, like Finder windows: resizing changes the sides, never how round the corners look. Not a user setting.
- `P0` At rest, the image **fills the widget edge to edge**.
- `P0` **Glass background**, visible only around the images during a scroll or an image change, and behind empty or placeholder states. It's the native macOS blur (nearly free on macOS), the HUD material at full strength (picked by eye from a side-by-side comparison), following Light/Dark mode. It turns solid when "Reduce transparency" is on.
- `P0` **Soft shadow**, drawn by Deck6 (not the window server: its shadow can't be tuned and gets a hard rim in Dark mode), so the widget stands apart from busy wallpapers. Shaped like an active macOS window's shadow, a little lighter: dropped well below, so the top corners are nearly clear and it's heaviest under the middle. It moves with the widget (wiggle, pulse). The window has transparent padding for it (40 pt above, 56 pt at the sides, 80 pt below); the page dots sit in it. Clicks on the shadow itself don't reach the desktop.

### 5.3 Shapes
`P0` Square only · **Later** the other four (after v1.0).

| Shape | Ratio |
|---|---|
| **Square** (default) | 1:1 |
| **Portrait** | 3:4 |
| **Landscape** | 4:3 |
| **Tall** | 9:16 |
| **Wide** | 16:9 |

- The menu shows the names only. The ratio is always locked, so nothing is ever stretched.
- Changing shape keeps the **top-left corner** where it is and the **short side** the same length, then nudges the widget back inside the size limits and the safe area if needed.

### 5.4 Sizes

`P0` Five fixed sizes, so widgets always match (also when more widgets arrive). The size is the short side:

| Short side | |
|---|---|
| 170 pt | smallest |
| 240 pt | default |
| 300 pt | |
| 364 pt | 2 × 170 + one margin, so two of the smallest line up with one of these |
| 440 pt | only on displays where it fits (just fits a 13" MacBook with the Dock showing) |

- `P0` A size is offered on a display only if it fits there: width ≤ 45% of the usable width **and** height ≤ 56% of the usable height (raised from 50% to try the largest size on a 13" MacBook; revisit with the other shapes). Worked out for each display, and again when the resolution or the Dock changes. If the widget no longer fits, it steps down to the largest size that does.

### 5.5 Position
- `P0` First launch: top-left of the main display's usable area, inset by the safe margin (macOS puts desktop icons on the right).
- `P0` **Safe margin: 24 pt**, the height of the menu bar. The widget can never be dragged or resized past it. The margin also leaves room for the page dots.
- `P0` **Magnetic margins:** let go within 24 pt of a margin and the widget glides onto it (onto a corner when near two). *(Moved up from `P1`.)*
- Later, with more widgets: a widget let go near another lines up with its edge, one margin apart.
- `P0` Position, size and display are remembered. The display is the widget's **home**: if it's missing (at launch or when unplugged), the widget stands in on the main display at the same relative position, and goes back to its exact spot when the home display returns. Only moving or resizing the widget yourself changes its home. (Saved as `display`, `origin` and `relative` in `config.json`.)

### 5.6 Adjust mode, moving
Moving and resizing happen only in **Adjust mode**, so a stray click or drag can never move the widget.
- `P0` Press and hold the widget (~0.5 s, without moving). The widget shrinks slightly (~97%) and wiggles like iOS icons (a small looping rotation, done by the graphics chip), and one corner handle appears: a bent pill hugging the corner that faces the middle of the screen. With Reduce Motion on, it shrinks but doesn't wiggle.
- `P0` In Adjust mode, drag anywhere on the widget except the corners to move it. It follows the pointer live and can be dragged to another display.
- `P0` Leave Adjust mode by clicking anywhere outside the widget, right-clicking (the menu then opens as usual), or after 7 s without input. There's no Done item. (Noticing the outside click uses a global mouse monitor, which needs no permission.) Switching desktops, sleep, lock and display changes also end it.
- `P0` Scrolling and rotation are paused in Adjust mode.
- `P0` Outside Adjust mode, dragging the widget does nothing.

### 5.7 Resizing
- `P0` **Only in Adjust mode, and only the corners resize.** Drag any corner (not just the one with the handle), like a normal window: the opposite corner stays fixed and the shape stays locked. The edges never resize.
- `P0` The corner grab zone reaches slightly beyond the rounded corner, so it's easy to hit.
- `P0` **Magnetic sizes:** it follows the pointer, but near each size (within ~24 pt) it sticks firmly (moving only 6% as far as the pointer) until you pull away; in between it follows the pointer, faster, to catch up. Only sizes that fit the size limits and the safe margin. On release it glides to the nearest size, and onto a margin if close. The wiggle pauses while resizing.
- `P0` The image scales smoothly while you drag, then re-renders sharp at the new size when you let go.

## 6. Folders & images

### 6.1 How folders work
Deck6 shows folders that already exist on your Mac. It never copies or moves your images.

1. Make a folder in Finder for each set of images (one per mood board, for example), anywhere you like: Documents, Pictures, an external drive. Save or drag images into it.
2. Right-click the widget → **Add Folder…** and pick the folder in the standard macOS picker (⌘-click to pick several at once; past 6, only the first ones are added). A line at the top says *"Choose folders of images. Deck6 shows the images inside them."* The picker opens where you last chose a folder (Pictures the first time) and has a **New Folder** button.
3. From then on, manage images in Finder. Add or delete images and the widget updates by itself.

It's the same pattern as macOS's own Wallpaper settings ("Add Folder…").

- `P0` The same folder can be added more than once; each copy has its own shuffle and rotation interval.
- `P0` **Max 6 folders per widget.** At the limit, "Add Folder…" is greyed out, with a tooltip saying why.
- `P0` **Up to 10,000 images per folder.** Only file names are read up front and images load one at a time, so even a full folder stays fast. A bigger folder shows a message instead of images (§9).
- `P0` A new folder goes **right after the current one**, and the widget scrolls to it.
- `P0` **Rearrange** folders with **Move Up** / **Move Down** in the right-click menu.
- `P0` Removing a folder from the widget never touches the files.
- `P0` A folder with one image works as a single picture. Set its rotation to **Never** to keep any folder still.
- `P0` Each folder remembers which image it's on, so you see the same image after a restart.

### 6.2 Supported files
- `P0` Still images: JPEG, PNG, HEIC/HEIF, WebP, AVIF, TIFF, BMP.
- `P0` Skipped: videos, GIFs, RAW camera files, PDFs, hidden files, and anything inside subfolders.
- `P0` Unreadable or absurdly large files (over 100 MB) are skipped and never crash the app.

### 6.3 How images are drawn
- `P0` **Fill:** the image covers the whole widget, centered and cropped to fit. Never stretched.
- `P0` **Decoded at display size.** A 12-megapixel photo takes about 48 MB of memory when fully decoded, but only 1–3 MB at widget size, and it decodes several times faster. So every image is decoded at exactly the pixel size the screen needs (Retina-aware), never at full size.
- `P0` **Only what's needed stays in memory:** the current image, the next one in this folder, and the current images of the folders above and below. That's about four images, plus one more for the second a transition lasts. Everything else is released right away and decoded again if it comes back, which takes a few hundredths of a second.
- `P0` Correct rotation for phone photos and correct colors (wide-color iPhone photos keep their color profile).
- `P1` Transparent images sit right on the desktop: the glass and the widget's shadow fade out (~0.15 s) as soon as one lands, and come back while scrolling. Their cards cast no square shadow.

### 6.4 Rotation
Each folder has its own rotation interval, set from the right-click menu while that folder is showing.

- `P0` **Image Change Frequency** (menu name; "rotation" in this spec): Every 30 Minutes · **Every Hour** (default) · Every 6 Hours · Every Day · Never.
- `P0` **Random order, like a shuffled deck of cards:** a folder shows every image once, in random order, then reshuffles. The same image never shows twice in a row, even across a reshuffle. Images added to the folder join the current round at a random spot ahead. The shuffled order is saved, so after a restart it carries on where it left off. Shuffling is instant, even with 10,000 images.
- `P0` Automatic changes use the **image change animation** (§7.3): the current image shrinks and slides away, and the next one grows to fill the widget.

**Timing** (`P0`):
- Each folder remembers when its image last changed. An image is due once the interval has passed in **real time**. Sleep, a locked screen and restarts all count.
- Nothing ticks in the background. Deck6 sets one wake-up for the moment the visible folder is due, like an alarm clock.
- When the Mac wakes, the screen unlocks or Deck6 starts, every folder whose time has passed moves forward **one image** (never a burst) and its clock restarts from then. The folder on screen keeps its old image for ~1.5 s, then changes with the image change animation, so you see it happen.
- While the screen is off or locked, nothing changes (nobody would see it), but the clock keeps running.
- Folders out of view follow the same rule. If a folder's time passed while you were looking at another one, it's **already showing its new image** when you scroll to it; nothing changes in front of you.
- A change never interrupts a scroll, drag or resize. It waits until you're done.
- Swipes and Shift + wheel steps restart that folder's clock.

*Example:* rotation Every Day. An image appears Monday 08:00. The Mac sleeps from Monday 23:00 to Tuesday 08:30. On waking, 24.5 hours have passed, so the next image shows at once, and the following change is due Wednesday 08:30.

### 6.5 Live folder updates
- `P0` New or deleted images show up within a second or two. No restart, no refresh button.
- `P0` If the current image is deleted, the folder moves on to the next one, with the image change animation if it's on screen.
- `P0` Changes that arrive during a scroll, drag or resize wait until it's done.
- `P0` A folder moved to the Trash counts as deleted (“can't be found”); putting it back, or reconnecting its drive, brings it back by itself.
- `P0` Renamed or moved folders keep working (Deck6 remembers folders with a macOS bookmark, not just a path).

## 7. Interaction

### 7.1 Gestures

| Action | Result |
|---|---|
| Scroll up/down (trackpad or mouse wheel) | Previous / next folder |
| Scroll left/right (trackpad, or Shift + mouse wheel) | Previous / next image in this folder |
| Right-click, Control-click or two-finger click | Menu (§8) |
| Drag (in Adjust mode) | Move |
| Drag a corner (in Adjust mode) | Resize |
| Drag outside Adjust mode | Nothing |
| Click or double-click | Nothing, ever (no accidental actions) |
| Press and hold (~0.5 s) | Adjust mode (§5.6) |
| Hover | Nothing (the Adjust-mode corner handle shows where to resize; no resize cursor) |

All `P0`.
- Direction follows the system's **Natural scrolling** setting.
- A gesture locks to the direction it starts in, so a vertical swipe never changes the image by accident.

### 7.2 Switching folders
- `P0` **Trackpad:** the stack follows your fingers (movement counts 2×, the same as sideways, so a short swipe goes a long way). Keep dragging and it rolls on through the folders. When you let go it **lands at once**, with no lingering glide (macOS's momentum is ignored):
  - A tiny flick (under ~14 pt) does nothing at all: the card doesn't even shrink.
  - Stopped before letting go: it settles on the nearest folder.
  - Still moving when you let go: **exactly one folder** in that direction, however small or hard the flick, like the iPhone stack. A flick during a landing counts one more from where the stack was heading, so rapid flicks each count (at most two folders ahead). The landing carries on at your fingers' speed (a hard flick lands a little quicker), never pausing. A landing never wraps all the way round.
  - Touching a moving stack grabs it after only a few points of movement, right where it is (position and size), in the direction you move, so flicks follow each other without waiting and switching between up/down and sideways works.
  - **Rapid sideways flicks** can outrun decoding: the stack then holds (shrunk, as mid-swipe) until the next image is ready, up to ~0.5 s, and carries on, instead of bouncing back.
  - **Never shows an empty card:** a folder whose image isn't decoded yet resists like the end of a list (a quarter of the movement, at most ~10% of a step) and a landing or wheel step toward it becomes a small bounce. It lets go as soon as the image is ready. Images move with their cards, so the picture on screen never switches mid-scroll.
- `P0` **Mouse wheel:** every notch plays exactly like a flick: one folder further than where the stack is heading, landing in ~0.22 s. A notch during a slide carries on from there at once; nothing queues, so it stops when the wheel stops (at most two folders ahead). **Fast spins** (notches less than ~0.2 s apart, the same for both directions) change folders and images at once, without animation, since no animation could keep up. Once spinning, it stays instant until the wheel pauses (~0.35 s), so no animation flashes in between. No notch is skipped: if an image isn't decoded yet, the shown picture stays until it is. Shift + wheel slides the image with a gentler start (~0.3 s) than a trackpad flick, so it visibly slides rather than vanishing; back slides the previous image in from the left, like the trackpad. A notch during a Shift + wheel slide is lined up (one at most) and starts the moment the slide lands; the image after the sliding one starts decoding as the slide begins, so it's ready.
- `P0` **Wraps around:** after the last folder comes the first, like the iPhone stack.
- `P0` With only one folder, vertical scrolling does nothing and no dots appear.

### 7.3 Switching images: the image change animation
Changing images uses the same language as the stack (§7.4): shrink, move, grow, with the glass showing in between.

- `P0` **Next** (~0.6 s):
  1. The current image shrinks to ~86%, its corners shrinking in proportion (same shape as the widget), and the glass shows around it.
  2. It slides off to the left with a soft shadow. The next image is waiting underneath, already decoded, at ~60%, clearly smaller.
  3. The next image grows to fill the widget.
- `P0` **Previous:** the mirror. The current image shrinks, the previous image enters shrunk from the left on top, then grows to fill the widget (~0.6 s).
- `P0` While the top image slides away, the one underneath grows from ~60% to ~86%. When the slide ends it sits exactly where the top image started, so changes **roll on** seamlessly.
- `P0` **Trackpad:** the current image shrinks and follows your fingers (2×, so small fidgets show). Keep swiping and it rolls through more images. On release it lands at once by the same rules as §7.2 (slow: nearest image; flick: one image; sent rolling: one more). Each image passed counts as one Next or Previous.
- `P0` **Shift + mouse wheel:** every notch is one image, queued like §7.2.
- `P0` Automatic changes play the same animation, a little slower (~0.8 s).
- `P0` An image that isn't decoded yet resists like §7.2 instead of showing an empty card.
- `P0` **Previous** steps back through images this folder already showed. Deck6 remembers the last 50 (just their file names). With nothing (more) remembered, e.g. a folder just added, it steps backward through the shuffled order instead, so Previous never runs out either; only a folder with one image bounces back. **Next** never runs out, because the shuffle keeps going.
- With **Reduce Motion** on, a simple crossfade replaces it.
- No page dots for images.

### 7.4 The stack animation
Used when switching folders.

1. **At rest:** the image fills the widget.
2. **Scroll starts:** the image shrinks just a little, to ~95%, revealing the glass background. Its corner radius shrinks **in proportion**, so it keeps the widget's shape. The dots fade in.
3. **While swiping:** the column of images (previous folder above, next folder below) slides with your fingers. Size follows position: the folders above and below wait at ~55%; the folder you leave keeps shrinking down to ~80% at the halfway point, while the one you scroll to grows in mirror image, back to ~95% as it reaches the middle.
4. **Release:** it lands at once on the folder chosen by §7.2, settling in ~0.2 s per folder with barely any overshoot.
5. **Settle:** the new image grows back to fill the widget (~0.2 s). The dots fade out 1 s later.

- A wheel step plays the same sequence automatically (~0.5 s); queued steps glide on without growing in between.
- **Never blocks a scroll:** touching the trackpad mid-animation catches the stack where it is on screen and follows from there. A swipe in the *other* direction (e.g. vertical during an image change) waits for the running animation to finish, then starts smoothly; snapping the animation to rest looks like a cut. Automatic changes also finish first (under a second).
- With **Reduce Motion** on, a simple crossfade replaces it.
- Target: a steady **60 fps** on the dev Mac. Only position, size and opacity are animated, which the graphics chip handles.

### 7.5 Page dots
- `P0` A vertical column of dots just **outside the widget's right edge**, vertically centered, like the iPhone stack.
- `P0` One dot per folder (max 6). The current folder's dot is solid white; the others are faint. A soft shadow keeps them visible on light wallpapers.
- `P0` They fade in when a vertical scroll starts. The dots switch **like lights**: as the nearest folder changes, its dot lights up and the previous one dims (a quick ~0.1 s fade). Nothing slides. They fade out 1 s after the last scroll. They also show while the right-click menu is open.
- `P0` Shown only with 2 or more folders.

## 8. Right-click menu

The only settings UI. It opens beside the widget, vertically centered on it: to the right (past the dots) where there's room, otherwise to the left. A standard macOS menu: it looks and behaves like Finder's right-click menu and follows Light/Dark mode.

```text
Inspo · 12 of 48                    ← name, then position in grey; click = Show in Finder
──────────────────────────
Move                      [↑] [↓]
──────────────────────────
Image Change Frequency ▸    Every 30 Minutes
                       ✓ Every Hour
                         Every 6 Hours
                         Every Day
                         ───────────
                         Never
Add Folder…
──────────────────────────
Remove “Inspo”                      ← hold ⌥: Remove All Folders
──────────────────────────
About                               ← hold ⌥: Demo
Quit Deck6
```

| Item | What it does | Priority |
|---|---|---|
| Folder · position | Shows which folder the menu acts on. The position is grey, on the same line. The row highlights like a menu item; clicking it is **Show in Finder** (opens the folder with the current image selected). No tooltip | `P0` |
| Image Change Frequency ▸ | How often this folder changes image | `P0` |
| Add Folder… | Standard macOS folder picker; adds the folder after the current one | `P0` |
| Move [↑] [↓] | One row with two arrow buttons that move the current folder up or down the stack. The menu **stays open**, so you can move several places and watch the dots. The arrow that doesn't apply is greyed out (no tooltip). Shown only with 2+ folders | `P0` |
| (no Adjust item) | Adjust mode is press and hold only (§5.6). Hidden: holding ⌥ turns About into Demo | — |
| Remove "…" | Removes the folder from the widget (files untouched). No confirmation. | `P0` |
| Remove All Folders | Hidden: holding ⌥ (Option) turns Remove "…" into it. Removes every folder (files untouched): back to the first-launch state. No confirmation. Only with 2+ folders | `P0` |
| Shape ▸ | Square, Portrait, Landscape, Tall, Wide | Later |
| About | Standard macOS About window: icon, version, GitHub link | `P1` |
| Quit Deck6 | Quits completely | `P0` |

Open at Login has no menu item: Deck6 registers itself on the first launch (macOS shows a one-time "Login Item Added" notice), like a system app. To stop it, remove it in System Settings → General → Login Items, or delete the app.

- No **Next Image** item: swipes and Shift + wheel cover it.
- Items that don't apply are **hidden** (no folder items on an empty widget), except the Move arrows, which are greyed out at the ends.
- "Add Folder…" is the exception: at 6 folders it's greyed out with a tooltip, so the limit is explained.
- On a missing folder, the menu shows **Locate “Inspo”…** instead of the image items.

## 9. States & edge cases

| Situation | What you see | What happens |
|---|---|---|
| First launch, no folders | Glass widget with **Right-click to add Folder**, then smaller: "Swipe to browse · Hold to adjust" (left out when the widget is too small) | Right-click opens the menu |
| Folder has no images | **No images in “Inspo”** | Fills in by itself when images arrive |
| Folder has more than 10,000 images | **Too many images in “Inspo” (max 10,000)** | Shows again once the folder is under the limit |
| Folder renamed or moved | Nothing changes | The bookmark follows the folder |
| Folder deleted or drive unplugged | **“Inspo” can't be found** | Menu offers *Locate “Inspo”…* and *Remove*; recovers by itself if the drive returns |
| An image can't be opened | Nothing; it's skipped | The next image shows; if none work, a placeholder says so |
| Last folder removed | The first-launch state | — |
| Display disconnected | Widget moves to the main display | Same relative position, re-fitted |
| Resolution or Dock changes | Widget stays inside the safe area | Re-fitted |
| Widget hidden behind windows | Show Desktop (F11 or the spread gesture) | Or open Deck6 again (§5.1) |
| Mac asleep, screen off or locked | — | Rotation follows real time (§6.4) |
| Huge folder (10,000+ files) | No slowdown | Only names are read; images load one at a time |
| iCloud Drive files not downloaded | — | Only the image being shown is downloaded |
| First folder from Desktop, Documents, Downloads, iCloud Drive or an external drive | One macOS permission prompt for that area | Never asked again for anything in that area (§13) |
| Settings file damaged | Starts fresh | The broken file is kept as a backup; never a crash |
| Light/Dark mode switch | Glass, dots and menu adapt instantly | — |

## 10. Settings storage

- `P0` Saved in `~/Library/Application Support/Deck6/config.json`: human-readable and kept across restarts and updates.
- `P0` Saved automatically after each change (at most once per second), written safely so a crash can't corrupt it.
- `P0` Has a `schemaVersion` so later versions can upgrade it. Unknown fields are ignored; missing fields get defaults.
- `P0` Each folder's shuffled order is kept in a small file of its own next to `config.json`, so the main file stays short.

```json
{
  "schemaVersion": 1,
  "openAtLogin": true,
  "widgets": [
    {
      "display": "37D8832A-2D66-02CA-B9F7-8F30A301B230",
      "origin": { "x": 16, "y": 16 },
      "size": 240,
      "shape": "square",
      "currentFolder": 0,
      "folders": [
        {
          "id": "f1",
          "path": "/Users/you/Pictures/Deck6/Inspo",
          "bookmark": "base64…",
          "interval": "1h",
          "currentImage": "IMG_0211.jpg",
          "lastChanged": "2026-12-15T10:00:00Z"
        },
        {
          "id": "f2",
          "path": "/Users/you/Pictures/Deck6/Cars",
          "bookmark": "base64…",
          "interval": "1d",
          "currentImage": "porsche.jpg",
          "lastChanged": "2026-12-14T21:30:00Z"
        }
      ]
    }
  ]
}
```

`origin`: offset from the top-left of the display's usable area, in pt · `size`: the short side, in pt · `shape`: `square` `portrait` `landscape` `tall` `wide` · `interval`: `30m` `1h` `6h` `1d` `never` · `lastChanged`: when the folder's image last changed (drives §6.4). `widgets` is a list so more widgets can be added later without changing the format.

## 11. Performance budget

| Metric | Target | Ceiling |
|---|---|---|
| CPU when idle | 0% | < 0.5% average |
| Memory (Activity Monitor) | < 40 MB | 80 MB with 6 folders |
| Energy Impact (Activity Monitor) | ~0 when idle | "Low" while animating |
| Download size | < 5 MB | 10 MB |
| Launch to widget visible | < 0.5 s | 1 s |
| Animations | 60 fps on the dev Mac | No visible stutter |
| Wake-ups | One per image change | — |

- No polling, ever. Deck6 sleeps until its wake-up fires, a folder changes or you touch the widget.
- Images are decoded off the main thread at display size, and only the few on or near the screen stay in memory (§6.3).
- No wake-ups at all while the screen is off or a folder is set to **Never**.
- No network code and no third-party libraries.

**How to check:** open Activity Monitor, find Deck6, and watch the *CPU*, *Memory* and *Energy* tabs while it's idle, while scrolling and while resizing.

## 12. Accessibility
- `P1` **VoiceOver** reads the widget as "Deck6, Inspo, image 12 of 48". The menu is native, so it's fully accessible.
- `P1` **Reduce Motion:** crossfades instead of slides and springs.
- `P0` **Reduce Transparency:** a solid background instead of blur (automatic with the native blur).
- `P1` **Increase Contrast:** stronger page dots.

## 13. Privacy & permissions
- **Offline:** no networking code; Deck6 never connects to the internet.
- **Read-only:** it never moves, renames, edits or deletes your files.
- **No tracking:** no analytics, no crash reporting, no accounts.
- **Stores only** its settings, folder bookmarks and shuffle orders (§10).
- **Permissions:** macOS protects a few top-level areas: Desktop, Documents, Downloads, iCloud Drive and external drives. The first time you add a folder from one of them, macOS asks once for that whole area and remembers the answer, so a second folder in Documents doesn't ask again. Other places (Pictures, your home folder) need no permission. Deck6 doesn't ask for Full Disk Access, which is far more than a picture widget needs. Because v1 is ad-hoc signed, macOS may ask again after an update.

## 14. Shipping on GitHub

- **Repo:** [github.com/nicholas-sch/Deck6](https://github.com/nicholas-sch/Deck6), public. **License:** MIT: anyone may use the code as long as they keep your copyright notice, and you aren't liable for problems.
- `P1` **Download:** `Deck6-1.0.0.dmg` (open it, drag Deck6 to Applications), plus a `.zip`. One universal app for Apple Silicon and Intel, macOS 13+.
- `P1` **Signing:** ad-hoc signed (free). Apple Silicon Macs won't run apps with no signature at all.
- **First launch:** without Apple notarization, macOS warns the first time. On macOS 15 and later, people open **System Settings → Privacy & Security → Open Anyway** (the old right-click → Open trick is gone). The README shows this with screenshots, taken by a friend on a newer Mac.
- `P1` **Releases:** push a version tag (e.g. `v1.0.0`) and GitHub Actions builds the universal app, packages the DMG and publishes a GitHub Release with notes from `CHANGELOG.md`.
- **Versions:** `0.x` while building, `1.0.0` for the first public release.
- **Notarization** (Apple Developer Program, $99/year): not now. Only worth it if people use the app; it removes the first-launch warning and allows a Homebrew listing.

### 14.1 Repository layout

```text
deck6/
├── README.md               ← the GitHub front page
├── LICENSE                 ← MIT
├── CHANGELOG.md
├── CLAUDE.md               ← project rules Claude Code reads automatically
├── Package.swift           ← Swift package (no Xcode project)
├── Sources/Deck6/          ← app code
├── Resources/              ← Info.plist, AppIcon.icns
├── scripts/
│   ├── build-app.sh        ← builds Deck6.app
│   └── make-dmg.sh         ← packages the .dmg
├── docs/
│   ├── SPEC.md             ← this document
│   └── images/             ← screenshots, demo GIF
└── .github/workflows/
    └── release.yml         ← automatic releases
```

### 14.2 README checklist
- [ ] Name, one-liner and a **10-second demo GIF** at the top (flip folders, swipe images, resize)
- [ ] Features (5 bullets)
- [ ] Download & install, with first-launch screenshots
- [ ] How to use: make a folder, Add Folder…, scroll, swipe, drag, resize, right-click
- [ ] Requirements: macOS 13+, Intel and Apple Silicon
- [ ] Privacy: offline, read-only
- [ ] Build from source: Command Line Tools + `scripts/build-app.sh`
- [ ] License and credits ("Inspired by iOS widget stacks")

### 14.3 Branding & icon
- No Apple or Pinterest names or logos in the name, icon or README title. "Inspired by iOS widget stacks" is fine.
- **Icon:** two images mid-scroll, one overlapping the other, no dots: the reference screenshot, stylized. Made in Inkscape as a 1024 × 1024 master on Apple's macOS icon grid, then converted to `.icns` with macOS's built-in `iconutil`.
- SF Symbols can't be used in app icons or logos (Apple's license); inside the app they're fine.

## 15. Roadmap

Claude Code writes the code; you test, give feedback and make the calls. A session is roughly 1–3 hours.

### M0 — Setup · ~30 minutes
- ✅ Command Line Tools installed, Swift 5.8.1
- ✅ GitHub repo `nicholas-sch/Deck6` with README and MIT license
- ✅ Project folder `/Users/nicholas/dev/deck6`
- Save this spec as `docs/SPEC.md`, open the folder in Claude Code, connect it to the GitHub repo, and have Claude Code write `CLAUDE.md`
- **Done when:** a blank test window builds and opens

### M1 — First image · 1–2 sessions
- Desktop-layer window: squircle corners, shadow, no Dock icon, never steals focus, one desktop only
- One folder: fill, display-size decoding, shuffle, rotation with the real-time logic, the image change animation
- Menu: header, Add Folder…, Remove, Next Image, Show in Finder, Rotation Interval, Quit
- Settings saved and restored
- **Done when:** your folder is back after a restart, memory is under 40 MB and idle CPU is 0%

### M2 — The stack · 2–3 sessions
- Up to 6 folders, Move Up / Move Down
- Trackpad and mouse-wheel switching with wrap-around, the stack animation, page dots, glass background
- Swiping between images (the card follows the trackpad), Previous; the empty state
- **Done when:** flipping folders and images feels like the iPhone stack on a trackpad *and* a mouse

### M3 — Widget behavior (MVP: all `P0` done) · 1–2 sessions
- Adjust mode (wiggle, Done), move, corner resize, size limits, safe margin, multiple displays
- Live folder updates, missing/empty placeholders, sleep and lock handling
- **Done when:** every `P0` item works and the performance budget (§11) is met

### M4 — Polish & ship v1.0 (all `P1` done) · 2–3 sessions
- Open at Login, About, magnetic margins, "open again" to bring the widget over, transparent PNGs, accessibility
- App icon, README with demo GIF, automatic releases
- Friends test on Apple Silicon and newer macOS, then tag `v1.0.0`
- **Done when:** a stranger can install and use it from the README alone

**Rough total:** 7–11 sessions.

### Later
- Shapes: Portrait, Landscape, Tall and Wide (§5.3). Square only in v1.0.
- *Dropped:* the delayed diagonal resize cursor. The Adjust-mode corner handle does that job.
- More than one widget (max 4)
- Smart crop: keep faces and subjects in frame with Apple's on-device Vision framework (about one session)
- Glass rim: a hairline Liquid Glass-style edge highlight (evaluate after v1.0)
- Better separation from the wallpaper (glass rim, stronger shadow or darker edge)
- Double-click to hide the image (the widget goes transparent)
- Videos and GIFs mixed into folders
- **Drop a folder on the widget to add it.** Cheap with public APIs (the panel accepts file drops; no permission). Risk: a drag between Finder windows that ends on the widget by accident adds a folder; acceptable because adding is harmless and Remove undoes it, or accept drops only in Adjust mode. Needs a confirmation (a short pulse and the new folder sliding in) and a message when the widget is full. Dropping *images* to copy or move them into a folder is out: Deck6 never writes to user folders.
- Animate Move ↑ / Move ↓ (the folder visibly trades places).
- **Rearrange view:** a menu item that expands the widget to show all its folders at once (images shrunk to fit inside the safe area), where you drag folders into a new order. Would replace Move ↑ / Move ↓.
- Notarization and Homebrew, if people use it

### Risks to check early
- **One-desktop behavior (M1):** confirm macOS keeps a desktop-layer window on a single desktop. Fallback: show it on all desktops.
- **"Open again" bringing the widget to the current desktop (M4):** confirm it works with the window settings chosen in M1.
- **Newer macOS and Apple Silicon (M4):** the dev Mac can't run macOS 14+, so friends test there.

## Appendix A — Engineering notes

*Guidance for Claude Code. Exact values get fine-tuned on screen during development.*

### Architecture

```mermaid
flowchart TD
    A["App controller<br>launch, login item, displays"] --> S[("config.json")]
    A --> W["Widget controller"]
    W --> N["Widget window<br>desktop layer, borderless"]
    N --> V["Stack view<br>images, dots, glass"]
    W --> M["Right-click menu"]
    W --> T["Rotation wake-up"]
    W --> F["Folder reader<br>list, shuffle, watch"]
    F --> L["Image loader<br>decode at display size"]
    L --> V
```

### Window
- Agent app: `LSUIElement = YES` in Info.plist, so there's no Dock icon and no menu bar.
- `NSPanel` with `[.borderless, .nonactivatingPanel]`; `level = CGWindowLevelForKey(.desktopIconWindow) + 1`; `isOpaque = false`; `backgroundColor = .clear`; `hasShadow = false` (Deck6 draws its own shadow: a layer with a fixed `shadowPath` in the window's transparent padding); `hidesOnDeactivate = false`.
- **One desktop:** don't use `.canJoinAllSpaces`. Start with `collectionBehavior = [.stationary, .ignoresCycle]` and verify the window stays on its Space, stays visible with Show Desktop and stays put in Mission Control. If it floats across Spaces, try `.managed`. Fallback: `.canJoinAllSpaces`.
- **Open again:** in `applicationShouldHandleReopen` (and when a second copy launches, via a distributed notification), temporarily add `.moveToActiveSpace`, order the panel front, pulse it, then restore the normal behavior.
- **Full-screen Spaces:** macOS has no public API to tell them apart, so Deck6 looks for the Dock's full-screen backdrop window (`CGWindowListCopyWindowInfo`: owner `Dock`, level `kCGDesktopWindowLevel + 1`, covering the display). Owner, level and bounds need no permission. It fails safe: if the list can't be read or nothing matches, the widget is placed normally. While the active Space is full-screen, the panel isn't ordered in; it's shown on the next `activeSpaceDidChangeNotification` that lands on a desktop.
- `acceptsFirstMouse(for:)` returns `true` so right-click and drag work without activating the app. Activate the app before showing the folder picker, otherwise it can open behind other windows.
- Single instance: check `NSRunningApplication` for the bundle ID at launch.

### Drawing
- Squircle: `layer.cornerCurve = .continuous`.
- Glass: `NSVisualEffectView` with `material = .sidebar` (light tint; blur strength isn't adjustable with public API), `blendingMode = .behindWindow` and `state = .active` (the panel is never key, so the default state would render it flat). Hidden while an image fully covers it.
- Proportional corners: animate the image layer's `bounds` and `cornerRadius` together (radius × the same scale), not a scale transform.
- Animation: Core Animation, animating position, bounds, corner radius, opacity and shadow only. Two animations: the stack (folders, vertical) and the image change (images, horizontal).
- Image change: two image layers plus a shadow layer, one keyframe group each. The outgoing layer's `bounds` and `cornerRadius` shrink (0–30%), then its `position` slides off left (20–75%); the incoming layer waits smaller underneath, already decoded, and grows to fill (65–100%). For Previous, the incoming layer enters shrunk from the left on top, then grows. The glass is shown for the duration.

### Images
- ImageIO `CGImageSourceCreateThumbnailAtIndex` with `kCGImageSourceThumbnailMaxPixelSize` = widget size × backing scale, plus `kCGImageSourceCreateThumbnailWithTransform` and `kCGImageSourceCreateThumbnailFromImageAlways`.
- Decode on a background queue. Keep at most ~4 decoded images (current, next in this folder, current image of the folder above and below) plus one during a transition; release everything else. Re-decode when a resize ends.
- When a scroll starts, check the neighboring folders: if one is overdue, advance it and decode its new image before it comes into view.

### Rotation & shuffle
- Per folder: `interval`, `currentImage`, `lastChanged`. An image is due when `now − lastChanged ≥ interval`.
- Folder limit: if a folder lists more than 10,000 images, show the too-many state and don't build a shuffle. Shuffling is a Fisher–Yates pass over file names: well under a millisecond at 10,000.
- Shuffle bag per folder: an ordered list of file names plus a position, saved in `order/<folder-id>.json` next to `config.json`. At the end of a round, reshuffle so the first image isn't the last one shown. Keep the last 50 shown names for Previous. New files go in at a random position after the current one; deleted files are removed.
- One `Timer` for the visible folder's due time, with ~10% tolerance. No timer when the interval is Never.
- On system wake (`NSWorkspace.didWakeNotification`), display wake (`NSWorkspace.screensDidWakeNotification`), screen unlock (`com.apple.screenIsUnlocked`) and launch: advance each overdue folder by exactly one image and set `lastChanged = now`. The visible folder waits ~1.5 s first, so the last image stays on screen for a moment, then changes with the image change animation.
- While the screen is asleep or locked, don't change images; the check on return catches up.
- If the clock jumps backwards (`now < lastChanged`), reset `lastChanged = now`.

### Input
- `scrollWheel(with:)`: `hasPreciseScrollingDeltas` tells trackpad from wheel.
  - Trackpad deltas × 2 vertical, × 2.4 horizontal. Lock the axis after ~6 pt of movement.
  - Trackpad, vertical: the strip tracks the fingers and rolls across folders (re-centering on the nearest one past half a step). On `.ended`, measure the finger speed over the last ~80 ms and pick the landing card at once: under ~0.6 cards/s → nearest; otherwise, for a short gesture (< half a card) one card past where the running animation was heading (`origin`, 0 at rest; capped at ±2), for a longer drag the next card in the release direction (a single movement in the window still counts). The landing uses the settle curve with a duration matched to the release speed (0.18–0.3 s). Gestures under 14 pt are ignored; while the stack animates the threshold is 4 pt, then it's caught (cards frozen at their presentation values; eased into the tracking layout, or laid out at once if the catch re-centered). Momentum events are ignored.
  - Trackpad, horizontal: the same, rolling image by image; settle by the halfway rule.
  - A gesture that starts mid-animation reads the cards' presentation layers and continues tracking from there. Each image passed calls Next/Previous on the folder.
  - Wheel (or Shift + wheel): every event is a synthetic flick (20 cards/s) through the same begin/catch/land path as the trackpad. No queue.
- Move and resize (Adjust mode only): custom `mouseDown` / `mouseDragged` tracking with corner hit zones; clamp to the limits and the safe margin on every event. Wiggle: a repeating `transform` keyframe animation (97% scale, ±1.2°) on the widget layer. Exit on `NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown)` (no permission needed for mouse events). The 7 s timeout is a one-shot `DispatchWorkItem` that exists only while adjusting.

### System
- Folder watching: one FSEvents stream for all folders (`FolderWatcher`, latency 1 s, `WatchRoot`), only the changed folders re-read (names only); `didMount`/`didUnmount` re-resolve every folder.
- Folders stored as `URL.bookmarkData()` plus the path; resolve at launch and refresh stale bookmarks.
- Folder picker: `NSOpenPanel` with `canChooseDirectories`, `canCreateDirectories` and a `message`. No fixed `directoryURL`: the panel remembers the last location (Pictures the first time).
- Displays: identify with `CGDisplayCreateUUIDFromDisplayID`; listen for `NSApplication.didChangeScreenParametersNotification`.
- Login item: `SMAppService.mainApp`.

### Build
- SwiftPM executable target; Swift 5.8 compatible; deployment target macOS 13; zero dependencies.
- Bundle ID: `io.github.nicholas-sch.deck6`.
- `scripts/build-app.sh`: `swift build -c release`, assemble `Deck6.app` (binary, Info.plist, icon), then ad-hoc sign with `codesign --force --sign - Deck6.app`.
- Universal binary: build `arm64` and `x86_64` separately and merge with `lipo` (locally or in GitHub Actions).
- `scripts/make-dmg.sh`: `hdiutil create`, with an Applications shortcut inside the DMG.

## Appendix B — Reference images

Screenshots go in `docs/images/` when the repo is set up.

- **Stack mid-swipe** (iPhone Pinterest widget): two images inside a dark rounded container. The outgoing image slides up and is clipped by the top edge; the incoming one is shrunk, with its own rounded corners and a gap around it. Page dots sit outside the right edge, the last one highlighted.
- **Widget at rest** (iOS 26): a small square widget, image edge to edge, squircle corners.
