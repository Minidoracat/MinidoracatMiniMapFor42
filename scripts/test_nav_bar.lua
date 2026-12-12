-- 小地圖底部目標資訊條（_Nav.lua Core.navBarH／navBarLayout／drawNavBar，2026-12-12 HUD 稿 C）離線測試。
-- 真 _FeatureGate／_Itinerary／_Nav 依遊戲載入序跑在同一沙箱（同 test_nav_gate.lua 的 fixture）。
-- 不變量：
--   * 只有玩家小地圖 outer 裡那張 inner 有條（parent.inner == inner）；別的 MOD 的 inner（Navigator）、
--     世界地圖沒有 parent，一律 0——它們的旗標、箭頭與座標膠囊照舊
--   * 沒有目前站、addon nav 閘門擋 draw、功能閘門擋 nav：0
--   * 窄寬時保留序：距離＞站號＞旗＞站名，站名截字加 "..."，距離永遠完整
--   * 排版有快取：狀態沒變不再量字
--   * 有條時自己的目前站不在地圖上重複畫站號與距離；條後面的目標算畫面外（改畫邊緣箭頭）
-- 用法：lua scripts/test_nav_bar.lua [_Nav.lua]
local CLIENT = "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/"
local navPath = arg[1] or (CLIENT .. "MinidoracatMiniMap_Nav.lua")

local function readFile(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    return (text:gsub("\r\n", "\n"))
end
local navSource = readFile(navPath)
local itinerarySource = readFile(CLIENT .. "MinidoracatMiniMap_Itinerary.lua")
local featureSource = readFile(CLIENT .. "MinidoracatMiniMap_FeatureGate.lua")
local mainSource = readFile(CLIENT .. "MinidoracatMiniMap.lua")
local mapTextSource = assert(mainSource:match(
    "%-%- test:map%-text:start\n(.-)\n%-%- test:map%-text:end"), "找不到主檔 map-text 測試區段")
local layerMapsSource = assert(mainSource:match(
    "%-%- test:layer%-maps:start\n(.-)\n%-%- test:layer%-maps:end"), "找不到主檔 layer-maps 測試區段")

local assertions, failures = 0, 0
local function check(value, label)
    assertions = assertions + 1
    if not value then failures = failures + 1; print("FAIL " .. label) end
end

local players, measures = {}, { n = 0 }
local core = {
    ready = true,
    policy = { readBool = function() return true end },
    getBoolOption = function(_, default) return default end,
    clipSegment = function(x1, y1, x2, y2) return x1, y1, x2, y2 end,
    copyCoordsText = function() end,
}
assert(load(mapTextSource, "map-text", "t", setmetatable({ Core = core,
    getSliderValue = function(_, default) return default end }, { __index = _G })))()
assert(load(layerMapsSource, "layer-maps", "t", setmetatable({ Core = core,
    getBoolOption = core.getBoolOption }, { __index = _G })))()
local api = {}
local textManager = {
    MeasureStringX = function(_, _, text)
        measures.n = measures.n + 1
        return #tostring(text) * 6
    end,
    getFontHeight = function() return 12 end,
}
local noop = { Add = function() end }
local env = setmetatable({
    MinidoracatMiniMapCore = core, MinidoracatMiniMapAPI = api,
    Events = setmetatable({}, { __index = function() return noop end }),
    ISMiniMapInner = {}, getPlayerContextMenu = function() return nil end,
    getSpecificPlayer = function(pn) return players[pn] end,
    isClient = function() return false end,
    getText = function(key) return "T:" .. tostring(key) end,
    getTextManager = function() return textManager end,
    getTimestampMs = function() return 0 end,
    UIFont = { Small = 1, Medium = 2 },
    sendClientCommand = function() end,
    print = function() end,
}, { __index = _G })
for _, pair in ipairs({ { featureSource, "featuregate" }, { itinerarySource, "itinerary" }, { navSource, "nav" } }) do
    assert(load(pair[1], pair[2], "t", env))()
end
core.drawNavRoute = function() end
core.drawSearchPing = function() end
local Core, API = core, api

local p = { x = 0, y = 0, md = {}, online = -1, name = "Alice" }
function p:getModData() return self.md end
function p:getVehicle() return nil end
function p:getX() return self.x end
function p:getY() return self.y end
function p:isDead() return false end
function p:getOnlineID() return self.online end
function p:getUsername() return self.name end
function p:transmitModData() end
players[0] = p
Core.navLoadItinerary(0)

-- 繪製表面；own＝true 時掛在玩家小地圖 outer 底下（原版 ISMiniMapOuter:createChildren 的 addChild）
-- dx/dy＝投影位移（把目前站挪到畫面上指定位置）
local function surface(own, w, hgt, dx, dy)
    local s = { playerNum = 0, width = w or 200, height = hgt or 200, rects = {}, texts = {}, lines = 0,
        mapAPI = {
            worldToUIX = function(_, wx) return wx + (dx or 0) end,
            worldToUIY = function(_, _, wy) return wy + (dy or 0) end,
        },
        drawRect = function(self, x, y, rw, rh) self.rects[#self.rects + 1] = { x, y, rw, rh } end,
        drawRectBorder = function() end,
        drawLine = function(self) self.lines = self.lines + 1 end,
        drawText = function(self, text, x, y) self.texts[#self.texts + 1] = { tostring(text), x, y } end,
    }
    if own then s.parent = { inner = s } end
    return s
end
local function textAt(s, want)
    for _, t in ipairs(s.texts) do
        if t[1] == want then return t end
    end
end
local function findText(s, pred)
    for _, t in ipairs(s.texts) do
        if pred(t[1]) then return t end
    end
end
local function trip() return Core.navItineraryState(0) end
local function edit(op, a, b, c) return Core.navEditItinerary(0, trip() and trip().revision or 0, op, a, b, c) end

-- B1: 沒有行程＝沒有條
check(Core.navBarH(surface(true)) == 0, "B1 no current stop, no bar")

assert(edit("append", 30, 30, "First"), "前置：第一站")
assert(edit("append", 60, 60, "Supermarket West"), "前置：第二站")
assert(API.setNavContinuation(0, trip().revision, false), "前置：逐點手動到站")
assert(API.startNavItinerary(0, trip().revision), "前置：出發")

-- B2: 玩家小地圖有目前站：條高＝Small 字高＋上下留白
check(Core.navBarH(surface(true)) == 12 + 2 * Core.NAV_BAR_PAD, "B2 own minimap with a current stop gets the bar")
-- B3: 別的 MOD 自己 new 的 inner（Navigator：沒有 parent）、parent 底下不是這張 inner：0
check(Core.navBarH(surface(false)) == 0, "B3 a foreign inner without parent has no bar")
local stray = surface(false)
stray.parent = { inner = surface(false) }
check(Core.navBarH(stray) == 0, "B3 an inner that is not its parent's inner has no bar")
-- B4: 世界地圖（ISWorldMap_instance 沒有 parent）：0
local wm = surface(false, 1280, 720)
ISWorldMap_instance = wm
check(Core.navBarH(wm) == 0, "B4 world map has no bar")
ISWorldMap_instance = nil
-- B5: addon nav 閘門擋 draw：0；放行後恢復
API.registerNavGate("A", function(_, ctx) return ctx ~= "draw" end)
check(Core.navBarH(surface(true)) == 0, "B5 addon nav gate blocking draw hides the bar")
Core.navGates = {}
check(Core.navBarH(surface(true)) > 0, "B5 bar returns once the gate is removed")
-- B6: 功能閘門擋 nav：0
API.registerFeatureGate("Watch", function(_, feature) if feature == "nav" then return false, "x" end end)
check(Core.navBarH(surface(true)) == 0, "B6 feature gate blocking nav hides the bar")
Core.featureGates = {}
API.registerFeatureGate("Watch", function() end) -- 重新註冊＝清 250ms 快取（時鐘固定 0）
check(Core.navBarH(surface(true)) > 0, "B6 bar returns once the feature gate allows nav")
Core.featureGates = {}

-- B7: 寬裕時：貼底全寬不透明底、頂端分隔線，旗、站號、站名、靠右距離都畫
local s = surface(true)
s._minidoracatNavBarH = Core.navBarH(s)
Core.drawNavBar(s)
local bh = s._minidoracatNavBarH
check(s.rects[1] and s.rects[1][1] == 0 and s.rects[1][2] == 200 - bh and s.rects[1][3] == 200 and s.rects[1][4] == bh,
    "B7 bar fills the full width at the bottom")
local dist = textAt(s, "42m")
check(dist and dist[2] == 200 - Core.NAV_BAR_GAP - 18, "B7 distance is right-aligned")
local idx, name = textAt(s, "1/2"), textAt(s, "First")
check(idx and name and idx[2] < name[2] and name[2] + 30 <= dist[2] - Core.NAV_BAR_GAP,
    "B7 index then name, clear of the distance")
check(#s.rects >= 4, "B7 flag glyph is drawn")
-- B8: 快取：狀態沒變不再量字；走一公尺才重排
local before = measures.n
Core.drawNavBar(s)
check(measures.n == before, "B8 unchanged state reuses the layout without measuring")
p.x = 10 -- 42m → 36m
Core.drawNavBar(s)
check(measures.n > before, "B8 distance change re-lays out")
p.x = 0

-- B9: 窄寬：距離完整＞站號＞旗＞站名；長站名截字加 "..."（直接量排版，不必推進行程）
local L = Core.navBarLayout(surface(true, 140), { id = "z", x = 60, y = 60, label = "Supermarket West" }, 2, 2, 42, 140)
check(L.distTxt == "42m" and L.idxTxt == "2/2" and L.flagX ~= nil, "B9 distance, index and flag kept at 140px")
check(L.nameTxt and L.nameTxt:sub(-3) == "..." and L.nameX + #L.nameTxt * 6 <= L.distX - Core.NAV_BAR_GAP,
    "B9 long name truncated with ... before the distance")
L = Core.navBarLayout(surface(true, 56), { id = "z", x = 60, y = 60, label = "Supermarket West" }, 2, 2, 42, 56)
check(L.distTxt == "42m" and L.idxTxt == "2/2" and L.flagX == nil and L.nameTxt == nil,
    "B9 at 56px the flag and name give way, index and distance stay")
L = Core.navBarLayout(surface(true, 36), { id = "z", x = 60, y = 60, label = "Supermarket West" }, 2, 2, 42, 36)
check(L.distTxt == "42m" and L.idxTxt == nil and L.nameTxt == nil, "B9 at 36px only the full distance stays")
L = Core.navBarLayout(surface(true), { id = "z", x = 60.7, y = 61.2 }, 2, 2, 42, 200)
check(L.nameTxt == "60, 61", "B9 unnamed stop shows its coordinates")

-- B10: 有條時，自己目前站的旗標不帶「1/2」與距離（條上已有）；沒有條照舊
s = surface(true)
s._minidoracatNavBarH = 0
Core.drawNavTargets(s)
check(textAt(s, "1/2") ~= nil, "B10 without the bar the flag carries index and distance")
s = surface(true)
s._minidoracatNavBarH = Core.navBarH(s)
Core.drawNavTargets(s)
check(textAt(s, "1/2") == nil and findText(s, function(t) return t:match("^%d+m$") end) == nil,
    "B10 with the bar the own stop flag drops index and distance")
-- B11: 目標落在條的後面＝畫面外：改畫邊緣箭頭（不帶距離字），沒有條時是畫面內旗標
-- 目前站 (30,30) 投影到 (100,192)：條高 16 時落在條裡
s = surface(true, 200, 200, 70, 162)
s._minidoracatNavBarH = 0
Core.drawNavTargets(s)
local flagLines = s.lines
s = surface(true, 200, 200, 70, 162)
s._minidoracatNavBarH = Core.navBarH(s)
Core.drawNavTargets(s)
check(flagLines == 0 and s.lines >= 2 and findText(s, function(t) return t:match("^%d+m$") end) == nil,
    "B11 a stop hidden behind the bar becomes an edge arrow without distance text")

print(string.format("nav bar: %d assertions, %d failures", assertions, failures))
os.exit(failures == 0 and 0 or 1)
