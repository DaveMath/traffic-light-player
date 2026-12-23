-- Based on info-beamer package-hd-player, see COPYRIGHT.
-- Changed: separate photo position per display, ruler pattern, images only.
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

local Config = (function()
    local playlist = {}
    local synced = false
    local portrait = false
    local rotation = 0
    local align = {}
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

        synced = config.synced or false
        align = config

        if config.idle.filename == "loading.png" then
            idle_img = nil
        else
            idle_img = resource.load_image(config.idle.asset_name)
        end

        rotation = config.rotation
        portrait = rotation == 90 or rotation == 270

        gl.setup(NATIVE_WIDTH, NATIVE_HEIGHT)

        playlist = {}
        for _, item in ipairs(config.playlist) do
            if item.duration > 0 then
                local format = item.file.metadata and item.file.metadata.format
                local duration = item.duration
                if (config.test_seconds or 0) > 0 then
                    duration = config.test_seconds
                end
                playlist[#playlist+1] = {
                    duration = duration,
                    format = format,
                    asset = resource.open_file(item.file.asset_name),
                    type = item.file.type,
                    schedule = expand_schedule(config, item.schedule),

                    -- include playlist properties for simplicity
                    switch_time = config.switch_time or 0,
                    transition = config.transition or "fade",
                    kenburns = config.kenburns,
                }
            end
        end

        node.gc()
    end)

    local function get_playlist_at(t)
        local scheduled_playlist = {}
        local offset = 0
        for _, item in ipairs(playlist) do
            if is_schedule_active_at(item.schedule, t) then
                item.offset = offset
                scheduled_playlist[#scheduled_playlist+1] = item
                offset = offset + item.duration
            end
        end
        if #playlist > 0 then
            printf("%d/%d scheduled playlist items of %.4fs", #scheduled_playlist, #playlist, offset)
        end
        return scheduled_playlist, offset
    end

    return {
        get_playlist_at = get_playlist_at;
        get_idle_img = function() return idle_img end;
        get_synced = function() return synced end;
        get_align = function() return align end;
        get_rotation = function() return rotation, portrait end;
    }
end)()

-- Calls fn(w, h, role) once per physical display, with 0,0 at the upright
-- top left corner. role is "top", "bottom", or "single" when the outputs
-- are mirrored or only one is connected (nothing is shifted then).
local function each_display(fn)
    local ds = sys.displays
    local a, b = ds[1], ds[2]
    local split = b and (a.x1 ~= b.x1 or a.y1 ~= b.y1)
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
-- bottom_res is optional: the photo for the bottom lens, if it differs.
local function draw_photo(top_res, alpha, bottom_res, look)
    local a = Config.get_align()
    each_display(function(w, h, role)
        local res = role == "bottom" and bottom_res or top_res
        local iw, ih = res:size()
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

-- Number of the newest job that has fully covered the older photos
local newest_settled = 0

-- A photo stays up until the next one has fully covered it. So transitions
-- never dip to black, and neither does a slow load.
local function is_done(ctx, now)
    return now > ctx.ends and (
        newest_settled > ctx.seq or now > ctx.ends + settings.MAX_HOLD
    )
end

local MODES = {fade = 0, wipe = 1, iris = 2}

local ImageJob = function(item, ctx, fn)
    fn.wait_t(ctx.starts - settings.IMAGE_PRELOAD)

    -- The bottom lens may have its own photo. Both load in parallel. If the
    -- second one cannot be loaded, both lenses show the first one.
    local res = resource.load_image(item.asset:copy())
    local res2 = ctx.partner and resource.load_image(ctx.partner.asset:copy())

    for now in fn.wait_next_frame do
        local state, err = res:state()
        local state2, err2 = "loaded"
        if res2 then
            state2, err2 = res2:state()
        end
        if state == "error" then
            res:dispose()
            if res2 then
                res2:dispose()
            end
            error("preloading failed: " .. tostring(err))
        end
        if state2 == "error" then
            print("second photo failed: " .. tostring(err2))
            res2:dispose()
            res2 = nil
        elseif state == "loaded" and state2 == "loaded" then
            break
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
    if item.kenburns then
        local paths = {
            {from = {x=0.0,  y=0.0,  s=1.0 }, to = {x=0.08, y=0.08, s=0.9 }},
            {from = {x=0.05, y=0.0,  s=0.93}, to = {x=0.03, y=0.03, s=0.97}},
            {from = {x=0.02, y=0.05, s=0.91}, to = {x=0.01, y=0.05, s=0.95}},
            {from = {x=0.07, y=0.05, s=0.91}, to = {x=0.04, y=0.03, s=0.95}},
        }
        math.randomseed(ctx.starts)
        local path = paths[math.random(1, #paths)]
        from, to = path.from, path.to
        if math.random() >= 0.5 then
            to, from = from, to
        end
    end

    local mode = MODES[item.transition] or ctx.seq % 3
    -- the photo keeps moving while the next one covers it
    local motion = duration + item.switch_time

    while true do
        local t = math.min(1, (now - starts) / motion)
        local p = 1
        if item.switch_time > 0 then
            p = ease((now - starts) / item.switch_time)
        end
        draw_photo(res, mode == 0 and p or 1, res2, {
            x = lerp(from.x, to.x, t),
            y = lerp(from.y, to.y, t),
            s = lerp(from.s, to.s, t),
            mode = p < 1 and mode or 0,
            p = p,
        })
        if p >= 1 then
            newest_settled = math.max(newest_settled, ctx.seq)
        end
        content_on_screen = true
        if is_done(ctx, now) then
            break
        end
        fn.wait_next_frame()
    end

    print("<<< IMAGE", res, ctx.starts, ctx.ends)
    res:dispose()
    if res2 then
        res2:dispose()
    end

    return true
end


local Queue = (function()
    local jobs = {}
    local seq = 0

    -- The bottom lens runs half a playlist ahead of the top lens, so every
    -- photo shows up in both, but never at the same time.
    local function get_partner(playlist, idx)
        if Config.get_align().lens_mode ~= "different" or #playlist < 2 then
            return nil
        end
        return playlist[(idx - 1 + math.floor(#playlist / 2)) % #playlist + 1]
    end

    local function enqueue(starts, ends, item, partner)
        printf('enqueueing from %.4f to %.4f (in %.4fs)', starts, ends, starts-now)
        local co = coroutine.create(ImageJob)

        seq = seq + 1
        local ctx = {
            seq = seq,
            starts = starts,
            ends = ends,
            partner = partner,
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
            type = item.type;
        }
    end

    local scheduled_until = 0
    local function schedule_synced()
        if now < 100000 then
            return
        end

        if now > scheduled_until then
            -- missed scheduling. reset attempt
            scheduled_until = now
        end

        local playlist, total_duration = Config.get_playlist_at(scheduled_until)
        if #playlist == 0 then
            return
        end

        printf("unix now: %.4f", now)

        for idx = 1, #playlist+1 do
            -- Find the first item with a start time basically (with a 0.05 margin)
            -- after the current scheduled_until time. Do this by calculating the total
            -- play cycle since 1970 and getting each item's start time based on that.
            local item = playlist[(idx-1) % #playlist + 1]
            local item_cycle = math.floor((idx-1) / #playlist)
            local cycle = math.floor(scheduled_until / total_duration) + item_cycle
            local loop_base = cycle * total_duration
            local starts = loop_base + item.offset
            printf("item probe %d, cycle %d, starts %.4f (%.4fs after scheduled)",
                idx, cycle, starts, starts - scheduled_until
            )
            if starts > scheduled_until - 0.05 then
                printf("scheduled until is %.4f", scheduled_until)
                local ends = starts + item.duration
                enqueue(starts, ends, item, get_partner(playlist, (idx-1) % #playlist + 1))
                scheduled_until = ends
                return
            end
        end
        scheduled_until = now + 1
        print 'nothing found to schedule'
    end

    local offset = 0
    local function schedule_cycle()
        local playlist = Config.get_playlist_at(now)
        if #playlist == 0 then
            return
        end
        offset = offset % #playlist + 1
        local item = playlist[offset]
        local starts = math.max(now, scheduled_until)
        local ends = starts + item.duration
        enqueue(starts, ends, item, get_partner(playlist, offset))
        scheduled_until = ends
        return playlist[offset]
    end

    local function tick()
        if Config.get_synced() then
            if now + settings.PRELOAD_TIME > scheduled_until then
                schedule_synced()
            end
        else
            if now + settings.PRELOAD_TIME > scheduled_until then
                schedule_cycle()
            end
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

        if not content_on_screen then
            Idle.fade_in()
        else
            Idle.fade_out()
        end

        Idle.draw()
    end

    return {
        tick = tick;
    }
end)()

util.set_interval(1, node.gc)

function node.render()
    now = os.time()
    content_on_screen = false
    gl.clear(0, 0, 0, 0)
    if Config.get_align().ruler then
        draw_ruler()
    else
        Queue.tick()
    end
end
