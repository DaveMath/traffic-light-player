-- Modified version of info-beamer HD Player (package-hd-player) by Florian
-- Wesch, see COPYRIGHT. Changes: see README.md and SIZING.md.
gl.setup(NATIVE_WIDTH, NATIVE_HEIGHT)

util.no_globals()

local json = require "json"
local now = os.time()

local function printf(fmt, ...)
    return print(string.format(fmt, ...))
end

-- x, y, s: pan and zoom (Ken Burns). Default is the whole photo.
-- crop: the part of the photo being drawn, to find the position in the lens.
-- mode/p: transition and its progress. 0 = plain, 1 = wipe down, 2 = circle.
local photo_shader = resource.create_shader[[
    uniform sampler2D Texture;
    varying vec2 TexCoord;
    uniform vec4 Color;
    uniform float x, y, s, mode, p;
    uniform vec4 crop;
    void main() {
        vec2 texcoord = TexCoord * vec2(s, s) + vec2(x, y);
        vec4 c1 = texture2D(Texture, texcoord);
        vec4 c2 = texture2D(Texture, texcoord + vec2(0.0002, 0.0002));
        vec4 c = (c1 + c2) * 0.5 * Color;
        if (mode > 0.5) {
            vec2 lens = (TexCoord - crop.xy) / (crop.zw - crop.xy);
            float pos = lens.y;
            if (mode > 1.5) {
                pos = distance(lens, vec2(0.5, 0.5)) / 0.708;
            }
            float soft = 0.18;
            float t = clamp((p * (1.0 + soft) - pos) / soft, 0.0, 1.0);
            // blending uses premultiplied alpha, so scale all channels
            c *= t * t * (3.0 - 2.0 * t);
        }
        gl_FragColor = c;
    }
]]

local settings = {
    IMAGE_PRELOAD = 8; -- two large photos need several seconds to load
    VIDEO_PRELOAD = 2;
    PRELOAD_TIME = 9;
    MAX_HOLD = 15; -- keep a photo this much longer if the next one is late
    HEVC_LOAD_TIME = 0.5;
}

local white = resource.create_colored_texture(1,1,1,1)
local black = resource.create_colored_texture(0,0,0,1)
local font = resource.load_font "roboto.ttf"

local function ease(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

local function expand_schedule(config, schedule)
    if schedule == 'always' or schedule == 'never' then
        return schedule
    end
    return config.__schedules.expanded[schedule+1]
end

local function is_schedule_active_at(schedule, probe_time)
    if schedule == "always" then
        return true
    elseif schedule == "never" then
        return false
    end
    local probe_time = os.time()
    if probe_time < 10000000 then
        return false -- no valid system time, don't schedule
    end
    for _, range in ipairs(schedule) do
        local starts, duration = unpack(range)
        if starts > probe_time then
            break
        elseif probe_time < starts + duration then
            return true
        end
    end
    return false
end

-- "Boats, Old cars" -> {"boats", "old cars"}
local function split_names(text)
    local names = {}
    for name in tostring(text or ""):gmatch("[^,]+") do
        name = name:gsub("^%s+", ""):gsub("%s+$", ""):lower()
        if name ~= "" then
            names[#names+1] = name
        end
    end
    return names
end

local MONTHS = {}
for name in ("January February March April May June July August September "..
             "October November December"):gmatch("%a+") do
    MONTHS[name] = true
end

-- "Toys Havana January 29 2023 - IMG_5126.jpg" -> "Havana", "January 29, 2023"
-- Returns nil if there is no date in the name.
local function caption_from(filename)
    local place, month, day, year = tostring(filename or ""):match("^(.-)(%a+) (%d%d?) (%d%d%d%d) %- ")
    if not place or not MONTHS[month] then
        return nil
    end
    place = place:gsub("^Full ", ""):gsub("^Toys ", ""):gsub("^Video ", ""):gsub("%s+$", "")
    place = place:gsub("(%a+)s Home", "%1's Home")
    return place, month .. " " .. day .. ", " .. year
end

local MIN_THEME_PHOTOS = 4 -- fewer can't fill two lenses without repeats

local Config = (function()
    local playlist = {}
    local portrait = false
    local rotation = 0
    local align = {}
    local themes = {} -- names of the themes in use, in playing order
    local night = "never"
    local idle_img = nil

    local config_file = "config.json"

    -- You can put a static-config.json file into the package directory.
    -- That way the config.json provided by info-beamer hosted will be
    -- ignored and static-config.json is used instead.
    --
    -- This allows you to import this package bundled with images/
    -- videos and a custom generated configuration without changing
    -- any of the source code.
    if CONTENTS["static-config.json"] then
        config_file = "static-config.json"
        print "[WARNING]: will use static-config.json, so config.json is ignored"
    end

    util.json_watch(config_file, function(config)
        print("updated " .. config_file)

        align = config

        if config.idle.filename == "loading.png" then
            idle_img = nil
        else
            idle_img = resource.load_image(config.idle.asset_name)
        end

        rotation = config.rotation
        portrait = rotation == 90 or rotation == 270

        gl.setup(NATIVE_WIDTH, NATIVE_HEIGHT)

        night = expand_schedule(config, config.night_hours or "never")

        playlist = {}
        local counts = {}
        for _, item in ipairs(config.playlist) do
            if item.duration > 0 then
                local format = item.file.metadata and item.file.metadata.format
                local duration = item.duration
                if (config.test_seconds or 0) > 0 and item.file.type ~= "video" then
                    duration = config.test_seconds
                end
                local in_theme = {}
                for _, name in ipairs(split_names(item.themes)) do
                    if not in_theme[name] then
                        in_theme[name] = true
                        counts[name] = (counts[name] or 0) + 1
                    end
                end
                local place, date = nil, nil
                if config.captions then
                    place, date = caption_from(item.file.filename)
                end
                playlist[#playlist+1] = {
                    place = place,
                    date = date,
                    in_theme = in_theme,
                    duration = duration,
                    format = format,
                    asset = resource.open_file(item.file.asset_name),
                    name = item.file.asset_name,
                    type = item.file.type,
                    schedule = expand_schedule(config, item.schedule),

                    -- include playlist properties for simplicity
                    switch_time = config.switch_time or 0,
                    transition = config.transition or "fade",
                    kenburns = config.kenburns,
                }
            end
        end

        themes = {}
        for _, name in ipairs(split_names(config.theme_order)) do
            if (counts[name] or 0) >= MIN_THEME_PHOTOS then
                themes[#themes+1] = name
            end
        end

        node.gc()
    end)

    -- Only one video plays at a time, so videos next to each other in the
    -- list would be skipped. Spread them evenly between the photos.
    local function spread_videos(items)
        local photos, videos = {}, {}
        for _, item in ipairs(items) do
            local list = item.type == "video" and videos or photos
            list[#list+1] = item
        end
        if #videos == 0 or #photos == 0 then
            return items
        end
        local out, used = {}, 0
        for i, photo in ipairs(photos) do
            out[#out+1] = photo
            while used < math.floor(i * #videos / #photos) do
                used = used + 1
                out[#out+1] = videos[used]
            end
        end
        return out
    end

    local get_playlist_at
    function get_playlist_at(t, theme)
        local scheduled_playlist = {}
        local offset = 0
        for _, item in ipairs(playlist) do
            if (not theme or item.in_theme[theme]) and is_schedule_active_at(item.schedule, t) then
                item.offset = offset
                scheduled_playlist[#scheduled_playlist+1] = item
                offset = offset + item.duration
            end
        end
        if #playlist > 0 then
            printf("%d/%d scheduled playlist items of %.4fs", #scheduled_playlist, #playlist, offset)
        end
        if theme and #scheduled_playlist == 0 then
            return get_playlist_at(t) -- nothing in this theme right now
        end
        return spread_videos(scheduled_playlist), offset
    end

    return {
        get_playlist_at = get_playlist_at;
        get_idle_img = function() return idle_img end;
        get_align = function() return align end;
        get_themes = function() return themes end;
        is_night = function() return is_schedule_active_at(night, now) end;
        get_rotation = function() return rotation, portrait end;
    }
end)()

-- Calls fn(w, h, role) once per physical display, with 0,0 at the upright
-- top left corner. role is "top", "bottom", or "single" when the outputs
-- are mirrored or only one is connected (nothing is shifted then).
local function is_split()
    local a, b = sys.displays[1], sys.displays[2]
    return b and (a.x1 ~= b.x1 or a.y1 ~= b.y1)
end

local function each_display(fn)
    local ds = sys.displays
    local split = is_split()
    local rotation, portrait = Config.get_rotation()
    local top = Config.get_align().top_display or 1
    for idx = 1, split and 2 or 1 do
        local d = ds[idx] or {x1=0, y1=0, x2=NATIVE_WIDTH, y2=NATIVE_HEIGHT}
        local dw, dh = d.x2 - d.x1, d.y2 - d.y1
        gl.pushMatrix()
        gl.translate(d.x1, d.y1)
        if rotation == 90 then
            gl.translate(dw, 0)
        elseif rotation == 180 then
            gl.translate(dw, dh)
        elseif rotation == 270 then
            gl.translate(0, dh)
        end
        gl.rotate(rotation, 0, 0, 1)
        local role = "single"
        if split then
            role = idx == top and "top" or "bottom"
        end
        fn(portrait and dh or dw, portrait and dw or dh, role)
        gl.popMatrix()
    end
end

-- Fits the photo into the rows of the display that are visible through the
-- lens. Works in physical units, so a panel running a video mode of a
-- different shape does not stretch the photo.
-- lens is "top", "bottom", or nil for every display.
local HIDDEN_FOR_PAN = 0.15

-- A circle as wide as the monitor, in the middle of the lens opening: its
-- first row, its height in rows, and how tall a pixel is compared to its width.
local function lens_circle(w, h, role)
    local a = Config.get_align()
    local y1 = math.max(0, a[role .. "_from"] or 0)
    local y2 = math.min(h, a[role .. "_to"] or h)
    local aspect = a.monitor_aspect or math.max(w, h) / math.min(w, h)
    local px = h > w and aspect * w / h or w / (aspect * h)
    local round = w / px
    if role == "top" then
        return math.min(y1 + round * 0.06, math.max(y1, y2 - round)), round, px
    elseif role == "bottom" then
        return y2 - round, round, px
    end
    return (h - round) / 2, round, px
end

local CAPTION_TIME = 6

-- Where and when a photo was taken, low in the lens
local function draw_caption(item, t, lens)
    if not item.date then
        return
    end
    local from = item.switch_time + 0.3
    local alpha = ease(math.min((t - from) / 0.8, (from + CAPTION_TIME - t) / 0.8))
    if alpha <= 0 then
        return
    end
    each_display(function(w, h, role)
        if lens and role ~= lens then
            return
        end
        local top, round, px = lens_circle(w, h, role)
        local function line(text, y, size)
            -- long names get smaller, to stay inside the round lens
            size = math.min(size, size * w * 0.74 / font:width(text, size))
            local x = -font:width(text, size) / 2
            for _, d in ipairs{{-2,0}, {2,0}, {0,-2}, {0,2}, {3,4}} do
                font:write(x + d[1], y + d[2], text, size, 0,0,0, alpha * alpha * alpha * 0.4)
            end
            font:write(x, y, text, size, 1,1,1, alpha)
        end
        gl.pushMatrix()
        gl.translate(w / 2, top + round / 2)
        gl.scale(1, 1 / px) -- or the letters would be stretched
        if item.place ~= "" then
            line(item.place, w * 0.27, 72)
        end
        line(item.date, w * 0.35, 46)
        gl.popMatrix()
    end)
end

-- Which part of a photo is cut off when it fills the lens? 0 = nothing
local function hidden_part(res, lens)
    local iw, ih = res:size()
    local a = Config.get_align()
    local hidden = 0
    if iw == 0 or ih == 0 or a.fit == "whole" then
        return hidden
    end
    each_display(function(w, h, role)
        if lens and role ~= lens then
            return
        end
        local y1, y2 = 0, h
        if role ~= "single" then
            y1 = math.max(0, a[role .. "_from"] or 0)
            y2 = math.min(h, a[role .. "_to"] or h)
        end
        if y2 > y1 then
            local aspect = a.monitor_aspect or math.max(w, h) / math.min(w, h)
            local px = h > w and aspect * w / h or w / (aspect * h)
            local shape = (w / ((y2 - y1) * px)) / (iw / ih)
            hidden = math.max(hidden, 1 - math.min(shape, 1 / shape))
        end
    end)
    return hidden
end

local function draw_photo(res, alpha, look, lens)
    local iw, ih = res:size()
    if iw == 0 or ih == 0 then
        return -- a video that has no frame yet
    end
    local a = Config.get_align()
    each_display(function(w, h, role)
        if lens and role ~= lens then
            return
        end
        local y1, y2 = 0, h
        if role ~= "single" then
            y1 = math.max(0, a[role .. "_from"] or 0)
            y2 = math.min(h, a[role .. "_to"] or h)
        end
        if y2 <= y1 then
            return
        end
        -- physical height of a pixel, relative to its width
        local aspect = a.monitor_aspect or math.max(w, h) / math.min(w, h)
        local px = h > w and aspect * w / h or w / (aspect * h)
        local aw, ah = w, (y2 - y1) * px
        local fit = a.fit == "whole" and math.min or math.max
        local scale = fit(aw / iw, ah / ih)
        local pw, ph = iw * scale, ih * scale / px
        local x0, y0 = (w - pw) / 2, (y1 + y2 - ph) / 2
        local pan = look and look.pan
        if pan then
            -- -1 shows one end of the photo, 1 the other end
            x0 = x0 - pan * math.max(0, pw - w) / 2
            y0 = y0 - pan * math.max(0, ph - (y2 - y1)) / 2
        end
        local cx1, cy1 = math.max(0, x0), math.max(y1, y0)
        local cx2, cy2 = math.min(w, x0 + pw), math.min(y2, y0 + ph)
        local tx1, ty1 = (cx1 - x0) / pw, (cy1 - y0) / ph
        local tx2, ty2 = (cx2 - x0) / pw, (cy2 - y0) / ph
        if look then
            photo_shader:use{
                x = look.x, y = look.y, s = look.s,
                mode = look.mode, p = look.p,
                crop = {tx1, ty1, tx2, ty2},
            }
        end
        res:draw(cx1, cy1, cx2, cy2, alpha, tx1, ty1, tx2, ty2)
        if look then
            photo_shader:deactivate()
        end
    end)
end

-- A lit traffic light lens, drawn like the real yellow one: a round dome with
-- rows of small beads that curve and get narrower toward a deep colored rim.
-- With flat_light it fills the whole area evenly instead.
local lamp_shader = resource.create_shader[[
    uniform sampler2D Texture;
    varying vec2 TexCoord;
    uniform vec4 Color;
    uniform vec3 lamp;
    uniform float level, flat_light;
    void main() {
        vec2 c = (TexCoord - vec2(0.5, 0.5)) * 2.0;
        float d2 = dot(c, c);
        float d = sqrt(d2);
        // position on the dome, as angles, so the pattern wraps around it
        float z = sqrt(max(1.45 - d2, 0.05));
        vec2 dome = vec2(atan(c.x, z), atan(c.y, z));
        vec2 grid = dome * vec2(13.0, 19.0);
        vec2 f = fract(grid);
        float side = (f.x - 0.5) * 2.0;
        // each bead is brighter at the top and ends in a dark round edge
        float edge = f.y + 0.32 * side * side;
        float bead = 1.0 - 0.30 * smoothstep(0.70, 0.95, edge) * (1.0 - smoothstep(1.0, 1.2, edge));
        bead *= 1.08 - 0.16 * f.y;
        // grooves between the columns, and columns that differ a little
        bead *= 1.0 - 0.22 * smoothstep(0.75, 1.0, abs(side));
        float column = floor(grid.x);
        bead *= 0.95 + 0.07 * sin(column * 2.4) + 0.05 * side;
        float glow = 1.08 - 0.30 * d2;
        float hot = 0.30 * (1.0 - smoothstep(0.0, 0.75, d));
        vec3 lens = (lamp * glow + vec3(hot, hot, hot)) * bead;
        // smooth rim outside the beads
        float rim = smoothstep(0.96, 0.97, d);
        float groove = smoothstep(0.95, 0.96, d) * (1.0 - rim);
        lens = mix(lens, lamp * lamp * 0.80, rim) * (1.0 - 0.5 * groove);
        float inside = 1.0 - smoothstep(0.988, 0.998, d);
        vec3 rgb = mix(clamp(lens, 0.0, 1.0) * inside, lamp, flat_light);
        gl_FragColor = vec4(rgb * level, 1.0) * Color.a;
    }
]]

-- How far on something is that lights up from t1 to t2
local function lit(t, t1, t2, fade)
    if t < t1 or t > t2 then
        return 0
    end
    return ease(math.min(1, (t - t1) / fade, (t2 - t) / fade))
end

local FLASH, FADE = 0.9, 0.6
local BLINKS = 3 -- flashes in a row when the yellow lens flashes on its own

-- How long one run of the lights takes, or nil if they are all skipped
local function signal_length()
    local a = Config.get_align()
    local lights = (a.signal_red or 5) + (a.signal_green or 5) + (a.signal_yellow or 3) * FLASH
    return lights > 0 and is_split() and lights + FADE * 2 or nil
end

-- Seconds between two runs of the lights and how long one takes, or nil if
-- the lights are off. A run starts whenever the clock is a multiple of every.
local function signal_times()
    local every = (Config.get_align().signal_every or 0) * 60
    local total = signal_length()
    if every > 0 and total then
        return every, total
    end
end

-- The crosswalk button starts an extra run. The service watches the button and
-- sends the time it was pressed.
local BUSY = 10 -- a run on the clock this soon after a pressed one is skipped
local pressed_at = nil
local presses = 0

-- A press at night wakes the screens. The player starts again for that, so the
-- service keeps repeating when the lights should run and how long to stay on.
local awake_until = 0

-- When the current run started, or the last one if none is running
local function last_run()
    local every = signal_times()
    local start = every and now - now % every
    local total = signal_length() or 0
    if pressed_at and pressed_at <= now and (not start or pressed_at + total + BUSY > start) then
        start = pressed_at
    end
    return start
end

local function is_resting()
    return Config.is_night() and now >= awake_until
end

util.data_mapper{
    press = function(t)
        t = tonumber(t)
        local start, total = last_run(), signal_length()
        if t and total and math.abs(now - t) < 5 and not (start and t - start <= total) then
            print "crosswalk button pressed"
            pressed_at = t
            presses = presses + 1
        end
    end;
    awake = function(msg)
        local start, ends = msg:match("^([%d.]+),([%d.]+)$")
        start, ends = tonumber(start), tonumber(ends)
        if not start then
            return
        end
        awake_until = ends
        if start > (pressed_at or 0) then
            print "crosswalk button woke the screens"
            pressed_at = start
            presses = presses + 1
        end
    end;
}

-- At night everything fades to black. The service then turns the screens off,
-- which also stops this player until the morning.
local Night = (function()
    local level = nil -- 0 = day, 1 = photos fully dark
    local changed, woke = 0, nil

    local function update()
        local last = changed
        changed = now
        local step = math.max(0, math.min(0.1, now - last)) / 3
        -- started at night: stay dark, don't show photos first
        level = level or (is_resting() and 1 or 0)
        if is_resting() then
            level = math.min(1, level + step)
            woke = nil
        elseif level > 0 then
            -- stay dark until the first photos had time to load
            woke = woke or now
            if now - woke > settings.IMAGE_PRELOAD + 4 then
                level = math.max(0, level - step)
            end
        end
    end

    return {
        update = update;
        level = function() return level or 0 end;
        asleep = function() return (level or 0) >= 1 and not woke end;
    }
end)()

-- Every few minutes: red in the top lens, the yellow lens in the middle
-- flashes, then green in the bottom lens. The yellow lens is lit with white,
-- since the lens itself is yellow. The photos keep running underneath.
local function draw_signal()
    if not is_split() then
        return
    end
    local a = Config.get_align()
    local every, start, total = signal_times(), last_run(), signal_length()
    local red, green = a.signal_red or 5, a.signal_green or 5
    local flashes = a.signal_yellow or 3
    local go = red + flashes * FLASH -- when green starts

    local function flash(t, count)
        if t > 0 and t < count * FLASH then
            return lit(t % FLASH, 0, FLASH * 0.6, 0.08)
        end
        return 0
    end

    local dark, on, yellow = 0, -1, 0
    local night = Night.level()
    if is_resting() then
        dark = night
    elseif start and total and now - start <= total then
        local t = now - start
        dark = math.max(night, lit(t, 0, total, FADE))
        on = t - FADE
        yellow = flash(on - red, flashes)
    elseif night > 0 then
        dark = night
    else
        -- between runs the yellow lens also flashes on its own, over the photos
        local blink = a.yellow_every or 0
        local t = blink > 0 and now % blink or 0
        local starts = now - t
        if blink > 0 and not (start and total and starts <= start + total) and not (
            every and starts % every + BLINKS * FLASH >= every
        ) then
            yellow = flash(t, BLINKS)
        end
    end
    local red_level = lit(on, 0, red, 0.15)
    local green_level = lit(on, go, go + green, 0.15)
    if a.lights_test then
        dark, yellow, red_level, green_level = 1, 1, 1, 1
    end
    if dark <= 0 and yellow <= 0 then
        return
    end

    local function lamp(x1, y1, x2, y2, r, g, b, level, flat)
        if level > 0 then
            lamp_shader:use{lamp = {r, g, b}, level = level, flat_light = flat}
            white:draw(x1, y1, x2, y2)
            lamp_shader:deactivate()
        end
    end

    each_display(function(w, h, role)
        if dark > 0 then
            black:draw(0, 0, w, h, dark)
        end
        local y1 = math.max(0, a[role .. "_from"] or 0)
        local y2 = math.min(h, a[role .. "_to"] or h)
        local top, round = lens_circle(w, h, role)
        if role == "top" then
            lamp(0, top, w, top + round, 1, 0.05, 0.02, red_level, 0)
            lamp(0, y2 + 15, w, h, 1, 1, 1, yellow, 1)
        else
            lamp(0, top, w, top + round, 0.0, 0.95, 0.45, green_level, 0)
            lamp(0, 0, w, y1 - 15, 1, 1, 1, yellow, 1)
        end
    end)
end

local function draw_ruler()
    each_display(function(w, h, role)
        white:draw(0, 0, w, 6)
        white:draw(0, h-6, w, h)
        white:draw(0, 0, 6, h)
        white:draw(w-6, 0, w, h)
        white:draw(w/2-1, 0, w/2+1, h, 0.6)
        for y = 100, h-1, 100 do
            white:draw(0, y-1, w, y+1, 0.6)
            for _, x in ipairs{60, w/2+20, w-190} do
                font:write(x, y+6, tostring(y), 56, 1,1,0,1)
            end
        end
        font:write(w/2-240, h/2-40, role, 80, 0,1,0,1)
    end)
end

local Idle = (function()
    local loading = "Loading"
    local size = 80
    local w = font:width(loading, size)

    -- in range -1 to 1. This gives it a 1 second threshold before
    -- it becomes active.
    local alpha = -1
    
    local function draw()
        if alpha <= 0 then
            return
        end
        local img = Config.get_idle_img()
        if img then
            draw_photo(img, alpha)
        else
            each_display(function(dw, dh)
                font:write(
                    (dw-w)/2, (dh-size)/2,
                    loading .. ("..."):sub(1, math.floor((sys.now()*2) % 3)+1), size,
                    1,1,1,alpha
                )
            end)
        end
    end

    local function fade_in()
        alpha = math.min(1, alpha + 1/60)
    end

    local function fade_out()
        alpha = math.max(-1, alpha - 1/60)
    end

    return {
        fade_in = fade_in;
        fade_out = fade_out;
        draw = draw;
    }
end)()

local content_on_screen

-- A photo stays up until the next one has fully covered it. So transitions
-- never dip to black, and neither does a slow load.
local function is_done(ctx, now)
    return now > ctx.ends and (
        ctx.lane.settled > ctx.seq or now > ctx.ends + settings.MAX_HOLD
    )
end

local MODES = {fade = 0, wipe = 1, iris = 2}

local ImageJob = function(item, ctx, fn)
    fn.wait_t(ctx.starts - settings.IMAGE_PRELOAD)

    local res = resource.load_image(item.asset:copy())
    ctx.res = res

    for now in fn.wait_next_frame do
        local state, err = res:state()
        if state == "loaded" then
            break
        elseif state == "error" then
            res:dispose()
            error("preloading failed: " .. tostring(err))
        end
    end

    print "waiting for start"
    local starts = fn.wait_t(ctx.starts)
    local duration = math.max(1, ctx.ends - starts)

    print(">>> IMAGE", res, ctx.starts, ctx.ends)

    local function lerp(s, e, t)
        return s + t * (e-s)
    end

    local from, to = {x=0, y=0, s=1}, {x=0, y=0, s=1}
    local pan = nil
    if item.kenburns and hidden_part(res, ctx.lane.lens) > HIDDEN_FOR_PAN then
        -- glide from one end to the other, so the whole photo gets seen
        pan = math.random() >= 0.5 and 1 or -1
    elseif item.kenburns then
        local paths = {
            {from = {x=0.0,  y=0.0,  s=1.0 }, to = {x=0.08, y=0.08, s=0.9 }},
            {from = {x=0.05, y=0.0,  s=0.93}, to = {x=0.03, y=0.03, s=0.97}},
            {from = {x=0.02, y=0.05, s=0.91}, to = {x=0.01, y=0.05, s=0.95}},
            {from = {x=0.07, y=0.05, s=0.91}, to = {x=0.04, y=0.03, s=0.95}},
        }
        local path = paths[math.random(1, #paths)]
        from, to = path.from, path.to
        if math.random() >= 0.5 then
            to, from = from, to
        end
    end

    local mode = MODES[item.transition] or (ctx.seq + (ctx.lane.lens == "bottom" and 1 or 0)) % 3
    -- the photo keeps moving while the next one covers it
    local motion = duration + item.switch_time

    while true do
        local t = math.min(1, (now - starts) / motion)
        local p = 1
        if item.switch_time > 0 then
            p = ease((now - starts) / item.switch_time)
        end
        draw_photo(res, mode == 0 and p or 1, {
            x = lerp(from.x, to.x, t),
            y = lerp(from.y, to.y, t),
            s = lerp(from.s, to.s, t),
            mode = p < 1 and mode or 0,
            p = p,
            pan = pan and pan * (1 - 2 * ease(t)),
        }, ctx.lane.lens)
        draw_caption(item, now - starts, ctx.lane.lens)
        if p >= 1 then
            ctx.lane.settled = math.max(ctx.lane.settled, ctx.seq)
        end
        content_on_screen = true
        if is_done(ctx, now) then
            break
        end
        fn.wait_next_frame()
    end

    print("<<< IMAGE", res, ctx.starts, ctx.ends)
    res:dispose()

    return true
end

-- Plays once and then stays on its last frame until the next item covers it.
-- Only for H264. Drawn like a photo, so it fits the lens the same way.
local VideoJob = function(item, ctx, fn)
    fn.wait_t(ctx.starts - settings.VIDEO_PRELOAD)

    local res = resource.load_video{
        file = item.asset:copy(),
        audio = false,
        looped = false,
        paused = true,
    }
    ctx.res = res

    for now in fn.wait_next_frame do
        local state, err = res:state()
        if state == "paused" then
            break
        elseif state == "error" then
            res:dispose()
            error("preloading failed: " .. tostring(err))
        end
    end

    local starts = fn.wait_t(ctx.starts)
    -- a late start should not cut the end off
    ctx.ends = math.max(ctx.ends, starts + item.duration)
    print(">>> VIDEO", res, ctx.starts, ctx.ends)
    res:start()

    while true do
        local p = 1
        if item.switch_time > 0 then
            p = ease((now - starts) / item.switch_time)
        end
        -- no photo shader here: with it, the Pi shows another photo instead
        draw_photo(res, p, nil, ctx.lane.lens)
        draw_caption(item, now - starts, ctx.lane.lens)
        if p >= 1 then
            ctx.lane.settled = math.max(ctx.lane.settled, ctx.seq)
        end
        content_on_screen = true
        if is_done(ctx, now) then
            break
        end
        fn.wait_next_frame()
    end

    print("<<< VIDEO", res, ctx.starts, ctx.ends)
    res:dispose()

    return true
end

-- A lane plays the playlist in one lens, or in all of them if lens is nil.
-- Each lane has its own position, timing and transitions.
local function Lane(lens)
    local jobs = {}
    local seq = 0
    local offset = nil
    local start_offset = nil
    local scheduled_until = 0
    local lane = {lens = lens, settled = 0}

    -- is this photo on screen, or loading, in this lane?
    function lane.uses(name)
        for _, job in ipairs(jobs) do
            if job.name == name then
                return true
            end
        end
        return false
    end

    -- is a video playing or loading in this lane?
    function lane.has_video()
        for _, job in ipairs(jobs) do
            if job.is_video then
                return true
            end
        end
        return false
    end

    -- Drops all photos. New ones start at the given time (or right away),
    -- from the given place in the playlist (or the beginning).
    function lane.reset(starts, from)
        for _, job in ipairs(jobs) do
            if job.ctx.res then
                job.ctx.res:dispose()
            end
        end
        jobs = {}
        offset = nil
        start_offset = from
        scheduled_until = starts or 0
    end

    local function enqueue(starts, ends, item)
        printf('%s: enqueueing from %.4f to %.4f', lens or "all", starts, ends)
        local co = coroutine.create(item.type == "video" and VideoJob or ImageJob)

        seq = seq + 1
        local ctx = {
            seq = seq,
            starts = starts,
            ends = ends,
            lane = lane,
        }

        local success, err = coroutine.resume(co, item, ctx, {
            wait_next_frame = function ()
                return coroutine.yield(false)
            end;
            wait_t = function(t)
                while true do
                    local now = coroutine.yield(false)
                    if now > t then
                        return now
                    end
                end
            end;
        })

        if not success then
            print("CANNOT START JOB: ", err)
            return
        end

        jobs[#jobs+1] = {
            co = co;
            ctx = ctx;
            name = item.name;
            is_video = item.type == "video";
        }
    end

    local function schedule(other, theme)
        local playlist = Config.get_playlist_at(now, theme)
        if #playlist == 0 then
            return
        end

        local align = Config.get_align()
        local first = offset == nil
        if first then
            -- the bottom lens starts half a playlist away from the top
            offset = (start_offset or 0) + (lens == "bottom" and math.floor(#playlist / 2) or 0)
        end

        -- next photo, skipping whatever the other lens has. Only one video at
        -- a time, in both lenses together, to go easy on the Pi.
        local no_video = lane.has_video() or (other and other.has_video())
        local starts = math.max(now, scheduled_until)
        -- and only if it can finish before the lights run again
        local every = signal_times()
        local time_left = every and every - starts % every or math.huge
        local item
        for _ = 1, #playlist do
            offset = offset % #playlist + 1
            item = playlist[offset]
            if not (other and other.uses(item.name)) and not (
                item.type == "video" and (no_video or item.duration + 1 > time_left)
            ) then
                break
            end
        end

        local duration = item.duration
        if lens == "bottom" and align.timing ~= "together" and item.type ~= "video" then
            if align.timing ~= "alternate" then
                duration = duration * math.max(10, align.bottom_pace or 140) / 100
            end
            if first then
                -- shift the bottom lens by half a photo
                duration = duration * 1.5
            end
        end

        local ends = starts + duration
        enqueue(starts, ends, item)
        scheduled_until = ends
    end

    function lane.tick(other, theme)
        if now + settings.PRELOAD_TIME > scheduled_until then
            schedule(other, theme)
        end

        -- oldest first, so a new photo is drawn on top of the one it replaces
        local idx = 1
        while idx <= #jobs do
            local job = jobs[idx]
            local success, is_finished = coroutine.resume(job.co, now)
            if not success then
                print("CANNOT RESUME JOB: ", is_finished)
            end
            if not success or is_finished then
                table.remove(jobs, idx)
            else
                idx = idx + 1
            end
        end
    end

    return lane
end

-- Green means go: every run of the lights starts the next theme. Returns the
-- theme for this moment (nil = all photos), and when its first photo should
-- start if the lenses are dark right now.
local function current_theme()
    local themes = Config.get_themes()
    local every, total = signal_times()
    if #themes == 0 or not every then
        return nil
    end
    local start = last_run()
    local run = math.floor((now - FADE) / every) + presses
    if pressed_at and now < pressed_at + FADE then
        run = run - 1 -- not dark yet
    end
    local theme = themes[run % #themes + 1]
    if now >= start + FADE and now < start + total - FADE then
        -- in place and done with its own transition just before the reveal
        return theme, math.max(start + FADE, start + total - FADE - (Config.get_align().switch_time or 0) - 0.3)
    end
    return theme, nil
end

local Player = (function()
    local all, top, bottom = Lane(nil), Lane "top", Lane "bottom"
    local separate = nil
    local theme = nil

    local function tick()
        local want = is_split() and Config.get_align().lens_mode == "different"
        if want ~= separate then
            all.reset()
            top.reset()
            bottom.reset()
            separate = want
        end

        local next_theme, starts = current_theme()
        if next_theme ~= theme then
            print("theme: " .. (next_theme or "all photos"))
            theme = next_theme
            if starts then
                -- the lights hide this. Begin somewhere else in the theme
                -- each time, so long themes get to show all their photos.
                local from = math.random(0, 9999)
                all.reset(starts, from)
                top.reset(starts, from)
                bottom.reset(starts, from)
            end
        end

        if separate then
            top.tick(bottom, theme)
            bottom.tick(top, theme)
        else
            all.tick(nil, theme)
        end

        if not content_on_screen then
            Idle.fade_in()
        else
            Idle.fade_out()
        end

        Idle.draw()
    end

    -- Drops all photos. The next tick starts with new ones.
    local function rest()
        if separate ~= nil then
            all.reset()
            top.reset()
            bottom.reset()
            separate = nil
        end
    end

    return {
        tick = tick;
        rest = rest;
    }
end)()

math.randomseed(os.time())
util.set_interval(1, node.gc)

function node.render()
    now = os.time()
    content_on_screen = false
    gl.clear(0, 0, 0, 0)
    if Config.get_align().ruler then
        draw_ruler()
    else
        Night.update()
        if Night.asleep() then
            Player.rest()
        else
            Player.tick()
        end
        draw_signal()
    end
end
