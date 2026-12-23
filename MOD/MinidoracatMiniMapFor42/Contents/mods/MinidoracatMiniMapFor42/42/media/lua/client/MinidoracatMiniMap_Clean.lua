-- 清爽模式：偏好共用，開關只活在這個角色。只在繪製與命中時問遮罩，不改圖層開關。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) or Core.cleanSection then return end

local UI = "UI_MinidoracatMiniMap_Clean"
local BIND = "MinidoracatMiniMap_Clean"
local EYE, SLASH = "media/ui/minimap_clean.png", "media/ui/minimap_clean_on.png"
local pins = { id = "CleanPins", label = UI .. "Pins", default = 1, rebuild = true,
    items = { UI .. "PinsAll", UI .. "PinsNames", UI .. "PinsKeep" } }
local function layer(name, field, default)
    return { id = "Clean" .. name, label = UI .. name, layer = field, default = default, rebuild = true }
end
local ticks = {
    layer("Poi", "poi", true), layer("Tint", "tint", true), layer("Parking", "parking", true),
    layer("Pumps", "pumps", true),
    layer("Sketch", "sketch", false), layer("Zones", "zones", false), layer("Markers", "markers", false),
    layer("Scan", "scan", false), layer("Zombie", "zombie", false),
}
Core.cleanSection = { id = "clean", label = UI, iconTex = EYE, combos = { pins }, ticks = ticks }
local opts = Core.modOptions
if opts then
    opts:addSeparator()
    opts:addTitle(UI)
    opts:addDescription(UI .. "Hide")
    local combo = opts:addComboBox(pins.id, pins.label)
    for i = 1, #pins.items do combo:addItem(pins.items[i], i == pins.default) end
    for i = 1, #ticks do
        local entry = ticks[i]
        opts:addTickBox(entry.id, entry.label, entry.default)
    end
end

local mask, active, hintUntil = {}, {}, {}
local hasItems
local revision = 0
function Core.cleanApply()
    local choice = Core.getComboIndex(pins.id, pins.default)
    mask.pins = pins.items[choice] and choice or pins.default
    hasItems = mask.pins ~= 3
    for i = 1, #ticks do
        local entry = ticks[i]
        local hide = Core.getBoolOption(entry.id, entry.default)
        mask[entry.layer] = hide
        if hide then hasItems = true end
    end
    if not hasItems then
        for pn = 0, 3 do
            if active[pn] then
                active[pn] = nil
                hintUntil[pn] = getTimestampMs() + 1500
            end
        end
    end
    revision = revision + 1 -- ESC 套用也可能只改綁鍵
end

function Core.cleanHasItems()
    if hasItems == nil then Core.cleanApply() end
    return hasItems
end

function Core.cleanOn(pn)
    return active[pn] == true
end

function Core.cleanMaskFor(pn)
    if active[pn] then return mask end
end

function Core.cleanMask(inner)
    -- ISMiniMapInner 也會被其他 MOD 拿去當獨立的車內螢幕。
    if not active[inner.playerNum or 0] or inner == ISWorldMap_instance then return nil end
    if inner.parent and inner.parent.inner == inner then return mask end
end

function Core.toggleClean(pn)
    if not Core.cleanHasItems() then
        Core.navMessage(pn, getText(UI .. "Empty"), false)
        return false
    end
    if active[pn] then active[pn] = nil else active[pn] = true end
    hintUntil[pn] = getTimestampMs() + 1500
    if Core.settingsAfterApply then Core.settingsAfterApply() end
    return Core.cleanOn(pn)
end

Events.OnCreatePlayer.Add(function(pn)
    active[pn], hintUntil[pn] = nil, nil
    if Core.settingsAfterApply then Core.settingsAfterApply() end
end)
Events.OnGameStart.Add(function()
    active, hintUntil = {}, {}
    Core.cleanApply()
end)

-- 原版 getKey 只有主鍵；MainOptions 另有替代鍵、修飾鍵和 MOD 綁定。只掃候選鍵和提示，不逐幀掃。
local function keyRow()
    if not MainOptions then return nil end
    local rows = MainOptions.keyText
    if not (rows and rows[1]) then rows = MainOptions.keys end
    if not rows then return nil end
    for i = 1, #rows do
        local v = rows[i]
        if v.value == BIND or (v.txt and v.txt:getName() == BIND) then return v, rows end
    end
end

local function taken(rows, own, key, pressed)
    for i = 1, #rows do
        local v = rows[i]
        if v ~= own and (key == (v.keyCode or v.key) or key == v.altCode) then
            local shift, ctrl, alt = v.shift or false, v.ctrl or false, v.alt or false
            if shift == (own.shift or false) and ctrl == (own.ctrl or false) and alt == (own.alt or false) then return true end
            -- isKey 只以主鍵查競爭組合；替代鍵和 ModOptions 登記的動作也要讓位。
            if pressed and shift == isShiftKeyDown() and ctrl == isCtrlKeyDown() and alt == isAltKeyDown() then return true end
        end
    end
    return false
end

function Core.cleanKeyText()
    local v, rows = keyRow()
    local game = getCore()
    local key, alt = game:getKey(BIND), game:getAltKey(BIND)
    if not v or (key == 0 and alt == 0) then return getText(UI .. "Unbound") end
    local prefix = (v.ctrl and "Ctrl+" or "") .. (v.shift and "Shift+" or "") .. (v.alt and "Alt+" or "")
    local function label(code)
        local text = prefix .. getKeyName(code)
        if taken(rows, v, code, false) then return getText(UI .. "Taken", text) end
        return text
    end
    if key == 0 then return label(alt) end
    if alt == 0 or alt == key then return label(key) end
    return label(key) .. " / " .. label(alt)
end

-- 首次按下取修飾鍵；GameKeyboard 此時已排除輸入框、UI 吃掉的鍵與長按重複。
Events.OnKeyStartPressed.Add(function(key)
    local game = getCore()
    -- 沿用原版修飾鍵優先序；按住跑步鍵仍可用沒被其他組合占用的逗號。
    if key == 0 or not game:isKey(BIND, key) then return end
    local player = getSpecificPlayer(0)
    if not player or player:isDead() or game:isDoingTextEntry() then return end
    local mm = getPlayerMiniMap(0)
    if not mm or not mm:isReallyVisible() or (mm.hideInventoryX and JoypadState and JoypadState.players[1]) then return end
    local wm = ISWorldMap_instance
    if wm and (wm.playerNum or 0) == 0 and wm:isVisible() then return end
    if MainOptions and MainOptions.instance and MainOptions.instance:isReallyVisible() then return end
    if Core.searchOpen and Core.searchOpen(0) then return end
    if Core.featureAllowed and not Core.featureAllowed(0, "minimap", "mini") then return end
    local v, rows = keyRow()
    if v and not taken(rows, v, key, true) then Core.toggleClean(0) end
end)

function Core.cleanTooltip(pn)
    return getText(active[pn] and UI .. "Stop" or UI .. "Start") .. "  [" .. Core.cleanKeyText() .. "]"
end

function Core.installCleanButton(mm)
    local ref, pn = mm.button4, mm.playerNum or 0
    local btn = ISButton:new(0, ref.y, ref.width, ref.height, "", mm, function()
        Core.toggleClean(pn)
    end)
    btn:initialise()
    local size = math.min(24, ref.width - 6, ref.height - 6)
    btn:forceImageSize(size, size)
    local function update(self)
        local hover = self.mouseOver or self.joypadFocused
        local on = Core.cleanOn(pn)
        if self._cleanOn ~= on then self:setImage(getTexture(on and SLASH or EYE)) end
        if self._cleanOn ~= on or self._cleanRevision ~= revision or (hover and not self._cleanHover) then
            self.tooltip = Core.cleanTooltip(pn)
        end
        self._cleanHover, self._cleanOn, self._cleanRevision = hover, on, revision
    end
    btn.prerender = function(self)
        update(self)
        ISButton.prerender(self)
    end
    update(btn)
    mm.bottomPanel:addChild(btn)
    mm._minidoracatCleanBtn = btn
end

-- 狀態只畫在角落，不建可點元件。上緣若有導航箭頭或旗子，讓出它與距離標籤的位置。
local function message(key)
    local text, tm = getText(UI .. key), getTextManager()
    return { text = text, w = tm:MeasureStringX(UIFont.Small, text), h = tm:getFontHeight(UIFont.Small) }
end
local badge, started, stopped
function Core.drawCleanHint(inner, pn)
    if not active[pn] and not hintUntil[pn] then return end
    if not (inner.parent and inner.parent.inner == inner) then return end
    if hintUntil[pn] and getTimestampMs() >= hintUntil[pn] then hintUntil[pn] = nil end
    if not active[pn] and not hintUntil[pn] then return end
    if not badge then badge, started, stopped = message("Badge"), message("On"), message("Off") end
    local msg = hintUntil[pn] and (active[pn] and started or stopped) or badge
    local tz = Core.mapTextZoom()
    local w, h = math.ceil(msg.w * tz), math.ceil(msg.h * tz)
    local right = inner._minidoracatCleanRight or inner.width
    local room = right - math.max(42, inner.width * 0.4)
    local tiny = inner.width < 160 or w + 20 > room or h + 10 > inner.height / 3
    if tiny then w, h = 16, 16 end
    if w + 16 > room or h + 10 > inner.height - (inner._minidoracatNavBarH or 0) then return end
    local x = math.floor(right - w - 10)
    inner:drawRect(x - 5, 5, w + 10, h + 4, 0.76, 0, 0, 0)
    if tiny then
        inner:drawTextureScaled(getTexture(active[pn] and SLASH or EYE), x, 7, w, h, 1, 1, 1, 1)
    else
        Core.drawMapText(inner, msg.text, x, 7, 1, 1, 1, 1, UIFont.Small, tz)
    end
end
