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
    if ws_send_json({ type = "split" }) then play_sfx("split", 0.65) end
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

local function handle_snapshot(msg)
    store_foods_and_pws(msg)

    -- Preserve current interpolated positions keyed by "id:cell" in a temporary per-frame table
    local old_x = {}
    local old_y = {}
    local old_n = P.n or 0
    for i = 1, old_n do
        local k = P["k_" .. i]
        if k ~= nil then
            old_x[k] = P["x_" .. i]
            old_y[k] = P["y_" .. i]
        end
    end

    local plist = msg["players"]
    if type(plist) ~= "table" then plist = {} end
    P.n = #plist
    for i = 1, #plist do
        local p = plist[i]
        local pid = tonumber(p["id"]) or 0
        local cell = tonumber(p["cell"]) or 1
        local key = tostring(pid) .. ":" .. tostring(cell)
        local px = tonumber(p["x"]) or 0
        local py = tonumber(p["y"]) or 0
        P["k_" .. i] = key
        P["id_" .. i] = pid
        P["nm_" .. i] = tostring(p["name"] or ("Player_" .. tostring(pid)))
        P["x_" .. i] = old_x[key] or px
        P["y_" .. i] = old_y[key] or py
        P["tx_" .. i] = px
        P["ty_" .. i] = py
        P["g_" .. i] = tonumber(p["gold"]) or 0
        P["r_" .. i] = tonumber(p["r"]) or 20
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
        add_floating_text("+" .. tostring(g) .. " 金币!", ex, ey - er - 12, 0.984, 0.749, 0.141, 0.72)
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

local function update_camera(dt, vw, vh)
    local lerp_p = math.min(1.0, 1.0 - math.exp(-18.0 * dt))
    local sx = 0.0; local sy = 0.0; local sn = 0
    local pn = P.n or 0
    for i = 1, pn do
        local cx = P["x_" .. i] or 0
        local cy = P["y_" .. i] or 0
        local tx = P["tx_" .. i] or cx
        local ty = P["ty_" .. i] or cy
        cx = cx + (tx - cx) * lerp_p
        cy = cy + (ty - cy) * lerp_p
        P["x_" .. i] = cx
        P["y_" .. i] = cy
        if P["id_" .. i] == S.local_player_id then
            sx = sx + cx; sy = sy + cy; sn = sn + 1
        end
    end
    if sn > 0 then
        local lerp_c = math.min(1.0, 1.0 - math.exp(-10.0 * dt))
        S.cam_x = S.cam_x + (sx / sn - S.cam_x) * lerp_c
        S.cam_y = S.cam_y + (sy / sn - S.cam_y) * lerp_c
    end
    local cl = S.cam_x - vw * 0.5
    local ct = S.cam_y - vh * 0.5
    camera_set_position(0.0, 0.0)
    return cl, ct
end

local function draw_grid_and_border(cl, ct, vw, vh)
    local grid = 60.0
    local sx = math.floor(cl / grid) * grid
    local ex = cl + vw + grid
    local sy = math.floor(ct / grid) * grid
    local ey = ct + vh + grid
    local gx = sx
    while gx <= ex do draw_line(gx - cl, sy - ct, gx - cl, ey - ct, 1.0, 1.0, 1.0, 0.05); gx = gx + grid end
    local gy = sy
    while gy <= ey do draw_line(sx - cl, gy - ct, ex - cl, gy - ct, 1.0, 1.0, 1.0, 0.05); gy = gy + grid end

    local mw = S.map_w; local mh = S.map_h
    draw_quad(-12 - cl, -12 - ct, mw + 24, 12, 0.937, 0.267, 0.267, 0.16)
    draw_quad(-12 - cl, mh - ct, mw + 24, 12, 0.937, 0.267, 0.267, 0.16)
    draw_quad(-12 - cl, -ct, 12, mh, 0.937, 0.267, 0.267, 0.16)
    draw_quad(mw - cl, -ct, 12, mh, 0.937, 0.267, 0.267, 0.16)
    draw_rect_outline(-cl, -ct, mw, mh, 0.937, 0.267, 0.267, 0.9)
    draw_rect_outline(-1 - cl, -1 - ct, mw + 2, mh + 2, 0.937, 0.267, 0.267, 0.6)
end

local function draw_zone_layer(cl, ct)
    if not S.zone_ok then return end
    local zx = S.zone_x - cl; local zy = S.zone_y - ct; local zr = S.zone_r
    local pad = 4000.0
    draw_quad(zx - pad, zy - pad, pad * 2, pad - zr, 0.937, 0.267, 0.267, 0.12)
    draw_quad(zx - pad, zy + zr, pad * 2, pad - zr, 0.937, 0.267, 0.267, 0.12)
    draw_quad(zx - pad, zy - zr, pad - zr, zr * 2, 0.937, 0.267, 0.267, 0.12)
    draw_quad(zx + zr, zy - zr, pad - zr, zr * 2, 0.937, 0.267, 0.267, 0.12)
    if S.zone_holding then
        local pulse = 0.55 + 0.45 * math.sin(time_elapsed() * 4.0)
        draw_circle_outline(zx, zy, zr, 96, 0.937, 0.267, 0.267, pulse)
        draw_circle_outline(zx, zy, zr + 2.0, 96, 0.937, 0.267, 0.267, pulse * 0.7)
    else
        draw_circle_outline(zx, zy, zr, 96, 0.376, 0.647, 0.980, 0.92)
        draw_circle_outline(zx, zy, zr + 2.0, 96, 0.376, 0.647, 0.980, 0.55)
    end
end

local function draw_foods_and_powerups(cl, ct, vw, vh)
    local fn = F.n or 0
    for i = 1, fn do
        local fx = F["x_" .. i] or 0; local fy = F["y_" .. i] or 0
        if fx >= cl - 24 and fx <= cl + vw + 24 and fy >= ct - 24 and fy <= ct + vh + 24 then
            sprite_draw_tinted(S.tex_food, fx - cl - 10, fy - ct - 10, 20, 20, 1.0, 1.0, 1.0, 1.0)
        end
    end
    local angle = time_elapsed() * 1.65
    local pwn = PW.n or 0
    for i = 1, pwn do
        local px = PW["x_" .. i] or 0; local py = PW["y_" .. i] or 0
        if px >= cl - 40 and px <= cl + vw + 40 and py >= ct - 40 and py <= ct + vh + 40 then
            local tag, _, cr, cg, cb = fx_meta(PW["k_" .. i])
            local spx = px - cl; local spy = py - ct
            sprite_draw_rotated_tinted(S.tex_diamond, 0, 0, 64, 64, spx - 18, spy - 18, 36, 36, angle, 0.5, 0.5, cr, cg, cb, 1.0)
            local tw = text_width(tag, 0.55)
            draw_text_outline(tag, spx - tw * 0.5, spy - 8, 0.55, 1.5, 0, 0, 0, 0.9, cr, cg, cb, 1.0)
        end
    end
end

local function draw_cell_idx(idx, cl, ct)
    local pid = P["id_" .. idx] or 0
    local cx = (P["x_" .. idx] or 0) - cl
    local cy = (P["y_" .. idx] or 0) - ct
    local r = P["r_" .. idx] or 20
    local g = P["g_" .. idx] or 0
    local nm = P["nm_" .. idx] or ""
    local bot = (P["b_" .. idx] == true)
    local fx = P["fx_" .. idx] or ""
    local col = get_player_color(pid)

    sprite_draw_tinted(S.tex_cell, cx - r, cy - r, r * 2, r * 2, col[1], col[2], col[3], 1.0)
    if pid == S.local_player_id then
        local rr = r + 2.5
        sprite_draw_tinted(S.tex_ring, cx - rr, cy - rr, rr * 2, rr * 2, 1.0, 1.0, 1.0, 0.95)
    end
    if fx ~= "" then
        local _, _, fr, fg, fb = fx_meta(fx)
        local ar = r + 8.0
        sprite_draw_tinted(S.tex_ring, cx - ar, cy - ar, ar * 2, ar * 2, fr, fg, fb, 0.85)
    end
    local label = bot and ("[BOT] " .. nm) or nm
    local ns = math.max(0.45, math.min(0.68, r * 0.018))
    draw_text_outline(label, cx - text_width(label, ns) * 0.5, cy - r - 22, ns, 1.5, 0, 0, 0, 0.85, 1, 1, 1, 1)
    local gtxt = tostring(math.floor(g))
    local gs = math.max(0.42, math.min(0.64, r * 0.016))
    draw_text_outline(gtxt, cx - text_width(gtxt, gs) * 0.5, cy - 8, gs, 1.5, 0, 0, 0, 0.85, 0.984, 0.749, 0.141, 1)
end

local function draw_cells_and_fx(dt, cl, ct, vw, vh)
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
    for i = 1, pn do draw_cell_idx(order[i], cl, ct) end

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
            draw_text_outline(txt, x - text_width(txt, sc) * 0.5, y, sc, 1.5, 0, 0, 0, a * 0.8, r, g, b, a)
        end
    end
    FT.n = keep

    if S.danger_outside then
        local a = 0.22 + 0.10 * math.sin(time_elapsed() * 6.0)
        local edge = 36.0
        draw_quad(0, 0, vw, edge, 0.937, 0.15, 0.15, a)
        draw_quad(0, vh - edge, vw, edge, 0.937, 0.15, 0.15, a)
        draw_quad(0, edge, edge, vh - edge * 2, 0.937, 0.15, 0.15, a)
        draw_quad(vw - edge, edge, edge, vh - edge * 2, 0.937, 0.15, 0.15, a)
    end

    if (S.touch_detected or S.force_joystick) and S.logged_in then
        local jcx = S.joy_base_x; local jcy = S.joy_base_y; local jr = S.joy_radius
        sprite_draw_tinted(S.tex_ring, jcx - jr, jcy - jr, jr * 2, jr * 2, 0.85, 0.92, 1.0, 0.45)
        sprite_draw_tinted(S.tex_knob, jcx + S.joy_knob_x - 26, jcy + S.joy_knob_y - 26, 52, 52, 0.22, 0.74, 0.97, 0.85)
        local scx = S.split_btn_x; local scy = S.split_btn_y; local sr = S.split_btn_r
        sprite_draw_tinted(S.tex_cell, scx - sr, scy - sr, sr * 2, sr * 2, 0.22, 0.74, 0.97, 0.35)
        sprite_draw_tinted(S.tex_ring, scx - sr, scy - sr, sr * 2, sr * 2, 0.38, 0.82, 1.0, 0.80)
        draw_text_outline("分裂", scx - text_width("分裂", 0.62) * 0.5, scy - 10, 0.62, 1.5, 0, 0, 0, 0.85, 1, 1, 1, 0.95)
    end
end

local function ui_draw_player_hud(vw)
    ui_root_begin(14, 14, math.min(360, vw - 24), "auto", 10, true)
    ui_panel(0.09, 0.14, 0.24, 0.88)
    ui_vstack(4, 0, "stretch")
        ui_text("玩家: " .. tostring(S.my_name) .. "  |  在线: " .. tostring(S.online_count), 0.56, "ellipsis", 0, 0.95, 0.97, 1.0, 1.0)
        ui_text("金币: " .. tostring(math.floor(S.my_gold)) .. "  |  体型: " .. tostring(S.my_radius) .. "  |  坐标: (" .. tostring(S.my_pos_x) .. ", " .. tostring(S.my_pos_y) .. ")", 0.52, "ellipsis", 0, 0.984, 0.749, 0.141, 1.0)
        ui_hstack(8, 0, "center")
            ui_button("btn_mute", S.muted and "音效:关" or "音效:开", 0.48)
            ui_button("btn_joy", (S.touch_detected or S.force_joystick) and "摇杆:开" or "摇杆:关", 0.48)
            ui_button("btn_split_hud", "分裂(Space)", 0.48)
        ui_hstack_end()
    ui_vstack_end()
    ui_root_end()
end

local function ui_draw_right_panel(vw)
    local rw = math.min(256, vw * 0.32)
    ui_root_begin(vw - rw - 14, 14, rw, "auto", 10, true)
    ui_panel(0.09, 0.14, 0.24, 0.88)
    ui_vstack(4, 0, "stretch")
        if S.match_ok then
            local rem = math.max(0, math.ceil(S.match_remain))
            local md = (S.match_state == 2) and ("下一局 " .. tostring(rem) .. "s")
                or (rem <= 0 and ("最后决战 · 存活 " .. tostring(S.match_alive)) or ("剩余 " .. tostring(rem) .. "s · 存活 " .. tostring(S.match_alive)))
            ui_text("第 " .. tostring(S.match_id) .. " 局 · " .. md, 0.54, "ellipsis", 0, 0.38, 0.82, 1.0, 1.0)
        end
        if S.zone_ok then
            local zact = S.zone_holding and "最终收缩保持中" or ("下次收缩 " .. tostring(S.zone_next_in) .. "s")
            local zr = S.zone_holding and 0.98 or 0.65
            local zg = S.zone_holding and 0.45 or 0.82
            local zb = S.zone_holding and 0.45 or 1.0
            ui_text("安全区 第" .. tostring(S.zone_phase) .. "阶段 · " .. zact, 0.48, "ellipsis", 0, zr, zg, zb, 1.0)
        end
        ui_text("★ 实时排行", 0.54, "ellipsis", 0, 0.984, 0.749, 0.141, 1.0)
        local lbn = LB.n or 0
        for idx = 1, lbn do
            local line = tostring(idx) .. ". " .. (LB["b_" .. idx] and "[BOT] " or "") .. tostring(LB["nm_" .. idx]) .. "  " .. tostring(math.floor(LB["g_" .. idx] or 0))
            if LB["id_" .. idx] == S.local_player_id then ui_text(line, 0.48, "ellipsis", 0, 0.22, 0.74, 0.97, 1.0)
            else ui_text(line, 0.48, "ellipsis", 0, 0.88, 0.92, 0.96, 1.0) end
        end
        local rkn = RK.n or 0
        if rkn > 0 then
            ui_text("◆ 历史最佳", 0.52, "ellipsis", 0, 0.984, 0.749, 0.141, 1.0)
            local lim = math.min(5, rkn)
            for idx = 1, lim do
                local rn = tostring(RK["nm_" .. idx] or "玩家")
                local rl = tostring(idx) .. ". " .. rn .. "  " .. tostring(RK["g_" .. idx] or 0) .. " / " .. tostring(RK["k_" .. idx] or 0) .. "杀"
                if rn == S.my_name then ui_text(rl, 0.46, "ellipsis", 0, 0.22, 0.74, 0.97, 1.0)
                else ui_text(rl, 0.46, "ellipsis", 0, 0.78, 0.84, 0.90, 1.0) end
            end
        end
    ui_vstack_end()
    ui_root_end()
end

local function ui_draw_feeds_and_chat(vw, vh)
    local cw = math.min(440, vw - 24)
    local cx = (vw - cw) * 0.5
    if S.world_event_ttl > 0 and S.world_event_text ~= "" then
        ui_root_begin(cx, 14, cw, "auto", 8, true)
        ui_panel(0.32, 0.18, 0.04, 0.90)
        ui_text(S.world_event_text, 0.56, "wrap", 1, 1.0, 0.92, 0.55, 1.0)
        ui_root_end()
    end
    local kfn = KF.n or 0
    if kfn > 0 then
        ui_root_begin(cx, (S.world_event_ttl > 0) and 68 or 14, cw, "auto", 6, true)
        ui_panel(0.05, 0.08, 0.14, 0.72)
        ui_vstack(2, 0, "stretch")
            for k = 1, kfn do
                if KF["m_" .. k] then ui_text(KF["t_" .. k], 0.48, "ellipsis", 1, 0.984, 0.749, 0.141, 1.0)
                else ui_text(KF["t_" .. k], 0.48, "ellipsis", 1, 0.90, 0.93, 0.98, 0.95) end
            end
        ui_vstack_end()
        ui_root_end()
    end

    local chat_h = 228
    local chat_y = (S.touch_detected or S.force_joystick) and math.max(120, vh - chat_h - 190) or (vh - chat_h - 14)
    ui_root_begin(14, chat_y, math.min(340, vw - 28), chat_h, 8, true)
    if S.chat_buzz > 0 then ui_panel(0.10, 0.18, 0.30, 0.88) else ui_panel(0.09, 0.14, 0.24, 0.86) end
    ui_vstack(4, 0, "stretch")
        ui_text("世界聊天 (Enter输入 / Esc关闭)", 0.48, "ellipsis", 0, 0.65, 0.78, 0.92, 1.0)
        local chn = CH.n or 0
        local cstart = math.max(1, chn - 5)
        for idx = cstart, chn do
            local ct = tostring(CH["nm_" .. idx] or "") .. ": " .. tostring(CH["tx_" .. idx] or "")
            if CH["m_" .. idx] then ui_text(ct, 0.46, "ellipsis", 0, 0.22, 0.74, 0.97, 1.0)
            else ui_text(ct, 0.46, "ellipsis", 0, 0.92, 0.95, 0.98, 1.0) end
        end
        ui_hstack(4, 0, "center")
            for q = 1, #QUICK_EMOTES do ui_button(QUICK_EMOTES[q].id, QUICK_EMOTES[q].label, 0.44) end
        ui_hstack_end()
        ui_hstack(6, 0, "center")
            ui_text_input("chat_input", 80)
            ui_button("btn_chat_send", "发送", 0.50)
        ui_hstack_end()
    ui_vstack_end()
    ui_root_end()
end

local function ui_draw_overlays(vw, vh)
    local tsn = TS.n or 0
    if tsn > 0 then
        local tw = math.min(420, vw - 24)
        local ty = math.max(80, vh - 38 * tsn - 22)
        ui_root_begin((vw - tw) * 0.5, ty, tw, "auto", 8, true)
        ui_panel(0.05, 0.08, 0.14, 0.86)
        ui_vstack(3, 0, "stretch")
            for k = 1, tsn do
                local kind = TS["k_" .. k]
                local txt = TS["t_" .. k] or ""
                if kind == "success" then ui_text(txt, 0.52, "ellipsis", 1, 0.25, 0.90, 0.62, 1.0)
                elseif kind == "danger" then ui_text(txt, 0.52, "ellipsis", 1, 0.98, 0.42, 0.42, 1.0)
                else ui_text(txt, 0.52, "ellipsis", 1, 0.95, 0.97, 1.0, 1.0) end
            end
        ui_vstack_end()
        ui_root_end()
    end

    if S.match_over_visible and S.logged_in then
        local mw = math.min(380, vw - 32)
        ui_root_begin((vw - mw) * 0.5, (vh - 150) * 0.5, mw, "auto", 16, true)
        ui_panel(0.08, 0.12, 0.22, 0.94)
        ui_vstack(8, 0, "stretch")
            ui_text(S.match_over_title, 0.82, "wrap", 1, 0.984, 0.749, 0.141, 1.0)
            ui_text(S.match_over_detail, 0.60, "wrap", 1, 0.95, 0.97, 1.0, 1.0)
            local ns = S.match_ok and math.max(0, math.ceil(S.match_remain)) or 0
            ui_text("下一局 " .. tostring(ns) .. "s", 0.54, "wrap", 1, 0.38, 0.82, 1.0, 1.0)
        ui_vstack_end()
        ui_root_end()
    end

    if S.show_auth_modal or (not S.logged_in and not S.connecting) then
        local aw = math.min(380, vw - 32)
        ui_root_begin((vw - aw) * 0.5, (vh - 180) * 0.5, aw, "auto", 16, true)
        ui_panel(0.07, 0.11, 0.20, 0.95)
        ui_vstack(10, 0, "stretch")
            ui_text("FakeFish · 金币球竞技场", 0.76, "wrap", 1, 0.984, 0.749, 0.141, 1.0)
            if S.auth_error ~= "" then ui_text(S.auth_error, 0.54, "wrap", 1, 0.98, 0.42, 0.42, 1.0)
            else ui_text("点击下方按钮以游客身份重新进入竞技场", 0.54, "wrap", 1, 0.85, 0.90, 0.96, 1.0) end
            ui_button("btn_retry_enter", S.connecting and "正在进入..." or "进入竞技场", 0.62)
        ui_vstack_end()
        ui_root_end()
    elseif S.connecting and not S.logged_in then
        local aw = math.min(320, vw - 32)
        ui_root_begin((vw - aw) * 0.5, (vh - 90) * 0.5, aw, "auto", 14, true)
        ui_panel(0.07, 0.11, 0.20, 0.90)
        ui_text("正在连接竞技场...", 0.62, "wrap", 1, 0.38, 0.82, 1.0, 1.0)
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
    S.tex_cell = sprite_load("assets/sprites/cell.png")
    S.tex_ring = sprite_load("assets/sprites/ring.png")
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
    P.n = 0; F.n = 0; PW.n = 0; LB.n = 0; RK.n = 0; KF.n = 0; TS.n = 0; FT.n = 0; CH.n = 0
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
    rt_clear(0.059, 0.090, 0.165, 1.0)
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
        ui_draw_feeds_and_chat(vw, vh)
    end
    ui_draw_overlays(vw, vh)
    ui_end()
    handle_ui_actions()
    return 0
end
