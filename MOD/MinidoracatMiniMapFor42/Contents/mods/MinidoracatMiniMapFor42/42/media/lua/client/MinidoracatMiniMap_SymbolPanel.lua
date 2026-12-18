-- MinidoracatMiniMap_SymbolPanel.lua
-- 本檔範圍：小地圖「地圖符號」選工具浮窗（Core.newSymbolPanel）。生命週期、命中、預覽、地圖手把與
-- 模式復原歸 _SymbolEditor.lua；對話框、確認與送出歸資料層。本檔管筆色、原版分頁與圖示格、六顆工具鈕
-- （單人不顯示分享）、停用原因、私人提示、捲動、位置，以及選工具階段的手把 A／B／LB／RB。
-- 物品規則照原版 ISWorldMapSymbols.lua:1326-1434：身上與包內深層找筆（tag 或 type）與橡皮，
-- 不識字停用新增備註與整個編輯。與原版不同處：沒有角色一律不開放；選過的筆色不自動換——
-- 撿到新筆保留所選色，丟了所選的筆就顯示 NoInk、要玩家另選（原版 checkInventory 會靜默換成第一支）。
-- 版面三種：圖外並排（依序試左、右、上、下）、放不下就蓋在地圖上（可捲、欄數變少）、選好工具後收成
-- 一條標題列（貼在內框上緣外的標題列位置，再不行貼外框下方，最後才疊在地圖最上緣，不蓋中央準星）。
-- 跨模組一律呼叫時查 Core（MinidoracatMiniMapCore），不依賴其他模組的載入順序。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) then return end
if not (ISPanelJoypad and ISButton) then return end

local PAD, GAP, OUT = 6, 4, 6 -- 內距、元件間距、與小地圖外框的距離
local MAX_COLS, SCROLL_W = 8, 17 -- 原版圖示格 8 欄（ISWorldMapSymbols.lua:1205）；原版捲軸寬 17（ISScrollBar.lua:274-276）
local NOTICE_MS, CHECK_MS = 8000, 500 -- 提示停留；物品重查間隔（原版每幀查，ISWorldMapSymbols.lua:1487）
local KEY = "UI_MinidoracatMiniMap_Symbol"
local AMBER = { r = 1, g = 0.85, b = 0.4 } -- 同 Skin.COLORS.ACCENT_AMBER
local MUTED = { r = 0.62, g = 0.62, b = 0.62 }
local BG = { r = 0, g = 0, b = 0, a = 0.9 } -- 不透明到看不見後面的字（engine-ui.md 視窗 opaque 那條）
local BORDER = { r = 0.4, g = 0.4, b = 0.4, a = 1 }

-- 原版五色筆（ISWorldMapSymbols.lua:1116-1122；ISMapSymbolDialog.lua:21-27 同表）
local PENS = {
    { item = "Pen", r = 0.129, g = 0.129, b = 0.129, tip = "Tooltip_Map_NeedBlackPen" },
    { item = "Pencil", r = 0.2, g = 0.2, b = 0.2, tip = "Tooltip_Map_NeedPencil" },
    { item = "RedPen", r = 0.65, g = 0.054, b = 0.054, tip = "Tooltip_Map_NeedRedPen" },
    { item = "BluePen", r = 0.156, g = 0.188, b = 0.49, tip = "Tooltip_Map_NeedBluePen" },
    { item = "GreenPen", r = 0.06, g = 0.39, b = 0.17, tip = "Tooltip_Map_NeedGreenPen" },
}
for i = 1, #PENS do
    local p = PENS[i]
    p.color = ColorInfo.new(p.r, p.g, p.b, 1)
end
local NO_PEN = ColorInfo.new(0, 0, 0, 1) -- 一支筆都沒有時的顏色（原版 blackColor，ISWorldMapSymbols.lua:1252-1253）

local TOOLS = {
    { id = "note", key = "IGUI_Map_AddNote" },
    { id = "edit", key = "IGUI_Map_EditElement" },
    { id = "move", key = "IGUI_Map_MoveElement" },
    { id = "rotate", key = "IGUI_Map_RotateElement" },
    { id = "remove", key = "IGUI_Map_RemoveElement" },
    { id = "share", key = "IGUI_Map_Sharing", mp = true },
}
local TITLE = { icon = "IGUI_Map_PlaceSymbol" }
for i = 1, #TOOLS do TITLE[TOOLS[i].id] = TOOLS[i].key end

local function T(suffix) return getText(KEY .. suffix) end
local function clamp(v, lo, hi) return math.max(lo, math.min(v, hi)) end
local function textW(text) return getTextManager():MeasureStringX(UIFont.Small, text) end

--------------------------------------------------------------------------------
-- 物品規則（canUse 每次現查，主代理送出前也走這裡）
--------------------------------------------------------------------------------
-- 原版同式（ISWorldMapSymbols.lua:1331、1423）：深層找 tag 或 type
local function owns(inv, pen)
    if not pen.tag then pen.tag = ItemTag.get(ResourceLocation.of(pen.item)) end
    return inv:containsTagRecurse(pen.tag) or inv:containsTypeRecurse(pen.item)
end
-- 原版 canErase（ISWorldMapSymbols.lua:1433）
local function erases(inv)
    return inv:containsTypeRecurse("Base.Eraser") or inv:containsTagRecurse(ItemTag.ERASER)
end
local function penOf(color)
    if not color then return nil end
    for i = 1, #PENS do
        if color:equals(PENS[i].color) then return PENS[i] end
    end
    return nil
end
local function inventoryOf(e)
    local chr = e.character
    if not chr or chr:isDead() then return nil end
    return chr:getInventory()
end

local function canUse(e, tool, color)
    local inv = inventoryOf(e)
    if not inv then return false, T("Unavailable") end
    if tool == "share" then -- 分享不看文具；同機第二至第四位不代主帳號送
        if not isClient() then return false, T("Unavailable") end
        if e.playerNum ~= 0 then return false, T("Seat") end
        return true
    end
    if (tool == "note" or tool == "edit") and e.character:hasTrait(CharacterTrait.ILLITERATE) then
        return false, getText("ContextMenu_Illiterate")
    end
    local write = false
    for i = 1, #PENS do
        if owns(inv, PENS[i]) then
            write = true
            break
        end
    end
    if tool == "icon" or tool == "note" then
        if not write then return false, getText("Tooltip_Map_CantWrite") end
        local pen = penOf(color or e.color)
        if pen and owns(inv, pen) then return true end
        return false, T("NoInk")
    end
    if tool == "remove" then
        if erases(inv) then return true end
        return false, getText("Tooltip_Map_CantErase")
    end
    if tool == "edit" or tool == "move" or tool == "rotate" then
        if write and erases(inv) then return true end
        return false, getText("Tooltip_Map_CantEdit")
    end
    return false, T("Unavailable")
end

-- 按實測字寬換行：框架有 UI.Text.wrap 就交給它（中日韓禁則只維護一份），否則空白處斷、CJK 按字斷
-- （Kahlua 字串是 Java String，sub 以 UTF-16 unit 切，BMP 內不會切出半個字）
local function wrap(text, maxW, out)
    local UI = MinidoracatUI and MinidoracatUI.v1
    if UI and UI.CAPABILITIES and UI.CAPABILITIES.textWrap and UI.Text and UI.Text.wrap then
        local ok, lines = pcall(UI.Text.wrap, text, maxW, UIFont.Small)
        if ok and type(lines) == "table" and lines[1] ~= nil then
            for i = 1, #lines do out[#out + 1] = lines[i] end
            return
        end
    end
    local rest = text
    while rest ~= "" do
        if maxW < 16 or textW(rest) <= maxW then
            out[#out + 1] = rest
            return
        end
        local lo, hi = 1, #rest
        while lo < hi do
            local mid = math.floor((lo + hi + 1) / 2)
            if textW(rest:sub(1, mid)) <= maxW then lo = mid else hi = mid - 1 end
        end
        for i = lo, 2, -1 do
            if rest:sub(i, i) == " " then
                lo = i - 1
                break
            end
        end
        out[#out + 1] = rest:sub(1, lo)
        rest = rest:sub(lo + 1):match("^%s*(.*)$")
    end
end

--------------------------------------------------------------------------------
-- 面板
--------------------------------------------------------------------------------
local Panel = ISPanelJoypad:derive("MinidoracatMiniMapSymbolPanel")

-- 鈕自己畫手把焦點與選取框（原版圖示鈕邊框透明，焦點看不到）
local function buttonRender(b)
    ISButton.render(b)
    if b.selected then
        b:drawRectBorder(1, 1, b.width - 2, b.height - 2, 1, AMBER.r, AMBER.g, AMBER.b)
        b:drawRectBorder(0, 0, b.width, b.height, 1, AMBER.r, AMBER.g, AMBER.b)
    end
    if b.joypadFocused then
        b:drawRectBorder(0, 0, b.width, b.height, 1, 1, 1, 1)
        b:drawRectBorder(1, 1, b.width - 2, b.height - 2, 1, 1, 1, 1)
    end
end

local function addButton(parent, title, panel, onclick, w, h)
    local b = ISButton:new(0, 0, w, h, title, panel, onclick)
    b:initialise()
    parent:addChild(b)
    b.render = buttonRender
    return b
end

-- 捲動區（同 _WorldPanel.lua makeScrollPane：子元件跟著捲、模板裁切）
local function makeBody(panel)
    local body = ISPanelJoypad:new(0, 0, 10, 10)
    body:initialise()
    body:instantiate()
    body:noBackground()
    panel:addChild(body)
    body:setScrollChildren(true)
    function body:prerender()
        ISPanelJoypad.prerender(self)
        self:setStencilRect(0, 0, self.width, self.height)
    end
    function body:render()
        ISPanelJoypad.render(self)
        self:clearStencilRect()
    end
    function body:onMouseWheel(del)
        local over = (self:getScrollHeight() or 0) - self.height
        if over > 0 then self:setYScroll(clamp((self:getYScroll() or 0) - del * panel.tile * 2, -over, 0)) end
        return true
    end
    body:addScrollBars()
    return body
end

function Panel:build(e)
    self.e = e
    self.background = false
    self.tab, self.picked, self.checkedAt = 1, false, 0
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    self.fontH, self.btnH = fontH, fontH + 8
    self.tile = math.max(24, self.btnH)
    self.headerH = self.btnH + GAP * 2
    self.title = getText("IGUI_Map_MapSymbol")
    self.closeBtn = addButton(self, "X", self, Panel.onClose, self.btnH, self.btnH)
    self.closeBtn.tooltip = getText("UI_Close")
    local back = T("Back")
    self.backBtn = addButton(self, back, self, Panel.onBack, textW(back) + PAD * 2, self.btnH)
    self.body = makeBody(self)
    local body, tile = self.body, self.tile
    self.swatches = {}
    for i = 1, #PENS do
        local b = addButton(body, "", self, Panel.onSwatch, tile, self.btnH)
        b.pen = PENS[i]
        b.backgroundColor = { r = PENS[i].r, g = PENS[i].g, b = PENS[i].b, a = 1 }
        b.borderColor = { r = 1, g = 1, b = 1, a = 0.4 }
        self.swatches[i] = b
    end
    -- 分頁與圖示照原版定義順序（ISWorldMapSymbols.lua:1469-1475、1166-1239）；沒給分頁的符號
    -- （addTexture(id,path)）原版插不進分頁表、不出現在面板，這裡同樣略過
    self.tabs, self.tiles, self.tileById = {}, {}, {}
    local defs, byTab = MapSymbolDefinitions.getInstance(), {}
    for i = 1, defs:getSymbolCount() do
        local def = defs:getSymbolByIndex(i - 1)
        local id = def:getTab()
        local tab = id and byTab[id]
        if id and not tab then
            local label = getText("IGUI_Map_Tab" .. id)
            tab = { tiles = {}, button = addButton(body, label, self, Panel.onTab, textW(label) + PAD * 2, self.btnH) }
            self.tabs[#self.tabs + 1] = tab
            tab.button.tabIndex = #self.tabs
            byTab[id] = tab
        end
        if tab then
            local b = addButton(body, "", self, Panel.onTile, tile, tile)
            b.image = getTexture(def:getTexturePath())
            b.symbolId = def:getId()
            b.backgroundColor = { r = 0.5, g = 0.5, b = 0.5, a = 1 }
            b.borderColor = { r = 0, g = 0, b = 0, a = 0 }
            tab.tiles[#tab.tiles + 1] = b
            self.tiles[#self.tiles + 1] = b
            self.tileById[b.symbolId] = b
        end
    end
    self.tools, self.toolTextW = {}, 0
    for i = 1, #TOOLS do
        local t = TOOLS[i]
        if not t.mp or isClient() then
            local label = getText(t.key)
            local b = addButton(body, label, self, Panel.onTool, 10, self.btnH)
            b.tool = t.id
            self.tools[#self.tools + 1] = b
            self.toolTextW = math.max(self.toolTextW, textW(label) + PAD * 2)
        end
    end
    local tabsW = 0
    for i = 1, #self.tabs do tabsW = tabsW + self.tabs[i].button.width + GAP end
    self.naturalW = math.max(MAX_COLS * (tile + GAP), #PENS * (tile + GAP), tabsW, self.toolTextW * 2 + GAP * 2) - GAP + PAD * 2
    self.naturalW = math.max(self.naturalW, textW(self.title) + self.btnH + PAD * 3)
end

--------------------------------------------------------------------------------
-- 狀態：筆色、啟用與停用原因
--------------------------------------------------------------------------------
-- 回傳 true＝提示變了（呼叫端重排）
function Panel:apply()
    local e = self.e
    local inv = inventoryOf(e)
    if not self.picked and inv then -- 首開預設可用筆；原本就帶著持有的筆色時沿用
        local own = penOf(e.color)
        if own and owns(inv, own) then
            self.picked = true
        else
            for i = 1, #PENS do
                if owns(inv, PENS[i]) then
                    e.color, self.picked = PENS[i].color, true
                    break
                end
            end
        end
    end
    e.color = e.color or NO_PEN
    local current = penOf(e.color)
    local has = current ~= nil and inv ~= nil and owns(inv, current)
    local lost = current ~= nil and self.hadPen == current and not has
    self.hadPen = has and current or nil
    for i = 1, #self.swatches do
        local b = self.swatches[i]
        local ok = inv ~= nil and owns(inv, b.pen)
        b.enable = ok -- 直接設欄位，不用 setEnable：它會把底色改黑（ISButton.lua:416-438），看不出是哪色
        b.tooltip = not ok and getText(b.pen.tip) or nil
        b.backgroundColor.a = ok and 1 or 0.25
        b.selected = b.pen == current
    end
    local ok, why = canUse(e, "icon", e.color)
    local c = e.color
    for i = 1, #self.tiles do
        local b = self.tiles[i]
        b.enable, b.tooltip = ok, why
        local tint = b.textureColor
        if not tint then tint = {}; b.textureColor = tint end
        tint.r, tint.g, tint.b, tint.a = c:getR(), c:getG(), c:getB(), ok and 1 or 0.35
    end
    for i = 1, #self.tools do
        local b = self.tools[i]
        b.enable, b.tooltip = canUse(e, b.tool, e.color)
    end
    if lost then
        self.noticeText, self.noticeAt = T("NoInk"), getTimestampMs()
        return true
    end
    return false
end

function Panel:canUse(tool, color)
    return canUse(self.e, tool, color)
end

function Panel:notice(message)
    self.noticeText, self.noticeAt = message, getTimestampMs()
    self:layout()
end

function Panel:refresh()
    self:apply()
    self:layout()
end

--------------------------------------------------------------------------------
-- 版面
--------------------------------------------------------------------------------
-- 玩家 viewport，底邊讓出看得見的快捷列（同 _Settings.lua studio 定位）
local function viewport(pn)
    local sx, sy = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
    local sw, sh = getPlayerScreenWidth(pn), getPlayerScreenHeight(pn)
    local bottom = sy + sh
    local hotbar = getPlayerHotbar and getPlayerHotbar(pn)
    if hotbar and hotbar:isVisible() then
        local hy = hotbar:getY()
        if hy > sy and hy < bottom then bottom = hy end
    end
    return sx, sy, sw, bottom - sy
end

-- 小地圖外框；滑鼠移開時收起的標題列與按鈕列也算進去（ISMiniMap.lua:479-496），面板不蓋它們
local function mapRect(mm)
    local x, y, w, h = mm:getAbsoluteX(), mm:getAbsoluteY(), mm:getWidth(), mm:getHeight()
    local tb, bp = mm.titleBar, mm.bottomPanel
    if tb and not tb:isVisible() then
        y, h = y - tb:getHeight(), h + tb:getHeight()
    end
    if bp and not bp:isVisible() then h = h + bp:getHeight() + 1 end
    return x, y, w, h
end

-- 排捲動區內容；w＝捲動區可用寬。回傳內容高、圖示欄數、工具欄數
function Panel:layoutBody(w)
    local tile, btnH = self.tile, self.btnH
    local x, y = PAD, PAD
    for i = 1, #self.swatches do
        local b = self.swatches[i]
        if x > PAD and x + tile > w - PAD then x, y = PAD, y + btnH + GAP end
        b:setX(x)
        b:setY(y)
        x = x + tile + GAP
    end
    y, x = y + btnH + GAP, PAD
    for i = 1, #self.tabs do
        local b = self.tabs[i].button
        if x > PAD and x + b.width > w - PAD then x, y = PAD, y + btnH + GAP end
        b:setX(x)
        b:setY(y)
        b.borderColor.a = i == self.tab and 1 or 0.3
        b.selected = i == self.tab
        x = x + b.width + GAP
    end
    if #self.tabs > 0 then y = y + btnH + GAP end
    local cols = clamp(math.floor((w - PAD * 2 + GAP) / (tile + GAP)), 1, MAX_COLS)
    for t = 1, #self.tabs do
        local tiles, on = self.tabs[t].tiles, t == self.tab
        for i = 1, #tiles do
            local b = tiles[i]
            b:setVisible(on)
            if on then
                b:setX(PAD + ((i - 1) % cols) * (tile + GAP))
                b:setY(y + math.floor((i - 1) / cols) * (tile + GAP))
            end
        end
        if on then y = y + math.ceil(#tiles / cols) * (tile + GAP) end
    end
    local toolCols = (w - PAD * 2 - GAP) / 2 >= self.toolTextW and 2 or 1
    local bw = math.floor((w - PAD * 2 - GAP * (toolCols - 1)) / toolCols)
    for i = 1, #self.tools do
        local b = self.tools[i]
        b:setWidth(bw)
        b:setX(PAD + ((i - 1) % toolCols) * (bw + GAP))
        b:setY(y + math.floor((i - 1) / toolCols) * (btnH + GAP))
    end
    y = y + math.ceil(#self.tools / toolCols) * (btnH + GAP)
    return y - GAP + PAD, cols, toolCols
end

-- 底部文字：提示（琥珀）在前，多人時再接「新標記：私人可見」
function Panel:footerLines(w)
    local lines = {}
    if self.noticeText then wrap(self.noticeText, w - PAD * 2, lines) end
    self.noticeLines = #lines
    if isClient() then wrap(T("Private"), w - PAD * 2, lines) end
    return lines
end

-- 圖外依序試左、右、上、下；高度不足時可縮到 minH（剩下的捲動）。都不行回 nil
local function placeBeside(W, H, minH, vx, vy, vw, vh, mx, my, mw, mh)
    local h = math.min(H, vh)
    if h >= minH then
        if mx - OUT - W >= vx then return mx - OUT - W, clamp(my, vy, vy + vh - h), h end
        if mx + mw + OUT + W <= vx + vw then return mx + mw + OUT, clamp(my, vy, vy + vh - h), h end
    end
    if W > vw then return nil end
    local x = clamp(mx, vx, vx + vw - W)
    local room = my - OUT - vy
    if room >= minH then
        h = math.min(H, room)
        return x, my - OUT - h, h
    end
    room = vy + vh - (my + mh + OUT)
    if room >= minH then return x, my + mh + OUT, math.min(H, room) end
    return nil
end

function Panel:layoutFull(vx, vy, vw, vh, mx, my, mw, mh)
    local W = math.min(self.naturalW, vw)
    local lines = self:footerLines(W)
    local footH = #lines * self.fontH + PAD
    local contentH = self:layoutBody(W)
    local H = self.headerH + contentH + footH
    local minH = math.min(H, self.headerH + footH + self.btnH * 2 + self.tile * 2 + GAP * 4)
    local x, y, h = placeBeside(W, H, minH, vx, vy, vw, vh, mx, my, mw, mh)
    if not x then -- 沒有並排空間：選工具時可暫時蓋圖，置中於地圖、夾在自己的畫面內
        W = math.min(self.naturalW, vw)
        h = math.min(H, vh)
        x = clamp(mx + math.floor((mw - W) / 2), vx, vx + vw - W)
        y = clamp(my + math.floor((mh - h) / 2), vy, vy + vh - h)
    end
    local bodyH = math.max(0, h - self.headerH - footH)
    local cols, toolCols
    if contentH > bodyH then
        contentH, cols, toolCols = self:layoutBody(W - SCROLL_W)
    else
        contentH, cols, toolCols = self:layoutBody(W)
    end
    self:setWidth(W)
    self:setHeight(h)
    self:setX(x)
    self:setY(y)
    local body = self.body
    body:setX(0)
    body:setY(self.headerH)
    body:setWidth(W)
    body:setHeight(bodyH)
    body:setScrollHeight(contentH)
    body:setYScroll(clamp(body:getYScroll() or 0, math.min(0, bodyH - contentH), 0))
    self.closeBtn:setX(W - GAP - self.btnH)
    self.closeBtn:setY(GAP)
    self.footerY, self.lines = h - footH, lines
    self:rebuildRows(cols, toolCols)
end

function Panel:hint()
    if self.noticeText then return self.noticeText end
    local e = self.e
    if e.tool == "icon" or (e.tool == "move" and e.target ~= nil) then return T("Place") end
    if e.tool == "note" or e.target ~= nil then return nil end
    return T(e.tool == "share" and "ShareHint" or "Select")
end

function Panel:layoutCompact(vx, vy, vw, vh, mx, my, mw, mh)
    local e = self.e
    local h = self.btnH + GAP * 2
    local inner = e.inner
    local ix, iy, iw = mx, my, mw
    if inner then ix, iy, iw = inner:getAbsoluteX(), inner:getAbsoluteY(), inner:getWidth() end
    self.lead = (e.tool == "icon" or e.tool == "note") and self.tile + GAP or 0
    self.stripTitle = getText(TITLE[e.tool] or "IGUI_Map_MapSymbol")
    local hint = self:hint()
    local backW = self.backBtn.width
    local base = PAD + self.lead + textW(self.stripTitle) + GAP * 2 + backW + PAD
    local need = base + (hint and textW(hint) + GAP * 2 or 0)
    local W = math.min(vw, math.max(iw, need))
    self.stripHint = hint and need <= W and hint or nil -- 頂列太窄時只留工具名與取消
    local x = clamp(ix, vx, vx + vw - W)
    local y
    if iy - h >= vy then
        y = iy - h -- 借標題列的位置：內框上緣外，不蓋地圖
    elseif my + mh + h <= vy + vh then
        y = my + mh
    else
        y = clamp(iy, vy, vy + vh - h) -- 擺不下才疊在地圖最上緣，不蓋中央準星
    end
    self:setWidth(W)
    self:setHeight(h)
    self:setX(x)
    self:setY(y)
    self.backBtn:setX(W - PAD - backW)
    self.backBtn:setY(GAP)
end

function Panel:layout()
    local e = self.e
    local pn = e.playerNum or 0
    local vx, vy, vw, vh = viewport(pn)
    local mx, my, mw, mh = mapRect(e.mm)
    self.compact = e.tool ~= nil
    self.layoutTarget = e.target
    self.body:setVisible(not self.compact)
    self.closeBtn:setVisible(not self.compact)
    self.backBtn:setVisible(self.compact)
    if self.compact then
        self:layoutCompact(vx, vy, vw, vh, mx, my, mw, mh)
    else
        self:layoutFull(vx, vy, vw, vh, mx, my, mw, mh)
    end
end

--------------------------------------------------------------------------------
-- 手把：列＝關閉、筆色、分頁、目前分頁的圖示列、工具列；上下照列序，左右照列內順序
--------------------------------------------------------------------------------
local function chunk(panel, list, cols)
    local row = {}
    for i = 1, #list do
        row[#row + 1] = list[i]
        if #row == cols then
            panel:insertNewListOfButtons(row)
            row = {}
        end
    end
    if #row > 0 then panel:insertNewListOfButtons(row) end
end

function Panel:defaultFocus()
    local tab = self.tabs[self.tab]
    return (tab and tab.tiles[1]) or self.tools[1] or self.closeBtn
end

function Panel:rebuildRows(cols, toolCols)
    local sig = cols + toolCols * 10 + self.tab * 100
    if sig == self.rowSig then return end
    self.rowSig = sig
    local jd = self.joyfocus
    local keep = self.joypadButtonsY[1] and self:getJoypadFocus() or nil
    self:clearJoypadFocus(jd)
    self:clearJoypadButtonsList()
    self:insertNewLineOfButtons(self.closeBtn)
    chunk(self, self.swatches, #self.swatches)
    local tabs = {}
    for i = 1, #self.tabs do tabs[i] = self.tabs[i].button end
    if #tabs > 0 then self:insertNewListOfButtons(tabs) end
    local tab = self.tabs[self.tab]
    if tab then chunk(self, tab.tiles, cols) end
    chunk(self, self.tools, toolCols)
    if not (keep and keep:getIsVisible() and self:setJoypadFocus(keep, jd)) then
        self:setJoypadFocus(self:defaultFocus(), jd)
    end
    if not jd then self:clearJoypadFocus(nil) end
end

function Panel:findNextNavigableChildX() return nil end
function Panel:findNextNavigableChildY() return nil end

-- 焦點鈕在捲動區內：借原版 ensureVisible 捲捲動區（同 _WorldPanel.lua Panel:ensureVisible）
function Panel:ensureVisible()
    local body = self.body
    if not self.joyfocus then return end
    local child = self:getJoypadFocus()
    if not (child and child.parent == body) then return end
    local prev = body.joyfocus
    body.joyfocus = self.joyfocus
    body.joypadButtonsY, body.joypadIndexY, body.joypadIndex = self.joypadButtonsY, self.joypadIndexY, self.joypadIndex
    ISPanelJoypad.ensureVisible(body)
    body.joyfocus = prev
end

function Panel:onGainJoypadFocus(joypadData)
    ISPanelJoypad.onGainJoypadFocus(self, joypadData)
    local child = self:getJoypadFocus()
    if not (child and child:getIsVisible() and self:setJoypadFocus(child, joypadData)) then
        self:setJoypadFocus(self:defaultFocus(), joypadData)
    end
    self:ensureVisible()
end

function Panel:onLoseJoypadFocus(joypadData)
    ISPanelJoypad.onLoseJoypadFocus(self, joypadData)
    self:clearJoypadFocus(joypadData)
end

function Panel:setTab(index)
    if #self.tabs == 0 then return end
    self.tab = (index - 1 + #self.tabs) % #self.tabs + 1
    self:layout()
end

function Panel:onJoypadDown(button, joypadData)
    if self.compact then return end -- 選點階段的手把歸主代理（map）
    if button == Joypad.BButton then
        self.e:cancel()
    elseif button == Joypad.LBumper or button == Joypad.RBumper then
        self:setTab(self.tab + (button == Joypad.LBumper and -1 or 1)) -- 焦點在舊分頁圖示上時 rebuildRows 改到新分頁第一格
        self:ensureVisible()
    else
        ISPanelJoypad.onJoypadDown(self, button, joypadData)
    end
end

-- 手把進入選工具；對話框開著時不搶焦點
function Panel:focus()
    local e = self.e
    if e.modal or e.tool or not e.joypad then return end
    setJoypadFocus(e.joypad.player or e.playerNum, self)
end

--------------------------------------------------------------------------------
-- 點擊
--------------------------------------------------------------------------------
function Panel:onClose() self.e:close() end
function Panel:onBack() self.e:cancel() end
function Panel:onTab(button) self:setTab(button.tabIndex) end

function Panel:onSwatch(button)
    self.e.color, self.picked = button.pen.color, true
    self:apply()
end

function Panel:onTile(button)
    self.e:select("icon", button.symbolId)
    self:layout()
end

function Panel:onTool(button)
    self.e:select(button.tool)
    self:layout()
end

function Panel:onMouseWheel(del)
    if not self.compact then self.body:onMouseWheel(del) end
    return true
end

--------------------------------------------------------------------------------
-- 繪製
--------------------------------------------------------------------------------
function Panel:prerender()
    local Skin = Core.Skin
    if Skin then
        Skin.fill(self, 0, 0, self.width, self.height, BG)
        Skin.border(self, 0, 0, self.width, self.height, BORDER)
    else
        self:drawRect(0, 0, self.width, self.height, BG.a, BG.r, BG.g, BG.b)
        self:drawRectBorder(0, 0, self.width, self.height, BORDER.a, BORDER.r, BORDER.g, BORDER.b)
    end
    local e, now = self.e, getTimestampMs()
    local relayout = (e.tool ~= nil) ~= self.compact or e.target ~= self.layoutTarget
    if now - self.checkedAt >= CHECK_MS then
        self.checkedAt = now
        relayout = self:apply() or relayout
    end
    if self.noticeText and now - self.noticeAt >= NOTICE_MS then
        self.noticeText = nil
        relayout = true
    end
    if relayout then self:layout() end
end

function Panel:renderCompact()
    local e, h, fontH = self.e, self.height, self.fontH
    local x, ty = PAD, math.floor((h - fontH) / 2)
    if self.lead > 0 then
        local c, s = e.color, self.tile
        local tile = e.tool == "icon" and self.tileById[e.icon]
        if tile and tile.image then
            self:drawTextureScaledAspect(tile.image, x, math.floor((h - s) / 2), s, s, 1, c:getR(), c:getG(), c:getB())
        else
            self:drawRect(x + s / 4, math.floor((h - s / 2) / 2), s / 2, s / 2, 1, c:getR(), c:getG(), c:getB())
            self:drawRectBorder(x + s / 4, math.floor((h - s / 2) / 2), s / 2, s / 2, 1, 1, 1, 1)
        end
        x = x + self.lead
    end
    self:setStencilRect(0, 0, self.backBtn.x - GAP, h)
    self:drawText(self.stripTitle, x, ty, AMBER.r, AMBER.g, AMBER.b, 1, UIFont.Small)
    if self.stripHint then
        local c = self.noticeText and AMBER or MUTED
        self:drawText(self.stripHint, x + textW(self.stripTitle) + GAP * 2, ty, c.r, c.g, c.b, 1, UIFont.Small)
    end
    self:clearStencilRect()
end

function Panel:render()
    ISPanelJoypad.render(self)
    if self.compact then return self:renderCompact() end
    local fontH = self.fontH
    self:drawText(self.title, PAD, math.floor((self.headerH - fontH) / 2), 1, 1, 1, 1, UIFont.Small)
    self:drawRect(1, self.headerH - 1, self.width - 2, 1, 0.5, BORDER.r, BORDER.g, BORDER.b)
    self:drawRect(1, self.footerY, self.width - 2, 1, 0.5, BORDER.r, BORDER.g, BORDER.b)
    local lines, y = self.lines, self.footerY + math.floor(PAD / 2)
    for i = 1, #lines do
        local c = i <= self.noticeLines and AMBER or MUTED
        self:drawText(lines[i], PAD, y, c.r, c.g, c.b, 1, UIFont.Small)
        y = y + fontH
    end
end

-- 第一次 refresh 要在加入 UIManager 之後，原版手把焦點只接受 isReallyVisible 的元件。
function Core.newSymbolPanel(e)
    local panel = Panel:new(0, 0, 10, 10)
    panel:initialise()
    panel:instantiate()
    panel:build(e)
    return panel
end
