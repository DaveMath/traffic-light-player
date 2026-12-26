#!/usr/bin/env python3
"""Adds new photos and videos to the traffic light.

    python3 tools/add_photos.py ~/Pictures/originals

It finds the files that were not added before and opens a page in your browser
to pick themes and to choose which part of a video to keep. Then it converts
them and, if it has an info-beamer API key, uploads them and adds them to the
playlist of your setup. Without a key it only converts them.

Originals are never changed. Nothing on info-beamer is deleted or overwritten.

Needs Python 3.9, ffmpeg and Pillow (pip install pillow).
"""
import argparse
import base64
import collections
import datetime
import hashlib
import http.server
import json
import os
import re
import secrets
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser

from prepare_media import LENS, PHOTOS, VIDEOS, convert_photo, convert_video, open_photo, probe

API = os.environ.get("INFO_BEAMER_API", "https://info-beamer.com/api/v1/")
KEYCHAIN = ["-a", "info-beamer", "-s", "traffic-light-player"]
STATE = "added.json"            # in the output folder: what was already handled
MONTHS = ("January|February|March|April|May|June|July|August|September|"
          "October|November|December")
DATED = re.compile(r"\b(%s) \d{1,2},? \d{4}\b" % MONTHS)


# ---------------------------------------------------------------- names

def clean(text):
    text = re.sub(r"\s+", " ", text)            # also the no-break spaces macOS uses
    text = text.replace("\u2013", "-").replace("&", "and")
    return re.sub(r" +", " ", re.sub(r"[^A-Za-z0-9 ._-]", "", text)).strip()


def taken_on(path, is_video):
    """The day a file was taken, like "June 5 2022", or "" if it doesn't say."""
    try:
        if is_video:
            out = subprocess.run(
                ["ffprobe", "-v", "error", "-show_entries", "format_tags", "-of", "json", path],
                capture_output=True, text=True, check=True).stdout
            tags = json.loads(out).get("format", {}).get("tags", {})
            day = (tags.get("com.apple.quicktime.creationdate") or tags.get("creation_time") or "")[:10]
        else:
            exif = open_photo(path).getexif()
            day = str(exif.get_ifd(0x8769).get(0x9003) or exif.get(0x0132) or "")[:10].replace(":", "-")
        d = datetime.datetime.strptime(day, "%Y-%m-%d")
        return "%s %d %d" % (MONTHS.split("|")[d.month - 1], d.day, d.year)
    except Exception:
        return ""


def place_of(name):
    """The part of a file name before the date, to compare places."""
    name = re.sub(r"^(Toys|Full Video) ", "", os.path.basename(name))
    m = DATED.search(name)
    return name[:m.start()].strip().lower() if m else ""


# ---------------------------------------------------------------- finding new files

def sha1(path):
    h = hashlib.sha1()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def find_new(source, output, state):
    """Returns the files that still need to be added, and how many were not."""
    done = set()                # names of everything handled earlier
    for _, _, names in os.walk(output):
        done.update(n for n in names if n.lower().endswith((".jpg", ".mp4")))
    for name, item in state["files"].items():
        if item["status"] == "chosen":
            done.discard(name)  # an earlier run stopped halfway
        else:
            done.add(name)
    by_stem = collections.defaultdict(list)     # "IMG_1.jpg": names ending in that
    for d in done:
        by_stem[d.rsplit(" - ", 1)[-1]].append(d)

    def is_done(label, last):
        # earlier versions put a word such as "Toys" in front
        end = (label + " - " + last) if label else last
        return any(d == end or d.endswith(" " + end) for d in by_stem.get(last, ()))

    new, old, same = [], 0, collections.defaultdict(list)
    for folder, dirs, names in os.walk(source):
        dirs.sort()
        here = [n for n in sorted(names) if not n.startswith(".")
                and os.path.splitext(n)[1].lower() in PHOTOS + VIDEOS]
        stems = {os.path.splitext(n)[0] for n in here}
        photo_stems = {os.path.splitext(n)[0] for n in here if os.path.splitext(n)[1].lower() in PHOTOS}
        label = "" if folder == source else clean(os.path.relpath(folder, source).replace(os.sep, " "))
        for name in here:
            raw, ext = os.path.splitext(name)
            path, video = os.path.join(folder, name), ext.lower() in VIDEOS
            stem = clean(raw)
            plain = re.sub(r" ?\(\d+\)$", "", raw)      # "IMG_1 (1)" is a second export
            if plain != raw and plain not in stems:
                stem = clean(plain)
            same[os.path.getsize(path)].append(path)
            full = label if DATED.search(label) else (label + " " + taken_on(path, video)).strip()
            last = stem + (".mp4" if video else ".jpg")
            if is_done(label, last) or is_done(full, last):
                old += 1
                continue
            note = ""
            if video and raw in photo_stems:
                note = "The moving part of a Live Photo"
            elif plain != raw and plain in stems:
                note = "Maybe a repeat of %s in the same folder" % plain
            elif by_stem.get(last):
                note = "Maybe a repeat of " + by_stem[last][0]
            new.append({"path": path, "video": video, "note": note, "label": full,
                        "name": (full + " - " if full else "") + last})

    # exact copies: keep one, or none if the other one was added before
    new_paths, seen, unique, copies = {n["path"] for n in new}, set(), [], 0
    for paths in same.values():
        if len(paths) > 1 and any(p in new_paths for p in paths):
            seen.update((sha1(p)) for p in paths if p not in new_paths)
    for n in new:
        if len(same[os.path.getsize(n["path"])]) > 1:
            mark = sha1(n["path"])
            if mark in seen:
                copies += 1
                continue
            seen.add(mark)
        unique.append(n)
    # two different files must never get the same name
    used = set()
    for n in unique:
        base, ext = os.path.splitext(n["name"])
        k = 2
        while n["name"].lower() in used:
            n["name"] = "%s-%d%s" % (base, k, ext)
            k += 1
        used.add(n["name"].lower())
    return unique, old, copies


# ---------------------------------------------------------------- info-beamer

def read_key():
    key = os.environ.get("INFO_BEAMER_KEY", "")
    if not key and sys.platform == "darwin":
        key = subprocess.run(["security", "find-generic-password", "-w"] + KEYCHAIN,
                             capture_output=True, text=True).stdout
    return key.strip()


def save_key():
    if sys.platform != "darwin":
        sys.exit("This uses the macOS Keychain. Elsewhere, set INFO_BEAMER_KEY instead.")
    print("Paste the API key. It stays hidden, and is asked for twice.")
    sys.exit(subprocess.run(["security", "add-generic-password", "-U"] + KEYCHAIN + ["-w"]).returncode)


class InfoBeamer:
    def __init__(self, key, setup):
        self.auth = "Basic " + base64.b64encode((":" + key).encode()).decode()
        self.setup = setup

    def call(self, path, body=None, kind="application/x-www-form-urlencoded"):
        for _ in range(5):
            req = urllib.request.Request(API + path, data=body, headers={"Authorization": self.auth})
            if body is not None:
                req.add_header("Content-Type", kind)
            try:
                with urllib.request.urlopen(req, timeout=300) as r:
                    return json.load(r)
            except urllib.error.HTTPError as e:
                if e.code == 429:       # too many calls, wait as long as it asks
                    time.sleep(min(120, float(e.headers.get("Retry-After") or 10)))
                    continue
                if e.code in (401, 403):
                    raise RuntimeError("info-beamer refused the API key for %s (%d)" % (path, e.code))
                text = e.read(300).decode("utf-8", "replace")
                raise RuntimeError("info-beamer answered %d for %s: %s" % (e.code, path, text))
            except urllib.error.URLError as e:
                raise RuntimeError("Can't reach info-beamer: %s" % e.reason)
        raise RuntimeError("info-beamer is limiting calls, try again later")

    def used_bytes(self):
        return self.call("account")["usage"]["storage"]

    def assets(self):
        return {a["filename"].lower(): a for a in self.call("asset/list")["assets"]}

    def config(self):
        return self.call("setup/%d" % self.setup)["config"][""]

    def upload(self, path):
        mark = "----" + secrets.token_hex(16)
        name = os.path.basename(path)           # only holds safe characters, see clean()
        kind = "video/mp4" if name.endswith(".mp4") else "image/jpeg"
        with open(path, "rb") as f:
            body = (("--%s\r\nContent-Disposition: form-data; name=\"file\"; filename=\"%s\"\r\n"
                     "Content-Type: %s\r\n\r\n" % (mark, name, kind)).encode()
                    + f.read() + ("\r\n--%s--\r\n" % mark).encode())
        return self.call("asset/upload", body, "multipart/form-data; boundary=" + mark)

    def append(self, items, backup):
        """Adds items to the end of the playlist and checks the result."""
        before = self.config()["playlist"]
        with open(backup, "w") as f:
            json.dump(before, f)
        have = {asset_id(i) for i in before}
        items = [i for i in items if i["file"] not in have]
        if not items:
            return len(before)
        # {} leaves an existing item as it is
        change = {"": {"playlist": [{} for _ in before] + items}}
        body = urllib.parse.urlencode({"config": json.dumps(change), "mode": "update"}).encode()
        self.call("setup/%d" % self.setup, body)
        after = self.config()["playlist"]
        if ([asset_id(i) for i in after]
                != [asset_id(i) for i in before] + [i["file"] for i in items]):
            raise RuntimeError("The playlist is not what was expected. The one from before is in " + backup)
        return len(after)


def asset_id(item):
    f = item.get("file")
    return f.get("id") if isinstance(f, dict) else f


# ---------------------------------------------------------------- the work

class Job:
    def __init__(self, new, output, state, beamer, limit):
        self.new, self.output, self.state = new, output, state
        self.beamer, self.limit = beamer, limit
        self.themes, self.used, self.seconds = state.get("themes", []), None, 10
        self.lines, self.running, self.finished = [], False, False
        self.tmp = tempfile.TemporaryDirectory()
        self.busy = threading.Semaphore(3)
        self.places = collections.defaultdict(list)
        for name, item in state["files"].items():
            if item["status"] == "added":
                self.places[place_of(name)].append(item.get("themes", []))
        if beamer:
            config = beamer.config()
            names = {a["id"]: a["filename"] for a in beamer.assets().values()}
            self.themes = split(config.get("theme_order", ""))
            self.used = beamer.used_bytes()
            self.places.clear()
            lengths = collections.Counter()
            for item in config["playlist"]:
                name = names.get(asset_id(item), "")
                self.places[place_of(name)].append(split(item.get("themes", "")))
                if not name.lower().endswith(".mp4"):
                    lengths[item.get("duration")] += 1
            if lengths:
                self.seconds = lengths.most_common(1)[0][0]
        for n in new:
            before = state["files"].get(n["name"], {})
            n["themes"] = before.get("themes") or self.suggest(n)
            n["centers"] = before.get("centers") or [0.5, 0.5, 0.5]
            if n["video"]:
                try:
                    n["w"], n["h"], n["seconds"], _ = probe(n["path"])
                except Exception:
                    n["seconds"], n["w"], n["h"], n["note"] = 0, 16, 9, "This file can't be read"

    def suggest(self, n):
        """Themes that at least half of the earlier photos of this place have."""
        there = self.places.get(place_of(n["name"])) if place_of(n["name"]) else None
        if not there:
            return []
        known = {t.lower(): t for t in self.themes}
        counts = collections.Counter(t.lower() for ts in there for t in set(ts))
        return [known[t] for t, c in counts.items() if c * 2 >= len(there) and t in known]

    def thumb(self, i, k):
        n = self.new[i]
        out = os.path.join(self.tmp.name, "%d-%d.jpg" % (i, k))
        with self.busy:
            if not os.path.exists(out):
                if n["video"]:
                    at = n["seconds"] * (0.1, 0.5, 0.9)[k]
                    subprocess.run(["ffmpeg", "-nostdin", "-y", "-v", "error", "-ss", "%.2f" % at, "-i", n["path"],
                                    "-frames:v", "1", "-vf", "scale=480:-2", out], check=True)
                else:
                    from PIL import ImageOps
                    im = open_photo(n["path"])
                    im.draft("RGB", (900, 900))
                    im = ImageOps.exif_transpose(im).convert("RGB")
                    im.thumbnail((480, 480))
                    im.save(out, "JPEG", quality=80)
        with open(out, "rb") as f:
            return f.read()

    def save(self):
        part = os.path.join(self.output, STATE + ".new")
        with open(part, "w") as f:
            json.dump(self.state, f, indent=1, sort_keys=True)
        os.replace(part, os.path.join(self.output, STATE))

    def say(self, text):
        print(text)
        self.lines.append(text)

    def run(self, choices, forget):
        try:
            self.work(choices, forget)
        except Exception as e:
            self.say("STOPPED: %s" % e)
            self.say("Run the script again to continue. Your choices are kept.")
        self.finished = True

    def work(self, choices, forget):
        picked, files = [], self.state["files"]
        for n, c in zip(self.new, choices):
            if c["add"]:
                n["themes"] = [t for t in c["themes"] if t in self.themes]
                centers = [min(1.0, max(0.0, float(x))) for x in c["centers"]] if n["video"] else []
                n["again"] = files.get(n["name"], {}).get("centers") != centers
                n["centers"] = centers
                files[n["name"]] = {"status": "chosen", "themes": n["themes"], "centers": centers}
                picked.append(n)
            elif forget:
                files[n["name"]] = {"status": "skipped"}
        self.state["themes"] = self.themes
        self.save()

        ready = []
        for i, n in enumerate(picked, 1):
            n["file"] = os.path.join(self.output, n["name"])
            try:
                if n["video"] and (n["again"] or not os.path.exists(n["file"])):
                    note = convert_video(n["path"], n["file"], n["centers"], 24, "1800k")
                elif n["video"]:
                    note = "converted before"
                else:
                    note = convert_photo(n["path"], n["file"])
                self.say("Converted %d of %d: %s (%s)" % (i, len(picked), n["name"], note))
                ready.append(n)
            except Exception as e:
                self.say("CAN'T CONVERT %s: %s" % (n["name"], e))
        if not ready:
            self.say("Nothing to add.")
            return

        if not self.beamer:
            for n in ready:
                files[n["name"]]["status"] = "added"
            self.save()
            self.say("The files are in " + self.output)
            self.say("Upload them on info-beamer.com, add them to the playlist and type these themes:")
            for n in ready:
                self.say("%s: %s" % (n["name"], ", ".join(n["themes"]) or "no theme"))
            return

        assets = self.beamer.assets()
        send = []
        for n in ready:
            there = assets.get(n["name"].lower())
            if not there:
                send.append(n)
            elif there.get("size") == os.path.getsize(n["file"]):
                n["id"], n["info"] = there["id"], there
            else:
                raise RuntimeError("info-beamer already has a different file called " + n["name"])
        more = sum(os.path.getsize(n["file"]) for n in send)
        used = self.beamer.used_bytes()
        if send and used + more > self.limit:
            raise RuntimeError("These files need %.0f MB, but only %.0f MB is left of %.0f MB. Nothing was uploaded."
                               % (more / 1e6, max(0, self.limit - used) / 1e6, self.limit / 1e6))
        for i, n in enumerate(send, 1):
            answer = self.beamer.upload(n["file"])
            n["id"], n["info"] = answer["asset_id"], answer.get("info") or {}
            self.say("Uploaded %d of %d: %s" % (i, len(send), n["name"]))
            time.sleep(0.5)                 # at most 120 uploads per minute are allowed

        items = []
        for n in ready:
            seconds = self.seconds
            if n["video"]:
                seconds = ((n["info"].get("metadata") or {}).get("duration")) or probe(n["file"])[2]
            items.append({"file": n["id"], "duration": seconds, "schedule": "always",
                          "themes": ", ".join(n["themes"])})
        stamp = datetime.datetime.now().strftime("%Y-%m-%d %H%M%S")
        total = self.beamer.append(items, os.path.join(self.output, "playlist before %s.json" % stamp))
        for n in ready:
            files[n["name"]]["status"] = "added"
        self.save()
        self.say("Done. The playlist now has %d items. Leave the light on for 10 minutes so it can store them." % total)


def split(text):
    return [t.strip() for t in (text or "").split(",") if t.strip()]


# ---------------------------------------------------------------- the page

PAGE = r"""<!doctype html><meta charset="utf-8"><title>Add photos</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
:root{color-scheme:dark}*{box-sizing:border-box}
body{margin:0;background:#15171a;color:#eceae4;font:15px/1.45 system-ui,sans-serif}
header{position:sticky;top:0;z-index:2;background:#15171af2;border-bottom:1px solid #34383d;padding:14px 24px;display:flex;gap:18px;align-items:center;flex-wrap:wrap}
h1{font-size:18px;margin:0}header span{color:#a9adb2;flex:1}
button{font:inherit;font-weight:600;border:0;border-radius:6px;padding:9px 18px;background:#35c46a;color:#08210f;cursor:pointer}
button:disabled{background:#3a3e44;color:#8b9096;cursor:default}
button:focus-visible,input:focus-visible{outline:2px solid #ffc83d;outline-offset:2px}
main{display:grid;grid-template-columns:repeat(auto-fill,minmax(300px,1fr));gap:18px;padding:22px 24px}
article{background:#1f2226;border-radius:8px;padding:12px}article.wide{grid-column:1/-1}
article.off .more{display:none}article.off img{opacity:.35}
.pic{height:210px;display:flex;justify-content:center;align-items:center;background:#0c0d0f;border-radius:4px;overflow:hidden}
.pic img{max-width:100%;max-height:100%}
.frames{display:flex;flex-wrap:wrap;gap:12px}.frame{width:300px}.crop{position:relative;overflow:hidden;background:#0c0d0f}
.crop img{display:block;width:100%}.crop i{position:absolute;box-shadow:0 0 0 999px #000a;border:2px solid #ffc83d}
.frame input{width:100%}
.name{display:flex;gap:8px;margin:10px 0 4px;overflow-wrap:anywhere;font-weight:600}
.note{color:#ffc83d;margin:4px 0}.themes{display:flex;flex-wrap:wrap;gap:6px;margin-top:8px}
.themes label{border:1px solid #454a51;border-radius:6px;padding:3px 9px;cursor:pointer}
.themes input{position:absolute;opacity:0}.themes label:has(:checked){background:#ffc83d;border-color:#ffc83d;color:#221a00}
.themes label:has(:focus-visible){outline:2px solid #eceae4}
pre{white-space:pre-wrap;padding:22px 24px;margin:0;font:14px/1.6 ui-monospace,monospace}
</style>
<header><h1>Add photos</h1><span id="info"></span>
<label><input type="checkbox" id="forget"> Don't ask again about files I leave out</label>
<button id="go">Add</button></header><main></main><pre hidden></pre>
<script>
const D=__DATA__,$=s=>document.querySelector(s),main=$('main'),el=(t,c,x)=>{const e=document.createElement(t);if(c)e.className=c;if(x!=null)e.textContent=x;return e}
const items=D.files.map((f,i)=>{
 const c={add:!f.note,themes:new Set(f.themes),centers:f.centers},a=el('article',f.video?'wide':'')
 if(f.video){
  const row=el('div','frames')
  for(let k=0;k<3;k++){
   const box=el('div','frame'),crop=el('div','crop'),img=el('img'),win=el('i'),s=el('input')
   img.src='thumb/'+i+'/'+k;img.alt='Frame '+(k+1);const wide=f.w*D.lens>f.h,size=wide?f.h/D.lens/f.w:f.w*D.lens/f.h
   s.type='range';s.min=0;s.max=1;s.step=.01;s.value=c.centers[k];s.setAttribute('aria-label',(wide?'Left to right':'Top to bottom')+', part '+(k+1))
   const put=()=>{const p=Math.min(Math.max(s.value-size/2,0),1-size)*100+'%';win.style.cssText=wide?`left:${p};width:${size*100}%;top:0;bottom:0`:`top:${p};height:${size*100}%;left:0;right:0`;c.centers[k]=+s.value}
   s.oninput=put;put();crop.append(img,win);box.append(crop,s,el('div','',['Start','Middle','End'][k]+(wide?'':' (top to bottom)')));row.append(box)}
  row.querySelectorAll('.frame').forEach(x=>{if(f.h>f.w)x.style.width='190px'})
  a.append(row)
 }else{const p=el('div','pic'),img=el('img');img.loading='lazy';img.src='thumb/'+i+'/0';img.alt='';p.append(img);a.append(p)}
 const l=el('label','name'),b=el('input');b.type='checkbox';b.checked=c.add;l.append(b,f.name.replace(/\.\w+$/,'')+(f.video?' ('+Math.round(f.seconds)+' s video)':''));a.append(l)
 if(f.note)a.append(el('div','note',f.note))
 if(f.video&&f.seconds>240)a.append(el('div','note','Longer than 4 minutes. It only plays if the lights run less often.'))
 const m=el('div','more'),t=el('div','themes')
 for(const n of D.themes){const q=el('label','',n),x=el('input');x.type='checkbox';x.checked=c.themes.has(n);x.onchange=()=>{x.checked?c.themes.add(n):c.themes.delete(n);count()};q.prepend(x);t.append(q)}
 m.append(t);a.append(m);const sync=()=>{c.add=b.checked;a.classList.toggle('off',!c.add);count()};b.onchange=sync;a.classList.toggle('off',!c.add);main.append(a);return c})
function count(){const n=items.filter(c=>c.add),x=D.themes.length?n.filter(c=>!c.themes.size).length:0
 $('#info').textContent=`${n.length} of ${items.length} files selected`+(x?`, ${x} without a theme (these won't be shown)`:'')+(D.used!=null?`. Storage: ${Math.round(D.used/1e6)} of ${Math.round(D.limit/1e6)} MB used`:'')
 $('#go').textContent=D.online?'Convert and add to the light':'Convert';$('#go').disabled=!n.length&&!$('#forget').checked}
$('#forget').onchange=count;count()
$('#go').onclick=async()=>{$('#go').disabled=true
 await fetch('go',{method:'POST',body:JSON.stringify({forget:$('#forget').checked,files:items.map(c=>({add:c.add,themes:[...c.themes],centers:c.centers}))})})
 main.hidden=true;main.style.display='none';$('pre').hidden=false;$('#go').hidden=true;$('#forget').parentElement.hidden=true;$('#info').textContent='Working. Keep this page and the Terminal open.'
 for(;;){try{const s=await(await fetch('status')).json();$('pre').textContent=s.lines.join('\n');if(s.finished){$('#info').textContent='Finished. You can close this page.';fetch('bye',{method:'POST'});break}}catch(e){$('#info').textContent='The script was closed.';break}
  await new Promise(r=>setTimeout(r,700))}}
</script>"""


def serve(job, open_page):
    token = secrets.token_urlsafe(16)       # so other web pages can't reach this one
    stop = threading.Event()

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def reply(self, body, kind="application/json", code=200):
            if not isinstance(body, bytes):
                body = json.dumps(body).encode()
            self.send_response(code)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def route(self):
            root = "/" + token + "/"
            return self.path[len(root):] if self.path.startswith(root) else None

        def do_GET(self):
            r = self.route()
            thumb = re.fullmatch(r"thumb/(\d+)/([012])", r or "")
            if r == "":
                files = [{k: n.get(k) for k in ("name", "video", "note", "themes", "centers", "seconds", "w", "h")}
                         for n in job.new]
                data = json.dumps({"files": files, "themes": job.themes, "lens": LENS, "used": job.used,
                                   "limit": job.limit, "online": bool(job.beamer)}).replace("<", "\\u003c")
                self.reply(PAGE.replace("__DATA__", data).encode(), "text/html; charset=utf-8")
            elif r == "status":
                self.reply({"lines": job.lines, "finished": job.finished})
            elif thumb and int(thumb.group(1)) < len(job.new):
                try:
                    self.reply(job.thumb(int(thumb.group(1)), int(thumb.group(2))), "image/jpeg")
                except Exception:
                    self.reply(b"", "text/plain", 500)
            else:
                self.reply(b"Not found", "text/plain", 404)

        def do_POST(self):
            r = self.route()
            body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            if r == "go" and not job.running:
                wish = json.loads(body)
                if len(wish["files"]) != len(job.new):
                    return self.reply(b"", "text/plain", 400)
                job.running = True
                threading.Thread(target=job.run, args=(wish["files"], wish["forget"]), daemon=True).start()
                self.reply({"ok": True})
            elif r == "bye":
                self.reply({"ok": True})
                stop.set()
            else:
                self.reply(b"Not found", "text/plain", 404)

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    url = "http://127.0.0.1:%d/%s/" % (server.server_port, token)
    print("Pick the themes here: " + url)
    print("Press Ctrl-C to stop.")
    sys.stdout.flush()
    if open_page:
        webbrowser.open(url)
    try:
        while not stop.wait(0.5):
            pass
        time.sleep(0.5)
    except KeyboardInterrupt:
        print("\nStopped.")
    server.shutdown()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("source", nargs="?", help="folder with the originals. Name its folders by place and date")
    ap.add_argument("output", nargs="?", help='folder for the converted files (default: "<source> - info-beamer")')
    ap.add_argument("--setup", type=int, help="number of your setup, from its address. Remembered after the first time")
    ap.add_argument("--themes", help="themes to choose from without an API key, separated by commas. Remembered too")
    ap.add_argument("--limit", type=float, default=1000, help="stop before using more MB than this (default 1000)")
    ap.add_argument("--list", action="store_true", help="only list the new files")
    ap.add_argument("--offline", action="store_true", help="only convert, don't use the API key")
    ap.add_argument("--no-browser", action="store_true", help="only print the address of the page")
    ap.add_argument("--save-key", action="store_true", help="store an info-beamer API key in the macOS Keychain")
    a = ap.parse_args()
    if a.save_key:
        save_key()
    if not a.source:
        ap.error("the folder with the originals is missing")
    source = os.path.realpath(os.path.expanduser(a.source))
    output = os.path.realpath(os.path.expanduser(a.output or source + " - info-beamer"))
    if not os.path.isdir(source):
        sys.exit("There is no folder " + source)
    if output == source or output.startswith(source + os.sep):
        sys.exit("The output folder must be outside the source folder.")

    state = {"files": {}}
    if os.path.exists(os.path.join(output, STATE)):
        with open(os.path.join(output, STATE)) as f:
            state = json.load(f)
    new, old, copies = find_new(source, output, state)
    print("%d new, %d added before, %d exact copies left out" % (len(new), old, copies))
    if a.list:
        for n in new:
            print("  " + n["name"] + (" (%s)" % n["note"] if n["note"] else ""))
        return
    if not new:
        return

    state["setup"] = a.setup or state.get("setup")
    if a.themes:
        state["themes"] = split(a.themes)
    key = "" if a.offline else read_key()
    beamer = None
    if key and state["setup"]:
        beamer = InfoBeamer(key, state["setup"])
    elif key:
        sys.exit("Add --setup and the number at the end of your setup's address.")
    else:
        print("No API key, so the files are only converted. See VIDEOS.md.")
    os.makedirs(output, exist_ok=True)
    try:
        job = Job(new, output, state, beamer, a.limit * 1e6)
    except RuntimeError as e:
        sys.exit(str(e))
    serve(job, not a.no_browser)


if __name__ == "__main__":
    main()
