# Screenshots

A native menu-bar-only macOS screenshot app: capture the screen, an area or a
window, annotate it in the built-in editor, and keep every capture in a
persistent local history. It lives in the menu bar with no Dock icon, and its
three global shortcuts can be rebound.

## Requirements

- macOS 15.0 or later
- Xcode 27.2 at `/Applications/Xcode.app`
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

## Build, test, install

| Command | What it does |
| --- | --- |
| `make project` | Generate `Screenshots.xcodeproj` from `project.yml` |
| `make build` | Build the Debug app into `build/` |
| `make test` | Quit any running Screenshots copy, then run the test suite |
| `make install` | Build, copy to `/Applications/Screenshots.app`, sign and launch |
| `make run` | Build and open the built app without installing |
| `make icon` | Regenerate the AppIcon asset catalog |
| `make clean` | Remove build artifacts |

`make install` signs the copied app with the local `Screenshots Local` identity
when one exists and falls back to ad-hoc signing otherwise. Create the stable
identity once with `scripts/setup-signing.sh --create`; run
`scripts/setup-signing.sh` to check whether it is present.

`make test` quits a running copy first, because the hosted test runner cannot
launch while another instance of the app is running.

## Permissions

- **Screen Recording** is requested on the first capture. If it is denied, an
  alert offers to open System Settings › Privacy & Security › Screen Recording.
- **Accessibility** is needed only for History › Paste, which activates the app
  you were in before the capture and sends ⌘V. Without it, the image is still
  copied to the clipboard and an alert explains the copy-only fallback.
- Ad-hoc signing changes the signature on every rebuild, so macOS may ask for
  Screen Recording again after a rebuild. The `Screenshots Local` identity
  avoids the churn.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| ⇧⌘1 | Capture Screen |
| ⇧⌘2 | Capture Area |
| ⇧⌘3 | Capture Window |
| ⌘Y | History |
| ⌘, | Settings |

⇧⌘1–3 are global hotkeys and fire from any app. ⌘Y and ⌘, are application menu
shortcuts: they act when Screenshots is the frontmost app.

macOS also uses ⇧⌘3 for its own screenshots, so **Capture Window may not
receive it** while the system shortcut is enabled. The app shows a one-time
notice at first launch; rebind Capture Window in **Settings › Shortcuts**, or
free ⇧⌘3 in System Settings › Keyboard › Keyboard Shortcuts › Screenshots.

In the editor:

| Shortcut | Action |
| --- | --- |
| Esc / ⌘C | Copy the image and close the editor |
| ⌘S | Save the image and close the editor |
| ⌘Z / ⇧⌘Z | Undo / redo |
| Delete | Delete the selected annotation |
| Arrow keys | Nudge the selected annotation; holding a key accelerates the step and ⇧ multiplies the current step by ten; with nothing selected they do nothing |
| V A L R H T N M B E S Z G | Pointer, Arrow, Line, Rectangle, Highlighter, Text, Counter, Ruler, Blur, Erase, Spotlight, Zoom, Magnifier |

Esc cancels inline text instead of copying; Return commits it and Esc cancels
it. ⌘S commits an in-progress text field before saving.

## Settings

- **After capture**: edit, copy, or save to the save folder. New captures are
  added to History in every mode.
- **Window background**: Transparent keeps the window shadow and alpha, Solid
  colour fills transparent pixels with the chosen colour, and Trim crops to the
  window's visible edges.
- **Filename**: template with `{yyyy}` `{MM}` `{dd}` `{HH}` `{mm}` `{ss}`
  `{kind}` tokens, a live preview, and collision suffixes (` 2`, ` 3`, …).
  `/` and `:` become `-`, surrounding spaces are trimmed, and `.png` is added.
- **Save folder**: defaults to `~/Desktop`.
- **Shortcuts**: recorders for the three capture actions, with duplicate and
  reserved-shortcut warnings.
- **Launch at login**: off by default. Turning it on registers the app through
  `SMAppService` and adds it to System Settings › General › Login Items. macOS
  may require approval there before the app actually launches; when it does,
  Settings shows an approval hint with an **Open Login Items** button, and the
  app must stay in `/Applications`.

## History

History is stored at `~/Library/Application Support/Screenshots/History` as a
`<uuid>.png` flattened image, an optional `<uuid>.base.png` original base image
(created on the first edit), and a `<uuid>.json` sidecar holding metadata and
the editable annotations. Reopening an edited entry restores the base image and
its annotations; legacy entries without a base image still open and become
editable after their next export. The newest 200 entries are kept; older entries
and their files are pruned.

Hovering a card shows Copy, Paste, Edit and Delete over the thumbnail; **Save
As…** is only in the card's context menu. **Clear History…** deletes everything
after a confirmation. Paste requires Accessibility access and a recorded
previous app; otherwise it falls back to copying.

## Uninstall

1. Quit Screenshots from the menu bar (Quit Screenshots, or ⌘Q).
2. Turn off **Launch at login** in Settings › General, or remove Screenshots in
   System Settings › General › Login Items.
3. Delete `/Applications/Screenshots.app`.
4. `defaults delete dev.vitor.screenshots`
5. `rm -rf "$HOME/Library/Application Support/Screenshots"`

## Manual QA checklist

- [ ] First launch: menu bar icon appears, no Dock icon, the one-time ⇧⌘3
      conflict notice appears, Quit exits.
- [ ] Capture Screen, Area and Window from the menu and shortcuts; Esc cancels
      area and window selection.
- [ ] Window backgrounds: Transparent, Solid colour and Trim all render
      correctly.
- [ ] All 13 tools work; undo/redo, text commit with Return and cancel with Esc
      behave.
- [ ] Esc copies, ⌘S saves, and the after-capture setting controls edit, copy
      and save.
- [ ] Filename tokens render in the preview and on disk; collisions gain
      ` 2`, ` 3`, ….
- [ ] History: Copy, Paste, Edit, Delete, Save As…, Clear History… and the
      200-entry prune.
- [ ] Hotkeys fire from another app, rebinding applies immediately, and the
      ⇧⌘3 conflict notice appears once.
- [ ] Launch at login is off by default, toggles, and needs the app in
      `/Applications`; when macOS requires approval, the hint and **Open Login
      Items** button appear.
- [ ] Light and dark appearance, multiple displays and Retina scaling.

## Known limitations

- macOS may claim ⇧⌘3, so Capture Window can require rebinding.
- History › Paste needs Accessibility access and degrades to copy without it.
- Area capture is click-drag only; the selection cannot be resized or adjusted.
- Ad-hoc signing can re-prompt for Screen Recording after rebuilds.
- Paste falls back to copy when no previous app was recorded or it has quit.
- PNG encoding and history writes run on the main thread, so a very large capture
  can pause the UI briefly.
- History persistence failures are logged and the capture or export still
  succeeds; prune failures during an insert stay silent by design.
