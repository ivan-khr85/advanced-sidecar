#!/bin/bash
# Takes the app and its fake iPad through everything that must, and must not, open a locked Mac.
# The virtual machine has to be prepared first: Tests/FakeIPad/README.md

app=io.github.ivan-khr85.advanced-sidecar.fake-ipad
bundle="$(cd "$(dirname "$0")" && pwd)/Advanced Sidecar.app"
log=/tmp/fake-ipad.log
failed=0

ipad() { notifyutil -p "fake-ipad.$1"; }
ask() { notifyutil -p "$app.$1"; }

mac() {
    if [ "$(ioreg -n Root -d1 -a | plutil -extract IOConsoleLocked raw -)" = true ]; then echo locked; else echo open; fi
}

display() {
    case "$(grep -E ' iPad: (ready|is a display|is a plain iPad)$' "$log" | tail -1)" in
        (*"is a display") echo on ;;
        (*) echo off ;;
    esac
}

screen() {
    case "$(osascript -l JavaScript -e 'ObjC.import("CoreGraphics"); $.CGDisplayIsAsleep($.CGMainDisplayID())')" in
        (0) echo on ;;
        (*) echo dark ;;
    esac
}

wait_until_display() {
    local end=$((SECONDS + $1))
    until [ "$(display)" = on ]; do
        [ $SECONDS -lt $end ] || return 1
        sleep 0.1
    done
}

wait_until_open() {
    local end=$((SECONDS + $1))
    until [ "$(mac)" = open ]; do
        [ $SECONDS -lt $end ] || return 1
        sleep 0.2
    done
}

# What the iPad and the app did since the case began, in order.
story() {
    {
        tail -n "+$first_line" "$log"
        /usr/bin/log show --start "$started" --info --style compact --predicate "subsystem == '$app'" |
            sed -nE 's/^[0-9-]+ ([0-9:.]+) +[A-Za-z]+ +[^]]*\] \[[^]]*\] (.*)/\1 app: \2/p'
    } | sort | sed 's/^/          /'
}

# Every case starts with an open Mac. If the last one left it locked, the right iPad opens it.
begin() {
    if [ "$(mac)" = locked ]; then
        ipad lock
        sleep 2
        ipad unlock
        wait_until_open 20 || { echo "The Mac stays locked. Type its password there. This is what happened:"; story; exit 1; }
    fi
    sleep 0.5
    started=$(date '+%Y-%m-%d %H:%M:%S')
    first_line=$(($(wc -l < "$log") + 1))
}

result() {
    if [ "$1" = "$2" ]; then
        echo "  ok    $3"
    else
        echo "  FAIL  $3: $2, not $1"
        story
        failed=$((failed + 1))
    fi
}

opens() {
    wait_until_open 20
    result open "$(mac)" "$1"
}

stays_locked() {
    wait_until_open 8
    result locked "$(mac)" "$1"
}

display_is() {
    sleep 5
    result "$1" "$(display)" "$2"
}

pgrep -qx AdvancedSidecar || { echo "Open the app first."; exit 1; }
security find-generic-password -s $app > /dev/null 2>&1 || { echo "Turn on Unlock the Mac with the iPad first."; exit 1; }

for mode in usb usbThenWiFi; do
    defaults write $app mode $mode

    echo "Mode $mode, opens the Mac:"
    begin; ipad lock-mac; ipad lock; sleep 2; ipad unlock
    opens "both are locked"

    begin; ipad lock-mac; ipad lock; sleep 1; pmset displaysleepnow; sleep 8; ipad unlock
    opens "the Mac's screen is dark"

    begin; ipad lock-mac; ipad lock; sleep 1; open -a ScreenSaverEngine; sleep 4; ipad unlock
    opens "a screen saver is on"

    begin; ipad end-display; sleep 3; ipad lock-mac; ipad lock; sleep 2; ipad unlock
    opens "the display had been closed on the iPad before both were locked"

    for pause in 0.6 1.5 4; do
        begin; ipad unplug; ipad lock; ipad lock-mac; sleep 4; ipad plug; sleep $pause; ipad unlock
        opens "the cable goes into a locked iPad, unlocked $pause s later"
    done

    begin; ipad lock-mac; sleep 1; pkill -x AdvancedSidecar; sleep 1; open -g "$bundle"; sleep 2
    ipad plug; sleep 6; ipad lock; sleep 2; ipad unlock
    opens "the app has started behind the lock screen"

    echo "Mode $mode, leaves it locked:"
    begin; ipad unplug; ipad lock-mac; sleep 1; ipad plug
    stays_locked "the cable goes into an open iPad"

    begin; ipad unplug; ipad lock; ipad locked-for-hours; ipad lock-mac; sleep 1; ipad plug; sleep 1; ipad unlock
    stays_locked "the iPad had been locked for hours before the cable went in"

    begin; ipad unplug; ipad other-ipad; sleep 1; ipad plug; sleep 5; ipad lock-mac; ipad lock; sleep 2; ipad unlock
    stays_locked "another iPad with the same name"
    ipad unplug; ipad first-ipad; sleep 1; ipad plug; sleep 5

    begin; ipad unplug; ipad lying-ipad; sleep 1; ipad plug; sleep 5; ipad lock-mac; ipad lock; sleep 2; ipad unlock
    stays_locked "another iPad that gives the first one's ID"
    ipad unplug; ipad honest-ipad; sleep 1; ipad plug; sleep 5

    begin; ipad no-passcode; ipad lock-mac; ipad lock; sleep 2; ipad unlock
    stays_locked "the iPad has no passcode"
    ipad passcode

    begin; ipad lock-mac; ipad lock; sleep 1; ipad end-display; sleep 1; ipad unlock
    stays_locked "the display is closed on the locked iPad"

    # The display starts about 13 seconds after the unlocking, and stays_locked begins to look then.
    begin; ipad slow-sidecar; ipad end-display; sleep 3; ipad lock-mac; ipad lock; sleep 2
    ipad unlock; sleep 3; ipad lock; sleep 10
    stays_locked "the iPad is locked again before the display starts"
    result on "$(display)" "and the display has started by then"
    ipad fast-sidecar

    begin; ipad lock; sleep 2; ipad hidden-unlock; sleep 1; ipad lock-mac; sleep 2; ipad false-unlock
    stays_locked "an app on the iPad hides an unlocking and repeats it later"

    begin; ipad lock-mac; sleep 1; ask connect
    stays_locked "a script asks for the display"
done

echo "The display:"
defaults write $app mode usb
begin; ipad unplug
display_is off "ends when the cable is out"

begin; ipad plug; sleep 5; ipad wired-only; ipad unplug; sleep 10
display_is off "ends when the cable is out and the Mac can't hear the iPad without it"
ipad wireless-too

begin; ipad lock; sleep 1; ipad plug
display_is on "starts on a locked iPad too"

begin; ipad unlock; sleep 1; ipad end-display-and-lock; sleep 1; ipad unlock
display_is off "stays off when it is closed on the iPad, which locks itself then and is unlocked"

begin; ipad lock; sleep 1; ipad unlock
display_is on "comes back when that iPad is locked and unlocked"

begin; ipad lock; sleep 1; ipad end-display; sleep 1; ipad unlock
display_is off "stays off when it is closed on the locked iPad"

begin; ipad lock; sleep 1; ipad unlock
display_is on "comes back when that iPad is locked and unlocked again"

# The app tries again 10 seconds after a failure.
begin; ipad end-display; sleep 3; ipad lock; sleep 1; ipad unlock; wait_until_display 10; sleep 1.5; ipad end-display; sleep 8
display_is off "stays off when it is closed as soon as it has started"

begin; ipad lock; sleep 1; ipad unlock; wait_until_display 10; sleep 3; ipad lock-mac; ipad lock; sleep 2; ipad unlock; sleep 1; ipad end-display
display_is off "stays off when it is closed while the Mac opens"

begin; ipad lock; sleep 1; ipad unlock
display_is on "comes back after that too"

defaults write $app whenClosed plugIn
begin; ipad end-display; sleep 3; ipad lock; sleep 1; ipad unlock
display_is off "stays off with Stay Closed Until It Is Plugged In Again"

begin; ipad unplug; sleep 2; ipad plug
display_is on "comes back when it is plugged in again"

defaults write $app whenClosed atOnce
begin; ipad end-display
display_is on "comes back by itself with Reopen at Once"

begin; ipad lock; sleep 1; ipad end-display
display_is on "comes back by itself on a locked iPad too"
ipad unlock; sleep 1
defaults delete $app whenClosed

begin; ask disconnect; sleep 1; ipad lock; sleep 1; ipad unlock
display_is off "doesn't come back after Disconnect, also when the iPad is unlocked"

begin; ask connect
display_is on "comes back with Connect"

defaults write $app mode usbThenWiFi
begin; ipad unplug
display_is on "stays on Wi-Fi in that mode"

begin; ipad plug; sleep 5; ipad wired-only; ipad unplug; sleep 2; pmset displaysleepnow; sleep 8
result dark "$(screen)" "the Mac's screen is dark"
ipad plug; sleep 3
result on "$(screen)" "comes back when the cable does, also if the Mac couldn't hear the iPad without it"
ipad wireless-too
defaults delete $app mode
if [ $failed = 0 ]; then echo "Everything is as it should be."; else echo "Failed: $failed"; fi
exit $((failed > 0))
