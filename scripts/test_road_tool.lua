-- 道路工具（MinidoracatMiniMap_RoadTool.lua）離線回歸：整檔載入真模組，原版工具基底照
-- ISWorldMapSymbols.lua:11-88 的語意換成假件，地圖投影用固定比例。守的是玩家看得到的錯：
-- 拖曳地圖被當成加點、復原、點選單內容、吸附（Shift、中間點）、存檔提醒（free、30 格外、急彎）、
-- 離開時草稿留著、存出去的路 RoadData 收得下（零長度段、每段資料筆數）。
-- 用法：lua scripts/test_road_tool.lua
local PATH = "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/"
    .. "MinidoracatMiniMap_RoadTool.lua"
local f = assert(io.open(PATH, "rb"))
local source = f:read("*a")
f:close()

local failures, total = 0, 0
local function check(cond, msg)
    total = total + 1
    if not cond then
        failures = failures + 1
        print("FAIL " .. msg)
    end
end

--------------------------------------------------------------------------------
-- 假環境
--------------------------------------------------------------------------------
local calls = {}
local shift = false
local nearest = nil -- function(pn, x, y, maxDist) -> 結果
local Core = { ready = true }
Core.navNearestRoad = function(pn, x, y, maxDist, skip)
    calls[#calls + 1] = "near:" .. tostring(skip)
    return nearest and nearest(pn, x, y, maxDist) or nil
end
local drafts = {}
Core.roadsSetDraft = function(pn, d) drafts[#drafts + 1] = d end
Core.roadsClearDraft = function(pn) calls[#calls + 1] = "clearDraft" end
local store = {}
Core.roadsGet = function(pn, id)
    local r = store[id]
    if not r then return nil end
    local c = {}
    for k, v in pairs(r) do c[k] = v end
    return c
end
local saved = {}
Core.roadsSave = function(pn, road)
    saved[#saved + 1] = road
    road.id = road.id or "r1"
    return true, road.id
end
Core.navMessage = function(pn, text, good) calls[#calls + 1] = "msg:" .. text end

-- ISBaseObject／ISWorldMapSymbolTool（ISWorldMapSymbols.lua:11-88）
local Base = {}
function Base:derive(t)
    local o = {}
    setmetatable(o, self)
    self.__index = self
    o.Type = t
    return o
end
function Base:new()
    local o = {}
    setmetatable(o, self)
    self.__index = self
    return o
end
local SymTool = Base:derive("ISWorldMapSymbolTool")
function SymTool:activate() end
function SymTool:deactivate() end
function SymTool:onMouseDown(x, y)
    self.dragging, self.dragMoved, self.dragStartX, self.dragStartY = true, false, x, y
    return false
end
function SymTool:onMouseUp() self.dragging = false; return false end
function SymTool:onMouseMove()
    if self.dragging and not self.dragMoved then
        local mx, my = self:getMouseX(), self:getMouseY()
        if math.abs(mx - self.dragStartX) > 4 and math.abs(my - self.dragStartY) > 4 then self.dragMoved = true end
    end
    return false
end
function SymTool:getMouseX() return self.mapUI:getMouseX() end
function SymTool:getMouseY() return self.mapUI:getMouseY() end
function SymTool:new(symbolsUI)
    local o = Base.new(self)
    o.symbolsUI, o.mapUI, o.mapAPI = symbolsUI, symbolsUI.mapUI, symbolsUI.mapAPI
    return o
end

-- 地圖：1 格＝2 px，原點在 (0,0)
local S = 2
local mapAPI = {}
function mapAPI:worldToUIX(x) return x * S end
function mapAPI:worldToUIY(_, y) return y * S end
function mapAPI:uiToWorldX(x) return x / S end
function mapAPI:uiToWorldY(_, y) return y / S end
function mapAPI:getCenterWorldX() return 200 end
function mapAPI:getCenterWorldY() return 150 end
local mouse = { x = 0, y = 0 }
local mouseRecent = false
local joypadFocus = nil
local setEnableCalls = 0
local mapUI = { width = 800, height = 600, kids = {} }
function mapUI:getMouseX() return mouse.x end
function mapUI:getMouseY() return mouse.y end
function mapAPI:centerOn() end
function mapAPI:setZoom() end
function mapUI:getAbsoluteX() return 0 end
function mapUI:getAbsoluteY() return 0 end
function mapUI:isVisible() return true end
function mapUI:addChild(c) c.parent = self; self.kids[#self.kids + 1] = c end
function mapUI:removeChild(c) c.parent = nil end
local symbolsUI = { mapUI = mapUI, mapAPI = mapAPI }
function symbolsUI:setCurrentTool(t)
    if t == self.currentTool then return end
    if self.currentTool then self.currentTool:deactivate() end
    self.currentTool = t
    if t then t:activate() end
end
mapUI.symbolsUI, mapUI.mapAPI, mapUI.playerNum = symbolsUI, mapAPI, 0

local menus = {}
local panels = {}
local function fakeElement(x, y, w, h)
    local e = { x = x, y = y, width = w, height = h, kids = {}, draws = {} }
    function e:initialise() end
    function e:instantiate() end
    function e:addChild(c) c.parent = self; self.kids[#self.kids + 1] = c end
    function e:removeChild(c) c.parent = nil end
    function e:setX(v) self.x = v end
    function e:setY(v) self.y = v end
    function e:setWidth(v) self.width = v end
    function e:setVisible(v) self.visible = v end
    function e:addToUIManager() panels[#panels + 1] = self; self.shown = true end
    function e:removeFromUIManager() self.shown = false end
    function e:bringToTop() end
    function e:insertNewLineOfButtons(...)
        self.joypadButtonsY = self.joypadButtonsY or {}
        self.joypadButtonsY[#self.joypadButtonsY + 1] = { ... }
    end
    function e:setISButtonForB(b) self.buttonB = b end
    function e:insertNewListOfButtons(list)
        self.joypadButtonsY = self.joypadButtonsY or {}
        self.joypadButtonsY[#self.joypadButtonsY + 1] = list
    end
    function e:setHeight(v) self.height = v end
    function e:setMaxTextLength() end
    function e:setPlaceholderText() end
    function e:drawRect(rx, ry, rw, rh, a, r, g, b)
        self.draws[#self.draws + 1] = { op = "rect", x = rx, y = ry, w = rw, h = rh, a = a, r = r, g = g, b = b }
    end
    function e:drawRectBorder(rx, ry, rw, rh, a, r, g, b)
        self.draws[#self.draws + 1] = { op = "border", x = rx, y = ry, w = rw, h = rh, a = a, r = r, g = g, b = b }
    end
    function e:drawText(txt, tx, ty, r, g, b, a, font)
        self.draws[#self.draws + 1] = { op = "text", text = txt, x = tx, y = ty, r = r, g = g, b = b, a = a, font = font }
    end
    function e:drawTextRight(txt, tx, ty, r, g, b, a, font)
        self.draws[#self.draws + 1] = { op = "textRight", text = txt, x = tx, y = ty, r = r, g = g, b = b, a = a, font = font }
    end
    function e:drawLine(_, x1, y1, x2, y2, wdt, a, r, g, b)
        self.draws[#self.draws + 1] = { op = "line", x1 = x1, y1 = y1, x2 = x2, y2 = y2, wdt = wdt, a = a, r = r, g = g, b = b }
    end
    function e:drawTextureScaledAspect(tex, tx, ty, tw, th, a, r, g, b)
        self.draws[#self.draws + 1] = { op = "tex", tex = tex, x = tx, y = ty, w = tw, h = th, a = a, r = r, g = g, b = b }
    end
    return e
end
local env = setmetatable({
    MinidoracatMiniMapCore = Core,
    ISWorldMapSymbolTool = SymTool,
    ISWorldMap_instance = mapUI,
    ISWorldMap = { ShowWorldMap = function() end },
    getText = function(key, ...)
        local n = select("#", ...)
        if n == 0 then return key end
        local parts = { key }
        for i = 1, n do parts[#parts + 1] = tostring((select(i, ...))) end
        return table.concat(parts, "|", 1, #parts)
    end,
    isShiftKeyDown = function() return shift end,
    wasMouseActiveMoreRecentlyThanJoypad = function() return mouseRecent end,
    setJoypadFocus = function(pn, target) joypadFocus = target end,
    JoypadState = { players = {} },
    Keyboard = { KEY_RETURN = 28, KEY_BACK = 14, KEY_ESCAPE = 1 },
    Joypad = { AButton = 0 },
    getSpecificPlayer = function() return {} end,
    ISContextMenu = { get = function(pn, x, y)
        local m = { options = {} }
        function m:addOption(name, target, fn, a, b)
            local o = { name = name, fn = fn, target = target, a = a, b = b }
            self.options[#self.options + 1] = o
            return o
        end
        menus[#menus + 1] = m
        return m
    end },
    print = function() end,
    -- 確認面板用的最小 UI 假件（版面不在這裡驗，只看按了哪顆會怎樣）
    getTextManager = function()
        return { getFontHeight = function() return 15 end, MeasureStringX = function(_, _, s) return #s * 7 end }
    end,
    getCore = function() return { getScreenWidth = function() return 1920 end } end,
    UIFont = { Small = 1, Medium = 2 },
    ISPanel = { new = function(_, x, y, w, h) return fakeElement(x, y, w, h) end, prerender = function() end },
    ISPanelJoypad = { new = function(_, x, y, w, h) return fakeElement(x, y, w, h) end },
    ISButton = { new = function(_, x, y, w, h, title, target, fn)
        local b = fakeElement(x, y, w, h)
        b.title, b.target, b.onclick, b.enable = title, target, fn, true
        b.backgroundColor = { r = 0, g = 0, b = 0, a = 1 }
        b.backgroundColorMouseOver = { r = 0.3, g = 0.3, b = 0.3, a = 1 }
        b.borderColor = { r = 0.7, g = 0.7, b = 0.7, a = 1 }
        b.textColor = { r = 1, g = 1, b = 1, a = 1 }
        b.textureColor = { r = 1, g = 1, b = 1, a = 1 }
        b.isBorderVisible = true
        -- 照原版 ISButton.lua:416-439 就地改寫色表（工具列不得每幀呼叫）
        function b:setEnable(v)
            setEnableCalls = setEnableCalls + 1
            self.enable = v
            if not self.borderColorEnabled then
                local bc, bg = self.borderColor, self.backgroundColor
                self.borderColorEnabled = { r = bc.r, g = bc.g, b = bc.b, a = bc.a }
                self.backgroundColorEnabled = { r = bg.r, g = bg.g, b = bg.b, a = bg.a }
            end
            if v then
                local bc, bg = self.borderColorEnabled, self.backgroundColorEnabled
                self.borderColor.r, self.borderColor.g, self.borderColor.b, self.borderColor.a = bc.r, bc.g, bc.b, bc.a
                self.backgroundColor.r, self.backgroundColor.g, self.backgroundColor.b, self.backgroundColor.a = bg.r, bg.g, bg.b, bg.a
            else
                self.borderColor.r, self.borderColor.g, self.borderColor.b, self.borderColor.a = 0.7, 0.1, 0.1, 0.7
                self.backgroundColor.r, self.backgroundColor.g, self.backgroundColor.b, self.backgroundColor.a = 0, 0, 0, 1
            end
        end
        return b
    end },
    ISTextEntryBox = { new = function(_, text, x, y, w, h)
        local b = fakeElement(x, y, w, h)
        function b:getText() return text end
        return b
    end },
}, { __index = _G })
assert(load(source, "=RoadTool", "t", env))()
local RT = Core.RoadTool
local realMakeBar = RT.makeBar -- B 段用真工具列驗樣式與 setEnable 防線
RT.makeBar = function() end -- 其餘段不測工具列外觀
local realOpenForm = RT.openForm -- E／G 段用真表單驗查詢參數與版面
RT.openForm = function(tool) calls[#calls + 1] = "form"; tool.form = {} end
RT.closeForm = function(tool) RT.closeConfirm(tool); tool.form = nil end

local function newTool(opts)
    local t = RT.Tool:new(symbolsUI)
    assert(t:setup(0, opts or { mode = "draw" }))
    symbolsUI:setCurrentTool(t)
    return t
end
local function click(t, wx, wy)
    mouse.x, mouse.y = wx * S, wy * S
    t:onMouseDown(mouse.x, mouse.y)
    return t:onMouseUp(mouse.x, mouse.y)
end
local function reset()
    symbolsUI:setCurrentTool(nil)
    for k in pairs(calls) do calls[k] = nil end
    for k in pairs(drafts) do drafts[k] = nil end
    for k in pairs(saved) do saved[k] = nil end
    nearest, shift = nil, false
end

--------------------------------------------------------------------------------
-- D. 拖曳門檻：任一軸超過 4 px 就是平移地圖，不加點（原版要兩軸都超過，水平拖會被當成點一下）
--------------------------------------------------------------------------------
check(RT.dragMoved(100, 100, 105, 100) and RT.dragMoved(100, 100, 100, 95), "D1 只動一軸超過 4 px 也算拖曳")
check(not RT.dragMoved(100, 100, 104, 104), "D1 兩軸都在 4 px 內不算拖曳")
do
    local t = newTool()
    mouse.x, mouse.y = 100, 100
    t:onMouseDown(100, 100)
    mouse.x = 120 -- 純水平拖
    check(t:onMouseMove(20, 0) == false, "D2 拖曳時照原版平移（onMouseMove 回 false）")
    local r = t:onMouseUp(120, 100)
    check(r == false and t:count() == 0, "D2 水平拖地圖放開後不得加點")
    check(click(t, 50, 50) == true and t:count() == 1, "D3 點一下才加點")
    reset()
end

--------------------------------------------------------------------------------
-- U. 復原：右鍵空白處、Backspace 都一步一步退；空了不出錯
--------------------------------------------------------------------------------
do
    local t = newTool()
    click(t, 10, 10); click(t, 20, 10); click(t, 30, 10)
    check(t:count() == 3, "U0 三次點擊三個點")
    mouse.x, mouse.y = 300, 300
    check(t:onRightMouseUp(300, 300) == true and t:count() == 2, "U1 右鍵空白處＝復原一點，並吃掉這次右鍵")
    check(t:onKeyRelease(14) == true and t:count() == 1, "U2 Backspace＝復原")
    t:undo()
    check(t:count() == 0 and t:undo() == false, "U3 復原到空再按不出錯")
    check(t:isKeyConsumed(28) and t:isKeyConsumed(14) and not t:isKeyConsumed(1),
        "U4 Enter／Backspace 不讓遊戲收到，Esc 留給原版關工具")
    reset()
end

--------------------------------------------------------------------------------
-- M. 點選單內容依模式與頭尾
--------------------------------------------------------------------------------
local function ops(items)
    local t = {}
    for i = 1, #items do t[i] = items[i].op .. (items[i].off and "(off)" or "") end
    return table.concat(t, ",", 1, #t)
end
local snap2 = { "snap", "snap" }
check(ops(RT.pointMenuItems("draw", 3, 3, snap2)) == "finish,delete,endFree", "M1 畫線的最後一點：完成、刪除、這端不接")
check(ops(RT.pointMenuItems("draw", 2, 3, snap2)) == "delete", "M2 畫線的中間點：只有刪除（不接道路只給頭尾）")
check(ops(RT.pointMenuItems("draw", 1, 3, snap2)) == "delete,endFree", "M3 畫線的第一點：沒有完成")
check(ops(RT.pointMenuItems("draw", 1, 1, snap2)) == "delete", "M4 只有一點：不列完成與接法")
check(ops(RT.pointMenuItems("edit", 2, 4, snap2)) == "move,delete", "M5 編輯中間點：移動、刪除")
check(ops(RT.pointMenuItems("edit", 4, 4, { "snap", "free" })) == "move,delete,endSnap",
    "M6 已設不接的端點改列「這端接上道路」")
check(ops(RT.pointMenuItems("review", 1, 2, snap2)) == "move,delete(off),endFree",
    "M7 只剩兩點時刪除灰掉（路至少兩點）")
do
    local t = newTool()
    click(t, 10, 10); click(t, 40, 10)
    mouse.x, mouse.y = 80, 20
    check(t:onRightMouseUp(80, 20) == true and #menus == 1 and t:count() == 2,
        "M8 右鍵在點上開點選單、不復原")
    local opt = menus[1].options[1]
    opt.fn(opt.target, opt.a, opt.b)
    check(calls[#calls] == "form", "M8 選「完成」開存檔表單")
    reset()
end

--------------------------------------------------------------------------------
-- S. 吸附：端點靠近道路吸過去；Shift 這一點不吸；上一個終點變成中間點時放回原位
--------------------------------------------------------------------------------
nearest = function(pn, x, y, maxDist)
    if y > 8 and y < 12 then return { x = x, y = 10, dist = math.abs(y - 10), name = "Mabel St", onRoad = true } end
end
do
    local t = newTool()
    click(t, 50, 11)
    check(t.pts[2] == 10, "S1 第一點靠近道路吸到路上")
    shift = true
    click(t, 80, 11)
    shift = false
    check(t.pts[4] == 11, "S2 按住 Shift 的點不吸附")
    t:undo()
    click(t, 80, 11)
    check(t.pts[4] == 10, "S3 新的終點吸附")
    click(t, 80, 60)
    check(t.pts[4] == 11 and t.pts[2] == 10, "S4 終點變中間點後放回畫的位置，起點仍接著道路")
    check(t:count() == 3 and t.segW == nil, "S5 畫的路不帶每段資料（存檔時才填）")
    reset()
end
do
    nearest = function(_, x, y, maxDist)
        local d = math.abs(y - 5283)
        if d <= maxDist then return { x = x, y = 5283, dist = d, name = "Main", onRoad = d <= 5 } end
    end
    local t = newTool()
    S = 12
    click(t, 6220.5, 5278); click(t, 6220.5, 5245)
    check(t.pts[2] == 5283, "S6 放大時點寬路路緣仍吸到中線")
    t:setEnd(1, "free")
    t:setPoint(1, 6220.5, 5282)
    check(t.pts[2] == 5282, "S7 不接道路的端點拖動後仍不吸")
    t:setEnd(1, "snap")
    S = 0.5
    t:setPoint(1, 6220.5, 5273.5)
    local row = RT.saveIssues(0, t.pts, t.ends)[1]
    check(t.pts[2] == 5273.5 and row.kind == "endGap" and row.dist == 9.5, "S8 縮遠後缺口仍只提醒")
    RT.connectEnd(t, row)
    check(t.pts[2] == 5283 and t.pts[4] == 5273.5, "S9 手動接上才補點")
    S = 2
    reset()
end

--------------------------------------------------------------------------------
-- I. 存檔提醒：free 端不提醒、30 格外不提醒、30 格內沒接上提醒並帶接上點；急彎；已接上
--------------------------------------------------------------------------------
do
    local line = { 0, 0, 100, 0 }
    nearest = function(pn, x, y, maxDist)
        if x == 0 then return { x = 0, y = 12, dist = 12, name = "Old Barn Rd" } end
        return { x = 100, y = 0.5, dist = 0.5, name = "Mabel St" }
    end
    local rows = RT.saveIssues(0, line, { "snap", "snap" })
    check(#rows == 2 and rows[1].kind == "endGap" and rows[1].e == 1 and rows[1].dist == 12 and rows[1].y == 12
        and rows[2].kind == "endOk", "I1 30 格內沒接上＝注意（附接上點），貼著道路＝已接上")
    rows = RT.saveIssues(0, line, { "free", "snap" })
    check(#rows == 1 and rows[1].e == 2, "I2 標成不接道路的一端不提醒")
    nearest = function(pn, x, y, maxDist) if maxDist >= 31 then return { x = 0, y = 31, dist = 31 } end end
    rows = RT.saveIssues(0, line, { "snap", "snap" })
    check(#rows == 0, "I3 30 格內沒有路不提醒")
    nearest = function() return { x = 0, y = 31, dist = 31 } end -- 不照 maxDist 的實作也擋得住
    rows = RT.saveIssues(0, line, { "snap", "snap" })
    check(#rows == 0, "I3b 回來的路超過 30 格照樣不提醒")
    nearest = nil
    -- 急彎：轉向約 120 度要提醒，90 度與直行不提醒
    local zig = { 0, 0, 10, 0, 5, 8.66, 5, 20, 5, 30 }
    local sharp = RT.sharpTurns(zig)
    check(#sharp == 1 and sharp[1].i == 2 and math.abs(sharp[1].deg - 120) < 1, "I4 約 120 度的轉角是急彎")
    check(#RT.sharpTurns({ 0, 0, 10, 0, 10, 10 }) == 0, "I5 直角不算急彎")
    rows = RT.saveIssues(0, zig, { "snap", "snap" })
    check(#rows == 1 and rows[1].kind == "sharp", "I6 急彎進提醒列")
    -- 建築：資料還沒掃完寫「檢查中」；穿過才算、貼牆不算
    MinidoracatMiniMapResourceAPI = { buildingsIn = function() return nil, "pending" end }
    rows = RT.saveIssues(0, line, { "snap", "snap" })
    check(#rows == 1 and rows[1].kind == "buildingsPending", "I7 房間資料未就緒寫建築檢查中")
    MinidoracatMiniMapResourceAPI = { buildingsIn = function()
        return { { x = 40, y = -5, w = 10, h = 10 }, { x = 60, y = 0, w = 5, h = 5 } }, 2
    end }
    rows = RT.saveIssues(0, line, { "snap", "snap" })
    check(#rows == 1 and rows[1].kind == "buildings" and rows[1].count == 1, "I8 穿過的建築才算（沿牆邊走過不算）")
    MinidoracatMiniMapResourceAPI = nil
end

--------------------------------------------------------------------------------
-- F. 離開時草稿留著；存好或沒動過不留
--------------------------------------------------------------------------------
do
    local t = newTool()
    click(t, 10, 10); click(t, 20, 30)
    symbolsUI:setCurrentTool(nil) -- Esc／手把 B／關地圖都走原版 setCurrentTool(nil)
    check(#drafts == 1 and drafts[1].pts[3] == 20 and drafts[1].source == "draw", "F1 離開時畫到一半的線存成草稿")
    reset()
    store.r9 = { id = "r9", name = "Back", pts = { 0, 0, 10, 0, 20, 0 }, segWidth = { 4, 4 },
        segSurface = { "dirt", "dirt" }, ends = { "snap", "free" }, source = "draw", enabled = true, rev = 2, sid = "s1" }
    t = newTool({ mode = "edit", roadId = "r9" })
    symbolsUI:setCurrentTool(nil)
    check(#drafts == 0, "F2 編輯沒改就離開不留草稿")
    t = newTool({ mode = "edit", roadId = "r9" })
    t:deletePoint(2)
    symbolsUI:setCurrentTool(nil)
    check(#drafts == 1 and drafts[1].roadId == "r9" and #drafts[1].segWidth == 1, "F3 改了形狀離開：草稿記著是哪條路")
    reset()
    t = newTool({ mode = "review", draft = { pts = { 0, 0, 5, 5 }, segWidth = { 5 }, segSurface = { "gravel" },
        measured = { false }, ends = { "snap", "snap" }, source = "record" } })
    symbolsUI:setCurrentTool(nil)
    check(#drafts == 1 and drafts[1].source == "record", "F4 錄好的路沒動就離開也留著（唯一一份）")
    reset()
    t = newTool()
    click(t, 10, 10); click(t, 20, 10)
    RT.saveFromForm(t, { roadSurface = "dirt", roadWidth = 4 })
    check(#saved == 1 and #drafts == 0 and symbolsUI.currentTool == nil, "F5 存好就離開工具、不留草稿")
    reset()
end

--------------------------------------------------------------------------------
-- R. 存出去的路 RoadData 收得下：0.5 格、沒有零長度段、每段資料恰好 n-1 筆、編輯保留原本欄位
--------------------------------------------------------------------------------
do
    local t = newTool()
    t.pts = { 10.2, 10, 10.1, 10.1, 20, 10, 30.74, 10 } -- 前兩點四捨五入後重合
    local road = RT.buildRoad(t, "", "gravel", 6)
    check(#road.pts == 6 and road.pts[5] == 30.5 and #road.segWidth == 2 and #road.segSurface == 2
        and road.segWidth[1] == 6 and road.segSurface[2] == "gravel", "R1 重合的點合併、座標進 0.5 格、每段資料 n-1 筆")
    reset()
    t = newTool({ mode = "review", draft = { pts = { 0, 0, 10, 0, 20, 0 }, segWidth = { 5, 7 },
        segSurface = { "gravel", "dirt" }, measured = { true, false }, ends = { "snap", "snap" }, source = "record" } })
    local s, w, rec = RT.formDefaults(t)
    check(s == "recorded" and w == "recorded" and rec, "R2 錄的路預設「依錄製」")
    do
        -- 柏油：量到 8、推定 4（不算）、路口 2.5 格量到 11（同寬累計不到 5 格，不算）；碎石：6、7；
        -- 泥土：只有推定（只寫路面名稱）
        local rt = newTool({ mode = "review", draft = { pts = { 0, 0, 10, 0, 20, 0, 22.5, 0, 32.5, 0, 42.5, 0, 52.5, 0 },
            segWidth = { 8, 4, 11, 6, 7, 3 }, segSurface = { "paved", "paved", "paved", "gravel", "gravel", "dirt" },
            measured = { true, false, true, true, true, false }, ends = { "snap", "snap" }, source = "record" } })
        local sum = RT.recordedSummary(rt) or ""
        local item = "UI_MinidoracatMiniMap_RoadRecordedItem|"
        local paved = item .. "UI_MinidoracatMiniMap_RoadSurface_paved|UI_MinidoracatMiniMap_RoadWidth|8"
        local gravel = item .. "UI_MinidoracatMiniMap_RoadSurface_gravel|UI_MinidoracatMiniMap_RoadWidthRange|6|7"
        local want = "UI_MinidoracatMiniMap_RoadRecordedSummary|" .. paved .. "UI_MinidoracatMiniMap_RoadSep"
            .. gravel .. "UI_MinidoracatMiniMap_RoadSep" .. "UI_MinidoracatMiniMap_RoadSurface_dirt"
        check(sum == want, "R2b 表單列出錄到的路面與路寬：推定的段不算進範圍（實得 " .. sum .. "）")
        reset()
        local drawn = newTool()
        drawn.pts, drawn.segS, drawn.segW = { 0, 0, 10, 0 }, { "dirt" }, { 4 }
        check(RT.recordedSummary(drawn) == nil, "R2c 畫的路不列錄到的摘要")
    end
    local k = t:insertMid(2)
    check(k == 3 and #t.segW == 3 and t.segW[3] == 7 and t.segS[2] == "dirt", "R3 中段加點：那段的資料複製一份")
    t:deletePoint(2)
    road = RT.buildRoad(t, "x", "recorded", "recorded")
    check(#road.pts == 6 and #road.segWidth == 2 and road.segWidth[1] == 5 and road.segWidth[2] == 7,
        "R4 刪點合併兩段、依錄製保留逐段路寬")
    reset()
    t = newTool({ mode = "edit", roadId = "r9" })
    road = RT.buildRoad(t, "New", "paved", 8)
    check(road.id == "r9" and road.sid == "s1" and road.rev == 2 and road.ends[2] == "free" and road.enabled == true,
        "R5 編輯存檔保留 id、sid、版本與接法")
    reset()
end

--------------------------------------------------------------------------------
-- C. 捨棄要先確認：兩點以上先跳確認（預設焦點在取消、B＝取消），按取消什麼都不丟；0-1 點直接捨棄
--------------------------------------------------------------------------------
do
    local t = newTool({ mode = "review", draft = { pts = { 0, 0, 10, 0, 20, 0 }, segWidth = { 5, 5 },
        segSurface = { "dirt", "dirt" }, ends = { "snap", "snap" }, source = "record" } })
    t:finish()
    local c = RT.confirmDiscard(t)
    check(c and c.shown and symbolsUI.currentTool == t and t.form ~= nil, "C1 錄好的路按捨棄先跳確認，什麼都還沒丟")
    local row = c.joypadButtonsY[1]
    check(c.buttonB == nil and row[1].title == "UI_Cancel" and row[2].title == "UI_MinidoracatMiniMap_RoadDraftDiscard",
        "C2 第一顆（預設焦點）是取消、確認鈕寫明捨棄；沒手把不掛 B 圖示")
    env.JoypadState.players[1] = {}
    local cj = RT.confirmDiscard(t)
    check(cj.buttonB == cj.joypadButtonsY[1][1] and cj.joypadButtonsY[1][1].width == row[1].width + 37,
        "C2b 有手把時 B＝取消、取消鈕加寬 37 px 給手把圖示")
    cj.joypadButtonsY[1][1].onclick(cj)
    env.JoypadState.players[1] = nil
    row[1].onclick(c)
    check(not c.shown and symbolsUI.currentTool == t and t.form ~= nil, "C3 按取消回到存檔表單")
    c = RT.confirmDiscard(t)
    c.joypadButtonsY[1][2].onclick(c)
    local cleared = false
    for _, v in ipairs(calls) do if v == "clearDraft" then cleared = true end end
    check(symbolsUI.currentTool == nil and #drafts == 0 and cleared, "C4 確認捨棄才清草稿並離開工具")
    reset()
    t = newTool()
    click(t, 10, 10)
    check(RT.confirmDiscard(t) == nil and symbolsUI.currentTool == nil, "C5 只有一點直接捨棄、不跳確認")
    reset()
end

--------------------------------------------------------------------------------
-- E. 編輯既有的路：吸附與存檔表單「接上」的路網查詢都跳過這條路自己（不吸回舊形狀）；新畫的路不跳
--------------------------------------------------------------------------------
local function nearSkips()
    local out = {}
    for _, v in ipairs(calls) do
        local s = v:match("^near:(.*)$")
        if s then out[#out + 1] = s end
    end
    return out
end
do
    store.r9 = { id = "r9", name = "Back", pts = { 0, 0, 10, 0, 20, 0 }, segWidth = { 4, 4 },
        segSurface = { "dirt", "dirt" }, ends = { "snap", "snap" }, source = "draw", enabled = true, rev = 2 }
    local t = newTool({ mode = "edit", roadId = "r9" })
    t:setPoint(3, 25, 3) -- 拖終點（端點才吸附）
    realOpenForm(t)
    local skips = nearSkips()
    local allSkip = #skips >= 3
    for _, s in ipairs(skips) do if s ~= "r9" then allSkip = false end end
    check(allSkip, "E1 編輯時吸附與存檔表單兩端的查詢都帶 skipRoadId（實得 " .. table.concat(skips, ",", 1, #skips) .. "）")
    -- 路寬路面另存欄位：width 是面板寬度，蓋成 4 或 "recorded" 時表單底色只畫幾 px／drawRect 每幀出錯
    local f = t.form
    check(f ~= nil and type(f.width) == "number" and f.width >= 360 and f.roadWidth == 4 and f.roadSurface == "dirt",
        "E1b 表單的路寬、路面另存欄位，面板寬度不被蓋掉（width=" .. tostring(f and f.width) .. "）")
    reset()
    t = newTool({ mode = "review", draft = { pts = { 0, 0, 10, 0 }, ends = { "snap", "snap" }, source = "draw",
        roadId = "r9" } })
    t:setPoint(2, 12, 0)
    skips = nearSkips()
    check(t.mode == "edit" and skips[1] == "r9", "E2 繼續編輯既有路的草稿也跳過那條路")
    reset()
    t = newTool()
    click(t, 10, 10)
    realOpenForm(t)
    skips = nearSkips()
    check(#skips >= 1 and skips[1] == "nil", "E3 新畫的路不跳過任何路")
    reset()
end

-- E1d-E1e: 「建築檢查中」那一列在房間資料掃完後原地換成結果，不重建表單（打到一半的名稱不會被清掉）；
-- 拿掉 RT.refreshPending 或 openForm 沒記 pendingRow，那一列就永遠停在檢查中（2026-10-23 RU 實機截圖）
do
    local clock = 0
    getTimestampMs = function() return clock end
    MinidoracatMiniMapResourceAPI = { buildingsIn = function() return nil, "pending" end }
    local t = newTool()
    click(t, 10, 10); click(t, 60, 10)
    realOpenForm(t)
    local f = t.form
    local row = f and f.pendingRow and f.rows[f.pendingRow]
    check(row ~= nil and row.text == "UI_MinidoracatMiniMap_RoadIssueBuildingsPending",
        "E1d 房間資料還沒掃完時表單列「建築檢查中」")
    MinidoracatMiniMapResourceAPI = { buildingsIn = function() return { { x = 30, y = 5, w = 10, h = 10 } }, 1 end }
    RT.refreshPending(f)
    check(f.pendingRow == nil and row and row.text == "UI_MinidoracatMiniMap_RoadIssueBuildings|1" and not row.good,
        "E1d 掃完就原地換成穿過的棟數")
    MinidoracatMiniMapResourceAPI = { buildingsIn = function() return nil, "pending" end }
    realOpenForm(t)
    f = t.form
    row = f.pendingRow and f.rows[f.pendingRow]
    clock = 1000
    MinidoracatMiniMapResourceAPI = { buildingsIn = function() return {}, 0 end }
    RT.refreshPending(f)
    check(f.pendingRow == nil and row and row.hidden == true, "E1e 沒穿過建築就收起「檢查中」那一列")
    MinidoracatMiniMapResourceAPI, getTimestampMs = nil, nil
    reset()
end

-- E4-E6: 收到的路的右鍵子選單照命中結果的停用狀態列「用於導航」或「不用於導航」，點了切到相反狀態
do
    local function menuFor(hit)
        local m = { options = {} }
        function m:addOption(name, target, fn, a, b)
            local o = { name = name, target = target, fn = fn, a = a, b = b }
            self.options[#self.options + 1] = o
            return o
        end
        Core.roadsMapMenu(m, 0, hit)
        return m.options[1]
    end
    local o = menuFor({ kind = "received", off = true, road = { sid = "s5", name = "Mine" } })
    check(o.name == "UI_MinidoracatMiniMap_RoadNavOn" and o.a == "s5" and o.b == false,
        "E4 收到的路已停用（hit.off）：列「用於導航」，點了取消停用")
    o = menuFor({ kind = "received", road = { sid = "s5", name = "Mine" } })
    check(o.name == "UI_MinidoracatMiniMap_RoadNavOff" and o.b == true, "E5 沒有停用資訊＝當作沒停用")
    o = menuFor({ kind = "received", off = false, road = { sid = "s5", name = "Mine", off = true } })
    check(o.name == "UI_MinidoracatMiniMap_RoadNavOff", "E6 命中結果的狀態優先於道路物件上的舊欄位")
end

--------------------------------------------------------------------------------
-- P. 錄得太長分成幾段：存好第一段接著開下一段
--------------------------------------------------------------------------------
do
    local part = function(x) return { pts = { x, 0, x + 10, 0 }, segWidth = { 5 }, segSurface = { "dirt" },
        ends = { "snap", "snap" }, source = "record" } end
    local d1 = part(0)
    d1.parts, d1.part, d1.partCount = { part(10), part(20) }, 1, 3
    local t = newTool({ mode = "review", draft = d1 })
    RT.saveFromForm(t, { roadSurface = "recorded", roadWidth = "recorded" })
    local nextTool = symbolsUI.currentTool
    check(nextTool and nextTool ~= t and nextTool.pts[1] == 10 and nextTool.parts and #nextTool.parts == 1,
        "P1 存好第一段後開第二段，剩下的段跟著走")
    nextTool:finish()
    local c = RT.confirmDiscard(nextTool)
    c.joypadButtonsY[1][2].onclick(c)
    local third = symbolsUI.currentTool
    check(third and third.pts[1] == 20 and third.parts == nil, "P2 捨棄第二段也接著開最後一段")
    reset()
end

--------------------------------------------------------------------------------
-- B. 工具列：barPrerender 連跑多幀不呼叫 setEnable；doneBtn 邊框色表停用再啟用後不變；
--    按鈕同列、操作說明只顯示目前輸入裝置的一行
--------------------------------------------------------------------------------
do
    local t = newTool()
    -- 先給 2 點進啟用態，建立工具列後記下 doneBtn 啟用時的邊框色表
    click(t, 10, 10); click(t, 30, 10)
    setEnableCalls = 0
    realMakeBar(t)
    local bar = t.bar
    check(bar ~= nil and bar.doneBtn ~= nil and bar.undoBtn ~= nil and bar.exitBtn ~= nil, "B0 工具列建立完成（含三鈕）")
    for _ = 1, 3 do bar:prerender() end
    check(setEnableCalls == 0, "B1 啟用態連跑多幀不呼叫 setEnable（calls=" .. tostring(setEnableCalls) .. "）")
    check(bar.doneBtn.enable == true and bar.undoBtn.enable == true, "B2 兩點時完成與復原都啟用")
    local onBorder = bar.doneBtn.borderColor
    local br, bg, bb, ba = onBorder.r, onBorder.g, onBorder.b, onBorder.a
    check(bar.doneBtn.backgroundColor.r > 0.9 and bar.doneBtn.backgroundColor.g > 0.7
        and bar.doneBtn.textColor.r < 0.2, "B2b 完成鈕啟用時是琥珀實心主按鈕（深色字）")
    -- 退回 1 點進停用態再連跑多幀
    t:undo(); t:undo()
    for _ = 1, 5 do bar:prerender() end
    check(setEnableCalls == 0, "B3 停用態連跑多幀不呼叫 setEnable（calls=" .. tostring(setEnableCalls) .. "）")
    check(bar.doneBtn.enable == false and bar.undoBtn.enable == false, "B4 0 點時完成與復原都停用")
    check(onBorder.r == br and onBorder.g == bg and onBorder.b == bb and onBorder.a == ba,
        "B5 doneBtn 停用時不得就地改寫原本的邊框色表（實得 r=" .. tostring(onBorder.r) .. ", g=" .. tostring(onBorder.g) .. "）")
    check(not (bar.doneBtn.borderColor.r > 0.5 and bar.doneBtn.borderColor.g < 0.2)
        and not (bar.undoBtn.borderColor.r > 0.5 and bar.undoBtn.borderColor.g < 0.2),
        "B6 停用鈕邊框不是原版暗紅框")
    -- 再加回兩點進啟用態
    click(t, 10, 10); click(t, 30, 10)
    for _ = 1, 5 do bar:prerender() end
    check(setEnableCalls == 0, "B7 再啟用連跑多幀仍不呼叫 setEnable（calls=" .. tostring(setEnableCalls) .. "）")
    local cur = bar.doneBtn.borderColor
    check(bar.doneBtn.enable == true and cur.r == br and cur.g == bg and cur.b == bb and cur.a == ba,
        "B8 doneBtn 停用再啟用後邊框色表與原本一致")
    -- 三顆鈕同列由左到右：復原 < 完成 < 離開
    check(bar.undoBtn.y == bar.doneBtn.y and bar.doneBtn.y == bar.exitBtn.y
        and bar.undoBtn.x < bar.doneBtn.x and bar.doneBtn.x < bar.exitBtn.x,
        "B9 工具列三顆按鈕同一列、順序為復原／完成／離開")
    -- 目前輸入裝置只顯示一行說明（鍵鼠／手把即時切換）
    env.JoypadState.players[1] = nil
    mouseRecent = true
    local hMouse = RT.barHints(t)
    check(#hMouse == 1 and hMouse[1] == "UI_MinidoracatMiniMap_RoadHintDraw",
        "B10 鍵鼠模式畫線只顯示一行鍵鼠說明（實得 " .. tostring(#hMouse) .. " 行）")
    env.JoypadState.players[1] = {}
    mouseRecent = false
    local hPad = RT.barHints(t)
    check(#hPad == 1 and hPad[1] == "UI_MinidoracatMiniMap_RoadHintPadDraw",
        "B11 手把模式畫線只顯示一行手把說明")
    bar:prerender()
    check(#bar.hints == 1 and bar.hints[1] == "UI_MinidoracatMiniMap_RoadHintPadDraw",
        "B12 barPrerender 偵測切換手把後即時更新說明列")
    -- 編輯與錄製（有推定段時才多一行推定提醒，仍只列目前裝置那一行操作說明）
    t.mode = "edit"
    local hEditPad = RT.barHints(t)
    check(#hEditPad == 1 and hEditPad[1] == "UI_MinidoracatMiniMap_RoadHintPadEdit",
        "B13 手把模式編輯只顯示一行手把說明")
    env.JoypadState.players[1] = nil
    local hEditMouse = RT.barHints(t)
    check(#hEditMouse == 1 and hEditMouse[1] == "UI_MinidoracatMiniMap_RoadHintEdit",
        "B14 鍵鼠模式編輯只顯示一行鍵鼠說明")
    t.measured = { false }
    local hEst = RT.barHints(t)
    check(#hEst == 2 and hEst[1] == "UI_MinidoracatMiniMap_RoadHintEdit"
        and hEst[2] == "UI_MinidoracatMiniMap_RoadHintEstimated",
        "B15 有推定路寬時只多一行推定提醒，不並排兩種裝置說明")
    env.JoypadState.players[1] = nil
    mouseRecent = false
    reset()
end

--------------------------------------------------------------------------------
-- G. 存檔表單：四段版面、預設值、已接上／橘框接上鈕、唯一主按鈕儲存、捨棄最左拉開、
--    欄位名不撞 ISUIElement、手把才掛 B 鍵、Skin 圓角／缺席退回
--------------------------------------------------------------------------------
do
    -- G1-G5：新畫的路，起點已接上、終點沒接上（離 S Main St 20 格）
    nearest = function(pn, x, y, maxDist)
        if x < 50 then return { x = 10, y = 10, dist = 0.2, name = "S Main St" } end
        return { x = 80, y = 30, dist = 20, name = "S Main St" }
    end
    local t = newTool()
    click(t, 10, 10); click(t, 80, 10)
    -- 修正第二點沒吸上去：用 Shift 放開在 (80, 10)
    t:undo()
    shift = true; click(t, 80, 10); shift = false
    env.JoypadState.players[1] = nil
    realOpenForm(t)
    local f = t.form
    check(f ~= nil, "G0 存檔表單建立完成")
    -- G1：預設值照 RT.formDefaults（畫的新路＝泥土、最窄 4，不是稿上的柏油）
    local defS, defW = RT.formDefaults(t)
    check(defS == "dirt" and defW == 4 and f.roadSurface == "dirt" and f.roadWidth == 4,
        "G1 畫的新路預設值＝泥土、最窄 4 格（非柏油）")
    local selS, selW = 0, 0
    for _, b in ipairs(f._surfaceBtns) do if b._chipOn then selS = selS + 1 end end
    for _, b in ipairs(f._widthBtns) do if b._chipOn then selW = selW + 1 end end
    check(selS == 1 and f._surfaceBtns[3]._chipOn == true and selW == 1 and f._widthBtns[1]._chipOn == true,
        "G1b 預設只亮「泥土」與「窄 4 格」chip")
    -- G2：四段標題依序由上到下：名稱／路面／路寬／兩端
    local labelMap = {}
    for _, l in ipairs(f.labels) do labelMap[l.text] = l.y end
    check(labelMap["UI_MinidoracatMiniMap_RoadFieldName"]
        and labelMap["UI_MinidoracatMiniMap_RoadFieldSurface"]
        and labelMap["UI_MinidoracatMiniMap_RoadFieldWidth"]
        and labelMap["UI_MinidoracatMiniMap_RoadFieldEnds"]
        and labelMap["UI_MinidoracatMiniMap_RoadFieldName"] < labelMap["UI_MinidoracatMiniMap_RoadFieldSurface"]
        and labelMap["UI_MinidoracatMiniMap_RoadFieldSurface"] < labelMap["UI_MinidoracatMiniMap_RoadFieldWidth"]
        and labelMap["UI_MinidoracatMiniMap_RoadFieldWidth"] < labelMap["UI_MinidoracatMiniMap_RoadFieldEnds"],
        "G2 存檔表單四段（名稱／路面／路寬／兩端）由上到下排列")
    -- G3：已接上＝一行打勾＋已接上；沒接上＝橘框寫距離＋「接上」鈕，按下呼叫 RT.connectEnd
    check(#f.rows == 2 and f.rows[1].kind == "endOk" and f.rows[1].connectBtn == nil
        and f.rows[2].kind == "endGap" and f.rows[2].connectBtn ~= nil,
        "G3a 起點為已接上列（無按鈕）、終點為沒接上列（附接上鈕）")
    check(f.rows[2].text:find("20", 1, true) ~= nil and f.rows[2].text:find("S Main St", 1, true) ~= nil
        and f.rows[2].connectBtn.title == "UI_MinidoracatMiniMap_RoadConnect",
        "G3b 沒接上端點顯示距離 20 與路名，按鈕文字為接上")
    f.draws = {}
    f:prerender()
    local hasCheckLine, hasOkText, hasOrangeBorder = false, false, false
    for _, d in ipairs(f.draws) do
        if d.op == "line" and d.r > 0.9 and d.g > 0.7 and d.b < 0.5 then hasCheckLine = true end
        if d.op == "text" and d.text == "UI_MinidoracatMiniMap_RoadIssueOk" then hasOkText = true end
        if d.op == "border" and d.r > 0.9 and d.g > 0.4 and d.g < 0.7 and d.b < 0.3 then hasOrangeBorder = true end
    end
    check(hasCheckLine and hasOkText and hasOrangeBorder,
        "G3c 表單繪出已接上打勾＋「已接上」文字，以及沒接上的橘框")
    local connectCalls = 0
    local realConnect = RT.connectEnd
    RT.connectEnd = function(toolArg, rowArg)
        connectCalls = connectCalls + 1
        return realConnect(toolArg, rowArg)
    end
    local ptsBefore = t:count()
    f.rows[2].connectBtn.onclick(f)
    RT.connectEnd = realConnect
    check(connectCalls == 1 and t:count() == ptsBefore + 1 and t.pts[#t.pts] == 30,
        "G3d 按「接上」呼叫 RT.connectEnd 補點接到目標道路")
    -- 重新拿回真表單測 G4-G6（按接上後 RT.openForm 是上面 mock 過的版本，這裡再開一次真表單）
    realOpenForm(t)
    f = t.form
    -- G4：只有儲存是主按鈕；捨棄放最左、和儲存拉開
    local primaryCount = 0
    for _, kid in ipairs(f.kids) do
        if kid._btnKind == "primary" or (kid.backgroundColor and kid.backgroundColor.r > 0.9 and kid.backgroundColor.g > 0.7 and kid.backgroundColor.b < 0.5) then
            primaryCount = primaryCount + 1
            check(kid == f._saveBtn, "G4a 主按鈕樣式只能用在儲存鈕（發現 " .. tostring(kid.title) .. "）")
        end
    end
    check(primaryCount == 1 and f._saveBtn._btnKind == "primary" and f._saveBtn.textColor.r < 0.2,
        "G4b 全表單只有儲存是琥珀實心主按鈕（實得 " .. tostring(primaryCount) .. " 顆）")
    local gapDiscardKeep = f._keepBtn.x - (f._discardBtn.x + f._discardBtn.width)
    local gapKeepSave = f._saveBtn.x - (f._keepBtn.x + f._keepBtn.width)
    check(f._discardBtn.x == f._pad and f._discardBtn.x < f._keepBtn.x and f._keepBtn.x < f._saveBtn.x
        and gapDiscardKeep >= 24 and gapDiscardKeep > gapKeepSave,
        "G4c 捨棄放最左、與繼續編輯／儲存拉開（gap=" .. tostring(gapDiscardKeep) .. " vs " .. tostring(gapKeepSave) .. "）")
    -- G5：欄位名不撞 ISUIElement（點遍路面／路寬 chip 都不影響 width／height／surface）
    local w0, h0 = f.width, f.height
    check(f.surface == nil and type(w0) == "number" and w0 >= 400 and type(h0) == "number" and h0 > 100,
        "G5a 初始欄位不撞 ISUIElement（surface=" .. tostring(f.surface) .. ", width=" .. tostring(w0) .. "）")
    -- G5b 切換路面與路寬 chip 後只改 roadSurface／roadWidth，不蓋掉面板 width／height／surface
    f._surfaceBtns[1].onclick(f) -- 柏油
    f._widthBtns[3].onclick(f)   -- 寬 8 格
    check(f.roadSurface == "paved" and f.roadWidth == 8 and f.surface == nil and f.width == w0 and f.height == h0,
        "G5b 切換路面與路寬 chip 後只改 roadSurface／roadWidth，不蓋掉面板 width／height／surface")
    -- G5c 錄製的路預設 "recorded" 不會蓋進 width／surface，prerender 正常
    do
        local rt = newTool({ mode = "review", draft = { pts = { 0, 0, 10, 0, 20, 0 }, segWidth = { 6, 6 },
            segSurface = { "gravel", "gravel" }, measured = { true, true }, ends = { "snap", "snap" }, source = "record" } })
        realOpenForm(rt)
        local rf = rt.form
        local rw0 = rf.width
        rf._widthBtns[4].onclick(rf)
        rf:prerender()
        check(rf.roadSurface == "recorded" and rf.roadWidth == "recorded"
            and rf.surface == nil and type(rf.width) == "number" and rf.width == rw0,
            "G5c 錄製的路表單預設與點選依錄製均不蓋掉面板 width／surface")
        RT.closeForm(rt)
    end
    symbolsUI:setCurrentTool(t)
    realOpenForm(t)
    f = t.form
    -- G6：B 鍵只在有手把時掛（滑鼠不掛、手把才掛在繼續編輯並加寬 37px）
    check(f.buttonB == nil, "G6a 滑鼠模式不掛手把 B 鍵")
    local keepWMouse = f._keepBtn.width
    env.JoypadState.players[1] = {}
    joypadFocus = nil
    realOpenForm(t)
    local fj = t.form
    check(fj.buttonB == fj._keepBtn and fj._keepBtn.width == keepWMouse + 37
        and joypadFocus == fj and fj.joypadIndex == 3,
        "G6b 手把模式才把 B 鍵掛在繼續編輯、加寬 37px、焦點預設在儲存")
    env.JoypadState.players[1] = nil
    -- G7：Core.Skin 存在時走圓角與圖示，缺席時安全退回直角與線條
    local skinHits = { fill = 0, border = 0, check = 0, warning = 0 }
    Core.Skin = {
        fill = function() skinHits.fill = skinHits.fill + 1 end,
        border = function() skinHits.border = skinHits.border + 1 end,
        icon = function(_, name)
            if skinHits[name] ~= nil then skinHits[name] = skinHits[name] + 1; return true end
            return false
        end,
    }
    nearest = function(pn, x)
        if x < 50 then return { x = 10, y = 10, dist = 0.2, name = "S Main St" } end
        return { x = 80, y = 30, dist = 20, name = "S Main St" }
    end
    t:undo() -- 撤銷剛剛補的點，留一端沒接上
    realOpenForm(t)
    t.form:prerender()
    check(skinHits.fill >= 3 and skinHits.border >= 2 and skinHits.check == 1 and skinHits.warning == 1,
        "G7 Core.Skin 存在時表單與端點列走圓角與框架圖示")
    Core.Skin = nil
    -- 沒有端點列時不顯示「兩端」標題
    nearest = nil
    realOpenForm(t)
    local hasEndsLabel = false
    for _, l in ipairs(t.form.labels) do
        if l.text == "UI_MinidoracatMiniMap_RoadFieldEnds" then hasEndsLabel = true end
    end
    check(not hasEndsLabel, "G8 沒有端點提醒時不畫空的「兩端」段落標題")
    -- G9 標題列 x 與繼續編輯只關表單不丟草稿；儲存存檔並離開工具
    t.form._closeBtn.onclick(t.form)
    check(t.form == nil and symbolsUI.currentTool == t, "G9a 點右上 x 關閉表單、留在工具中不丟草稿")
    realOpenForm(t)
    t.form._keepBtn.onclick(t.form)
    check(t.form == nil and symbolsUI.currentTool == t, "G9b 點繼續編輯關閉表單、留在工具中")
    realOpenForm(t)
    t.form._saveBtn.onclick(t.form)
    check(#saved == 1 and t.form == nil and symbolsUI.currentTool == nil, "G9c 點儲存寫入道路並離開工具")
    reset()
end

print(("test_road_tool: %d checks, %d failures"):format(total, failures))
if failures > 0 then os.exit(1) end
print("test_road_tool: PASS (drag D1-D3, undo U1-U4, point menu M1-M8, snap S1-S9, issues I1-I8, draft F1-F5, "
    .. "road shape R1-R5, discard confirm C1-C5, edit skip/received menu E1-E6, parts P1-P2, toolbar B0-B15, form G0-G9)")
