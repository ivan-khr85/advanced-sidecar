# Advanced Sidecar: instructions for AI agents

A macOS menu bar app in Swift 6, built with Swift Package Manager, without dependencies. Everything it shows is in the
menu bar: no windows, no Dock icon.

## Code

- `Situation.swift` decides the next step from plain values, `SidecarLink.swift` carries it out. New behaviour starts
  with a test of `Preferences.step(in:)` or `Situation.updated(...)`.
- Every private declaration lives in `Sources/PrivateAPI/PrivateAPI.h`. SidecarCore is looked up at run time, and the
  app checks that its calls exist before using them.
- The Command Line Tools must be enough to build it: no `@State` and no other macros that only Xcode has.
- macOS opens an error window for every failed Sidecar attempt, so never retry without a limit.
- No device names, serial numbers or other personal data in code, logs, screenshots or release notes.

## Checks

- `make test`
- On a real iPad: plug in, unplug in both USB modes, connect without the cable, connect while the Mac's screen is
  asleep. Read the log after each step (README, Scripts) and look for error windows on the Mac.

## Every new version gets a GitHub release

Publish only when the owner asks for it.

1. Raise `CFBundleShortVersionString` (semantic versioning) and `CFBundleVersion` in `Info.plist`.
2. Run all the checks above.
3. Replace the pictures in `docs/` if the menu changed, and update the README.
4. `make dist` builds the app for Apple silicon and Intel, signs it with Developer ID, has Apple notarize it and leaves
   the zip and `SHA256SUMS` in `build/`. It needs Xcode, signed in to the owner's Apple Account.
5. Commit, tag the commit `vX.Y.Z` and push both.
6. Create the release with `gh release create vX.Y.Z`, the zip, `SHA256SUMS` and the release notes.

Release notes are for people who use the app. Every version says:

- what is new, changed or fixed since the last version, in plain words, with the menu item or setting named;
- what to do when updating, if anything;
- which versions of macOS and iPadOS it was tested on, and what was not tested;
- known problems.
