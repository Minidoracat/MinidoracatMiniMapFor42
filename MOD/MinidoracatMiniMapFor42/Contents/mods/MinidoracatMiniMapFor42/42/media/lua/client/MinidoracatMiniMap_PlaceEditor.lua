-- MinidoracatMiniMap_PlaceEditor.lua
-- 本檔範圍：收藏的新增／編輯視窗（2026-12-24 核准「完整視窗」，設計稿 temp/plan-cleared-1223）：預覽、名稱、
-- 圖標三頁、顏色、大小、「新收藏也用這個樣式」。本檔只做畫面；資料、預設值、寫檔與錯誤提示都在 _Places.lua
-- （openEditor 傳進來的 spec，欄位見 Core.openPlaceEditor）。
-- 框架最低 rev 22（UI.TileGrid）。不夠時 Core.openPlaceEditor 回 false，_Places.lua 退回原版命名框。
-- 引擎：MapSymbolDefinitions.getSymbolCount／getSymbolByIndex／getId（MapSymbolDefinitions.java:54、58、81；
-- 列舉法同 _SymbolPanel.lua）。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) then return end

local MIN_REV = 22
local NEED = { "window", "opaqueWindow", "controls", "colorPicker", "focus", "scrollPanel", "sliderRow", "preview",
    "tileGrid" }
local PAGES = {
    { id = "ui", label = "UI_MinidoracatMiniMap_PlaceIconsCommon" },
    { id = "poi", label = "UI_MinidoracatMiniMap_PlaceIconsPoi" },
    { id = "sym", label = "UI_MinidoracatMiniMap_PlaceIconsSymbols" },
}
-- 每頁的圖標（頁 id 就是前綴）；sym 頁開到才從引擎列出來
local ICONS = {
    ui = { "house", "pin", "markerStar", "markerHeart", "markerFlag", "markerCrown", "skull", "warning",
        "carSedan", "carTruck", "steeringwheel", "lock", "gift", "shop", "shieldCheck", "users",
        "deer", "chicken", "cow", "pawprint", "plug", "lightbulb", "bell", "mail" },
    poi = { "food", "grocery", "medical", "pharmacy", "police", "gunstore", "military", "fire",
        "gas", "pump", "tools", "storage", "industry", "electronics", "books", "school",
        "church", "farm", "outdoor", "prison", "retail", "parking" },
}
local COLORS = { "FFFFFF", "FFE68C", "FF8C33", "E6594D", "F472B6", "A78BFA", "38BDF8", "4ADE80" }
local PAD, GAP = 10, 8
local PER_ROW, ROWS, TILE_H, ICON = 8, 3, 38, 24
local SWATCH = 32
local GRID_BAR = 12 -- UI.TileGrid 固定留給捲軸的寬
local editors = {} -- pn → 開著的視窗（一位玩家一個）

local function framework()
    local UI = MinidoracatUI and MinidoracatUI.v1
    if not (UI and UI.API_MAJOR == 1 and type(UI.API_REVISION) == "number" and UI.API_REVISION >= MIN_REV
        and UI.CAPABILITIES) then return nil end
    for i = 1, #NEED do if not UI.CAPABILITIES[NEED[i]] then return nil end end
    return UI
end

local function indexBy(items, field, value)
    for i = 1, #items do if items[i][field] == value then return i end end
    return nil
end

-- 樣式變了才重算預覽的畫法（預覽每幀只讀）
local function styleChanged(win)
    win._look = Core.placeLook(win._style, win._spec.home)
end

local function nameChanged(field, text)
    local win = field._win
    local name = text:match("^%s*(.-)%s*$")
    win._text = name ~= "" and name or win._spec.blank
    win._textW = getTextManager():MeasureStringX(UIFont.Small, win._text)
end

-- 圖標＋名稱整組垂直置中，和地圖同一個畫法
local function drawPreview(self, x, y, w, h)
    local win = self._win
    local tz = Core.mapTextZoom()
    local lblH = win._smallH * tz
    Core.drawPlaceAt(self, win._spec.home, x + w / 2, y + (h - lblH - 2) / 2,
        Core.placeIconPx(Core.markerIconSize(), win._style), win._text, win._textW, tz, lblH, win._look)
end

--------------------------------------------------------------------------------
-- 圖標頁：每頁的清單第一次開到才建，之後同一個視窗重用。每格＝Core.placeLook 的畫法加上 icon
--------------------------------------------------------------------------------
local function pageItems(win, page)
    local items = win._pages[page]
    if items then return items end
    items = {}
    win._pages[page] = items
    local keys = ICONS[page]
    local defs = not keys and MapSymbolDefinitions.getInstance()
    for i = 1, keys and #keys or defs:getSymbolCount() do
        local icon = page .. ":" .. (keys and keys[i] or defs:getSymbolByIndex(i - 1):getId())
        local item = Core.placeLook({ icon = icon }, true)
        item.icon = icon
        items[i] = item
    end
    return items
end

local function showPage(win, page)
    local items = pageItems(win, page)
    local picked = indexBy(items, "icon", win._style.icon)
    win._grid:setScrollOffset(0)
    win._grid:setItems(items)
    win._grid:setSelectedIndex(picked)
    if picked then win._grid:scrollToIndex(picked) end
end

local function drawIcon(_, grid, item, x, y, w, h)
    local tex = item.tex or Core.placeLookTexture(item)
    if tex then
        grid:drawTextureScaled(tex, x + math.floor((w - ICON) / 2), y + math.floor((h - ICON) / 2), ICON, ICON, 1, 1, 1, 1)
    end
end
local function pickIcon(win, item)
    win._style.icon = item.icon
    styleChanged(win)
end

local function drawSwatch(_, grid, item, x, y, w, h)
    grid:drawRect(x + 3, y + 3, w - 6, h - 6, 1, item.r, item.g, item.b)
end
local function swatchLabel(_, item) return "#" .. item.hex end
local function pickSwatch(win, item)
    win._style.color = item.hex
    win._picker:setColor(item, true)
    styleChanged(win)
end
local function pickCustom(win, c)
    local hex = string.format("%02X%02X%02X", math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5),
        math.floor(c.b * 255 + 0.5))
    win._style.color = hex
    win._swatches:setSelectedIndex(indexBy(win._swatches:getItems(), "hex", hex))
    styleChanged(win)
end

local function sizeText(v)
    return string.format("%d%% (%d px)", v, Core.placeIconPx(Core.markerIconSize(), { size = v }))
end
local function sizeChanged(win, v) win._style.size = v end

-- 把 win._style 寫到各控制項（開窗、恢復預設）
local function showStyle(win)
    local style = win._style
    local page = style.icon:match("^%a+")
    win._tabs:setSelected(page, true)
    showPage(win, page)
    win._swatches:setSelectedIndex(indexBy(win._swatches:getItems(), "hex", style.color:upper()))
    win._picker:setColor(Core.placeLook(style, false), true)
    win._size:setValue(style.size, true)
    styleChanged(win)
end

-- 只換圖標、顏色、大小；名稱與開關不動
local function reset(win)
    local d = win._spec.defaults
    win._style = { icon = d.icon, color = d.color, size = d.size }
    showStyle(win)
end

-- 「新收藏也用這個樣式」只在玩家勾著、或把原本勾著的關掉時才改設定：編輯別的收藏不會誤清
local function save(win)
    local spec = win._spec
    local asDefault = win._keep:getChecked() or nil
    if not asDefault and spec.asDefault then asDefault = false end
    local ok, reason = spec.save(win._name:getText(), win._style, asDefault)
    -- 收藏已被刪、角色換人或死亡：留著也存不了。其他失敗（磁碟寫不進去）留著視窗，打好的不會丟
    if ok or reason == "gone" or reason == "noplayer" then win:close() end
end

--------------------------------------------------------------------------------
-- 視窗
--------------------------------------------------------------------------------
-- 自訂顏色區展開／收合後，下面的控制項與視窗高度跟著變；畫面放不下就捲，底部按鈕固定在視窗下緣
local function layout(win)
    local pn, picker = win._playerNum, win._picker
    local y = win._pickerY
    if picker:getIsVisible() then
        picker:setY(y)
        y = y + picker.height + GAP
    end
    win._size:setY(y)
    y = y + win._size.height + GAP
    win._keep:setY(y)
    y = y + win._keep.height + GAP
    local top, foot = win:contentTop(), win._save.height + PAD * 2
    local sy, sh = getPlayerScreenTop(pn), getPlayerScreenHeight(pn)
    local h = math.min(top + y + foot, sh - 20)
    win:setHeight(h)
    win._scroll:setHeight(h - top - foot)
    win._scroll:setScrollHeight(y)
    local by = h - foot + PAD
    win._reset:setY(by)
    win._cancel:setY(by)
    win._save:setY(by)
    win:setY(math.max(sy, math.min(win:getY(), sy + sh - h)))
end

local function toggleCustom(win)
    win._picker:setVisible(not win._picker:getIsVisible())
    layout(win)
    if win._picker:getIsVisible() then win._scroll:scrollTo(win._picker) end
end

-- 手把交給開窗的玩家（框架預設只接 player 0），隱藏時還原原焦點（同 _RemoteList.lua）。Esc 與手把 B 由
-- Focus.close 直接隱藏、不經 close()，所以收尾放在這裡
local function setVisible(self, visible)
    local was = self:getIsVisible()
    ISPanel.setVisible(self, visible)
    if was == (visible == true) then return end
    local Focus, pn = self._UI.Focus, self._playerNum
    if visible then
        Focus.onFocus(self)
        if JoypadState.players[pn + 1] then Focus.takeJoypad(self, pn) end
        return
    end
    Focus.releaseJoypad(self)
    Focus.clear(self)
    self:removeFromUIManager()
    if editors[pn] == self then editors[pn] = nil end
end

-- 等 Esc 放開才關（Focus.close）：先關掉的話，放開鍵會落到後面的世界地圖、把它一起關掉
local function onEscape(self)
    self._UI.Focus.close(self)
    return true
end

local function build(UI, pn, spec)
    local tm = getTextManager()
    local sx, sy = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
    local sw, sh = getPlayerScreenWidth(pn), getPlayerScreenHeight(pn)
    local smallH = tm:getFontHeight(UIFont.Small)
    local font = sh >= 900 and smallH <= 18 and UIFont.Medium or UIFont.Small -- 同設定視窗 studioFont
    local fontH = tm:getFontHeight(font)
    local win = UI.Window.new{ width = 440, height = 200, font = font, opaque = true, icon = "pin",
        title = getText(spec.adding and "UI_MinidoracatMiniMap_PlaceEditorAdd"
            or "UI_MinidoracatMiniMap_PlaceEditorEdit") }
    win._UI, win._playerNum, win._spec, win._smallH = UI, pn, spec, smallH
    win._pages = {}
    win._style = { icon = spec.style.icon, color = spec.style.color, size = spec.style.size }
    win:setVisible(false)
    win:addToUIManager()
    win.setVisible, win.onEscape = setVisible, onEscape

    -- 底列按鈕、圖標頁籤、「自訂...」先建：這三列的字寬決定視窗至少多寬（各語言長短不同）
    local function button(parent, key, onClick, style)
        local b = UI.Button.new{ title = getText(key), font = font, style = style, target = win, onClick = onClick }
        if parent then parent:addChild(b) end
        return b
    end
    win._reset = button(win, "UI_MinidoracatMiniMap_PlaceReset", reset, nil)
    win._cancel = button(win, "UI_MinidoracatMiniMap_PlaceCancel", win.close, nil)
    win._save = button(win, "UI_MinidoracatMiniMap_PlaceSave", save, "primary")
    local custom = button(nil, "UI_MinidoracatMiniMap_PlaceColorCustom", toggleCustom, nil)
    local pages = {}
    for i = 1, #PAGES do pages[i] = { id = PAGES[i].id, label = getText(PAGES[i].label) } end
    win._tabs = UI.Tabs.new{ items = pages, font = font, target = win, onSelect = showPage }
    local swatchW = SWATCH * #COLORS + GRID_BAR
    local rightW = win._cancel.width + GAP + win._save.width
    local width = math.min(sw - 20, math.max(440, fontH * 24, win._reset.width + GAP + rightW + PAD * 2,
        math.max(win._tabs.width, swatchW + custom.width) + PAD * 2 + GRID_BAR))
    win:setWidth(width)
    win._reset:setX(PAD)
    win._reset:setWidth(math.min(win._reset.width, width - PAD * 2 - GAP - rightW))
    win._cancel:setX(width - PAD - rightW)
    win._save:setX(width - PAD - win._save.width)

    local scroll = UI.ScrollPanel.new{ x = PAD, y = win:contentTop(), width = width - PAD, height = 100, font = font }
    win._scroll = scroll
    win:addChild(scroll)
    local cw = scroll:contentWidth()
    local y = PAD
    -- 一律先 addChild 再移位：沒有父元件時原版 setX/setY 會夾在螢幕內（同 _RemoteList.lua）
    local function add(el, gap)
        scroll:addChild(el)
        el:setY(y)
        y = y + el.height + gap
        return el
    end
    local function caption(key)
        local c = win.theme.colors.textMuted
        local label = ISLabel:new(0, 0, fontH, getText(key), c.r, c.g, c.b, c.a or 1, font, true)
        label:initialise()
        add(label, 4)
    end

    -- 預覽框夠高，放得下 300% 的圖標加名稱
    local preview = UI.Preview.new{ width = cw, draw = drawPreview,
        height = math.max(104, Core.markerIconSize() * 3 + math.ceil(smallH * Core.mapTextZoom()) + 12) }
    preview._win = win
    add(preview, GAP)

    caption("UI_MinidoracatMiniMap_PlaceName")
    local name = UI.TextField.new{ width = cw, font = font, text = spec.label or "", maxLength = spec.maxLabel,
        placeholder = getText("UI_MinidoracatMiniMap_PlaceNameBlank", spec.blank), onChange = nameChanged }
    name._win = win
    win._name = add(name, GAP)
    nameChanged(name, spec.label or "")
    -- 內層原生輸入框的 Enter（家族慣例；Focus 會包住它並吞掉這次按住）
    name._entry.onCommandEntered = function() save(win) end

    caption("UI_MinidoracatMiniMap_PlaceIcon")
    add(win._tabs, 4)
    win._grid = add(UI.TileGrid.new{ width = cw, height = TILE_H * ROWS, tileH = TILE_H,
        tileW = math.floor((cw - GRID_BAR) / PER_ROW), target = win, drawTile = drawIcon, onPick = pickIcon,
        label = getText("UI_MinidoracatMiniMap_PlaceIcon") }, GAP)

    caption("UI_MinidoracatMiniMap_PlaceColor")
    local colors = {}
    for i = 1, #COLORS do
        colors[i] = Core.placeLook({ color = COLORS[i] }, false)
        colors[i].hex = COLORS[i]
    end
    local swatches = UI.TileGrid.new{ width = swatchW, height = SWATCH, tileW = SWATCH, tileH = SWATCH, target = win,
        drawTile = drawSwatch, onPick = pickSwatch, focusLabel = swatchLabel }
    swatches:setItems(colors)
    local rowY = y
    win._swatches = add(swatches, GAP)
    scroll:addChild(custom)
    custom:setX(swatchW)
    custom:setY(rowY + math.floor((SWATCH - custom.height) / 2))
    y = math.max(y, custom.y + custom.height + GAP)
    win._pickerY = y
    win._picker = UI.ColorPicker.new{ width = cw, swatches = {}, font = font, target = win, onChange = pickCustom }
    scroll:addChild(win._picker)
    win._picker:setVisible(false)

    win._size = add(UI.SliderRow.new{ width = cw, label = getText("UI_MinidoracatMiniMap_PlaceSize"), font = font,
        min = 50, max = 300, step = 10, value = spec.style.size, format = sizeText, target = win,
        onChange = sizeChanged }, GAP)
    win._keep = add(UI.Checkbox.new{ label = getText("UI_MinidoracatMiniMap_PlaceStyle"), font = font,
        checked = spec.asDefault }, GAP)

    showStyle(win)
    layout(win)
    win:setX(sx + math.floor((sw - win.width) / 2))
    win:setY(sy + math.floor((sh - win.height) / 2))
    return win
end

-- 開視窗；回 false＝框架缺席或太舊。同一位玩家已開著的那個直接關掉、不存。
-- spec：adding（新增／編輯）、home（這筆是不是家）、label（目前名稱）、blank（名稱留空時顯示的字）、
-- style／defaults（{ icon, color, size } 三欄都有值）、asDefault（目前樣式就是新收藏的樣式）、maxLabel、
-- save(name, style, asDefault) → ok, reason（失敗的提示由它顯示）
Core.openPlaceEditor = function(pn, spec)
    local UI = framework()
    if not UI then return false end
    if editors[pn] then editors[pn]:close() end
    local win = build(UI, pn, spec)
    editors[pn] = win
    win:setVisible(true)
    win:bringToTop()
    -- 用手把的不聚焦輸入框：開窗的焦點已經落在第一個控制項，按 A 才開螢幕鍵盤
    if not JoypadState.players[pn + 1] then win._name:focus() end
    return true
end
-- 測試與 E2E 的觀測面（不是公開 API）
Core.placeEditorWindow = function(pn) return editors[pn] end
