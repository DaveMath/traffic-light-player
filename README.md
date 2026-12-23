# Traffic Light Photo Player

Modified copy of [info-beamer package-hd-player](https://github.com/info-beamer/package-hd-player) (see COPYRIGHT) for two displays behind a traffic light housing.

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
