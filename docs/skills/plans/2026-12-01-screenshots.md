# Screenshots — implementation plan

**Spec:** `docs/skills/specs/2026-12-01-screenshots-design.md`
**Date:** 2026-12-01
**Status:** Awaiting approval
**Toolchain:** Xcode 27.2 (`/Applications/Xcode.app`), Swift 6.4.2, macOS 27.2,
deployment target macOS 15.0, XcodeGen.

## Working agreement

- Build with `make project build test`; install with `make install`. The
  Makefile exports `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`
  and uses `-derivedDataPath build`.
- XcodeGen is installed once with `brew install xcodegen` (Task 1). If it cannot
  be installed, stop and ask; do not hand-maintain a `.pbxproj`.
- If `xcodebuild` reports an unaccepted license, the user runs
  `sudo xcodebuild -license accept`; no other work proceeds until builds pass.
- Every task ends with: relevant tests green, `make build` green, one commit,
  then review. The reviewer may reject a task without blocking its neighbours
  only where a task boundary is listed.
- Temporary wiring is called out explicitly per task (captures are copied until
  the editor exists, etc.). No task leaves a build broken.
- UI/capture checks that cannot be automated are listed as manual steps and must
  be performed on the installed app.

## Task 1 — Scaffold, build pipeline, menu bar shell, settings model

**Goal:** a building, installable menu bar-only app with the settings model and
test target in place.

**Files**

- `project.yml`
- `Makefile`
- `README.md` (build/install stub; expanded in Task 10)
- `scripts/make-icon.swift`
- `scripts/setup-signing.sh`
- `Sources/Resources/Info.plist`
- `Sources/Resources/Assets.xcassets/Contents.json`
- `Sources/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json`
- `Sources/Resources/Assets.xcassets/AppIcon.appiconset/icon_*.png`
- `Sources/App/main.swift`
- `Sources/App/AppDelegate.swift`
- `Sources/App/AppEnvironment.swift`
- `Sources/App/StatusItemController.swift`
- `Sources/Settings/SettingsStore.swift`
- `Tests/SettingsStoreTests.swift`

**Interfaces**

- Consumes: `UserDefaults.standard`, AppKit.
- Produces:
  - `SettingsStore` (`@MainActor @Observable final class`), `init(defaults:
    UserDefaults = .standard)`, properties and defaults from spec §6, plus
    `var hotkeyConfigs: [CaptureKind: HotkeyConfig]`; `reset()`.
  - `AppEnvironment(settings:)` with `start()` and references to be filled in
    later tasks.
  - `StatusItemController` exposing `refresh()`.

**Steps**

1. Install XcodeGen; verify `/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild
   -version` through `DEVELOPER_DIR`. (test: `xcodebuild -version` output)
2. Write `project.yml`: app target `Screenshots` (macOS 15.0, Swift 5 language
   mode, `INFOPLIST_FILE: Sources/Resources/Info.plist`,
   `PRODUCT_BUNDLE_IDENTIFIER: dev.vitor.screenshots`, ad-hoc signing, hardened
   runtime off, sandbox off), resource `Assets.xcassets`, test target
   `ScreenshotsTests` with `hostApplication: Screenshots`, shared scheme.
   (test: `make project` generates `Screenshots.xcodeproj`)
3. Write `Info.plist` with `LSUIElement`, `LSMinimumSystemVersion 15.0`,
   `NSScreenCaptureUsageDescription`, `LSApplicationCategoryType
   public.app-category.utilities`, `CFBundleIconName AppIcon`,
   `LSMultipleInstancesProhibited`, `NSHighResolutionCapable`. (test: built
   bundle contains the keys — checked with `plutil` in the task review)
4. `scripts/make-icon.swift` renders the placeholder AppIcon at 16/32/64/128/
   256/512/1024 px into the asset catalog; `make icon` runs it. (test: files
   exist and `Contents.json` lists the matching scale slots)
5. `Makefile` targets `project`, `build`, `test`, `run`, `install`, `clean`,
   `icon`. `install` quits a running copy (`pkill -x Screenshots || true`),
   copies with `ditto` to `/Applications/Screenshots.app`, ad-hoc signs, opens.
   (test: `make build` and `make test` succeed)
6. `main.swift` + `AppDelegate`: accessory activation policy, construct
   `AppEnvironment`, no storyboard/nib. (test: `make install` launches without
   crashing; `pgrep -x Screenshots`)
7. `StatusItemController`: `NSStatusItem` with template SF Symbol
   `camera.viewfinder`; menu with Capture Screen/Area/Window (disabled until
   Tasks 2–3), History… (disabled until Task 7), Settings… (disabled until Task
   9), Quit. Show shortcut glyphs via `keyEquivalent` where the task allows.
   (manual: icon visible, no Dock icon, Quit works)
8. `SettingsStore` with the exact defaults in spec §6, Codable `HotkeyConfig`
   (`keyCode`, `modifiers`, default `⇧⌘1/2/3` = 768 + 18/19/20), and
   persistence through an injected `UserDefaults` suite. (test:
   `SettingsStoreTests` covers defaults, round-trip, reset)
9. `scripts/setup-signing.sh`: document/optionally create a stable self-signed
   "Screenshots Local" identity; `make install` uses it when present, otherwise
   ad-hoc. (test: `codesign -dv` reports the expected identity)

**Acceptance:** `make clean project test install` succeeds; app appears in the
menu bar, has no Dock icon, and Quit exits; tests pass.

**Boundary:** menu items for unfinished features are disabled, not stubs that
lie.

## Task 2 — Screen capture, permissions, HUD, copy path

**Goal:** `⇧⌘1`-equivalent menu action captures the mouse display at native
resolution and puts it on the pasteboard with a HUD. Hotkeys arrive in Task 8;
this task triggers from the menu.

**Files**

- `Sources/Capture/ScreenCaptureService.swift`
- `Sources/Capture/ScreenGeometry.swift`
- `Sources/App/Permissions.swift`
- `Sources/App/HUDPanel.swift`
- `Sources/Shared/ImageIO.swift`
- `Sources/App/StatusItemController.swift` (enable Capture Screen)
- `Sources/App/AppEnvironment.swift` (service, HUD, coordinator)
- `Tests/ScreenGeometryTests.swift`
- `Tests/ImageIOTests.swift`

**Interfaces**

- Consumes: `SettingsStore`, ScreenCaptureKit.
- Produces:
  - `struct CapturedFrame { let image: CGImage; let kind: CaptureKind; let
    display: SCDisplay; let scale: CGFloat }`
  - `ScreenCaptureService`: `func shareableContent() async throws ->
    SCShareableContent`, `func captureScreen() async throws -> CapturedFrame`,
    `func capture(area: CGRect, in display: SCDisplay) async throws -> CGImage`
    (scale derived from the captured bitmap), `func capture(window: SCWindow)
    async throws -> CGImage` (scale from the window filter's
    `pointPixelScale`).
  - `ScreenGeometry`: `ScreenFrame` (display id + AppKit frame),
    `screenID(for:in:)`, `display(for point: CGPoint, in screens: [NSScreen],
    displays: [SCDisplay]) -> (SCDisplay, NSScreen)?`, `pixelValue(_:scale:)`,
    `pixelRect(_ rect: CGRect, displayHeight: CGFloat, scale: CGFloat) -> CGRect`,
    and a clamped crop helper.
  - `Permissions`: `screenRecordingDeniedAlert()` with Open System Settings.
  - `HUDPanel.show(_ text: String)`.
  - `ImageIO`: `pngData(_:)`, `sRGB(_:)`.

**Steps**

1. `ImageIO` helpers: normalize to sRGB and encode PNG. (test: encode/decode
   round-trip preserves dimensions; colorspace name)
2. `ScreenGeometry`: match `SCDisplay.displayID` to `NSScreen` by
   `NSScreenNumber`; choose the display whose **AppKit** `NSScreen.frame`
   contains `NSEvent.mouseLocation`; convert AppKit rects to top-left pixel
   crops using the captured image's pixel scale (`capturedWidth /
   display.frame.width`). (test: unit tests with synthetic AppKit frames,
   including displays above/below and mismatched heights, retina and non-retina)
3. `Permissions`: preflight via `SCShareableContent`; on
   `SCStreamError.userDeclined` present the alert and deep link. (manual:
   denial path shows the alert, no crash)
4. `ScreenCaptureService.captureScreen()`: resolve content, exclude own
   application, pick display, `SCScreenshotManager.captureImage`, width =
   `display.width × filter.pointPixelScale` (points × scale = native pixels),
   height likewise, `showsCursor = false`, `captureResolution = .best`;
   normalize sRGB. (manual spike: capture and write
   `/private/var/folders/.../screenshots-spike.png`; verify dimensions equal the
   display's native pixel size)
5. `HUDPanel`: non-activating floating panel, bottom-center, fade after 1.4 s.
   (test: manual timing/position)
6. Wire menu Capture Screen: close menu, wait 150 ms, capture, write PNG + TIFF
   to the general pasteboard, HUD "Copied". This temporary copy path is replaced
   in Task 6. (manual: paste into Preview/TextEdit)
7. Confirm `⇧⌘3` interception while building Task 8; record the observed
   behaviour in the task notes. If carbon registration is swallowed by macOS,
   the conflict notice in Task 8 is the mitigation.

**Acceptance:** screen capture matches the display's native pixel size, owns no
cursor, excludes the app's own windows; permission denial is explained; HUD
appears.

## Task 3 — Area and window capture, window background composer

**Goal:** area capture is a live click-drag overlay; window capture hovers and
composes onto transparent/solid/trim backgrounds.

**Files**

- `Sources/Capture/AreaSelectionController.swift`
- `Sources/Capture/WindowSelectionController.swift`
- `Sources/Capture/WindowComposer.swift`
- `Sources/Capture/CaptureCoordinator.swift`
- `Sources/App/StatusItemController.swift` (enable area/window)
- `Sources/App/AppEnvironment.swift`
- `Tests/WindowComposerTests.swift`
- `Tests/ScreenGeometryTests.swift` (window mapping additions)

**Interfaces**

- Consumes: `ScreenCaptureService`, `ScreenGeometry`, `SettingsStore.windowBackground`
  and `solidBackgroundColor`.
- Produces:
  - `AreaSelectionController.select(on screen: NSScreen, pixelScale: CGFloat)
    async -> CGRect?` (display-local points; nil = cancelled).
  - `WindowSelectionController.select(on screen: NSScreen, content:
    SCShareableContent) async -> SCWindow?`.
  - `ScreenCaptureService.capture(display:in:) -> CapturedDisplay`,
    `capture(window:) -> CapturedWindow` (image + window-filter
    `pointPixelScale`), `pointPixelScale(for:in:)`.
  - `WindowComposer.compose(window: CGImage, mode: WindowBackground, color:
    NSColor, scale: CGFloat, cornerRadius: CGFloat) -> CGImage`.
  - `CaptureCoordinator.beginScreen() / beginArea() / beginWindow()`,
    `isCapturing`.

**Steps**

1. Area overlay: transparent borderless panel covering the target display with
   a 45% black dim and a crosshair; mouse-down starts the selection, drag
   updates the clear hole, accent border and "W × H" badge (display filter
   pixel scale); release accepts, `Esc` cancels, < 4×4 px cancels. No handles,
   no move after release. (manual: drag in all four directions, cancel, tiny
   selection)
2. After release, order the overlay out, wait one run-loop turn, capture the
   display excluding own windows, crop with `ScreenGeometry.pixelRect`, HUD
   "Copied" (temporary path). (manual: cropped dimensions and content)
3. Window overlay: frozen display screenshot dimmed 45%; hovered window from
   `SCShareableContent.windows` (visible, layer 0, ≥ 40×40 pt, intersects the
   display, not own app) outlined with accent + "App — title" badge; click
   captures, `Esc` cancels. (manual: hover several windows, cancel)
4. `WindowComposer` per spec §3: 12 pt corner mask (0 for `layer != 0`),
   32 pt margin + shadow for transparent, 48 pt margin + colour fill + shadow
   for solid, tight for trim; all at `scale`; sRGB. (test: output dimensions,
   alpha at corners, opaque solid fill, shadow pixels outside the window)
5. `CaptureCoordinator`: single-flight guard, 150 ms post-menu delay, menu
   actions for all three modes, temporary copy path. (manual: rapid repeated
   menu presses do not overlap)
6. Window mapping: convert `SCWindow.frame` (global, top-left) to display-local
   AppKit points for hover hit-testing. (test: mapping across displays)

**Acceptance:** area selection is click-drag only; window capture hover/click
works; each background mode is visibly correct at 2×.

## Task 4 — Editor core: five tools, canvas, undo

**Goal:** captures open an editor where pointer, arrow, line, rectangle and
highlighter can be drawn, selected, moved, resized and undone.

**Files**

- `Sources/Editor/EditorWindowController.swift`
- `Sources/Editor/EditorState.swift`
- `Sources/Editor/Annotation.swift`
- `Sources/Editor/AnnotationRenderer.swift`
- `Sources/Editor/CanvasView.swift`
- `Sources/Editor/EditorView.swift`
- `Sources/Shared/NSWindow+Centering.swift`
- `Sources/Capture/CaptureCoordinator.swift` (open editor; temporary copy path
  removed)
- `Tests/AnnotationTests.swift`

**Interfaces**

- Consumes: `CapturedFrame`.
- Produces:
  - `Annotation` value type (`id`, `kind`, `points`, `color`, `lineWidth`,
    `opacity`, `fontSize`, `text`, `number`, `blurRadius`, `zoomFactor`,
    `spotlightShape`), `AnnotationKind` for all 12 annotation tools.
  - `EditorState` (`@MainActor @Observable`): image, annotations, tool, color,
    width, selection, `undo()/redo()`, `beginGesture()/endGesture()`,
    `render() -> CGImage`.
  - `AnnotationRenderer.draw(annotations:in:image:)`.

**Steps**

1. `Annotation` + geometry: bounds, hit-testing (segment distance for line/arrow,
   inset rect for rectangles, point-in-bounds for highlighter bursts), handle
   positions, 15° snapping helpers. (test: hit tests, bounds, snapping)
2. `EditorState`: fit-scale calculation, annotation storage in image pixels,
   selection, snapshot stacks capped at 100, gesture boundaries. (test: undo/
   redo ordering, cap, selection after delete)
3. `AnnotationRenderer`: arrow (shaft + filled head), line, rectangle,
   highlighter (round caps, alpha 0.35); draws at native image scale. (test:
   rendered pixel probes for each shape)
4. `CanvasView`: flipped view, checkerboard, fit scale, mouse down/drag/up,
   pointer select/move, 8 rect handles, 2 line endpoints, Delete, arrow-key
   nudge, shift constraints, Option-centering, cursor changes. (test:
   programmatic hit/move helpers; manual: resize/move)
5. `EditorWindowController` + `EditorView`: window sized to fit the image in 70%
   of the visible frame (min 640×480), centered, autosaved frame, minimal tool
   pill with five tools, close discards without touching the capture.
   (manual: open from each capture kind)
6. Coordinator opens the editor for every capture (temporary until Task 6).
   (manual: capture screen/area/window opens editor)

**Acceptance:** drawing, selecting, moving, resizing, deleting and undo/redo all
work on the five tools; the editor is usable at 2× without blurry output.

## Task 5 — Remaining tools and per-tool options

**Goal:** text, counter, ruler, blur, erase, spotlight, zoom, magnifier, plus the
floating option bar.

**Files**

- `Sources/Editor/Annotation.swift` (tool cases/metadata)
- `Sources/Editor/AnnotationRenderer.swift`
- `Sources/Editor/CanvasView.swift`
- `Sources/Editor/TextEditingOverlay.swift`
- `Sources/Editor/EditorView.swift`
- `Sources/Editor/EditorState.swift`
- `Tests/AnnotationTests.swift` (additions)

**Interfaces**

- Consumes: Task 4 editor.
- Produces: tool cases and option-bar state (`textSize` 12–240 default 48,
  `counterSize` 24–96 default 48, `blurRadius` 4–40, `zoomFactor` 1.5–4,
  `spotlightShape`), selection-aware option context,
  `TextEditingOverlay.begin(at:in:)`, `MagnifierState` (cursor, base image,
  active).

**Steps**

1. Text: the click sets the bubble centre and opens an inline `NSTextField`
   styled as the live bubble plus tail, then switches to Pointer; the committed
   text is a rounded bubble in the current colour with white glyphs, a
   bottom-centred tail, and glyphs centred in the bubble; typing grows it
   equally left and right around the centre; Return/blur commits, `Esc` cancels
   and removes empty text; double-click or Text-tool click re-edits; font size
   from options. (test: centred bubble/tail geometry, render, live tail frame,
   symmetric typing growth, commit/cancel/empty removal, tool switch; manual:
   editing focus and inset fidelity)
2. Counter: pin badge — circle anchored up-right of the click with a lower-left
   tail to the click point; auto-number = highest remaining counter + 1
   (deleting counters lowers the next number; deleting all restarts at 1),
   48 px diameter (24–96, stored in `fontSize`), white numeral, current colour;
   shape-based hit test; no selection outline (white anchor square instead);
   arrow cursor and click-select on hover with any drawing tool except Text;
   `1.circle` tool icon; size slider when selected. (test: pin geometry, hit
   test, render, numbering after delete/delete-all/undo, selection marker,
   cursor decision)
3. Ruler: two endpoints, end ticks, centered "N px" label using image pixels.
   (test: length formatting at 1×/2×)
4. Blur: `CIGaussianBlur` of the base image crop, rect region, radius 4–40
   (default 12, editable after placement); cache per annotation id + radius +
   rect + image. Erase: solid rect in the current colour. (test: blur changes
   pixels inside and not outside; erase fills exactly)
5. Spotlight: full-canvas dim with an even-odd hole (ellipse default, rect
   option), 60% black; shape editable after placement. (test: centre pixel
   undimmed, outside dimmed)
6. Zoom: inscribed circle lens magnifying the base image beneath it (factor
   1.5–4.0, 3 px border). (test: magnification geometry; manual: visual)
7. Magnifier: live preview plus a placeable lens annotation (160 px default on
   click, drag to size, factor 1.5–4, exported). (manual: placement, resize,
   preview hiding)
8. Option bar: colour well, width slider, and a selection-aware control for
   text size, counter size, blur radius, zoom/magnifier factor or spotlight
   shape; changing it edits the selected annotation and stays the default for
   the next. Colour/width remain global and never sync from selection. Keyboard
   tool letters; selected-tool highlight. (manual: each control affects the
   selected annotation and the next one)

**Acceptance:** every tool in spec §4 behaves as described, options apply, and
none of the new tools break undo/redo or export.

## Task 6 — Editor chrome, copy/save, filename template, after-capture action

**Goal:** a polished editor with `Esc` copy, `⌘S` save, correct filenames, and
the after-capture action setting (edit/copy/save).

**Files**

- `Sources/Editor/EditorView.swift`
- `Sources/Editor/EditorWindowController.swift`
- `Sources/Editor/EditorState.swift` (export, shortcuts)
- `Sources/Settings/FilenameTemplate.swift`
- `Sources/Capture/CaptureCoordinator.swift`
- `Sources/Shared/PasteboardWriter.swift`
- `Sources/Shared/ImageIO.swift` (additions if needed)
- `Tests/FilenameTemplateTests.swift`
- `Tests/AnnotationTests.swift` (export dimensions)

**Interfaces**

- Consumes: editor, `SettingsStore`, `HUDPanel`.
- Produces:
  - `FilenameTemplate`: `render(template:kind:date:) -> String`,
    `sanitize(_:)`, `uniqueURL(in:preferredName:) -> URL`,
    `preview(template:kind:date:) -> String`; tokens `{yyyy} {MM} {dd} {HH}
    {mm} {ss} {kind}`.
  - `PasteboardWriter.copy(image:)`.
  - `EditorWindowController.exportCopy()` / `exportSave()`.
  - `CaptureCoordinator.runAfterAction(for:)`.

**Steps**

1. `FilenameTemplate` with `en_US_POSIX` formatting, local time zone, `{kind}`
   names Screen/Area/Window, sanitization (`/` `:` → `-`, trim, fallback
   "Screenshot"), collision suffixes " 2", " 3". (test: tokens across a fixed
   date, DST-safe date, sanitization, collisions on a temp dir)
2. Export flattening: render annotations over the base image at native pixels,
   PNG sRGB; copy writes PNG + TIFF; save writes to the settings folder with the
   template and shows the written filename. (test: dimensions and pasteboard
   types; manual: verify file)
3. Editor shortcuts: `Esc` = copy + close (first `Esc` cancels active text,
   `⌘S` commits text first, `⌘C` goes to the field while editing and copies the
   image otherwise), `⌘C` copy, `⌘S` save, `⌘Z`/`⇧⌘Z`, `Delete`, arrow nudges,
   tool letters; bottom-right Copy/Save pills. (manual: each)
4. Copy/save close the editor and show the HUD; closing via the traffic light
   discards annotations silently. (manual)
5. Coordinator after-action: `edit` opens the editor, `copy` writes the
   pasteboard, `save` writes the file; all show the HUD. (manual: all three
   settings)
6. Polished layout: floating tool pill and option bar, bottom-right Copy/Save
   pills with `Esc`/`⌘S` hints, checkerboard, window materials for light/dark.
   (manual: visual pass)

**Acceptance:** `Esc` and `⌘S` work from the keyboard and buttons; filenames
match the settings preview; the after-capture action is honoured for all three
kinds.

## Task 7 — History

**Goal:** every capture is stored and the history window supports copy, paste,
edit and delete.

**Files**

- `Sources/History/HistoryEntry.swift`
- `Sources/History/HistoryStore.swift`
- `Sources/History/HistoryWindowController.swift`
- `Sources/History/HistoryView.swift`
- `Sources/History/HistoryCardView.swift`
- `Sources/App/PreviousAppTracker.swift`
- `Sources/App/AppEnvironment.swift`
- `Sources/App/StatusItemController.swift` (enable History…)
- `Sources/Capture/CaptureCoordinator.swift`
- `Sources/Shared/PasteboardWriter.swift`
- `Tests/HistoryStoreTests.swift`
- `Tests/PreviousAppTrackerTests.swift`

**Interfaces**

- Consumes: flattened captures, editor exports, `Permissions`/Accessibility.
- Produces:
  - `HistoryEntry` (`id`, `createdAt`, `kind`, `pixelWidth`, `pixelHeight`,
    `editedAt`).
  - `HistoryStore(directory: URL)`: `entries`, `insert(image:kind:date:)`,
    `updateImage(entryID:image:)`, `delete(entryID:)`, `prune(limit: 200)`,
    `image(for:)`, `thumbnail(for:)`.
  - `PreviousAppTracker.target: NSRunningApplication?`.
  - History window actions.

**Steps**

1. File store `<uuid>.png` + `<uuid>.json`, scan on launch, atomic writes,
   injectable directory. (test: insert/load round-trip, editedAt update)
2. Insert on capture; update on editor copy/save; prune beyond 200 including
   files. (test: prune ordering and file cleanup)
3. Thumbnails via `CGImageSource` max 400 px with `NSCache`. (test: thumbnail
   dimension cap)
4. History window: 960×680 grid, hover actions, context menu, empty state,
   Clear History confirmation. (manual: visual + actions)
5. Copy, delete, edit (opens editor); edit result replaces the entry. (test:
   store update; manual editor round-trip)
6. Paste: write pasteboard, hide app, activate the tracked app, post `⌘V` after
   200 ms with `CGEvent`; Accessibility prompt; fallback to copy with an alert;
   no tracked app → copy. (test: tracker logic; manual into TextEdit after
   granting Accessibility)
7. Track the last non-self frontmost app from `NSWorkspace` notifications and at
   capture time. (test: ignores self, keeps last)

**Acceptance:** history persists across launches, paste reaches the previous
app, and edits/deletes/pruning keep disk and UI consistent.

## Task 8 — Global hotkeys and conflict notice

**Goal:** the three global shortcuts fire, are rebindable, and the `⇧⌘3`
conflict is explained once.

**Files**

- `Sources/App/HotkeyManager.swift`
- `Sources/App/HotkeyRecorderView.swift`
- `Sources/App/StatusItemController.swift`
- `Sources/App/AppEnvironment.swift`
- `Sources/Settings/SettingsStore.swift`
- `Tests/HotkeyConfigTests.swift`

**Interfaces**

- Consumes: `SettingsStore.hotkeyConfigs`, `CaptureCoordinator`.
- Produces:
  - `HotkeyConfig` (already defined in Task 1): `keyCode`, `modifiers`;
    `displayString`, `carbonModifiers`, `isValid`, `collides(with:)`.
  - `HotkeyManager.register() / unregister() / reregister()`, callbacks by
    `CaptureKind`.
  - `HotkeyRecorderView(config:onChange:)`.

**Steps**

1. Carbon codec: display glyphs (`⇧⌘1`), modifier conversion, validation
   (requires ⌘/⌥/⌃; rejects duplicates), key-code allowlist. (test: codec
   round-trip, glyphs, duplicate detection)
2. `HotkeyManager`: `RegisterEventHotKey` signature `'SSAP'`, ids 1–3, installs
   one event handler, dispatches to the coordinator on the main actor, re-registers
   on setting changes, reports non-`noErr` status. (manual: shortcuts fire from
   another app)
3. Status menu shows current shortcuts through `keyEquivalent`; menu actions and
   hotkeys share the coordinator guard. (manual)
4. Conflict notice: when the window shortcut is `⇧⌘3` on first launch, set
   `hasShownHotkeyConflictNotice` and show the explanation with **Open Keyboard
   Settings**; verification of whether Carbon still receives `⇧⌘3` is recorded in
   the task notes. (manual)
5. Recorder: click, then capture local key events; `Esc` cancels; `Delete`
   restores the default; show the candidate live. (manual)

**Acceptance:** all three hotkeys work while another app is focused and after
rebinding; invalid/duplicate shortcuts are rejected with feedback.

## Task 9 — Settings window and launch at login

**Goal:** the full settings UI from spec §6, including login item state.

**Files**

- `Sources/Settings/SettingsWindowController.swift`
- `Sources/Settings/SettingsView.swift`
- `Sources/Settings/SettingsStore.swift` (additions only if needed)
- `Sources/App/HotkeyRecorderView.swift` (reuse)
- `Sources/App/StatusItemController.swift` (enable Settings…)
- `Sources/App/AppEnvironment.swift`
- `Tests/SettingsStoreTests.swift` (additions)

**Interfaces**

- Consumes: `SettingsStore`, `HotkeyRecorderView`, `SMAppService`.
- Produces: singleton settings window, `SettingsView` bindings, login-item
  state machine (`enabled`, `requiresApproval`, `unavailable`).

**Steps**

1. 560×680 single `Form`: General, Window captures, Filename, Shortcuts, About.
   (manual: layout light/dark)
2. After-capture action control with footnote; background picker with colour well
   enabled only for solid plus a preview swatch; folder picker and path display;
   template field with token chips and live preview; hotkey rows; About/version.
   (manual: each control changes behaviour and persists after relaunch)
3. Login item: `SMAppService.mainApp.register()/unregister()` on toggle, reflect
   `.requiresApproval` with a hint and **Open Login Items**; failures surface.
   (manual: with the app in `/Applications`)
4. Wire Settings… menu item and `⌘,`; singleton window and frame autosave.
   (manual)

**Acceptance:** every setting persists and applies immediately where sensible;
the login toggle reflects the real system state.

## Task 10 — Polish, icon, README, end-to-end QA

**Goal:** ship-quality finish and a repeatable verification pass.

**Files**

- `scripts/make-icon.swift` (final art)
- `Sources/Resources/Assets.xcassets/AppIcon.appiconset/*`
- `Sources/Editor/EditorView.swift`, `Sources/History/HistoryView.swift`,
  `Sources/Settings/SettingsView.swift` (spacing, empty states, accessibility)
- `README.md`

**Steps**

1. Visual pass on all windows in light/dark: alignment, materials, focus rings,
   tooltips, accessibility labels for icon-only controls. (manual)
2. Final app icon; regenerate the asset catalog via `make icon`. (manual: Finder
   and menu bar appearance)
3. README: requirements (macOS 15+, Xcode 27), `brew install xcodegen`,
   `make install`, permissions (Screen Recording, Accessibility for paste),
   the `⇧⌘3` note, uninstall instructions, QA checklist. (review)
4. Full clean verification: `make clean project test build install`; then run the
   manual matrix:
   - first launch, menu bar icon, no Dock icon
   - screen/area/window capture and cancel paths
   - each background mode
   - all 13 tools + undo/redo + text commit/cancel
   - `Esc` copy, `⌘S` save, copy/save/after-action settings
   - filename templates and collisions
   - history copy/paste/edit/delete/clear/prune
   - hotkeys from another app, rebinding, conflict notice
   - launch at login toggle and approval state
   - light/dark, multi-display, Retina
5. Record the verification result in the commit message and finish with a review
   of the whole diff.

## Final verification

- `make test` is green; no test is skipped without a written reason.
- `make install` produces `/Applications/Screenshots.app` signed with the
  configured identity; `codesign -dv` matches.
- The app launches as a menu bar-only accessory and the entire manual matrix in
  Task 10 passes.
- The spec's Acceptance section is satisfied; deviations are recorded in the
  spec before merge.
