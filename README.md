# Traffic Light Photo Player

[![Import](https://cdn.infobeamer.com/s/img/import.png)](https://info-beamer.com/use?url=https://github.com/DaveMath/traffic-light-player)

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

## One small computer, two screens

Both monitors run from a single Raspberry Pi 4 with 1 GB of memory, the smallest version made. It has two HDMI outputs, so there is no splitter, second computer or graphics card in the chassis.

**Why 1 GB is enough**

- **Photos are resized first.** A 3400x2300 scan takes about 31 MB once opened. At about 1700x1200 it takes 8 MB, and looks the same through the lens. [`tools/prepare_media.py`](tools/prepare_media.py) does this.
- **Only the next photo is loaded**, about 8 seconds before it is needed, and each one is dropped as soon as the next has covered it.
- **One video at a time**, across both lenses.
- **The red and green lights use no image files.** They are drawn on the fly.

With photos playing, the system and the player together used about 180 MB.

**Built to be unplugged**

There is no shutdown button, and it doesn't need one. Switch it off at the wall.

- **The system can't be damaged by a power cut**, because its part of the SD card is read-only while it runs.
- **Logs stay in memory**, so they never wear out the card. In one 11.6 hour stretch, updates included, the card took about 23 MB of writes. While it only plays, it writes next to nothing.
- **Everything it plays is stored on the card.** The photos and videos come from there, not from the internet.
- **It starts fast.** The system's services are running about 15 seconds after the kernel starts. The photos follow once the files have been checked.

**The one bad moment to cut the power** is while info-beamer is sending new photos or settings, or in the 10 minutes after, because changes reach the card in batches. Even then nothing should break: damaged or missing files are found at the next start and downloaded again, which needs an internet connection.

Very few writes should mean a long life for the card. That leaves the power supply and the card's own quality as the likeliest things to fail. See [RELIABILITY.md](RELIABILITY.md) for details and sources.

## The code

This is a modified version of [HD Player](https://github.com/info-beamer/package-hd-player), an open source package for [info-beamer](https://info-beamer.com) by Florian Wesch.

The package, which decides what is drawn on the screens, is the only thing changed here. info-beamer itself is not: the software on the Raspberry Pi, the uploader and the web portal are all used as they come.

**Questions or problems with this version?** Contact [@GGDM on X](https://x.com/GGDM) or [@DaveMath on GitHub](https://github.com/DaveMath), not the author of HD Player.

HD Player's code is still part of this version, under its original license (see [COPYRIGHT](COPYRIGHT)). What this version changes or adds:

- Fills only the rows visible through each lens, cropping instead of stretching
- Corrects for a panel whose shape differs from its video mode
- Shows a different photo from the same playlist in each lens (or the same one), and each lens can change at its own pace
- Crossfade, soft wipe or circle transition, without dipping to black
- Ken Burns effect that glides across photos too wide or tall for the lens, so the whole photo is seen, and gently zooms the rest
- Traffic light effect: red, a flashing yellow lens, then green
- The yellow lens can also flash on its own while the photos play
- Themes: each run of the lights starts the next one
- An optional crosswalk button runs the lights and starts the next theme. At night it wakes the screens for 5 minutes
- Shows where and when a photo was taken, for a few seconds
- Screens off: at set times the photos fade out and both monitors go to sleep
- A tool that finds new photos, converts them, and adds them to the playlist with their themes
- Ruler pattern for alignment
- Photos and short H.264 videos, without sound. Only one video plays at a time. Set its play time to the length of the clip

### Themes

1. Next to each photo in the playlist, type the themes it belongs to in **Themes**, separated by commas. A photo can be in several.
2. List the themes in **Theme order**, separated by commas. They play in that order and then start over.

The switch happens while the lenses are dark, so it is never visible. Each theme starts at a random place, so long themes get to show different photos each time. Themes with fewer than 4 photos are skipped, and photos without a theme from the list are not shown. Leave **Theme order** empty to show everything.

Needs a dual display layout (stacked) on a Pi 4. If the outputs are mirrored, photos are centered as in the original player.

### Place and date

With **Show place and date** on, the text comes from the file name, not from the photo's metadata. Name files like `Havana January 29 2023 - IMG_5126.jpg`. Files without a date in that form show no text.

### Screens off

Pick the hours in **Screens off**. The photos fade to black, then the Pi stops the HDMI signal, so the monitors switch their backlights off if they support power saving. The hours follow the time zone set for the device in info-beamer.

This uses the same built-in command as info-beamer's [Power Saver](https://github.com/info-beamer/package-power-saver) package. Don't use both.

- **What stops:** the player and the HDMI signal. The Pi itself stays on, so it still gets updates and watches the button.
- **Coming back:** at the end of the hours the player starts again. The photos appear after about 20 seconds.
- **The crosswalk button** wakes the screens for 5 minutes, see [BUTTON.md](BUTTON.md).
- **After a power cut** during these hours, the screens come on black for about 20 seconds before going off again.
- **The ruler** and **All lights on** keep the screens on, so you can adjust the light at any time.

## Install it

You need a Raspberry Pi 4, two monitors and an [info-beamer](https://info-beamer.com) account. The first device and 1 GB of storage [are free](https://info-beamer.com/pricing). There is nothing to compile.

1. **Set up the Pi.** Install info-beamer OS on an SD card and connect the Pi to your account.
2. **Import this package.** Click the **Import** button at the top of this page. Or, in [Packages](https://info-beamer.com/packages), choose **Add package**, then **Create from url..**, and paste `https://github.com/DaveMath/traffic-light-player`. info-beamer will say the package asks for **GPIO** access. That is only for the optional LED strip and crosswalk button.
3. **Separate the two screens.** On the device page, open **Edit configuration** and pick the stacked layout under **Fixed video mode / dual screen configuration**. Without this, both monitors show the same picture.
4. **Prepare your photos.** Resize them first, see [VIDEOS.md](VIDEOS.md). Then upload them in [Assets](https://info-beamer.com/assets). Once your setup exists, [`tools/add_photos.py`](tools/add_photos.py) can do all of this for new photos.
5. **Create a setup.** Click **Create Setup** next to the package, add your photos to the playlist, and type the themes next to each one. Leave **Theme order** empty to use no themes.
6. **Fit it to your light.** Turn on **Ruler pattern**, read which rows you can see through each lens, and enter them. The default numbers only fit our housing and monitors, see [SIZING.md](SIZING.md).
7. **Start it.** Assign the setup to your Pi and save.

The LED strip, the crosswalk button, the captions and the screen hours are off until you turn them on in the setup.

**Updates:** to get a newer version, open the package in info-beamer and click **Check and update to latest release**.

## Guides

- [SIZING.md](SIZING.md): measuring your own mask and setting it up
- [VIDEOS.md](VIDEOS.md): adding new photos and videos with one command, and how they are converted
- [RELIABILITY.md](RELIABILITY.md): power cuts, logs, the SD card and SSH
- [LED-STRIP.md](LED-STRIP.md): an optional LED strip behind the yellow lens, switched by GPIO18
- [BUTTON.md](BUTTON.md): wiring a crosswalk button to GPIO4, and what it does at night
