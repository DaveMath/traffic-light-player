# Power cuts, logs and the SD card

**Short version:** info-beamer's operating system already handles this. Nothing in it was changed, and nothing needs to be. You can switch the Pi off at the wall.

## What info-beamer OS does

| Concern | How it is handled | Source |
|---|---|---|
| Sudden power loss | The system partition is always read-only while running. A device never needs a clean shutdown | [Creating a reliable operating system](https://info-beamer.com/blog/building-a-reliable-raspberry-pi-distribution) |
| Power loss during an update | Safe since release 7 | [Release 7](https://info-beamer.com/blog/info-beamer-hosted-update-stable-0007) |
| Logs wearing out the SD card | The last 1 MB of logs is kept in RAM, not on the card. It is gone after a restart | [Device configuration](https://info-beamer.com/doc/device-configuration) |
| Damaged photos or videos | Detected and downloaded again | [Operating system](https://info-beamer.com/best-raspberry-pi-digital-signage-operating-system) |
| Player hangs | A hardware watchdog restarts the Pi | [Creating a reliable operating system](https://info-beamer.com/blog/building-a-reliable-raspberry-pi-distribution) |

Checked over SSH on this Pi (release 16): the system runs from a read-only image, there is no swap, and logs and temporary files are in RAM. Only the content partition can be written, and changes to it are collected for up to 10 minutes before they go to the card.

Measured on December 24, 2026: 23 MB written to the card in 11.6 hours, a period that included several updates of this package, and nothing at all during 65 seconds of watching during the night hours, when no photos played.

So the usual Raspberry Pi steps (moving logs to RAM, turning off swap, a read-only overlay) are not needed here. No such changes were made on this Pi.

One exception: wait about 10 minutes after assigning new content before cutting the power. Otherwise some of it may have to be downloaded again.

## What this package does

- **`service`** writes no files. It reads the settings, works the pins for the LED strip and the button, and turns the screens off and on. It only logs button presses and screen changes, and logs are kept in memory. The strip always starts off, and the script checks the settings again every 2 seconds.
- **`node.lua`** keeps nothing on the card. The current theme is worked out from the clock, so the light carries on in the right place after a power cut.
- **A late or broken file** never leaves a lens black. The current photo stays up for up to 15 seconds longer, and a file that can't be read is skipped.

- **Screens off** stops the player, not the Pi. The first automatic night, December 26, 2026, ended as planned: the player started again at 8:00 AM without a restart of the Pi. If the script itself restarts during the 5 minutes after a button press, the screens go off early.

The clock comes from the network. After a power cut without internet, the lights and themes still run, but may not match the real time.

## What software can't fix

Trouble can still come from here:

- **Power supply.** Use the official 5.1 V, 3 A supply. info-beamer flagged this Pi for repeated unexpected reboots, and lists an unreliable power source as a likely reason.
- **Files that are too big.** If the player is stuck for 15 seconds, the watchdog restarts the Pi, which looks just like a power problem. Full-size 3400x2300 scans are the likely cause of the early restarts here. Convert everything first, see [VIDEOS.md](VIDEOS.md).
- **Wi-Fi.** The Pi dropped off Wi-Fi several times and did not always come back until it was restarted. The light keeps playing what it has, but gets no changes. A network cable avoids this.
- **SD card.** Use a good one from a known brand. A replacement only needs info-beamer's install files, and the content downloads again.

## Reading the logs

Turn on SSH in the device's **Edit configuration**, under **Advanced/Development**, and add a public key. Password login is not possible. Then:

```bash
ssh root@ADDRESS-OF-THE-PI
logread        # everything still in memory
logread -f     # follow live
logread | grep -E "theme:|VIDEO|CANNOT|failed"   # what the player did
vcgencmd get_throttled   # 0x0 = no low voltage since the last start
```

Copy anything worth keeping before restarting the Pi, because the restart clears it.
