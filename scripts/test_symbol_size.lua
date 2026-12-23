-- 新標記大小（_SymbolSize.lua）離線測試：跑真的原版地圖工具、備註視窗大小滑桿，只替換引擎與畫面。
-- 可覆寫：PZ_LUA=<ProjectZomboid media/lua>；沒有原版檔就 SKIP。
local PZ_LUA = os.getenv("PZ_LUA") or "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua"
local ROOT = "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/"
local DIALOG = PZ_LUA .. "/client/ISUI/Maps/ISTextBoxMap.lua"
local dialogFile = io.open(DIALOG, "rb")
if not dialogFile then
    print("SKIP test_symbol_size: not found " .. DIALOG)
    os.exit(0)
end
local dialogSource = dialogFile:read("*a")
dialogFile:close()

local assertions, failures = 0, 0
local function check(value, label)
    assertions = assertions + 1
    if not value then failures = failures + 1; print("FAIL " .. label) end
end
local function near(a, b) return type(a) == "number" and math.abs(a - b) < 1e-9 end

-- 環境 ---------------------------------------------------------------------
local VANILLA, WORLD = 0.666, 2
local function noop() end
require = noop
UIFont = {}
function getText(key) return key end
function getTextManager() return { getFontHeight = function() return 20 end } end
function string.trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
JoypadState = { players = {} }
OnScreenKeyboard = { IsVisible = function() return false end }
MapSymbolDefinitions = { getInstance = function()
    return { getSymbolById = function() return { getHeight = function() return 20 end } end }
end }
dofile(PZ_LUA .. "/shared/ISBaseObject.lua")
for _, name in ipairs({ "ISPanel", "ISPanelJoypad", "ISCollapsableWindowJoypad", "ISTabPanel" }) do
    _G[name] = ISBaseObject:derive(name)
end
dofile(PZ_LUA .. "/client/RadioCom/ISUIRadio/ISSliderPanel.lua")
dofile(DIALOG)
dofile(PZ_LUA .. "/client/ISUI/Maps/ISWorldMapSymbols.lua")

-- 對 ISMap.SCALE 的每次寫入都記數，才驗得到「100% 時完全不碰」
local real, writes = { SCALE = VANILLA }, 0
ISMap = setmetatable({}, { __index = real, __newindex = function(_, k, v) writes = writes + 1; real[k] = v end })

-- 備註／編輯視窗：版面不建，大小滑桿與 showScaleSlider 用原版的，上下限從原版檔讀
local low, high, step = dialogSource:match("sliderScale:setValues%(([%d.]+), ([%d.]+), ([%d.]+)")
assert(low, "vanilla scale slider range not found")
local pen = { getR = function() return 1 end, getG = function() return 0 end, getB = function() return 0 end }
local Dialog = setmetatable({}, { __index = ISTextBoxMap })
Dialog.__index = Dialog
for _, name in ipairs({ "initialise", "addToUIManager", "setAlwaysOnTop", "layoutWidgets",
    "showMatchPerspectiveTickBox", "showRotationSlider", "isTranslation", "isMatchPerspective" }) do Dialog[name] = noop end
function Dialog:selectColor() self.currentColor = pen end
function Dialog:isReallyVisible() return true end
local function newDialog()
    local slider = setmetatable({ setVisible = noop }, { __index = ISSliderPanel })
    slider:setValues(tonumber(low), tonumber(high), tonumber(step), 10, true)
    return setmetatable({ x = 0, y = 0, sliderScale = slider,
        entry = { focus = noop, getText = function() return "memo" end } }, Dialog)
end
ISTextBoxMap.new = newDialog
ISMapSymbolDialog = { new = newDialog }

local drawn, placed, whileAdding
local mark = setmetatable({ setScale = function(_, v) placed = v end, getScale = function() return 0.9 end,
    getUntranslatedText = noop }, { __index = function(_, k)
    return function() return k:find("^get") and 1 or nil end
end })
local function add() if whileAdding then whileAdding() end; return mark end
local api = { addTexture = add, addTranslatedText = add, getSymbolByIndex = function() return mark end,
    getDefaultTextLayerID = function() return "text-note" end, getDefaultLayerID = function() return "text-note" end,
    getTextLayoutHeight = function() return 20 end,
    getDisplayScale = function(_, _, scale) return scale * WORLD end } -- WorldMapSymbolsV2.java:101-116
local map = { getWorldScale = function() return WORLD end }
for _, name in ipairs({ "uiToWorldX", "uiToWorldY", "worldToUIX", "worldToUIY" }) do map[name] = function() return 5 end end
local ui = { getMouseX = function() return 1 end, getMouseY = function() return 1 end,
    getAbsoluteX = function() return 0 end, getAbsoluteY = function() return 0 end,
    javaObject = { isMapEditor = function() return false end,
        DrawSymbol = function(_, _, _, _, _, _, _, scale) drawn = scale end,
        DrawTextSdfRotated = function(_, _, _, _, _, _, _, _, scale) drawn = scale end } }
local symbols = setmetatable({ mapUI = ui, mapAPI = map, symbolsAPI = api, playerNum = 0, currentColor = pen,
    styleAPI = { getLayerByName = function() return { getFont = noop } end },
    selectedSymbol = { tex = "Circle", textureColor = {} }, mouseOverNote = 0, mouseOverSymbol = 0 }, { __index = ISWorldMapSymbols })
-- 工具在進遊戲前就建好：包的是類別，既有實例也要生效
local icon, note = ISWorldMapSymbolTool_AddSymbol:new(symbols), ISWorldMapSymbolTool_AddNote:new(symbols)
local edit = ISWorldMapSymbolTool_EditAnnotation:new(symbols)

local options, start = {}, {}
local event = { Add = noop }
Events = { OnGameStart = { Add = function(f) start[#start + 1] = f end }, OnDisconnect = event, OnMainMenuEnter = event }
MinidoracatMiniMapCore = { ready = true, getSliderValue = function(id, default, min, max)
    return math.max(min, math.min(max, options[id] or default))
end }
local Core = MinidoracatMiniMapCore
local vanillaAdd = ISWorldMapSymbolTool_AddSymbol.addSymbol
dofile(ROOT .. "MinidoracatMiniMap_SymbolSize.lua")
check(ISWorldMapSymbolTool_AddSymbol.addSymbol == vanillaAdd, "nothing wrapped before OnGameStart")
-- 比我們早包的 MOD 照樣要跑到
local otherMod = 0
ISWorldMapSymbolTool_AddSymbol.addSymbol = function(...) otherMod = otherMod + 1; return vanillaAdd(...) end

local function startGame() for _, f in ipairs(start) do f() end end
startGame()
local wrapped = {}
local function eachWrapped(fn)
    for class, methods in pairs({ [ISWorldMapSymbolTool_AddSymbol] = { "addSymbol", "render" },
        [ISWorldMapSymbolTool_AddNote] = { "addNote", "render", "onNoteAdded" } }) do
        for _, method in ipairs(methods) do fn(class, method) end
    end
end
eachWrapped(function(class, method) wrapped[class[method]] = true end)
startGame()
eachWrapped(function(class, method) check(wrapped[class[method]], "second OnGameStart does not wrap again: " .. method) end)

local function set(symbol, text) options.NewSymbolScale, options.NewNoteScale = symbol, text end
local function confirm(modal) note:onNoteAdded({ internal = "OK", parent = modal }) end
-- 走一遍新增圖示與備註，回傳每一步實際用到的大小
local function run()
    local r = {}
    icon:render(); r.iconPreview = drawn
    icon:addSymbol(1, 1); r.icon = placed
    note:render(); r.notePreview = drawn
    note:addNote(1, 1)
    local modal = note.modal
    r.dialog, r.slider = modal.scale, modal.sliderScale:getCurrentValue()
    note:render(); r.typing = drawn
    confirm(modal); r.note = placed
    check(real.SCALE == VANILLA, "ISMap.SCALE restored")
    return r
end

-- 1. 100%：與原版完全相同，而且沒寫過 ISMap.SCALE -------------------------------
set(nil, nil)
check(Core.newMarkScale("symbol") == VANILLA and Core.newMarkScale("note") == VANILLA, "defaults equal vanilla exactly")
local r = run()
check(r.icon == VANILLA and r.note == VANILLA and r.dialog == VANILLA, "100% places vanilla size")
check(writes == 0, "100% never writes ISMap.SCALE")
check(otherMod == 1, "earlier third-party wrapper still runs")

-- 2. 兩種大小各自生效；預覽、視窗初值、放下去一致 -----------------------------------
set(60, 40)
check(near(Core.newMarkScale("symbol"), 0.666 * 0.6) and near(Core.newMarkScale("note"), 0.666 * 0.4), "each kind reads its own option")
r = run()
check(near(r.icon, 0.666 * 0.6), "new symbol size")
check(near(r.note, 0.666 * 0.4) and r.dialog == r.note, "new note size")
check(r.iconPreview == r.icon * WORLD, "symbol preview matches placed size")
check(r.notePreview == r.note * WORLD and r.typing == r.notePreview, "note preview matches placed size")

-- 3. 玩家在視窗裡改的大小照用；視窗沒給大小時退回設定值 -----------------------------
note:addNote(1, 1)
local modal = note.modal
modal:onScaleChange(150)
confirm(modal)
check(placed == 1.5, "size changed in the dialog wins")
modal.scale = nil
confirm(modal)
check(near(placed, 0.666 * 0.4), "note without a dialog size falls back to the option")

-- 4. 兩端都在原版滑桿範圍內：滑桿位置就是實際大小（差距只有滑桿本身的整數步進） -------
for _, pct in ipairs({ 30, 200 }) do
    set(pct, pct)
    r = run()
    check(near(r.note, 0.666 * pct / 100), pct .. "% note size is not clamped")
    check(math.abs(r.slider - r.note * 100) <= 0.5, pct .. "% slider shows the real size")
end

-- 5. 編輯既有標記：用它自己的大小 ------------------------------------------------
set(60, 40)
writes = 0
edit:editNote(1, 1)
check(edit.modal.scale == 0.9, "editing a note keeps its size")
edit:editSymbol(1, 1)
check(edit.modal.scale == 0.9 and writes == 0, "editing a symbol keeps its size, ISMap.SCALE untouched")

-- 6. 巢狀：內層用自己的大小、不會乘兩次，回到外層仍是外層的值 -------------------------
for _, pct in ipairs({ 60, 100 }) do
    set(pct, 40)
    whileAdding = function() icon:render() end
    confirm(modal) -- modal.scale 是 nil，放下時讀的是內層還原後的 ISMap.SCALE
    whileAdding = nil
    check(near(drawn, 0.666 * pct / 100 * WORLD), pct .. "% nested symbol preview")
    check(near(placed, 0.666 * 0.4) and real.SCALE == VANILLA, pct .. "% nested call restores the outer size")
end

-- 7. 原版丟錯：還原後丟出同一個錯誤，之後照常 --------------------------------------
set(60, 40)
local boom = {}
whileAdding = function() error(boom) end
local ok, err = pcall(icon.addSymbol, icon, 1, 1)
check(not ok and err == boom and real.SCALE == VANILLA, "error passes through, ISMap.SCALE restored")
whileAdding = function() whileAdding = function() error(boom) end; icon:addSymbol(1, 1) end
ok, err = pcall(confirm, modal)
check(not ok and err == boom and real.SCALE == VANILLA, "nested error passes through, ISMap.SCALE restored")
whileAdding = nil
check(near(run().icon, 0.666 * 0.6), "works again after an error")

-- 8. 本 MOD 小地圖編輯器的圖示預覽 ------------------------------------------------
ISMiniMap = {}
dofile(ROOT .. "MinidoracatMiniMap_SymbolEditor.lua")
local Editor
for i = 1, 60 do
    local name, value = debug.getupvalue(Core.toggleSymbolEditor, i)
    if name == "Editor" then Editor = value end
end
ui.width, ui.height, ui.setStencilRect, ui.clearStencilRect = 100, 100, noop, noop
ui.drawRect, ui.drawRectBorder, ui.isMouseOver = noop, noop, function() return true end
drawn = nil
Editor.render({ tool = "icon", preview = {}, ink = pen, inner = ui, mapAPI = map })
check(near(drawn, 0.666 * 0.6 * WORLD), "minimap editor preview uses the option")

print(string.format("test_symbol_size: %d assertions, %d failures", assertions, failures))
if failures > 0 then os.exit(1) end
