# Yellow lens LED strip

A small white LED strip fills the dark gap behind the yellow lens and flashes in step with the yellow light on the screens. A USB port on the Pi 4 powers it, GPIO18 switches it, and info-beamer controls the timing.

**Status, December 23, 2026:** the code is in this repo, with the LED setting off by default. The strip is not wired yet. GPIO18 was tested on the Pi 4 itself with info-beamer OS stable-0016 (kernel 6.12): it switched on and off within 0.04 seconds of the planned times. It has not been tested with a real strip.

## Parts

| Part | What to get |
|---|---|
| Switch board | [DIYables MOSFET trigger module, 5-pack](https://www.amazon.com/Trigger-Presoldered-Frequency-Terminals-Solenoid/dp/B0HL7NMKM4). Listed for 5 to 36V loads and a 3.3V signal, presoldered, with screw terminals. |
| LED strip | 5V, plain white, not dimmable, two wires. For example, [UVTaoYuan 5V USB COB strip, 3.28 ft](https://www.amazon.com/UVTaoYuan-Lighting-Flexible-Display-Cabinet/dp/B0CDKVYPFN). |
| USB cable | The strip's own USB cable, or a spare USB-A cable |
| Jumper wire | One, with a female end for the Pi's pin |
| Multimeter | To check the wires before powering up |

Avoid:

- **12V strips.** USB only supplies 5V.
- **Strips with three wires or a DIN pin.** Those are addressable and need different wiring and code.
- **Strips with a touch or button dimmer.** They may not come back on when the power is switched.
- **IRF520 boards.** That chip is specified for a 10V signal, and the Pi's is 3.3V.

## Power limit

All the Pi 4's USB ports together can supply [1.2A](https://vilros.com/a/kb/articles/how-much-current-can-i-draw-from-a-raspberry-pi-usb-port). Keep the strip under about **0.3A**, because this Pi has had unexplained reboots.

A similar 3.28 ft strip is listed at 5W, which is about 1A. Cut it to about **10 inches**, which should draw roughly 0.25A. Cut only at the marked cut points, and keep the end with the USB cable.

## Wiring

Do all of this with the USB cable unplugged and the Pi shut down.

1. Cut the USB cable. Red is usually 5V and black is ground, but check with the meter because cheap cables vary. Tape off any other wires separately.
2. Connect everything using the labels on the board. Names vary by seller.

| From | To |
|---|---|
| USB red (5V) | Board power input + |
| USB black (ground) | Board power input - |
| Board output + | Strip + |
| Board output - | Strip - |
| Pi physical pin 12 (GPIO18) | Board trigger input (TRIG, SIG or PWM) |

The Pi and the board share a ground through the USB cable, so no separate ground wire is needed.

3. Check with the meter that:
   - 5V and ground are not touching
   - 5V does not reach the wire going to pin 12. **The Pi's pins only tolerate 3.3V, and 5V can damage the Pi.**
4. Plug in the USB cable and power up the Pi. The strip should stay dark until the LED setting is turned on.

Never power the strip from pin 12 itself. The pin only carries the signal.

## Code

This is already in this repo. It is one new file and two edits, shown here for reference.

### 1. New file: `service`

Name it exactly `service`, with no extension, in the same folder as `node.lua`. info-beamer [makes it executable and starts it](https://info-beamer.com/doc/package-services) after a sync.

```python
#!/usr/bin/python2.7
# Flashes an LED strip on GPIO18 in step with the yellow light in node.lua.
# Needs "permissions": {"gpio": "Access GPIO"} in node.json.
import json
import os
import time

PIN = 18      # GPIO18, physical pin 12
FADE = 0.6    # same as FADE in node.lua
FLASH = 0.9   # same as FLASH in node.lua
BLINKS = 3    # same as BLINKS in node.lua
GPIO = "/sys/class/gpio"
PIN_DIR = "%s/gpio%d" % (GPIO, PIN)


def write(path, value):
    with open(path, "w") as f:
        f.write(value)


def setup_pin():
    if not os.path.exists(PIN_DIR):
        write(GPIO + "/export", str(PIN))
    # The system needs a moment to grant access to a new pin
    for _ in range(20):
        try:
            write(PIN_DIR + "/active_low", "0")
            break
        except (IOError, OSError):
            time.sleep(0.1)
    write(PIN_DIR + "/direction", "low")    # output, starting off


def set_pin(on):
    write(PIN_DIR + "/value", "1" if on else "0")


def load_config():
    with open("config.json") as f:
        return json.load(f)


def flash(t, count):
    return 0 < t < count * FLASH and t % FLASH < FLASH * 0.6


def yellow_is_on(now, c):
    if c.get("ruler") or not c.get("led_strip"):
        return False
    if c.get("lights_test"):
        return True
    every = c.get("signal_every", 5) * 60
    red, green = c.get("signal_red", 5), c.get("signal_green", 5)
    flashes = c.get("signal_yellow", 3)
    lights = red + green + flashes * FLASH
    total = lights + FADE * 2
    if every <= 0 or lights <= 0:
        every = 0
    if every and now % every <= total:
        return flash(now % every - FADE - red, flashes)
    # between runs of the lights it also flashes on its own
    blink = c.get("yellow_every", 0)
    if blink <= 0:
        return False
    t = now % blink
    if every:
        starts = (now - t) % every
        if starts <= total or starts + BLINKS * FLASH >= every:
            return False
    return flash(t, BLINKS)


def main():
    config, next_load = {}, 0
    ready = last = False
    if os.path.exists(PIN_DIR):     # left over from an earlier run
        setup_pin()
        ready = True
    while True:
        now = time.time()
        if abs(next_load - now) > 5 or now >= next_load:
            try:
                config = load_config()
            except (IOError, OSError, ValueError):
                pass                # being replaced, try again shortly
            next_load = now + 2
        if config.get("led_strip") and not ready:
            setup_pin()
            ready = True
        on = yellow_is_on(now, config)
        if on != last:
            set_pin(on)
            last = on
        time.sleep(0.02 if config.get("led_strip") else 1)


if __name__ == "__main__":
    main()
```

### 2. Edit `node.json`: add the permission

At the top, add the `permissions` line:

```json
{
  "name": "Player",
  "permissions": {"gpio": "Access GPIO"},
  "expand_schedules": true,
```

### 3. Edit `node.json`: add the on/off setting

Add this block directly after the "Yellow flashes" block (`signal_yellow`):

```json
    {
      "title": "LED strip behind the yellow lens",
      "name": "led_strip",
      "type": "boolean",
      "ui_width": 3,
      "default": false,
      "hint": "Flashes a strip switched by GPIO18 (pin 12) with the yellow light"
    },
```

### Why it doesn't use `hosted.py`

info-beamer's [SDK](https://github.com/info-beamer/package-sdk) has a GPIO helper, but the version checked fails on this player's settings: it doesn't recognize the playlist's "schedule" option. The script reads the settings and switches the pin directly instead.

## Install

1. The code is already in the repo. If you change it, commit and push the change.
2. Open the [player package](https://info-beamer.com/package/52805) and click **Check and update to latest release**.
3. Open the [setup](https://info-beamer.com/setup/284207), turn on **LED strip behind the yellow lens**, and click **Save and apply setup**.
4. Give the Pi a minute or so to sync.

## Test

1. In the setup, change **Run the lights every (minutes)** from 5 to 1, then save.
2. Watch a full cycle. With red at 5 seconds and 3 yellow flashes, the strip should flash 3 times right after red, together with the screens.
3. Leave it running for 10 minutes and check that the Pi doesn't reboot.
4. Set it back to 5 minutes.

To test before the parts arrive, put an ordinary LED in series with a 330 ohm resistor between pin 12 and pin 14 (ground). The LED's long leg goes toward pin 12.

## If something is wrong

| Problem | Try |
|---|---|
| Strip never lights | Check that the LED setting is on, the ruler is off, and yellow flashes is above 0. Then check the strip's + and -. |
| Strip is always on | Check the board's output wiring. The strip's minus must go to the board's output, not straight to USB black. |
| Strip is dim | The board may not be turning on fully at 3.3V. Try another board from the pack, then a different model. |
| Pi reboots or drops off Wi-Fi | Move the USB plug to a phone charger, and run a wire from the board's ground to Pi pin 14. |
| Permission error in the log | Confirm the `permissions` line is in `node.json`. A new permission only takes effect when `service` also changes, so edit a comment in it and push again. |
| Flashes don't match the screens | `FADE`, `FLASH` and `BLINKS` must be the same in `service` and `node.lua`. |

## Limits

- The strip switches on and off. It doesn't fade.
- With **All lights on** ticked in the setup, the strip stays on too.
- info-beamer's [GPIO demo](https://info-beamer.com/pkg/8421) needs OS version 10 or later and only shows reading a pin. Using a pin as an output is not covered there, but it works on stable-0016.
- Newer kernels number GPIO18 as 530. info-beamer OS keeps the old numbers working in `/sys/class/gpio`, so the script still uses 18. If a later OS drops that, `PIN` is the place to change it.
