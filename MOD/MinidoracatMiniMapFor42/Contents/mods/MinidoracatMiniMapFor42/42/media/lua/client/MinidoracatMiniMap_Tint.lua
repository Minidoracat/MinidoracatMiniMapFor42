-- MinidoracatMiniMap_Tint.lua — 去過的房子在小地圖與世界地圖上替整棟塗色（客戶端；2026-12-24 設計稿
-- minimap-place-tint-1224）。顏色＝狀態（CL.state 的 1..5），資料與判定都在 _Cleared.lua，這裡只畫。
--
-- 一個矩形一個樣式貼圖層（WorldMapStyleV1.java:50 newTextureLayer），由引擎跟底圖一起畫：在街名、圖標底下，
-- 而且只有內容變了才要動（Lua 每幀畫的話成本跟著房子數漲）。單層約 1.2 µs（渲染執行緒），增刪 300 層約 0.2 ms。
-- 地圖本體先畫、Lua prerender 後跑（UIWorldMap.java:152→317），改動下一幀才看得到。
-- 重建時機見 Core.tintUpdate；範圍比視野大半個畫面，平移不會每幀重建。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready and Core.Cleared) or Core.tintUpdate then return end
local CL = Core.Cleared

local T = {
    HIDE = 0.4,                   -- 每格不到這麼多像素就不畫（一棟不到 5 像素）
    FAR_IN = 1.25, FAR_OUT = 1.5, -- 遠檔（只用外框、太小的房子放大到 FAR_SIZE 格）的進出門檻；分開才不會在邊界來回重建
    FAR_SIZE = 14,
    FILL = 0.8,                   -- 房間蓋住外框這麼多就直接用一個矩形
    SHAPE_MS = 3,                 -- 一幀最多花多久算房子的形狀（至少算一棟），沒算完下一幀接著算
    CAP = { mini = 256, world = 1200 }, -- 一張地圖最多幾個矩形
    RING = 32,                    -- 超過上限時一圈多少格（由中央往外留）
    OVER_MS = 250,                -- 超過上限時沿用的範圍小，拖著地圖跑幾乎每步都要換：最快這麼久換一次
    TIP_MS = 300,
    WHITE = "media/white.png",
    HATCH = "media/textures/worldMap/Colorblind Patterns/Pattern_RestaurantsEntertainment.png", -- 原版色弱模式的斜線，4×4 格一個週期
    COLOR = { -- r, g, b, a（每格 2 像素以上時的濃度；拉遠加深，見 T.paint）
        { 255, 238, 120, 115 }, -- 去過
        { 60, 200, 90, 130 },   -- 已清空
        { 60, 200, 90, 200 },   -- 隊友已清空（斜線）
        { 190, 110, 255, 140 }, -- 已刷新
        { 255, 140, 25, 135 },  -- 翻過一部分
    },
    CLEARED = { { 60, 200, 90 }, { 0, 205, 175 } }, -- 選項 TintClearedColor：綠、藍綠
    ids = {},
}

function T.rgba(code)
    local c = T.COLOR[code]
    local k = (code == 2 or code == 3) and T.CLEARED[Core.getComboIndex("TintClearedColor", 1)] or c
    return k[1], k[2], k[3], c[4]
end

-- 圖例與設定預覽的色塊：和地圖上同一個顏色、同一種斜線
Core.tintSwatch = function(el, code, x, y, w, h, a)
    local r, g, b = T.rgba(code)
    if code == 3 then
        el:drawTextureTiled(getTexture(T.HATCH), x, y, w, h, r / 255, g / 255, b / 255, a)
    else
        el:drawRect(x, y, w, h, a, r / 255, g / 255, b / 255)
    end
end

-- 形狀 --------------------------------------------------------------------------------
-- 標記只存外框：在外框裡取九個點查房間索引（IsoMetaGrid.java:258），外框一樣的就是那棟
function T.defOf(m)
    local grid = getWorld():getMetaGrid()
    for k = 4, 12 do -- 從正中間開始
        local i = k % 9
        local def = grid:getBuildingAt(math.floor(m.x + m.w * (i % 3 * 2 + 1) / 6),
            math.floor(m.y + m.h * (math.floor(i / 3) * 2 + 1) / 6), 0)
        if def and def:getX() == m.x and def:getY() == m.y and def:getW() == m.w and def:getH() == m.h then return def end
    end
    return nil
end

-- v 放進由小到大的 t（n 個），已經有就不放；回新的個數
function T.insert(t, n, v)
    local i = n
    while i > 0 and t[i] > v do i = i - 1 end
    if i > 0 and t[i] == v then return n end
    for k = n, i + 1, -1 do t[k + 1] = t[k] end
    t[i + 1] = v
    return n + 1
end

-- 房子的形狀：地面以上的房間蓋住的範圍，拆成幾個不重疊的矩形（L 形、中庭才不會塗到院子）；蓋滿外框 T.FILL
-- 以上就是一個矩形，找不到房子就用標記的外框。{ n = 幾個, { x1, y1, x2, y2 }, … }，算一次記在標記上（m.shape，不存檔）
function T.shape(m)
    local def = T.defOf(m)
    local rooms = def and def:getRooms()
    local rs, n, ys, yn, x2 = {}, 0, {}, 0, m.x
    for i = 0, (rooms and rooms:size() or 0) - 1 do
        local room = rooms:get(i)
        local rects = room:getRects()
        for k = 0, (room:getZ() >= 0 and rects:size() or 0) - 1 do
            local r = rects:get(k)
            local x, y = r:getX(), r:getY()
            local e, j = { x1 = x, y1 = y, x2 = x + r:getW(), y2 = y + r:getH() }, n
            while j > 0 and rs[j].x1 > x do
                rs[j + 1] = rs[j]
                j = j - 1
            end
            rs[j + 1], n = e, n + 1
            yn = T.insert(ys, T.insert(ys, yn, y), e.y2)
            x2 = math.max(x2, e.x2)
        end
    end
    if n == 0 then return { { x1 = m.x, y1 = m.y, x2 = m.x + m.w, y2 = m.y + m.h }, n = 1 } end
    -- 由上往下一條橫帶一條橫帶掃：蓋到這一帶的房間（已依左邊界排好）接成幾段，和上一帶左右相同的那段就接長
    local out, area, open = { n = 0 }, 0, {}
    for j = 1, yn - 1 do
        local y1, y2, below, a, b = ys[j], ys[j + 1], {}, nil, nil
        for i = 1, n + 1 do
            local r = rs[i]
            if not r or r.y1 <= y1 and r.y2 >= y2 then
                if r and b and r.x1 <= b then
                    b = math.max(b, r.x2)
                else
                    if b then
                        local o = open[a]
                        if not (o and o.x2 == b) then
                            o = { x1 = a, y1 = y1, x2 = b }
                            out.n = out.n + 1
                            out[out.n] = o
                        end
                        o.y2 = y2
                        below[a] = o
                        area = area + (b - a) * (y2 - y1)
                    end
                    a, b = r and r.x1, r and r.x2
                end
            end
        end
        open = below
    end
    local x1, y1, y2 = rs[1].x1, ys[1], ys[yn]
    if area >= T.FILL * (x2 - x1) * (y2 - y1) then return { { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }, n = 1 } end
    return out
end

-- 樣式層 ------------------------------------------------------------------------------
-- 每格 s 像素時的縮放值：樣式層的停點用縮放值，每格像素＝2^z×地圖高／40075016（同 _RoadTool.lua）
function T.zoomAt(s, h) return math.log(s * 40075016.68557849 / h) / math.log(2) end

-- 只拆自己的層：由最上面往下對，不是自己的跳過；被別的 MOD 換過順序、對不到的再用 id 找
function T.strip(st, api)
    local n, i = st.n, api:getLayerCount() - 1
    while n > 0 and i >= 0 do
        if api:getLayerByIndex(i) == st.layers[n] then
            api:removeLayerByIndex(i)
            n = n - 1
        end
        i = i - 1
    end
    for k = n, 1, -1 do api:removeLayerById(T.ids[k]) end
    st.n = 0
end
-- 整組拿掉（關掉圖層、底圖重掛之前；之後 Core.tintUpdate 會重新疊上來）
Core.tintClear = function(mapUI)
    local st = mapUI._minidoracatTint
    if not st then return end
    T.strip(st, mapUI.mapAPI:getStyleAPI())
    mapUI._minidoracatTint = nil
end

-- 重建分三步，1 自己一幀、2 和 3 在之後的幀，算到一半的（job）留著下一幀接著算，舊的層照樣畫著：
-- 1) 挑出範圍內的房子（範圍比視野大半個畫面），記下這次的前提
function T.pick(fr, far, color, ghost, h, pn)
    local edge = math.max(fr.vMaxX - fr.vMinX, fr.vMaxY - fr.vMinY)
    local pad = math.max(T.RING, edge * 0.5)
    local job = { rev = CL.rev, far = far, color = color, ghost = ghost, h = h, pn = pn, marks = {}, codes = {}, i = 1,
        edge = edge, pad = pad, x1 = fr.vMinX - pad, y1 = fr.vMinY - pad, x2 = fr.vMaxX + pad, y2 = fr.vMaxY + pad,
        cx = fr.acx, cy = fr.acy, scale = fr.scale, pdist2 = fr.pdist2, ppx = fr.ppx, ppy = fr.ppy }
    job.n, job.slack = CL.inRect(pn, job.x1, job.y1, job.x2, job.y2, job.marks, job.codes, fr)
    return job
end

-- 前提還成立：狀態、顏色、濃度、遠近檔、地圖大小、玩家都沒變，視野還在範圍內；超過上限時拉近了、有顯示距離限制時
-- 走到可能換一批隊友資料的地方，也要重挑
function T.valid(job, fr, far, color, ghost, h, pn)
    if not (job.rev == CL.rev and job.far == far and job.color == color and job.ghost == ghost and job.h == h
        and job.pn == pn and job.pdist2 == fr.pdist2 and fr.vMinX >= job.x1 and fr.vMinY >= job.y1
        and fr.vMaxX <= job.x2 and fr.vMaxY <= job.y2) then return false end
    if job.over and fr.scale > job.scale * 1.25 then return false end
    if not job.slack then return true end
    local dx, dy, slack = fr.ppx - job.ppx, fr.ppy - job.ppy, math.max(job.slack, 1)
    return dx * dx + dy * dy < slack * slack
end

-- 2) 近檔每棟的形狀（算過的記在標記上）；回 true＝全部有了
function T.measure(job)
    local t0 = getTimestampMs()
    while not job.far and job.i <= job.n do
        local m = job.marks[job.i]
        job.i = job.i + 1
        if not m.shape then
            m.shape = T.shape(m)
            if getTimestampMs() - t0 >= T.SHAPE_MS then return false end
        end
    end
    return true
end

-- 3) 整組換掉。超過上限就由中央往外一圈一圈留到滿為止，沿用的範圍縮小，地圖一移動就重新挑；沒畫的 codes 記 false
--（圖例不列）
function T.lay(st, api, job, cap)
    local marks, codes, ring, total, top, left = job.marks, job.codes, {}, 0, 0, cap
    for i = 1, job.n do total = total + (job.far and 1 or marks[i].shape.n) end
    if total > cap then
        local cut, r, layers = job.pad - job.edge * 0.1, 0, {}
        for i = 1, job.n do
            local m = marks[i]
            local d = math.floor(math.max(math.abs(m.x + m.w / 2 - job.cx), math.abs(m.y + m.h / 2 - job.cy)) / T.RING)
            ring[i], layers[d] = d, (layers[d] or 0) + (job.far and 1 or m.shape.n)
        end
        job.over = true
        job.x1, job.y1, job.x2, job.y2 = job.x1 + cut, job.y1 + cut, job.x2 - cut, job.y2 - cut
        while left >= (layers[r] or 0) do
            left = left - (layers[r] or 0)
            r = r + 1
        end
        top = r -- 這一圈放不下全部，只剩 left 個
    end
    T.strip(st, api)
    st.layers = {}
    local h, z, paint = job.h, {}, {}
    z[0], z[1], z[2] = T.zoomAt(T.HIDE, h), T.zoomAt(1, h), T.zoomAt(2, h)
    local function add(code, x1, y1, x2, y2)
        local i, p = st.n + 1, paint[code]
        if not p then
            local r, g, b, a = T.rgba(code)
            -- 拉遠加深：一棟只剩幾個像素時照原本的濃度看不出整座城
            p = { r, g, b, math.floor(math.min(a * 1.6, 235) * job.ghost), math.floor(a * job.ghost) }
            paint[code] = p
        end
        if not T.ids[i] then T.ids[i] = "minidoracat_tint_" .. i end
        local layer = api:newTextureLayer(T.ids[i])
        st.n, st.layers[i] = i, layer
        layer:setMinZoom(z[0])
        layer:setTile(true)
        layer:setBoundsInSquares(x1, y1, x2, y2)
        layer:addFill(z[1], p[1], p[2], p[3], p[4])
        layer:addFill(z[2], p[1], p[2], p[3], p[5])
        layer:addTexture(0, code == 3 and T.HATCH or T.WHITE)
    end
    for i = 1, job.n do
        local m, code = marks[i], codes[i]
        if job.over and ring[i] >= top then
            left = ring[i] == top and left - (job.far and 1 or m.shape.n) or left
            if ring[i] > top or left < 0 then code, codes[i] = false, false end
        end
        if code then
            if job.far then
                local gx, gy = math.max(T.FAR_SIZE - m.w, 0) / 2, math.max(T.FAR_SIZE - m.h, 0) / 2
                add(code, math.floor(m.x - gx), math.floor(m.y - gy), math.ceil(m.x + m.w + gx), math.ceil(m.y + m.h + gy))
            else
                for k = 1, m.shape.n do
                    local r = m.shape[k]
                    add(code, r.x1, r.y1, r.x2, r.y2)
                end
            end
        end
    end
    st.done, st.total, st.at = job, api:getLayerCount(), getTimestampMs()
end

-- 每幀（主檔兩個 prerender wrap）：內容沒變就只有幾個比較（T.valid），樣式層被別人動過也重建
Core.tintUpdate = function(inner)
    local surface = inner == ISWorldMap_instance and "world" or "mini"
    local fr, st, pn = Core.zoneFrame(inner), inner._minidoracatTint, inner.playerNum or 0
    local mask = Core.cleanMask and Core.cleanMask(inner)
    if fr.poiBlocked or not Core.layerOn("tint", surface) or mask and mask.tint then
        if st then Core.tintClear(inner) end
        return
    end
    if not st then
        st = { n = 0, seen = {} } -- done＝疊在樣式上的那次、job＝正在算的
        inner._minidoracatTint = st
    end
    st.shown = fr.scale >= T.HIDE -- 更遠時層還在，引擎靠 minZoom 跳過
    if not st.shown then return end
    local done, api = st.done, inner.mapAPI:getStyleAPI()
    local far = fr.scale < (done and done.far and T.FAR_OUT or T.FAR_IN)
    local color, ghost = Core.getComboIndex("TintClearedColor", 1), 1
    if surface == "mini" and Core.isGhost() and inner.parent and inner.parent.inner == inner then
        ghost = Core.ghostMapAlpha()
    end
    local h = inner.height
    if not (done and T.valid(done, fr, far, color, ghost, h, pn) and api:getLayerCount() == st.total)
        and not (done and done.over and getTimestampMs() - st.at < T.OVER_MS) then
        if not (st.job and T.valid(st.job, fr, far, color, ghost, h, pn)) then
            st.job = T.pick(fr, far, color, ghost, h, pn)
        elseif T.measure(st.job) then
            T.lay(st, api, st.job, T.CAP[surface])
            st.job, done, st.seenAt = nil, st.job, nil
        end
    end
    -- 圖例只列畫面裡真的有的顏色
    local now = getTimestampMs()
    if surface == "world" and now >= (st.seenAt or 0) then
        st.seenAt = now + 250
        for c = 1, 5 do st.seen[c] = nil end
        for i = 1, done and done.n or 0 do
            local m, code = done.marks[i], done.codes[i]
            if code and m.x < fr.vMaxX and m.x + m.w > fr.vMinX and m.y < fr.vMaxY and m.y + m.h > fr.vMinY then
                st.seen[code] = true
            end
        end
    end
end

-- 這張地圖這一刻有沒有在上色（圖標改用色塊表示去過、區塊讓出顏色、右鍵選單列出一般房子）
Core.tintShown = function(inner)
    local st = inner._minidoracatTint
    return st ~= nil and st.shown == true
end

-- 指標停在有標記的房子上（沒壓在圖標上時，_Zones.lua drawZoneIcons）：停 TIP_MS 才出提示，進度每半秒更新
Core.tintTip = function(inner, hx, hy)
    local st, api, pn, now = inner._minidoracatTint, inner.mapAPI, inner.playerNum or 0, getTimestampMs()
    local x, y, fr = api:uiToWorldX(hx, hy), api:uiToWorldY(hx, hy), Core.zoneFrame(inner)
    local m = CL.at(pn, x, y, fr)
    if m ~= st.hover then st.hover, st.hoverAt, st.tipAt = m, now, nil end
    if not m or now - st.hoverAt < T.TIP_MS then return nil end
    if not st.tipAt or now - st.tipAt >= 500 then
        st.tip, st.tipAt = CL.UI.markText(pn, m, x, y, fr), now
    end
    return st.tip
end
