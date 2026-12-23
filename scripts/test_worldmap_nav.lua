-- 世界地圖導航/座標（_WorldMapNav.lua）離線回歸測試。
-- 仿 test_ghost_gate.lua：抽標記區段→補最小 stub→組裝離線跑；導航回呼區段一併
-- 抽 production 本體（選單項要導到哪個行程操作＝本檔契約，不得在測試裡複製一份）。
-- 核心不變量：
--   (1) symbolsUI 工具作用中（currentTool / down 時快照的 ignoreRightMouseUp）
--       右鍵＝取消工具，原樣透傳、不疊選單；
--   (2) 前手建了選單（getPlayerContextMenu(pn) 呼叫後可見）→ 追加同一單例，不論
--       前手回什麼（DebugMenu 系建了選單回 nil）；前手回 true 但選單在 player 0
--       （原版 debug 硬編 0）也追加；都沒有 → ISContextMenu.get(self.playerNum, abs 座標)
--       自建——分割畫面歸屬用 playerNum、不硬編 0；
--   (3) 呼叫前手前把殘留舊選單藏掉：舊選單不會被誤判成「前手建的」；
--   (4) 選項組裝（真 Core.mapMenuFill，_Nav.lua test:map-menu）：沒有行程＝設定導航目標／加到
--       行程最後／收藏▸／複製座標／搜尋地圖；有待前往站時第一項改「取代並導航」、第二項委派
--       Core.navInsertSubMenu（加入行程▸）；有行程或載入錯誤才有「行程▸」（行程規劃／停止導航／
--       分享／清空，清空最後），停止與分享依 navGetTarget，分享再疊 isClient＋Faction＋
--       AllowNavShare；同一選單已有本 MOD 第一項（兩種字都認）就不再加（冪等）；
--   (5) 回呼分流：第一項→replace／TripAdd→append／先去這裡（onMinidoracatPriorityStop）→
--       priority 的 navPromptTarget（沒有舊的 next 語意），行程規劃→行程頁、停止導航→
--       navPauseItinerary（點選單不得自動出發）；
--   (6) 開圖自癒：別的 MOD 整個覆寫 onRightMouseUp（不呼叫前手）→ ShowWorldMap 後
--       重包一層，兩家選項都在；重包有上限；
--   (7) prerender 加繪：先座標列後導航；各自 pcall＋實例旗標 log-once；
--   (8) set 閘門擋住：會設導航的項 notAvailable＋原因 tooltip，選單只問一次閘門，拋錯不鎖。
-- 用法：lua scripts/test_worldmap_nav.lua [path/to/MinidoracatMiniMap_WorldMapNav.lua]
local navPath = arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_WorldMapNav.lua"

local file = assert(io.open(navPath, "rb"))
local source = file:read("*a"):gsub("\r\n", "\n")
file:close()

-- 導航回呼（ISWorldMap:onMinidoracat*）：無標記，以首末函式名錨定整段
local callbackBody = assert(source:match(
    "(function ISWorldMap:onMinidoracatSetTarget.-\nfunction ISWorldMap:onMinidoracatPauseNav%(%).-\nend)\n"),
    "找不到 ISWorldMap 導航回呼區段（結構變了？同步更新錨點）")
local rightBody = assert(source:match(
    "%-%- test:wm%-rightclick:start\n(.-)\n%-%- test:wm%-rightclick:end"),
    "找不到 wm-rightclick 測試區段")
local preBody = assert(source:match(
    "%-%- test:wm%-prerender:start\n(.-)\n%-%- test:wm%-prerender:end"),
    "找不到 wm-prerender 測試區段")
-- 右鍵選單共用 helper（Core.navMenuBlocked／navMenuLock／mapSubMenu）與選單組裝（Core.mapMenuFill）：
-- 抽 _Nav.lua 真實作——選項組裝是本檔契約，不得在測試裡複製一份
local lockFile = assert(io.open(navPath:gsub("_WorldMapNav%.lua$", "_Nav.lua"), "rb"))
local navSource = lockFile:read("*a"):gsub("\r\n", "\n")
lockFile:close()
local lockBody = assert(navSource:match(
    "%-%- test:nav%-menu%-lock:start\n(.-)\n%-%- test:nav%-menu%-lock:end"),
    "找不到 _Nav nav-menu-lock 測試區段")
local menuBody = assert(navSource:match(
    "%-%- test:map%-menu:start\n(.-)\n%-%- test:map%-menu:end"),
    "找不到 _Nav map-menu 測試區段")

local compile = loadstring or load

--------------------------------------------------------------------------------
-- stub 環境：原版 onRightMouseUp 行為可注入（origMode）；每位玩家一顆選單單例，
-- ISContextMenu.get 仿原版 hide→show→clear（ISContextMenu.lua:1166-1180）。
-- 行程狀態／錯誤／目標三者獨立可設＝選項閘門三條分支都測得到
--------------------------------------------------------------------------------
local env = [=[
local printed = {}
local function print(msg) printed[#printed + 1] = tostring(msg) end
local calls = {}                 -- 依序記錄可觀測事件
local origMode = "none"          -- none＝原版一般玩家（回 false）；debug＝原版 debug（get(0) 建選單回 true）；
                                 -- debugmenu＝DebugMenu 系（get(pn) 建選單、回 nil）
local playerObjs = {}            -- [pn] = 假玩家物件
local clientMode = false
local factionOf = nil            -- Faction.getPlayerFaction 回傳
local sandboxAllow = true
local navTarget = nil            -- Core.navGetTarget 回傳（活動站＝可暫停/可分享）
local tripState, tripError = nil, nil -- Core.navItineraryState／navItineraryError 回傳
local menus = {}                 -- [pn] = 選單單例
local gets = 0                   -- ISContextMenu.get 呼叫次數

local function mkContext(pn)
    local c = { pn = pn, player = pn, subMenuPool = {}, options = {}, visible = false, hides = 0 }
    function c:addOption(name, target, fn, a, b)
        local o = { name = name, target = target, fn = fn, a = a, b = b }
        self.options[#self.options + 1] = o
        return o -- 同原版 addOption 回傳 option（notAvailable／toolTip 掛在上面）
    end
    function c:isVisible() return self.visible end
    function c:hideAndChildren() self.visible = false; self.hides = self.hides + 1 end
    function c:clear() self.options = {} end
    function c:addSubMenu(option, sub) option.sub = sub end -- ISContextMenu.lua:1075
    function c:getOptionFromName(name) -- 同原版 ISContextMenu.lua:889
        for _, o in ipairs(self.options) do if o.name == name then return o end end
    end
    return c
end
local function menuOf(pn)
    if not menus[pn] then menus[pn] = mkContext(pn) end
    return menus[pn]
end
local function getPlayerContextMenu(pn)
    calls[#calls + 1] = "getPlayerContextMenu:" .. tostring(pn)
    return menuOf(pn)
end
local ISContextMenu = {}
function ISContextMenu.get(pn, x, y)
    calls[#calls + 1] = string.format("ISContextMenu.get:%s:%s:%s", tostring(pn), tostring(x), tostring(y))
    gets = gets + 1
    local c = menuOf(pn)
    c:hideAndChildren(); c.visible = true; c:clear()
    return c
end
-- 子選單（ISContextMenu.lua:1199）：player 單例池裡的另一個實例，不是單例本身
function ISContextMenu:getNew(parent) return mkContext(parent.pn) end

local ISWorldMap = {}
local ISWorldMap_instance
local Translator = { getLanguage = function() return { name = function() return "CH" end } end }
function ISWorldMap:saveSettings()
    self.savedLabel = self.mapAPI:getBoolean("LargeStreetLabel")
end
function ISWorldMap.onRightMouseUp(self, x, y)
    calls[#calls + 1] = "orig-rmb"
    if origMode == "debug" then
        local c = ISContextMenu.get(0, x + self:getAbsoluteX(), y + self:getAbsoluteY())
        c:addOption("vanilla-teleport")
        return true
    elseif origMode == "debugmenu" then
        local c = ISContextMenu.get(self.playerNum or 0, x + self:getAbsoluteX(), y + self:getAbsoluteY())
        c:addOption("debugmenu-root")
        return nil
    end
    return false
end
function ISWorldMap.ShowWorldMap(playerNum, centerX, centerY, zoom)
    calls[#calls + 1] = "orig-show:" .. tostring(playerNum)
end
function ISWorldMap.prerender(self)
    calls[#calls + 1] = "orig-prerender"
end
function ISWorldMap.isKeyConsumed(self, key)
    return key == "ESC"
end
function ISWorldMap.onJoypadDown(self, button, joypadData)
    calls[#calls + 1] = "orig-jdown:" .. tostring(button)
end

local Joypad = {
    AButton = 1, BButton = 2, XButton = 3, YButton = 4,
    Texture = { AButton = { name = "JoypadAButton" } },
}
local UIFont = { Small = "Small", Large = "Large" }
local function getTextManager()
    return {
        getFontHeight = function() return 16 end,
        MeasureStringX = function(_, _, s) return #tostring(s) * 8 end,
    }
end
local joypadFocusCalls = {}
local function setJoypadFocus(pn, target)
    joypadFocusCalls[#joypadFocusCalls + 1] = { pn = pn, target = target }
end

local function getSpecificPlayer(pn) return playerObjs[pn] end
local function getText(key, arg1)
    if arg1 then return key .. "|" .. arg1 end
    return key
end
local function isClient() return clientMode end
local Faction = { getPlayerFaction = function(p) return factionOf end }

local Core = { ready = true }
Core.navGetTarget = function(pn) return navTarget end
Core.navItineraryState = function(pn) return tripState end
Core.navItineraryError = function(pn) return tripError end
Core.navPromptTarget = function(pn, wx, wy, label, op)
    calls[#calls + 1] = string.format("prompt:%d:%s:%s:%s:%s", pn, tostring(wx), tostring(wy),
        tostring(label), tostring(op))
end
Core.navPromptClear = function(pn) calls[#calls + 1] = "promptClear:" .. pn end
Core.navPauseItinerary = function(pn, reason)
    calls[#calls + 1] = "pause:" .. pn .. ":" .. tostring(reason)
    return true
end
Core.toggleSearchWindow = function(pn, page)
    calls[#calls + 1] = "toggle:" .. pn .. ":" .. tostring(page)
end
Core.navShareTarget = function(pn) calls[#calls + 1] = "navShare:" .. pn end
Core.copyCoordsText = function(el, text) calls[#calls + 1] = "copy:" .. text end
Core.navShareAllowed = function() return sandboxAllow end
-- 加入行程子選單與收藏：本體只負責委派給 Core（錨點、owner／revision 防線在 _Search.lua，回家說明
-- 在 _Places.lua，不在這裡複製一份）。有待前往站時 _Search 掛「加入行程」並回 true；沒有回 nil，
-- 由 mapMenuFill 放平的加到行程最後。blocked＝鎖定原因（紅父項由 _Search 負責）
local insertAnchors = false
local handoff = {} -- 委派給 navInsertSubMenu／placesAddMenu 的鎖定原因（"nil"＝放行）與收到的選單
Core.navInsertAnchors = function(pn) return insertAnchors and 2 or 0 end
Core.navInsertSubMenu = function(context, target, pn, x, y, label, blocked)
    calls[#calls + 1] = string.format("insertSub:%s:%s:%s:%s", tostring(pn),
        tostring(x), tostring(y), tostring(label))
    handoff.insert = tostring(blocked)
    if not insertAnchors then return end
    context:addOption("UI_MinidoracatMiniMap_TripAddMenu", target, nil)
    return true
end
-- 收藏圖標命中（真 placeAt 在 _Places.lua，test_places 驗命中規則）：這裡只控回傳，看 mapMenuFill 怎麼接
local placeHit = nil
Core.placeAt = function(target, wx, wy)
    handoff.placeAt = { target, wx, wy }
    return placeHit
end
Core.placeMenuTitle = function(pn, place) return "UI_MinidoracatMiniMap_PlaceMenuOf|" .. place.label end
Core.placesAddMenu = function(context, pn, wx, wy, blocked, place)
    handoff.places, handoff.placesMenu, handoff.place = tostring(blocked), context, place
    context:addOption("UI_MinidoracatMiniMap_GoHome")
end
-- 自訂道路命中（真 roadMapHit 在 _RoadDraw.lua、子選單在 _RoadTool.lua）：這裡只控命中結果、記下交出去的東西
local roadHit = nil
Core.roadMapHit = function(target, wx, wy)
    handoff.roadAt = { target, wx, wy }
    return roadHit
end
Core.roadMenuTitle = function(hit) return "UI_MinidoracatMiniMap_RoadMenuOf|" .. hit.road.name end
-- 內建資源點圖標命中（真 poiIconAt／clearedMapMenu 在 _ClearedUI.lua，test_cleared 驗選單內容）
local poiHit = nil
Core.poiIconAt = function(target)
    handoff.poiAt = target
    return poiHit
end
Core.clearedMapMenu = function(context, pn, z)
    handoff.poiPn, handoff.poi = pn, z
    local sub = Core.mapSubMenu(context, nil, "UI_MinidoracatMiniMap_ClearedMenuOf|" .. z.tip) or context
    sub:addOption("UI_MinidoracatMiniMap_ClearedSet")
end
-- 游標下的房子（真 clearedBuildingAt／clearedMenuFill 在 _ClearedUI.lua，test_cleared 驗命中與選單內容）
local houseHit = nil
Core.clearedBuildingAt = function(pn, target, wx, wy)
    handoff.houseAt = { pn, target, wx, wy }
    if not houseHit then return nil, nil end
    return houseHit, "House"
end
Core.clearedMenuFill = function(menu, pn, box)
    handoff.houseMenu, handoff.house = menu, box
    menu:addOption("UI_MinidoracatMiniMap_ClearedSet")
end
Core.roadsMapMenu = function(menu, pn, hit)
    handoff.roadMenu, handoff.roadPn, handoff.road = menu, pn, hit
    menu:addOption("UI_MinidoracatMiniMap_RoadEditShape")
end
-- set 閘門（真 navGateAllows 在 _Nav.lua；這裡只控回傳）：gateMode＝allow／block／blockNoKey／throw
local gateMode, gateCalls = "allow", {}
Core.navGateAllows = function(pn, context)
    gateCalls[#gateCalls + 1] = tostring(pn) .. ":" .. tostring(context)
    if gateMode == "throw" then error("injected gate failure") end
    if gateMode == "block" then return false, "UI_Test_NeedGPS" end
    if gateMode == "blockNoKey" then return false end
    return true
end
Core.navErrorText = function(reason, detailKey) -- 同 _Itinerary.lua：blocked 有 detailKey 就用它
    if reason == "blocked" and detailKey then return getText(detailKey) end
    return getText("UI_MinidoracatMiniMap_TripError_" .. tostring(reason))
end
local ISToolTip = {}
function ISToolTip:new()
    local t = {}
    function t:initialise() end
    function t:setVisible(v) self.visible = v end
    return t
end
local drawCoordsFail, drawNavFail = false, false
Core.drawPlayerCoords = function(el)
    calls[#calls + 1] = "drawCoords"
    if drawCoordsFail then error("injected coords failure") end
end
Core.drawNavTargets = function(el)
    calls[#calls + 1] = "drawNav"
    if drawNavFail then error("injected nav failure") end
end
Core.drawAdminViewMarker = function() end
Core.drawPlayerFacing = function() calls[#calls + 1] = "facing" end
Core.drawZonePass = function(_, pass) calls[#calls + 1] = pass end
local remoteHideCalls = {}
Core.remoteSymbolHideOption = function(ctx, map, x, y)
    remoteHideCalls[#remoteHideCalls + 1] = { ctx = ctx, map = map, x = x, y = y }
end
local sketchToolActive = false
Core.sketchToolOf = function(map) return sketchToolActive and {} or nil end
Core.sketchPadMenu = function(map, jd) calls[#calls + 1] = "sketch-pad-menu" end

-- Extraction Mode 相容層用的最小環境：
--   Events.OnGameStart＝延後查全域（別的 MOD 的 class 可能比本檔晚建）；
--   ISUIElement 空右鍵回呼＝原版（ISUIElement.lua:1555-1561）什麼都不做、回 nil；
--   wantMouseEvents 走 javaObject 為 nil 的分支（:1837-1852）。
local gameStartHandlers = {}
local Events = { OnGameStart = { Add = function(fn)
    gameStartHandlers[#gameStartHandlers + 1] = fn
end } }
local preUI, postUI
Events.OnPreUIDraw = { Add = function(fn) preUI = fn end }
Events.OnPostUIDraw = { Add = function(fn) postUI = fn end }
-- PZ 的 Kahlua rawget 會沿 metatable 一路往上找（只有 pairs 只列 class 自己的 key），
-- 靠 rawget 判斷「這個 class 自己有沒有設過」在遊戲裡會恆為非 nil＝永遠不會包
local realRawget = rawget
local function rawget(t, k)
    local v = realRawget(t, k)
    if v ~= nil then return v end
    local mt = getmetatable(t)
    if mt ~= nil then return rawget(mt, k) end
    return nil
end
local ISUIElement = {}
local wantReads = 0 -- isWantMouseEvents 被問過幾次：疊一層包就會多問一次
function ISUIElement:onRightMouseDown(x, y) calls[#calls + 1] = "base-rdown" end
function ISUIElement:onRightMouseUp(x, y) calls[#calls + 1] = "base-rup" end
function ISUIElement:setWantMouseEvents(want) self.wantMouseEvents = want end
function ISUIElement:isWantMouseEvents()
    wantReads = wantReads + 1
    return self.wantMouseEvents
end
-- 同原版 derive：setmetatable(child, parent); parent.__index = parent
local function derive(parent)
    local c = {}
    setmetatable(c, parent)
    parent.__index = parent
    return c
end
local ISPanel = derive(ISUIElement) -- 42.20.4 的 ISPanel 未自訂右鍵回呼
]=]

local suffix = [=[
return {
    ISWorldMap = ISWorldMap,
    ISContextMenu = ISContextMenu,
    preUI = function(map)
        ISWorldMap_instance = map
        if preUI then preUI() end
    end,
    postUI = function() if postUI then postUI() end end,
    calls = calls,
    printed = printed,
    clearCalls = function() for i = #calls, 1, -1 do calls[i] = nil end end,
    menu = menuOf,
    gets = function() return gets end,
    resetMenus = function() for k in pairs(menus) do menus[k] = nil end; gets = 0 end,
    setOrigMode = function(v) origMode = v end,
    setPlayer = function(pn, p) playerObjs[pn] = p end,
    setClient = function(v) clientMode = v end,
    setFaction = function(v) factionOf = v end,
    setSandbox = function(v) sandboxAllow = v end,
    setNavTarget = function(v) navTarget = v end,
    setTrip = function(state, err) tripState, tripError = state, err end,
    setInsertAnchors = function(v) insertAnchors = v end,
    setPlaceHit = function(v) placeHit = v end,
    setRoadHit = function(v) roadHit = v end,
    setPoiHit = function(v) poiHit = v end,
    setHouseHit = function(v) houseHit = v end,
    setGate = function(v) gateMode = v end,
    gateCalls = gateCalls,
    handoff = handoff,
    setDrawFail = function(coords, nav) drawCoordsFail = coords; drawNavFail = nav end,
    ISUIElement = ISUIElement,
    ISPanel = ISPanel,
    derive = derive,
    fireGameStart = function()
        for _, fn in ipairs(gameStartHandlers) do fn() end
    end,
    wantReads = function() return wantReads end,
    Joypad = Joypad,
    joypadFocusCalls = joypadFocusCalls,
    clearJoypadFocus = function() for i = #joypadFocusCalls, 1, -1 do joypadFocusCalls[i] = nil end end,
    remoteHideCalls = remoteHideCalls,
    clearRemoteHide = function() for i = #remoteHideCalls, 1, -1 do remoteHideCalls[i] = nil end end,
    setSketchToolActive = function(v) sketchToolActive = v end,
    mapFillCalls = mapFillCalls,
    clearMapFill = function() for i = #mapFillCalls, 1, -1 do mapFillCalls[i] = nil end end,
}
]=]

-- 包裝 Core.mapMenuFill 記錄呼叫次數與收到的世界座標（仍呼叫 _Nav.lua 真實作）
local wrapFill = [=[
local mapFillCalls = {}
local realMapMenuFill = Core.mapMenuFill
Core.mapMenuFill = function(context, target, pn, wx, wy, playerObj)
    mapFillCalls[#mapFillCalls + 1] = { context = context, target = target, pn = pn, wx = wx, wy = wy, player = playerObj }
    return realMapMenuFill(context, target, pn, wx, wy, playerObj)
end
]=]

local mod = assert(compile(env .. "\n" .. lockBody .. "\n" .. menuBody .. "\n" .. wrapFill .. "\n"
    .. callbackBody .. "\n" .. rightBody .. "\n" .. preBody .. "\n" .. suffix, "wm-nav"))()

-- 假世界地圖實例（wrap 後的 method 以 ":" 呼叫）
local function mkWM(pn)
    local wm = {
        playerNum = pn,
        width = 1200,
        height = 800,
        symbolsUI = { currentTool = nil, ignoreRightMouseUp = false },
        draws = {},
        mapAPI = {
            uiToWorldX = function(_, x, y)
                if x == 600 and y == 400 then return 5000.4 end
                return 12.7
            end,
            uiToWorldY = function(_, x, y)
                if x == 600 and y == 400 then return 6000.8 end
                return 34.2
            end,
        },
        getAbsoluteX = function() return 100 end,
        getAbsoluteY = function() return 200 end,
    }
    function wm:drawRect(x, y, w, h, a, r, g, b)
        self.draws[#self.draws + 1] = { kind = "rect", x = x, y = y, w = w, h = h }
    end
    function wm:drawRectBorder(x, y, w, h, a, r, g, b)
        self.draws[#self.draws + 1] = { kind = "border", x = x, y = y, w = w, h = h }
    end
    function wm:drawTextureScaled(tex, x, y, w, h, a, r, g, b)
        self.draws[#self.draws + 1] = { kind = "tex", tex = tex, x = x, y = y, w = w, h = h }
    end
    function wm:drawText(str, x, y, r, g, b, a, font)
        self.draws[#self.draws + 1] = { kind = "text", text = str, x = x, y = y, font = font }
    end
    return setmetatable(wm, { __index = mod.ISWorldMap })
end

local function names(menu)
    local t = {}
    for i, o in ipairs(menu.options) do t[i] = o.name end
    return table.concat(t, ",")
end
local function countName(menu, name)
    local n = 0
    for _, o in ipairs(menu.options) do if o.name == name then n = n + 1 end end
    return n
end
local SET = "UI_MinidoracatMiniMap_SetTarget"
local REPLACE = "UI_MinidoracatMiniMap_SearchSetTarget"
-- 沒有行程時第一層六項：設定導航目標／加到行程最後／收藏▸／複製座標／行程規劃...（平的，開行程頁）／
-- 搜尋、收藏、行程與道路（有待前往站見 R10；有行程時第五項是「行程▸」子選單，見 R6）
local TRIP_OPEN = "UI_MinidoracatMiniMap_TripOpen"
local OURS = SET
    .. ",UI_MinidoracatMiniMap_TripAdd"
    .. ",UI_MinidoracatMiniMap_PlaceMenu"
    .. ",UI_MinidoracatMiniMap_CopyHere|12, 34, 0"
    .. "," .. TRIP_OPEN
    .. ",UI_MinidoracatMiniMap_SearchMenu"
local function subNames(menu, parentName) -- 第一層某個父項掛的子選單
    for _, o in ipairs(menu.options) do
        if o.name == parentName then return o.sub and names(o.sub) or "(no submenu)" end
    end
    return "(no parent)"
end

--------------------------------------------------------------------------------
-- R1/R2: symbols 工具作用中／down 快照旗標＝原樣透傳，不建選單、不碰單例
--------------------------------------------------------------------------------
mod.setPlayer(0, { name = "p0" })
local wm = mkWM(0)
wm.symbolsUI.currentTool = {}
mod.setOrigMode("debug")
local r = wm:onRightMouseUp(5, 6)
assert(r == true, "R1: 工具作用中須原樣回傳 original 結果")
assert(mod.calls[1] == "orig-rmb", "R1: 只跑 original")
assert(countName(mod.menu(0), SET) == 0, "R1: 工具作用中不得追加本 MOD 選項")
mod.clearCalls(); mod.resetMenus()

wm.symbolsUI.currentTool = nil
wm.symbolsUI.ignoreRightMouseUp = true
mod.setOrigMode("none")
r = wm:onRightMouseUp(5, 6)
assert(#mod.calls == 1 and mod.calls[1] == "orig-rmb", "R2: down 快照旗標同樣透傳、不碰選單")
mod.clearCalls(); mod.resetMenus()
wm.symbolsUI.ignoreRightMouseUp = false

--------------------------------------------------------------------------------
-- R3: 原版 debug（get(0) 建選單回 true）→ 追加同一單例、不再 get（會 clear 掉 debug 項）
--------------------------------------------------------------------------------
mod.setOrigMode("debug")
mod.setNavTarget(nil)
mod.setTrip(nil, nil)
r = wm:onRightMouseUp(5, 6)
assert(r == true, "R3: 追加路徑回 true")
assert(mod.gets() == 1, "R3: 只有原版那一次 get，本 MOD 不得再 get（實得 " .. mod.gets() .. "）")
assert(names(mod.menu(0)) == "vanilla-teleport," .. OURS,
    "R3: debug 項保留＋追加本 MOD 選項（實得 " .. names(mod.menu(0)) .. "）")
assert(mod.menu(0).visible, "R3: 選單維持可見")
mod.clearCalls(); mod.resetMenus()

--------------------------------------------------------------------------------
-- N1: DebugMenu 系前手（建了選單卻回 nil）→ 追加同一單例，不得自建洗掉它
--     （2026-09-05 kenzo_L：裝本 MOD 後只剩本 MOD 的項）
--------------------------------------------------------------------------------
mod.setOrigMode("debugmenu")
r = wm:onRightMouseUp(5, 6)
assert(r == true, "N1: 追加路徑回 true（已消費）")
assert(mod.gets() == 1, "N1: 前手建的選單不得被本 MOD 再 get 洗掉（實得 gets=" .. mod.gets() .. "）")
assert(names(mod.menu(0)) == "debugmenu-root," .. OURS,
    "N1: 前手選項保留＋追加本 MOD 選項（實得 " .. names(mod.menu(0)) .. "）")
mod.clearCalls(); mod.resetMenus()

--------------------------------------------------------------------------------
-- R4: 一般玩家（original 回 false、無選單）→ ISContextMenu.get(pn, abs 座標) 自建；
--     分割畫面 pn=1 歸屬正確
--------------------------------------------------------------------------------
mod.setPlayer(1, { name = "p1" })
local wm1 = mkWM(1)
mod.setOrigMode("none")
r = wm1:onRightMouseUp(5, 6)
assert(r == true, "R4: 自建路徑回 true（已消費）")
local gotGet = false
for _, c in ipairs(mod.calls) do if c == "ISContextMenu.get:1:105:206" then gotGet = true end end
assert(gotGet, "R4: 須以 self.playerNum=1 與絕對座標自建（實得 " .. table.concat(mod.calls, ",") .. "）")
local menu = mod.menu(1)
assert(names(menu) == OURS, "R4: 自建選單六項（實得 " .. names(menu) .. "）")
assert(#mod.menu(0).options == 0, "R4: 不得碰 player 0 的單例")
-- R4b: 回家／設為家／加入收藏交給 _Places，掛在「收藏」子選單（不是第一層）
assert(subNames(menu, "UI_MinidoracatMiniMap_PlaceMenu") == "UI_MinidoracatMiniMap_GoHome"
    and mod.handoff.placesMenu == menu.options[3].sub,
    "R4b: 收藏項須掛在「收藏」子選單（實得 " .. subNames(menu, "UI_MinidoracatMiniMap_PlaceMenu") .. "）")
-- R7: CopyHere 文字帶 floor 座標；回呼參數同值
assert(menu.options[4].a == 12 and menu.options[4].b == 34, "R7: 回呼參數須為 floor 後座標")
-- R9: 回呼綁定走 playerNum，且目標操作分流正確（都不自動出發）
menu.options[1].fn(menu.options[1].target, menu.options[1].a, menu.options[1].b)
assert(mod.calls[#mod.calls] == "prompt:1:12.7:34.2:nil:replace", "R9: 設定導航目標須走 replace")
menu.options[2].fn(menu.options[2].target, menu.options[2].a, menu.options[2].b)
assert(mod.calls[#mod.calls] == "prompt:1:12.7:34.2:nil:append",
    "R9: TripAdd 須以 pn=1、原始世界座標走 append（實得 " .. tostring(mod.calls[#mod.calls]) .. "）")
wm1:onMinidoracatPriorityStop(12.7, 34.2) -- 「加入行程」子選單的先去這裡（_Search.lua 綁這個回呼）
assert(mod.calls[#mod.calls] == "prompt:1:12.7:34.2:nil:priority",
    "R9: 先去這裡須走 priority（舊的 next 已不存在）")
menu.options[5].fn(menu.options[5].target)
assert(mod.calls[#mod.calls] == "toggle:1:itinerary", "R9: 沒有行程時第一層的行程規劃開行程頁")
menu.options[6].fn(menu.options[6].target)
assert(mod.calls[#mod.calls] == "toggle:1:search",
    "R9: 「搜尋、收藏、行程與道路...」開或切到搜尋頁（帶頁名＝視窗開著也不關）")
-- R10: 有待前往站時第一項改「取代並導航」（同一個 replace 回呼，確認在 navPromptTarget），
--      第二項一律委派 Core 共用的錨點組裝
mod.clearCalls(); mod.resetMenus()
mod.setInsertAnchors(true)
r = wm1:onRightMouseUp(5, 6)
local m10 = mod.menu(1)
assert(names(m10) == REPLACE .. ",UI_MinidoracatMiniMap_TripAddMenu"
    .. ",UI_MinidoracatMiniMap_PlaceMenu"
    .. ",UI_MinidoracatMiniMap_CopyHere|12, 34, 0"
    .. "," .. TRIP_OPEN
    .. ",UI_MinidoracatMiniMap_SearchMenu",
    "R10: 有待前往站＝取代並導航＋加入行程（實得 " .. names(m10) .. "）")
m10.options[1].fn(m10.options[1].target, m10.options[1].a, m10.options[1].b)
assert(mod.calls[#mod.calls] == "prompt:1:12.7:34.2:nil:replace", "R10: 取代並導航仍走 replace")
local delegated = false
for _, c in ipairs(mod.calls) do
    if c == "insertSub:1:12.7:34.2:nil" then delegated = true end
end
assert(delegated, "R10: 加入行程須以 pn 與原始世界座標委派 Core.navInsertSubMenu（實得 "
    .. table.concat(mod.calls, ",") .. "）")
mod.setInsertAnchors(false)
mod.clearCalls(); mod.resetMenus()
-- R4c: 游標在收藏圖標上（Core.placeAt 回那一筆）：父項換成「收藏：名稱」、第一層項數不變，
--      同一筆交給 placesAddMenu；placeAt 收到的是這張地圖與原始世界座標
mod.setPlaceHit({ id = 7, label = "Shop" })
wm1:onRightMouseUp(5, 6)
local m4c = mod.menu(1)
assert(names(m4c) == SET .. ",UI_MinidoracatMiniMap_TripAdd,UI_MinidoracatMiniMap_PlaceMenuOf|Shop"
    .. ",UI_MinidoracatMiniMap_CopyHere|12, 34, 0," .. TRIP_OPEN .. ",UI_MinidoracatMiniMap_SearchMenu",
    "R4c: 收藏上的父項帶名稱、第一層項數不變（實得 " .. names(m4c) .. "）")
assert(mod.handoff.place and mod.handoff.place.id == 7 and mod.handoff.placesMenu == m4c.options[3].sub,
    "R4c: 同一筆收藏交給 placesAddMenu 的子選單")
assert(mod.handoff.placeAt[1] == wm1 and mod.handoff.placeAt[2] == 12.7 and mod.handoff.placeAt[3] == 34.2,
    "R4c: placeAt 收到這張地圖與原始世界座標")
mod.setPlaceHit(nil)
mod.clearCalls(); mod.resetMenus()
wm1:onRightMouseUp(5, 6)
assert(names(mod.menu(1)) == OURS and mod.handoff.place == nil, "R4c: 沒點中收藏＝原本的「收藏」與子選單")
mod.clearCalls(); mod.resetMenus()
-- RD1: 游標下沒有收藏、有自訂道路：「收藏」那格換成「道路：名稱」子選單，第一層仍 6 項；命中判定拿這張地圖與
--      原始世界座標；子選單內容交給 Core.roadsMapMenu（帶這位玩家）
mod.handoff.place = nil
mod.setRoadHit({ road = { id = "r3", name = "Back" }, kind = "own" })
wm1:onRightMouseUp(5, 6)
local mrd = mod.menu(1)
assert(names(mrd) == SET .. ",UI_MinidoracatMiniMap_TripAdd,UI_MinidoracatMiniMap_RoadMenuOf|Back"
    .. ",UI_MinidoracatMiniMap_CopyHere|12, 34, 0," .. TRIP_OPEN .. ",UI_MinidoracatMiniMap_SearchMenu",
    "RD1: 道路上的父項換成道路名、第一層 6 項（實得 " .. names(mrd) .. "）")
assert(mod.handoff.roadMenu == mrd.options[3].sub and mod.handoff.roadPn == 1 and mod.handoff.road.road.id == "r3"
    and mod.handoff.place == nil, "RD1: 道路子選單交給 roadsMapMenu（分割畫面帶自己的 pn），不再列收藏")
assert(mod.handoff.roadAt[1] == wm1 and mod.handoff.roadAt[2] == 12.7 and mod.handoff.roadAt[3] == 34.2,
    "RD1: 道路命中收到這張地圖與原始世界座標")
-- RD2: 收藏圖標和道路疊在一起：收藏優先，道路連判都不判
mod.clearCalls(); mod.resetMenus()
mod.handoff.roadAt = nil
mod.setPlaceHit({ id = 7, label = "Shop" })
wm1:onRightMouseUp(5, 6)
assert(names(mod.menu(1)):find("PlaceMenuOf|Shop", 1, true) and mod.handoff.roadAt == nil,
    "RD2: 收藏圖標優先於自訂道路")
-- RD3: 資源點圖標和道路疊在一起：資源點優先（「資源點：名稱」），道路不判；收藏圖標又優先於資源點
mod.setPlaceHit(nil)
mod.clearCalls(); mod.resetMenus()
mod.handoff.roadAt = nil
mod.setPoiHit({ tip = "Pharmacy", bw = 10 })
wm1:onRightMouseUp(5, 6)
local mpoi = mod.menu(1)
assert(names(mpoi) == SET .. ",UI_MinidoracatMiniMap_TripAdd,UI_MinidoracatMiniMap_ClearedMenuOf|Pharmacy"
    .. ",UI_MinidoracatMiniMap_CopyHere|12, 34, 0," .. TRIP_OPEN .. ",UI_MinidoracatMiniMap_SearchMenu"
    and mod.handoff.roadAt == nil and mod.handoff.poiPn == 1 and mod.handoff.poiAt == wm1,
    "RD3: 資源點圖標換掉收藏那格、第一層 6 項、道路不判（實得 " .. names(mpoi) .. "）")
mod.clearCalls(); mod.resetMenus()
mod.handoff.poi = nil
mod.setPlaceHit({ id = 7, label = "Shop" })
wm1:onRightMouseUp(5, 6)
assert(names(mod.menu(1)):find("PlaceMenuOf|Shop", 1, true) and mod.handoff.poi == nil,
    "RD3: 收藏圖標優先於資源點圖標")
mod.setPoiHit(nil)
mod.setPlaceHit(nil)
mod.setRoadHit(nil)
mod.clearCalls(); mod.resetMenus()
-- RD4: 點在上了色的房子上：第一層照樣 6 項，收藏那一項改叫「房子 / 收藏」，標記接在收藏的選項後面；
--      點在收藏圖標上就只列那一筆收藏
local house = { x = 1, y = 2, w = 3, h = 4 }
mod.setHouseHit(house)
wm1:onRightMouseUp(5, 6)
local mhouse = mod.menu(1)
assert(names(mhouse) == SET .. ",UI_MinidoracatMiniMap_TripAdd,House / UI_MinidoracatMiniMap_PlaceMenu"
    .. ",UI_MinidoracatMiniMap_CopyHere|12, 34, 0," .. TRIP_OPEN .. ",UI_MinidoracatMiniMap_SearchMenu",
    "RD4: 房子不加第 7 項（實得 " .. names(mhouse) .. "）")
assert(mod.handoff.house == house and mod.handoff.houseMenu == mod.handoff.placesMenu
    and names(mod.handoff.houseMenu) == "UI_MinidoracatMiniMap_GoHome,UI_MinidoracatMiniMap_ClearedSet",
    "RD4: 標記接在收藏後面（實得 " .. names(mod.handoff.houseMenu) .. "）")
mod.clearCalls(); mod.resetMenus()
mod.handoff.house = nil
mod.setPlaceHit({ id = 7, label = "Shop" })
wm1:onRightMouseUp(5, 6)
assert(names(mod.menu(1)):find("PlaceMenuOf|Shop", 1, true) and mod.handoff.house == nil,
    "RD4: 收藏圖標優先於房子")
mod.setHouseHit(nil)
mod.setPlaceHit(nil)
mod.clearCalls(); mod.resetMenus()


--------------------------------------------------------------------------------
-- L1-L4: set 閘門擋住時會設導航的項變灰＋說明原因（原版 notAvailable＋ISToolTip）；
--        建一次選單只問一次閘門；收藏／複製座標／搜尋不受影響；加入行程與回家把同一句
--        原因交給 _Search／_Places（紅父項與未設家說明各自的測試驗）
--------------------------------------------------------------------------------
local LOCKED = { [SET] = true, ["UI_MinidoracatMiniMap_TripAdd"] = true }
local function lockCheck(tag, want)
    for i = #mod.gateCalls, 1, -1 do mod.gateCalls[i] = nil end
    mod.clearCalls(); mod.resetMenus()
    wm1:onRightMouseUp(5, 6)
    local m = mod.menu(1)
    assert(names(m) == OURS, tag .. ": 選項與順序不變（實得 " .. names(m) .. "）")
    assert(#mod.gateCalls == 1 and mod.gateCalls[1] == "1:set",
        tag .. ": 建選單只問一次 set 閘門（實得 " .. table.concat(mod.gateCalls, ",") .. "）")
    for _, o in ipairs(m.options) do
        if want and LOCKED[o.name] then
            assert(o.notAvailable == true, tag .. ": " .. o.name .. " 須變灰")
            assert(o.toolTip and o.toolTip.description == want and o.toolTip.visible == false,
                tag .. ": " .. o.name .. " 須附隱藏中的原因 tooltip（實得 "
                .. tostring(o.toolTip and o.toolTip.description) .. "）")
        else
            assert(o.notAvailable == nil and o.toolTip == nil, tag .. ": " .. o.name .. " 須維持可用")
        end
    end
    assert(mod.handoff.insert == tostring(want) and mod.handoff.places == tostring(want),
        tag .. ": 插入／回家須收到同一句原因（實得 " .. tostring(mod.handoff.insert) .. "／"
        .. tostring(mod.handoff.places) .. "）")
end
mod.setOrigMode("none")
mod.setGate("block")
lockCheck("L1 擋住帶原因鍵", "UI_Test_NeedGPS")
mod.setGate("blockNoKey")
lockCheck("L2 擋住無原因鍵＝generic", "UI_MinidoracatMiniMap_TripError_blocked")
mod.setGate("allow")
lockCheck("L3 放行", nil)
mod.setGate("throw")
lockCheck("L4 閘門拋錯＝不鎖（點擊時的 set 檢查仍是安全網）", nil)
mod.setGate("allow")
mod.clearCalls(); mod.resetMenus()

--------------------------------------------------------------------------------
-- R3b: 分割畫面 pn=1 遇原版 debug（選單硬編在 player 0、回 true）→ 追加 player 0 單例
--------------------------------------------------------------------------------
mod.setOrigMode("debug")
r = wm1:onRightMouseUp(5, 6)
assert(names(mod.menu(0)) == "vanilla-teleport," .. OURS,
    "R3b: pn=1 的 debug 選單在 player 0，須追加該單例（實得 " .. names(mod.menu(0)) .. "）")
assert(mod.gets() == 1, "R3b: 不得另建")
mod.clearCalls(); mod.resetMenus()

--------------------------------------------------------------------------------
-- N4: 殘留的舊選單（上一次右鍵留著沒關）不得被當成「前手建的」——先藏、再自建新的
--------------------------------------------------------------------------------
mod.setOrigMode("none")
local stale = mod.menu(1)
stale.visible = true
stale:addOption("stale-option")
r = wm1:onRightMouseUp(5, 6)
assert(stale.hides >= 1, "N4: 呼叫前手前須先藏掉殘留選單")
assert(mod.gets() == 1 and names(mod.menu(1)) == OURS,
    "N4: 殘留選單不得被追加，須重建（實得 gets=" .. mod.gets() .. " " .. names(mod.menu(1)) .. "）")
mod.clearCalls(); mod.resetMenus()

--------------------------------------------------------------------------------
-- R5: playerObj nil（debug 主選單地圖）→ 回傳 handled、不建選單
--------------------------------------------------------------------------------
mod.setPlayer(1, nil)
r = wm1:onRightMouseUp(5, 6)
assert(r == false, "R5: 無玩家回傳 original 結果")
assert(mod.gets() == 0 and #mod.menu(1).options == 0, "R5: 無玩家不得建選單")
mod.clearCalls(); mod.resetMenus()
mod.setPlayer(1, { name = "p1" })

--------------------------------------------------------------------------------
-- R6: 有行程或載入錯誤 → 第一層第五項是「行程▸」（取代平的「行程規劃...」，在搜尋之前）；子選單＝
--     行程規劃／（有活動站）停止導航／（isClient＋Faction＋沙盒）分享目標／清空行程（會刪資料，排最後）
--------------------------------------------------------------------------------
local TRIP = "UI_MinidoracatMiniMap_TripManage"
local WITH_TRIP = SET .. ",UI_MinidoracatMiniMap_TripAdd,UI_MinidoracatMiniMap_PlaceMenu"
    .. ",UI_MinidoracatMiniMap_CopyHere|12, 34, 0," .. TRIP .. ",UI_MinidoracatMiniMap_SearchMenu"
mod.setTrip({ count = 2, revision = 3 }, nil)
mod.setNavTarget({ id = 1, x = 1, y = 2 })
mod.setClient(true)
mod.setFaction({})
mod.setSandbox(true)
r = wm1:onRightMouseUp(5, 6)
local m6 = mod.menu(1)
assert(names(m6) == WITH_TRIP, "R6: 有行程＝第一層六項、沒有平的行程規劃（實得 " .. names(m6) .. "）")
local NO_SHARE = TRIP_OPEN .. ",UI_MinidoracatMiniMap_TripPause,UI_MinidoracatMiniMap_TripClear"
-- 第二位玩家（pn 1＝分割畫面座位）沒有身分，伺服器不轉送分享（MinidoracatMiniMapGroups.principal）：不列分享
assert(subNames(m6, TRIP) == NO_SHARE,
    "R6: 分割畫面座位的行程子選單＝行程規劃／停止導航／清空，不列分享（實得 " .. subNames(m6, TRIP) .. "）")
-- 回呼：行程規劃開行程頁；停止導航暫停；清空走確認對話框入口（都不得直接改權威）
local tripMenu = m6.options[5].sub
tripMenu.options[1].fn(tripMenu.options[1].target)
assert(mod.calls[#mod.calls] == "toggle:1:itinerary", "R6: 行程規劃須開行程頁")
tripMenu.options[2].fn(tripMenu.options[2].target)
assert(mod.calls[#mod.calls] == "pause:1:cancelled", "R6: 停止導航須暫停行程")
tripMenu.options[3].fn(tripMenu.options[3].target)
assert(mod.calls[#mod.calls] == "promptClear:1", "R6: 清空行程須走確認入口")
mod.clearCalls(); mod.resetMenus()

-- 主座位（pn 0）同樣條件＝列分享（停止導航之後、清空之前）；不能分享的三種情況都拿主座位驗，才不是空檢查
local wmS = mkWM(0)
local WITH_SHARE = TRIP_OPEN .. ",UI_MinidoracatMiniMap_TripPause,UI_MinidoracatMiniMap_ShareTarget"
    .. ",UI_MinidoracatMiniMap_TripClear"
r = wmS:onRightMouseUp(5, 6)
assert(subNames(mod.menu(0), TRIP) == WITH_SHARE,
    "R6: 主座位的行程子選單＝行程規劃／停止導航／分享／清空（實得 " .. subNames(mod.menu(0), TRIP) .. "）")
mod.clearCalls(); mod.resetMenus()
mod.setSandbox(false) -- 伺服器禁分享：Share 消失、其餘保留
r = wmS:onRightMouseUp(5, 6)
assert(subNames(mod.menu(0), TRIP) == NO_SHARE, "R6: 沙盒禁分享＝無 Share")
mod.clearCalls(); mod.resetMenus()
mod.setSandbox(true)
mod.setFaction(nil) -- 多人但沒加入陣營：伺服器只轉給同陣營，列了也送不出去
r = wmS:onRightMouseUp(5, 6)
assert(subNames(mod.menu(0), TRIP) == NO_SHARE, "R6: 沒有陣營＝無 Share")
mod.clearCalls(); mod.resetMenus()
mod.setFaction({})
mod.setClient(false) -- 單機：無 Share
mod.setSandbox(true)
r = wmS:onRightMouseUp(5, 6)
assert(subNames(mod.menu(0), TRIP) == NO_SHARE, "R6: 單機＝無 Share")
mod.clearCalls(); mod.resetMenus()

-- R6b: 暫停中（無活動站）不得出現停止導航與分享
local CLEAR_ONLY = TRIP_OPEN .. ",UI_MinidoracatMiniMap_TripClear"
mod.setNavTarget(nil)
r = wm1:onRightMouseUp(5, 6)
assert(subNames(mod.menu(1), TRIP) == CLEAR_ONLY,
    "R6b: 暫停中只剩行程規劃與清空（實得 " .. subNames(mod.menu(1), TRIP) .. "）")
mod.clearCalls(); mod.resetMenus()

-- R6c: 行程資料損壞（狀態讀不出來、只有錯誤）仍須能清除，否則玩家無法重建
mod.setTrip(nil, "unsupported")
r = wm1:onRightMouseUp(5, 6)
assert(subNames(mod.menu(1), TRIP) == CLEAR_ONLY,
    "R6c: 壞資料須保留清空（實得 " .. subNames(mod.menu(1), TRIP) .. "）")
mod.clearCalls(); mod.resetMenus()
mod.setTrip(nil, nil)
r = wm1:onRightMouseUp(5, 6)
assert(names(mod.menu(1)) == OURS, "R6c: 無行程無錯誤＝沒有「行程」子選單，第一層是平的行程規劃")
mod.clearCalls(); mod.resetMenus()

--------------------------------------------------------------------------------
-- N2: 別的 MOD 在我們之後整個覆寫 onRightMouseUp（不呼叫前手；Cheat Menu Reborn
--     的 OnGameStart 覆寫／DebugMenu 直接賦值）→ 開圖前只剩它的選單（症狀重現）、
--     ShowWorldMap 後重包一層 → 兩家選項都在、只 log 一次
--------------------------------------------------------------------------------
local ours = mod.ISWorldMap.onRightMouseUp
local function cmrLike(self, x, y)
    mod.calls[#mod.calls + 1] = "cmr-rmb"
    local c = mod.ISContextMenu.get(0, x + self:getAbsoluteX(), y + self:getAbsoluteY())
    c:addOption("Teleport Here")
    return true
end
mod.ISWorldMap.onRightMouseUp = cmrLike
r = wm:onRightMouseUp(5, 6)
assert(names(mod.menu(0)) == "Teleport Here", "N2: 覆寫後（未開圖）本 MOD 選項確實消失＝症狀重現")
mod.clearCalls(); mod.resetMenus()

mod.ISWorldMap.ShowWorldMap(0)
assert(mod.calls[1] == "orig-show:0", "N2: ShowWorldMap 須先跑前手")
assert(mod.ISWorldMap.onRightMouseUp ~= cmrLike and mod.ISWorldMap.onRightMouseUp ~= ours,
    "N2: 開圖後須重包成新的一層（劫持者當前手）")
mod.clearCalls()
r = wm:onRightMouseUp(5, 6)
assert(r == true, "N2: 重包後回 true")
assert(names(mod.menu(0)) == "Teleport Here," .. OURS,
    "N2: 劫持者選項保留＋本 MOD 選項（實得 " .. names(mod.menu(0)) .. "）")
assert(mod.gets() == 1, "N2: 劫持者建的選單不得被再 get")
local relogs = 0
for _, l in ipairs(mod.printed) do if l:find("re%-wrapping") then relogs = relogs + 1 end end
assert(relogs == 1, "N2: 重包須 log 一次（實得 " .. relogs .. "）")
mod.clearCalls(); mod.resetMenus()

-- 已是我們的函式再開圖＝不動（不多包一層）
local stableFn = mod.ISWorldMap.onRightMouseUp
mod.ISWorldMap.ShowWorldMap(0)
assert(mod.ISWorldMap.onRightMouseUp == stableFn, "N2: 最外層已是本 MOD 時開圖不得再包")
mod.clearCalls()

--------------------------------------------------------------------------------
-- N3: 別的 MOD 有禮貌地 wrap 我們（呼叫前手再加自己的項）、我們又在開圖重包到最外層
--     → 鏈裡兩層都是我們，本 MOD 選項只能出現一組（冪等）
--------------------------------------------------------------------------------
local inner = mod.ISWorldMap.onRightMouseUp
mod.ISWorldMap.onRightMouseUp = function(self, x, y)
    local res = inner(self, x, y)
    mod.menu(self.playerNum or 0):addOption("polite-mod")
    return res
end
mod.ISWorldMap.ShowWorldMap(0)
r = wm:onRightMouseUp(5, 6)
assert(countName(mod.menu(0), SET) == 1,
    "N3: 鏈裡兩層本 MOD 只得追加一組（實得 " .. countName(mod.menu(0), SET) .. "，" .. names(mod.menu(0)) .. "）")
assert(countName(mod.menu(0), "UI_MinidoracatMiniMap_TripAdd") == 1,
    "N3: 行程選項同樣不得重複")
assert(countName(mod.menu(0), "polite-mod") == 1, "N3: 有禮貌的 MOD 選項保留")
-- N3b: 有待前往站時第一項是「取代並導航」：冪等標記兩種字都要認，鏈裡兩層仍只得一組
mod.clearCalls(); mod.resetMenus()
mod.setInsertAnchors(true)
r = wm:onRightMouseUp(5, 6)
assert(countName(mod.menu(0), REPLACE) == 1 and countName(mod.menu(0), SET) == 0,
    "N3b: 取代並導航也只得一組（實得 " .. names(mod.menu(0)) .. "）")
mod.setInsertAnchors(false)
mod.clearCalls(); mod.resetMenus()

--------------------------------------------------------------------------------
-- N5: 兩邊都在開圖時重包＝互踢；重包次數封頂後放手（鏈不得無限長）
--------------------------------------------------------------------------------
local rewraps = 0
local function noop() return false end
for _ = 1, 20 do
    mod.ISWorldMap.onRightMouseUp = noop
    mod.ISWorldMap.ShowWorldMap(0)
    if mod.ISWorldMap.onRightMouseUp ~= noop then rewraps = rewraps + 1 end
end
assert(rewraps < 20, "N5: 重包須有上限（實得 20 次全部重包）")
assert(rewraps >= 3, "N5: 上限不得低到正常互動就放棄（實得 " .. rewraps .. "）")
mod.clearCalls(); mod.resetMenus()

--------------------------------------------------------------------------------
-- R8: prerender 加繪順序＋log-once（實例旗標）
--------------------------------------------------------------------------------
local wmP = mkWM(0)
wmP:prerender()
assert(table.concat(mod.calls, ",") == "orig-prerender,drawCoords,drawNav,facing,drawIconTip",
    "R8: 順序須為 original→座標列→導航→自己的箭頭→名稱提示（實得 " .. table.concat(mod.calls, ",") .. "）")
mod.clearCalls()

local before = #mod.printed
mod.setDrawFail(false, true) -- 導航持續拋錯：log-once、座標列不受影響
wmP:prerender()
wmP:prerender()
assert(#mod.printed == before + 1 and mod.printed[#mod.printed]:find("worldmap nav draw failed", 1, true),
    "R8: 導航繪製失敗須 log-once（實得 " .. (#mod.printed - before) .. " 筆）")
mod.setDrawFail(false, false)
mod.clearCalls()

-- Java 用上次 pick 的街畫浮牌和高亮，之後才進 Lua prerender 做下一次 pick。
do
    local map = mkWM(0)
    local opts = { LargeStreetLabel = true, HighlightStreet = true, ShowStreetNames = true }
    local api, street = map.mapAPI, nil
    function map:isVisible() return true end
    function map:drawPolygon() end
    function api:getBoolean(k) return opts[k] end
    function api:setBoolean(k, v) assert(k == "LargeStreetLabel"); opts[k] = v end
    function api:getStreetsAPI() return self end
    function api:getMouseOverStreet() return street end
    function api:getMouseOverStreetWorldX() return 17 end
    function api:getMouseOverStreetWorldY() return 29 end
    function api:worldToUIX(x, y) assert(x == 17 and y == 29); return 500 end
    function api:worldToUIY(x, y) assert(x == 17 and y == 29); return 300 end

    local function frame(name, on, highlight, replace)
        opts.LargeStreetLabel, opts.HighlightStreet = on, highlight
        street = name and { getTranslatedText = function() return name end }
        map.draws = {}
        mod.preUI(map)
        assert(opts.LargeStreetLabel == (on and not replace), "原版浮牌與中文浮牌不能雙繪")
        assert(opts.HighlightStreet == highlight and api:getMouseOverStreet() == street, "保留原版高亮和選路")
        map:prerender()
        map:saveSettings()
        assert(map.savedLabel == on, "原版儲存時不可看到暫時關閉值")
        mod.postUI()
        assert(opts.LargeStreetLabel == on)
        if replace then
            local bg, text = map.draws[1], map.draws[2]
            assert(#map.draws == 2 and bg.kind == "rect" and text.text == name and text.font == "Large")
            assert(bg.w >= #name * 8 and text.x + #name * 4 == 500 and text.y < 300, "牌底容納完整譯名並對正高亮")
        else
            assert(#map.draws == 0, "關閉、移開、英文路名不另畫浮牌")
        end
    end
    frame("316號公路", true, true, true)
    frame("316號公路", false, true, false)
    frame(nil, true, true, false)
    frame("常春藤湖鎮 04 號路（小地圖補）", true, false, true)
    frame("KY-316", true, true, false)
    frame("316号公路", true, true, true)
    mod.preUI(map)
    mod.postUI() -- 此幀 UIManager 跳過地圖
    assert(opts.LargeStreetLabel, "沒有 prerender 也要歸還開關")
    mod.preUI(map)
    map:saveSettings() -- 比地圖早畫的元件關掉地圖
    mod.postUI()
    assert(map.savedLabel and opts.LargeStreetLabel, "中途關圖也不能存下暫時值")
    mod.clearCalls()
end

-- K1: 工具作用中，工具要的鍵（道路工具的 Enter／Backspace）不讓遊戲收到；沒有工具＝照原版（只認原版的鍵）
local wmK = mkWM(0)
wmK.symbolsUI.isKeyConsumed = function(_, key) return key == "ENTER" end
assert(wmK:isKeyConsumed("ESC") == true and wmK:isKeyConsumed("ENTER") == false,
    "K1: 沒有工具時只照原版")
wmK.symbolsUI.currentTool = {}
assert(wmK:isKeyConsumed("ENTER") == true and wmK:isKeyConsumed("W") == false,
    "K1: 工具作用中，工具要的鍵吃掉、其他鍵照常給遊戲")

--------------------------------------------------------------------------------
-- J1-J6: 世界地圖手把 A 鍵開動作選單＋準星下方 A 鍵提示（1.7a）
--   原版 ISWorldMap:onJoypadDown 的 A 只在 symbolsUI.currentTool／mouseOverPrintMedia／
--   mouseOverStashMap 之一成立時有作用；三者都不成立時改在準星（地圖中心）開本 MOD
--   動作選單並設 origin／mouseOver／setJoypadFocus；三者任一成立與其他鍵照原版。
--------------------------------------------------------------------------------
local function resetJoypadState()
    mod.clearCalls(); mod.resetMenus(); mod.clearJoypadFocus()
    mod.clearRemoteHide(); mod.clearMapFill(); mod.setSketchToolActive(false)
end

-- J1: symbolsUI.currentTool 有值時按 A → 只呼叫原版，不開選單
resetJoypadState()
local wmJ = mkWM(0)
wmJ.symbolsUI.currentTool = { name = "tool" }
wmJ:onJoypadDown(mod.Joypad.AButton, { player = 0 })
assert(#mod.calls == 1 and mod.calls[1] == "orig-jdown:1",
    "J1: currentTool 有值時 A 須只呼叫原版（實得 " .. table.concat(mod.calls, ",") .. "）")
assert(#mod.mapFillCalls == 0 and mod.gets() == 0 and #mod.joypadFocusCalls == 0,
    "J1: currentTool 有值時不得呼叫 mapMenuFill 或建選單")
wmJ.symbolsUI.currentTool = nil

-- J2: mouseOverPrintMedia 有值時按 A → 只呼叫原版，不開選單
resetJoypadState()
wmJ.mouseOverPrintMedia = { mediaID = "flier" }
wmJ:onJoypadDown(mod.Joypad.AButton, { player = 0 })
assert(#mod.calls == 1 and mod.calls[1] == "orig-jdown:1",
    "J2: mouseOverPrintMedia 有值時 A 須只呼叫原版（實得 " .. table.concat(mod.calls, ",") .. "）")
assert(#mod.mapFillCalls == 0 and mod.gets() == 0 and #mod.joypadFocusCalls == 0,
    "J2: mouseOverPrintMedia 有值時不得建選單")
wmJ.mouseOverPrintMedia = nil

-- J3: mouseOverStashMap 有值時按 A → 只呼叫原版，不開選單
resetJoypadState()
wmJ.mouseOverStashMap = { stashName = "stash1" }
wmJ:onJoypadDown(mod.Joypad.AButton, { player = 0 })
assert(#mod.calls == 1 and mod.calls[1] == "orig-jdown:1",
    "J3: mouseOverStashMap 有值時 A 須只呼叫原版（實得 " .. table.concat(mod.calls, ",") .. "）")
assert(#mod.mapFillCalls == 0 and mod.gets() == 0 and #mod.joypadFocusCalls == 0,
    "J3: mouseOverStashMap 有值時不得建選單")
wmJ.mouseOverStashMap = nil

-- J4: 三者都沒有時按 A → 以地圖中心換算世界座標開選單，呼 mapMenuFill 一次與 remoteSymbolHideOption，
--     設 origin／mouseOver／setJoypadFocus，不呼叫原版
resetJoypadState()
wmJ:onJoypadDown(mod.Joypad.AButton, { player = 0 })
assert(mod.gets() == 1, "J4: 須建選單一次（實得 " .. mod.gets() .. "）")
assert(mod.calls[1] == "ISContextMenu.get:0:700:600",
    "J4: 選單位置須在中心絕對座標 (100+600, 200+400)（實得 " .. tostring(mod.calls[1]) .. "）")
for _, c in ipairs(mod.calls) do
    assert(c ~= "orig-jdown:1", "J4: 開動作選單時不得再呼叫原版 A")
end
assert(#mod.mapFillCalls == 1, "J4: 須呼叫 Core.mapMenuFill 一次（實得 " .. #mod.mapFillCalls .. "）")
assert(mod.mapFillCalls[1].wx == 5000.4 and mod.mapFillCalls[1].wy == 6000.8 and mod.mapFillCalls[1].pn == 0,
    "J4: mapMenuFill 須收到中心換算的世界座標 (5000.4, 6000.8)（實得 "
    .. tostring(mod.mapFillCalls[1].wx) .. "," .. tostring(mod.mapFillCalls[1].wy) .. "）")
local jMenu = mod.menu(0)
assert(names(jMenu):find("CopyHere|5000, 6000, 0", 1, true),
    "J4: 選單選項須帶中心世界座標（實得 " .. names(jMenu) .. "）")
assert(#mod.remoteHideCalls == 1 and mod.remoteHideCalls[1].x == 600 and mod.remoteHideCalls[1].y == 400
    and mod.remoteHideCalls[1].ctx == jMenu, "J4: 須以中心 UI 座標呼叫 Core.remoteSymbolHideOption")
assert(jMenu.origin == wmJ and jMenu.mouseOver == 1, "J4: 選單須設 origin＝map、mouseOver＝1")
assert(#mod.joypadFocusCalls == 1 and mod.joypadFocusCalls[1].pn == 0 and mod.joypadFocusCalls[1].target == jMenu,
    "J4: 須以 setJoypadFocus(0, menu) 交焦點給選單")

-- J4c／J4d: 資源點子選單只認準星下的圖標：上一幀命中是滑鼠游標算的就清掉，準星算的保留
local fakeHit = { tip = "hit" }
resetJoypadState()
wmJ._minidoracatPoiHit, wmJ._minidoracatPoiHitCenter = fakeHit, false
wmJ:onJoypadDown(mod.Joypad.AButton, { player = 0 })
assert(#mod.mapFillCalls == 1 and wmJ._minidoracatPoiHit == nil,
    "J4c: 命中來自滑鼠游標時，手把 A 選單不得用它（須清掉 _minidoracatPoiHit）")
resetJoypadState()
wmJ._minidoracatPoiHit, wmJ._minidoracatPoiHitCenter = fakeHit, true
wmJ:onJoypadDown(mod.Joypad.AButton, { player = 0 })
assert(#mod.mapFillCalls == 1 and wmJ._minidoracatPoiHit == fakeHit,
    "J4d: 命中來自準星時保留，選單才有資源點子選單")
wmJ._minidoracatPoiHit, wmJ._minidoracatPoiHitCenter = nil, nil

-- J4b: 分割畫面 pn=1 歸屬正確；無玩家（debug 主選單）走原版不建選單
resetJoypadState()
local wmJ1 = mkWM(1)
wmJ1:onJoypadDown(mod.Joypad.AButton, { player = 1 })
assert(mod.calls[1] == "ISContextMenu.get:1:700:600" and #mod.mapFillCalls == 1 and mod.mapFillCalls[1].pn == 1,
    "J4b: 分割畫面 pn=1 須建在 player 1")
assert(#mod.joypadFocusCalls == 1 and mod.joypadFocusCalls[1].pn == 1 and mod.joypadFocusCalls[1].target == mod.menu(1),
    "J4b: 分割畫面焦點須設在 player 1")
resetJoypadState()
mod.setPlayer(1, nil)
wmJ1:onJoypadDown(mod.Joypad.AButton, { player = 1 })
assert(#mod.calls == 1 and mod.calls[1] == "orig-jdown:1" and #mod.mapFillCalls == 0 and mod.gets() == 0,
    "J4b: 無玩家時 A 須交回原版、不建選單")
mod.setPlayer(1, { name = "p1" })

-- J5: 其他手把鍵（B、Y、無手繪工具 X）照舊交給原版；手繪工具作用中按 X 照舊開手繪選單
resetJoypadState()
wmJ:onJoypadDown(mod.Joypad.BButton, { player = 0 })
wmJ:onJoypadDown(mod.Joypad.YButton, { player = 0 })
wmJ:onJoypadDown(mod.Joypad.XButton, { player = 0 })
assert(table.concat(mod.calls, ",") == "orig-jdown:2,orig-jdown:4,orig-jdown:3",
    "J5: 非 A 鍵與無手繪工具 X 須照舊交給原版（實得 " .. table.concat(mod.calls, ",") .. "）")
assert(#mod.mapFillCalls == 0, "J5: 其他鍵不得呼叫 mapMenuFill")
resetJoypadState()
mod.setSketchToolActive(true)
wmJ:onJoypadDown(mod.Joypad.XButton, { player = 0 })
assert(#mod.calls == 1 and mod.calls[1] == "sketch-pad-menu",
    "J5: 手繪工具作用中 X 須照舊開手繪選單")
mod.setSketchToolActive(false)

-- J6: 準星下方 A 鍵提示：只在手把焦點在地圖上（joyfocus）且三項原版條件都不成立時畫
resetJoypadState()
wmJ.draws = {}
wmJ.joyfocus = nil
wmJ:prerender()
assert(#wmJ.draws == 0, "J6: 沒有手把焦點時不得畫 A 提示")

wmJ.draws = {}
wmJ.joyfocus = { player = 0 }
wmJ:prerender()
local gotATex, gotALabel = false, false
for _, d in ipairs(wmJ.draws) do
    assert(d.y > wmJ.height / 2, "J6: A 提示須畫在準星（height/2）下方（實得 y=" .. tostring(d.y) .. "）")
    if d.kind == "tex" and d.tex == mod.Joypad.Texture.AButton then gotATex = true end
    if d.kind == "text" and d.text == "UI_MinidoracatMiniMap_WmHereActions" then gotALabel = true end
end
assert(gotATex and gotALabel, "J6: 手把焦點在地圖且三條件不成立時須畫 A 貼圖與「此處動作」字")

wmJ.draws = {}
wmJ.symbolsUI.currentTool = {}
wmJ:prerender()
assert(#wmJ.draws == 0, "J6: currentTool 有值時不得畫 A 提示")
wmJ.symbolsUI.currentTool = nil

wmJ.draws = {}
wmJ.mouseOverPrintMedia = {}
wmJ:prerender()
assert(#wmJ.draws == 0, "J6: mouseOverPrintMedia 有值時不得畫 A 提示")
wmJ.mouseOverPrintMedia = nil

wmJ.draws = {}
wmJ.mouseOverStashMap = {}
wmJ:prerender()
assert(#wmJ.draws == 0, "J6: mouseOverStashMap 有值時不得畫 A 提示")
wmJ.mouseOverStashMap = nil
wmJ.joyfocus = nil
resetJoypadState()

--------------------------------------------------------------------------------
-- X1-X9: Extraction Mode（3785397275）滿版 overlay 右鍵相容
-- 症狀：它的 overlay 是 ISPanel 子類、蓋滿整張地圖，setWantMouseEvents(false)
-- （MapMarkers.lua:127-150）擋不住右鍵——原版 ISUIElement 的空右鍵回呼回 nil
-- （ISUIElement.lua:1555-1561），KahluaThread.pcallBoolean 把 nil 轉 null，
-- UIElement.java:1450-1595 的 right 分支見 null 直接 consume=true（不看
-- consumeMouseEvents 旗標）＝右鍵被吃掉，原版 debug 與本 MOD 的導航選單都叫不出來。
-- 相容層：開局時只對「被動且沿用原版空回呼」的那個 class 補明確的 false。
--------------------------------------------------------------------------------
local function passiveInstance(cls)
    cls.__index = cls -- 同原版 :new（setmetatable(object, self); self.__index = self）
    local o = setmetatable({}, cls)
    o:setWantMouseEvents(false) -- MapMarkers.lua:131
    return o
end

-- X1: 沒裝 Extraction Mode／裝了但還沒有那個 class → 開局不得出錯
ExtractionMode = nil
mod.fireGameStart()
ExtractionMode = { ClientState = {} }
mod.fireGameStart()

-- X2: 它的 class 在本檔之後才建（OnTick 才掛 overlay）→ 開局才接得上
local Overlay = mod.derive(mod.ISPanel)
ExtractionMode = { MapOverlay = Overlay }
local worldOverlay = passiveInstance(Overlay)
assert(worldOverlay:onRightMouseUp(1, 2) == nil, "X2: 接上之前維持原版行為（回 nil）")
mod.clearCalls()
mod.fireGameStart()

-- X3: 世界地圖與小地圖兩個實例共用同一 class；右鍵按下/放開都要明確回 false，
--     且原版回呼照跑（副作用不得被吞）
local miniOverlay = passiveInstance(Overlay)
mod.clearCalls()
assert(worldOverlay:onRightMouseDown(1, 2) == false, "X3: 世界地圖 overlay 右鍵按下須回 false")
assert(worldOverlay:onRightMouseUp(1, 2) == false, "X3: 世界地圖 overlay 右鍵放開須回 false")
assert(miniOverlay:onRightMouseDown(1, 2) == false, "X3: 小地圖 overlay 同 class 亦須回 false")
assert(miniOverlay:onRightMouseUp(1, 2) == false, "X3: 小地圖 overlay 同 class 亦須回 false")
assert(table.concat(mod.calls, ",") == "base-rdown,base-rup,base-rdown,base-rup",
    "X3: 原版回呼須照常各跑一次（實得 " .. table.concat(mod.calls, ",") .. "）")
mod.clearCalls()

-- X4: 真的要吃滑鼠的實例（wantMouseEvents=true）不得被改成 false
local activeOverlay = setmetatable({}, Overlay)
activeOverlay:setWantMouseEvents(true)
assert(activeOverlay:onRightMouseDown(1, 2) == nil, "X4: 想吃滑鼠時 down 須維持原版回傳")
assert(activeOverlay:onRightMouseUp(1, 2) == nil, "X4: 想吃滑鼠時 up 須維持原版回傳")
mod.clearCalls()

-- X5: 回主選單再開一局（重複 OnGameStart）不得再包一層：行為不變、原版回呼只跑一次，
--     且一次右鍵只問一次 isWantMouseEvents（每疊一層就多問一次＝存檔讀檔幾十次後
--     鏈會無限長）
mod.fireGameStart()
mod.fireGameStart()
mod.clearCalls()
assert(worldOverlay:onRightMouseUp(1, 2) == false, "X5: 重複開局後行為不變")
assert(table.concat(mod.calls, ",") == "base-rup",
    "X5: 原版回呼仍只得跑一次（實得 " .. table.concat(mod.calls, ",") .. "）")
local readsBefore = mod.wantReads()
assert(activeOverlay:onRightMouseUp(1, 2) == nil, "X5: 想吃滑鼠的實例仍維持原版回傳")
assert(mod.wantReads() - readsBefore == 1,
    "X5: 重複開局不得再疊一層（一次右鍵問了 " .. (mod.wantReads() - readsBefore)
    .. " 次 isWantMouseEvents）")

-- X6: 父類回呼有明確回傳／副作用一律保留，只有 nil 才補 false
local sideFx = {}
local vanillaRightUp = mod.ISUIElement.onRightMouseUp
mod.ISUIElement.onRightMouseUp = function(self, x, y)
    sideFx[#sideFx + 1] = "up:" .. x .. "," .. y
    return true
end
local cls6 = mod.derive(mod.ISPanel)
ExtractionMode = { MapOverlay = cls6 }
mod.fireGameStart()
assert(passiveInstance(cls6):onRightMouseUp(7, 8) == true, "X6: 父類回 true 須原樣保留")
assert(sideFx[#sideFx] == "up:7,8", "X6: 父類副作用與座標須照常發生（實得 "
    .. tostring(sideFx[#sideFx]) .. "）")
mod.ISUIElement.onRightMouseUp = function(self, x, y) return false end
local cls6b = mod.derive(mod.ISPanel)
ExtractionMode = { MapOverlay = cls6b }
mod.fireGameStart()
assert(passiveInstance(cls6b):onRightMouseUp(1, 2) == false, "X6: 父類回 false 亦原樣保留")
mod.ISUIElement.onRightMouseUp = vanillaRightUp

-- X7: class 自己有 handler（rawget 有值）不得被覆蓋；兩個方法各自判斷、互不牽連
local cls7 = mod.derive(mod.ISPanel)
local ownDowns = 0
function cls7:onRightMouseDown(x, y) ownDowns = ownDowns + 1 end
ExtractionMode = { MapOverlay = cls7 }
mod.fireGameStart()
local o7 = passiveInstance(cls7)
local ownDownRet = o7:onRightMouseDown(1, 2)
assert(ownDownRet == nil and ownDowns == 1,
    "X7: 自訂 handler 須原封不動（實得 回傳 " .. tostring(ownDownRet)
    .. "、呼叫 " .. ownDowns .. " 次）")
assert(o7:onRightMouseUp(1, 2) == false, "X7: 另一個方法仍要獨立補上 false")

-- X8: 繼承來的不是原版那份（父類或別的 MOD 自訂）→ 不碰，免得改壞人家的語意
local base8 = mod.derive(mod.ISPanel)
function base8:onRightMouseUp(x, y) end -- 自訂但同樣回 nil：只能靠身分判斷
local cls8 = mod.derive(base8)
ExtractionMode = { MapOverlay = cls8 }
mod.fireGameStart()
assert(passiveInstance(cls8):onRightMouseUp(1, 2) == nil,
    "X8: 非原版的繼承 handler 不得被包（語意不明）")

-- X8b: class 自己的 slot 明確指回原版那份函式（rawget 有值、身分又相同）＝它已經自行
--      設定過，nil 語意是刻意的 → 不得改寫（只看身分會誤判成「沒人動過」）
local cls8b = mod.derive(mod.ISPanel)
cls8b.onRightMouseUp = mod.ISUIElement.onRightMouseUp
cls8b.onRightMouseDown = mod.ISUIElement.onRightMouseDown
ExtractionMode = { MapOverlay = cls8b }
mod.fireGameStart()
local o8b = passiveInstance(cls8b)
assert(o8b:onRightMouseUp(1, 2) == nil, "X8b: class 自訂過的 slot 須保留原本的 nil 語意")
assert(o8b:onRightMouseDown(1, 2) == nil, "X8b: down 同理")

-- X9: 沒登記在 ExtractionMode 的面板（原版 UI／別的 MOD）不受影響
local otherPanel = mod.derive(mod.ISPanel)
ExtractionMode = { MapOverlay = Overlay }
mod.fireGameStart()
assert(passiveInstance(otherPanel):onRightMouseUp(1, 2) == nil,
    "X9: 不相關面板須維持原版行為")
assert(passiveInstance(otherPanel):onRightMouseDown(1, 2) == nil, "X9: down 同理")
ExtractionMode = nil

print("test_worldmap_nav: OK（R1-R9＋RD1-RD3＋N1-N5＋L1-L4＋K1＋J1-J6＋X1-X9（含 X8b）：工具透傳/前手選單合併/自建/歸屬/"
    .. "殘留選單/行程選項閘/回呼分流/道路子選單與收藏優先/開圖重包/冪等/重包上限/加繪順序/log-once/工具鍵/"
    .. "手把A動作選單與準星提示/Extraction Mode 被動 overlay 右鍵放行）")
