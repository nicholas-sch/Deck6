# Deck6

An iPhone-style widget stack for the Mac desktop: up to six image folders, native and featherweight.
The full spec is `docs/SPEC.md`. It is the source of truth: read the relevant section before changing behavior, and follow its milestones (§15) and priorities (`P0` / `P1` / Later).

## Build & run

```bash
scripts/build-app.sh          # optimized build -> build/Deck6.app (ad-hoc signed)
scripts/build-app.sh --run    # build, quit the running copy, open the new one
scripts/build-app.sh --universal   # arm64 + x86_64 via lipo
scripts/make-dmg.sh           # build/Deck6-<version>.dmg (after --universal)
```

The script compiles with `swiftc` directly because SwiftPM 5.8 fails on this Command Line Tools install (`unable to lookup item 'PlatformPath'`). Keep `Package.swift` working for Xcode machines and CI. New source files are picked up automatically (`Sources/Deck6/*.swift`).

Settings live in `~/Library/Application Support/Deck6/` (`config.json`, `order/<folder-id>.json`). Delete that folder to get the first-launch state.

## Hard rules

- **Swift 5.8.1, Command Line Tools only.** No Xcode project. Code must compile with Swift 5.8: no `if`/`switch` expressions, no macros (`@Observable`, `#Preview`), no parameter packs, no `consume`/`borrowing`.
- **macOS 13 APIs only.** Anything newer must be behind `if #available` with a 13.0 fallback.
- **Swift + AppKit + Apple frameworks only.** No third-party packages, no SwiftUI for the widget.
- **No network code**, no analytics, no telemetry.
- **Read-only on user files.** Never move, rename, edit or delete anything in a user's folder.
- **No polling.** No repeating timers, no busy loops. One `Timer` for the visible folder's next change; everything else is event-driven (notifications, FSEvents, input). The only other one-shot is the 7 s Adjust-mode timeout, alive only while adjusting.
- **Featherweight.** Decode images with ImageIO at display size, off the main thread; keep only ~4 decoded images. Animate only position, bounds, opacity, transform and shadow with Core Animation.
- **Never steal focus.** The panel can't become key or main. Only activate the app for the folder picker, then hand focus back.
- **No settings window.** The right-click menu is the only settings UI; it's a plain `NSMenu`.
- Dev Mac is a 2017 Intel MacBook Pro (8 GB, macOS 13.7). Anything must be smooth there.
- **Never add a permission prompt** (screen recording, accessibility, full disk access).
- **Public macOS APIs.** If only a workaround exists, explain the options with trade-offs and ask before implementing.
- **Detection fails safe.** If it can't tell, fall back to normal behavior.
- **Surprises first.** When something surprising comes up, explain the cause and 2–3 options before changing code.

## Known workarounds

- **Full-screen Space detection** (`WidgetController.isFullScreenSpace(on:)`): macOS has no public API for it, so Deck6 looks for the Dock's full-screen backdrop window (owner, level and bounds only; no permissions). Approved. It must keep failing safe: when unsure, place the widget normally.

## Code layout

`Sources/Deck6/`
- `main.swift`, `AppController.swift`: launch, single instance, app lifecycle
- `Config.swift`: `config.json` model + `ConfigStore` (debounced atomic saves, shuffle-bag files)
- `Folder.swift`: one folder: bookmark resolve, scan, shuffle bag, history
- `ImageLoader.swift`: ImageIO decode at display size on a background queue
- `WidgetPanel.swift`: the desktop-level window
- `WidgetView.swift`: `RootView` (widget + dot gutter) and `WidgetView` (glass, message, input)
- `StackView.swift`: the three image cards; folder stack and image change animations, trackpad following
- `FolderWatcher.swift`: one FSEvents stream for the folders (live updates)
- `ScrollInput.swift`: trackpad and mouse-wheel interpretation (axis lock, flicks, wheel stepping)
- `PageDotsView.swift`: the page dots
- `MoveRowView.swift`: custom menu rows: the header (click = Show in Finder) and Move [↑] [↓] (keeps the menu open)
- `WidgetController.swift`: rotation timing, menu, wiring

## Working style

- Keep explanations to the user short; they ask for more when they want it.
- After a change, build with `scripts/build-app.sh --run` and tell the user exactly what to check on screen.
- Commit messages: short imperative summary line, body only when it helps.
- Update `CHANGELOG.md` when a milestone lands.
