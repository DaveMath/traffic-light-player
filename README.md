# Traffic Light Photo Player

A real three-lens traffic light that shows photos where the red and green lights used to be.

![The red, yellow and green lenses lit up, photographed on the real light](images/red-yellow-green.jpg)

## The idea

A traffic light spends its life telling moving things to stop. This one is full of the things that moved: cars, trucks, boats, jet skis, motorcycles, go-karts and bikes, from old film prints to this year's phone photos, along with the people and places they led to.

The top and bottom lenses each show their own photo, and they change at different times. Two moments that were never next to each other end up sharing the same light, and the pairing is rarely the same twice.

Every few minutes it remembers what it is. The photos fade out, the top lens glows red, the yellow lens flashes, the bottom lens turns green, and the photos come back.

Green means go: each time the light turns green, a new theme begins. One stretch might be all boats, the next all Burning Man.

![Eight photos of motorcycles, cars, a go-kart and a bike, photographed through the lens](images/photos-in-the-lenses.jpg)

## How it works

- Two portrait-mounted monitors sit behind the housing, one mostly behind the top lens and one mostly behind the bottom lens. A Raspberry Pi 4 running [info-beamer](https://info-beamer.com) drives both.
- The red and green lights are drawn on screen as round domes, with rows of beads like the real yellow lens.
- The yellow lens is a real colored traffic light lens. The edges of both monitors light it with plain white, and the lens supplies the color.
- An optional LED strip fills the dark gap between the monitors.

The red and green lenses are not pictures. A small shader in [`node.lua`](node.lua) draws every bead:

![The red and green lens artwork as the shader draws it](images/lens-art.jpg)

## The code

This is a modified version of [HD Player](https://github.com/info-beamer/package-hd-player), an open source package for [info-beamer](https://info-beamer.com) by Florian Wesch.

The package, which decides what is drawn on the screens, is the only thing changed here. info-beamer itself is not: the software on the Raspberry Pi, the uploader and the web portal are all used as they come.

HD Player's code is still part of this version, under its original license (see [COPYRIGHT](COPYRIGHT)). What this version changes or adds:

- Fills only the rows visible through each lens, cropping instead of stretching
- Corrects for a panel whose shape differs from its video mode
- Shows a different photo from the same playlist in each lens (or the same one), and each lens can change at its own pace
- Crossfade, soft wipe or circle transition, without dipping to black
- Ken Burns effect that glides across photos too wide or tall for the lens, so the whole photo is seen, and gently zooms the rest
- Traffic light effect: red, a flashing yellow lens, then green
- The yellow lens can also flash on its own while the photos play
- Themes: each run of the lights starts the next one
- An optional crosswalk button runs the lights and starts the next theme
- Shows where and when a photo was taken, for a few seconds
- Night flash: at set times the photos rest and only the yellow lens flashes, dimly
- Ruler pattern for alignment
- Photos and short H.264 videos, without sound. Only one video plays at a time. Set its play time to the length of the clip

### Themes

1. Next to each photo in the playlist, type the themes it belongs to in **Themes**, separated by commas. A photo can be in several.
2. List the themes in **Theme order**, separated by commas. They play in that order and then start over.

The switch happens while the lenses are dark, so it is never visible. Each theme starts at a random place, so long themes get to show different photos each time. Themes with fewer than 4 photos are skipped, and photos without a theme from the list are not shown. Leave **Theme order** empty to show everything.

Needs a dual display layout (stacked) on a Pi 4. If the outputs are mirrored, photos are centered as in the original player.

### Place and date

With **Show place and date** on, the text comes from the file name, not from the photo's metadata. Name files like `Havana January 29 2023 - IMG_5126.jpg`. Files without a date in that form show no text.

### Night flash

Pick the hours in **Night flash**. They follow the time zone set for the device in info-beamer.

## Guides

- [SIZING.md](SIZING.md): measuring your own mask and setting it up
- [VIDEOS.md](VIDEOS.md): converting photos and videos, with a script that does a whole folder
- [RELIABILITY.md](RELIABILITY.md): power cuts, logs, the SD card and SSH
- [LED-STRIP.md](LED-STRIP.md): an optional LED strip behind the yellow lens, switched by GPIO18
- [BUTTON.md](BUTTON.md): wiring a crosswalk button to GPIO4
