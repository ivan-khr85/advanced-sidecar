# The app with a fake iPad

A virtual machine can't have an iPad on its cable, and a Mac you work on shouldn't lock itself again and again. So `make fake-ipad` builds the app together with a library that answers it in place of Sidecar and of the iPad. The app's own code stays the same. Only the bundle ID is another one, and the app starts only in a virtual machine.

Run it after changes to the lock screen, to the lock of the iPad or to the order of events, and on every new version of macOS.

## Prepare the machine

[tart](https://github.com/cirruslabs/tart) has ready images with the user `admin` and the password `admin`. One takes 33 to 40 GB.

```sh
make fake-ipad
tart clone ghcr.io/cirruslabs/macos-tahoe-base:latest fake-ipad   # or macos-golden-gate-base for macOS 27
tart run fake-ipad --dir=build:build/fake-ipad:ro
```

In the machine:

1. Copy the folder and open the app: `cp -R "/Volumes/My Shared Files/build" ~/fake-ipad; open ~/fake-ipad/*.app`
2. Plug the iPad in: `notifyutil -p fake-ipad.plug`
3. Choose Unlock the Mac with the iPad in the menu, enter the password and allow the app to type. Every new build needs both again.

## Run the checks

`~/fake-ipad/check.sh` takes about 12 minutes. In both USB modes it locks the Mac and the iPad in different ways and looks whether the Mac opens or stays locked; then it checks when the display starts and ends. A case that fails prints what the iPad and the app did, in order.

## Try something by hand

`notifyutil -p fake-ipad.<name>`. The iPad writes to `/tmp/fake-ipad.log`.

| Name | What happens |
| --- | --- |
| `plug`, `unplug` | the cable goes in or out |
| `lock`, `unlock` | the iPad is locked with its button, or opened with Face ID |
| `hidden-unlock`, `false-unlock` | the iPad is opened just after an app on it has sent the event of a lock, or an app only sends the event of an unlocking |
| `end-display`, `end-display-and-lock` | somebody closes the display on the iPad: an open one stays open, or locks itself as a real one does; a locked one always locks itself once more |
| `lock-mac` | the Mac is locked |
| `locked-for-hours` | the next time the cable goes into the locked iPad, it gives no data until it is unlocked |
| `no-passcode`, `passcode` | the iPad has no passcode, or has one again |
| `other-ipad`, `first-ipad` | from the next plug-in on it is another iPad with the same name, or the first one again |
| `lying-ipad`, `honest-ipad` | from the next plug-in on it is another iPad that gives the ID of the first one, or the first one again |
| `wired-only`, `wireless-too` | the Mac can't hear the iPad without the cable, as with Bluetooth off, or hears it again |
| `slow-sidecar`, `fast-sidecar` | Sidecar needs 12 seconds to start, or less than one |

Three cases need a person:

- `slow-sidecar`, lock the Mac, unlock the iPad. Open the Mac with the password and lock it again before the display starts: it has to stay locked.
- Change the Mac password: the Mac has to stay locked, and the option in the menu turns itself off.
- Take the permission away in System Settings: the Mac has to stay locked.

## What it can't show

- Sidecar itself. Only the order and the timing of the iPad's events come from the logs of a real one.
- A Mac without a monitor, or one that has gone to sleep.
- Mirror of the Monitor: mirroring makes the window server of the machine quit.

The checks on a real iPad stay.
