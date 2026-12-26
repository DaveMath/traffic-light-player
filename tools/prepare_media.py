#!/usr/bin/env python3
"""Gets photos and videos ready for the lenses.

    python3 prepare_media.py SOURCE_FOLDER OUTPUT_FOLDER [--crops crops.json]

Photos: rotated, converted to sRGB, short side 1200 pixels, no metadata.
Videos: full length, cropped to the lens shape, H.264, 30 fps, no sound.
Originals are never changed. Finished files are skipped on the next run.

Needs ffmpeg, and Pillow for photos (pip install pillow). HDR iPhone videos
are converted to normal color with avconvert, which comes with macOS.
"""
import argparse
import io
import json
import os
import subprocess
import sys
import tempfile

LENS = 1.15               # height of the visible part of a lens / its width
VIDEO_SIZE = (800, 920)   # same shape. Enough for a 1280x1024 monitor
PHOTO_SHORT_SIDE = 1200
PHOTO_LONG_SIDE = 4096    # panoramas. The Pi can't show anything longer
PHOTOS = (".jpg", ".jpeg", ".png", ".heic")
VIDEOS = (".mov", ".mp4", ".m4v")


def run(*cmd):
    done = subprocess.run(cmd, capture_output=True, text=True)
    if done.returncode:
        raise RuntimeError(done.stderr.strip()[-300:] or "%s failed" % cmd[0])
    return done.stdout


def probe(path):
    info = json.loads(run(
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-of", "json",
        "-show_entries", "stream=width,height,color_transfer:stream_side_data=rotation:format=duration",
        path))
    s = info["streams"][0]
    w, h = s["width"], s["height"]
    turn = [d["rotation"] for d in s.get("side_data_list", []) if "rotation" in d]
    if turn and int(turn[0]) % 180:
        w, h = h, w
    hdr = s.get("color_transfer") in ("arib-std-b67", "smpte2084")
    return w, h, float(info["format"]["duration"]), hdr


def crop_filter(w, h, duration, centers):
    """Cuts the lens shape out of the frame. centers are positions from 0 to 1
    along the longer direction, spread evenly over the video. The crop glides
    from one to the next, so it can follow the subject."""
    wide = w * LENS > h
    size = round(h / LENS / 2) * 2 if wide else round(w * LENS / 2) * 2
    length = w if wide else h
    spots = [min(max(c * length - size / 2, 0), length - size) for c in centers]
    times = [(i + 0.35) / len(spots) * duration for i in range(len(spots))]
    pos = "%.1f" % spots[0]
    for i in range(len(spots) - 1):
        pos += "+%.2f*clip((t-%.3f)/%.3f\\,0\\,1)" % (
            spots[i + 1] - spots[i], times[i], times[i + 1] - times[i])
    return "crop=%d:%d:%s:0" % (size, h, pos) if wide else "crop=%d:%d:0:%s" % (w, size, pos)


def convert_video(src, dst, centers, crf, maxrate):
    w, h, duration, hdr = probe(src)
    with tempfile.TemporaryDirectory() as tmp:
        if hdr:
            plain = os.path.join(tmp, "sdr.mov")
            run("avconvert", "-s", src, "-o", plain, "-p", "Preset1920x1080")
            src = plain
            w, h, duration, _ = probe(src)
        part = os.path.join(tmp, "out.mp4")
        run("ffmpeg", "-nostdin", "-y", "-v", "error", "-i", src,
            "-vf", crop_filter(w, h, duration, centers) + ",scale=%d:%d,setsar=1" % VIDEO_SIZE,
            "-an", "-r", "30", "-c:v", "libx264", "-profile:v", "high", "-level", "4.0",
            "-pix_fmt", "yuv420p", "-preset", "slow", "-crf", str(crf),
            "-maxrate", maxrate, "-bufsize", maxrate, "-g", "60",
            "-movflags", "+faststart", "-map_metadata", "-1", part)
        result = probe(part)[2]
        if abs(result - duration) > 0.15:
            raise RuntimeError("length changed: %.2f s to %.2f s" % (duration, result))
        with open(part, "rb") as a, open(dst, "wb") as b:
            b.write(a.read())
    return "%.1f s, %.1f MB" % (result, os.path.getsize(dst) / 1e6)


def open_photo(src):
    from PIL import Image
    if not src.lower().endswith(".heic"):
        return Image.open(src)
    if sys.platform == "darwin":        # macOS can read these by itself
        with tempfile.TemporaryDirectory() as tmp:
            plain = os.path.join(tmp, "photo.jpg")
            run("sips", "-s", "format", "jpeg", "-s", "formatOptions", "best", src, "--out", plain)
            with open(plain, "rb") as f:
                return Image.open(io.BytesIO(f.read()))
    from pillow_heif import register_heif_opener  # pip install pillow-heif
    register_heif_opener()
    return Image.open(src)


def convert_photo(src, dst):
    from PIL import Image, ImageCms, ImageOps
    im = open_photo(src)
    profile = im.info.get("icc_profile")
    im = ImageOps.exif_transpose(im).convert("RGB")
    if profile:
        im = ImageCms.profileToProfile(
            im, ImageCms.ImageCmsProfile(io.BytesIO(profile)),
            ImageCms.createProfile("sRGB"), outputMode="RGB")
    k = min(PHOTO_SHORT_SIDE / min(im.size), PHOTO_LONG_SIDE / max(im.size))
    if k < 1:
        im = im.resize((round(im.width * k), round(im.height * k)), Image.LANCZOS)
    im.info.clear()
    im.save(dst, "JPEG", quality=85)
    return "%dx%d" % im.size


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("source")
    ap.add_argument("output")
    ap.add_argument("--crops", help='JSON file, for example {"IMG_1234.mov": [0.3, 0.5, 0.7]}')
    ap.add_argument("--crf", type=int, default=23, help="quality, lower is better (default 23)")
    ap.add_argument("--maxrate", default="2200k", help="highest bit rate (default 2200k)")
    a = ap.parse_args()
    crops = json.load(open(a.crops)) if a.crops else {}
    os.makedirs(a.output, exist_ok=True)
    source, output = os.path.realpath(a.source), os.path.realpath(a.output)
    if output == source or output.startswith(source + os.sep):
        sys.exit("The output folder must be outside the source folder.")
    failed = 0
    for folder, _, names in sorted(os.walk(source)):
        for name in sorted(names):
            stem, ext = os.path.splitext(name)
            ext = ext.lower()
            if name.startswith(".") or ext not in PHOTOS + VIDEOS:
                continue
            # the folder name goes in front, so equal file names don't clash
            label = "" if folder == source else os.path.relpath(folder, source).replace(os.sep, " ") + " - "
            dst = os.path.join(output, label + stem + (".jpg" if ext in PHOTOS else ".mp4"))
            if os.path.exists(dst):
                continue
            try:
                src = os.path.join(folder, name)
                if ext in PHOTOS:
                    note = convert_photo(src, dst)
                else:
                    note = convert_video(src, dst, crops.get(name, [0.5]), a.crf, a.maxrate)
                print("ok     %s (%s)" % (os.path.basename(dst), note))
            except Exception as e:
                failed += 1
                print("FAILED %s: %s" % (name, e))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
