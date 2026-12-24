# Advanced Sidecar: instructions for AI agents

A macOS menu bar app in Swift 6, built with Swift Package Manager, without dependencies. Everything it shows is in the
menu bar: no windows, no Dock icon.

## Code

- `Situation.swift` decides the next step from plain values, `SidecarLink.swift` carries it out. New behaviour starts
  with a test of `Preferences.step(in:)` or `Situation.updated(...)`.
- Every private declaration lives in `Sources/PrivateAPI/PrivateAPI.h`. SidecarCore and MobileDevice are looked up at
  run time, and the app checks that their calls exist before using them.
- The Command Line Tools must be enough to build it: no `@State` and no other macros that only Xcode has.
- A Mac whose screen is asleep hardly listens to Bluetooth, so what the iPad is doing then comes over USB
  (`UnlockWatcher.swift`).
- macOS opens an error window for every failed Sidecar attempt, so never retry without a limit.
- The Mac's password goes only to the process of the lock screen, key by key while that screen is up
  (`LockScreen.swift`), and never into a log.
- No device names, serial numbers or other personal data in code, logs, screenshots or release notes.

## Checks

- `make test`
- `make fake-ipad` and then `check.sh` in a virtual machine (`Tests/FakeIPad/README.md`): the real app with a fake iPad,
  for changes to the lock screen, to the lock of the iPad or to the order of events. New cases go into `check.sh`.
- On a real iPad: plug in, unplug in both USB modes, unplug while the Mac's Bluetooth is off, connect without the cable,
  connect while the Mac's screen is asleep, close the display on the locked iPad and on the open one, unlock the locked
  Mac with the iPad. Read the log after each step (README, Scripts) and look for error windows on the Mac.

## Every new version gets a GitHub release

Publish only when the owner asks for it.

1. Raise `CFBundleShortVersionString` (semantic versioning) and `CFBundleVersion` in `Info.plist`.
2. Run all the checks above.
3. Replace the pictures in `docs/` if the menu changed, and update the README.
4. `make dist` builds the app for Apple silicon, signs it with Developer ID, has Apple notarize it and leaves
   the dmg, the zip and `SHA256SUMS` in `build/`. It needs Xcode, signed in to the owner's Apple Account.
5. Commit, tag the commit `vX.Y.Z` and push both.
6. Create the release with `gh release create vX.Y.Z`, the dmg, the zip, `SHA256SUMS` and the release notes.
7. In the repository `ivan-khr85/homebrew-tap`, set `version` and `sha256` (the dmg's line in `SHA256SUMS`) in
   `Casks/advanced-sidecar.rb`, check it with `brew style`, commit and push. Without this `brew upgrade` stays on the old version.

`icon/AppIcon.icns` is drawn from `AppIcon.svg`, and from `AppIcon-small.svg` for 16 and 32 pixels.

`dmg/` holds the window people see when they open the dmg. `background.svg` is the source of `background.tiff`, which
has it at 1x and 2x (`tiffutil -cathidpicheck`); `DS_Store` keeps the window size and the places of the icons.

Release notes are for people who use the app. Every version says:

- what is new, changed or fixed since the last version, in plain words, with the menu item or setting named;
- what to do when updating, if anything;
- which versions of macOS and iPadOS it was tested on, and what was not tested;
- known problems.
