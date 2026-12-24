<img src="icon/AppIcon.svg" width="112" alt="">

# Advanced Sidecar

Use an iPad as a monitor for your Mac over USB. Advanced Sidecar is a macOS menu bar app that starts Sidecar when you plug the iPad in, and gives you the plain iPad back when you unplug it. It works with a headless Mac mini too, without an HDMI dummy plug.

```sh
brew install ivan-khr85/tap/advanced-sidecar
```

For Apple silicon and macOS 26 or later. [Other ways to install](#install)

![An iPad as the Mac's display, with the Advanced Sidecar menu open](docs/ipad.jpg)

macOS can reconnect Sidecar by itself, but none of its settings depend on the cable. I needed that for a Mac without a monitor: on USB the iPad is its screen, off USB the same iPad is a test device for development builds.

## Modes

| Mode | When you plug in | When you unplug |
| --- | --- | --- |
| While It Is on USB (default) | connects | disconnects in about 3 seconds, or 10 if the Mac can't hear the iPad over Bluetooth |
| On USB, Then Stay on Wi-Fi | connects | stays connected over Wi-Fi |
| Only When Asked | does nothing | stays connected over Wi-Fi |

Connect in the menu works in every mode, with or without the cable. After Disconnect the iPad is left alone until you plug it in again. If you close the display on the iPad, you can use the iPad itself on the cable, and the display comes back when you lock the iPad and unlock it again. When Closed on the iPad in the menu changes that.

When the Mac's screen goes to sleep, the iPad is a plain iPad too. Unlock the iPad on the cable or plug it in again, and the Mac wakes up with it.

<img src="docs/menu.png" width="310" alt="The menu: connection status, three modes, iPad and display choices">

The rest of the menu:

- iPad: connect any iPad, or only the one you pick.
- Use It As: where you arranged it in System Settings, the main display, or a mirror of the monitor.
- When Closed on the iPad: reopen the display when you lock the iPad and unlock it again, reopen it at once, or keep it closed until you plug the iPad in again. This is only about closing it yourself: macOS restores a broken connection on its own.
- Unlock the Mac with the iPad: one Face ID for both, see below.
- Open at Login.

### Without a monitor

Sidecar closes a session when the iPad would be the only display. On a Mac without a monitor the app adds an invisible second display for as long as the session lasts, and the iPad becomes the main one. It also connects while the Mac is locked or its screen is asleep.

### Unlock the Mac with the iPad

Unlock the iPad on the cable, and the Mac it is a display of unlocks too. This is off by default, because from then on whoever can unlock the iPad, with Face ID, Touch ID or just the passcode, can also unlock the Mac.

To turn it on, plug in the iPad, choose Unlock the Mac with the iPad in the menu and enter your Mac password. Then allow the app to type, in Privacy & Security settings:

- macOS 27.3 and later: click +, choose Advanced Sidecar and then Override System Protections.
- Earlier versions: switch Advanced Sidecar on in the list.

If you skipped this step, Allow It in Privacy & Security Settings… in the menu takes you there again.

An app with this permission can control the whole Mac, and macOS 27.3 warns you about that at length. Advanced Sidecar uses it only to type your password on the lock screen. There is no smaller permission that works: since 27.3 System Settings lets you choose single apps, even loginwindow, which shows the lock screen, but macOS then refuses the keys.

Good to know:

- macOS has no call that unlocks it, so the app types your password on the lock screen. The password stays in your login keychain; turning this off deletes it.
- It works only with the iPad you turned it on with, only on the cable, and only if that iPad has a passcode.
- Unlock the iPad after you plug it in. One that is already unlocked only brings the display back, and so does one that was locked for more than an hour, because iPadOS lets the Mac see it only after you unlock it. Then lock the iPad and unlock it again.
- If you lock the iPad again before the Mac has opened, the Mac stays locked too.
- After a restart or a logout you type the password yourself, because the app isn't running yet.
- When you change your Mac password, turn this on again. The same goes for every new build if you build the app yourself, because macOS takes it for another app.

## Install

You need a Mac with Apple silicon and macOS 26 or later, and an iPad that supports Sidecar and uses the same Apple Account. For macOS 15 or an Intel Mac there is [version 0.1.1](https://github.com/ivan-khr85/advanced-sidecar/releases/tag/v0.1.1).

With [Homebrew](https://brew.sh), run `brew install ivan-khr85/tap/advanced-sidecar` and open Advanced Sidecar from Applications.

Or download the dmg from the [latest release](https://github.com/ivan-khr85/advanced-sidecar/releases/latest), open it, drag Advanced Sidecar to Applications and open it from there. I have used it with an iPad only on macOS 27.3 and iPadOS 27.3. On macOS 26.6 I have tested it in a virtual machine [with a fake iPad](Tests/FakeIPad/README.md).

Or build it yourself with Apple's Command Line Tools (`xcode-select --install`):

```sh
git clone https://github.com/ivan-khr85/advanced-sidecar.git
cd advanced-sidecar
make install
```

To remove it, turn off Unlock the Mac with the iPad and Open at Login, quit the app and delete it from `/Applications`. If you installed it with Homebrew, `brew uninstall --zap advanced-sidecar` deletes the app, its settings and the saved password.

## Start it from the iPad

iPadOS has no button for this, but a shortcut can ask the Mac over SSH:

1. On the Mac, turn on Remote Login in System Settings > General > Sharing.
2. On the iPad, create a shortcut with the Run Script over SSH action. Enter the Mac's address and your user name, choose SSH Key as the authentication and copy the public key.
3. On the Mac, add that key to `~/.ssh/authorized_keys` on one line, limited to this single command:

   ```
   restrict,command="notifyutil -p io.github.ivan-khr85.advanced-sidecar.connect" ssh-ed25519 AAAA...
   ```

4. Use the same command as the script. Copy Command for an iPad Shortcut in the menu copies it.

I have tested the command over SSH from another computer, not the shortcut itself.

## Scripts

```sh
notifyutil -p io.github.ivan-khr85.advanced-sidecar.connect
notifyutil -p io.github.ivan-khr85.advanced-sidecar.disconnect
defaults write io.github.ivan-khr85.advanced-sidecar mode manual
```

| Key | Values | Default |
| --- | --- | --- |
| `mode` | `usb`, `usbThenWiFi`, `manual` | `usb` |
| `iPad` | the ID that `defaults read` shows after you pick an iPad in the menu | any iPad |
| `arrangement` | `remembered`, `main`, `mirror` | `remembered` |
| `whenClosed` | `unlock`, `atOnce`, `plugIn` | `unlock` |
| `openAtLogin` | `-bool true`, `-bool false` | `false` |

The log: `log show --last 10m --info --predicate 'subsystem == "io.github.ivan-khr85.advanced-sidecar"'`

## When the iPad doesn't answer

macOS opens an error window for every failed attempt, so the app stops after three and waits for the next plug-in.

Once, after an iPadOS update, every attempt failed with error -201 even though the iPad was unlocked and on the cable. The Sidecar service on the iPad was stuck. Restarting it from a Mac with Xcode helped (the iPad needs Developer Mode):

```sh
xcrun devicectl device info processes --device <UDID> | grep SidecarRelay
xcrun devicectl device process terminate --device <UDID> --pid <PID> --kill
```

The fix comes from [this thread](https://developer.apple.com/forums/thread/850713) on the Apple Developer Forums.

## Ideas

- A ready-made shortcut that starts the display from the iPad, without the SSH setup above.
- An iPad app with a Connect button.

Would you use one of them? [Open an issue](https://github.com/ivan-khr85/advanced-sidecar/issues) and I'll make it.

## Private APIs

Sidecar has no public API. The app uses SidecarCore, the framework behind the Screen Mirroring menu, virtual displays from CoreGraphics, and MobileDevice, with which Finder talks to an iPad on the cable. The iPad tells over it when it is unlocked. All private declarations are in [PrivateAPI.h](Sources/PrivateAPI/PrivateAPI.h). A macOS update can break them; if the Sidecar calls are gone, the menu says that this version of macOS is not supported.

## Similar projects

- [SidecarLauncher](https://github.com/Ocasio-J/SidecarLauncher) connects and disconnects from the command line.
- [automatic-sidecar](https://github.com/kevintraver/automatic-sidecar) is a background agent that watches the USB-C ports.
- [auto-ipad-sidecar](https://github.com/koonweee/auto-ipad-sidecar) connects over USB, also on Macs without a monitor, and can switch Dock settings.

## License

[MIT with the Commons Clause](LICENSE): you may use the app, at work too, change it and share it, but not sell it. Versions 0.1.0 and 0.1.1 stay under the MIT License alone.
