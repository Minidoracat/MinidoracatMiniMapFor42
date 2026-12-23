-- 房子上色離線測試（_Tint.lua 整檔）：房子形狀拆矩形、挑選與上限、重建時機、清層、顏色與提示。
-- 用法：lua scripts/test_tint.lua
local LUA = "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/"

local assertions, failures = 0, 0
local function check(ok, label)
    assertions = assertions + 1
    if not ok then
        failures = failures + 1
        print("FAIL " .. label)
    end
end
local function eq(got, want, label) check(got == want, label .. "（得 " .. tostring(got) .. "，應為 " .. tostring(want) .. "）") end

-- 樁 ----------------------------------------------------------------------------------
local nowMs = 1000
function getTimestampMs() return nowMs end
function getTexture(path) return path end

local defs = {}
local shapeMs = 0 -- 每查一次房子推進的時間
local function building(x, y, w, h, rooms) -- rooms＝{ { x, y, w, h, z }, … }（相對左上角）
    local list = {}
    for i, r in ipairs(rooms) do
        local rect = { getX = function() return x + r[1] end, getY = function() return y + r[2] end,
            getW = function() return r[3] end, getH = function() return r[4] end }
        list[i] = { getZ = function() return r[5] or 0 end,
            getRects = function() return { size = function() return 1 end, get = function() return rect end } end }
    end
    local d = { getX = function() return x end, getY = function() return y end,
        getW = function() return w end, getH = function() return h end,
        getRooms = function() return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end }
    defs[#defs + 1] = { x, y, w, h, d }
    return d
end
function getWorld()
    return { getMetaGrid = function()
        return { getBuildingAt = function(_, x, y)
            for _, d in ipairs(defs) do
                if x >= d[1] and x < d[1] + d[3] and y >= d[2] and y < d[2] + d[4] then
                    nowMs = nowMs + shapeMs
                    return d[5]
                end
            end
        end }
    end }
end

local marks, queries = {}, 0
local CL = { rev = 1, UI = { markText = function(pn, m, x, y) return "tip " .. m.x end } }
local function mark(x, y, w, h, code)
    local m = { x = x, y = y, w = w, h = h, code = code }
    marks[#marks + 1] = m
    return m
end
-- 有顯示距離限制時：隊友的（m.team）太遠不算；回是否太遠、離界線幾格（真的規則在 _Cleared.lua，由 test_cleared.lua 驗）
local function beyond(fr, m)
    if not (m.team and fr.pdist2) then return false, nil end
    local d = math.sqrt((m.x + m.w / 2 - fr.ppx) ^ 2 + (m.y + m.h / 2 - fr.ppy) ^ 2)
    return d > math.sqrt(fr.pdist2), math.abs(d - math.sqrt(fr.pdist2))
end
function CL.inRect(pn, x1, y1, x2, y2, out, codes, fr)
    queries = queries + 1
    local n, slack = 0, nil
    for _, m in ipairs(marks) do
        if m.x < x2 and m.x + m.w > x1 and m.y < y2 and m.y + m.h > y1 then
            local far, gap = beyond(fr, m)
            if gap then slack = math.min(slack or gap, gap) end
            if not far then
                n = n + 1
                out[n], codes[n] = m, m.code
            end
        end
    end
    return n, slack
end
function CL.at(pn, x, y, fr)
    for _, m in ipairs(marks) do
        if x >= m.x and x < m.x + m.w and y >= m.y and y < m.y + m.h and not beyond(fr, m) then return m end
    end
end

local on, color, ghost, frame = true, 1, nil, nil
MinidoracatMiniMapCore = { ready = true, Cleared = CL,
    zoneFrame = function() return frame end,
    layerOn = function(id) return id == "tint" and on end,
    getComboIndex = function(id, d) return id == "TintClearedColor" and color or d end,
    isGhost = function() return ghost ~= nil end,
    ghostMapAlpha = function() return ghost end }
local Core = MinidoracatMiniMapCore

-- 樣式層：順序由下往上；別人的層也在同一張清單。同引擎，新增時回的和依序號拿到的是同一個物件
local function layerOf(id) return { id = id, getId = function() return id end } end
local function styleOf()
    local S = { list = { layerOf("forest"), layerOf("paper") } }
    function S:getLayerCount() return #self.list end
    function S:getLayerByIndex(i) return self.list[i + 1] end
    function S:indexOfLayer(id)
        for i, l in ipairs(self.list) do if l.id == id then return i - 1 end end
        return -1
    end
    function S:removeLayerByIndex(i) table.remove(self.list, i + 1) end
    function S:removeLayerById(id)
        local i = self:indexOfLayer(id)
        if i >= 0 then table.remove(self.list, i + 1) end
    end
    function S:newTextureLayer(id)
        assert(self:indexOfLayer(id) == -1, "同名的層加了兩次：" .. id)
        local l = layerOf(id)
        l.fills = {}
        self.list[#self.list + 1] = l
        function l:setMinZoom(z) self.minZoom = z end
        function l:setTile(v) self.tile = v end
        function l:setBoundsInSquares(a, b, c, d) self.box = { a, b, c, d } end
        function l:addFill(z, r, g, b, a) self.fills[#self.fills + 1] = { z = z, r = r, g = g, b = b, a = a } end
        function l:addTexture(z, path) self.texture = path end
        return l
    end
    function S:own()
        local t = {}
        for _, l in ipairs(self.list) do if l.id:find("^minidoracat_tint_") then t[#t + 1] = l end end
        return t
    end
    return S
end
local function mapOf(world)
    local style = styleOf()
    local inner = { height = 400, playerNum = 0, style = style }
    inner.parent = { inner = inner }
    inner.mapAPI = { getStyleAPI = function() return style end,
        uiToWorldX = function(_, x) return x end, uiToWorldY = function(_, _, y) return y end }
    ISWorldMap_instance = world and inner or nil
    return inner
end
-- 視野：中心 (cx, cy)、每格 scale 像素、400×400 的地圖
local function view(cx, cy, scale)
    local half = 200 / scale
    frame = { vMinX = cx - half, vMinY = cy - half, vMaxX = cx + half, vMaxY = cy + half, acx = cx, acy = cy,
        scale = scale, ppx = cx, ppy = cy }
    return frame
end
local function boxes(style)
    local t = {}
    for i, l in ipairs(style:own()) do t[i] = table.concat(l.box, ",") end
    return table.concat(t, " ")
end

dofile(LUA .. "MinidoracatMiniMap_Tint.lua")
-- 挑房子一幀、重疊在下一幀：下面看的都是跑完兩幀的樣子，要看中間那幀才用 oneFrame
local oneFrame = Core.tintUpdate
function Core.tintUpdate(inner)
    oneFrame(inner)
    oneFrame(inner)
end

-- S 形狀 ------------------------------------------------------------------------------
local function shapeOf(x, y, w, h, rooms) -- 畫在每格 2 像素的小地圖上，回各矩形（相對左上角）
    marks, defs = { }, {}
    if rooms then building(x, y, w, h, rooms) end
    mark(x, y, w, h, 1)
    CL.rev = CL.rev + 1
    view(x + w / 2, y + h / 2, 2)
    local inner = mapOf(false)
    Core.tintUpdate(inner)
    local out = {}
    for i, l in ipairs(inner.style:own()) do
        out[i] = { l.box[1] - x, l.box[2] - y, l.box[3] - x, l.box[4] - y }
    end
    return out
end
local function text(list)
    local t = {}
    for i, r in ipairs(list) do t[i] = table.concat(r, ",") end
    return table.concat(t, " ")
end
eq(text(shapeOf(100, 100, 20, 20, { { 0, 0, 20, 8 }, { 0, 8, 8, 6 }, { 0, 14, 8, 6 } })), "0,0,20,8 0,8,8,20",
    "S1 L 形拆成兩塊（上下同寬的房間接成一塊）")
eq(text(shapeOf(100, 100, 20, 20, { { 0, 0, 20, 4 }, { 0, 4, 4, 12 }, { 16, 4, 4, 12 }, { 0, 16, 20, 4 } })),
    "0,0,20,4 0,4,4,16 16,4,20,16 0,16,20,20", "S2 有中庭：院子不塗")
eq(text(shapeOf(100, 100, 20, 20, { { 0, 0, 10, 20 }, { 10, 0, 10, 19 } })), "0,0,20,20", "S3 幾乎蓋滿：一個矩形")
eq(text(shapeOf(100, 100, 20, 20, { { 0, 0, 20, 20, -1 }, { 0, 0, 10, 10 }, { 2, 2, 5, 5, 1 } })), "0,0,10,10", "S4 地下室不算、樓上照算")
eq(text(shapeOf(100, 100, 20, 20, { { 0, 0, 20, 20, -1 } })), "0,0,20,20", "S5 只有地下室：用外框")
eq(text(shapeOf(100, 100, 20, 20, nil)), "0,0,20,20", "S6 找不到那棟（地圖換了）：用外框")
defs = {}
building(98, 98, 30, 30, { { 0, 0, 3, 3 } })
marks = {}
mark(100, 100, 20, 20, 1)
CL.rev = CL.rev + 1
view(110, 110, 2)
do
    local inner = mapOf(false)
    Core.tintUpdate(inner)
    eq(boxes(inner.style), "100,100,120,120", "S7 同一處但外框不同的房子：不是它，用外框")
end
do -- 亂數：拆出來的矩形不重疊，範圍和房間的聯集一樣（蓋滿 0.8 以上才是一整塊）
    local seed, bad = 11, 0
    local function rnd(n)
        seed = (seed * 1103515245 + 12345) % 2147483648
        return seed % n
    end
    for _ = 1, 300 do
        local rooms, want, x1, y1, x2, y2 = {}, {}, 99, 99, 0, 0
        for i = 1, 1 + rnd(8) do
            local x, y = rnd(20), rnd(20)
            local w, h = 1 + rnd(24 - x), 1 + rnd(24 - y)
            rooms[i] = { x, y, w, h, rnd(3) }
            x1, y1, x2, y2 = math.min(x1, x), math.min(y1, y), math.max(x2, x + w), math.max(y2, y + h)
            for a = x, x + w - 1 do for b = y, y + h - 1 do want[a * 100 + b] = true end end
        end
        local got, dup, area = {}, false, 0
        local list = shapeOf(500, 500, 24, 24, rooms)
        for _, r in ipairs(list) do
            for a = r[1], r[3] - 1 do for b = r[2], r[4] - 1 do
                dup = dup or got[a * 100 + b]
                got[a * 100 + b] = true
            end end
        end
        for _ in pairs(want) do area = area + 1 end
        local same = true
        if area >= 0.8 * (x2 - x1) * (y2 - y1) then
            same = #list == 1 and text(list) == table.concat({ x1, y1, x2, y2 }, ",")
        else
            for k in pairs(want) do same = same and got[k] end
            for k in pairs(got) do same = same and want[k] end
        end
        if dup or not same then bad = bad + 1 end
    end
    eq(bad, 0, "S8 300 棟亂數房子：矩形不重疊、和房間的範圍一致")
end

-- B 重建、顏色、上限 --------------------------------------------------------------------
marks, defs = {}, {}
building(100, 100, 20, 20, { { 0, 0, 20, 8 }, { 0, 8, 8, 12 } })
local a, b = mark(100, 100, 20, 20, 2), mark(150, 100, 10, 10, 3)
CL.rev = CL.rev + 1
view(110, 110, 2)
local mini = mapOf(false)
local S = mini.style
check(not Core.tintShown(mini), "B0 還沒畫過：沒在上色")
Core.tintUpdate(mini)
local own = S:own()
check(#own == 3 and Core.tintShown(mini) and S.list[1].id == "forest" and S.list[2].id == "paper", "B1 兩棟三層，疊在最上面")
local z = own[1].fills
check(own[1].tile and own[1].texture == "media/white.png" and z[1].r == 60 and z[1].g == 200 and z[1].b == 90
    and z[2].a == 130 and z[1].a == 208 and z[1].z < z[2].z and own[1].minZoom < z[1].z, "B2 已清空：綠色、拉遠加深、太遠由引擎跳過")
check(own[3].texture:find("Pattern", 1, true) and own[3].fills[2].a == 200 and own[3].fills[1].a == 235, "B3 隊友已清空：同色斜線")
local q = queries
Core.tintUpdate(mini)
view(160, 110, 2) -- 移動 50 格：還在多排的範圍裡
Core.tintUpdate(mini)
eq(queries, q, "B4 沒變、小幅平移：不重建")
view(400, 110, 2)
Core.tintUpdate(mini)
check(queries == q + 1 and #S:own() == 0, "B5 移出範圍才重挑")
view(110, 110, 2)
Core.tintUpdate(mini)
a.code = 5
CL.rev = CL.rev + 1
q = queries
oneFrame(mini)
check(queries == q + 1 and S:own()[1].fills[1].r == 60, "B5b 挑房子那一幀：舊的照樣畫著")
oneFrame(mini)
eq(queries, q + 1, "B5c 下一幀換上、不再挑一次")
check(S:own()[1].fills[1].r == 255 and S:own()[1].fills[1].g == 140 and #S:own() == 3, "B6 狀態變了：換顏色")
color = 2
a.code = 2
CL.rev = CL.rev + 1
Core.tintUpdate(mini)
check(S:own()[1].fills[1].b == 175 and S:own()[3].fills[1].b == 175, "B7 藍綠選項：自己和隊友的已清空一起換")
color, ghost = 1, 0.5
Core.tintUpdate(mini)
eq(S:own()[1].fills[2].a, 65, "B8 穿透：濃度跟著地圖變淡")
ghost = nil
Core.tintUpdate(mini)
-- 遠近檔
view(110, 110, 1.2)
Core.tintUpdate(mini)
eq(boxes(S), "100,100,120,120 148,98,162,112", "B9 遠檔：一棟一個外框，太小的放大到 14 格")
view(110, 110, 1.4)
q = queries
Core.tintUpdate(mini)
eq(queries, q, "B10 遠檔拉近一點（1.4）：還不換")
view(110, 110, 1.6)
Core.tintUpdate(mini)
eq(#S:own(), 3, "B11 到 1.6 換回照形狀畫")
view(110, 110, 1.3)
q = queries
Core.tintUpdate(mini)
eq(queries, q, "B12 近檔拉遠一點（1.3）：還不換")
view(110, 110, 0.3)
Core.tintUpdate(mini)
check(#S:own() == 3 and not Core.tintShown(mini) and queries == q, "B13 太遠：層留著、算沒有在上色")
view(110, 110, 2)
Core.tintUpdate(mini)
-- 別人動過樣式層
S.list[#S.list + 1] = layerOf("foreign")
Core.tintUpdate(mini)
check(#S:own() == 3 and S.list[#S.list].id == "minidoracat_tint_3" and S:indexOfLayer("foreign") == 2, "B14 別人疊了一層：重排到最上面、不動別人的")
table.insert(S.list, #S.list, layerOf("between"))
CL.rev = CL.rev + 1
Core.tintUpdate(mini)
check(#S:own() == 3 and S:indexOfLayer("between") >= 0, "B15 中間被插了一層：照樣拆得乾淨")
local top = #S.list
S.list[top], S.list[top - 2] = S.list[top - 2], S.list[top]
CL.rev = CL.rev + 1
Core.tintUpdate(mini) -- 沒拆乾淨的話，加同名的層會被樁擋下
check(#S:own() == 3 and #S.list == top, "B15b 自己的層被換了順序：照樣拆得乾淨")
-- 關掉
on = false
Core.tintUpdate(mini)
check(#S:own() == 0 and #S.list == 4 and not Core.tintShown(mini), "B16 圖層關掉：自己的全收走")
on = true
frame.poiBlocked = true
Core.tintUpdate(mini)
eq(#S:own(), 0, "B17 伺服器不開放資源點圖層：不上色")
view(110, 110, 2)
Core.cleanMask = function() return { tint = true } end
Core.tintUpdate(mini)
eq(#S:own(), 0, "B18 乾淨地圖模式藏著：不上色")
Core.cleanMask = nil
Core.tintUpdate(mini)
Core.tintClear(mini)
check(#S:own() == 0 and mini._minidoracatTint == nil, "B19 底圖重掛前整組收走")

-- 上限：超過就由中央往外留
marks, defs = {}, {}
for i = 0, 29 do for j = 0, 19 do mark(i * 20, j * 20, 10, 10, 1) end end
view(300, 200, 2)
CL.rev = CL.rev + 1
Core.tintUpdate(mini)
local n, far, near = #S:own(), 0, 0
for _, m in ipairs(marks) do
    local d = math.max(math.abs(m.x + 5 - 300), math.abs(m.y + 5 - 200))
    if d < 32 then near = near + 1 end
end
local kept = {}
for _, l in ipairs(S:own()) do kept[table.concat(l.box, ",")] = true end
for _, m in ipairs(marks) do
    if math.max(math.abs(m.x + 5 - 300), math.abs(m.y + 5 - 200)) < 32
        and not kept[table.concat({ m.x, m.y, m.x + 10, m.y + 10 }, ",")] then far = far + 1 end
end
check(n > 100 and n <= 256 and near > 0 and far == 0, "B20 超過 256 個：不超過上限、中央的都在（畫了 " .. n .. "）")
q = queries
view(345, 200, 2)
nowMs = nowMs + 249
Core.tintUpdate(mini)
eq(queries, q, "B21 超過上限時：剛換過不到 0.25 秒，先沿用")
nowMs = nowMs + 1
Core.tintUpdate(mini)
eq(queries, q + 1, "B21a 滿 0.25 秒：移動 45 格就重挑")
nowMs = nowMs + 250
view(345, 200, 2.4)
Core.tintUpdate(mini)
eq(queries, q + 1, "B21b 拉近一點（1.2 倍）：沿用")
view(345, 200, 2.6)
Core.tintUpdate(mini)
eq(queries, q + 2, "B21c 拉近到 1.3 倍：重挑，看得到的範圍小了、原本省略的補得回來")
-- 最密的地方：正中央那一圈就超過上限，也要留到滿、不能一棟都不畫
marks = {}
for i = 0, 19 do for j = 0, 19 do mark(300 + i * 3, 200 + j * 3, 3, 3, 1) end end
view(330, 230, 2)
CL.rev, nowMs = CL.rev + 1, nowMs + 250
Core.tintUpdate(mini)
eq(#S:own(), 256, "B21d 400 棟擠在中央 60 格內：畫滿 256 個")
Core.tintClear(mini)

-- 形狀沒算完：先不換、下一幀接著算
marks, defs = {}, {}
mark(100, 100, 20, 20, 1)
CL.rev = CL.rev + 1
view(150, 110, 2)
Core.tintUpdate(mini)
for i = 1, 5 do
    building(100 + i * 25, 100, 20, 20, { { 0, 0, 20, 8 }, { 0, 8, 8, 12 } })
    mark(100 + i * 25, 100, 20, 20, 1)
end
shapeMs = 1
CL.rev = CL.rev + 1
Core.tintUpdate(mini)
check(#S:own() == 1, "B22 一幀的時間用完：舊的照樣留著")
Core.tintUpdate(mini)
eq(#S:own(), 11, "B23 接著算完才整組換上")
-- 一棟就超過一幀的時間（很慢的電腦）：每幀還是算完一棟，不會永遠畫不出來
for i = 1, 4 do
    building(100 + i * 25, 130, 20, 20, { { 0, 0, 20, 8 }, { 0, 8, 8, 12 } })
    mark(100 + i * 25, 130, 20, 20, 1)
end
shapeMs = 5
CL.rev = CL.rev + 1
for _ = 1, 5 do
    oneFrame(mini)
    eq(#S:own(), 11, "B23b 還沒算完：舊的留著")
end
oneFrame(mini)
eq(#S:own(), 19, "B23c 挑完之後一幀一棟、第六幀換上")
shapeMs = 0

-- 伺服器限制顯示距離：隊友的太遠不畫，自己的照畫；走到會換一批的地方才重挑
marks, defs = {}, {}
mark(100, 100, 10, 10, 2)
mark(180, 100, 10, 10, 3).team = true
view(105, 105, 2)
frame.pdist2 = 40 * 40
CL.rev = CL.rev + 1
Core.tintUpdate(mini)
eq(boxes(S), "100,100,110,110", "B24 隊友的太遠：不畫")
q = queries
frame.ppx = 135
Core.tintUpdate(mini)
eq(queries, q, "B24b 還差 40 格才進得了範圍，走了 30 格：不重挑")
frame.ppx = 150
Core.tintUpdate(mini)
eq(boxes(S), "100,100,110,110 180,100,190,110", "B25 走近了：畫出來")
frame.ppx = 140
Core.tintUpdate(mini)
eq(#S:own(), 1, "B25b 又走遠：收掉")
frame.ppx = 150
Core.tintUpdate(mini)

-- 提示：停住才出、隊友太遠的不說、換一棟重新等
eq(Core.tintTip(mini, 105, 105), nil, "T1 剛移上去：沒有")
nowMs = nowMs + 301
eq(Core.tintTip(mini, 106, 105), "tip 100", "T2 停 0.3 秒：出提示")
eq(Core.tintTip(mini, 185, 105), nil, "T3 換一棟：重新等")
nowMs = nowMs + 301
eq(Core.tintTip(mini, 185, 105), "tip 180", "T4 隊友的在距離內：有提示")
frame.ppx = 0
nowMs = nowMs + 501
eq(Core.tintTip(mini, 185, 105), nil, "T5 隊友的太遠：不說")
eq(Core.tintTip(mini, 300, 300), nil, "T6 空地：沒有")
Core.tintClear(mini)

-- 世界地圖：圖例只列畫面裡有的顏色；不吃穿透
marks, defs = {}, {}
mark(100, 100, 10, 10, 2)
mark(140, 100, 10, 10, 5)
mark(100, 260, 10, 10, 4) -- 這兩棟在多排的範圍裡、不在畫面裡
mark(260, 100, 10, 10, 1)
view(110, 110, 2)
CL.rev = CL.rev + 1
local world = mapOf(true)
ghost = 0.5
Core.tintUpdate(world)
local seen = world._minidoracatTint.seen
check(seen[2] and seen[5] and not seen[4] and not seen[1], "W1 圖例：只有畫面裡的狀態")
eq(world.style:own()[1].fills[2].a, 130, "W2 世界地圖不跟著穿透變淡")
-- 超過上限沒畫出來的顏色，圖例也不列
marks = {}
for i = 0, 39 do for j = 0, 39 do mark(200 + i * 4, 200 + j * 4, 4, 4, 1) end end
mark(200, 200, 4, 4, 4)
view(280, 280, 2)
CL.rev, nowMs = CL.rev + 1, nowMs + 250
Core.tintUpdate(world)
seen = world._minidoracatTint.seen
check(#world.style:own() == 1200 and seen[1] and not seen[4], "W1b 超過 1,200 個：最外圈沒畫的那種顏色不列在圖例")

-- 色塊預覽
local drawn = {}
local el = { drawRect = function(_, ...) drawn[#drawn + 1] = { "rect", ... } end,
    drawTextureTiled = function(_, ...) drawn[#drawn + 1] = { "tiled", ... } end }
Core.tintSwatch(el, 2, 1, 2, 10, 10, 0.9)
Core.tintSwatch(el, 3, 1, 2, 10, 10, 0.9)
check(drawn[1][1] == "rect" and drawn[2][1] == "tiled" and drawn[2][2]:find("Pattern", 1, true), "W3 預覽和地圖同色，隊友那格是斜線")

print("tint assertions " .. assertions .. ", failures " .. failures)
if failures > 0 then os.exit(1) end
