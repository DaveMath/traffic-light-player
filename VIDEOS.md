# Preparing photos and videos

[tools/prepare_media.py](tools/prepare_media.py) converts a whole folder. Originals are never changed.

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

## Uploading

1. Drag the finished files into [Assets](https://info-beamer.com/assets). Leave the page open until every upload says completed. Reloading it cancels the rest.
2. In the setup, click **Add item**, pick the files, and type their **Themes**. The play time of a video is filled in automatically.
3. Click **Save and apply setup**.
