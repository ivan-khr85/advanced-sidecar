# Advanced Sidecar

A macOS menu bar app that makes an iPad a Sidecar display when you plug it in over USB, and gives you the plain iPad back when you unplug it.

![An iPad as the Mac's display, with the Advanced Sidecar menu open](docs/ipad.png)

macOS can reconnect Sidecar by itself, but none of its settings depend on the cable. I needed that for a Mac without a monitor: on USB the iPad is its screen, off USB the same iPad is a test device for development builds.

## Modes

<img src="docs/menu.png" width="320" align="right" alt="The menu: connection status, three modes, iPad and display choices">

| Mode | When you plug in | When you unplug |
| --- | --- | --- |
| While It Is on USB (default) | connects | disconnects in about 3 seconds |
| On USB, Then Stay on Wi-Fi | connects | stays connected over Wi-Fi |
| Only When Asked | does nothing | stays connected over Wi-Fi |

Connect in the menu works in every mode, with or without the cable. After Disconnect the iPad is left alone until you plug it in again.

The rest of the menu:

- iPad: connect any iPad, or only the one you pick.
- Use It As: where you arranged it in System Settings, the main display, or a mirror of the monitor.
- Reconnect If Interrupted on USB: start again if the session ends while the cable is in. It is off by default, so a session you end on the iPad stays ended.
- Open at Login.

### Without a monitor

Sidecar closes a session when the iPad would be the only display. On a Mac without a monitor the app adds an invisible second display for as long as the session lasts, and the iPad becomes the main one. It also connects while the Mac is locked or its screen is asleep.

## Install

You need macOS 15 or later and an iPad that supports Sidecar and uses the same Apple Account.

Download the zip from the [latest release](https://github.com/ivan-khr85/advanced-sidecar/releases/latest), unzip it, move Advanced Sidecar to Applications and open it. I have only tested it on macOS 27.3 with iPadOS 27.3, on Apple silicon.

Or build it yourself with Apple's Command Line Tools (`xcode-select --install`):

```sh
git clone https://github.com/ivan-khr85/advanced-sidecar.git
cd advanced-sidecar
make install
```

To remove it, turn off Open at Login, quit the app and delete it from `/Applications`.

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

There is no iPad app with a Connect button yet. If you would use one, open an issue and I'll write it.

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
| `reconnect` | `-bool true`, `-bool false` | `false` |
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

## Private APIs

Sidecar has no public API. The app uses SidecarCore, the framework behind the Screen Mirroring menu, and virtual displays from CoreGraphics. All private declarations are in [PrivateAPI.h](Sources/PrivateAPI/PrivateAPI.h). A macOS update can break them; if the Sidecar calls are gone, the menu says that this version of macOS is not supported.

## Similar projects

- [SidecarLauncher](https://github.com/Ocasio-J/SidecarLauncher) connects and disconnects from the command line.
- [automatic-sidecar](https://github.com/kevintraver/automatic-sidecar) is a background agent that watches the USB-C ports.
- [auto-ipad-sidecar](https://github.com/koonweee/auto-ipad-sidecar) connects over USB, also on Macs without a monitor, and can switch Dock settings.

## License

[MIT](LICENSE)
