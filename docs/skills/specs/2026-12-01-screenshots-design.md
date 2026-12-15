# Screenshots — macOS capture and annotation app — Design

**Date:** 2026-12-01
**Updated:** 2026-12-15 (restorable editable history annotations and base image)
**Status:** Approved
**Owner:** Vitor
**Supersedes:** none

## Problem

macOS can take screenshots, but annotating them and getting them somewhere useful
means a detour through Preview, or installing a heavyweight tool. This project is
a fast, keyboard-first, native menu bar app that captures, annotates, copies or
saves, and keeps a history — with a deliberately small, native UI.

Environment facts that shape the design:

- macOS 27.2.1, Xcode 27.2 at `/Applications/Xcode.app`, Swift 6.4.2, SDK 27.2.
  `xcode-select` still points at Command Line Tools; builds will use
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
- Workspace `/Users/vitor/Dev/screenshots` is empty and now a git repository.
- No Xcode project, no third-party dependencies installed.

## Goals

1. Screen, area and window capture with global shortcuts, default
   `⇧⌘1` / `⇧⌘2` / `⇧⌘3`, rebindable in settings.
2. Window captures composed onto a background: transparent, solid, or trimmed.
3. A full annotation editor (13 tools) that exports a flattened PNG, with
   `Esc` = copy and `⌘S` = save.
4. Persistent screenshot history with copy, paste-into-previous-app, edit and
   delete.
5. Settings: window background, launch at login, after-capture action, hotkeys,
   save location, filename template with date tokens.
6. Menu bar-only app (`LSUIElement`) with an SF Symbol status item.
7. Native and minimal: system materials, light/dark, no network access, no Dock
   icon.

## Non-goals

Scrolling capture, OCR, cloud upload, video/GIF, pin-to-screen, delay/self-timer,
cross-display area selection, App Store distribution, localization, a Dock icon.

## Design

### 1. Product surface

- `LSUIElement = YES`, `NSApp.setActivationPolicy(.accessory)`.
- Status item uses the template SF Symbol `camera.viewfinder`.
- Status menu:
  - Capture Screen — `⇧⌘1`
  - Capture Area — `⇧⌘2`
  - Capture Window — `⇧⌘3`
  - separator
  - History… — `⌘Y`
  - Settings… — `⌘,`
  - separator
  - Quit Screenshots — `⌘Q`
- Menu items show shortcut glyphs via `NSMenuItem.keyEquivalent`; the coordinator
  guards against double firing when the app is active.
- An application main menu is installed at launch so the menu bar is usable
  while a window is frontmost: App (About, Settings… ⌘,, Services, Hide, Quit),
  File (Close Window ⌘W), Edit (standard undo/redo, cut, copy, paste, delete and
  select all), Window (Minimize ⌘M, Zoom, History… ⌘Y, Bring All to Front). The
  status menu remains the entry point from other apps, and the capture shortcuts
  stay global.
- One `HUDPanel` (non-activating, `.floating`, bottom-center of the mouse
  screen) shows "Copied", "Saved to …" or an error for 1.4 s.
- Windows: `EditorWindow` (one per capture), `HistoryWindow` (singleton),
  `SettingsWindow` (singleton). Opening any of them activates the accessory app;
  after closing the last window the app keeps running in the menu bar.

### 2. Capture pipeline

`CaptureCoordinator` (main actor) owns the flow and an `isCapturing` guard:

```
shortcut → permission → capture → history.insert → after-capture action
```

`ScreenCaptureService` uses ScreenCaptureKit only:

- Resolve `SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)`.
- Exclude this app's windows with `SCContentFilter(display:excludingApplications:exceptingWindows:)`
  (or `desktopIndependentWindow` for window capture).
- Target display = the `SCDisplay` matching the `NSScreen` whose AppKit frame
  contains `NSEvent.mouseLocation` (matched by `displayID`); fallback to the main
  screen. `SCDisplay.frame` is Quartz (top-left origin) and must not be compared
  with AppKit mouse points.
- **Screen**: `SCScreenshotManager.captureImage` with output width/height in
  pixels = `SCDisplay.width/height` (points) ×
  `SCContentFilter.pointPixelScale`, `showsCursor = false`,
  `captureResolution = .best`.
- **Area**: a transparent, dimmed live overlay with a crosshair. Click and drag
  to define the rectangle (direction agnostic); the selection is punched clear
  with a 1 px accent border and a live "W × H" badge computed with the display
  filter's `pointPixelScale`. There are no handles and no
  move/resize after release. `Esc` cancels; a release smaller than 4×4 px cancels.
  On release, capture the display with ScreenCaptureKit and crop at the scale
  derived from the captured image
  (`scale = capturedWidth / SCDisplay.frame.width`, clamped to image bounds).
- **Window**: capture the frozen display, dim it, and outline the hovered window
  (visible, layer 0, ≥ 40×40 pt, center on the display, not ours) with the accent
  color plus an app-name badge. Click captures with
  `SCContentFilter(desktopIndependentWindow:)` at
  `window.frame × filter.pointPixelScale`, `ignoreShadowsSingleWindow = true`,
  `showsCursor = false`, then applies §3. `Esc` cancels.
- All output is normalized to sRGB.
- Overlays are borderless `NSPanel`s at `.statusBar + 1`,
  `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]`, `canBecomeKey = true`,
  covering exactly the target display; they capture mouse and keyboard.
- Permission: the first ScreenCaptureKit call triggers the TCC prompt. On denial,
  show an alert "Screen Recording access is required", with **Open System
  Settings** (`x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture`)
  and **Cancel**; the capture is aborted cleanly.
- After a successful capture, the original flattened image is inserted into
  history before the after-capture action runs.

### 3. Window capture background

Composition happens in pixel space at the window filter's `pointPixelScale`
after the window bitmap is captured (no system shadow):

| Mode | Margin | Shadow | Background | Corners |
| --- | --- | --- | --- | --- |
| `trim` | 0 | none | none (alpha) | 12 pt radius mask |
| `transparent` | 32 pt | blur 24 pt, offset (0, −8 pt), black 35% | transparent | 12 pt radius mask |
| `solid` | 48 pt | same as transparent | `solidBackgroundColor` (default `#FFFFFF`) | 12 pt radius mask |

Non-standard windows (`window.layer != 0`, e.g. menus) use a 0 pt corner radius.
PNG keeps alpha in `transparent`/`trim`; `solid` is opaque.

### 4. Editor

Window: 1100×760 default, minimum 640×480, title "Edit Screenshot", frame
autosaved, centered on the mouse screen, resized to fit the image within 70% of
the visible frame. Layout:

- Canvas card centered on a subtle checkerboard (`#1E1E1E`/`#262626` in dark,
  `#ECECEC`/`#F5F5F5` in light) with a soft shadow.
- Control bar across the top (`.ultraThinMaterial`, 13 icon buttons) in five
  divider-separated groups: Select (pointer), Draw (arrow, line, rectangle),
  Mark up (highlighter, text, counter, ruler), Redact (blur, erase) and Focus
  (spotlight, zoom, magnifier). A divider sits between each pair of groups, never
  leading or trailing; then a divider precedes the colour well and width slider,
  and the conditional divider precedes the selected annotation/tool control (text
  size, counter size, blur radius, zoom factor, a read-only magnifier factor,
  spotlight shape). The trailing option group keeps its width reserved when the
  active tool has no option control, and its divider is shown only alongside the
  control.
- Bottom-right pill buttons **Copy** (`Esc`) and **Save** (`⌘S`); no Cancel
  button — closing the window discards annotations and keeps the original in
  history.

Canvas: custom flipped `NSView` (`CanvasView`) rendering with Core Graphics.
Annotations are stored in image-pixel coordinates and scaled to fit the view;
the same `AnnotationRenderer` draws both the live canvas and the export.

Tools and defaults:

| Tool | Key | Default behaviour |
| --- | --- | --- |
| Pointer | `V` | select, move, resize; no annotation |
| Arrow | `A` | stroke 4 px, `#FF3B30`; shift snaps to 15° |
| Line | `L` | stroke 4 px, shift snaps to 15° |
| Rectangle | `R` | stroke 4 px, corners square, shift = square |
| Highlighter | `H` | freehand with four-pass Chaikin curve smoothing, width range 8–192 px (default 18), alpha 0.35, `#FFD60A`, round caps |
| Text | `T` | click sets the bubble centre; committed text is a rounded colour bubble with a bottom tail and white glyphs, growing equally left and right as you type; 48 px default (12–240); Return commits, Esc cancels; placement switches to Pointer |
| Counter | `N` | pin badge: circle (48 px default, 24–96) up-right of the click with a lower-left tail to the anchor; white numeral; auto number = highest remaining counter + 1 |
| Ruler | `M` | line with end ticks and a centered "N px" label |
| Blur | `B` | rect region, `CIGaussianBlur` radius 12 px (4–40) of the base image |
| Erase | `E` | rect region, solid fill in the current colour |
| Spotlight | `S` | ellipse (toggleable to rect), dims outside 60% black |
| Zoom | `Z` | circular lens magnifying what is beneath it, factor 2.0 (1.5–4.0), 3 px border |
| Magnifier | `G` | live preview plus a placeable two-circle lens: a source circle marking the area to magnify (160 px default) and a target circle showing that area at `targetRadius / sourceRadius` (2× default), joined by a connector; both circles move and resize independently and are exported |

Interaction rules:

- Pointer: click selects (topmost hit), drag moves, Delete removes, arrow keys
  nudge 1 px and accelerate on key repeat through 2, 3, 5, 8, 12, 18, 26, 36, 48
  up to 64 px, with `⇧` multiplying the current step by ten; resizing via handles
  (8 for rect tools, 8 per magnifier circle (16), 2 endpoints for line/arrow/ruler);
  selected annotation shows a 1 px accent outline (counters use the anchor marker
  instead).
- Shift constrains arrow/line/ruler to 15° increments; Option centers
  rectangles/spotlights on the drag origin; Shift makes blur/erase/spotlight/zoom
  square.
- Text: double-click (or click with the Text tool) an existing text annotation
  re-opens inline editing.
- Blur/erase/spotlight are rectangular, zoom draws an inscribed circle, and the
  magnifier is two linked circles.
- The option group at the trailing end of the control bar follows the selection:
  selecting text/counter/blur/zoom/magnifier/
  spotlight shows that kind's size/radius/factor/shape control and syncs it to the
  annotation; changing it updates the annotation. The magnifier shows a read-only
  factor derived from its two circles, while the zoom lens keeps its 1.5–4.0
  slider. Colour and width remain global user choices and never sync from a
  selection.
- While the Magnifier tool is active a live preview follows the cursor. Dragging
  defines the source circle (its midpoint is the centre, its shortest side the
  diameter); a click or sub-4 px drag falls back to a 160 px source. The target
  circle auto-places at 2× to the right and is clamped inside the image. Handles
  resize each circle; pressing inside a circle moves only that circle, and
  dragging the connector moves both. The source is a ring, the target re-samples
  the base image, and the annotation is selectable and exported. Switching tools
  hides the preview.
- Text is a rounded bubble in the current colour (padding 0.4 × font size
  horizontally, 0.25 × vertically, corner radius 0.35 × font size) with white
  glyphs and a small tail centred on its bottom edge (tip 0.35 × font size
  below). The click point is the bubble's centre: glyphs sit centred in the
  bubble and typing expands it equally left and right around that point. The
  colour well tints the bubble and tail. The inline field shows the same rounded
  bubble and tail while editing, so the tail is visible from the placing click,
  and its width follows each keystroke. Placing text, or re-editing it from the
  Text tool, switches the active tool to Pointer without disturbing the field.
- Counter pin: the click point is the anchor; the circle sits up and to the right
  with a triangular tail from the circle's lower-left to the anchor. Selected
  counters show no outline and no resize handles — a small white rounded square
  marks the anchor. Hovering an existing counter with any drawing tool except
  Text switches the cursor to the arrow and a click selects it (drag moves it)
  instead of drawing or placing another counter; the Text tool keeps its I-beam
  and re-edit behaviour.
- Counter numbering is derived, not serial: a new counter gets the highest
  number currently on the canvas + 1. Deleting counters lowers the next number
  (deleting all of them restarts at 1), and undo/redo follow the same rule.
  There is no separate reset control.
- Undo/redo: `[Annotation]` snapshots with a 100-step cap, one snapshot per
  completed gesture (mouse-up, text commit, delete, nudge burst). `⌘Z` /
  `⇧⌘Z`.
- Export (copy or save): flatten the base image plus annotations in array order at
  native pixel size, PNG, sRGB. `Esc`/`⌘C` copies PNG + TIFF to the general
  pasteboard, updates the history entry, closes the editor, shows the HUD.
  `⌘S` writes the PNG via §6, updates history, closes, HUD with the filename.
  Updating the history entry persists the flattened image, the original base
  image (`state.image`) and the current annotations; reopening the entry
  restores the base and editable annotations instead of the flattened pixels.
  If inline text is active, the first `Esc` cancels that text and `⌘S` first
  commits it; `⌘C` stays with the field while editing so selected text can be
  copied, and copies the image otherwise. The editor also shows bottom-right
  Copy and Save pills with the same actions.

### 5. History

Storage: `~/Library/Application Support/Screenshots/History/`

- `<uuid>.png` — latest flattened image.
- `<uuid>.base.png` — optional original unannotated image, written lazily on the
  first edit and kept across later edits so re-editing never flattens the base.
- `<uuid>.json` — `{id, createdAt, kind, pixelWidth, pixelHeight, editedAt?, annotations?}`;
  `annotations` is omitted/absent for legacy entries and decodes as empty.
- Thumbnails (max 400 px, `CGImageSourceCreateThumbnailAtIndex`) generated lazily
  and held in an `NSCache`.
- Every capture inserts an entry; after insertion, entries beyond 200 are pruned
  oldest-first (files included).
- Sidecars written before annotations were persisted still load: they have no
  base image and empty annotations, so they open on the flattened image and
  become editable after the next export creates the base image.

Window: 960×680, `LazyVGrid` of cards ≥ 220 pt wide; each card shows the
checkerboard-backed thumbnail, kind glyph, capture date and pixel dimensions.
On hover, bottom-right buttons **Copy**, **Paste**, **Edit**, **Delete**; context
menu adds **Save As…**. Toolbar has **Clear History…** with a confirmation.
Empty state: `camera.viewfinder` glyph, "No screenshots yet", capture buttons.

- **Copy**: PNG + TIFF to the pasteboard.
- **Paste**: write the pasteboard, hide this app, re-activate the last non-self
  frontmost app, and post `⌘V` with a `CGEvent` after 200 ms. Requires
  Accessibility (`AXIsProcessTrustedWithOptions` prompt on first use); if it is
  not granted, show an explanatory alert offering System Settings and copy only.
- **Edit**: when a readable base image exists, opens the editor on it with the
  entry's saved annotations; otherwise (legacy flattened-only entries) opens on
  the entry image with no annotations. Copy/save persists the flattened image,
  base image and annotations and bumps `editedAt`; re-exporting restored
  annotations keeps the original base image.
- **Delete**: removes all entry files immediately (no confirmation).

`PreviousAppTracker` records the last non-self app from
`NSWorkspace.didActivateApplicationNotification` plus the frontmost app at
capture time; with no recorded app, Paste degrades to Copy.

### 6. Settings

Window 560×680, one scrollable SwiftUI `Form` with sections General, Window
captures, Filename, Shortcuts, About. All values live in `UserDefaults` through
`SettingsStore`:

| Key | Default |
| --- | --- |
| `afterCaptureAction` | `edit` (options `edit`, `copy`, `save`) |
| `saveDirectory` | `~/Desktop` |
| `filenameTemplate` | `Screenshot {yyyy}-{MM}-{dd} at {HH}.{mm}.{ss}` |
| `windowBackground` | `transparent` (options `transparent`, `solid`, `trim`) |
| `solidBackgroundColor` | `#FFFFFF` |
| `hotkeyScreen` | `⇧⌘1` (key code 18) |
| `hotkeyArea` | `⇧⌘2` (key code 19) |
| `hotkeyWindow` | `⇧⌘3` (key code 20) |
| `launchAtLogin` | `false` |
| `hasShownHotkeyConflictNotice` | `false` |

- General: after-capture action segmented control with footnote; launch at login
  toggle backed by `SMAppService.mainApp` (shows "approval required" state and an
  Open Login Items button when applicable).
- Window captures: background picker, colour well enabled only for `solid`, and a
  live preview swatch.
- Filename: text field, token chips `{yyyy} {MM} {dd} {HH} {mm} {ss} {kind}`, live
  preview (e.g. `Screenshot 2026-12-01 at 14.32.05.png`), folder picker for the
  save location with the current path. Sanitization: `/` and `:` become `-`,
  whitespace trimmed, empty result falls back to `Screenshot`; an existing file
  gains ` 2`, ` 3`, … before `.png`.
- Shortcuts: three recorder rows ("Press shortcut…"; `Esc` cancels recording,
  `Delete` restores the default). At least one of ⌘/⌥/⌃ is required; duplicates
  inside the app are rejected. `RegisterEventHotKey` (signature `SSAP`, ids
  1/2/3) re-registers on change; failures show a warning row.
- Known conflict: macOS owns `⇧⌘3`. A one-time notice explains it and offers
  **Open Keyboard Settings**; the user can rebind. The default stays as
  requested.
- About: name, version, "Screen Recording and Accessibility permissions are
  managed in System Settings".

### 7. Architecture

```
Sources/
  App/        AppDelegate, StatusItemController, AppEnvironment, HotkeyManager,
              HotkeyRecorderView, Permissions, PreviousAppTracker, HUDPanel
  Capture/    ScreenCaptureService, CaptureCoordinator, AreaSelectionController,
              WindowSelectionController, WindowComposer, ScreenGeometry
  Editor/     EditorWindowController, EditorState, Annotation, AnnotationRenderer,
              CanvasView, EditorView, TextEditingOverlay
  History/    HistoryStore, HistoryEntry, HistoryWindowController, HistoryView,
              HistoryCardView
  Settings/   SettingsStore, FilenameTemplate, SettingsWindowController, SettingsView
  Shared/     ImageIO helpers, PasteboardWriter, NSWindow+Centering
  Resources/  Info.plist, Assets.xcassets (AppIcon)
Tests/
  FilenameTemplateTests, HistoryStoreTests, AnnotationTests,
  WindowComposerTests, HotkeyConfigTests, SettingsStoreTests
```

- AppKit for status item, overlays, canvas, windows; SwiftUI for editor chrome,
  history, settings; `@Observable` state on the main actor.
- No third-party runtime dependencies: AppKit, SwiftUI, ScreenCaptureKit,
  CoreImage, Carbon, ServiceManagement.
- Swift 5 language mode (fewer concurrency migration costs), macOS 15.0 minimum.

### 8. Build and distribution

- XcodeGen (`project.yml`, installed with `brew install xcodegen`) generates
  `Screenshots.xcodeproj`, which is committed for immediate opening.
- App target `Screenshots` (bundle id `dev.vitor.screenshots`), unit test target
  `ScreenshotsTests` hosted by the app.
- `Info.plist`: `LSUIElement`, `LSMinimumSystemVersion 15.0`,
  `NSScreenCaptureUsageDescription`, `LSApplicationCategoryType
  public.app-category.utilities`, `CFBundleIconName AppIcon`,
  `LSMultipleInstancesProhibited`, copyright.
- Ad-hoc signing (`CODE_SIGN_IDENTITY = "-"`, hardened runtime off); no sandbox,
  no entitlements. README notes that TCC may need re-approval after a rebuild.
- `Makefile`: `project`, `build`, `test`, `run`, `install`, `clean`; exports
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`; `install` copies to
  `/Applications` with `ditto` and opens.
- `scripts/make-icon.swift` renders a 1024 px AppIcon (dark rounded square,
  white viewfinder, accent crop marks); `scripts/setup-signing.sh` documents an
  optional stable self-signed identity.
- Tests are logic-level: filename tokens/sanitization/collisions, history
  insert/prune/edit/delete, annotation hit-testing/undo/geometry, window composer
  pixels and padding, hotkey encode/decode/validation, settings defaults.
- README: build/install, permissions, shortcut conflict note, manual QA
  checklist (each capture mode, each tool, Esc/⌘S, history actions, login item,
  light/dark).

### 9. Implementation slices

1. Scaffold: project.yml, Info.plist, Makefile, icon, menu bar shell, permissions.
2. Capture core: SCK service, permission flow, full-screen capture + HUD.
3. Overlays: area and window selection, window background composer.
4. Editor core: state, canvas, pointer/arrow/line/rectangle/highlighter.
5. Editor tools: text, counter, ruler, blur, erase, spotlight, zoom, magnifier.
6. Editor chrome: toolbar, options, undo/redo, copy/save/export.
7. History: store, window, copy/paste/edit/delete.
8. Settings: general, background, filename, hotkeys, launch at login.
9. Polish: icon, empty states, README, end-to-end QA.

## Behavior inventory

- Defaults: after capture `edit`; background `transparent`; folder `~/Desktop`;
  template `Screenshot {yyyy}-{MM}-{dd} at {HH}.{mm}.{ss}`; history limit 200;
  launch at login off.
- Default shortcuts: `⇧⌘1` screen, `⇧⌘2` area, `⇧⌘3` window; editor `Esc` copy,
  `⌘S` save, `⌘C` copy, `⌘Z`/`⇧⌘Z` undo/redo, `Delete` remove, tool letters as
  in §4.
- Capture kinds: `screen`, `area`, `window`; `{kind}` renders `Screen`, `Area`,
  `Window`.

## File changes

```
.gitignore
project.yml
Makefile
README.md
scripts/make-icon.swift
scripts/setup-signing.sh
Screenshots.xcodeproj/…                    (generated, committed)
Sources/App/main.swift
Sources/App/AppDelegate.swift
Sources/App/AppEnvironment.swift
Sources/App/StatusItemController.swift
Sources/App/HotkeyManager.swift
Sources/App/HotkeyRecorderView.swift
Sources/App/Permissions.swift
Sources/App/PreviousAppTracker.swift
Sources/App/HUDPanel.swift
Sources/Capture/ScreenCaptureService.swift
Sources/Capture/CaptureCoordinator.swift
Sources/Capture/AreaSelectionController.swift
Sources/Capture/WindowSelectionController.swift
Sources/Capture/WindowComposer.swift
Sources/Capture/ScreenGeometry.swift
Sources/Editor/EditorWindowController.swift
Sources/Editor/EditorState.swift
Sources/Editor/Annotation.swift
Sources/Editor/AnnotationRenderer.swift
Sources/Editor/CanvasView.swift
Sources/Editor/EditorView.swift
Sources/Editor/TextEditingOverlay.swift
Sources/History/HistoryStore.swift
Sources/History/HistoryEntry.swift
Sources/History/HistoryWindowController.swift
Sources/History/HistoryView.swift
Sources/History/HistoryCardView.swift
Sources/Settings/SettingsStore.swift
Sources/Settings/FilenameTemplate.swift
Sources/Settings/SettingsWindowController.swift
Sources/Settings/SettingsView.swift
Sources/Shared/ImageIO.swift
Sources/Shared/PasteboardWriter.swift
Sources/Shared/NSWindow+Centering.swift
Sources/Resources/Info.plist
Sources/Resources/Assets.xcassets/…
Tests/FilenameTemplateTests.swift
Tests/HistoryStoreTests.swift
Tests/AnnotationTests.swift
Tests/WindowComposerTests.swift
Tests/HotkeyConfigTests.swift
Tests/SettingsStoreTests.swift
docs/skills/specs/2026-12-01-screenshots-design.md
docs/skills/plans/2026-12-01-screenshots.md
```

## Risks

1. **`⇧⌘3` belongs to macOS.** Carbon hotkeys cannot override symbolic hotkeys.
   The default is kept as requested, the conflict is surfaced once, and rebinding
   is one click away. Manual QA verifies whether the Carbon handler still fires.
2. **Screen Recording TCC churn.** Ad-hoc signatures change per build, so
   macOS may ask for Screen Recording again after each rebuild. README documents
   it; `scripts/setup-signing.sh` offers a stable local identity.
3. **ScreenCaptureKit drift on macOS 27.** Verify with an early capture spike
   (slice 2) before building UI around it; if `SCScreenshotManager` changes, fall
   back to a single-frame `SCStream`.
4. **Accessibility for Paste.** Synthetic ⌘V needs Accessibility permission; the
   feature degrades to Copy with a clear explanation.
5. **Login item with ad-hoc signing.** `SMAppService` may require user approval;
   settings shows the state instead of failing silently.
6. **Inline text focus** inside an `NSView` canvas is fiddly; covered by the
   first `Esc` rule and manual QA.
7. **Blur performance** on 6K captures; blur is computed once per annotation
   change and cached per region.

## Rejected alternatives

- **SwiftUI `Canvas`/`Shape` editor.** Simpler layout code, but weaker inline
  text editing, cursor handling and hit testing; Core Graphics in AppKit is
  chosen.
- **`CGWindowListCreateImage`.** Deprecated and returns nil for other apps on
  macOS 15+; ScreenCaptureKit is the only supported path.
- **Hand-written `project.pbxproj`.** Fragile and unreviewable; XcodeGen keeps
  the project describable. The generated project is still committed so the app
  opens directly in Xcode.
- **SwiftPM bundle.** Works, but the chosen build path is an Xcode project.
- **Third-party hotkey/screenshot libraries.** Carbon and ScreenCaptureKit cover
  the needs without runtime dependencies.

## Acceptance

- Menu bar icon appears; no Dock icon; defaults shortcuts fire from any app.
- Screen, area (click-drag, `Esc` cancel) and window (hover + click)
  captures produce native-resolution images; background modes match §3.
- Every tool in §4 draws, selects, moves and exports as described; undo/redo
  works; text edits inline.
- `Esc` copies and closes, `⌘S` saves with the configured folder/template and
  closes; history reflects the flattened image.
- History copy/paste/edit/delete work; paste reaches the previous app when
  Accessibility is granted.
- Settings changes persist across launches; launch at login registers the app;
  filename preview matches the file actually written.
- Unit tests pass via `make test`; app builds and installs via `make install`;
  light and dark appearances are clean.
