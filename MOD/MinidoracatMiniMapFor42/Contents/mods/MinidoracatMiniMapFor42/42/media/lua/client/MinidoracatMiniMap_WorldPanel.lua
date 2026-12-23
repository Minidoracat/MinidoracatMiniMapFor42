-- MinidoracatMiniMap_WorldPanel.lua
-- 本檔範圍：世界地圖（M）按鈕列「MiniMap」鈕開的面板（2026-12-12 面板 A）。本 MOD 在世界地圖上的
-- 開關集中在這裡（2026-10-18 使用者裁定：原版齒輪選項面板在 debug 與多人管理員會列出全部原版選項，
-- 已經太長，本 MOD 不再往裡面加勾選）。內容分三組：
--   (1) 兩張地圖共用：圖片化地圖；
--   (2) 世界地圖圖層：地圖圖層（WMLayers）與縮排在它底下的各圖層世界地圖那格；
--   (3) 不受圖層總開關影響：家與收藏、導航路線、自訂道路、手繪、陣營分享目標、MOD 地圖框線
--       （有地圖包才列），多人另有「只看陣營與安全屋成員的標記」。
-- 格、預設值與停用條件都來自 Core.LAYER_MAPS（設定視窗「顯示在」列同一張）；停用原因優先動態查
-- Core.settingsEntryDisabledKey，不在時退回 Core.settingsEntryEnabled＋既有鍵 ServerDisabled，
-- 並直接顯示在停用列下方。面板高度上限為螢幕高 70%，超過時內容放入可捲子面板（setScrollChildren＋
-- addScrollBars，手把靠 ISPanelJoypad:ensureVisible），底部固定放「完整設定...」鈕開設定視窗。
-- 面板沿用原版選項面板 WorldMapOptions（黑底、手把 B 回按鈕列，ISWorldMap.lua:204-224），是世界地圖的
-- 子元件；每次打開都重建，伺服器閘門與區域 addon 有無照當下。勾選每幀讀選項值（ESC 頁、設定視窗改了也
-- 同步），寫入同設定視窗：setValue → apply（開著的設定視窗跟著重建）→ save。
-- 載入序：字母序在主檔與 _Settings 之後；Core.toggleWorldPanel 由主檔按鈕列的 MiniMap 鈕在點擊時呼叫。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready and Core.LAYER_MAPS) then return end
if not (WorldMapOptions and ISTickBox and ISLabel and ISButton) then return end

-- {LAYER_MAPS 名稱, 列名翻譯鍵}。LAYERS 吃「地圖圖層」總開關（縮排；總開關關＝停用、值保留），
-- OTHERS 不是圖層、不受總開關影響（同世界地圖 prerender wrap 的分法）
local LAYERS = {
    { "poi", "UI_MinidoracatMiniMap_SecPOI" }, { "tint", "UI_MinidoracatMiniMap_SecTint" },
    { "parking", "UI_MinidoracatMiniMap_Parking" }, { "pumps", "UI_MinidoracatMiniMap_Pumps" },
    { "zones", "UI_MinidoracatMiniMap_SecZones" }, { "zombie", "UI_MinidoracatMiniMap_SecZombie" },
    { "wild", "UI_MinidoracatMiniMap_RowWild" }, { "livestock", "UI_MinidoracatMiniMap_RowLivestock" },
    { "vehicles", "UI_MinidoracatMiniMap_SecVehicles" }, { "safehouse", "UI_MinidoracatMiniMap_SecSafehouse" },
}
local OTHERS = {
    { "places", "UI_MinidoracatMiniMap_RowPlaces" }, { "navRoute", "UI_MinidoracatMiniMap_RowNavRoute" },
    { "customRoads", "UI_MinidoracatMiniMap_RoadSecTitle" }, { "sketch", "UI_MinidoracatMiniMap_SketchSecTitle" },
    { "shared", "UI_MinidoracatMiniMap_RowShared" },
    { "mapBounds", "UI_MinidoracatMiniMap_MapBoundsRow" },
}

local Panel = WorldMapOptions:derive("MinidoracatMiniMapWorldPanel")
Panel.PAD_X = 11
Panel.SUB_X = 27
Panel.TOP_PAD = 6
Panel.GROUP_GAP = 8
Panel.HEADER_GAP = 4
Panel.ROW_GAP = 6
Panel.REASON_GAP = 1
Panel.FOOTER_TOP_PAD = 7
Panel.SCROLLBAR_W = 17

local function writeOption(id, value)
    local modOptions = Core.modOptions
    local opt = modOptions and modOptions:getOption(id)
    if not opt then return end
    opt:setValue(value)
    if modOptions.apply then modOptions:apply() end
    PZAPI.ModOptions:save()
end

-- 停用原因翻譯鍵：優先動態查設定視窗匯出的 Core.settingsEntryDisabledKey；不在時退回既有
-- Core.settingsEntryEnabled＋ServerDisabled（與設定視窗共用同一句，不另造短句）
function Panel.disabledReasonKey(cell, pn)
    if cell == nil then return nil end
    local keyFn = Core.settingsEntryDisabledKey
    if type(keyFn) == "function" then
        return keyFn(cell, pn, nil)
    end
    local enabledFn = Core.settingsEntryEnabled
    if type(enabledFn) == "function" and not enabledFn(cell, pn, nil) then
        return "UI_MinidoracatMiniMap_ServerDisabled"
    end
    return nil
end

-- 組裝三組列規格（群組標題鍵＋各列資料），供先量自然高度決定要不要建可捲子面板，再逐列建立
function Panel.buildGroups(self)
    local mp = isClient()
    local pn = self.map and self.map.playerNum or 0
    local options = Core.modOptions
    local sharedRows = {
        { id = "MapImagery", default = true, labelKey = "UI_MinidoracatMiniMap_MapImagery",
            tooltipKey = "UI_MinidoracatMiniMap_MapImagery_tooltip" },
    }
    local layerRows = {
        { id = "WMLayers", default = true, labelKey = "UI_MinidoracatMiniMap_WMLayers",
            tooltipKey = "UI_MinidoracatMiniMap_WMLayers_tooltip" },
    }
    for i = 1, #LAYERS do
        local entry = Core.LAYER_MAPS[LAYERS[i][1]]
        local cell = entry and entry[2]
        -- 選項沒註冊（自訂區域：沒有區域 addon）或多人限定的格在單機：不列
        if cell and options and options:getOption(cell.id) and (mp or not cell.mpOnly) then
            layerRows[#layerRows + 1] = {
                id = cell.id, default = cell.default, labelKey = LAYERS[i][2],
                tooltipKey = "UI_MinidoracatMiniMap_WMCell_tooltip", sub = true,
                reasonKey = Panel.disabledReasonKey(cell, pn),
            }
        end
    end
    local otherRows = {}
    for i = 1, #OTHERS do
        local entry = Core.LAYER_MAPS[OTHERS[i][1]]
        local cell = entry and entry[2]
        if cell and options and options:getOption(cell.id) and (mp or not cell.mpOnly) then
            otherRows[#otherRows + 1] = {
                id = cell.id, default = cell.default, labelKey = OTHERS[i][2],
                reasonKey = Panel.disabledReasonKey(cell, pn),
            }
        end
    end
    if mp then
        otherRows[#otherRows + 1] = {
            id = "RemoteTrustedOnly", default = false, labelKey = "UI_MinidoracatMiniMap_RemoteTrustedOnly",
            tooltipKey = "UI_MinidoracatMiniMap_RemoteTrustedOnly_tooltip",
        }
    end
    return {
        { key = "UI_MinidoracatMiniMap_WmGroupShared", rows = sharedRows },
        { key = "UI_MinidoracatMiniMap_WmGroupLayers", rows = layerRows },
        { key = "UI_MinidoracatMiniMap_WmGroupOther", rows = otherRows },
    }
end

function Panel.measureContentHeight(groups, fontH)
    local y = Panel.TOP_PAD
    local rowH = fontH + 4
    for g = 1, #groups do
        local rows = groups[g].rows
        if #rows > 0 then
            if g > 1 then y = y + Panel.GROUP_GAP end
            y = y + fontH + Panel.HEADER_GAP
            for i = 1, #rows do
                y = y + rowH
                if rows[i].reasonKey then y = y + Panel.REASON_GAP + fontH end
                y = y + Panel.ROW_GAP
            end
        end
    end
    return y
end

function Panel.makeScrollPane(self, y, h, wheelStep)
    local scroll = ISPanelJoypad:new(0, y, 300, h)
    scroll:initialise()
    scroll:instantiate()
    scroll:noBackground()
    self:addChild(scroll)
    scroll:setX(0)
    scroll:setY(y)
    scroll:setScrollChildren(true)
    if scroll.javaObject and scroll.javaObject.setRenderClippedChildren then
        scroll.javaObject:setRenderClippedChildren(false)
    end
    function scroll:prerender()
        ISPanelJoypad.prerender(self)
        self:setStencilRect(0, 0, self.width, self.height)
    end
    function scroll:render()
        ISPanelJoypad.render(self)
        self:clearStencilRect()
        if self.repaintStencilRect then
            self:repaintStencilRect(0, 0, self.width, self.height)
        end
    end
    function scroll:onMouseWheel(del)
        local sh = self:getScrollHeight() or 0
        local ah = self.getScrollAreaHeight and self:getScrollAreaHeight() or self.height
        if sh > ah then
            self:setYScroll((self:getYScroll() or 0) - del * wheelStep)
            return true
        end
        return false
    end
    return scroll
end

function Panel:addGroupHeader(host, key, fontH)
    local lbl = ISLabel:new(0, 0, fontH, getText(key), 0.72, 0.72, 0.72, 1, UIFont.Small, true)
    lbl:initialise()
    host:addChild(lbl)
    lbl:setX(Panel.PAD_X)
    lbl:setY(self._rowY)
    lbl._minidoracatGroup = key
    self._rowY = lbl:getBottom() + Panel.HEADER_GAP
    return lbl
end

-- 一列勾選：row＝buildGroups 產出的列規格；先 addChild 再 addOption／setX／setY 避免長清單被
-- 原版 ISUIElement.getKeepOnScreen 夾回螢幕高內（ISUIElement.lua:188-256）
function Panel:addRow(host, row, fontH)
    local id, default = row.id, row.default
    local sub = row.sub == true
    local rowH = fontH + 4
    local x = sub and Panel.SUB_X or Panel.PAD_X
    local tick = ISTickBox:new(0, 0, 10, rowH, "", self,
        function(_, _, selected) writeOption(id, selected and true or false) end)
    tick:initialise()
    host:addChild(tick)
    local label = getText(row.labelKey)
    tick:addOption(label)
    tick:setWidthToFit()
    tick:setX(x)
    tick:setY(self._rowY)
    local reasonKey = row.reasonKey
    local gated = reasonKey ~= nil
    if gated then
        tick.tooltip = getText(reasonKey)
    elseif row.tooltipKey then
        tick.tooltip = getText(row.tooltipKey) -- 滑鼠停在選項上才顯示（ISTickBox.lua:113-133）
    end
    local origPrerender = tick.prerender
    function tick:prerender()
        self:setSelected(1, Core.getBoolOption(id, default) == true)
        self:disableOption(label, gated or (sub and not Core.getBoolOption("WMLayers", true)))
        origPrerender(self)
    end
    self:insertNewLineOfButtons(tick) -- 手把一列一顆（同原版 ISWorldMap.lua:77）
    tick._minidoracatOption = id -- E2E 依選項鍵找列
    self._rowY = tick:getBottom()
    if gated then
        local reason = ISLabel:new(0, 0, fontH, getText(reasonKey), 0.95, 0.55, 0.25, 1, UIFont.Small, true)
        reason:initialise()
        host:addChild(reason)
        local textOff = (tick.leftMargin or 0) + (tick.boxSize or rowH) + (tick.textGap or 10)
        reason:setX(x + textOff)
        reason:setY(self._rowY + Panel.REASON_GAP)
        reason._minidoracatDisabledFor = id
        reason._minidoracatDisabledKey = reasonKey
        tick._minidoracatReasonLabel = reason
        tick._minidoracatDisabledKey = reasonKey
        self._rowY = reason:getBottom()
    end
    self._rowY = self._rowY + Panel.ROW_GAP
    return tick
end

function Panel:onOpenSettings()
    local map = self.map
    local hadFocus = self.joyfocus
    self:setVisible(false)
    if hadFocus and map and map.buttonPanel and setJoypadFocus then
        setJoypadFocus(hadFocus.player, map.buttonPanel)
    end
    if Core.toggleSettingsWindow then
        Core.toggleSettingsWindow(map)
    end
end

function Panel:createChildren()
    self.joypadButtonsY = {}
    self.allJoypadButtons = {}
    self.joypadIndex, self.joypadIndexY = 1, 1
    local tm = getTextManager()
    local fontH = tm:getFontHeight(UIFont.Small)
    local rowH = fontH + 4
    local titleH = self:titleBarHeight()
    local btnH = fontH + 8
    local bottomPad = math.max(8, self:resizeWidgetHeight())
    local footerH = 1 + Panel.FOOTER_TOP_PAD + btnH + bottomPad
    local groups = Panel.buildGroups(self)
    local contentH = Panel.measureContentHeight(groups, fontH)
    local screenH = getCore():getScreenHeight()
    local maxH = math.floor(screenH * 7 / 10)
    local naturalH = titleH + contentH + footerH
    local needScroll = naturalH > maxH and ISPanelJoypad ~= nil
    local scrollH = math.max(1, maxH - titleH - footerH)
    local host = self
    self._scroll = nil
    if needScroll then
        host = Panel.makeScrollPane(self, titleH, scrollH, (rowH + Panel.ROW_GAP) * 2)
        self._scroll = host
        self._rowY = Panel.TOP_PAD
    else
        self._rowY = titleH + Panel.TOP_PAD
    end
    for g = 1, #groups do
        local group = groups[g]
        if #group.rows > 0 then
            if g > 1 then self._rowY = self._rowY + Panel.GROUP_GAP end
            self:addGroupHeader(host, group.key, fontH)
            for i = 1, #group.rows do
                self:addRow(host, group.rows[i], fontH)
            end
        end
    end
    -- 尺寸：標題列、底部按鈕與所有列寬取最大；有捲軸時右側預留捲軸槽
    local settingsLabel = getText("UI_MinidoracatMiniMap_WmFullSettings")
    local titleW = tm:MeasureStringX(self.titleBarFont or UIFont.Small, self.title or "") + Panel.PAD_X * 2
    local footerW = tm:MeasureStringX(UIFont.Small, settingsLabel) + 20 + Panel.PAD_X * 2
    local contentMaxR, contentMaxB = 0, 0
    for _, child in pairs(host:getChildren()) do
        contentMaxR = math.max(contentMaxR, child:getRight())
        contentMaxB = math.max(contentMaxB, child:getBottom())
    end
    local extraR = needScroll and (Panel.PAD_X + Panel.SCROLLBAR_W) or Panel.PAD_X
    local panelW = math.max(titleW, footerW, contentMaxR + extraR)
    local sepY, panelH
    if needScroll then
        host:setWidth(panelW)
        host:setHeight(scrollH)
        host:addScrollBars()
        host:setScrollHeight(contentMaxB + Panel.ROW_GAP)
        sepY = titleH + scrollH
        panelH = maxH
    else
        sepY = contentMaxB + Panel.ROW_GAP
        panelH = sepY + footerH
    end
    -- 底部固定區：「完整設定...」→ Core.toggleSettingsWindow(self.map)
    self._footerSepY = sepY
    local btnY = sepY + 1 + Panel.FOOTER_TOP_PAD
    local btnW = panelW - Panel.PAD_X * 2
    local btn = ISButton:new(0, 0, btnW, btnH, settingsLabel, self, Panel.onOpenSettings)
    btn:initialise()
    btn.backgroundColor = { r = 0.08, g = 0.08, b = 0.08, a = 0.9 }
    btn.backgroundColorMouseOver = { r = 0.18, g = 0.18, b = 0.18, a = 1.0 }
    btn.borderColor = { r = 0.4, g = 0.4, b = 0.4, a = 0.8 }
    btn._minidoracatFullSettings = true
    self:addChild(btn)
    btn:setX(Panel.PAD_X)
    btn:setY(btnY)
    btn:setWidth(btnW)
    self:insertNewLineOfButtons(btn)
    self._settingsBtn = btn
    self:setWidth(panelW)
    self:setHeight(panelH)
end

function Panel:prerender()
    WorldMapOptions.prerender(self)
    if self._footerSepY then
        self:drawRect(1, self._footerSepY, self.width - 2, 1, 0.5, 0.4, 0.4, 0.4)
    end
end

-- 單欄一列一顆：跳過幾何投影搜尋，直接照 joypadButtonsY 順序上下移動，
-- 避免捲動子面板內外的 getAbsoluteY 重疊時跳錯列或跳過縮排列
function Panel:findNextNavigableChildY()
    return nil
end

-- 有可捲子面板且手把焦點在子面板內的列時，委派原版 ISPanelJoypad:ensureVisible 捲動子面板
function Panel:ensureVisible()
    local scroll = self._scroll
    if not (scroll and self.joyfocus) then return end
    local children = self:getVisibleChildren(self.joypadIndexY)
    local child = children[self.joypadIndex]
    if not (child and child.parent == scroll) then return end
    local prevFocus = scroll.joyfocus
    scroll.joyfocus = self.joyfocus
    scroll.joypadButtonsY = self.joypadButtonsY
    scroll.joypadIndexY = self.joypadIndexY
    scroll.joypadIndex = self.joypadIndex
    ISPanelJoypad.ensureVisible(scroll)
    scroll.joyfocus = prevFocus
end

-- 點面板外面收起；點的是開它的那顆鈕時不收（交給鈕的切換，同原版 optionBtn 的處理 ISWorldMap.lua:191-202）
function Panel:onMouseDownOutside(x, y)
    if self:isMouseOver() or (self.button and self.button:isMouseOver()) then return end
    self:setVisible(false)
    if self.joyfocus then setJoypadFocus(self.joyfocus.player, self.map.buttonPanel) end
end

-- 開／關。開＝重建後貼在按鈕上方（位置算法同原版 onChangeOptions，ISWorldMap.lua:1092-1110）
function Core.toggleWorldPanel(map, button)
    local old = map._minidoracatWorldPanel
    if old and old:isVisible() then
        old:setVisible(false)
        return
    end
    if old then map:removeChild(old) end
    local panel = Panel:new(0, 0, 300, 300, map)
    panel.title = getText("UI_MinidoracatMiniMap_Options")
    panel.button = button
    map:addChild(panel) -- addChild → instantiate → createChildren
    map._minidoracatWorldPanel = panel
    if map.optionsUI and map.optionsUI:isVisible() then map.optionsUI:setVisible(false) end
    local px = math.max(0, math.min(map.width - 20 - panel.width, button.parent.x + button.x))
    local py = math.max(0, button.parent.y + button.y - panel.height)
    panel:setX(px)
    panel:setY(py)
    local pn = map.playerNum or 0
    if JoypadState and JoypadState.players and JoypadState.players[pn + 1] then
        setJoypadFocus(pn, panel)
    end
end
