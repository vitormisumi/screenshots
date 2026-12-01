# Screenshots

A native, keyboard-first macOS menu bar app for capturing, annotating and
saving screenshots. This is the Task 1 scaffold: the app builds, installs and
lives in the menu bar; capture, editor, history and settings arrive in later
tasks. The full README lands in Task 10.

## Requirements

- macOS 15.0 or later
- Xcode 27.2 at `/Applications/Xcode.app`
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

## Build, test, install

```sh
make project   # generate Screenshots.xcodeproj from project.yml
make build
make test
make install   # install to /Applications/Screenshots.app and launch it
```

`make install` re-signs the copied app with the `Screenshots Local` identity
when one exists, and falls back to ad-hoc signing otherwise. See
`scripts/setup-signing.sh` for the optional stable identity.

`make test` first quits a running Screenshots, because the hosted test runner
cannot launch while another instance of the app is running.

## Permissions

Screen Recording access is requested on the first capture. Because ad-hoc
signatures change with every build, macOS may ask for the permission again
after a rebuild; `scripts/setup-signing.sh` explains a stable local identity
that avoids the churn.

## Development shortcuts

```sh
make icon      # regenerate the AppIcon asset catalog
make run       # build and open the built app
make clean     # remove build artifacts
```
