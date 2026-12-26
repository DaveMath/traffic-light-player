# Preparing photos and videos

Two tools, both for the command line. Neither changes your originals.

- **[tools/add_photos.py](tools/add_photos.py)** adds new photos and videos to a light that is already running: it finds them, converts them, uploads them, and puts them in the playlist with their themes.
- **[tools/prepare_media.py](tools/prepare_media.py)** only converts a whole folder.

## Adding new photos

```bash
pip install pillow
python3 tools/add_photos.py ~/Pictures/originals
```

A page opens in your browser with everything that was not added before. On it you:

- pick the **themes** for each file. The ones used for most earlier photos of the same place are already picked.
- drag the frame on a **video** to choose what to keep at its start, middle and end.
- untick what you don't want.

Then press the button at the top. The converted files go to a folder next to the originals, called `originals - info-beamer`.

**Names:** give each folder a place and a date, such as `Havana, January 29, 2023`. The light shows that as the caption. If the folder name has no date, the date inside the file is used.

**Repeats:** exact copies are left out. Likely repeats are shown but not ticked: a file with the same name as an earlier one from another folder, a second export such as `IMG_1 (1)`, or the moving part of a Live Photo.

To see what is new without adding anything, put `--list` at the end.

### Letting it upload

Without an API key, the tool stops after converting and lists the themes to type in by hand. With a key, it does everything.

1. On info-beamer's [permissions page](https://info-beamer.com/permissions), create a policy that only allows what the tool needs:

   ```json
   {
     "Version": 1,
     "Statements": [{
       "Effect": "allow",
       "Action": ["account:detail", "asset:list", "asset:upload", "setup:detail", "setup:update:config"]
     }]
   }
   ```

2. Create an ACL with that policy, then a self-access with that ACL. Its menu has **View API Key**. info-beamer explains this in its [permission guide](https://info-beamer.com/doc/permissions).
3. Store the key in the macOS Keychain. The text stays hidden while you paste it:

   ```bash
   python3 tools/add_photos.py --save-key
   ```

   On other systems, set `INFO_BEAMER_KEY` instead.
4. The first time, add the number at the end of your setup's address. It is remembered.

   ```bash
   python3 tools/add_photos.py ~/Pictures/originals --setup 123456
   ```

Good to know:

- **It never deletes or overwrites** anything on info-beamer. The new items go at the end of the playlist, and a copy of the old playlist is saved next to the converted files first.
- **It stops before the account holds more than 1000 MB**, about what info-beamer's free plan includes. Use `--limit` to change that.
- **Close the setup page** in your browser first. Saving an old copy of that page afterwards would remove the new items from the playlist.
- **If it stops halfway**, run it again. It continues with the choices you made.

**Status, December 26, 2026:** tested against a stand-in for info-beamer's [API](https://info-beamer.com/doc/api), written from its documentation. It has not uploaded to a real account yet.

## Converting a whole folder

```bash
pip install pillow
python3 tools/prepare_media.py ~/Pictures/originals ~/Pictures/ready
```

It needs ffmpeg. For HDR videos from an iPhone it also uses `avconvert`, which comes with macOS.

## What it does to videos

| Step | Why |
|---|---|
| Keeps the full length | It stops with an error if the result is not as long as the original |
| Converts HDR to normal color | iPhone HDR looks gray and washed out on an ordinary monitor |
| Crops to the lens shape, 800x920 | The lens shows about 1024x920 pixels of the monitor, so more adds little |
| H.264, 8 bit, 30 fps, at most 2.2 Mbit/s | Light work for a Raspberry Pi 4 with 1 GB of memory |
| Removes sound and metadata | The player is silent, and phone videos can contain the place they were filmed |

Photos get their rotation applied, are converted to sRGB, and are resized to 1200 pixels on the short side.

### Following the subject

Wide videos lose their sides. By default the middle is kept. To follow something, list positions from 0 (left) to 1 (right). They are spread evenly over the video, and the crop glides between them. For tall videos, 0 is the top and 1 is the bottom.

```json
{"IMG_1234.mov": [0.3, 0.3, 0.5, 0.7]}
```

```bash
python3 tools/prepare_media.py originals ready --crops crops.json
```

### Size

At these settings a minute of video is about 15 MB. The first 45 clips came to 286 MB. Running them again with `--crf 24 --maxrate 1800k` brought that to 237 MB, which kept the account inside info-beamer's free 1 GB.

## How the player handles videos

- **One at a time.** Only one video plays or loads across both lenses. The other lens keeps showing photos.
- **Never cut off.** A video only starts if it can finish before the lights run again. With the lights every 5 minutes, clips up to about 4 minutes fit.
- **Spread out.** Videos are placed evenly between the photos of a theme.
- **Last frame holds** until the next photo has fully covered it, so there is no black gap.
- **No photo effects.** Videos are drawn without the photo shader. With it, the Pi showed the other lens's photo instead of the video.

## Uploading by hand

1. Drag the finished files into [Assets](https://info-beamer.com/assets). Leave the page open until every upload says completed. Reloading it cancels the rest.
2. In the setup, click **Add item**, pick the files, and type their **Themes**. The play time of a video is filled in automatically.
3. Click **Save and apply setup**.
