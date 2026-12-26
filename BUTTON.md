# Crosswalk button

Press the button and the light runs red, yellow and green, then starts the next theme.

## Wiring

Any push button that only connects two wires while it is held (normally open) works. That includes a real pedestrian button, as long as its contacts are not connected to any power. No resistor is needed.

Shut down and unplug the Pi first.

| From | To |
|---|---|
| One button wire | Pi physical pin 7 (GPIO4) |
| Other button wire | Pi physical pin 9 (ground) |

- **Never connect pin 7 to 5V.** The Pi's pins only tolerate 3.3V. Pins 2 and 4, in the other row, carry 5V.
- If the button has its own light, that is a separate pair of wires. Leave it unconnected.
- Keep the wires under about 6 feet and away from power cables, or the button may trigger by itself.

## Turn it on

In the setup, tick **Crosswalk button** and save.

## How it behaves

- One press counts once, however long it is held.
- Presses are ignored while the lights are running, while the screens are off, and in the last 20 seconds or so before the lights run anyway.
- If a video is playing, the lights cut it off.
- With the LED strip connected, it flashes along.

## How it works

The Pi holds GPIO4 high by itself, and the button pulls it to ground. [`service`](service) checks the pin 50 times a second and sends the time of the press to [`node.lua`](node.lua) over info-beamer's [local UDP port](https://info-beamer.com/doc/info-beamer).
