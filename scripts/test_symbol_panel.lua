-- 地圖符號選工具浮窗（_SymbolPanel.lua）離線回歸測試。
-- 用法：lua scripts/test_symbol_panel.lua [_SymbolPanel 檔]
-- 守：原版物品規則（深層找筆／橡皮、不識字、沒角色）、筆色不靜默換、單人無分享／同機副座不代送、
-- 停用鈕點不動、手把 A／B／LB／RB 與不搶對話框焦點、圖外並排不蓋地圖、蓋圖時夾在 viewport 內並減欄、
-- 選好工具收成一條標題列。只驗證布局／事件，不冒充字型渲染或手把實機。
-- 環境：最小 ISUI stub（方法語意照原版 ISPanelJoypad.lua:127-150、205、310-320、638-681、ISButton.lua:70-79）。

local sourcePath = arg[1] or
    "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_SymbolPanel.lua"
local fh = assert(io.open(sourcePath, "rb"))
local source = fh:read("*a")
fh:close()

local failures, passed = 0, 0
local function check(cond, name)
    if cond then passed = passed + 1 else failures = failures + 1; print("FAIL: " .. name) end
end

-- Kahlua 地雷靜態掃描
check(not source:find("%f[%w_]next%s*%("), "不用 next（Kahlua 沒有）")
check(not source:find("xpcall"), "不用 xpcall")
check(not source:find("and%s+nil%s+or") and not source:find("and%s+false%s+or"), "沒有 X and nil/false or Y")
for key in source:gmatch("KEY%s*%.%.%s*\"(%w+)\"") do check(false, "不得動態拼 key: " .. key) end
local ALLOWED = { Private = 1, Pending = 1, Locked = 1, Seat = 1, Changed = 1, Delete = 1, DeleteShared = 1, Discard = 1,
    Busy = 1, Unavailable = 1, Select = 1, Place = 1, Saved = 1, Hidden = 1, Back = 1, Tools = 1, Empty = 1, Apply = 1,
    NoInk = 1, Failed = 1, Pick = 1 }
for suffix in source:gmatch("T%(\"(%w+)\"%)") do check(ALLOWED[suffix], "契約內 key 後綴: " .. suffix) end

------------------------------------------------------------------------ stubs
local NOW = 100000
function getTimestampMs() return NOW end
function getText(k) return k end
UIFont = { Small = 1 }
local TM = { MeasureStringX = function(_, _, s) return #s * 7 end, getFontHeight = function() return 14 end }
function getTextManager() return TM end
function getTexture(path) return { path = path } end
local MP = false
function isClient() return MP end
local VIEW = { 0, 0, 1920, 1080 }
function getPlayerScreenLeft() return VIEW[1] end
function getPlayerScreenTop() return VIEW[2] end
function getPlayerScreenWidth() return VIEW[3] end
function getPlayerScreenHeight() return VIEW[4] end
local HOTBAR
function getPlayerHotbar() return HOTBAR end
local FOCUS = {}
function setJoypadFocus(pn, ui)
    FOCUS[pn] = ui
    if ui then ui:onGainJoypadFocus({ player = pn }) end
end
Joypad = { AButton = 0, BButton = 1, XButton = 2, YButton = 3, LBumper = 4, RBumper = 5 }
CharacterTrait = { ILLITERATE = "illiterate" }

local Color = {}
Color.__index = Color
function Color:getR() return self.r end
function Color:getG() return self.g end
function Color:getB() return self.b end
function Color:equals(o) return o.r == self.r and o.g == self.g and o.b == self.b and o.a == self.a end
ColorInfo = { new = function(r, g, b, a) return setmetatable({ r = r, g = g, b = b, a = a }, Color) end }
ResourceLocation = { of = function(s) return "base:" .. s end } -- 沒 namespace 預設 base（ResourceLocation.java:26）
ItemTag = { get = function(rl) return "tag:" .. rl end, ERASER = "tag:base:eraser" }

local DEFS = {
    { id = "Circle", tab = "Symbols" }, { id = "X", tab = "Symbols" }, { id = "Arrow", tab = "Symbols" },
    { id = "Food", tab = "Loot" }, { id = "Gun", tab = "Loot" },
    { id = "ModThing", tab = nil }, -- MOD 只用 addTexture(id,path) 加的符號沒有 tab
}
for i = 1, 20 do DEFS[#DEFS + 1] = { id = "Loc" .. i, tab = "Locations" } end
local function def(d)
    return { getId = function() return d.id end, getTab = function() return d.tab end,
        getTexturePath = function() return "media/ui/" .. d.id .. ".png" end }
end
MapSymbolDefinitions = { getInstance = function()
    return { getSymbolCount = function() return #DEFS end, getSymbolByIndex = function(_, i) return def(DEFS[i + 1]) end }
end }

-- ISUI 殼
local El = {}
El.__index = El
function El:derive(name)
    local c = setmetatable({}, { __index = self })
    c.__index, c.Type = c, name
    return c
end
function El:new(x, y, w, h)
    local o = setmetatable({}, self)
    o.x, o.y, o.width, o.height, o.visible, o.children = x, y, w, h, true, {}
    o.joypadButtonsY, o.joypadIndex, o.joypadIndexY = {}, 1, 1
    return o
end
function El:initialise() end
function El:instantiate() self.javaObject = self.javaObject or {} end
function El:addChild(c) c.parent = self; self.children[#self.children + 1] = c end
function El:setX(v) self.x = v end
function El:setY(v) self.y = v end
function El:setWidth(v) self.width = v end
function El:setHeight(v) self.height = v end
function El:getWidth() return self.width end
function El:getHeight() return self.height end
function El:getY() return self.y end
function El:setVisible(v) self.visible = v end
function El:getIsVisible() return self.visible end
function El:isVisible() return self.visible end
function El:isReallyVisible() return self.visible and (self.mounted or (self.parent and self.parent:isReallyVisible())) end
function El:getAbsoluteX() return self.x + (self.parent and self.parent:getAbsoluteX() or 0) end
function El:getAbsoluteY() return self.y + (self.parent and self.parent:getAbsoluteY() or 0) end
function El:noBackground() end
function El:setScrollChildren() end
function El:addScrollBars() end
function El:setScrollHeight(h) self.scrollH = h end
function El:getScrollHeight() return self.scrollH end
function El:setYScroll(v) self.yScroll = v end
function El:getYScroll() return self.yScroll or 0 end
function El:setStencilRect() end
function El:clearStencilRect() end
function El:drawRect() end
function El:drawRectBorder() end
function El:drawText(t) self.drawn = self.drawn or {}; self.drawn[#self.drawn + 1] = t end
function El:drawTextureScaledAspect(tex) self.drewTex = tex end
function El:prerender() end
function El:render() end
function El:onGainJoypadFocus(jd) self.joyfocus = jd end
function El:onLoseJoypadFocus() self.joyfocus = nil end
function El:setJoypadFocused(f) self.joypadFocused = f end

ISPanelJoypad = El:derive("ISPanelJoypad")
function ISPanelJoypad:insertNewListOfButtons(list) self.joypadButtonsY[#self.joypadButtonsY + 1] = list end
function ISPanelJoypad:insertNewLineOfButtons(...) self:insertNewListOfButtons({ ... }) end
function ISPanelJoypad:clearJoypadButtonsList() self.joypadButtonsY, self.joypadIndex, self.joypadIndexY = {}, 1, 1 end
local function visible(list)
    local out = {}
    for _, c in ipairs(list or {}) do if c:isReallyVisible() then out[#out + 1] = c end end
    return out
end
function ISPanelJoypad:getJoypadFocus() return visible(self.joypadButtonsY[self.joypadIndexY])[self.joypadIndex] end
function ISPanelJoypad:clearJoypadFocus(jd)
    for _, row in ipairs(self.joypadButtonsY) do for _, c in ipairs(row) do if c.joypadFocused then c:setJoypadFocused(false, jd) end end end
end
function ISPanelJoypad:setJoypadFocus(child, jd)
    for y, row in ipairs(self.joypadButtonsY) do
        for x, c in ipairs(visible(row)) do
            if c == child then
                self:clearJoypadFocus(jd)
                self.joypadIndexY, self.joypadIndex = y, x
                child:setJoypadFocused(true, jd)
                return true
            end
        end
    end
    return false
end
function ISPanelJoypad:ensureVisible() end
function ISPanelJoypad:onJoypadDown(button)
    local child = self:getJoypadFocus()
    if button == Joypad.AButton and child and child.isButton then child:forceClick() end
end

ISButton = El:derive("ISButton")
function ISButton:new(x, y, w, h, title, target, onclick)
    local o = El.new(self, x, y, w, h)
    o.title, o.target, o.onclick, o.enable, o.isButton = title, target, onclick, true, true
    o.backgroundColor, o.borderColor = { r = 0, g = 0, b = 0, a = 1 }, { r = 1, g = 1, b = 1, a = 1 }
    o.textureColor = { r = 1, g = 1, b = 1, a = 1 }
    return o
end
function ISButton:forceClick()
    if not self:getIsVisible() or not self.enable then return end
    self.onclick(self.target, self)
end

MinidoracatMiniMapCore = { ready = true }
assert(loadfile(sourcePath))()
local Core = MinidoracatMiniMapCore
check(type(Core.newSymbolPanel) == "function", "Core.newSymbolPanel 已掛上")

------------------------------------------------------------------------ fixtures
-- inv：只實作 Recurse 版——呼叫非深層的 contains 會直接報錯（守「包裡的筆也算」）
local function inventory(list)
    local has = {}
    for _, v in ipairs(list) do has[v] = true end
    return { has = has,
        containsTagRecurse = function(self, tag) return self.has[tag] == true end,
        containsTypeRecurse = function(self, t) return self.has[t] == true end }
end
local function character(list, illiterate)
    return { inv = inventory(list), dead = false, illiterate = illiterate,
        getInventory = function(self) return self.inv end, isDead = function(self) return self.dead end,
        hasTrait = function(self, t) return t == CharacterTrait.ILLITERATE and self.illiterate end }
end
local function element(x, y, w, h)
    local o = El.new(El, x, y, w, h)
    return o
end
local function newEditor(chr, opts)
    opts = opts or {}
    local mm = element(opts.mx or 1500, opts.my or 700, opts.mw or 400, opts.mh or 300)
    mm.titleBar = element(0, -20, 400, 20); mm.titleBar.visible = false
    mm.bottomPanel = element(0, 300, 400, 24); mm.bottomPanel.visible = false
    local inner = element(0, 0, mm.width, mm.height)
    mm:addChild(inner)
    local e = { mm = mm, inner = inner, playerNum = opts.pn or 0, character = chr, log = {} }
    function e:select(tool, icon) self.log[#self.log + 1] = "select:" .. tool .. ":" .. tostring(icon); self.tool, self.icon = tool, icon; return true end
    function e:cancel() self.log[#self.log + 1] = "cancel"; self.tool, self.target = nil, nil end
    function e:close() self.log[#self.log + 1] = "close" end
    e.panel = Core.newSymbolPanel(e)
    e.panel.mounted = true
    e.panel:refresh()
    return e, e.panel
end
local function toolBtn(p, id) for _, b in ipairs(p.tools) do if b.tool == id then return b end end end
local function swatch(p, item) for _, b in ipairs(p.swatches) do if b.pen.item == item then return b end end end
local function overlaps(ax, ay, aw, ah, bx, by, bw, bh) return ax < bx + bw and bx < ax + aw and ay < by + bh and by < ay + ah end
local NOINK = "UI_MinidoracatMiniMap_SymbolNoInk"

------------------------------------------------------------------------ 物品規則
do -- 沒角色／死亡：全部不可用
    local e, p = newEditor(nil)
    for _, t in ipairs({ "icon", "note", "edit", "move", "rotate", "remove", "share" }) do
        local ok, why = p:canUse(t)
        check(ok == false and why == "UI_MinidoracatMiniMap_SymbolUnavailable", "沒角色 " .. t .. " 停用")
    end
    local chr = character({ "tag:base:Pen", "Base.Eraser" })
    chr.dead = true
    e.character = chr
    check(p:canUse("remove") == false, "死亡角色不能刪")
end

do -- 空手：寫、編、刪各自的原版理由；顏色維持黑且尚未選定
    local e, p = newEditor(character({}))
    check(select(2, p:canUse("icon")) == "Tooltip_Map_CantWrite", "沒筆 icon=CantWrite")
    check(select(2, p:canUse("note")) == "Tooltip_Map_CantWrite", "沒筆 note=CantWrite")
    check(select(2, p:canUse("edit")) == "Tooltip_Map_CantEdit", "沒筆 edit=CantEdit")
    check(select(2, p:canUse("remove")) == "Tooltip_Map_CantErase", "沒橡皮 remove=CantErase")
    check(e.color:getR() == 0 and not p.picked, "沒筆時黑色、未選定")
    check(p.tiles[1].enable == false and p.tiles[1].tooltip == "Tooltip_Map_CantWrite", "圖示格停用並帶原因")
    p.tiles[1]:forceClick()
    toolBtn(p, "note"):forceClick()
    check(#e.log == 0, "停用的圖示格與工具點不動")
    -- 之後撿到綠筆：沒選過色→採用第一支可用
    e.character.inv.has["tag:base:GreenPen"] = true
    p:refresh()
    check(e.color:equals(ColorInfo.new(0.06, 0.39, 0.17, 1)) and p.picked, "後來撿到筆就採用它")
end

do -- 只有鉛筆（tag 在包裡）：預設鉛筆色；能畫不能編、不能刪
    local e, p = newEditor(character({ "tag:base:Pencil" }))
    check(e.color:getR() == 0.2 and p.picked, "首開預設第一支可用筆=鉛筆")
    check(p:canUse("icon") == true and p:canUse("note") == true, "鉛筆可放符號與備註")
    check(select(2, p:canUse("move")) == "Tooltip_Map_CantEdit", "沒橡皮不能移動")
    check(select(2, p:canUse("remove")) == "Tooltip_Map_CantErase", "沒橡皮不能刪")
    check(swatch(p, "Pencil").enable and not swatch(p, "RedPen").enable, "只有持有的筆色可點")
    check(swatch(p, "RedPen").tooltip == "Tooltip_Map_NeedRedPen", "缺的筆色說缺哪支")
    swatch(p, "RedPen"):forceClick()
    check(e.color:getR() == 0.2, "點不能用的色塊不換色")
    -- 撿到紅筆：保留所選鉛筆色
    e.character.inv.has["RedPen"] = true -- 用 type 也算
    NOW = NOW + 600
    p:prerender()
    check(e.color:getR() == 0.2, "撿到新筆保留所選色")
    check(swatch(p, "RedPen").enable, "新筆色塊變可用")
    swatch(p, "RedPen"):forceClick()
    check(e.color:getR() == 0.65 and swatch(p, "RedPen").selected, "改選紅筆")
    -- 丟掉紅筆：不靜默換回鉛筆，提示 NoInk、圖示與備註停用
    e.character.inv.has["RedPen"] = nil
    NOW = NOW + 600
    p:prerender()
    check(e.color:getR() == 0.65, "丟掉所選筆不自動換色")
    check(p.noticeText == NOINK, "丟筆提示 NoInk")
    check(select(2, p:canUse("icon")) == NOINK and select(2, p:canUse("note")) == NOINK, "所選筆不在：icon/note=NoInk")
    check(p:canUse("icon", ColorInfo.new(0.2, 0.2, 0.2, 1)) == true and p:canUse("icon") == false, "canUse 看傳入的顏色")
    check(p.tiles[1].enable == false and toolBtn(p, "note").enable == false, "圖示格與新增備註停用")
    check(toolBtn(p, "edit").enable == false, "鉛筆沒橡皮仍不能編")
    NOW = NOW + 600
    p.noticeText = nil
    p:prerender()
    check(p.noticeText == nil, "NoInk 只提示一次")
    swatch(p, "Pencil"):forceClick()
    check(p:canUse("icon") == true and p.tiles[1].enable, "另選持有的筆恢復")
    -- 提示 8 秒後過期
    p:notice("hello")
    NOW = NOW + 9000
    p:prerender()
    check(p.noticeText == nil, "提示逾時清除")
end

do -- 只有橡皮：能刪不能寫不能編
    local _, p = newEditor(character({ "tag:base:eraser" }))
    check(p:canUse("remove") == true, "只有橡皮可刪")
    check(p:canUse("icon") == false and p:canUse("edit") == false, "只有橡皮不能寫、不能編")
end

do -- 筆＋橡皮（type）：全開；不識字擋 note/edit，不擋 move/rotate/icon
    local _, p = newEditor(character({ "tag:base:Pen", "Base.Eraser" }))
    for _, t in ipairs({ "icon", "note", "edit", "move", "rotate", "remove" }) do check(p:canUse(t) == true, "齊全 " .. t) end
    check(p:canUse("bogus") == false, "未知工具不放行")
    local _, q = newEditor(character({ "tag:base:Pen", "Base.Eraser" }, true))
    check(select(2, q:canUse("note")) == "ContextMenu_Illiterate" and select(2, q:canUse("edit")) == "ContextMenu_Illiterate", "不識字擋備註與編輯")
    check(q:canUse("move") and q:canUse("rotate") and q:canUse("icon") and q:canUse("remove"), "不識字仍可放符號、移、轉、刪")
    check(toolBtn(q, "note").enable == false and toolBtn(q, "note").tooltip == "ContextMenu_Illiterate", "不識字鈕停用帶原因")
end

do -- 開窗前帶著持有的筆色：沿用，不被第一支覆蓋
    MP = false
    local chr = character({ "tag:base:Pen", "tag:base:BluePen" })
    local mm = element(1500, 700, 400, 300)
    local e = { mm = mm, playerNum = 0, character = chr, color = ColorInfo.new(0.156, 0.188, 0.49, 1) }
    Core.newSymbolPanel(e)
    check(e.color:getB() == 0.49, "沿用帶入的持有筆色")
end

------------------------------------------------------------------------ 分享
do
    MP = false
    local _, p = newEditor(character({ "tag:base:Pen" }))
    check(toolBtn(p, "share") == nil and #p.tools == 5, "單人沒有分享鈕")
    check(p:canUse("share") == false, "單人 share 不放行")
    MP = true
    local _, q = newEditor(character({}))
    check(toolBtn(q, "share") ~= nil and q:canUse("share") == true, "多人主玩家可分享（不看文具）")
    local found = false
    for _, l in ipairs(q.lines) do if l == "UI_MinidoracatMiniMap_SymbolPrivate" then found = true end end
    check(found, "多人顯示私人提示")
    toolBtn(q, "share"):forceClick()
    q:notice("miss")
    NOW = NOW + 9000
    q:prerender()
    check(q.stripHint == "UI_MinidoracatMiniMap_SymbolShareHint", "暫時訊息消失後恢復分享與隱藏作者的提示")
    local _, r = newEditor(character({ "tag:base:Pen" }), { pn = 1 })
    check(select(2, r:canUse("share")) == "UI_MinidoracatMiniMap_SymbolSeat", "同機副座不代送分享")
    check(toolBtn(r, "share").enable == false, "副座分享鈕停用")
    MP = false
end

------------------------------------------------------------------------ 點擊與手把
do
    local e, p = newEditor(character({ "tag:base:Pen", "Base.Eraser" }))
    p.closeBtn:forceClick()
    check(e.log[#e.log] == "close", "X 呼叫 e:close")
    -- focus：沒手把、對話框開著都不搶
    p:focus()
    check(FOCUS[0] == nil, "沒手把不搶焦點")
    e.joypad = { player = 0 }
    e.modal = {}
    p:focus()
    check(FOCUS[0] == nil, "對話框開著不搶焦點")
    e.modal = nil
    p:focus()
    check(FOCUS[0] == p and p.joyfocus, "選工具階段手把進入面板")
    local f = p:getJoypadFocus()
    check(f == p.tabs[1].tiles[1] and f.joypadFocused, "預設焦點=目前分頁第一格")
    p:onJoypadDown(Joypad.RBumper, e.joypad)
    check(p.tab == 2 and p:getJoypadFocus() == p.tabs[2].tiles[1], "RB 換分頁且焦點跟到新分頁")
    check(not p.tabs[1].tiles[1]:isReallyVisible(), "舊分頁圖示收起")
    p:onJoypadDown(Joypad.LBumper, e.joypad)
    p:onJoypadDown(Joypad.LBumper, e.joypad)
    check(p.tab == #p.tabs, "LB 由第一頁繞到最後一頁")
    check(#p.tabs == 3 and p.tileById.ModThing == nil and #p.tiles == #DEFS - 1, "沒 tab 的符號照原版不列、不多開分頁")
    p:setTab(1)
    p:setJoypadFocus(p.tabs[1].tiles[2], e.joypad)
    p:onJoypadDown(Joypad.AButton, e.joypad)
    check(e.log[#e.log] == "select:icon:X" and p.compact, "A 選圖示→收成標題列")
    p:onJoypadDown(Joypad.BButton, e.joypad)
    check(e.log[#e.log] ~= "cancel", "選點階段的手把歸主代理")
    p.backBtn:forceClick()
    check(e.log[#e.log] == "cancel", "取消鈕呼叫 e:cancel")
    p:prerender()
    check(not p.compact, "工具解除後自動回完整面板")
    p:onJoypadDown(Joypad.BButton, e.joypad)
    check(e.log[#e.log] == "cancel", "B 呼叫 e:cancel")
    e.character.inv.has["Base.Eraser"] = nil
    p:refresh()
    p:setJoypadFocus(toolBtn(p, "remove"), e.joypad)
    local n = #e.log
    p:onJoypadDown(Joypad.AButton, e.joypad)
    check(#e.log == n, "手把 A 按停用工具不觸發")
    toolBtn(p, "note"):forceClick()
    check(e.log[#e.log] == "select:note:nil", "工具鈕呼叫 e:select(tool)")
end

------------------------------------------------------------------------ 版面
do -- 大畫面右下小地圖：面板在左側，不蓋地圖外框（含收起的標題列/按鈕列）
    VIEW = { 0, 0, 1920, 1080 }
    local e, p = newEditor(character({ "tag:base:Pen" }))
    check(not overlaps(p.x, p.y, p.width, p.height, 1500, 680, 400, 345), "完整面板不蓋小地圖")
    check(p.x + p.width <= 1500 and p.x >= 0 and p.y + p.height <= 1080, "左側並排且在 viewport 內")
    check(p.body.height + p.headerH <= p.height, "捲動區在面板內")
    -- 選好工具：一條標題列，貼內框上緣外
    e.tool = "remove"
    p:refresh()
    check(p.height == p.btnH + 8 and p.y + p.height <= 700 and p.y >= 0, "標題列在內框上緣外")
    check(not overlaps(p.x, p.y, p.width, p.height, 1500, 700, 400, 300), "標題列不蓋地圖")
    check(p.stripHint == "UI_MinidoracatMiniMap_SymbolSelect", "刪除提示點選標記")
    e.tool, e.target = "move", {}
    p:refresh()
    check(p.stripHint == "UI_MinidoracatMiniMap_SymbolPlace", "已選原件的移動提示放下")
    e.tool, e.target, e.icon = "icon", nil, "Circle"
    p:refresh()
    check(p.stripTitle == "IGUI_Map_PlaceSymbol", "放符號標題用原版放置符號")
    p.drewTex = nil
    p:render()
    check(p.drewTex and p.drewTex.path == "media/ui/Circle.png", "標題列畫目前符號")
end

do -- 小地圖貼頂、滿高：標題列只能疊在地圖最上緣，仍在 viewport 內
    VIEW = { 0, 0, 800, 600 }
    local e, p = newEditor(character({ "tag:base:Pen" }), { mx = 0, my = 0, mw = 800, mh = 600 })
    e.tool = "edit"
    p:refresh()
    check(p.y >= 0 and p.y + p.height <= 600 and p.y < 300 - 50, "疊在上緣、不蓋中央準星")
end

do -- 極窄 viewport：蓋圖、夾在 viewport 內、減欄、工具單欄、可捲
    VIEW = { 0, 0, 200, 300 }
    local e, p = newEditor(character({ "tag:base:Pen" }), { mx = 0, my = 0, mw = 200, mh = 300 })
    check(p.x >= 0 and p.y >= 0 and p.x + p.width <= 200 and p.y + p.height <= 300, "蓋圖時夾在 viewport 內")
    local _, cols, toolCols = p:layoutBody(p.width - 17)
    check(cols < 8 and toolCols == 1, "窄時減欄、工具單欄")
    check(p.body:getScrollHeight() > p.body.height, "放不下時捲動")
    e.tool = "rotate"
    p:refresh()
    check(p.width <= 200 and p.stripHint == nil, "標題列太窄只留標題與取消")
    check(p.backBtn.x + p.backBtn.width <= p.width, "取消鈕永遠在列內")
end

do -- 快捷列：面板底邊讓出快捷列
    VIEW = { 0, 0, 1920, 1080 }
    HOTBAR = element(600, 1000, 700, 80)
    local _, p = newEditor(character({ "tag:base:Pen" }), { mx = 1500, my = 760, mw = 400, mh = 230 })
    check(p.y + p.height <= 1000, "不蓋快捷列")
    HOTBAR = nil
end

print(string.format("test_symbol_panel: %d passed, %d failed", passed, failures))
if failures > 0 then os.exit(1) end
