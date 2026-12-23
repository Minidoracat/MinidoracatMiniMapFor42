-- lua scripts/test_clean.lua：載真 _Clean 和資源點選單入口，換掉引擎邊界。
local base = "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_"
local hooks, values, messages = {}, { PoiIcons = false }, {}
local function event(name)
    return { Add = function(fn) hooks[name] = fn end }
end
Events = { OnKeyStartPressed = event("press"), OnGameStart = event("start"), OnCreatePlayer = event("spawn") }
local function option(id, default)
    if values[id] == nil then return default end
    return values[id]
end
local Core = { ready = true, Cleared = {}, getBoolOption = option, getComboIndex = option,
    navMessage = function(pn, text) messages[pn] = text end }
MinidoracatMiniMapCore = Core
local function mini(pn)
    local mm = { playerNum = pn, visible = true, isReallyVisible = function(self) return self.visible end,
        button4 = { y = 1, width = 25, height = 25 }, bottomPanel = { addChild = function(self, b) self.btn = b end } }
    mm.inner = { parent = mm, width = 320, height = 240, playerNum = pn, _minidoracatFreelook = true,
        _minidoracatFrame = 6, _minidoracatPoiHitFrame = 6, _minidoracatPoiHit = { bw = 3, bh = 2 } }
    return mm
end
local first, second = mini(0), mini(1)
function getPlayerMiniMap(pn) return pn == 0 and first or second end
local player = { isDead = function(self) return self.dead end }
function getSpecificPlayer() return player end
local function row(name, key, alt)
    return { txt = { getName = function() return name end }, keyCode = key, altCode = alt or 0 }
end
local own, other = row("MinidoracatMiniMap_Clean", 51), row("Other", 30)
MainOptions = { keyText = { { value = "[MinidoracatMiniMap]" }, own, other } }
local game = { getKey = function() return own.keyCode end, getAltKey = function() return own.altCode end,
    isDoingTextEntry = function(self) return self.typing end }
function game:isKey(name, key)
    assert(name == "MinidoracatMiniMap_Clean")
    return (own.keyCode == key or own.altCode == key)
        and (not own.shift or self.shift) and (not own.ctrl or self.ctrl) and (not own.alt or self.alt)
end
function getCore() return game end
function getKeyName(key) return ({ [51] = ",", [37] = "K", [30] = "A" })[key] end
function isShiftKeyDown() return game.shift == true end
function isCtrlKeyDown() return game.ctrl == true end
function isAltKeyDown() return game.alt == true end
function getText(key, arg) return key:gsub("UI_MinidoracatMiniMap_Clean", "") .. (arg or "") end
local time = 0
function getTimestampMs() return time end
function getTexture(path) return path end
ISButton = {}
function ISButton:new(x, y, w, h, title, target, click)
    return setmetatable({ target = target, onclick = click }, { __index = self })
end
function ISButton:initialise() end
function ISButton:forceImageSize(w, h) self.imageW, self.imageH = w, h end
function ISButton:setImage(image) self.image = image end
function ISButton:prerender() end
local function has(text, part) return text:find(part, 1, true) ~= nil end

dofile(base .. "Clean.lua")
dofile(base .. "ClearedUI.lua")
hooks.start()
Core.installCleanButton(first)
local btn = first.bottomPanel.btn
btn.mouseOver = true
btn:prerender()
local inner = first.inner
assert(has(btn.tooltip, "Start") and has(btn.tooltip, "[,]"))
assert(Core.poiIconAt(inner), "visible POI before shortcut")
hooks.press(51)
local mask = assert(Core.cleanMask(inner))
assert(mask.pins == 1 and mask.poi and mask.parking and mask.pumps)
assert(not mask.zombie and not mask.scan and not mask.sketch and not mask.markers and not mask.zones)
assert(not Core.poiIconAt(inner), "no stale POI on right-click before the next render")
assert(not Core.cleanMask(second.inner) and not Core.cleanMask({ playerNum = 0 }), "only this minimap")
local world = mini(0).inner
ISWorldMap_instance = world
world.isVisible = function(self) return self.visible end
assert(not Core.cleanMask(world) and Core.poiIconAt(world), "world is unaffected")
btn:prerender()
assert(has(btn.tooltip, "Stop") and has(btn.image, "_on.png"))
values.PoiIcons, values.CleanPins, values.CleanPumps = true, 2, false
Core.cleanApply()
assert(Core.cleanMask(inner).pins == 2 and not Core.cleanMask(inner).pumps)
assert(Core.toggleClean(1) and Core.cleanMask(second.inner).pins == 2, "shared preferences")
btn.onclick(btn.target)
assert(values.PoiIcons and inner._minidoracatFreelook and not Core.cleanOn(0) and Core.cleanOn(1))

-- 不可用的輸入時機、未對應的鍵和修飾鍵都不應切換。
local function blocked(key, why)
    local before = Core.cleanOn(0)
    hooks.press(key)
    assert(Core.cleanOn(0) == before, why)
end
world.visible = true; blocked(51, "world open"); world.visible = false
first.visible = false; blocked(51, "closed"); first.visible = true
JoypadState = { players = { true } }
first.hideInventoryX = 0
blocked(51, "controller inventory covers map")
JoypadState.players[1] = nil
hooks.press(51); assert(Core.cleanOn(0), "stale inventory offset after disconnect does not disable the key")
hooks.press(51); first.hideInventoryX = nil
player.dead = true; blocked(51, "dead"); player.dead = false
game.typing = true; blocked(51, "chat or rename"); game.typing = false
Core.searchOpen = function() return true end; blocked(51, "search"); Core.searchOpen = nil
Core.featureAllowed = function() return false end; blocked(51, "no signal"); Core.featureAllowed = nil
MainOptions.instance = first; blocked(51, "options"); MainOptions.instance = nil
for _, mod in ipairs({ "shift", "ctrl", "alt" }) do
    game[mod] = true
    hooks.press(51)
    assert(Core.cleanOn(0), "can press comma while holding " .. mod)
    hooks.press(51)
    game[mod] = false
end
game.shift, other.shift, other.altCode = true, true, 51
blocked(51, "another action owns Shift + comma as its alternate")
assert(Core.cleanKeyText() == ",", "the unmodified binding is still free")
game.shift, other.shift = false, false
other.altCode = 51
blocked(51, "alternative binding collision")
assert(has(Core.cleanKeyText(), "Taken,"))
other.altCode, other.keyCode = 0, 51
blocked(51, "primary binding collision")
btn.onclick(btn.target)
assert(Core.cleanOn(0), "eye still works when taken")
other.shift = true
hooks.press(51)
assert(not Core.cleanOn(0), "another modifier does not conflict")

own.keyCode, own.ctrl, own.shift, own.alt = 37, true, true, true
Core.cleanApply(); btn:prerender()
assert(has(btn.tooltip, "Ctrl+Shift+Alt+K"), "updated tooltip includes all modifiers")
blocked(51, "old binding"); blocked(37, "missing modifiers")
game.ctrl, game.shift = true, true
blocked(37, "missing alt")
game.alt = true
hooks.press(37)
assert(Core.cleanOn(0))
own.keyCode, own.altCode, own.shift, own.ctrl, own.alt = 0, 0, false, false, false
game.ctrl, game.shift, game.alt = false, false, false
blocked(0, "unbound"); blocked(51, "no comma fallback")
assert(Core.cleanKeyText() == "Unbound")
own.altCode = 30
assert(Core.cleanKeyText() == "A")
hooks.press(30); assert(not Core.cleanOn(0), "own alternate key")
own.keyCode, own.altCode, other.shift = 51, 30, false
blocked(51, "only a conflicting combo is suspended")
assert(Core.cleanKeyText() == "Taken, / A")
values.GhostMode = true
hooks.press(30); assert(Core.cleanOn(0), "alternate still works through ghost mode")
first = mini(0)
assert(Core.cleanMask(first.inner), "same character keeps the mode across UI rebuilds")
hooks.spawn(0)
assert(not Core.cleanOn(0) and Core.cleanOn(1), "respawn resets only that seat")
hooks.start()
assert(not Core.cleanOn(1) and not Core.cleanOn(0) and values.CleanPins == 2, "re-enter resets switches only")

-- 空清單不假裝已啟用，也不在選回第一項時自己開啟。
Core.toggleClean(0); Core.toggleClean(1)
values.CleanPins, values.CleanPoi, values.CleanTint, values.CleanParking = 3, false, false, false
Core.cleanApply()
assert(not Core.cleanOn(0) and not Core.cleanOn(1) and not Core.cleanHasItems())
assert(not Core.toggleClean(0) and messages[0] == "Empty")
values.CleanSketch = true
Core.cleanApply()
assert(Core.cleanHasItems() and not Core.cleanOn(0))
assert(Core.toggleClean(0) and Core.cleanMask(first.inner).sketch)

-- 短暫動作與常駐標示共用一個位置；極窄時只畫眼睛、導航優先。
UIFont = { Small = 1 }
function getTextManager()
    return { MeasureStringX = function(_, _, text) return #text * 7 end, getFontHeight = function() return 14 end }
end
Core.mapTextZoom = function() return 1 end
local drawn
function Core.drawMapText(_, text) drawn = text end
function first.inner:drawRect(x, y, w, h) assert(x >= 0 and x + w <= self.width and y + h <= self.height) end
function first.inner:drawTextureScaled(tex) drawn = tex end
local function hint()
    drawn = nil
    Core.drawCleanHint(first.inner, 0)
    return drawn
end
assert(hint() == "On")
time = 1501
assert(hint() == "Badge")
first.inner.width = 98
assert(has(hint(), "_on.png"))
first.inner._minidoracatCleanRight = 45
assert(hint() == nil, "no room next to navigation arrow")
first.inner.width, first.inner._minidoracatCleanRight = 320, nil
Core.toggleClean(0)
assert(hint() == "Off")
time = 3002
assert(hint() == nil)
print("test_clean: PASS (keyboard, collision, tooltip, mask, stale hit, seats, hints)")
