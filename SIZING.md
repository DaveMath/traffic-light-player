# Fitting info-beamer photos to screens behind a mask

How we got two monitors behind a traffic light housing to show photos that fill each round lens, without stretching, using one Raspberry Pi 4 and info-beamer hosted.

## The hardware

- Raspberry Pi 4 with both HDMI outputs in use
- Two Dell 1908WFP monitors, mounted in portrait, one behind the top lens and one behind the bottom lens
- The housing is the mask: each lens shows only part of its monitor
- Video mode 1280x1024, content rotated 90°, so each screen is 1024 wide and 1280 tall

## What was wrong

| Problem | Cause |
| --- | --- |
| Photos sat too low in the top lens and too high in the bottom lens | The stock player centers photos on the monitor, but the lenses are not centered on the monitors |
| Top and bottom could not be moved separately | The Pi was mirroring one picture to both outputs |
| Photos looked stretched | The monitors are 16:10 panels showing a 5:4 video mode |
| Black bands in the lenses | Photos were fitted to the whole monitor, not to the part you can see |

## The process

### 1. Give each monitor its own picture

In the info-beamer dashboard, open the device, choose **Edit configuration**, and under **Fixed video mode / dual screen configuration** pick the stacked layout (display 1 above display 2). Applying it reboots the Pi.

The player then sees one tall surface and can read where each monitor sits from `sys.displays`. Photos are cropped at the edge of each display so nothing spills onto the other one.

If the two photos come up in the wrong lenses, swap them with **Top lens is**.

### 2. Measure what each lens shows

Turn on **Ruler pattern**. Each monitor shows numbered rows from 0 at the top to 1280 at the bottom, plus the word "top" or "bottom".

Read the first and last row you can see through each lens and enter them:

| Setting | Our value |
| --- | --- |
| Top lens: first visible row | 0 |
| Top lens: last visible row | 980 |
| Bottom lens: first visible row | 355 |
| Bottom lens: last visible row | 1280 |

**Measure from where people will stand.** The monitors sit behind the housing, so the visible rows change with your viewing height. We first measured with a camera placed low, which gave 0 to 860 for the top lens. At normal viewing height that left a black band at the bottom, and we had to extend it down by about 1.5 inches. Moving the whole window down instead left a black band at the top, so the top lens now uses rows 0 to 980. If in doubt, make the window too big: the housing hides the rest.

To convert inches to rows: a 19 inch 16:10 panel is about 16 inches along its long side, so 1280 rows is about 80 rows per inch.

### 3. Correct the stretch

Set **Monitor shape** to the real shape of the panel, not the video mode. For these monitors that is 16:10.

A 16:10 panel in a 1280x1024 mode has pixels that are not square. In portrait each pixel is 1.28 times as tall as it is wide:

```
pixel height / pixel width = 1.6 x 1024 / 1280 = 1.28
```

The player works out the photo size in physical units and then converts back to pixels. A quick check is a photo with a wheel in it: the wheel should be round.

### 4. Fill the visible area

With **Photo fit** on **Fill the lens**, the photo is scaled until it covers the visible rows and the full width, then centered on that area. Anything extra is cropped. Wide photos lose some of their sides. **Show the whole photo** keeps everything but leaves black bands.

### 5. Shrink the photos

Our first photos were scans of about 3400x2300. Showing a different one in each lens made the Pi go black and reboot. Up to four photos are in memory at once: two on screen and two loading.

| Photo size | Memory per photo | Four photos |
| --- | --- | --- |
| 3400x2300 | about 31 MB | about 125 MB |
| 1800x1200 | about 9 MB | about 35 MB |

After resizing the short side to about 1200 pixels, the same slideshow ran without black frames or restarts in our test. That size still covers everything the lenses can show. Save as RGB JPEG with the rotation already applied.

## What changed from the stock player

Based on [HD Player](https://github.com/info-beamer/package-hd-player), an open source info-beamer package by Florian Wesch. info-beamer itself is not changed.

- Separate visible area for each lens, with cropping per display
- Fill or fit, corrected for the real shape of the panel
- Ruler pattern for measuring
- A different photo in each lens, never the same one at the same time
- Each lens can change at its own pace, take turns, or change together
- Crossfade, soft wipe and circle transitions
- Photos start loading up to 8 seconds early, and the current photo stays up until the next one has fully covered it, so a slow load never shows black
- Test speed setting, to run through a playlist quickly
- Videos play one at a time, without sound, cropped to the lens like the photos
- Removed: audio, progress bar, and sync across devices

## The traffic light

Every few minutes the housing acts like a traffic light: red in the top lens, the yellow lens flashes, then green in the bottom lens. There is no monitor behind the center of the yellow lens, but the bottom of the top monitor and the top of the bottom monitor both reach behind it. Lighting only those hidden rows makes the yellow lens glow. They are lit white, because the lens itself is already yellow.

## Notes from debugging

- **Mirrored outputs still work.** If the displays are mirrored, the player shows one centered photo instead of shifting it.
- **Wipes washed out to white at first.** info-beamer blends with premultiplied alpha, so a shader has to scale all four channels, not only alpha.
- **Changes are not instant.** The Pi downloads the new photos first and keeps playing the old slideshow until they are ready.
- **Reboots can also be power.** info-beamer lists an unreliable power source as a likely cause of unexpected reboots. Use a good 5V 3A supply.

## Limits

- The monitor panel is slightly smaller than the lens, so thin black slivers remain at the sides and at the far edge. Software cannot fill those.
- The visible rows are right for one viewing height. From much higher or lower, an edge can show.
