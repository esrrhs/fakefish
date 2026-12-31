-- FakeFish v2 Frontend (fake2d WebGL2 WASM + FakeLua)
-- 100% in-engine fake2d UI, full WebSocket JSON protocol parity, mobile touch joystick & SFX.
-- All cross-frame state is stored as scalar fields on NativeObjects (new_global_obj) so
-- nothing depends on Lua tables surviving FakeLua's per-frame arena reset.

local S  = new_global_obj("ff2_state",   "state")
local P  = new_global_obj("ff2_players", "state")
local F  = new_global_obj("ff2_foods",   "state")
local PW = new_global_obj("ff2_pws",     "state")
local LB = new_global_obj("ff2_lb",      "state")
local RK = new_global_obj("ff2_rk",      "state")
local KF = new_global_obj("ff2_kf",      "state")
local TS = new_global_obj("ff2_ts",      "state")
local FT = new_global_obj("ff2_ft",      "state")
local CH = new_global_obj("ff2_ch",      "state")
local FX = new_global_obj("ff2_fx",      "state")
local PT = new_global_obj("ff2_pt",      "state")
local TR = new_global_obj("ff2_tr",      "state")

local PALETTE = {
    { 0.220, 0.741, 0.973 }, -- #38bdf8
    { 0.925, 0.282, 0.600 }, -- #ec4899
    { 0.545, 0.361, 0.965 }, -- #8b5cf6
    { 0.063, 0.725, 0.506 }, -- #10b981
    { 0.961, 0.620, 0.043 }, -- #f59e0b
    { 0.388, 0.400, 0.945 }, -- #6366f1
    { 0.078, 0.722, 0.651 }, -- #14b8a6
    { 0.937, 0.267, 0.267 }, -- #ef4444
}

local QUICK_EMOTES = {
    { id = "qe_1", label = "你好", text = "你好" },
    { id = "qe_2", label = "哈哈", text = "哈哈" },
    { id = "qe_3", label = "抱歉", text = "对不起" },
    { id = "qe_4", label = "漂亮", text = "干得漂亮" },
    { id = "qe_5", label = "救命", text = "救命" },
}

local GUEST_KEY = "fakefish.guest"
local MUTE_KEY = "fakefish.mute"

local function get_player_color(id)
    local n = math.floor(math.abs(tonumber(id) or 0))
    return PALETTE[(n % #PALETTE) + 1]
end

local function fx_meta(kind)
    if kind == "speed" then
        return "速", "加速", 0.204, 0.827, 0.600
    elseif kind == "shield" then
        return "盾", "护盾", 0.376, 0.647, 0.980
    elseif kind == "magnet" then
        return "磁", "磁铁", 0.957, 0.447, 0.714
    end
    return "★", tostring(kind or ""), 1.0, 1.0, 1.0
end

local function play_sfx(name, vol)
    if S.muted or not S.sfx_ready then return end
    audio_play(name, vol or 0.7)
end

local function show_toast(msg, kind)
    local n = (TS.n or 0) + 1
    if n > 4 then
        for i = 1, 3 do
            TS["t_" .. i] = TS["t_" .. (i + 1)]
            TS["k_" .. i] = TS["k_" .. (i + 1)]
            TS["ttl_" .. i] = TS["ttl_" .. (i + 1)]
        end
        n = 4
    end
    TS.n = n
    TS["t_" .. n] = tostring(msg or "")
    TS["k_" .. n] = kind or "normal"
    TS["ttl_" .. n] = 3.5
end

local function add_floating_text(text, x, y, r, g, b, scale)
    local n = (FT.n or 0) + 1
    if n > 24 then
        for i = 1, 23 do
            local j = i + 1
            FT["t_" .. i] = FT["t_" .. j]
            FT["x_" .. i] = FT["x_" .. j]
            FT["y_" .. i] = FT["y_" .. j]
            FT["r_" .. i] = FT["r_" .. j]
            FT["g_" .. i] = FT["g_" .. j]
            FT["b_" .. i] = FT["b_" .. j]
            FT["a_" .. i] = FT["a_" .. j]
            FT["s_" .. i] = FT["s_" .. j]
        end
        n = 24
    end
    FT.n = n
    FT["t_" .. n] = tostring(text or "")
    FT["x_" .. n] = x
    FT["y_" .. n] = y
    FT["r_" .. n] = r or 0.984
    FT["g_" .. n] = g or 0.749
    FT["b_" .. n] = b or 0.141
    FT["a_" .. n] = 1.0
    FT["s_" .. n] = scale or 0.68
end


local function spawn_ring_fx(x, y, r0, r1, r, g, b)
    local n = (FX.n or 0) + 1
    if n > 16 then
        for i = 1, 15 do
            local j = i + 1
            FX["x_" .. i] = FX["x_" .. j]; FX["y_" .. i] = FX["y_" .. j]
            FX["r0_" .. i] = FX["r0_" .. j]; FX["r1_" .. i] = FX["r1_" .. j]
            FX["r_" .. i] = FX["r_" .. j]; FX["g_" .. i] = FX["g_" .. j]; FX["b_" .. i] = FX["b_" .. j]
            FX["t_" .. i] = FX["t_" .. j]
        end
        n = 16
    end
    FX.n = n
    FX["x_" .. n] = x; FX["y_" .. n] = y
    FX["r0_" .. n] = r0 or 16.0; FX["r1_" .. n] = r1 or 56.0
    FX["r_" .. n] = r or 1.0; FX["g_" .. n] = g or 0.85; FX["b_" .. n] = b or 0.3
    FX["t_" .. n] = 0.0
end

local function next_rand()
    local seed = ((S.rng or 1337) * 1664525 + 1013904223) % 4294967296
    S.rng = seed
    return seed / 4294967296.0
end

local function trigger_shake(mag, dur)
    if mag > (S.shake_mag or 0.0) or (S.shake_t or 0.0) <= 0.0 then
        S.shake_mag = mag
    end
    if dur > (S.shake_t or 0.0) then
        S.shake_t = dur
    end
end

local function inject_player_jiggle(pid, amp)
    local pn = P.n or 0
    for i = 1, pn do
        if P["id_" .. i] == pid then
            local cur = P["jg_" .. i] or 0.0
            P["jg_" .. i] = math.min(0.32, cur * 0.4 + amp)
            P["jgt_" .. i] = 0.0
        end
    end
end

local function spawn_particle(x, y, vx, vy, sz, r, g, b, life, drag, kind)
    local n = (PT.n or 0) + 1
    if n > 120 then
        n = 120
        -- Overwrite oldest slot via simple shift only if needed? Even faster: drop oldest by replacing slot 1..120 ring or overwriting slot 1
        -- Keep bounded with zero GC: overwrite slot 1 if full
        local slot = ((S.pt_ow or 0) % 120) + 1
        S.pt_ow = slot
        n = slot
    else
        PT.n = n
    end
    PT["x_" .. n] = x; PT["y_" .. n] = y
    PT["vx_" .. n] = vx; PT["vy_" .. n] = vy
    PT["sz_" .. n] = sz
    PT["r_" .. n] = r; PT["g_" .. n] = g; PT["b_" .. n] = b
    PT["life_" .. n] = life; PT["maxl_" .. n] = life
    PT["drag_" .. n] = drag or 3.5
    PT["k_" .. n] = kind or 0
end

local function spawn_burst(x, y, count, spd_min, spd_max, sz_min, sz_max, r, g, b, life, dir_ang, spread)
    for i = 1, count do
        local a
        if dir_ang ~= nil then
            a = dir_ang + (next_rand() - 0.5) * (spread or 1.4)
        else
            a = (i / count) * 6.2831853 + (next_rand() - 0.5) * 0.45
        end
        local spd = spd_min + next_rand() * (spd_max - spd_min)
        local sz = sz_min + next_rand() * (sz_max - sz_min)
        local lt = life * (0.72 + next_rand() * 0.45)
        -- Subtle white/gold sparkle variation
        local mix = next_rand()
        local cr = r; local cg = g; local cb = b
        if mix > 0.72 then
            cr = r * 0.45 + 0.55; cg = g * 0.45 + 0.55; cb = b * 0.45 + 0.55
        end
        spawn_particle(x, y, math.cos(a) * spd, math.sin(a) * spd, sz, cr, cg, cb, lt, 3.6, (mix > 0.35) and 0 or 1)
    end
end

local function spawn_trail(x, y, sz, r, g, b, a, life)
    local n = (TR.n or 0) + 1
    if n > 80 then
        local slot = ((S.tr_ow or 0) % 80) + 1
        S.tr_ow = slot
        n = slot
    else
        TR.n = n
    end
    TR["x_" .. n] = x; TR["y_" .. n] = y
    TR["sz_" .. n] = sz
    TR["r_" .. n] = r; TR["g_" .. n] = g; TR["b_" .. n] = b
    TR["a_" .. n] = a
    TR["life_" .. n] = life; TR["maxl_" .. n] = life
end


local function set_world_event(text, duration)
    S.world_event_text = tostring(text or "")
    S.world_event_ttl = duration or 6.0
end

local function add_kill_feed(msg)
    local eater = msg["eater_name"] or ("Player_" .. tostring(msg["eater_id"] or 0))
    local victim = msg["victim_name"] or ("Player_" .. tostring(msg["victim_id"] or 0))
    local gold = math.floor(tonumber(msg["gold"]) or 0)
    local mine = (msg["eater_id"] ~= nil and msg["eater_id"] == S.local_player_id)
    local n = (KF.n or 0) + 1
    if n > 5 then
        for i = 1, 4 do
            KF["t_" .. i] = KF["t_" .. (i + 1)]
            KF["m_" .. i] = KF["m_" .. (i + 1)]
            KF["ttl_" .. i] = KF["ttl_" .. (i + 1)]
        end
        n = 5
    end
    KF.n = n
    KF["t_" .. n] = tostring(eater) .. " 吃掉了 " .. tostring(victim) .. " (+" .. tostring(gold) .. ")"
    KF["m_" .. n] = mine
    KF["ttl_" .. n] = 6.5
end

local function append_chat(name, content)
    local n = (CH.n or 0) + 1
    if n > 8 then
        for i = 1, 7 do
            CH["nm_" .. i] = CH["nm_" .. (i + 1)]
            CH["tx_" .. i] = CH["tx_" .. (i + 1)]
            CH["m_" .. i] = CH["m_" .. (i + 1)]
        end
        n = 8
    end
    CH.n = n
    local nm = tostring(name or "玩家")
    CH["nm_" .. n] = nm
    CH["tx_" .. n] = tostring(content or "")
    CH["m_" .. n] = (nm == tostring(S.my_name or ""))
    S.chat_buzz = 0.6
end

local function build_ws_url()
    if web_is_browser() then
        if web_get_protocol() == "https:" then
            local host = web_get_host()
            if host ~= nil and host ~= "" then return "wss://" .. host .. "/ws" end
        end
        local hostname = web_get_hostname()
        if hostname == nil or hostname == "" then hostname = "127.0.0.1" end
        return "ws://" .. hostname .. ":8081/"
    end
    return "ws://127.0.0.1:8081/"
end

local function load_guest_cred()
    S.guest_name = ""
    S.guest_token = ""
    if not web_is_browser() or not web_storage_has(GUEST_KEY) then return end
    local raw = web_storage_get(GUEST_KEY)
    if raw == nil or raw == "" then return end
    local ok, obj = pcall(function() return json.decode(raw) end)
    if ok and type(obj) == "table" and type(obj["name"]) == "string" and type(obj["token"]) == "string" then
        if obj["name"] ~= "" and obj["token"] ~= "" then
            S.guest_name = obj["name"]
            S.guest_token = obj["token"]
        end
    end
end

local function save_guest_cred(name, token)
    if not web_is_browser() then return end
    if type(name) ~= "string" or type(token) ~= "string" then return end
    web_storage_set(GUEST_KEY, json.encode({ name = name, token = token }))
end

local function ws_send_json(tbl)
    local h = S.ws
    if h == nil or h <= 0 or ws_state(h) ~= 1 then return false end
    return ws_send(h, json.encode(tbl))
end

local function request_rank()
    ws_send_json({ type = "get_rank", limit = 10 })
end

local function send_split()
    if not S.connected or S.local_player_id < 0 then return end
    if ws_send_json({ type = "split" }) then
        play_sfx("split", 0.65)
        inject_player_jiggle(S.local_player_id, 0.28)
        local br, bx, by = find_biggest_cell_pos(S.local_player_id)
        if br >= 0 then
            local col = get_player_color(S.local_player_id)
            spawn_ring_fx(bx, by, br * 0.78, br * 2.15, col[1] * 0.4 + 0.6, col[2] * 0.4 + 0.6, col[3] * 0.4 + 0.6)
            spawn_ring_fx(bx, by, br * 0.55, br * 1.55, 1.0, 1.0, 1.0)
            local da = nil
            if math.abs(S.last_dx or 0) > 0.05 or math.abs(S.last_dy or 0) > 0.05 then
                da = math.atan2(S.last_dy or 0, S.last_dx or 0)
            end
            spawn_burst(bx, by, 12, 95, 240, 10, 20, col[1], col[2], col[3], 0.42, da, 1.5)
            trigger_shake(2.6, 0.12)
        end
    end
end

local function send_chat_text(txt)
    if type(txt) ~= "string" then return end
    local clean = string.gsub(string.gsub(txt, "^%s+", ""), "%s+$", "")
    if clean == "" then return end
    ws_send_json({ type = "chat", content = clean })
end

local function find_biggest_cell_pos(id)
    local best_r = -1.0
    local bx = 0.0; local by = 0.0; local bnm = ""
    local pn = P.n or 0
    for i = 1, pn do
        if P["id_" .. i] == id then
            local r = P["r_" .. i] or 0
            if r > best_r then
                best_r = r
                bx = P["x_" .. i] or 0
                by = P["y_" .. i] or 0
                bnm = P["nm_" .. i] or ""
            end
        end
    end
    return best_r, bx, by, bnm
end

local function connect_ws()
    if S.ws ~= nil and S.ws > 0 then
        ws_close(S.ws)
        S.ws = 0
    end
    load_guest_cred()
    S.connecting = true
    S.connected = false
    S.logged_in = false
    S.show_auth_modal = false
    S.auth_error = ""
    S.server_kick_reason = ""
    local url = build_ws_url()
    S.ws_url = url
    local h = ws_connect(url)
    S.ws = h
    if h == nil or h <= 0 then
        S.connecting = false
        S.show_auth_modal = true
        S.auth_error = "无法创建 WebSocket 连接 (" .. url .. ")"
    end
end

local function update_leaderboard(player_list)
    local agg = {}
    local ids = {}
    for i = 1, #player_list do
        local p = player_list[i]
        local id = p["id"]
        if id ~= nil then
            local a = agg[id]
            if a == nil then
                a = { id = id, name = p["name"] or ("Player_" .. tostring(id)), gold = 0, bot = (p["bot"] == true) }
                agg[id] = a
                table.insert(ids, a)
            end
            a.gold = a.gold + (tonumber(p["gold"]) or 0)
            if p["name"] ~= nil and p["name"] ~= "" then a.name = p["name"] end
            a.bot = (p["bot"] == true)
        end
    end
    for i = 2, #ids do
        local cur = ids[i]
        local j = i - 1
        while j >= 1 and ids[j].gold < cur.gold do
            ids[j + 1] = ids[j]
            j = j - 1
        end
        ids[j + 1] = cur
    end
    local lim = math.min(5, #ids)
    LB.n = lim
    for i = 1, lim do
        LB["id_" .. i] = ids[i].id
        LB["nm_" .. i] = ids[i].name
        LB["g_" .. i] = ids[i].gold
        LB["b_" .. i] = ids[i].bot
    end
    S.online_count = #ids
end

local function update_my_hud_stats()
    local my_gold = 0
    local best_r = -1.0
    local bx = S.my_pos_x; local by = S.my_pos_y
    local any_outside = false
    local pn = P.n or 0
    for i = 1, pn do
        if P["id_" .. i] == S.local_player_id then
            local g = P["g_" .. i] or 0
            local r = P["r_" .. i] or 0
            local cx = P["x_" .. i] or 0
            local cy = P["y_" .. i] or 0
            my_gold = my_gold + g
            if r > best_r then best_r = r; bx = cx; by = cy end
            if S.zone_ok then
                local dx = cx - S.zone_x
                local dy = cy - S.zone_y
                if (dx * dx + dy * dy) > (S.zone_r * S.zone_r) then any_outside = true end
            end
        end
    end
    if S.has_prev_gold and my_gold > S.prev_my_gold and S.eat_sfx_cd <= 0 then
        play_sfx("eat", 0.35)
        S.eat_sfx_cd = 0.14
    end
    S.has_prev_gold = true
    S.prev_my_gold = my_gold
    S.my_gold = my_gold
    if best_r >= 0 then
        S.my_radius = math.floor(best_r + 0.5)
        S.my_pos_x = math.floor(bx + 0.5)
        S.my_pos_y = math.floor(by + 0.5)
    end
    S.danger_outside = any_outside
end

local function store_foods_and_pws(msg)
    local fl = msg["foods"]
    if type(fl) == "table" and #fl > 0 then
        F.n = #fl
        for i = 1, #fl do
            F["x_" .. i] = tonumber(fl[i]["x"]) or 0
            F["y_" .. i] = tonumber(fl[i]["y"]) or 0
        end
    end
    local pl = msg["powerups"]
    if type(pl) == "table" then
        PW.n = #pl
        for i = 1, #pl do
            PW["x_" .. i] = tonumber(pl[i]["x"]) or 0
            PW["y_" .. i] = tonumber(pl[i]["y"]) or 0
            PW["k_" .. i] = tostring(pl[i]["kind"] or "")
        end
    end
    local z = msg["zone"]
    if type(z) == "table" then
        S.zone_ok = true
        S.zone_x = tonumber(z["x"]) or 1000
        S.zone_y = tonumber(z["y"]) or 1000
        S.zone_r = tonumber(z["r"]) or 1000
        S.zone_phase = math.floor(tonumber(z["phase"]) or 1)
        S.zone_holding = (z["holding"] == true)
        S.zone_next_in = math.floor(tonumber(z["next_in"]) or 0)
    end
    local m = msg["match"]
    if type(m) == "table" then
        S.match_ok = true
        S.match_id = math.floor(tonumber(m["id"]) or 1)
        S.match_remain = tonumber(m["remain"]) or 0
        S.match_alive = math.floor(tonumber(m["alive"]) or 0)
        S.match_state = math.floor(tonumber(m["state"]) or 1)
    end
end

local function trigger_cell_snapshot_fx(pid, cur_x, cur_y, px, py, nr, ng, pg, is_new, jg, jgt)
    if pg ~= nil and ng > pg then
        local delta = ng - pg
        jg = math.min(0.28, jg * 0.45 + ((delta >= 25) and 0.24 or 0.16))
        jgt = 0.0
        if delta < 60 then
            local col = get_player_color(pid)
            spawn_burst(cur_x, cur_y, 5, 55, 145, 8, 15, 0.99, 0.78, 0.20, 0.34, nil, nil)
            spawn_ring_fx(cur_x, cur_y, nr * 0.88, nr * 1.48, col[1] * 0.5 + 0.5, col[2] * 0.5 + 0.5, col[3] * 0.5 + 0.5)
        end
    elseif is_new then
        jg = 0.28; jgt = 0.0
        local col = get_player_color(pid)
        spawn_burst(px, py, 8, 70, 175, 9, 16, col[1], col[2], col[3], 0.38, nil, nil)
        spawn_ring_fx(px, py, nr * 0.72, nr * 1.75, col[1], col[2], col[3])
    end
    return jg, jgt
end

local function handle_snapshot(msg)
    store_foods_and_pws(msg)

    local old_x = {}; local old_y = {}
    local old_vx = {}; local old_vy = {}; local old_spd = {}; local old_ang = {}
    local old_jg = {}; local old_jgt = {}; local old_tcd = {}; local old_g = {}
    local old_n = P.n or 0
    for i = 1, old_n do
        local k = P["k_" .. i]
        if k ~= nil then
            old_x[k] = P["x_" .. i]; old_y[k] = P["y_" .. i]
            old_vx[k] = P["vx_" .. i]; old_vy[k] = P["vy_" .. i]
            old_spd[k] = P["spd_" .. i]; old_ang[k] = P["ang_" .. i]
            old_jg[k] = P["jg_" .. i]; old_jgt[k] = P["jgt_" .. i]
            old_tcd[k] = P["tcd_" .. i]; old_g[k] = P["g_" .. i]
        end
    end

    local plist = msg["players"]
    if type(plist) ~= "table" then plist = {} end
    P.n = #plist
    for i = 1, #plist do
        local p = plist[i]
        local pid = tonumber(p["id"]) or 0
        local key = tostring(pid) .. ":" .. tostring(tonumber(p["cell"]) or 1)
        local px = tonumber(p["x"]) or 0; local py = tonumber(p["y"]) or 0
        local ng = tonumber(p["gold"]) or 0; local nr = tonumber(p["r"]) or 20
        local cur_x = old_x[key] or px; local cur_y = old_y[key] or py
        local jg, jgt = trigger_cell_snapshot_fx(pid, cur_x, cur_y, px, py, nr, ng, old_g[key], old_x[key] == nil and old_n > 0, old_jg[key] or 0.0, old_jgt[key] or 0.0)

        P["k_" .. i] = key; P["id_" .. i] = pid
        P["nm_" .. i] = tostring(p["name"] or ("Player_" .. tostring(pid)))
        P["x_" .. i] = cur_x; P["y_" .. i] = cur_y
        P["tx_" .. i] = px; P["ty_" .. i] = py
        P["vx_" .. i] = old_vx[key] or 0.0; P["vy_" .. i] = old_vy[key] or 0.0
        P["spd_" .. i] = old_spd[key] or 0.0; P["ang_" .. i] = old_ang[key] or 0.0
        P["jg_" .. i] = jg; P["jgt_" .. i] = jgt
        P["tcd_" .. i] = old_tcd[key] or 0.0
        P["g_" .. i] = ng; P["r_" .. i] = nr
        P["b_" .. i] = (p["bot"] == true)
        P["fx_" .. i] = tostring(p["fx"] or "")
    end

    update_my_hud_stats()
    update_leaderboard(plist)
end

local function handle_login_ok(msg)
    S.local_player_id = tonumber(msg["player_id"]) or 0
    S.logged_in = true
    S.connecting = false
    S.show_auth_modal = false
    S.auth_error = ""
    if type(msg["map"]) == "table" then
        S.map_w = tonumber(msg["map"]["width"]) or 2000
        S.map_h = tonumber(msg["map"]["height"]) or 2000
    end
    S.my_name = tostring(msg["name"] or S.my_name or "游客")
    if type(msg["guest_token"]) == "string" and msg["guest_token"] ~= "" then
        save_guest_cred(S.my_name, msg["guest_token"])
    end
    show_toast("欢迎进入竞技场，" .. S.my_name .. "！", "success")
    request_rank()
    ws_send_json({ type = "get_chat" })
end

local function handle_eat(msg)
    local er, ex, ey = find_biggest_cell_pos(tonumber(msg["eater_id"]) or -1)
    local _, _, _, vnm = find_biggest_cell_pos(tonumber(msg["victim_id"]) or -1)
    local g = math.floor(tonumber(msg["gold"]) or 0)
    if er >= 0 then
        local eater_id = tonumber(msg["eater_id"]) or -1
        local col = get_player_color(eater_id)
        inject_player_jiggle(eater_id, 0.30)
        add_floating_text("+" .. tostring(g) .. " 金币!", ex, ey - er - 12, 0.984, 0.749, 0.141, 0.72)
        spawn_ring_fx(ex, ey, er * 0.85, er * 2.45, 0.984, 0.749, 0.141)
        spawn_ring_fx(ex, ey, er * 0.65, er * 1.75, col[1], col[2], col[3])
        spawn_burst(ex, ey, 14, 95, 290, 12, 24, 0.99, 0.78, 0.18, 0.58, nil, nil)
        spawn_burst(ex, ey, 8, 70, 220, 10, 20, col[1], col[2], col[3], 0.52, nil, nil)
        if eater_id == S.local_player_id or (tonumber(msg["victim_id"]) or -1) == S.local_player_id then
            trigger_shake(6.0, 0.24)
        else
            local dx = ex - (S.cam_x or 0); local dy = ey - (S.cam_y or 0)
            if (dx * dx + dy * dy) < (640.0 * 640.0) then
                trigger_shake(2.4, 0.14)
            end
        end
    end
    if msg["eater_id"] == S.local_player_id then
        local what = "小球"
        if msg["partial"] == true then what = "对方一个细胞"
        elseif msg["victim_name"] ~= nil and msg["victim_name"] ~= "" then what = tostring(msg["victim_name"])
        elseif vnm ~= "" then what = vnm end
        show_toast("你吃掉了 " .. what .. "，获得 " .. tostring(g) .. " 金币！", "success")
        play_sfx("kill", 0.75)
    end
    add_kill_feed(msg)
end

local function handle_match_over(msg)
    S.match_over_visible = true
    if msg["winner_id"] ~= nil and msg["winner_id"] == S.local_player_id then
        S.match_over_title = "★ 吃鸡！"
        S.match_over_detail = "你是最后的幸存者"
        play_sfx("kill", 0.8)
    elseif msg["winner"] ~= nil and msg["winner"] ~= "" then
        S.match_over_title = "本局结束"
        S.match_over_detail = tostring(msg["winner"]) .. " 吃鸡" .. (S.is_out and "（你已出局）" or "")
        play_sfx("death", 0.7)
    else
        S.match_over_title = "本局结束"
        S.match_over_detail = "无人幸存"
        play_sfx("death", 0.7)
    end
end

local function handle_world_events(mtype, msg)
    if mtype == "zone" then
        S.zone_ok = true
        S.zone_x = tonumber(msg["x"]) or S.zone_x
        S.zone_y = tonumber(msg["y"]) or S.zone_y
        S.zone_r = tonumber(msg["r"]) or S.zone_r
        S.zone_phase = math.floor(tonumber(msg["phase"]) or 1)
        S.zone_holding = (msg["holding"] == true)
        S.zone_next_in = math.floor(tonumber(msg["next_in"]) or 0)
        if msg["reset"] == true then set_world_event("安全区已重置！新的一轮开始了", 6.0)
        elseif msg["holding"] == true then set_world_event("安全区收缩到极限！最终对决开始", 6.0)
        else set_world_event("安全区收缩！第 " .. tostring(S.zone_phase) .. " 阶段，快向中心靠拢", 6.0) end
    elseif mtype == "you_died" then
        play_sfx("death", 0.8)
        if msg["out"] == true then
            S.is_out = true
            show_toast("你已出局，观战到本局结束即可重新开始", "danger")
        else
            show_toast("你被吞噬了！已在安全区复活 (金币重置为 " .. tostring(msg["gold"] or 100) .. ")", "danger")
            if msg["x"] ~= nil and msg["y"] ~= nil then
                S.cam_x = tonumber(msg["x"]) or S.cam_x
                S.cam_y = tonumber(msg["y"]) or S.cam_y
            end
        end
    elseif mtype == "powerup" then
        local _, label, cr, cg, cb = fx_meta(msg["kind"])
        if msg["player_id"] == S.local_player_id then
            show_toast("拾取道具：" .. label .. "！", "success")
            play_sfx("powerup", 0.75)
        end
        local pr, px, py = find_biggest_cell_pos(tonumber(msg["player_id"]) or -1)
        if pr >= 0 then add_floating_text(label, px, py - pr - 28, cr, cg, cb, 0.64) end
    elseif mtype == "feast" then
        local fx = math.floor((tonumber(msg["x"]) or 0) + 0.5)
        local fy = math.floor((tonumber(msg["y"]) or 0) + 0.5)
        local cnt = math.floor(tonumber(msg["count"]) or 0)
        set_world_event("金币雨！地图 (" .. tostring(fx) .. ", " .. tostring(fy) .. ") 附近散落 " .. tostring(cnt) .. " 枚金币豆", 6.5)
        add_floating_text("金币雨！", fx, fy - 40, 0.984, 0.749, 0.141, 0.80)
    end
end

local function handle_server_message(msg)
    if type(msg) ~= "table" then return end
    local mtype = msg["type"]
    if mtype == "snapshot" then
        handle_snapshot(msg)
    elseif mtype == "login_ok" then
        handle_login_ok(msg)
    elseif mtype == "login_fail" or mtype == "register_fail" then
        S.connecting = false; S.show_auth_modal = true
        S.auth_error = tostring(msg["reason"] or "进场失败")
    elseif mtype == "rank" then
        local lst = msg["list"]
        if type(lst) == "table" then
            local lim = math.min(10, #lst)
            RK.n = lim
            for i = 1, lim do
                RK["nm_" .. i] = tostring(lst[i]["name"] or "玩家")
                RK["g_" .. i] = math.floor(tonumber(lst[i]["best_gold"]) or 0)
                RK["k_" .. i] = math.floor(tonumber(lst[i]["kills"]) or 0)
            end
        else
            RK.n = 0
        end
    elseif mtype == "eat" then
        handle_eat(msg)
    elseif mtype == "match_over" then
        handle_match_over(msg)
    elseif mtype == "match_start" then
        S.is_out = false; S.match_over_visible = false
        S.match_ok = true; S.match_id = math.floor(tonumber(msg["id"]) or 1)
    elseif mtype == "zone" or mtype == "you_died" or mtype == "powerup" or mtype == "feast" then
        handle_world_events(mtype, msg)
    elseif mtype == "error" then
        S.server_kick_reason = tostring(msg["reason"] or "服务器错误")
        show_toast(S.server_kick_reason, "danger")
    elseif mtype == "chat" then
        append_chat(msg["name"], msg["content"])
    elseif mtype == "chat_history" then
        CH.n = 0
        local lst = msg["list"]
        if type(lst) == "table" then
            for i = 1, #lst do
                local m = lst[i]
                if type(m) == "table" then append_chat(m["name"], m["content"]) end
            end
        end
    end
end

local function on_ws_closed()
    S.connected = false; S.connecting = false; S.logged_in = false
    S.local_player_id = -1; S.is_out = false; S.danger_outside = false
    S.match_over_visible = false; S.zone_ok = false; S.match_ok = false
    CH.n = 0; P.n = 0; LB.n = 0
    local close_msg = S.server_kick_reason
    if close_msg == nil or close_msg == "" then close_msg = "与服务器连接已断开" end
    show_toast(close_msg, "danger")
    S.auth_error = close_msg
    S.server_kick_reason = ""
    S.show_auth_modal = true
    S.ws = 0
end

local function poll_network(dt)
    local h = S.ws
    if h == nil or h <= 0 then return end
    local guard = 0
    while guard < 64 do
        guard = guard + 1
        local ev = ws_poll_event(h)
        if ev == nil or ev == "" then break end
        if ev == "open" then
            S.connected = true; S.connecting = false
            ws_set_keepalive(h, 5000, '{"type":"ping"}')
            if S.guest_name ~= "" and S.guest_token ~= "" then
                ws_send_json({ type = "guest", name = S.guest_name, token = S.guest_token })
            else
                ws_send_json({ type = "guest" })
            end
        elseif string.sub(ev, 1, 8) == "message:" then
            local ok, msg = pcall(function() return json.decode(string.sub(ev, 9)) end)
            if ok and type(msg) == "table" then handle_server_message(msg) end
        elseif string.sub(ev, 1, 6) == "close:" then
            on_ws_closed()
            break
        elseif string.sub(ev, 1, 6) == "error:" then
            S.connected = false; S.connecting = false
            S.auth_error = "连接服务器失败，请确认服务已启动 (8081)"
            S.show_auth_modal = true
        end
    end
    if S.connected and S.logged_in then
        S.rank_timer = S.rank_timer + dt
        if S.rank_timer >= 10.0 then
            S.rank_timer = 0.0
            request_rank()
        end
    end
end

local function reset_joystick()
    S.joy_touch_id = -1; S.joy_dx = 0.0; S.joy_dy = 0.0
    S.joy_knob_x = 0.0; S.joy_knob_y = 0.0
end

local function update_touch_controls(vw, vh)
    local tc = input_touch_count()
    if tc > 0 or input_is_touch_device() then S.touch_detected = true end
    if not (S.touch_detected or S.force_joystick) then
        reset_joystick()
        return
    end
    local jcx = 104.0; local jcy = vh - 104.0; local jrad = 64.0
    local scx = vw - 96.0; local scy = vh - 104.0; local srad = 48.0
    S.joy_base_x = jcx; S.joy_base_y = jcy; S.joy_radius = jrad
    S.split_btn_x = scx; S.split_btn_y = scy; S.split_btn_r = srad

    local found_joy = false
    for i = 1, tc do
        local tid = input_touch_id(i)
        local tx = input_touch_x(i); local ty = input_touch_y(i)
        local phase = input_touch_phase(i)
        if phase == "began" then
            local sdx = tx - scx; local sdy = ty - scy
            if (sdx * sdx + sdy * sdy) <= (srad * srad * 1.25) then send_split() end
        end
        if S.joy_touch_id == tid then
            if phase == "ended" or phase == "cancelled" then
                reset_joystick()
            else
                found_joy = true
                local dx = tx - jcx; local dy = ty - jcy
                local dist = math.sqrt(dx * dx + dy * dy)
                local clamp = math.min(dist, jrad)
                if dist > 0.001 then
                    S.joy_knob_x = dx / dist * clamp
                    S.joy_knob_y = dy / dist * clamp
                end
                if dist > 8.0 then S.joy_dx = dx / dist; S.joy_dy = dy / dist
                else S.joy_dx = 0.0; S.joy_dy = 0.0 end
            end
        elseif S.joy_touch_id < 0 and phase == "began" then
            local dx = tx - jcx; local dy = ty - jcy
            if (dx * dx + dy * dy) <= (jrad * jrad * 1.5) then
                S.joy_touch_id = tid; found_joy = true
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist > 8.0 then
                    S.joy_dx = dx / dist; S.joy_dy = dy / dist
                    S.joy_knob_x = dx / dist * math.min(dist, jrad)
                    S.joy_knob_y = dy / dist * math.min(dist, jrad)
                end
            end
        end
    end
    if S.joy_touch_id >= 0 and not found_joy then reset_joystick() end
end

local function update_input(dt, vw, vh)
    if not S.connected or not S.logged_in or S.local_player_id < 0 then return end
    if math.abs(input_mouse_dx()) > 0.1 or math.abs(input_mouse_dy()) > 0.1 then
        S.mouse_active = true
    end
    local chat_focused = (ui_text_focused() == "chat_input")
    if chat_focused then
        if input_key_pressed("escape") then ui_focus_clear(); chat_focused = false end
    else
        if input_key_pressed("enter") or input_key_pressed("return") then
            ui_focus_request("chat_input"); chat_focused = true
        elseif input_key_pressed("space") then
            send_split()
        end
    end
    if chat_focused then
        if S.last_dx ~= 0.0 or S.last_dy ~= 0.0 then
            S.last_dx = 0.0; S.last_dy = 0.0
            ws_send_json({ type = "move", dx = 0, dy = 0 })
        end
        return
    end

    local dx = 0.0; local dy = 0.0
    if S.joy_touch_id >= 0 then
        dx = S.joy_dx; dy = S.joy_dy
    else
        if input_key_down("w") or input_key_down("up") then dy = dy - 1.0 end
        if input_key_down("s") or input_key_down("down") then dy = dy + 1.0 end
        if input_key_down("a") or input_key_down("left") then dx = dx - 1.0 end
        if input_key_down("d") or input_key_down("right") then dx = dx + 1.0 end
        if dx ~= 0.0 or dy ~= 0.0 then
            local len = math.sqrt(dx * dx + dy * dy)
            dx = dx / len; dy = dy / len
        elseif S.mouse_active then
            local mx = input_mouse_x() - vw * 0.5
            local my = input_mouse_y() - vh * 0.5
            local dist = math.sqrt(mx * mx + my * my)
            if dist > 30.0 then dx = mx / dist; dy = my / dist end
        end
    end

    S.move_timer = S.move_timer + dt
    local changed = (math.abs(dx - S.last_dx) > 0.05) or (math.abs(dy - S.last_dy) > 0.05)
    if changed or S.move_timer >= 0.05 then
        S.last_dx = dx; S.last_dy = dy; S.move_timer = 0.0
        ws_send_json({
            type = "move",
            dx = math.floor(dx * 1000.0 + 0.5) / 1000.0,
            dy = math.floor(dy * 1000.0 + 0.5) / 1000.0,
        })
    end
end

local function emit_cell_trail(i, cx, cy, ang, dt)
    local tcd = (P["tcd_" .. i] or 0.0) - dt
    local fx = P["fx_" .. i] or ""
    local spd = P["spd_" .. i] or 0.0
    local interval = (fx == "speed") and 0.026 or ((spd > 200.0) and 0.032 or 0.052)
    if tcd > 0.0 then
        P["tcd_" .. i] = tcd
        return
    end
    P["tcd_" .. i] = interval
    local pid = P["id_" .. i] or 0
    local r = P["r_" .. i] or 20
    local col = get_player_color(pid)
    local ca = math.cos(ang); local sa = math.sin(ang)
    local jitter = (next_rand() - 0.5) * r * 0.42
    local bx = cx - ca * r * 0.52 - sa * jitter
    local by = cy - sa * r * 0.52 + ca * jitter
    local tsz = r * ((fx == "speed") and 0.68 or 0.54) * (0.82 + next_rand() * 0.34)
    local ta = (pid == S.local_player_id) and 0.56 or 0.40
    spawn_trail(bx, by, tsz, col[1], col[2], col[3], ta, (fx == "speed") and 0.38 or 0.30)
    if fx == "speed" then
        local sp = 55.0 + next_rand() * 65.0
        spawn_particle(bx, by, -ca * sp, -sa * sp, 10 + next_rand() * 6, 0.35, 0.95, 0.68, 0.32, 3.0, 0)
    end
end

local function update_cell_motion(i, dt, lerp_p, vel_lerp, ang_lerp)
    local ox = P["x_" .. i] or 0
    local oy = P["y_" .. i] or 0
    local cx = ox + ((P["tx_" .. i] or ox) - ox) * lerp_p
    local cy = oy + ((P["ty_" .. i] or oy) - oy) * lerp_p
    P["x_" .. i] = cx; P["y_" .. i] = cy

    local vx = (P["vx_" .. i] or 0.0) + ((cx - ox) / dt - (P["vx_" .. i] or 0.0)) * vel_lerp
    local vy = (P["vy_" .. i] or 0.0) + ((cy - oy) / dt - (P["vy_" .. i] or 0.0)) * vel_lerp
    local spd = math.sqrt(vx * vx + vy * vy)
    local ang = P["ang_" .. i] or 0.0
    if spd > 12.0 then
        local da = math.atan2(vy, vx) - ang
        while da > 3.14159265 do da = da - 6.2831853 end
        while da < -3.14159265 do da = da + 6.2831853 end
        ang = ang + da * ang_lerp
    end
    P["vx_" .. i] = vx; P["vy_" .. i] = vy
    P["spd_" .. i] = spd; P["ang_" .. i] = ang

    local jg = P["jg_" .. i] or 0.0
    if jg > 0.002 then
        local jgt = (P["jgt_" .. i] or 0.0) + dt
        if jg * math.exp(-jgt * 6.0) < 0.003 then
            P["jg_" .. i] = 0.0; P["jgt_" .. i] = 0.0
        else
            P["jgt_" .. i] = jgt
        end
    end
    if spd > 42.0 then emit_cell_trail(i, cx, cy, ang, dt) end
    return cx, cy
end

local function update_camera(dt, vw, vh)
    local lerp_p = math.min(1.0, 1.0 - math.exp(-18.0 * dt))
    local vel_lerp = math.min(1.0, 1.0 - math.exp(-14.0 * dt))
    local ang_lerp = math.min(1.0, 1.0 - math.exp(-16.0 * dt))
    local sx = 0.0; local sy = 0.0; local sn = 0
    local pn = P.n or 0
    for i = 1, pn do
        local cx, cy = update_cell_motion(i, dt, lerp_p, vel_lerp, ang_lerp)
        if P["id_" .. i] == S.local_player_id then
            sx = sx + cx; sy = sy + cy; sn = sn + 1
        end
    end
    if sn > 0 then
        local lerp_c = math.min(1.0, 1.0 - math.exp(-10.0 * dt))
        S.cam_x = S.cam_x + (sx / sn - S.cam_x) * lerp_c
        S.cam_y = S.cam_y + (sy / sn - S.cam_y) * lerp_c
    end
    local sh_x = 0.0; local sh_y = 0.0
    local st = S.shake_t or 0.0
    if st > 0.0 then
        st = st - dt
        S.shake_t = (st > 0.0) and st or 0.0
        local mag = (S.shake_mag or 0.0) * math.min(1.0, st * 6.0)
        local t = time_elapsed()
        sh_x = math.sin(t * 73.0) * mag
        sh_y = math.cos(t * 61.0) * mag
    else
        S.shake_mag = 0.0
    end
    camera_set_position(0.0, 0.0)
    return S.cam_x - vw * 0.5 + sh_x, S.cam_y - vh * 0.5 + sh_y
end

local function draw_grid_and_border(cl, ct, vw, vh)
    local mw = S.map_w; local mh = S.map_h
    -- Deep midnight radial backdrop matching v1 (#131a2b -> #080c14).
    -- The backdrop is fully opaque and covers the whole logical view, so it also
    -- replaces the former full-screen rt_clear (identical pixels, one less pass).
    -- When the whole view lies inside the arena, the subtle warm interior wash
    -- (red @ 4%) is precomposited into bg_vignette_wash.png, saving one more
    -- full-screen translucent pass; near the map border the wash is drawn as before.
    local inside = (cl >= -10.0) and (ct >= -10.0) and (cl + vw <= mw + 10.0) and (ct + vh <= mh + 10.0)
    if inside and S.tex_bg_wash ~= nil and S.tex_bg_wash > 0 then
        sprite_draw_tinted(S.tex_bg_wash, 0, 0, vw, vh, 1.0, 1.0, 1.0, 1.0)
    else
        sprite_draw_tinted(S.tex_bg, 0, 0, vw, vh, 1.0, 1.0, 1.0, 1.0)
        -- Subtle warm arena interior wash matching v1
        draw_quad(-10 - cl, -10 - ct, mw + 20, mh + 20, 0.937, 0.267, 0.267, 0.04)
    end

    -- Subtle crisp 60px arena grid
    local grid = 60.0
    local sx = math.floor(cl / grid) * grid
    local ex = cl + vw + grid
    local sy = math.floor(ct / grid) * grid
    local ey = ct + vh + grid
    local gx = sx
    while gx <= ex do draw_line(gx - cl, sy - ct, gx - cl, ey - ct, 1.0, 1.0, 1.0, 0.04); gx = gx + grid end
    local gy = sy
    while gy <= ey do draw_line(sx - cl, gy - ct, ex - cl, gy - ct, 1.0, 1.0, 1.0, 0.04); gy = gy + grid end

    -- Glowing crimson map border (4px core + additive soft halo)
    draw_set_blend(1)
    draw_quad(-10 - cl, -10 - ct, mw + 20, 14, 0.937, 0.22, 0.22, 0.18)
    draw_quad(-10 - cl, mh - 4 - ct, mw + 20, 14, 0.937, 0.22, 0.22, 0.18)
    draw_quad(-10 - cl, -ct, 14, mh, 0.937, 0.22, 0.22, 0.18)
    draw_quad(mw - 4 - cl, -ct, 14, mh, 0.937, 0.22, 0.22, 0.18)
    draw_set_blend(0)
    draw_quad(-2 - cl, -2 - ct, mw + 4, 4, 0.937, 0.267, 0.267, 0.95)
    draw_quad(-2 - cl, mh - 2 - ct, mw + 4, 4, 0.937, 0.267, 0.267, 0.95)
    draw_quad(-2 - cl, -ct, 4, mh, 0.937, 0.267, 0.267, 0.95)
    draw_quad(mw - 2 - cl, -ct, 4, mh, 0.937, 0.267, 0.267, 0.95)
end

local function draw_zone_layer(cl, ct)
    if not S.zone_ok then return end
    local zx = S.zone_x - cl; local zy = S.zone_y - ct; local zr = S.zone_r
    local vw = camera_viewport_w(); local vh = camera_viewport_h()
    if vw <= 0 then vw = 1280 end
    if vh <= 0 then vh = 720 end
    -- Fog only exists outside the safe circle; if every view corner is inside the
    -- circle the fog quads contribute nothing, so skip those 4 full-view passes.
    local rr = zr * zr
    local fog_visible = false
    for k = 0, 3 do
        local dx = ((k % 2 == 0) and 0.0 or vw) - zx
        local dy = ((k < 2) and 0.0 or vh) - zy
        if dx * dx + dy * dy >= rr then fog_visible = true end
    end
    if fog_visible then
        local pad = 4000.0
        -- Outer danger fog beyond safe circle bounding box
        draw_quad(zx - pad, zy - pad, pad * 2, pad - zr, 0.937, 0.267, 0.267, 0.12)
        draw_quad(zx - pad, zy + zr, pad * 2, pad - zr, 0.937, 0.267, 0.267, 0.12)
        draw_quad(zx - pad, zy - zr, pad - zr, zr * 2, 0.937, 0.267, 0.267, 0.12)
        draw_quad(zx + zr, zy - zr, pad - zr, zr * 2, 0.937, 0.267, 0.267, 0.12)
    end

    -- Smooth 128-segment glowing safe-zone ring (additive halo + bright core)
    local cr, cg, cb, ca = 0.376, 0.647, 0.980, 0.95
    if S.zone_holding then
        cr, cg, cb = 0.937, 0.267, 0.267
        ca = 0.55 + 0.45 * math.sin(time_elapsed() * 4.0)
    end
    -- Ring band (radius zr +/- ~4) off-screen: nothing to draw.
    local nx = math.max(0.0, math.max(-zx, zx - vw))
    local ny = math.max(0.0, math.max(-zy, zy - vh))
    local dmin2 = nx * nx + ny * ny
    local fx = math.max(math.abs(-zx), math.abs(vw - zx))
    local fy = math.max(math.abs(-zy), math.abs(vh - zy))
    local dmax2 = fx * fx + fy * fy
    local rin = math.max(0.0, zr - 6.0)
    if dmax2 < rin * rin or dmin2 > (zr + 6.0) * (zr + 6.0) then return end
    draw_set_blend(1)
    draw_circle_outline(zx, zy, zr - 2.5, 128, cr, cg, cb, ca * 0.28)
    draw_circle_outline(zx, zy, zr + 2.5, 128, cr, cg, cb, ca * 0.28)
    draw_circle_outline(zx, zy, zr - 1.0, 128, cr, cg, cb, ca * 0.55)
    draw_circle_outline(zx, zy, zr + 1.0, 128, cr, cg, cb, ca * 0.55)
    draw_set_blend(0)
    draw_circle_outline(zx, zy, zr, 128, cr, cg, cb, ca)
end

local function draw_foods_and_powerups(cl, ct, vw, vh)
    local t = time_elapsed()
    local fn = F.n or 0
    -- Three passes grouped by texture + blend mode (glow / food / spark) instead of
    -- switching blend and texture for every single pellet. Each pellet keeps the
    -- same glow -> core -> sparkle order, and pellets are tiny, so the result is
    -- the same picture with far fewer sprite-batch flushes.
    draw_set_blend(1)
    for i = 1, fn do
        local fx = F["x_" .. i] or 0; local fy = F["y_" .. i] or 0
        if fx >= cl - 28 and fx <= cl + vw + 28 and fy >= ct - 28 and fy <= ct + vh + 28 then
            local bob_x = math.cos(t * 1.9 + i * 1.1) * 1.4
            local bob_y = math.sin(t * 2.7 + i * 1.5) * 2.3
            local sx = fx - cl + bob_x; local sy = fy - ct + bob_y
            local twk = math.sin(t * 3.4 + i * 0.85)
            local pulse = 1.0 + 0.10 * twk
            local gsz = 36.0 * pulse
            sprite_draw_tinted(S.tex_glow, sx - gsz * 0.5, sy - gsz * 0.5, gsz, gsz, 0.98, 0.66, 0.08, 0.32 + 0.10 * twk)
        end
    end
    draw_set_blend(0)
    for i = 1, fn do
        local fx = F["x_" .. i] or 0; local fy = F["y_" .. i] or 0
        if fx >= cl - 28 and fx <= cl + vw + 28 and fy >= ct - 28 and fy <= ct + vh + 28 then
            local bob_x = math.cos(t * 1.9 + i * 1.1) * 1.4
            local bob_y = math.sin(t * 2.7 + i * 1.5) * 2.3
            local sx = fx - cl + bob_x; local sy = fy - ct + bob_y
            local twk = math.sin(t * 3.4 + i * 0.85)
            local pulse = 1.0 + 0.10 * twk
            local sz = 22.0 * pulse
            sprite_draw_tinted(S.tex_food, sx - sz * 0.5, sy - sz * 0.5, sz, sz, 1.0, 1.0, 1.0, 1.0)
        end
    end
    draw_set_blend(1)
    for i = 1, fn do
        local fx = F["x_" .. i] or 0; local fy = F["y_" .. i] or 0
        if fx >= cl - 28 and fx <= cl + vw + 28 and fy >= ct - 28 and fy <= ct + vh + 28 then
            local twk = math.sin(t * 3.4 + i * 0.85)
            if twk > 0.72 and (i % 3) == 0 then
                local bob_x = math.cos(t * 1.9 + i * 1.1) * 1.4
                local bob_y = math.sin(t * 2.7 + i * 1.5) * 2.3
                local sx = fx - cl + bob_x; local sy = fy - ct + bob_y
                local sp = 14.0 * ((twk - 0.72) / 0.28)
                sprite_draw_tinted(S.tex_spark, sx - sp * 0.5, sy - sp * 0.5, sp, sp, 1.0, 0.95, 0.72, 0.75)
            end
        end
    end
    draw_set_blend(0)
    local angle = t * 1.55
    local pwn = PW.n or 0
    for i = 1, pwn do
        local px = PW["x_" .. i] or 0; local py = PW["y_" .. i] or 0
        if px >= cl - 48 and px <= cl + vw + 48 and py >= ct - 48 and py <= ct + vh + 48 then
            local tag, _, cr, cg, cb = fx_meta(PW["k_" .. i])
            local spx = px - cl; local spy = py - ct
            local halo = 54.0 + 4.0 * math.sin(t * 4.0 + i)
            draw_set_blend(1)
            sprite_draw_tinted(S.tex_glow, spx - halo * 0.5, spy - halo * 0.5, halo, halo, cr, cg, cb, 0.45)
            draw_set_blend(0)
            sprite_draw_rotated_tinted(S.tex_diamond, 0, 0, 96, 96, spx - 21, spy - 21, 42, 42, angle, 21.0, 21.0, cr, cg, cb, 1.0)
            local tw = text_width(tag, 0.52)
            draw_text_outline(tag, spx - tw * 0.5, spy - 8, 0.52, 1.5, 0, 0, 0, 0.92, cr, cg, cb, 1.0)
        end
    end
end

local function draw_cell_body(cx, cy, r, dw, dh, ang, col, is_me, t)
    local ox = dw * 0.5; local oy = dh * 0.5
    local dx = cx - ox; local dy = cy - oy
    local aura_p = is_me and (1.0 + 0.06 * math.sin(t * 4.2)) or 1.0
    local gw1 = dw * (is_me and 1.92 or 1.56) * aura_p
    local gh1 = dh * (is_me and 1.92 or 1.56) * aura_p
    local gw2 = dw * (is_me and 1.34 or 1.24) * aura_p
    local gh2 = dh * (is_me and 1.34 or 1.24) * aura_p
    draw_set_blend(1)
    sprite_draw_rotated_tinted(S.tex_glow, 0, 0, 256, 256, cx - gw1 * 0.5, cy - gh1 * 0.5, gw1, gh1, ang, gw1 * 0.5, gh1 * 0.5, col[1], col[2], col[3], is_me and 0.72 or 0.44)
    sprite_draw_rotated_tinted(S.tex_glow, 0, 0, 256, 256, cx - gw2 * 0.5, cy - gh2 * 0.5, gw2, gh2, ang, gw2 * 0.5, gh2 * 0.5, col[1] * 0.55 + 0.45, col[2] * 0.55 + 0.45, col[3] * 0.55 + 0.45, is_me and 0.52 or 0.30)
    draw_set_blend(0)

    sprite_draw_rotated_tinted(S.tex_cell, 0, 0, 256, 256, dx, dy, dw, dh, ang, ox, oy, col[1], col[2], col[3], 1.0)
    sprite_draw_rotated_tinted(S.tex_cell_spec, 0, 0, 256, 256, dx, dy, dw, dh, ang, ox, oy, 1.0, 1.0, 1.0, 0.92)
    local sp_r = r * 0.44
    draw_set_blend(1)
    sprite_draw_tinted(S.tex_glow, cx - r * 0.28 - sp_r, cy - r * 0.28 - sp_r, sp_r * 2, sp_r * 2, 1.0, 1.0, 1.0, 0.36)
    draw_set_blend(0)

    local pad = is_me and 4.6 or 2.8
    local rw = dw + pad; local rh = dh + pad
    if is_me then
        local rw2 = rw + 3.0; local rh2 = rh + 3.0
        draw_set_blend(1)
        sprite_draw_rotated_tinted(S.tex_ring, 0, 0, 256, 256, cx - rw2 * 0.5, cy - rh2 * 0.5, rw2, rh2, ang, rw2 * 0.5, rh2 * 0.5, 1.0, 1.0, 1.0, 0.45)
        draw_set_blend(0)
        sprite_draw_rotated_tinted(S.tex_ring, 0, 0, 256, 256, cx - rw * 0.5, cy - rh * 0.5, rw, rh, ang, rw * 0.5, rh * 0.5, 1.0, 1.0, 1.0, 0.98)
    else
        sprite_draw_rotated_tinted(S.tex_ring, 0, 0, 256, 256, cx - rw * 0.5, cy - rh * 0.5, rw, rh, ang, rw * 0.5, rh * 0.5, col[1] * 0.42 + 0.58, col[2] * 0.42 + 0.58, col[3] * 0.42 + 0.58, 0.80)
    end
end

local function draw_cell_aura(cx, cy, r, fx, t)
    if fx == "" then return end
    local _, _, fr, fg, fb = fx_meta(fx)
    draw_set_blend(1)
    if fx == "shield" then
        local ar = r + 9.0 + 1.5 * math.sin(t * 5.0)
        sprite_draw_tinted(S.tex_glow, cx - ar * 1.15, cy - ar * 1.15, ar * 2.3, ar * 2.3, fr, fg, fb, 0.25)
        sprite_draw_rotated_tinted(S.tex_dashed_ring, 0, 0, 256, 256, cx - ar, cy - ar, ar * 2, ar * 2, t * 2.2, ar, ar, fr, fg, fb, 0.92)
    elseif fx == "speed" then
        local ar = r + 7.5 + 1.8 * math.sin(t * 9.0)
        sprite_draw_rotated_tinted(S.tex_dashed_ring, 0, 0, 256, 256, cx - ar, cy - ar, ar * 2, ar * 2, -t * 4.6, ar, ar, fr, fg, fb, 0.92)
    elseif fx == "magnet" then
        local ar = r + 8.5
        sprite_draw_rotated_tinted(S.tex_dashed_ring, 0, 0, 256, 256, cx - ar, cy - ar, ar * 2, ar * 2, t * 1.8, ar, ar, fr, fg, fb, 0.88)
        local inward = 1.0 - ((t * 1.6) % 1.0)
        local mr = r + 2.0 + inward * 14.0
        sprite_draw_tinted(S.tex_ring, cx - mr, cy - mr, mr * 2, mr * 2, fr, fg, fb, (1.0 - inward) * 0.65)
    else
        local ar = r + 7.5 + 1.5 * math.sin(t * 6.0)
        sprite_draw_tinted(S.tex_ring, cx - ar, cy - ar, ar * 2, ar * 2, fr, fg, fb, 0.85)
    end
    draw_set_blend(0)
end

-- Snap a text scale so the glyph atlas raster size (round(28 * scale * device))
-- lands on a fixed 2-physical-pixel bucket. Glyphs are then rasterized at exactly
-- that integer physical size and drawn 1:1 (never resampled), so text stays crisp
-- while a smoothly growing cell reuses cached atlas tiers instead of rasterizing
-- and uploading a new size every pixel step. Max change vs. the original size is
-- 1 physical pixel.
local function crisp_text_scale(scale)
    local dev = viewport_scale()
    if dev == nil or dev <= 0.0 then dev = 1.0 end
    local target = 28.0 * scale * dev
    local snapped = math.floor(target * 0.5 + 0.5) * 2.0
    if snapped < 2.0 then snapped = 2.0 end
    return snapped / (28.0 * dev)
end

local function draw_cell_labels(cx, cy, r, g, nm, bot, max_s)
    local label = bot and ("[BOT] " .. nm) or nm
    local ns = crisp_text_scale(math.max(0.46, math.min(0.66, r * 0.017)))
    draw_text_outline(label, cx - text_width(label, ns) * 0.5, cy - r * max_s - 22, ns, 1.6, 0.02, 0.04, 0.08, 0.92, 1, 1, 1, 1)

    local gtxt = tostring(math.floor(g))
    local gs = crisp_text_scale(math.max(0.44, math.min(0.62, r * 0.0155)))
    local tw = text_width(gtxt, gs)
    local coin_sz = math.max(14.0, math.min(22.0, r * 0.44))
    local gap = 3.0
    local start_x = cx - (coin_sz + gap + tw) * 0.5
    sprite_draw_tinted(S.tex_coin, start_x, cy - coin_sz * 0.5, coin_sz, coin_sz, 1.0, 1.0, 1.0, 1.0)
    draw_text_outline(gtxt, start_x + coin_sz + gap, cy - gs * 15.0, gs, 1.6, 0.02, 0.04, 0.08, 0.92, 0.984, 0.749, 0.141, 1)
end

local function draw_cell_idx(idx, cl, ct, t)
    local pid = P["id_" .. idx] or 0
    local cx = (P["x_" .. idx] or 0) - cl
    local cy = (P["y_" .. idx] or 0) - ct
    local r = P["r_" .. idx] or 20
    local spd = P["spd_" .. idx] or 0.0
    local jg = P["jg_" .. idx] or 0.0
    local jgt = P["jgt_" .. idx] or 0.0
    local breath = 0.025 * math.sin(t * 3.2 + pid * 1.7 + idx * 0.9)
    local wob = (jg > 0.002) and (jg * math.exp(-jgt * 6.0) * math.sin(jgt * 22.0)) or 0.0
    local stretch = math.max(0.76, math.min(1.30, 1.0 + math.min(0.24, (spd / 250.0) * 0.22) + wob))
    local base = 1.0 + breath
    local sx = base * stretch
    local sy = base / stretch

    draw_cell_body(cx, cy, r, r * 2.0 * sx, r * 2.0 * sy, P["ang_" .. idx] or 0.0, get_player_color(pid), pid == S.local_player_id, t)
    draw_cell_aura(cx, cy, r, P["fx_" .. idx] or "", t)
    draw_cell_labels(cx, cy, r, P["g_" .. idx] or 0, P["nm_" .. idx] or "", P["b_" .. idx] == true, math.max(1.0, math.max(sx, sy)))
end

local function draw_trails_and_rings(dt, cl, ct, vw, vh)
    local trn = TR.n or 0
    local tk = 0
    draw_set_blend(1)
    for i = 1, trn do
        local life = (TR["life_" .. i] or 0) - dt
        if life > 0.0 then
            tk = tk + 1
            local maxl = TR["maxl_" .. i] or 0.3
            local ratio = life / maxl
            local x = TR["x_" .. i] or 0; local y = TR["y_" .. i] or 0
            local sz = TR["sz_" .. i] or 16
            local cr = TR["r_" .. i] or 1; local cg = TR["g_" .. i] or 1; local cb = TR["b_" .. i] or 1
            local ba = TR["a_" .. i] or 0.45
            TR["x_" .. tk] = x; TR["y_" .. tk] = y; TR["sz_" .. tk] = sz
            TR["r_" .. tk] = cr; TR["g_" .. tk] = cg; TR["b_" .. tk] = cb
            TR["a_" .. tk] = ba; TR["life_" .. tk] = life; TR["maxl_" .. tk] = maxl
            local csz = sz * (0.28 + 0.72 * ratio)
            local sx = x - cl; local sy = y - ct
            if sx + csz * 0.5 >= 0.0 and sx - csz * 0.5 <= vw and sy + csz * 0.5 >= 0.0 and sy - csz * 0.5 <= vh then
                sprite_draw_tinted(S.tex_glow, sx - csz * 0.5, sy - csz * 0.5, csz, csz, cr, cg, cb, ba * ratio * ratio)
            end
        end
    end
    TR.n = tk

    local fxn = FX.n or 0
    local fk = 0
    for i = 1, fxn do
        local t = (FX["t_" .. i] or 0) + dt * 2.4
        if t < 1.0 then
            fk = fk + 1
            local x = FX["x_" .. i] or 0; local y = FX["y_" .. i] or 0
            local r0 = FX["r0_" .. i] or 16; local r1 = FX["r1_" .. i] or 56
            local cr = FX["r_" .. i] or 1; local cg = FX["g_" .. i] or 0.85; local cb = FX["b_" .. i] or 0.3
            FX["x_" .. fk] = x; FX["y_" .. fk] = y; FX["r0_" .. fk] = r0; FX["r1_" .. fk] = r1
            FX["r_" .. fk] = cr; FX["g_" .. fk] = cg; FX["b_" .. fk] = cb; FX["t_" .. fk] = t
            local cur_r = r0 + (r1 - r0) * (1.0 - (1.0 - t) * (1.0 - t))
            local sx = x - cl; local sy = y - ct
            if sx + cur_r >= 0.0 and sx - cur_r <= vw and sy + cur_r >= 0.0 and sy - cur_r <= vh then
                sprite_draw_tinted(S.tex_ring, sx - cur_r, sy - cur_r, cur_r * 2, cur_r * 2, cr, cg, cb, (1.0 - t) * 0.82)
            end
        end
    end
    FX.n = fk
    draw_set_blend(0)
end

local function draw_particles(dt, cl, ct, vw, vh)
    local ptn = PT.n or 0
    local pk = 0
    draw_set_blend(1)
    for i = 1, ptn do
        local life = (PT["life_" .. i] or 0) - dt
        if life > 0.0 then
            pk = pk + 1
            local maxl = PT["maxl_" .. i] or 0.4
            local drag = PT["drag_" .. i] or 3.5
            local damp = math.exp(-drag * dt)
            local vx = (PT["vx_" .. i] or 0) * damp
            local vy = (PT["vy_" .. i] or 0) * damp
            local x = (PT["x_" .. i] or 0) + vx * dt
            local y = (PT["y_" .. i] or 0) + vy * dt
            local sz = PT["sz_" .. i] or 12
            local cr = PT["r_" .. i] or 1; local cg = PT["g_" .. i] or 1; local cb = PT["b_" .. i] or 1
            local kind = PT["k_" .. i] or 0
            PT["x_" .. pk] = x; PT["y_" .. pk] = y; PT["vx_" .. pk] = vx; PT["vy_" .. pk] = vy
            PT["sz_" .. pk] = sz; PT["r_" .. pk] = cr; PT["g_" .. pk] = cg; PT["b_" .. pk] = cb
            PT["life_" .. pk] = life; PT["maxl_" .. pk] = maxl; PT["drag_" .. pk] = drag; PT["k_" .. pk] = kind
            local ratio = life / maxl
            local csz = sz * (0.35 + 0.65 * ratio)
            local sx = x - cl; local sy = y - ct
            if sx + csz * 0.5 >= 0.0 and sx - csz * 0.5 <= vw and sy + csz * 0.5 >= 0.0 and sy - csz * 0.5 <= vh then
                local tex = (kind == 0) and S.tex_spark or S.tex_glow
                sprite_draw_tinted(tex, sx - csz * 0.5, sy - csz * 0.5, csz, csz, cr, cg, cb, ratio * 0.95)
            end
        end
    end
    PT.n = pk
    draw_set_blend(0)
end

local function draw_cells_and_fx(dt, cl, ct, vw, vh)
    local now_t = time_elapsed()
    draw_trails_and_rings(dt, cl, ct, vw, vh)

    local pn = P.n or 0
    local order = {}
    for i = 1, pn do order[i] = i end
    for i = 2, pn do
        local cur = order[i]; local cg = P["g_" .. cur] or 0
        local j = i - 1
        while j >= 1 and (P["g_" .. order[j]] or 0) > cg do
            order[j + 1] = order[j]; j = j - 1
        end
        order[j + 1] = cur
    end
    for i = 1, pn do
        local idx = order[i]
        -- Viewport culling: skip cells whose body, outer glow (~2x radius), aura
        -- and name label are entirely outside the view. Padding is generous.
        local r = P["r_" .. idx] or 20
        local pad = r * 2.6 + 48.0
        local wx = P["x_" .. idx] or 0
        local wy = P["y_" .. idx] or 0
        if wx + pad >= cl and wx - pad <= cl + vw and wy + pad >= ct and wy - pad <= ct + vh then
            draw_cell_idx(idx, cl, ct, now_t)
        end
    end
    draw_particles(dt, cl, ct, vw, vh)

    -- Floating texts
    local ftn = FT.n or 0
    local keep = 0
    for i = 1, ftn do
        local a = (FT["a_" .. i] or 0) - 0.9 * dt
        local y = (FT["y_" .. i] or 0) - 42.0 * dt
        if a > 0.0 then
            keep = keep + 1
            local txt = FT["t_" .. i] or ""
            local x = FT["x_" .. i] or 0
            local r = FT["r_" .. i] or 1; local g = FT["g_" .. i] or 1; local b = FT["b_" .. i] or 1
            local sc = FT["s_" .. i] or 0.65
            FT["t_" .. keep] = txt; FT["x_" .. keep] = x; FT["y_" .. keep] = y
            FT["r_" .. keep] = r; FT["g_" .. keep] = g; FT["b_" .. keep] = b
            FT["a_" .. keep] = a; FT["s_" .. keep] = sc
            draw_text_outline(txt, x - cl - text_width(txt, sc) * 0.5, y - ct, sc, 1.5, 0, 0, 0, a * 0.85, r, g, b, a)
        end
    end
    FT.n = keep

    -- Danger outside safe-zone screen edge pulse
    if S.danger_outside then
        local a = 0.20 + 0.10 * math.sin(time_elapsed() * 6.0)
        local edge = 32.0
        draw_quad(0, 0, vw, edge, 0.937, 0.15, 0.15, a)
        draw_quad(0, vh - edge, vw, edge, 0.937, 0.15, 0.15, a)
        draw_quad(0, edge, edge, vh - edge * 2, 0.937, 0.15, 0.15, a)
        draw_quad(vw - edge, edge, edge, vh - edge * 2, 0.937, 0.15, 0.15, a)
    end

    -- Mobile virtual joystick & split button
    if (S.touch_detected or S.force_joystick) and S.logged_in then
        local jcx = S.joy_base_x; local jcy = S.joy_base_y; local jr = S.joy_radius
        sprite_draw_tinted(S.tex_ring, jcx - jr, jcy - jr, jr * 2, jr * 2, 0.85, 0.92, 1.0, 0.45)
        sprite_draw_tinted(S.tex_knob, jcx + S.joy_knob_x - 26, jcy + S.joy_knob_y - 26, 52, 52, 0.22, 0.74, 0.97, 0.88)
        local scx = S.split_btn_x; local scy = S.split_btn_y; local sr = S.split_btn_r
        sprite_draw_tinted(S.tex_cell, scx - sr, scy - sr, sr * 2, sr * 2, 0.22, 0.74, 0.97, 0.35)
        sprite_draw_tinted(S.tex_ring, scx - sr, scy - sr, sr * 2, sr * 2, 0.38, 0.82, 1.0, 0.82)
        draw_text_outline("分裂", scx - text_width("分裂", 0.60) * 0.5, scy - 10, 0.60, 1.5, 0, 0, 0, 0.85, 1, 1, 1, 0.96)
    end
end

-- Top-left sleek glassmorphic HUD (matches v1 pill strip + compact control pills)
local function ui_draw_player_hud(vw)
    local hud_w = math.min(430, vw - 260)
    ui_next_shadow(6, 4, 0.35)
    ui_root_begin(16, 14, hud_w, "auto", 10, true)
    ui_vstack(6, 0, "stretch")
        ui_hstack(10, 0, "center")
            ui_text("玩家: " .. tostring(S.my_name), 0.50, "ellipsis", 0, 0.94, 0.96, 0.99, 1.0)
            ui_text("金币: " .. tostring(math.floor(S.my_gold)), 0.50, "ellipsis", 0, 0.984, 0.749, 0.141, 1.0)
            ui_text("体型: " .. tostring(S.my_radius), 0.50, "ellipsis", 0, 0.89, 0.91, 0.94, 1.0)
            ui_text("在线: " .. tostring(S.online_count), 0.50, "ellipsis", 0, 0.58, 0.64, 0.72, 1.0)
        ui_hstack_end()
        ui_hstack(6, 0, "center")
            ui_text("(" .. tostring(S.my_pos_x) .. ", " .. tostring(S.my_pos_y) .. ")", 0.44, "ellipsis", 0, 0.58, 0.64, 0.72, 0.95)
            ui_spacer()
            ui_button("btn_mute", S.muted and "音效:关" or "音效:开", 0.43)
            ui_button("btn_joy", (S.touch_detected or S.force_joystick) and "摇杆:开" or "摇杆:关", 0.43)
            ui_button("btn_split_hud", "分裂 Space", 0.43)
        ui_hstack_end()
    ui_vstack_end()
    ui_root_end()
end

-- Top-right sleek leaderboard card (matches v1 220px card)
local function ui_draw_right_panel(vw)
    local rw = math.min(228, vw * 0.28)
    ui_next_shadow(6, 4, 0.35)
    ui_root_begin(vw - rw - 16, 14, rw, "auto", 12, true)
    ui_vstack(4, 0, "stretch")
        ui_text("★ 排行榜", 0.54, "ellipsis", 0, 0.220, 0.741, 0.973, 1.0)
        ui_divider(1.0, 1.0, 1.0, 0.10, 1.0)
        local lbn = LB.n or 0
        for idx = 1, lbn do
            local is_me = (LB["id_" .. idx] == S.local_player_id)
            local prefix = LB["b_" .. idx] and "[BOT] " or ""
            local nm = tostring(idx) .. ". " .. prefix .. tostring(LB["nm_" .. idx])
            local gstr = tostring(math.floor(LB["g_" .. idx] or 0))
            local nr, ng, nb = 0.89, 0.92, 0.96
            if is_me then nr, ng, nb = 0.220, 0.741, 0.973
            elseif idx == 1 then nr, ng, nb = 0.984, 0.749, 0.141
            elseif idx == 2 then nr, ng, nb = 0.80, 0.85, 0.90
            elseif idx == 3 then nr, ng, nb = 0.984, 0.573, 0.235 end
            ui_hstack(4, 0, "center")
                ui_text(nm, 0.46, "ellipsis", 0, nr, ng, nb, 1.0)
                ui_spacer()
                ui_text(gstr, 0.46, "ellipsis", 0, 0.984, 0.749, 0.141, 1.0)
            ui_hstack_end()
        end
        local rkn = RK.n or 0
        if rkn > 0 then
            ui_spacer(4)
            ui_text("◆ 历史最佳", 0.48, "ellipsis", 0, 0.984, 0.749, 0.141, 1.0)
            ui_divider(1.0, 1.0, 1.0, 0.10, 1.0)
            local lim = math.min(3, rkn)
            for idx = 1, lim do
                local rn = tostring(RK["nm_" .. idx] or "玩家")
                local is_me = (rn == S.my_name)
                local lr, lg, lb = 0.76, 0.82, 0.89
                if is_me then lr, lg, lb = 0.220, 0.741, 0.973 end
                ui_hstack(4, 0, "center")
                    ui_text(tostring(idx) .. ". " .. rn, 0.44, "ellipsis", 0, lr, lg, lb, 1.0)
                    ui_spacer()
                    ui_text(tostring(RK["g_" .. idx] or 0) .. " · " .. tostring(RK["k_" .. idx] or 0) .. "杀", 0.44, "ellipsis", 0, 0.984, 0.749, 0.141, 0.92)
                ui_hstack_end()
            end
        end
    ui_vstack_end()
    ui_root_end()
end

-- Bottom-left safe zone badge & bottom-right match badge (matches v1 corners!)
local function ui_draw_bottom_corners(vw, vh)
    if S.zone_ok and not (S.touch_detected or S.force_joystick) then
        local zw = 204
        if S.zone_holding then
            ui_next_border(0.937, 0.267, 0.267, 0.55, 1.0)
        else
            ui_next_border(0.376, 0.647, 0.980, 0.35, 1.0)
        end
        ui_next_shadow(6, 4, 0.35)
        ui_root_begin(16, vh - 68, zw, "auto", 10, true)
        ui_vstack(2, 0, "stretch")
            local title = S.zone_holding and "▲ 安全区 · 终局保持" or "▲ 安全区"
            local tr = S.zone_holding and 0.98 or 0.376
            local tg = S.zone_holding and 0.44 or 0.647
            local tb = S.zone_holding and 0.44 or 0.980
            ui_text(title, 0.48, "ellipsis", 0, tr, tg, tb, 1.0)
            local zact = S.zone_holding and "圈外持续扣血" or ("下次收缩 " .. tostring(S.zone_next_in) .. "s")
            ui_text("第 " .. tostring(S.zone_phase) .. " 阶段 · " .. zact, 0.44, "ellipsis", 0, 0.80, 0.85, 0.92, 0.95)
        ui_vstack_end()
        ui_root_end()
    end

    if S.match_ok and not (S.touch_detected or S.force_joystick) then
        local mw = 176
        ui_next_border(0.984, 0.749, 0.141, 0.38, 1.0)
        ui_next_shadow(6, 4, 0.35)
        ui_root_begin(vw - mw - 16, vh - 68, mw, "auto", 10, true)
        ui_vstack(2, 0, "stretch")
            ui_text("第 " .. tostring(S.match_id) .. " 局", 0.50, "ellipsis", 2, 0.984, 0.749, 0.141, 1.0)
            local rem = math.max(0, math.ceil(S.match_remain))
            local md = (S.match_state == 2) and ("下一局 " .. tostring(rem) .. "s")
                or (rem <= 0 and ("决战 · 存活 " .. tostring(S.match_alive)) or ("剩余 " .. tostring(rem) .. "s · 存活 " .. tostring(S.match_alive)))
            ui_text(md, 0.45, "ellipsis", 2, 0.89, 0.92, 0.96, 1.0)
        ui_vstack_end()
        ui_root_end()
    end
end

-- Top-center feeds (zero overlap!) & sleek compact bottom-left chat (auto height, Chinese placeholder!)
local function ui_draw_feeds_and_chat(vw, vh)
    -- Strictly fit center banners inside open gap between top-left HUD (446px) and top-right LB (244px)
    local left_end = math.min(430, vw - 260) + 24
    local right_start = vw - math.min(228, vw * 0.28) - 24
    local gap_w = right_start - left_end
    local cw = math.min(360, math.max(240, gap_w - 16))
    local cx = (gap_w >= 260) and (left_end + (gap_w - cw) * 0.5) or ((vw - cw) * 0.5)
    local fy = (gap_w >= 260) and 14 or 94

    if S.world_event_ttl > 0 and S.world_event_text ~= "" then
        ui_next_bg(0.18, 0.11, 0.03, 0.88, 8)
        ui_next_border(0.984, 0.749, 0.141, 0.55, 1.0)
        ui_root_begin(cx, fy, cw, "auto", 8, true)
        ui_text(S.world_event_text, 0.50, "wrap", 1, 0.996, 0.902, 0.541, 1.0)
        ui_root_end()
        fy = fy + 44
    end

    local kfn = KF.n or 0
    if kfn > 0 then
        ui_next_bg(0.059, 0.090, 0.165, 0.76, 8)
        ui_next_border(1.0, 1.0, 1.0, 0.10, 1.0)
        ui_root_begin(cx, fy, cw, "auto", 7, true)
        ui_vstack(3, 0, "stretch")
            for k = 1, kfn do
                if KF["m_" .. k] then ui_text(KF["t_" .. k], 0.45, "ellipsis", 1, 0.984, 0.749, 0.141, 1.0)
                else ui_text(KF["t_" .. k], 0.45, "ellipsis", 1, 0.90, 0.93, 0.98, 0.96) end
            end
        ui_vstack_end()
        ui_root_end()
    end

    -- Compact bottom-left chat sitting cleanly above the Safe Zone badge (zero giant empty box!)
    local chn = CH.n or 0
    local vis_lines = math.min(5, chn)
    local est_h = 74 + vis_lines * 19 + (vis_lines > 0 and 8 or 0)
    local bottom_anchor = (S.touch_detected or S.force_joystick) and (vh - 190) or (vh - 80)
    local chat_y = math.max(108, bottom_anchor - est_h)
    local chat_w = math.min(294, vw - 32)

    if S.chat_buzz > 0 then
        ui_next_bg(0.08, 0.15, 0.28, 0.84, 8)
        ui_next_border(0.220, 0.741, 0.973, 0.45, 1.0)
    else
        ui_next_bg(0.059, 0.090, 0.165, 0.68, 8)
        ui_next_border(1.0, 1.0, 1.0, 0.10, 1.0)
    end
    ui_root_begin(16, chat_y, chat_w, "auto", 8, true)
    ui_vstack(5, 0, "stretch")
        if vis_lines > 0 then
            local cstart = chn - vis_lines + 1
            for idx = cstart, chn do
                local ct = tostring(CH["nm_" .. idx] or "") .. ": " .. tostring(CH["tx_" .. idx] or "")
                if CH["m_" .. idx] then ui_text(ct, 0.44, "ellipsis", 0, 0.220, 0.741, 0.973, 1.0)
                else ui_text(ct, 0.44, "ellipsis", 0, 0.91, 0.94, 0.98, 0.96) end
            end
            ui_divider(1.0, 1.0, 1.0, 0.08, 1.0)
        end
        ui_hstack(4, 0, "center")
            for q = 1, #QUICK_EMOTES do ui_button(QUICK_EMOTES[q].id, QUICK_EMOTES[q].label, 0.42) end
        ui_hstack_end()
        ui_hstack(6, 0, "center")
            ui_next_grow(1)
            ui_next_placeholder("Enter 输入 / 发送, Esc 关闭")
            ui_text_input("chat_input", 80)
            ui_next_bg(0.145, 0.388, 0.922, 0.95, 6)
            ui_next_border(0.376, 0.647, 0.980, 0.50, 1.0)
            ui_button("btn_chat_send", "发送", 0.46)
        ui_hstack_end()
    ui_vstack_end()
    ui_root_end()
end

local function ui_draw_overlays(vw, vh)
    local tsn = TS.n or 0
    if tsn > 0 then
        local tw = math.min(340, vw - 440)
        if tw < 240 then tw = math.min(340, vw - 32) end
        local ty = math.max(90, vh - 30 * tsn - 30)
        ui_next_bg(0.059, 0.090, 0.165, 0.88, 10)
        ui_next_border(1.0, 1.0, 1.0, 0.14, 1.0)
        ui_next_shadow(6, 4, 0.40)
        ui_root_begin((vw - tw) * 0.5, ty, tw, "auto", 10, true)
        ui_vstack(4, 0, "stretch")
            for k = 1, tsn do
                local kind = TS["k_" .. k]
                local txt = TS["t_" .. k] or ""
                if kind == "success" then ui_text(txt, 0.48, "ellipsis", 1, 0.204, 0.827, 0.600, 1.0)
                elseif kind == "danger" then ui_text(txt, 0.48, "ellipsis", 1, 0.973, 0.443, 0.443, 1.0)
                else ui_text(txt, 0.48, "ellipsis", 1, 0.95, 0.97, 1.0, 1.0) end
            end
        ui_vstack_end()
        ui_root_end()
    end

    if S.match_over_visible and S.logged_in then
        local mw = math.min(360, vw - 32)
        ui_next_bg(0.059, 0.090, 0.165, 0.94, 12)
        ui_next_border(0.984, 0.749, 0.141, 0.45, 1.5)
        ui_next_shadow(12, 8, 0.55)
        ui_root_begin((vw - mw) * 0.5, (vh - 150) * 0.5, mw, "auto", 18, true)
        ui_vstack(8, 0, "stretch")
            ui_text(S.match_over_title, 0.80, "wrap", 1, 0.984, 0.749, 0.141, 1.0)
            ui_text(S.match_over_detail, 0.56, "wrap", 1, 0.95, 0.97, 1.0, 1.0)
            local ns = S.match_ok and math.max(0, math.ceil(S.match_remain)) or 0
            ui_text("下一局 " .. tostring(ns) .. "s", 0.52, "wrap", 1, 0.220, 0.741, 0.973, 1.0)
        ui_vstack_end()
        ui_root_end()
    end

    if S.show_auth_modal or (not S.logged_in and not S.connecting) then
        local aw = math.min(360, vw - 32)
        ui_next_bg(0.059, 0.090, 0.165, 0.95, 12)
        ui_next_border(1.0, 1.0, 1.0, 0.16, 1.0)
        ui_next_shadow(12, 8, 0.55)
        ui_root_begin((vw - aw) * 0.5, (vh - 180) * 0.5, aw, "auto", 18, true)
        ui_vstack(10, 0, "stretch")
            ui_text("FakeFish · 金币球竞技场", 0.74, "wrap", 1, 0.984, 0.749, 0.141, 1.0)
            if S.auth_error ~= "" then ui_text(S.auth_error, 0.52, "wrap", 1, 0.973, 0.443, 0.443, 1.0)
            else ui_text("点击下方按钮以游客身份重新进入竞技场", 0.52, "wrap", 1, 0.85, 0.90, 0.96, 1.0) end
            ui_next_bg(0.145, 0.388, 0.922, 0.96, 8)
            ui_button("btn_retry_enter", S.connecting and "正在进入..." or "进入竞技场", 0.58)
        ui_vstack_end()
        ui_root_end()
    elseif S.connecting and not S.logged_in then
        local aw = math.min(300, vw - 32)
        ui_next_bg(0.059, 0.090, 0.165, 0.92, 10)
        ui_root_begin((vw - aw) * 0.5, (vh - 80) * 0.5, aw, "auto", 14, true)
        ui_text("正在连接竞技场...", 0.58, "wrap", 1, 0.220, 0.741, 0.973, 1.0)
        ui_root_end()
    end
end

local function handle_ui_actions()
    if ui_clicked("btn_retry_enter") and not S.connecting then connect_ws() end
    if ui_clicked("btn_mute") then
        S.muted = not S.muted
        if web_is_browser() then web_storage_set(MUTE_KEY, S.muted and "1" or "0") end
    end
    if ui_clicked("btn_joy") then
        if S.touch_detected and not S.force_joystick then S.touch_detected = false
        else S.force_joystick = not S.force_joystick end
    end
    if ui_clicked("btn_split_hud") then send_split() end
    for q = 1, #QUICK_EMOTES do
        if ui_clicked(QUICK_EMOTES[q].id) then send_chat_text(QUICK_EMOTES[q].text) end
    end
    if ui_clicked("btn_chat_send") or ui_activated() == "chat_input" then
        send_chat_text(ui_text_get("chat_input"))
        ui_text_set("chat_input", "")
        ui_focus_clear()
    end
end

local function decay_ui_timers(dt)
    if S.eat_sfx_cd > 0 then S.eat_sfx_cd = S.eat_sfx_cd - dt end
    if S.chat_buzz > 0 then S.chat_buzz = S.chat_buzz - dt end
    if S.world_event_ttl > 0 then S.world_event_ttl = S.world_event_ttl - dt end

    local tsn = TS.n or 0; local kt = 0
    for i = 1, tsn do
        local ttl = (TS["ttl_" .. i] or 0) - dt
        if ttl > 0 then
            kt = kt + 1
            TS["t_" .. kt] = TS["t_" .. i]; TS["k_" .. kt] = TS["k_" .. i]; TS["ttl_" .. kt] = ttl
        end
    end
    TS.n = kt

    local kfn = KF.n or 0; local kk = 0
    for i = 1, kfn do
        local ttl = (KF["ttl_" .. i] or 0) - dt
        if ttl > 0 then
            kk = kk + 1
            KF["t_" .. kk] = KF["t_" .. i]; KF["m_" .. kk] = KF["m_" .. i]; KF["ttl_" .. kk] = ttl
        end
    end
    KF.n = kk
end

local function init_assets()
    window_set_title("FakeFish - 金币球 · 大鱼吃小鱼")
    font_add_fallback("assets/fonts/NotoSansCJKsc-fakefish.otf", 28)

    -- Configure sleek dark glassmorphic UI theme matching v1
    ui_set_theme_metric("corner_radius", 8)
    ui_set_theme_metric("border", 1)
    ui_set_theme_metric("padding", 8)
    ui_set_theme_metric("spacing", 5)
    ui_set_theme_color("panel",   0.059, 0.090, 0.165, 0.78)
    ui_set_theme_color("border",  1.000, 1.000, 1.000, 0.12)
    ui_set_theme_color("button",  0.090, 0.137, 0.235, 0.84)
    ui_set_theme_color("hover",   0.145, 0.227, 0.380, 0.94)
    ui_set_theme_color("pressed", 0.212, 0.345, 0.600, 1.00)
    ui_set_theme_color("field",   0.039, 0.059, 0.110, 0.88)
    ui_set_theme_color("accent",  0.220, 0.741, 0.973, 1.00)

    S.tex_bg = sprite_load("assets/sprites/bg_vignette.png")
    S.tex_bg_wash = sprite_load("assets/sprites/bg_vignette_wash.png")
    S.tex_cell = sprite_load("assets/sprites/cell.png")
    S.tex_cell_spec = sprite_load("assets/sprites/cell_spec.png")
    S.tex_glow = sprite_load("assets/sprites/cell_glow.png")
    S.tex_ring = sprite_load("assets/sprites/ring.png")
    S.tex_dashed_ring = sprite_load("assets/sprites/dashed_ring.png")
    S.tex_coin = sprite_load("assets/sprites/coin.png")
    S.tex_spark = sprite_load("assets/sprites/spark.png")
    S.tex_food = sprite_load("assets/sprites/food.png")
    S.tex_diamond = sprite_load("assets/sprites/diamond.png")
    S.tex_knob = sprite_load("assets/sprites/knob.png")
    S.sfx_ready = pcall(function()
        audio_load_file("eat", "assets/sfx/eat.wav")
        audio_load_file("split", "assets/sfx/split.wav")
        audio_load_file("kill", "assets/sfx/kill.wav")
        audio_load_file("powerup", "assets/sfx/powerup.wav")
        audio_load_file("death", "assets/sfx/death.wav")
    end)
    S.muted = (web_is_browser() and web_storage_has(MUTE_KEY) and web_storage_get(MUTE_KEY) == "1")
end

local function init_state()
    S.ready = true
    S.ws = 0; S.ws_url = ""; S.connecting = false; S.connected = false; S.logged_in = false
    S.show_auth_modal = false; S.auth_error = ""; S.server_kick_reason = ""
    S.guest_name = ""; S.guest_token = ""
    S.local_player_id = -1; S.my_name = ""; S.my_gold = 0; S.has_prev_gold = false; S.prev_my_gold = 0
    S.my_radius = 0; S.my_pos_x = 0; S.my_pos_y = 0; S.online_count = 0
    S.map_w = 2000; S.map_h = 2000; S.cam_x = 1000.0; S.cam_y = 1000.0
    S.zone_ok = false; S.zone_x = 1000.0; S.zone_y = 1000.0; S.zone_r = 1000.0
    S.zone_phase = 1; S.zone_holding = false; S.zone_next_in = 0
    S.match_ok = false; S.match_id = 1; S.match_remain = 0.0; S.match_alive = 0; S.match_state = 1
    S.is_out = false; S.danger_outside = false; S.match_over_visible = false
    S.match_over_title = ""; S.match_over_detail = ""
    S.chat_buzz = 0.0; S.world_event_text = ""; S.world_event_ttl = 0.0
    S.mouse_active = false; S.last_dx = 0.0; S.last_dy = 0.0
    S.move_timer = 0.0; S.rank_timer = 0.0; S.eat_sfx_cd = 0.0
    S.touch_detected = input_is_touch_device(); S.force_joystick = false
    reset_joystick()
    S.joy_base_x = 104.0; S.joy_base_y = 500.0; S.joy_radius = 64.0
    S.split_btn_x = 700.0; S.split_btn_y = 500.0; S.split_btn_r = 48.0
    S.shake_t = 0.0; S.shake_mag = 0.0; S.rng = 1337; S.pt_ow = 0; S.tr_ow = 0
    P.n = 0; F.n = 0; PW.n = 0; LB.n = 0; RK.n = 0; KF.n = 0; TS.n = 0; FT.n = 0; CH.n = 0; FX.n = 0; PT.n = 0; TR.n = 0
    ui_text_set("chat_input", "")
end

function update(dt)
    if S.ready == nil then
        init_assets()
        init_state()
        connect_ws()
    end
    if dt == nil or dt <= 0 or dt > 0.25 then dt = 0.016 end
    local vw = camera_viewport_w()
    local vh = camera_viewport_h()
    if vw <= 0 then vw = 1280 end
    if vh <= 0 then vh = 720 end

    poll_network(dt)
    update_touch_controls(vw, vh)
    update_input(dt, vw, vh)

    local cl, ct = update_camera(dt, vw, vh)
    draw_grid_and_border(cl, ct, vw, vh)
    draw_zone_layer(cl, ct)
    draw_foods_and_powerups(cl, ct, vw, vh)
    draw_cells_and_fx(dt, cl, ct, vw, vh)

    decay_ui_timers(dt)
    ui_begin()
    ui_set_origin(0.0, 0.0)
    if S.logged_in then
        ui_draw_player_hud(vw)
        ui_draw_right_panel(vw)
        ui_draw_bottom_corners(vw, vh)
        ui_draw_feeds_and_chat(vw, vh)
    end
    ui_draw_overlays(vw, vh)
    ui_end()
    handle_ui_actions()
    return 0
end
