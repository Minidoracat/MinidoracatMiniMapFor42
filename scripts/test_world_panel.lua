-- 世界地圖 MiniMap 圖層面板 A（_WorldPanel.lua）離線回歸測試。
-- 直接載入真實 _WorldPanel.lua 與主檔真實 Core.LAYER_MAPS（test:layer-maps），
-- 以貼近原版 ISUIElement／ISPanelJoypad／WorldMapOptions／ISTickBox／ISLabel／ISButton 的最小殼驗證：
--   W1: 三組標題（兩張地圖共用／世界地圖圖層／不受圖層總開關影響）與順序、縮排、每列 _minidoracatOption、
--       不往原版齒輪面板（WorldMapOptions）加列；
--   W2: 多人模式（WMSharedTargets、RemoteTrustedOnly）與選配選項（WMZoneLayer、WMMapBounds）；
--   W3: 停用列直接寫原因：動態查 Core.settingsEntryDisabledKey；沒有此函式時退回 Core.settingsEntryEnabled＋
--       ServerDisabled；WMLayers 總開關關時只停用第二組縮排列、不影響第三組；
--   W4: 高度上限＝螢幕高 70%；不超過時無捲軸（列直接掛 panel，既有 1080p E2E 相容）；超過時面板高精確等於
--       上限、內容放進可捲子面板（setScrollChildren(true)＋addScrollBars()＋vscroll）、不受 keepOnScreen
--       夾限、滑鼠滾輪可捲、手把透過 ISPanelJoypad:ensureVisible 捲動子面板、stencil 成對；
--   W5: 底部「完整設定...」鈕呼叫 Core.toggleSettingsWindow(map)、手把先還焦點給按鈕列、不呼 ISButton:setEnable、
--       不無條件掛 setISButtonForA/B/X/Y、prerender 畫底部分隔線；
--   W6: toggleWorldPanel 開關、關原版 optionsUI、手把焦點、勾選寫回 ModOptions＋apply＋save。
-- 用法：lua scripts/test_world_panel.lua [path/to/MinidoracatMiniMap_WorldPanel.lua]
local panelPath = arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_WorldPanel.lua"
local mainPath = panelPath:gsub("_WorldPanel%.lua$", ".lua")

local function readFile(p)
    local fh = assert(io.open(p, "rb"))
    local s = fh:read("*a"):gsub("\r\n", "\n")
    fh:close()
    return s
end

local panelSource = readFile(panelPath)
local mainSource = readFile(mainPath)
local layerMapsBody = assert(mainSource:match(
    "%-%- test:layer%-maps:start\n(.-)\n%-%- test:layer%-maps:end"),
    "找不到主檔 test:layer-maps 區段")

local compile = loadstring or load

local harness = [=[
local screenW, screenH = 1920, 1080
local fontH = 16
local clientMode = false
local optValues = {}
local optRegistered = {}
local applyCalls = 0
local saveCalls = 0
local toggleSettingsCalls = {}
local joypadFocusCalls = {}
local setEnableCalls = 0
local setISButtonCalls = 0
local vanillaOptionsCreateCalls = 0
local ensureVisibleCalls = 0
local nextElId = 1

local UIFont = { Small = "Small", Medium = "Medium" }
local function isClient() return clientMode end
local function getText(key) return tostring(key) end
local function getCore()
    return {
        getScreenWidth = function() return screenW end,
        getScreenHeight = function() return screenH end,
    }
end
local function getTextManager()
    return {
        getFontHeight = function() return fontH end,
        MeasureStringX = function(_, _, str) return #tostring(str) * math.floor(fontH * 0.55) end,
    }
end
local JoypadState = { players = {} }
local function setJoypadFocus(pn, target)
    joypadFocusCalls[#joypadFocusCalls + 1] = { pn = pn, target = target }
end
local PZAPI = {
    ModOptions = {
        save = function() saveCalls = saveCalls + 1 end,
    },
}

-- 最小 ISUIElement 殼：忠實模擬 getKeepOnScreen（parent==nil 時 setX/setY/setWidth/setHeight 夾進螢幕）
-- 與 scrollChildren／yScroll／stencil
local ISUIElement = {}
ISUIElement.__index = ISUIElement
function ISUIElement:derive(name)
    local cls = { Type = name }
    setmetatable(cls, { __index = self })
    cls.__index = cls
    return cls
end
function ISUIElement:new(x, y, w, h)
    local o = setmetatable({
        x = x or 0, y = y or 0, width = w or 0, height = h or 0,
        children = {}, childrenInOrder = {}, visible = true,
        scrollChildren = false, scrollWithParent = true,
        yScroll = 0, scrollHeight = 0,
        stencilBalance = 0, repaintCount = 0, draws = {},
        javaObject = {
            renderClipped = true,
            setRenderClippedChildren = function(jo, v) jo.renderClipped = v end,
        },
    }, self)
    return o
end
function ISUIElement:initialise() end
function ISUIElement:instantiate()
    if self.createChildren and not self._instantiated then
        self._instantiated = true
        self:createChildren()
    end
end
function ISUIElement:getKeepOnScreen()
    if self.keepOnScreen ~= nil then return self.keepOnScreen end
    return self.parent == nil
end
function ISUIElement:setX(x)
    local xs = x
    if self:getKeepOnScreen() then xs = math.max(0, math.min(x, screenW - self.width)) end
    self.x = xs
end
function ISUIElement:setY(y)
    local ys = y
    if self:getKeepOnScreen() then ys = math.max(0, math.min(y, screenH - self.height)) end
    self.y = ys
end
function ISUIElement:setWidth(w)
    self.width = w
    if self:getKeepOnScreen() then self.x = math.max(0, math.min(self.x, screenW - self.width)) end
end
function ISUIElement:setHeight(h)
    self.height = h
    if self:getKeepOnScreen() then self.y = math.max(0, math.min(self.y, screenH - self.height)) end
end
function ISUIElement:getX() return self.x end
function ISUIElement:getY() return self.y end
function ISUIElement:getWidth() return self.width end
function ISUIElement:getHeight() return self.height end
function ISUIElement:getRight() return self.x + self.width end
function ISUIElement:getBottom() return self.y + self.height end
function ISUIElement:getAbsoluteX()
    local ax = self.x
    if self.parent then ax = ax + self.parent:getAbsoluteX() end
    return ax
end
function ISUIElement:getAbsoluteY()
    local ay = self.y
    if self.parent then
        ay = ay + self.parent:getAbsoluteY()
        if self.parent.scrollChildren and self.scrollWithParent then
            ay = ay + (self.parent:getYScroll() or 0)
        end
    end
    return ay
end
function ISUIElement:setVisible(v) self.visible = v == true end
function ISUIElement:isVisible() return self.visible == true end
function ISUIElement:isReallyVisible()
    if not self.visible then return false end
    if self.parent then return self.parent:isReallyVisible() end
    return true
end
function ISUIElement:isMouseOver() return self._mouseOver == true end
function ISUIElement:addChild(child)
    if not child._instantiated then child:instantiate() end
    if not child.ID then child.ID = nextElId; nextElId = nextElId + 1 end
    self.children[child.ID] = child
    self.childrenInOrder[#self.childrenInOrder + 1] = child
    child.parent = self
    return child
end
function ISUIElement:removeChild(child)
    if child.ID then self.children[child.ID] = nil end
    for i = #self.childrenInOrder, 1, -1 do
        if self.childrenInOrder[i] == child then table.remove(self.childrenInOrder, i) end
    end
    child.parent = nil
end
function ISUIElement:getChildren() return self.children end
function ISUIElement:getChildrenInOrder() return self.childrenInOrder end
function ISUIElement:noBackground() self.background = false; return self end
function ISUIElement:setScrollChildren(b) self.scrollChildren = b == true end
function ISUIElement:getScrollChildren() return self.scrollChildren end
function ISUIElement:setScrollHeight(h) self.scrollHeight = h end
function ISUIElement:getScrollHeight() return self.scrollHeight end
function ISUIElement:getScrollAreaHeight() return self.height end
function ISUIElement:getYScroll() return self.yScroll end
function ISUIElement:setYScroll(y)
    local maxScroll = math.max(0, self.scrollHeight - self:getScrollAreaHeight())
    if -y > maxScroll then y = -maxScroll end
    if -y < 0 then y = 0 end
    self.yScroll = y
end
function ISUIElement:addScrollBars()
    local bar = ISUIElement:new(self.width - 16, 0, 17, self.height)
    bar.scrollWithParent = false
    bar.Type = "ISScrollBar"
    self.vscroll = bar
    self:addChild(bar)
end
function ISUIElement:setStencilRect(x, y, w, h) self.stencilBalance = self.stencilBalance + 1 end
function ISUIElement:clearStencilRect() self.stencilBalance = self.stencilBalance - 1 end
function ISUIElement:repaintStencilRect(x, y, w, h) self.repaintCount = self.repaintCount + 1 end
function ISUIElement:drawRect(x, y, w, h, a, r, g, b)
    self.draws[#self.draws + 1] = { kind = "rect", x = x, y = y, w = w, h = h }
end
function ISUIElement:prerender() end
function ISUIElement:render() end

local ISPanelJoypad = ISUIElement:derive("ISPanelJoypad")
function ISPanelJoypad:new(x, y, w, h)
    local o = ISUIElement.new(self, x, y, w, h)
    o.joypadButtonsY = {}
    o.allJoypadButtons = {}
    o.joypadIndex = 1
    o.joypadIndexY = 1
    return o
end
function ISPanelJoypad:insertNewLineOfButtons(b1)
    local row = { b1 }
    self.joypadButtonsY[#self.joypadButtonsY + 1] = row
    self.allJoypadButtons[#self.allJoypadButtons + 1] = b1
    return row
end
function ISPanelJoypad:getVisibleChildren(idxY)
    local out = {}
    local row = self.joypadButtonsY[idxY]
    if row then
        for _, c in ipairs(row) do
            if c:isReallyVisible() then out[#out + 1] = c end
        end
    end
    return out
end
function ISPanelJoypad:setISButtonForA() setISButtonCalls = setISButtonCalls + 1 end
function ISPanelJoypad:setISButtonForB() setISButtonCalls = setISButtonCalls + 1 end
function ISPanelJoypad:setISButtonForX() setISButtonCalls = setISButtonCalls + 1 end
function ISPanelJoypad:setISButtonForY() setISButtonCalls = setISButtonCalls + 1 end
-- 照抄原版 ISPanelJoypad:ensureVisible（ISPanelJoypad.lua:731-745）
function ISPanelJoypad:ensureVisible()
    ensureVisibleCalls = ensureVisibleCalls + 1
    if not self.joyfocus then return end
    local children = self:getVisibleChildren(self.joypadIndexY)
    local child = children[self.joypadIndex]
    if not child then return end
    local y = child:getAbsoluteY() - self:getAbsoluteY() - self:getYScroll()
    if 40 + child:getHeight() + 40 > self:getHeight() then
        self:setYScroll(0 - y)
    elseif y - 40 < 0 - self:getYScroll() then
        self:setYScroll(0 - y + 40)
    elseif y + child:getHeight() + 40 > 0 - self:getYScroll() + self:getHeight() then
        local yScroll = 0 - (y + child:getHeight() + 40 - self:getHeight())
        self:setYScroll(yScroll)
    end
end

local WorldMapOptions = ISPanelJoypad:derive("WorldMapOptions")
function WorldMapOptions:new(x, y, w, h, map)
    local o = ISPanelJoypad.new(self, x, y, w, h)
    o.map = map
    o.resizable = false
    o.titleBarFont = UIFont.Small
    return o
end
function WorldMapOptions:titleBarHeight() return math.max(16, fontH + 1) end
function WorldMapOptions:resizeWidgetHeight() return math.floor((fontH + 6) / 2) + 2 end
function WorldMapOptions:createChildren() vanillaOptionsCreateCalls = vanillaOptionsCreateCalls + 1 end
function WorldMapOptions:prerender() self._vanillaPrerendered = true end

local ISTickBox = ISUIElement:derive("ISTickBox")
function ISTickBox:new(x, y, w, h, name, target, method)
    local o = ISUIElement.new(self, x, y, w, h)
    o.options = {}
    o.selected = {}
    o.disabledOptions = {}
    o.leftMargin = 0
    o.boxSize = h
    o.textGap = 10
    o.itemHgt = math.max(o.boxSize, fontH)
    o.font = UIFont.Small
    o.isTickBox = true
    o.changeOptionTarget = target
    o.changeOptionMethod = method
    return o
end
function ISTickBox:addOption(name)
    self.options[#self.options + 1] = name
    self:setHeight(#self.options * (self.itemHgt + 10) - 10)
    return #self.options
end
function ISTickBox:setWidthToFit()
    local maxW = 0
    for _, name in ipairs(self.options) do
        local w = self.leftMargin + self.boxSize + self.textGap + getTextManager():MeasureStringX(self.font, name)
        if w > maxW then maxW = w end
    end
    self:setWidth(maxW)
end
function ISTickBox:setSelected(idx, val) self.selected[idx] = val end
function ISTickBox:disableOption(name, dis) self.disabledOptions[name] = dis end
function ISTickBox:click()
    if self.disabledOptions[self.options[1]] then return end
    local nextVal = not (self.selected[1] == true)
    self.selected[1] = nextVal
    if self.changeOptionMethod then
        self.changeOptionMethod(self.changeOptionTarget, 1, nextVal)
    end
end

local ISLabel = ISUIElement:derive("ISLabel")
function ISLabel:new(x, y, h, name, r, g, b, a, font, bLeft)
    local o = ISUIElement.new(self, x, y, getTextManager():MeasureStringX(font or UIFont.Small, name), h)
    o.name = name
    o.r, o.g, o.b, o.a = r, g, b, a
    o.font = font or UIFont.Small
    o.left = bLeft
    return o
end

local ISButton = ISUIElement:derive("ISButton")
function ISButton:new(x, y, w, h, title, target, onclick)
    local o = ISUIElement.new(self, x, y, w, h)
    o.title = title
    o.target = target
    o.onclick = onclick
    o.enable = true
    o.isButton = true
    o.backgroundColor = { r = 0, g = 0, b = 0, a = 1 }
    o.borderColor = { r = 0.7, g = 0.7, b = 0.7, a = 1 }
    return o
end
function ISButton:setEnable(v)
    setEnableCalls = setEnableCalls + 1
    self.enable = v
end

local function getBoolOption(id, default)
    if optValues[id] ~= nil then return optValues[id] end
    return default
end

local Core = { ready = true }
Core.getBoolOption = getBoolOption
Core.modOptions = {
    getOption = function(_, id)
        if not optRegistered[id] then return nil end
        return {
            setValue = function(_, v) optValues[id] = v end,
            getValue = function() return optValues[id] end,
        }
    end,
    apply = function() applyCalls = applyCalls + 1 end,
}
Core.toggleSettingsWindow = function(map)
    toggleSettingsCalls[#toggleSettingsCalls + 1] = map
end
MinidoracatMiniMapCore = Core
]=]

local tail = [=[
return {
    Core = Core,
    WorldMapOptions = WorldMapOptions,
    ISUIElement = ISUIElement,
    ISPanelJoypad = ISPanelJoypad,
    JoypadState = JoypadState,
    setScreen = function(w, h) screenW, screenH = w, h end,
    setFontH = function(h) fontH = h end,
    setClient = function(v) clientMode = v end,
    setOpt = function(id, val, reg)
        if reg ~= nil then optRegistered[id] = reg end
        if val ~= nil then optValues[id] = val end
    end,
    resetOptions = function(extra)
        for k in pairs(optRegistered) do optRegistered[k] = nil end
        for k in pairs(optValues) do optValues[k] = nil end
        -- 註冊本 MOD 基本選項（無 addon：不註冊 WMZoneLayer／WMMapBounds）
        optRegistered.MapImagery = true
        optRegistered.WMLayers = true
        optRegistered.RemoteTrustedOnly = true
        for _, entry in pairs(Core.LAYER_MAPS) do
            local id = entry[2].id
            if id ~= "WMZoneLayer" and id ~= "WMMapBounds" then
                optRegistered[id] = true
            end
        end
        if extra then
            for _, id in ipairs(extra) do optRegistered[id] = true end
        end
    end,
    getOptVal = function(id) return optValues[id] end,
    applyCalls = function() return applyCalls end,
    saveCalls = function() return saveCalls end,
    toggleSettingsCalls = toggleSettingsCalls,
    clearToggleSettings = function() for i = #toggleSettingsCalls, 1, -1 do toggleSettingsCalls[i] = nil end end,
    joypadFocusCalls = joypadFocusCalls,
    clearJoypadFocus = function() for i = #joypadFocusCalls, 1, -1 do joypadFocusCalls[i] = nil end end,
    setEnableCalls = function() return setEnableCalls end,
    setISButtonCalls = function() return setISButtonCalls end,
    vanillaOptionsCreateCalls = function() return vanillaOptionsCreateCalls end,
    ensureVisibleCalls = function() return ensureVisibleCalls end,
    resetEnsureVisible = function() ensureVisibleCalls = 0 end,
}
]=]

local mod = assert(compile(harness .. "\n" .. layerMapsBody .. "\n" .. panelSource .. "\n" .. tail, "world-panel"))()

local function mkMap(pn)
    local map = mod.ISUIElement:new(0, 0, 1920, 1080)
    map.playerNum = pn or 0
    map.buttonPanel = mod.ISUIElement:new(1200, 1020, 700, 50)
    map:addChild(map.buttonPanel)
    local btn = mod.ISUIElement:new(400, 0, 48, 48)
    map.buttonPanel:addChild(btn)
    return map, btn
end

-- 依畫面順序收集子樹內的群組標題、選項列與停用原因標籤
local function collectUI(panel)
    local host = panel._scroll or panel
    local groups, rows, reasons = {}, {}, {}
    for _, c in ipairs(host:getChildrenInOrder()) do
        if c._minidoracatGroup then groups[#groups + 1] = c end
        if c._minidoracatOption then rows[#rows + 1] = c end
        if c._minidoracatDisabledFor then reasons[c._minidoracatDisabledFor] = c end
    end
    return groups, rows, reasons
end

local function rowIds(rows)
    local out = {}
    for i, r in ipairs(rows) do out[i] = r._minidoracatOption end
    return table.concat(out, ",")
end

--------------------------------------------------------------------------------
-- W1: 三組標題與順序、縮排、每列 _minidoracatOption、不碰原版齒輪面板
--------------------------------------------------------------------------------
mod.setScreen(1920, 1080)
mod.setFontH(16)
mod.setClient(false)
mod.resetOptions()
mod.Core.settingsEntryDisabledKey = nil
mod.Core.settingsEntryEnabled = nil
local map, btn = mkMap(0)
mod.Core.toggleWorldPanel(map, btn)
local panel = map._minidoracatWorldPanel
assert(panel ~= nil and panel:isVisible(), "W1: 面板須開啟並可見")
assert(mod.vanillaOptionsCreateCalls() == 0, "W1: 不得呼叫或污染原版 WorldMapOptions:createChildren")
assert(panel._scroll == nil, "W1: 1080p 標準字級不超過 70% 上限，不建捲軸子面板")

local groups, rows = collectUI(panel)
assert(#groups == 3, "W1: 須有三組標題（實得 " .. #groups .. "）")
assert(groups[1]._minidoracatGroup == "UI_MinidoracatMiniMap_WmGroupShared"
    and groups[2]._minidoracatGroup == "UI_MinidoracatMiniMap_WmGroupLayers"
    and groups[3]._minidoracatGroup == "UI_MinidoracatMiniMap_WmGroupOther",
    "W1: 三組標題順序須為共用→世界地圖圖層→不受圖層總開關影響")
assert(groups[1].name == "UI_MinidoracatMiniMap_WmGroupShared"
    and groups[2].name == "UI_MinidoracatMiniMap_WmGroupLayers"
    and groups[3].name == "UI_MinidoracatMiniMap_WmGroupOther",
    "W1: 標題文字須用對應翻譯鍵")
assert(groups[1]:getY() < groups[2]:getY() and groups[2]:getY() < groups[3]:getY(),
    "W1: 三組標題 y 須嚴格由上而下遞增")

local wantSP = "MapImagery,WMLayers,WMPoiIcons,TintOnWorld,WMParkingLayer,WMPumpLayer,WMZombieDots,WMAnimalWild,"
    .. "WMAnimalLivestock,WMVehicleDots,SafehouseOnWorld,WMPlaces,WMNavRoute,WMCustomRoads,WMSketch"
assert(rowIds(rows) == wantSP, "W1: 單機列順序須符合 Core.LAYER_MAPS（實得 " .. rowIds(rows) .. "）")

-- 驗證每列都在正確群組的 y 區間內，且第 2 組 8 列縮排、其餘不縮排
local byId = {}
for i, r in ipairs(rows) do
    assert(type(r._minidoracatOption) == "string" and r._minidoracatOption ~= "", "W1: 每列須保留 _minidoracatOption")
    byId[r._minidoracatOption] = r
    if i > 1 then assert(r:getY() > rows[i - 1]:getY(), "W1: 列 y 須遞增") end
end
assert(byId.MapImagery:getY() > groups[1]:getY() and byId.MapImagery:getY() < groups[2]:getY(),
    "W1: 圖片化地圖須在第一組內")
assert(byId.WMLayers:getY() > groups[2]:getY() and byId.SafehouseOnWorld:getY() < groups[3]:getY(),
    "W1: 地圖圖層與其子項須在第二組內")
assert(byId.WMPlaces:getY() > groups[3]:getY(), "W1: 不受總開關影響的列須在第三組內")
local indented = 0
for _, r in ipairs(rows) do
    if r:getX() > byId.WMLayers:getX() then indented = indented + 1 end
end
assert(indented == 9, "W1: 單機無區域 addon 時第二組須有 9 列縮排（實得 " .. indented .. "）")
assert(byId.WMPlaces:getX() == byId.WMLayers:getX() and byId.MapImagery:getX() == byId.WMLayers:getX(),
    "W1: 第一組與第三組不得縮排")
assert(byId.WMSharedTargets == nil and byId.RemoteTrustedOnly == nil,
    "W1: 單機不得列多人限定項")

--------------------------------------------------------------------------------
-- W2: 多人模式與選配項目（區域 addon、地圖包框線）
--------------------------------------------------------------------------------
mod.setClient(true)
mod.resetOptions({ "WMZoneLayer", "WMMapBounds" })
map, btn = mkMap(0)
mod.Core.toggleWorldPanel(map, btn)
local g2, r2 = collectUI(map._minidoracatWorldPanel)
assert(#g2 == 3, "W2: 多人仍為三組")
local ids2 = rowIds(r2)
assert(ids2:find("WMPumpLayer,WMZoneLayer,WMZombieDots", 1, true), "W2: 區域 addon 列在加油機後、殭屍前")
assert(ids2:find("WMSketch,WMSharedTargets,WMMapBounds,RemoteTrustedOnly", 1, true),
    "W2: 多人分享目標、MOD 地圖框線與只看陣營安全屋列在第三組尾端（實得 " .. ids2 .. "）")

--------------------------------------------------------------------------------
-- W3: 停用列直接寫原因（Core.settingsEntryDisabledKey 優先；缺席退回 ServerDisabled）
--------------------------------------------------------------------------------
mod.setClient(true)
mod.resetOptions()
-- W3a: Core.settingsEntryDisabledKey 存在，回傳各種具體停用原因鍵
mod.Core.settingsEntryDisabledKey = function(entry, pn)
    if entry.id == "WMVehicleDots" then return "UI_MinidoracatMiniMap_ServerDisabled" end
    if entry.id == "WMAnimalLivestock" then return "UI_MinidoracatMiniMap_LivestockHiddenBySandbox" end
    if entry.id == "SafehouseOnWorld" then return "UI_MinidoracatMiniMap_SafehouseHiddenBySandbox" end
    return nil
end
mod.Core.settingsEntryEnabled = function() error("W3a: settingsEntryDisabledKey 存在時不應改走 settingsEntryEnabled") end
map, btn = mkMap(0)
mod.Core.toggleWorldPanel(map, btn)
local _, r3a, why3a = collectUI(map._minidoracatWorldPanel)
assert(why3a.WMVehicleDots and why3a.WMVehicleDots.name == "UI_MinidoracatMiniMap_ServerDisabled",
    "W3a: 載具停用列須直接顯示 ServerDisabled")
assert(why3a.WMAnimalLivestock and why3a.WMAnimalLivestock.name == "UI_MinidoracatMiniMap_LivestockHiddenBySandbox",
    "W3a: 牲畜停用列須直接顯示 LivestockHiddenBySandbox")
assert(why3a.SafehouseOnWorld and why3a.SafehouseOnWorld.name == "UI_MinidoracatMiniMap_SafehouseHiddenBySandbox",
    "W3a: 安全屋停用列須直接顯示 SafehouseHiddenBySandbox")
assert(why3a.WMPoiIcons == nil and why3a.WMPlaces == nil, "W3a: 未停用列不得出現停用原因文字")
local r3aMap = {}
for _, r in ipairs(r3a) do r3aMap[r._minidoracatOption] = r end
assert(r3aMap.WMAnimalLivestock.tooltip == "UI_MinidoracatMiniMap_LivestockHiddenBySandbox",
    "W3a: 停用列 tooltip 須同原因鍵")
-- prerender 同步停用與 WMLayers 總開關
mod.setOpt("WMLayers", true)
r3aMap.WMVehicleDots:prerender()
r3aMap.WMPoiIcons:prerender()
r3aMap.WMPlaces:prerender()
assert(r3aMap.WMVehicleDots.disabledOptions[r3aMap.WMVehicleDots.options[1]] == true, "W3a: 停用列須禁用勾選")
assert(r3aMap.WMPoiIcons.disabledOptions[r3aMap.WMPoiIcons.options[1]] == false, "W3a: 可用圖層不禁用")
mod.setOpt("WMLayers", false)
r3aMap.WMPoiIcons:prerender()
r3aMap.WMPlaces:prerender()
assert(r3aMap.WMPoiIcons.disabledOptions[r3aMap.WMPoiIcons.options[1]] == true,
    "W3a: WMLayers 關時第二組縮排列禁用")
assert(r3aMap.WMPlaces.disabledOptions[r3aMap.WMPlaces.options[1]] == false,
    "W3a: WMLayers 關時第三組不受影響")
mod.setOpt("WMLayers", true)

-- W3b: Core.settingsEntryDisabledKey 不存在 → 退回 Core.settingsEntryEnabled＋ServerDisabled
mod.Core.settingsEntryDisabledKey = nil
mod.Core.settingsEntryEnabled = function(entry, pn)
    return entry.id ~= "WMVehicleDots"
end
map, btn = mkMap(0)
mod.Core.toggleWorldPanel(map, btn)
local _, r3b, why3b = collectUI(map._minidoracatWorldPanel)
assert(why3b.WMVehicleDots and why3b.WMVehicleDots.name == "UI_MinidoracatMiniMap_ServerDisabled",
    "W3b: 沒有 settingsEntryDisabledKey 時停用列須退回 ServerDisabled")
assert(why3b.WMAnimalLivestock == nil, "W3b: 未停用列無原因文字")
local r3bVeh
for _, r in ipairs(r3b) do if r._minidoracatOption == "WMVehicleDots" then r3bVeh = r end end
assert(r3bVeh and r3bVeh.tooltip == "UI_MinidoracatMiniMap_ServerDisabled", "W3b: tooltip 同步退回 ServerDisabled")
mod.Core.settingsEntryEnabled = nil

--------------------------------------------------------------------------------
-- W4: 螢幕高 70% 上限與可捲子面板＋捲軸＋手把 ensureVisible＋滾輪＋stencil
--     以 720p＋大字級（fontH=28，內容總高超過整張螢幕高 720）同時驗證 keepOnScreen 不夾疊列
--------------------------------------------------------------------------------
mod.setScreen(1280, 720) -- 70% 上限 = 504；大字級內容總高 > 720 必觸發捲動與 keepOnScreen 邊界
mod.setFontH(28)
mod.setClient(true)
mod.resetOptions({ "WMZoneLayer", "WMMapBounds" })
map, btn = mkMap(0)
map.width, map.height = 1280, 720
map.buttonPanel:setY(660)
mod.Core.toggleWorldPanel(map, btn)
local sp = map._minidoracatWorldPanel
local wantMaxH = math.floor(720 * 7 / 10)
assert(sp:getHeight() == wantMaxH,
    "W4: 內容超過螢幕 70% 時面板高須等於上限 " .. wantMaxH .. "（實得 " .. sp:getHeight() .. "）")
local scroll = sp._scroll
assert(scroll ~= nil, "W4: 超過上限時須建立可捲子面板")
assert(scroll:getScrollChildren() == true, "W4: 子面板須呼叫 setScrollChildren(true)")
assert(scroll.vscroll ~= nil, "W4: 子面板須呼叫 addScrollBars() 建立捲軸")
assert(scroll:getScrollHeight() > 720 and scroll:getScrollHeight() > scroll:getHeight(),
    "W4: 大字級捲動內容高須超過螢幕高與可視區高（scrollH=" .. scroll:getScrollHeight() .. " viewH=" .. scroll:getHeight() .. "）")

-- 檢查子面板內所有列都保有 _minidoracatOption 且 y 嚴格遞增（不受 keepOnScreen 夾限）
local sg, sr = collectUI(sp)
assert(#sg == 3 and #sr == 19, "W4: 捲動模式下三組與 19 列完整保留（實得 groups=" .. #sg .. " rows=" .. #sr .. "）")
for i = 2, #sr do
    assert(sr[i]:getY() > sr[i - 1]:getY(),
        "W4: 子面板內列 y 須嚴格遞增，不得被 keepOnScreen 夾疊（第 " .. i .. " 列）")
end
-- 底部按鈕在 scroll 外、在面板內底部可見
assert(sp._settingsBtn and sp._settingsBtn.parent == sp and sp._settingsBtn:getBottom() <= sp:getHeight(),
    "W4: 完整設定鈕須固定在面板底部、不在可捲子面板內")

-- 滾輪捲動
assert(scroll:getYScroll() == 0, "W4: 初始 yScroll＝0")
assert(scroll:onMouseWheel(1) == true and scroll:getYScroll() < 0, "W4: 向下滾輪須捲動並回 true")
scroll:setYScroll(0)

-- 手把 ensureVisible：焦點移到最底一列勾選時捲動子面板
mod.resetEnsureVisible()
sp.joyfocus = { player = 0 }
sp.joypadIndexY = #sr -- 最後一列勾選（在 scroll 內最底下）
sp.joypadIndex = 1
sp:ensureVisible()
assert(mod.ensureVisibleCalls() == 1 and scroll:getYScroll() < 0,
    "W4: 手把移到捲動區底部列須經 ISPanelJoypad:ensureVisible 捲下子面板（yScroll=" .. scroll:getYScroll() .. "）")
assert(scroll.joyfocus == nil, "W4: ensureVisible 完畢須還原 scroll.joyfocus")
-- 焦點移到底部「完整設定...」鈕（scroll 外）：不得錯捲
local prevScroll = scroll:getYScroll()
sp.joypadIndexY = #sr + 1
sp:ensureVisible()
assert(scroll:getYScroll() == prevScroll, "W4: 焦點在 scroll 外按鈕時不動子面板捲動")
-- 單欄手把上下導覽跳過幾何投影
assert(sp:findNextNavigableChildY() == nil, "W4: 單欄面板須跳過幾何投影以免跨捲動邊界亂跳")

-- stencil 成對
scroll:prerender()
assert(scroll.stencilBalance == 1, "W4: scroll prerender 須設 stencil")
scroll:render()
assert(scroll.stencilBalance == 0 and scroll.repaintCount == 1,
    "W4: scroll render 須 clearStencilRect＋repaintStencilRect")

--------------------------------------------------------------------------------
-- W5: 底部「完整設定...」呼叫 Core.toggleSettingsWindow、不呼 setEnable、畫分隔線
--------------------------------------------------------------------------------
mod.clearToggleSettings()
mod.clearJoypadFocus()
local sBtn = sp._settingsBtn
assert(sBtn.title == "UI_MinidoracatMiniMap_WmFullSettings" and sBtn._minidoracatFullSettings == true,
    "W5: 底部按鈕須使用 WmFullSettings 鍵")
assert(sp.joypadButtonsY[#sp.joypadButtonsY][1] == sBtn, "W5: 完整設定鈕須排在手把清單最後一列")
-- prerender 畫分隔線
sp.draws = {}
sp:prerender()
assert(sp._vanillaPrerendered == true and #sp.draws == 1 and sp.draws[1].y == sp._footerSepY,
    "W5: Panel:prerender 須呼原版並畫底部分隔線")
-- 手把焦點下按「完整設定...」：先收面板、還焦點給按鈕列，再呼叫 toggleSettingsWindow(map)
sBtn.onclick(sBtn.target, sBtn)
assert(sp:isVisible() == false, "W5: 點擊完整設定後收起快速面板")
assert(#mod.joypadFocusCalls == 1 and mod.joypadFocusCalls[1].pn == 0
    and mod.joypadFocusCalls[1].target == map.buttonPanel,
    "W5: 手把開啟時須先還焦點給 buttonPanel，讓設定視窗記住正確 prevFocus")
assert(#mod.toggleSettingsCalls == 1 and mod.toggleSettingsCalls[1] == map,
    "W5: 完整設定須呼叫 Core.toggleSettingsWindow(self.map) 一次")

assert(mod.setEnableCalls() == 0, "W5: 不得呼叫 ISButton:setEnable（實得 " .. mod.setEnableCalls() .. "）")
assert(mod.setISButtonCalls() == 0, "W5: 不得無條件呼叫 setISButtonForA/B/X/Y")

--------------------------------------------------------------------------------
-- W6: 開關切換、關閉原版 optionsUI、手把焦點與選項寫入
--------------------------------------------------------------------------------
mod.setScreen(1920, 1080)
mod.setFontH(16)
mod.setClient(false)
mod.resetOptions()
mod.clearJoypadFocus()
map, btn = mkMap(0)
map.optionsUI = mod.ISUIElement:new(0, 0, 200, 200)
mod.JoypadState.players[1] = { player = 0 }
mod.Core.toggleWorldPanel(map, btn)
local p6 = map._minidoracatWorldPanel
assert(p6:isVisible() and not map.optionsUI:isVisible(), "W6: 開啟面板須收起原版 optionsUI")
assert(#mod.joypadFocusCalls == 1 and mod.joypadFocusCalls[1].target == p6, "W6: 有手把時開窗設焦點")
-- 點擊勾選：寫回 ModOptions＋apply＋save
local _, r6 = collectUI(p6)
local beforeApply, beforeSave = mod.applyCalls(), mod.saveCalls()
r6[1]:prerender()
r6[1]:click()
assert(mod.getOptVal("MapImagery") == false, "W6: 勾選回呼須寫入選項值")
assert(mod.applyCalls() == beforeApply + 1 and mod.saveCalls() == beforeSave + 1,
    "W6: 寫入須呼叫 apply 與 PZAPI.ModOptions:save")
-- 再點一次按鈕＝關掉
mod.Core.toggleWorldPanel(map, btn)
assert(not p6:isVisible(), "W6: 再次呼叫 toggleWorldPanel 須收起面板")
mod.JoypadState.players[1] = nil

print("test_world_panel: OK（W1-W6：三組標題與順序/多人與選配列/停用原因動態查與退回/70%上限與捲軸手把捲動/完整設定與禁setEnable/開關與寫回）")
