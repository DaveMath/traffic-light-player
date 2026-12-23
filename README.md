# Traffic Light Photo Player

A real three-lens traffic light that shows photos where the red and green lights used to be.

## The idea

A traffic light spends its life telling moving things to stop. This one is full of the things that moved: cars, trucks, boats, jet skis, motorcycles, go-karts and bikes, from old film prints to this year's phone photos, along with the people and places they led to.

The top and bottom lenses each show their own photo, and they change at different times. Two moments that were never next to each other end up sharing the same light, and the pairing is rarely the same twice.

Every few minutes it remembers what it is. The photos fade out, the top lens glows red, the yellow lens flashes, the bottom lens turns green, and the photos come back.

## How it works

- Two portrait-mounted monitors sit behind the housing, one mostly behind the top lens and one mostly behind the bottom lens. A Raspberry Pi 4 running [info-beamer](https://info-beamer.com) drives both.
- The red and green lights are drawn on screen, with a grid pattern like a real traffic light lens.
- The yellow lens is a real colored traffic light lens. The edges of both monitors light it with plain white, and the lens supplies the color.
- An optional LED strip fills the dark gap between the monitors.

## The code

This is a modified copy of [info-beamer package-hd-player](https://github.com/info-beamer/package-hd-player) (see COPYRIGHT).

- Fills only the rows visible through each lens, cropping instead of stretching
- Corrects for a panel whose shape differs from its video mode
- Shows a different photo from the same playlist in each lens (or the same one), and each lens can change at its own pace
- Crossfade, soft wipe or circle transition, without dipping to black
- Traffic light effect: red, a flashing yellow lens, then green
- Ruler pattern for alignment
- Images only

Needs a dual display layout (stacked) on a Pi 4. If the outputs are mirrored, photos are centered as in the original player.

How to measure your own mask and set it up: [SIZING.md](SIZING.md)

Optional LED strip behind the yellow lens, switched by GPIO18: [LED-STRIP.md](LED-STRIP.md)
