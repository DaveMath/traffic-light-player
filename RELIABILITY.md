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

So the usual Raspberry Pi steps (moving logs to RAM, turning off swap, a read-only overlay) are not needed here. No such changes were made on this Pi.

One exception: give the Pi a few minutes after assigning new content before cutting its power. A download that is interrupted has to start again.

## What this package does

- **`service` (the LED script)** writes no files and no logs. It only reads the settings and switches a pin. The strip always starts off, and the script checks the settings again every 2 seconds.
- **`node.lua`** keeps nothing on the card. The current theme is worked out from the clock, so the light carries on in the right place after a power cut.
- **A late or broken file** never leaves a lens black. The current photo stays up for up to 15 seconds longer, and a file that can't be read is skipped.

The clock comes from the network. After a power cut without internet, the lights and themes still run, but may not match the real time.

## What software can't fix

Trouble can still come from here:

- **Power supply.** Use the official 5.1 V, 3 A supply. info-beamer flagged this Pi for repeated unexpected reboots, and lists an unreliable power source as a likely reason.
- **Wi-Fi.** The Pi dropped off Wi-Fi several times and did not always come back until it was restarted. The light keeps playing what it has, but gets no changes. A network cable avoids this.
- **SD card.** Use a good one from a known brand. A replacement only needs info-beamer's install files, and the content downloads again.

## Reading the logs

Turn on SSH in the device's **Edit configuration**, under **Advanced/Development**, and add a public key. Password login is not possible. Then:

```bash
ssh root@ADDRESS-OF-THE-PI
logread        # everything still in memory
logread -f     # follow live
```

Copy anything worth keeping before restarting the Pi, because the restart clears it.
