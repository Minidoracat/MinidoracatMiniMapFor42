-- 測實例路由；標記內容與對話框另見 test_symbol_actions.lua。
local C = { ready = true }
MinidoracatMiniMapCore = C
local function event()
    local t = {}
    function t.Add(f) assert(not t.fire); t.fire = f end
    function t.Remove(f) assert(t.fire == f); t.fire = nil end
    return t
end
Events = { OnTickEvenPaused = event(), OnMainMenuEnter = event(), OnDisconnect = event() }
Keyboard = { KEY_ESCAPE = 1, KEY_Z = 44 }
JoypadState = { players = {} }
Joypad = { AButton = 1, BButton = 2, XButton = 3 }
local focus, dark, busy, dead, ghost, blocked, vehicle, lost, captured, tick, message
function setJoypadFocus(_, p) focus = p end
function getJoypadFocus() return focus end
function isJoypadFocusOnElementOrDescendant(_, elem) return focus == elem or focus.parent == elem end
function getTimestampMs() return tick or 100 end
function getText(key) return key end
function isAdmin() return false end
function getCore() return { getDebug = function() return false end } end
function isMouseButtonDown() return false end
HaloTextHelper = { addBadText = function(_, text) message = text end }
local player = { isDead = function() return dead end, tooDarkToRead = function() return dark end,
    getVehicle = function() return vehicle end }
function getSpecificPlayer() return player end
function C.isGhost() return ghost end
function C.featureAllowed() return not blocked end
ISWorldMap = { IsAllowed = function() return true end, NeedsLight = function() return true end }
local map = { x = 130, y = 210, zoom = 19, Symbols = false, MiniMapSymbols = true, RemoteSymbols = false }
function map:getCenterWorldX() return self.x end
function map:getCenterWorldY() return self.y end
function map:getZoomF() return self.zoom end
function map:setZoom(z) self.zoom = z end
function map:getBoolean(k) return self[k] end
function map:setBoolean(k, v) self[k] = v end
function map:centerOn(x, y) self.x, self.y = x, y end
function map:uiToWorldX(x, y, _, cx) return x + (cx or self.x) end
function map:uiToWorldY(x, y, _, cx, cy) return y + (cy or self.y) end
function map:getSymbolsAPIv2() return self end
function map:getStyleAPI() return self end
function map:indexOfLayer() return 0 end
function map:isUserEditing() return busy end
function map:hitTest(x) return x == 12 and 0 or -1 end
local function capture(_, v) captured = v end
local calls, oldCalls, gone, saved, rebuilt = {}, 0
local function old() oldCalls = oldCalls + 1 end
local ui = { width = 110, height = 80, mapAPI = map, setCapture = capture, onMouseUp = old,
    onRightMouseUp = old, onMouseWheel = function() map.zoom = map.zoom + 1 end }
local mm = { playerNum = 0, inner = ui, titleBar = { setCapture = capture }, bottomPanel = {},
    isReallyVisible = function() return true end, removeFromUIManager = function() gone = true end,
    saveSettings = function() saved = map.Symbols end }
function getPlayerMiniMap() return mm end
ISMiniMap = { Recreate = function() rebuilt = map.Symbols end }
local function noop() end
function C.newSymbolPanel(e)
    e.color = "blue"
    return { setWantKeyEvents = noop, setVisible = noop, addToUIManager = noop, removeFromUIManager = noop,
        notice = function(_, text) message = text end, refresh = noop,
        canUse = function(_, tool, color) return not lost and color == "blue", "ink" end,
        focus = function(self) focus = self end }
end
local exists = true
function C.symbolTarget(_, i) return i == 0 and "source" or nil end
function C.resolveSymbol(e, preview) return exists and e.target, 0 end
function C.symbolAction(e, i, x, y)
    calls[#calls + 1] = { i = i, x = x, y = y }
    e:saved(true)
end
function C.cancelSymbolModal(e, force)
    if not force and e.modal.dirty then return false end
    e.modal = nil
    return true
end
local root = "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/"
dofile(root .. "MinidoracatMiniMap_SymbolEditor.lua")
local function open()
    C.toggleSymbolEditor(mm)
    local e = assert(C.symbolEditor)
    assert(map.Symbols and not map.MiniMapSymbols and not map.RemoteSymbols and mm._minidoracatEditing)
    ui:render()
    return e
end
local function closed()
    assert(not C.symbolEditor and not mm._minidoracatEditing and not captured and not Events.OnTickEvenPaused.fire)
    assert(not map.Symbols and map.MiniMapSymbols and not map.RemoteSymbols)
    assert(ui.onMouseUp == old and ui.onRightMouseUp == old and ui.onMouseDown == nil)
    assert(map.x == 130 and map.y == 210 and map.zoom == 19)
end
local e = open()
e:saved(false)
assert(message == "UI_MinidoracatMiniMap_SymbolIconHidden")
e:select("note")
local angle, pen = nil, {getR = function() return 1 end, getG = function() return 0 end, getB = function() return 0 end}
ui.drawRect, ui.drawRectBorder = noop, noop
local clipped = false
function ui:setStencilRect(x,y,w,h) clipped = x==0 and y==0 and w==self.width and h==self.height end
function ui:clearStencilRect() clipped = false end
ui.javaObject = { DrawTextSdfRotated = function(_, layer, label, x, y, ax, ay, rot) assert(clipped); angle = rot end }
function map:worldToUIX(x) return x-self.x end
function map:worldToUIY(y) return y-self.y end
function map:getDefaultLayerID() return "text-note" end
function map:getDisplayScale(_, scale) return scale end
e.modal = {wx=140,wy=220,rotation=90,currentColor=pen,scale=1,entry={getText=function() return "note" end}}
ui:render()
assert(angle == 90 and not clipped)
e:cancel()
local function click(dx, dy)
    ui:onMouseDown(12, 12); assert(captured)
    ui:onMouseUp(12 + dx, 12 + dy); assert(not captured)
end
for _, d in ipairs({ {4,0}, {0,4}, {-4,-4} }) do
    assert(e:select("note"))
    local n = #calls
    click(d[1],d[2]); click(0,0)
    assert(#calls == n + 1 and not e.tool and C.symbolEditor == e)
    assert(calls[n+1].x == 142+d[1] and calls[n+1].y == 222+d[2])
end
assert(e:select("note"))
click(5,0); assert(map.x == 125 and map.y == 210)
click(0,-5); assert(map.x == 125 and map.y == 215)
ui:onMouseDown(12,12); e:move(12,20); ui:onMouseUp(12,12)
ui:onMouseDown(0,0); ui:onMouseUp(-1,0)
ui:onMouseDown(2,2); ui:onMouseUpOutside(2,2)
assert(not captured and #calls == 3 and oldCalls == 0)
ui:onMouseWheel(-1); assert(map.zoom == 20)
ui:onRightMouseDown(); ui:onRightMouseUp()
assert(not e.tool and C.symbolEditor == e and oldCalls == 0)
assert(e:select("move")); click(0,0); assert(e.target == "source" and #calls == 3)
exists = false; click(1,1); assert(#calls == 3 and not e.tool)
exists = true; e:select("move"); click(0,0); click(1,1); assert(#calls == 4 and calls[4].i == 0)
e:select("note"); lost = true; click(0,0); assert(#calls == 4 and not e.tool and message == "ink")
lost = false; e:select("note"); e.modal = { dirty = true }; e:close(); assert(C.symbolEditor and e.closing)
e.modal.dirty = nil; e:cancel(); assert(not e.tool and not e.modal)
e:select("rotate"); e.modal = { kind = "rotate", angle = 7, zero = function(m) m.angle = 0 end }
e.panel:onKeyRelease(Keyboard.KEY_Z); assert(e.modal.angle == 0)
e.panel:onKeyRelease(Keyboard.KEY_ESCAPE); assert(not e.tool and not e.modal)
e.panel:onKeyRelease(Keyboard.KEY_ESCAPE); closed()
ui:onMouseUp(); ui:onRightMouseUp(); assert(oldCalls == 2)
for _, cause in ipairs({"busy", "dark", "ghost", "gate", "dead"}) do
    busy, dark, ghost, blocked, dead = cause == "busy", cause == "dark", cause == "ghost", cause == "gate", cause == "dead"
    C.toggleSymbolEditor(mm); closed()
end
dead, dark = false, true
vehicle = { hasLiveBattery = function() return true end }
e = open(); vehicle = nil; Events.OnTickEvenPaused.fire(); closed()
dark = false
e = open(); ui:onMouseDown(1,1); mm:saveSettings(); assert(saved == false); closed()
e = open(); ISMiniMap.Recreate(0); assert(rebuilt == false); closed()
e = open(); mm:removeFromUIManager(); assert(gone); closed()
e = open(); ghost = true; Events.OnTickEvenPaused.fire(); closed(); ghost = false
e = open(); blocked = true; Events.OnTickEvenPaused.fire(); closed(); blocked = false
e = open(); ISWorldMap_instance = { isVisible = function() return true end }; Events.OnTickEvenPaused.fire(); closed()
ISWorldMap_instance = nil
e = open(); e:select("note"); e.modal = { dirty = true }; Events.OnDisconnect.fire(); closed()
JoypadState.players[1] = { id = 0 }
e = open(); assert(focus == e.panel); e:select("note"); assert(focus == ui)
ui:onJoypadDown(Joypad.AButton); assert(#calls == 5 and calls[5].x == 185 and calls[5].y == 250 and focus == e.panel)
e:select("note"); ui:onJoypadDown(Joypad.BButton); assert(focus == e.panel and #calls == 5)
e:close(); assert(focus == mm); closed()
e = open()
e.modal = {kind="share"}
focus = {parent=e.modal}
Events.OnDisconnect.fire()
closed()
assert(not focus)
e = open()
e.modal = {kind="rotate"}
local another = {}
focus = another
Events.OnDisconnect.fire()
closed()
assert(focus == another)
e = open(); JoypadState.players[1] = nil; Events.OnTickEvenPaused.fire(); closed()
print("test_symbol_editor: OK")
