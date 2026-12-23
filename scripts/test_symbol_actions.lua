-- 小地圖符號編輯資料層（_SymbolActions.lua）離線測試：私人／共享 × 圖示／備註的編輯與刪除、
-- 新增、移動、旋轉、分享只在「套用」送出，及權限、取消、原件被移除或變更、送出後防重送。
-- V2 在清單內維持包裝物件身分，移除後才釋放回收。
local PATH = arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_SymbolActions.lua"

local assertions, failures = 0, 0
local function check(value, label)
    assertions = assertions + 1
    if not value then failures = failures + 1; print("FAIL " .. label) end
end

-- 環境 ---------------------------------------------------------------------
local client, now, me = false, 1000, "me"
function isClient() return client end
function getTimestampMs() return now end
function getText(key) return key end
function string.trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
Keyboard = { KEY_ESCAPE = 1 }
UIFont = { Small = "Small" }
function getTextManager()
    return { getFontHeight = function() return 14 end, MeasureStringX = function(_, _, s) return #s * 7 end }
end
function getPlayerScreenLeft() return 0 end
function getPlayerScreenTop() return 0 end
function getPlayerScreenWidth() return 1920 end
function getPlayerScreenHeight() return 1080 end
ColorInfo = { new = function(r, g, b, a)
    return { r = r, g = g, b = b, a = a, getR = function(c) return c.r end, getG = function(c) return c.g end,
        getB = function(c) return c.b end }
end }
MapSymbolDefinitions = { getInstance = function()
    return { getSymbolById = function(_, id) return id ~= "bogus" and {} or nil end }
end }

-- UI 替身：只放本檔用到的方法；沒列到的呼叫會直接報錯
local function noop() end
local function class(parent)
    local c = setmetatable({}, { __index = parent })
    c.__index = c
    return c
end
local Base = class(nil)
Base.initialise, Base.instantiate, Base.setAlwaysOnTop, Base.setISButtonForB, Base.setValues = noop, noop, noop, noop, noop
function Base.new(cls, x, y, w, h)
    local o = setmetatable({ x = x, y = y, width = w or 100, height = h or 100, children = {}, joypadButtonsY = {},
        visible = true }, cls)
    return o
end
function Base:getAbsoluteX() return self.x end
function Base:getAbsoluteY() return self.y end
function Base:getWidth() return self.width end
function Base:getHeight() return self.height end
function Base:setWidth(w) self.width = w end
function Base:setHeight(h) self.height = h end
function Base:setX(x) self.x = x end
function Base:setY(y) self.y = y end
function Base:addChild(c) c.parent = self; self.children[#self.children + 1] = c end
function Base:addToUIManager() self.added = true end
function Base:removeFromUIManager() self.added = false end
function Base:setVisible(v) self.visible = v end
function Base:insertNewLineOfButtons(...) self.joypadButtonsY[#self.joypadButtonsY + 1] = { ... } end

ISPanelJoypad = class(Base)
ISPanelJoypad.new = Base.new
ISButton = class(Base)
function ISButton:new(x, y, w, h, title, target, onclick)
    local o = Base.new(self, x, y, w, h)
    o.title, o.target, o.onclick, o.enable = title, target, onclick, true
    return o
end
function ISButton:forceClick()
    if self.enable then self.onclick(self.target, self) end
end
ISSliderPanel = class(Base)
function ISSliderPanel:new(x, y, w, h, target, cb)
    local o = Base.new(self, x, y, w, h)
    o.target, o.cb = target, cb
    return o
end
function ISSliderPanel:setCurrentValue(v, silent)
    self.value = v
    if not silent then self.cb(self.target, v, self) end
end

-- 原版兩種地圖對話框：onClick 先 destroy 再呼叫 onclick(target, button, param1)
local function mapDialog(cls)
    function cls:new(x, y, w, h, title, a, b, c, d, e)
        local o = Base.new(self, x, y, w, h)
        if x == 0 or y == 0 then o:instantiate() end
        o.title = title
        if cls == ISTextBoxMap then
            o.defaultEntryText, o.target, o.onclick, o.player, o.param1 = a, b, c, d, e
        else
            o.target, o.onclick, o.player, o.param1 = a, b, c, d
        end
        o.mapUI = o.target.mapUI
        return o
    end
    function cls:instantiate()
        assert(self.mapUI, "native map dialog needs mapUI before createChildren")
        local function click(target, button)
            target:destroy()
            target.onclick(target.target, button, target.param1)
        end
        self.yes = ISButton:new(0, 0, 50, 20, "UI_Ok", self, click)
        self.yes.internal = "OK"
        self:addChild(self.yes)
        self.no = ISButton:new(0, 0, 50, 20, "UI_Cancel", self, click)
        self.no.internal = "CANCEL"
        self:addChild(self.no)
        self.currentColor = ColorInfo.new(0.129, 0.129, 0.129, 1)
        if cls == ISTextBoxMap then
            local entry = { text = self.defaultEntryText, parent = self, focused = false }
            function entry:getText() return self.text end
            function entry:setText(t) self.text = t end
            function entry:focus() self.focused = true end
            function entry:unfocus() self.focused = false end
            function entry:onOtherKey(key) self.parent.onOtherKey(self.parent, key) end
            self.entry = entry
        end
    end
    function cls:destroy() self.destroyed = (self.destroyed or 0) + 1; self.visible = false end
    function cls:selectColor(r, g, b) self.currentColor = ColorInfo.new(r, g, b, 1) end
    function cls:showScaleSlider(v) self.scale = v end
    function cls:showRotationSlider(v) self.rotation = v end
    function cls:showMatchPerspectiveTickBox(v) self.mp = v end
    function cls:isMatchPerspective() return self.mp == true end
end
ISTextBoxMap = class(Base)
mapDialog(ISTextBoxMap)
ISMapSymbolDialog = class(Base)
mapDialog(ISMapSymbolDialog)

ISWorldMapSharing = class(ISPanelJoypad)
function ISWorldMapSharing:new(mapUI)
    local o = Base.new(self, 20, 20, 200, 200)
    o.mapUI = mapUI
    return o
end
function ISWorldMapSharing:instantiate()
    local p = Base.new(ISPanelJoypad, 10, 10, 150, 120)
    p.radioBtns = { sel = 1, setSelected = function(r, i) r.sel = i end, isSelected = function(r, i) return r.sel == i end }
    p.tickBox = { s = {}, setSelected = function(t, i, v) t.s[i] = v end, isSelected = function(t, i) return t.s[i] == true end }
    function p:getJoypadFocus() return self.joypadButtons and self.joypadButtons[self.joypadIndex] end
    function p:clearJoypadFocus() end
    function p:clearJoypadButtonsList()
        self.joypadButtonsY, self.joypadIndex, self.joypadIndexY, self.allJoypadButtons = {}, 1, 1, {}
    end
    function p:insertNewLineOfButtons(...)
        Base.insertNewLineOfButtons(self, ...)
        self.joypadButtons = self.joypadButtonsY[#self.joypadButtonsY]
        for _,b in ipairs(self.joypadButtons) do table.insert(self.allJoypadButtons,b) end
    end
    function p:setJoypadButtons()
        self.joypadButtonsY = {}
        self:insertNewLineOfButtons(self.radioBtns)
        if self.radioBtns.sel == 3 then self:insertNewLineOfButtons(self.tickBox) end
        self.joypadButtons = self.joypadButtonsY[self.joypadIndexY]
        assert(self.joypadButtons[self.joypadIndex])
    end
    p:clearJoypadButtonsList()
    self.panelMain = p
    local list = { items = {}, checked = {} }
    function list:size() return #self.items end
    function list:isChecked(i) return self.checked[i] == true end
    function list:setChecked(i, v) self.checked[i] = v end
    self.panelPlayers = { listbox = list }
end
function ISWorldMapSharing:setCurrentSymbol(s)
    local p = self.panelMain
    p.radioBtns.sel = s:isPrivate() and 1 or (s:isVisibleToEveryone() and 2 or 3)
    p.tickBox.s = { s:isVisibleToFaction(), s:isVisibleToSafehouse() }
    p:setJoypadButtons()
    local list = self.panelPlayers.listbox
    for _, name in ipairs({ "ann", "bob" }) do list.items[#list.items + 1] = { item = { username = name } } end
end
function ISWorldMapSharing:setCurrentPanel() end
function ISWorldMapSharing:onMouseDownOutside() self:close() end

-- V2 標記 API 替身 ------------------------------------------------------------
local api = { list = {}, sent = {} }
local function wrap(rec)
    if rec.wrapper then return rec.wrapper end
    local w = {}
    rec.wrapper = w
    function w:isText() return rec.text ~= nil end
    function w:isTexture() return rec.text == nil end
    function w:getTranslatedText() return rec.text end
    function w:getUntranslatedText() return nil end
    function w:setTranslatedText(t) if t:match("%S") then rec.text = t end end
    function w:setUntranslatedText(t) rec.text = t end
    function w:getLayerID() return "text-note" end
    function w:getSymbolID() return rec.id end
    function w:getWorldX() return rec.x end
    function w:getWorldY() return rec.y end
    function w:setPosition(x, y) rec.x, rec.y = x, y end
    function w:getRed() return rec.r end
    function w:getGreen() return rec.g end
    function w:getBlue() return rec.b end
    function w:getAlpha() return rec.a end
    function w:setRGBA(r, g, b, a) rec.r, rec.g, rec.b, rec.a = r, g, b, a end
    function w:getScale() return rec.scale end
    function w:setScale(v) rec.scale = v end
    function w:getRotation() return rec.rot end
    function w:setRotation(v) rec.rot = v end
    function w:isMatchPerspective() return rec.mp end
    function w:setMatchPerspective(v) rec.mp = v end
    function w:getMinZoom() return rec.minZ end
    function w:setMinZoom(v) rec.minZ = v end
    function w:getMaxZoom() return rec.maxZ end
    function w:setMaxZoom(v) rec.maxZ = v end
    function w:setAnchor() end
    function w:isVisible() return rec.visible end
    function w:isShared() return rec.share ~= nil end
    function w:isPrivate() return rec.share == nil end
    function w:getAuthor() return rec.share and rec.share.author or me end
    function w:isVisibleToEveryone() return rec.share ~= nil and rec.share.everyone == true end
    function w:isVisibleToFaction() return rec.share ~= nil and rec.share.faction == true end
    function w:isVisibleToSafehouse() return rec.share ~= nil and rec.share.safehouse == true end
    function w:getVisibleToPlayerCount() return rec.share and #rec.share.players or 0 end
    function w:getVisibleToPlayerByIndex(i) return rec.share.players[i + 1] end
    function w:canClientModify() return rec.share == nil or rec.share.author == me end
    function w:setSharing(t)
        api.sent[#api.sent + 1] = { op = "share", rec = rec, t = t }
        if t and rec.share == nil then -- sendAddSymbol：本機副本先刪
            for i, r in ipairs(api.list) do if r == rec then table.remove(api.list, i); break end end
        end
    end
    return w
end
local function newRec(t)
    local rec = { x = t.x or 0, y = t.y or 0, r = 0.1, g = 0.1, b = 0.1, a = 1, scale = t.scale or 0.666, rot = 0, mp = false,
        minZ = 0, maxZ = 24, visible = true, text = t.text, id = t.id, share = t.share }
    api.list[#api.list + 1] = rec
    return rec
end
function api:getSymbolCount() return #self.list end
function api:getSymbolByIndex(i)
    self.lookups = (self.lookups or 0) + 1
    return wrap(self.list[i + 1])
end
function api:removeSymbolByIndex(i) table.remove(self.list, i + 1) end
function api:getDefaultTextLayerID() return "text-note" end
function api:addTexture(id, x, y) return wrap(newRec({ id = id, x = x, y = y })) end
function api:addTranslatedText(text, _, x, y) return wrap(newRec({ text = text, x = x, y = y })) end
function api:sendModifySymbol(w)
    -- 送出當下序列化：從包裝物件讀回整筆
    self.sent[#self.sent + 1] = { op = "modify", state = { x = w:getWorldX(), y = w:getWorldY(), r = w:getRed(),
        rot = w:getRotation(), text = w:isText() and w:getTranslatedText() or nil, scale = w:getScale() } }
end
function api:sendRemoveSymbol(w)
    self.sent[#self.sent + 1] = { op = "remove", x = w:getWorldX(), y = w:getWorldY() }
end

MinidoracatMiniMapCore = { ready = true, newMarkScale = function(kind) return kind == "symbol" and 0.4 or 0.3 end }
dofile(PATH)
local Core = MinidoracatMiniMapCore
local S = Core.SymbolActions

-- 編輯器替身（主代理的 e）------------------------------------------------------
local log
local character = { playSoundLocal = function(_, s) log.sounds[#log.sounds + 1] = s end }
local function newEditor(pn)
    log = { idle = {}, notice = {}, saved = {}, sounds = {}, cancels = 0, closes = 0 }
    local e = { playerNum = pn or 0, character = character, symbolsAPI = api, mapAPI = {}, inner = {},
        mm = Base.new(Base, 1500, 40, 380, 300), color = ColorInfo.new(0.65, 0.054, 0.054, 1),
        okTool = true, isValid = true }
    function e:valid() return self.isValid end
    function e:canUse(tool, color)
        if self.okTool == true then return true end
        return false, self.okTool
    end
    function e:idle(msg) log.idle[#log.idle + 1] = msg or "nil"; self.tool, self.target = nil, nil end
    function e:saved(isText) log.saved[#log.saved + 1] = isText; self:idle(nil) end
    function e:notice(msg) log.notice[#log.notice + 1] = msg end
    function e:focus() end
    function e:cancel()
        log.cancels = log.cancels + 1
        if self.modal and not Core.cancelSymbolModal(self, false) then return end
        if self.tool then self:idle(nil) end
    end
    function e:close()
        log.closes = log.closes + 1
        self.closing = true
        if self.modal and not Core.cancelSymbolModal(self, false) then return end
        self.closed = true
    end
    return e
end
local function last(t) return t[#t] end
local function reset(isMp)
    api.list, api.sent = {}, {}
    client = isMp
    S.pending = {}
end
-- 主代理的點選流程：先 symbolTarget 存 token，再 symbolAction
local function pick(e, tool, index, wx, wy)
    e.tool = tool
    if index then
        e.target = Core.symbolTarget(e, index)
        if not e.target then return false end
    end
    Core.symbolAction(e, index, wx or 0, wy or 0)
    return true
end
local PENDING = "UI_MinidoracatMiniMap_SymbolPending"

-- 1. 新增圖示：私人、一枚、用調色盤的顏色
reset(true)
local e = newEditor()
e.icon = "Circle"
pick(e, "icon", nil, 12, 34)
check(#api.list == 1 and api.list[1].id == "Circle" and api.list[1].x == 12 and api.list[1].share == nil, "add icon private")
check(api.list[1].r == 0.65 and api.list[1].scale == 0.4, "add icon color/scale")
check(log.saved[1] == false and #api.sent == 0, "add icon saved, nothing sent")
e.icon = "bogus"
pick(e, "icon", nil, 1, 1)
check(#api.list == 1 and last(log.idle) == "UI_MinidoracatMiniMap_SymbolUnavailable", "bad icon id refused")

-- 2. 新增備註：文字修剪、私人、落點固定；空白不存
reset(true)
e = newEditor()
pick(e, "note", nil, 50, 60)
local m = e.modal
check(m and m.kind == "note" and m.mode == "add" and m.wx == 50 and m.wy == 60, "note dialog opened with world point")
check(m.currentColor.r == 0.65 and m.added and m.x == 1500 - 8 - 350, "note dialog color, placed left of minimap")
check(m.scale == 0.3, "note dialog starts at the configured note size")
local big = newEditor()
big.mm = Base.new(Base, 0, 0, 1920, 1080)
local probe = Base.new(Base, 0, 0, 300, 200)
S.place(big, probe)
check(probe.x == 810 and probe.y == 440, "no room outside minimap: centered, away from corners")
probe.width = 2000
S.place(big, probe)
check(probe.x == -40, "wider than screen: centered instead of pinned to an edge")
m.x, m.y = 3, 999 -- 移動視窗不影響落點
m.entry:setText("  hello  ")
m.yes:forceClick()
check(e.modal == nil and #api.list == 1 and api.list[1].text == "hello" and api.list[1].x == 50, "note added at world point")
check(api.list[1].share == nil and log.saved[1] == true and #api.sent == 0, "note private, saved(true)")
check(api.list[1].scale == 0.3, "note saved at the dialog's size")
pick(e, "note", nil, 1, 1)
e.modal.entry:setText("   ")
e.modal.yes:forceClick()
check(#api.list == 1 and last(log.idle) == "UI_MinidoracatMiniMap_SymbolEmpty", "blank note not saved")

-- 3. 備註取消：乾淨 ESC 直接取消；有字先問捨棄；不捨棄回原框；強制清理收兩層
reset(false)
e = newEditor()
pick(e, "note", nil, 1, 1)
m = e.modal
m.entry:onOtherKey(Keyboard.KEY_ESCAPE)
check(e.modal == nil and m.destroyed and last(log.idle) == "nil", "clean ESC cancels")
pick(e, "note", nil, 1, 1)
m = e.modal
m.entry:setText("draft")
m.entry:onOtherKey(Keyboard.KEY_ESCAPE)
local d = e.modal
check(d and d.kind == "discard" and d.note == m and m.visible == false, "dirty ESC asks discard")
check(Core.cancelSymbolModal(e, false) == false and e.modal == m and m.visible == true, "cancel on discard returns to note")
m.entry:onOtherKey(Keyboard.KEY_ESCAPE)
e.modal.no:forceClick()
check(e.modal == m and m.visible, "discard 'no' keeps note")
m.entry:onOtherKey(Keyboard.KEY_ESCAPE)
e.modal.yes:forceClick()
check(e.modal == nil and m.destroyed and log.cancels == 1 and #api.list == 0, "discard 'yes' drops text and re-enters cancel")
pick(e, "note", nil, 1, 1)
m = e.modal
m.entry:setText("draft")
check(Core.cancelSymbolModal(e, false) == false and e.modal.kind == "discard", "editor cancel asks discard")
check(Core.cancelSymbolModal(e, true) == true and e.modal == nil and m.destroyed, "force clears note and discard")
pick(e, "note", nil, 1, 1)
e.modal.entry:setText("draft")
e:close()
check(not e.closed and e.modal.kind == "discard", "close waits for discard")
e.modal.yes:forceClick()
check(e.closed and log.closes == 2 and #api.list == 0, "discard during close re-enters close")
pick(e, "note", nil, 1, 1)
e.modal.no:forceClick()
check(e.modal == nil and #api.list == 0 and last(log.idle) == "nil", "note cancel button sends nothing")
pick(e, "note", nil, 1, 1)
e.modal.entry:setText("keep")
e.modal.no:forceClick()
check(e.modal.kind == "discard" and #api.list == 0, "cancel button checks for unsaved text")
Core.cancelSymbolModal(e, true)

-- 4. 私人編輯與刪除（備註、圖示）
reset(true)
e = newEditor()
newRec({ text = "old", x = 5, y = 6, scale = 0.9 })
newRec({ id = "Star", x = 7, y = 8, scale = 0.8 })
pick(e, "edit", 0)
m = e.modal
check(m.kind == "note" and m.mode == "edit" and m.entry:getText() == "old" and m.wx == 5, "edit note dialog")
check(m.scale == 0.9, "edit note keeps its own size")
m.entry:setText("new")
m:selectColor(0.156, 0.188, 0.49)
m.yes:forceClick()
check(api.list[1].text == "new" and api.list[1].b == 0.49 and api.list[1].x == 5 and #api.sent == 0, "private note edited locally")
check(last(log.idle) == "UI_MinidoracatMiniMap_SymbolSaved", "private edit saved")
pick(e, "edit", 1)
m = e.modal
check(m.kind == "icon" and m.scale == 0.8, "edit icon dialog keeps its own size")
m:showScaleSlider(1.5)
m.yes:forceClick()
check(api.list[2].scale == 1.5 and #api.sent == 0, "private icon edited")
pick(e, "remove", 1)
check(e.modal.kind == "confirm" and e.modal.text == "UI_MinidoracatMiniMap_SymbolDelete", "private delete confirm")
e.modal.no:forceClick()
check(#api.list == 2 and e.modal == nil, "delete cancel keeps symbol")
pick(e, "remove", 1)
e.modal.yes:forceClick()
check(#api.list == 1 and api.list[1].text == "new" and last(log.sounds) == "MapRemoveMarking", "private icon removed")
pick(e, "remove", 0)
e.modal.yes:forceClick()
check(#api.list == 0 and #api.sent == 0, "private note removed locally")

-- 5. 共享（自己的）編輯／刪除：只送不改本機，回報 Pending；同件在回送前不能再送
reset(true)
e = newEditor()
local sh = { author = me, everyone = true, players = {} }
local noteRec = newRec({ text = "team", x = 1, y = 2, share = sh })
local iconRec = newRec({ id = "Star", x = 3, y = 4, share = sh })
pick(e, "edit", 0)
e.modal.entry:setText("team2")
e.modal.yes:forceClick()
check(#api.sent == 1 and api.sent[1].op == "modify" and api.sent[1].state.text == "team2", "shared note edit sent")
check(noteRec.text == "team" and last(log.idle) == PENDING, "shared note local unchanged, pending")
check(not pick(e, "edit", 0) and last(log.notice) == PENDING and #api.sent == 1, "no resend while pending")
now = now + S.PENDING_MS + 1
check(not pick(e, "edit", 0) and last(log.notice) == "UI_MinidoracatMiniMap_SymbolFailed", "timeout reports failed once")
check(pick(e, "edit", 0) and e.modal ~= nil, "after failed notice target allowed")
Core.cancelSymbolModal(e, true)
pick(e, "edit", 1)
e.modal:selectColor(0.06, 0.39, 0.17)
e.modal.yes:forceClick()
check(api.sent[2].state.r == 0.06 and iconRec.r == 0.1, "shared icon edit sent, local restored")
pick(e, "remove", 0)
check(e.modal.text == "UI_MinidoracatMiniMap_SymbolDeleteShared", "shared delete confirm text")
e.modal.yes:forceClick()
check(api.sent[3].op == "remove" and #api.list == 2 and last(log.idle) == PENDING, "shared note delete sent, not local")
now = now + S.PENDING_MS + 1
pick(e, "remove", 1)
check(e.target == nil and last(log.notice) == "UI_MinidoracatMiniMap_SymbolFailed", "icon pending from edit expires")
pick(e, "remove", 1)
e.modal.yes:forceClick()
check(api.sent[4].op == "remove" and api.sent[4].x == 3 and #api.list == 2, "shared icon delete sent")

reset(true)
e = newEditor()
local returned = newRec({ id = "Star", share = sh })
pick(e, "rotate", 0)
e.modal.yes:forceClick()
check(#api.sent == 0 and pick(e, "rotate", 0), "unchanged rotation does not block the next edit")
for _, angle in ipairs({ 90, 0 }) do
    e.modal:setRotation(angle)
    e.modal.yes:forceClick()
    check(api.sent[#api.sent].state.rot == angle, "changed angle submitted")
    returned.rot = angle
    check(pick(e, "rotate", 0), "echo restoring a prior angle unlocks immediately")
end
Core.cancelSymbolModal(e, true)
local requested = false
function scoreboardUpdate() requested = true end
newRec({ text = "team", share = { author = me, players = {"ann"} } })
pick(e, "share", 1)
check(requested and not e.modal and #api.sent == 2, "missing scoreboard cannot erase named audience")

-- 6. 移動、旋轉（含歸零）
reset(true)
e = newEditor()
local priv = newRec({ id = "Star", x = 1, y = 1 })
priv.rot = 45
local shr = newRec({ text = "s", x = 9, y = 9, share = { author = me, everyone = true, players = {} } })
e.tool = "move"
e.target = Core.symbolTarget(e, 0)
Core.symbolAction(e, 0, 100, 200)
check(priv.x == 100 and priv.y == 200 and #api.sent == 0, "private move local")
e.tool = "move"
e.target = Core.symbolTarget(e, 1)
Core.symbolAction(e, 1, 300, 400)
check(shr.x == 9 and api.sent[1].state.x == 300 and last(log.idle) == PENDING, "shared move sent, local kept")
pick(e, "rotate", 0)
m = e.modal
check(m.kind == "rotate" and m.rotation == 45 and m.wx == 100, "rotate dialog starts at current angle")
m:zero()
m.yes:forceClick()
check(priv.rot == 0, "rotate zero applied")
pick(e, "rotate", 0)
e.modal:setRotation(90)
e.modal.no:forceClick()
check(priv.rot == 0 and last(log.idle) == "nil", "rotate cancel keeps angle")

-- 7. 權限：別人的共享、第 2 座位、單機分享
reset(true)
e = newEditor()
local other = newRec({ text = "theirs", share = { author = "bob", everyone = true, players = {} } })
check(not pick(e, "edit", 0) and last(log.notice) == "UI_MinidoracatMiniMap_SymbolLocked" and e.modal == nil, "locked other author")
check(not pick(e, "remove", 0) and #api.sent == 0, "cannot delete other author")
check(not pick(e, "move", 0) and not pick(e, "rotate", 0) and not e.modal, "cannot move or rotate other author")
do
    local hidden, writes = { carol = true }, 0
    function Core.remoteSymbolHidden(name) return hidden[name] == true end
    function Core.setRemoteSymbolHidden(name, hide)
        writes = writes + 1
        hidden[name] = hide
    end
    local seat = newEditor(1)
    check(not pick(seat, "share", 0) and not seat.modal and last(log.notice) == "UI_MinidoracatMiniMap_SymbolSeat",
        "second seat cannot hide for the account")
    e = newEditor()
    other.visible = false
    check(not pick(e, "share", 0) and not e.modal, "no author prompt for invisible symbols")
    other.visible = true
    local function ask()
        check(not pick(e, "share", 0) and not e.target and e.modal and e.modal.kind == "hide",
            "foreign share offers hide without an editable target")
        return e.modal
    end
    local prompt = ask()
    prompt.no:forceClick()
    prompt.yes:forceClick()
    ask()
    e:cancel()
    check(not e.modal and writes == 0, "cancel or stale confirm never hides")
    prompt = ask()
    e.isValid = false
    prompt.yes:forceClick()
    check(not e.modal and writes == 0, "editor invalidated before apply")
    e.isValid = true
    prompt = ask()
    hidden.bob = true
    prompt.yes:forceClick()
    check(not e.modal and writes == 0 and hidden.bob, "no undo offered for an existing hide")
    hidden.bob = false
    prompt = ask()
    other.share.author = "dave"
    prompt.yes:forceClick()
    prompt.yes:forceClick()
    check(e.modal.kind == "hidden" and e.modal.no.title == "UI_Close" and hidden.bob and not hidden.dave and writes == 1,
        "confirm once for displayed account, not recycled symbol")
    local undo = e.modal.yes
    undo:forceClick()
    undo:forceClick()
    check(not e.modal and not e.tool and writes == 2 and not hidden.bob and hidden.carol, "undo affects only this author once")
    ask().yes:forceClick()
    undo = e.modal.yes
    e.modal.no:forceClick()
    undo:forceClick()
    check(not e.modal and hidden.dave and hidden.carol and writes == 3, "close keeps author hidden, stale undo ignored")
    other.share.author = "bob"
    prompt = ask()
    Core.cancelSymbolModal(e, true)
    prompt.yes:forceClick()
    check(not hidden.bob and writes == 3 and #api.sent == 0 and #api.list == 1, "forced close never hides or edits shared data")
end
other.share.author = me
local e2 = newEditor(1)
check(not pick(e2, "edit", 0) and last(log.notice) == "UI_MinidoracatMiniMap_SymbolSeat", "seat guard on shared")
newRec({ text = "mine" })
check(not pick(e2, "share", 1) and last(log.notice) == "UI_MinidoracatMiniMap_SymbolSeat", "seat guard on share tool")
check(pick(e2, "edit", 1) and e2.modal ~= nil, "split-screen may edit private")
reset(false)
e = newEditor()
newRec({ text = "sp" })
check(not pick(e, "share", 0) and last(log.notice) == "UI_MinidoracatMiniMap_SymbolUnavailable", "no share in SP")

-- 8. 原件變動：前面被刪仍能找到；本身被刪或被改就拒絕
reset(true)
e = newEditor()
newRec({ id = "A" })
local target = newRec({ text = "keep", x = 4 })
pick(e, "edit", 1)
table.remove(api.list, 1)
newRec({ text = "next" })
api.lookups = 0
for i = 1, 10 do assert(Core.resolveSymbol(e, true) == nil) end
check(api.lookups <= 10, "no repeated list scan in preview after a removal")
table.remove(api.list, 2)
e.modal.entry:setText("kept")
e.modal.yes:forceClick()
check(target.text == "kept", "index shift resolved at commit")
pick(e, "edit", 0)
table.remove(api.list, 1)
newRec({ id = "B" })
e.modal.yes:forceClick()
check(last(log.idle) == "UI_MinidoracatMiniMap_SymbolChanged" and api.list[1].id == "B" and api.list[1].text == nil, "removed target refused")
target = newRec({ text = "x" })
pick(e, "remove", 1)
target.x = 77
e.modal.yes:forceClick()
check(#api.list == 2 and last(log.idle) == "UI_MinidoracatMiniMap_SymbolChanged", "changed target refused")
newRec({ text = "x" }); newRec({ text = "x" })
pick(e, "remove", 2)
table.remove(api.list, 3)
e.modal.yes:forceClick()
check(#api.list == 3 and last(log.idle) == "UI_MinidoracatMiniMap_SymbolChanged", "identical replacement not deleted")
target = newRec({ text = "vanish" })
pick(e, "edit", #api.list - 1)
target.visible = false
e.modal.yes:forceClick()
check(target.text == "vanish" and last(log.idle) == "UI_MinidoracatMiniMap_SymbolChanged", "hidden target refused")

-- 9. 確認當下失筆、不識字、失去編輯權
reset(false)
e = newEditor()
target = newRec({ text = "ink" })
pick(e, "edit", 0)
e.modal.entry:setText("ink2")
e.okTool = "UI_MinidoracatMiniMap_SymbolNoInk"
e.modal.yes:forceClick()
check(target.text == "ink" and last(log.idle) == "UI_MinidoracatMiniMap_SymbolNoInk", "lost ink at confirm")
e.okTool = true
pick(e, "note", nil, 1, 1)
e.modal.entry:setText("abc")
e.okTool = "ContextMenu_Illiterate"
e.modal.yes:forceClick()
check(#api.list == 1 and last(log.idle) == "ContextMenu_Illiterate", "illiterate at confirm")
e.okTool = true
pick(e, "remove", 0)
e.isValid = false
e.modal.yes:forceClick()
check(#api.list == 1 and last(log.idle) == "UI_MinidoracatMiniMap_SymbolUnavailable", "invalid editor at confirm")

-- 10. 分享：關窗／B／點窗外都不送；套用才送；沒改不送
reset(true)
e = newEditor()
target = newRec({ text = "p" })
pick(e, "share", 0)
m = e.modal
check(m.kind == "share" and m.panelMain.radioBtns.sel == 1, "share dialog private")
local p = m.panelMain
p.radioBtns:setSelected(3,true)
p:setJoypadButtons()
p.joypadButtons, p.joypadIndexY, p.joypadIndex = p.joypadButtonsY[3], 3, 2
p.radioBtns:setSelected(1,true)
p:setJoypadButtons()
check(p:getJoypadFocus() == p.radioBtns and #p.allJoypadButtons == 3 and p.joypadButtonsY[2][2] == m.yes,
    "disabled audience rows no longer intercept navigation to Apply")
m.panelMain.radioBtns:setSelected(2, true)
m:close()
check(#api.sent == 0 and e.modal == nil and #api.list == 1, "close sends nothing")
pick(e, "share", 0)
e.modal.panelMain.radioBtns:setSelected(2, true)
e.modal:onMouseDownOutside()
check(#api.sent == 0 and e.modal == nil, "outside click sends nothing")
pick(e, "share", 0)
e.modal.yes:forceClick()
check(#api.sent == 0 and last(log.idle) == "nil", "unchanged sharing not sent")
pick(e, "share", 0)
m = e.modal
m.panelMain.radioBtns:setSelected(3, true)
m.panelMain.tickBox:setSelected(1, true)
m.panelPlayers.listbox:setChecked(2, true)
m.yes:forceClick()
local s1 = api.sent[1]
check(s1 and s1.op == "share" and s1.t.everyone == false and s1.t.faction == true and s1.t.players[1] == "bob",
    "apply sends chosen audience")
check(#api.list == 0 and last(log.idle) == PENDING, "private->shared waits for echo")
target = newRec({ text = "q", share = { author = me, everyone = true, players = {} } })
pick(e, "share", 0)
e.modal.panelMain.radioBtns:setSelected(1, true)
e.modal.yes:forceClick()
check(api.sent[2].t == nil and last(log.idle) == PENDING, "set private sent")
check(Core.cancelSymbolModal(e, false) == true, "no modal means ok to exit")

print(string.format("test_symbol_actions: %d assertions, %d failures", assertions, failures))
if failures > 0 then os.exit(1) end
