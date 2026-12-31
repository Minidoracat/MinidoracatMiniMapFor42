-- 地圖顯示設定視窗（_Settings.lua）離線回歸：真的 UI 框架 rev 17 元件＋真的 _Settings／_Markers，
-- 地圖畫法 helper 從各模組原始碼抽出（見 scripts/settings_harness.lua）。缺同層框架 repo＝FAIL（不是 SKIP）。
-- 範圍：框架缺席／過舊只提示不開窗；四組側欄與群組內順序；自訂區域／MOD 地圖有條件出現；管理員組；
-- 沙盒閘停用開關＋提示；顯示距離上限；搜尋布林與跳轉；被世界地圖蓋住置頂；分割畫面換擁有者；
-- 開窗重讀現值；重設；字型模式（大畫面 Medium）與版面放大；小地圖上半往下開、避開快捷列；效果預覽用地圖畫法畫得出來；手把接手與 B 回小地圖；版面在 viewport 內。
local H = dofile("scripts/settings_harness.lua")
local assertions, failures = 0, 0
local function check(value, label)
    assertions = assertions + 1
    if not value then failures = failures + 1; io.write("FAIL " .. label .. "\n") end
end
local function checkEq(actual, expected, label)
    check(actual == expected, label .. " (expected=" .. tostring(expected) .. ", actual=" .. tostring(actual) .. ")")
end
if not H.frameworkPresent() then
    io.write("FAIL test_settings_studio: UI framework not found (clone MinidoracatUIFor42 beside this repo or set MUI_LUA)\n")
    os.exit(1)
end
local T = function(key) return getText(key) end

local function navRows(nav)
    nav:prerender() -- 套用 refresh() 的重讀
    local rows = {}
    for _, row in ipairs(nav._rows) do rows[#rows + 1] = row end
    return rows
end
local function navRow(nav, id)
    for _, row in ipairs(navRows(nav)) do
        if row.id == id then return row end
    end
end
local function findControl(env, pred)
    local list = env.controls(pred)
    return list[1]
end
local function byLabel(env, label)
    return findControl(env, function(el) return el.label == label or el.title == label end)
end
local function typed(env, typeName)
    return env.controls(function(el) return env.type(el) == typeName end)
end
-- 說明段落會斷行：整段接起來、去掉空白再比（中日韓斷行不吃空白，拉丁文字斷行吃掉一個空白）
local function textShown(env, text)
    local want = text:gsub("%s", "")
    return findControl(env, function(el)
        if not el._lines then return false end
        return table.concat(el._lines):gsub("%s", ""):find(want, 1, true) ~= nil
    end) ~= nil
end
-- 框架勾選只有 _enabled 欄位，其他控制項有 isEnabled()
local function enabledOf(el)
    if el.isEnabled then return el:isEnabled() end
    return el._enabled
end
local SETTINGS_TEXT = "MinidoracatMiniMapSettingsText"

-- ── A 框架缺席／過舊：每按一次提示一次、不開任何視窗 ────────────────────────────
do
    local env = H.load{ framework = false }
    env.boot()
    env.Core.toggleSettingsWindow(env.minimap(0))
    env.Core.toggleSettingsWindow(env.minimap(0))
    checkEq(#env.halo, 2, "A1 missing framework: one halo notice per click")
    checkEq(env.halo[1], T("UI_MinidoracatMiniMap_NeedFramework"), "A1 notice text is the NeedFramework key")
    check(env.Core.settingsWindow() == nil, "A2 missing framework opens nothing")
    check(env.halo[1]:find("ESC", 1, true) ~= nil, "A2 notice points players to ESC options")

    local old = H.load{ framework = "old" }
    old.boot()
    old.Core.toggleSettingsWindow(old.minimap(0))
    checkEq(#old.toasts, 1, "A3 rev 16 framework: notice goes through UI.Toast")
    checkEq(old.toasts[1] and old.toasts[1].message, T("UI_MinidoracatMiniMap_NeedFramework"), "A3 toast message")
    checkEq(#old.halo, 0, "A3 toast path does not also add a halo note")
    check(old.Core.settingsWindow() == nil, "A4 rev 16 framework opens nothing")
    -- 地圖本身 fail-soft：載入不拋錯、公開 API 仍在
    checkEq(old.API.settingsApiVersion, 6, "A5 registry still loads without the new window")
    -- 真的框架 Toast（rev 17 框架只是少了某個旗標）：整句都要看得到，含最後的「ESC ￫ 選項 ￫ MOD」，
    -- 不能被單行截掉（Toast 預設 maxLines 1）
    local real = H.load{}
    real.boot()
    real.UI.CAPABILITIES.navList = false
    real.Core.toggleSettingsWindow(real.minimap(0))
    local toast = real.UI.Toast.active[#real.UI.Toast.active]
    local shown = toast and table.concat(toast.lines, "") or ""
    checkEq(shown:gsub("%s", ""), T("UI_MinidoracatMiniMap_NeedFramework"):gsub("%s", ""),
        "A6 real Toast shows the whole NeedFramework text over several lines")
    check(toast and toast.holdMs >= 6000, "A6 long notice stays long enough to read")
    check(real.Core.settingsWindow() == nil, "A6 missing capability opens nothing")
end

-- ── B 視窗外框、四組側欄、群組內順序 ───────────────────────────────────────────
local env = H.load{}
env.boot()
local s = env.open(0)
local win = s.win
check(win:isVisible(), "B1 gear opens the window")
checkEq(win.title, T("UI_MinidoracatMiniMap_StudioTitle"), "B1 window title")
check(win.closable == true and win.pinButton == nil and win.collapseButton == nil,
    "B2 close button only (no pin/collapse)")
checkEq(env.type(win), "MinidoracatUIWindow", "B2 window is UI.Window")
-- 本體不透明（框架 rev 18 opts.opaque）：預設 DARK surface 是 0.8 的黑，後面的角色與視窗的字會透出來
local function bodyAlpha(w)
    w.draws = {}
    w._UI.Window.prerender(w)
    for _, d in ipairs(w.draws) do
        if d.kind == "rect" and d[1] == 0 and d[2] == 0 and d[3] == w.width and d[4] == w.height then return d[5] end
    end
end
check(win.opaque == true, "B2b window asks the framework for an opaque body (opts.opaque)")
checkEq(bodyAlpha(win), 1, "B2b window body is drawn at alpha 1")
checkEq(table.concat(s.sections, ","), "base,places,roads,sketch,poicat,tint,parking,pumps,zombie,animals,vehicles,safehouse,window,clean,perf",
    "B3 built-in categories in fixed order without addons")
do
    local headers, items = {}, {}
    for _, row in ipairs(navRows(s.nav)) do
        if row.header then headers[#headers + 1] = row.title else items[#items + 1] = row end
    end
    checkEq(table.concat(headers, "|"), T("UI_MinidoracatMiniMap_GroupLayers") .. "|" .. T("UI_MinidoracatMiniMap_GroupWindow"),
        "B4 only non-empty group headers (layers, window)")
    local icons = {}
    -- 字串＝框架圖示鍵；Texture（自訂道路的本 MOD 貼圖）記它的路徑
    for _, row in ipairs(items) do
        icons[#icons + 1] = row.id .. "=" .. tostring(type(row.icon) == "table" and row.icon.path or row.icon)
    end
    checkEq(table.concat(icons, ","), "base=layers,places=markerFlag,roads=media/ui/minimap_road.png,sketch=Item_Pen,poicat=pin,"
        .. "tint=clipboardCheck,parking=carSedan,pumps=media/ui/poi_icons/color/poi_pump.png,zombie=skull,animals=pawprint,vehicles=steeringwheel,"
        .. "safehouse=house,window=sliders,clean=media/ui/minimap_clean.png,perf=chart",
        "B5 nav icons per category")
    local switches = {}
    for _, row in ipairs(items) do if row.switch then switches[#switches + 1] = row.id end end
    checkEq(table.concat(switches, ","), "roads,sketch,poicat,tint,parking,pumps,zombie,animals,vehicles,safehouse", "B6 master switches in nav")
end
s.selectSection("parking") -- 只有母開關＋判定說明的分類也要建得出來（不拋錯）
s.selectSection("pumps")
check(win.x >= 0 and win.y >= 0 and win.x + win.width <= 1920 and win.y + win.height <= 1080,
    "B7 window stays inside the owner's viewport")
checkEq(s.pane, "wide", "B7 wide viewport shows nav and inspector side by side")
check(s.navScroll.visible and s.inspector.visible and s.nav.parent == s.navScroll,
    "B8 nav sits inside a ScrollPanel next to the inspector")
-- 焦點順序：搜尋 → 導覽 → inspector 控制項（閱讀順序）→ 重設
do
    local targets = env.UI.Focus.collectTargets(win)
    local first = targets[1] and (targets[1].control or targets[1].controls and targets[1].controls[1])
    local second = targets[2] and (targets[2].control or targets[2].controls and targets[2].controls[1])
    local last = targets[#targets] and (targets[#targets].control or targets[#targets].controls[1])
    local firstFrame = targets[1] and (targets[1].frame or first)
    check(firstFrame == s.search and second == s.nav, "B9 focus order starts search -> nav")
    check(last and last._sec and last.title == T("UI_MinidoracatMiniMap_StudioResetCategory"),
        "B9 focus order ends on reset")
end

-- ── D 主開關、勾選、下拉、滑條（每種控制項各一）＋導覽同步 ─────────────────────────
s.selectSection("zombie")
do
    local header = env.controls(function(el) return el._sec and el._sec.id == "zombie" and env.type(el) == "MinidoracatUICheckbox" end)[1]
    check(header ~= nil and header.checked == false, "D1 zombie header switch mirrors ZombieDots (off)")
    local applies = env.applies
    header:forceClick()
    checkEq(env.values.ZombieDots, true, "D1 header switch writes ZombieDots")
    check(env.applies > applies, "D1 header switch applies options")
    check(navRow(s.nav, "zombie").on == true, "D2 nav switch follows the header (nav:refresh)")
    navRow(s.nav, "zombie").switch.set(false)
    env.frame()
    header = env.controls(function(el) return el._sec and el._sec.id == "zombie" and env.type(el) == "MinidoracatUICheckbox" end)[1]
    check(env.values.ZombieDots == false and header.checked == false, "D2 nav switch rebuilds the header")
    -- 「顯示在」兩顆 chip：世界地圖那格是獨立選項，標題列與導覽列的分類開關＝兩格合計
    local mini, wm = env.byKey("ZombieDots"), env.byKey("WMZombieDots")
    checkEq(env.type(wm), "MinidoracatUIButton", "D3 world-map cell is a chip on the Show on row")
    checkEq(wm.title, T("UI_MinidoracatMiniMap_MapWorld"), "D3 world-map chip text")
    checkEq(wm.tooltip, T("UI_MinidoracatMiniMap_WMZombieDots"), "D3 world-map chip names its map in the tooltip")
    checkEq(mini.title, T("UI_MinidoracatMiniMap_MapMini"), "D3 mini-map chip text")
    check(wm.x > mini.x and wm.y == mini.y, "D3 mini-map chip before world-map chip on one row")
    check(mini:isActive() == false and wm:isActive() == false, "D3 chips mirror both cells (off)")
    wm:forceClick()
    checkEq(env.values.WMZombieDots, true, "D3 world-map chip writes its option")
    check(wm:isActive() == true, "D3 world-map chip lights up")
    header = env.controls(function(el) return el._sec and el._sec.id == "zombie" and env.type(el) == "MinidoracatUICheckbox" end)[1]
    check(header.checked == true and navRow(s.nav, "zombie").on == true,
        "D3 one cell on = category switch on (header and nav)")
    -- 分類開關關＝兩張地圖都清（改前只清小地圖：世界地圖照畫殭屍點）
    header:forceClick()
    check(env.values.ZombieDots == false and env.values.WMZombieDots == false, "D3 switch off clears both maps")
    -- 分類開關開＝回到預設顯示的地圖（殭屍：只開小地圖）
    navRow(s.nav, "zombie").switch.set(true)
    check(env.values.ZombieDots == true and env.values.WMZombieDots == false,
        "D3 switch on restores the default maps (mini-map only)")
    env.values.ZombieDots, env.values.WMZombieDots = nil, nil
    env.frame()
    checkEq(env.byKey("ZombieIntensity").tooltip, T("UI_MinidoracatMiniMap_ZombieIntensity_tooltip"),
        "D4 checkbox tooltip = <label>_tooltip from ESC")
    local dd = env.byKey("ZombieDotColor")
    checkEq(env.type(dd), "MinidoracatUIDropdown", "D5 combos are UI.Dropdown")
    dd:setSelected(3)
    checkEq(env.values.ZombieDotColor, 3, "D5 dropdown writes combo index")
    local row = env.byKey("ZombieDotSize")
    checkEq(env.type(row), "MinidoracatUISliderRow", "D6 sliders are UI.SliderRow")
    local saves = env.saves
    env.mouseDown = true
    row:setValue(7)
    checkEq(env.values.ZombieDotSize, 7, "D6 slider writes the in-memory value while dragging")
    env.frame()
    checkEq(env.saves, saves, "D6 no file save while the mouse is held")
    env.mouseDown = false
    env.frame()
    checkEq(env.saves, saves + 1, "D6 one save after release")
    -- 控制項順序：標題 → 預覽 →「顯示在」→ 樣式 → 大小 → 距離 → 重設
    local order = {}
    for _, el in ipairs(env.studio().controls) do
        local t = env.type(el)
        if t == "MinidoracatUIPreview" then order[#order + 1] = "preview"
        elseif el._findKey == "WMZombieDots" then order[#order + 1] = "maps"
        elseif el._findKey == "ZombieIntensity" then order[#order + 1] = "tick"
        elseif el._findKey == "ZombieDotColor" then order[#order + 1] = "combo"
        elseif el._findKey == "ZombieDotSize" then order[#order + 1] = "size"
        elseif el._findKey == "ClientZombieDotDistance" then order[#order + 1] = "distance"
        elseif el._sec and t == "MinidoracatUIButton" then order[#order + 1] = "reset" end
    end
    checkEq(table.concat(order, ","), "preview,maps,tick,combo,size,distance,reset", "D7 inspector control order")
end

-- ── E 伺服器沙盒閘（設計稿 settings-locked）：整個分類被關＝導覽列尾鎖頭、標題鎖頭＋頁首鎖框、
-- 控制項全停用、不畫預覽、重設照常可按；只關單項＝只停用那一列並在列下寫原因 ─────────────
local navGroupsSeen
do
    local setGroups = s.nav.setGroups
    s.nav.setGroups = function(self, groups) navGroupsSeen = groups; return setGroups(self, groups) end
end
env.gates.AllowZombieDots = false
env.frame()
do
    local row = navRow(s.nav, "zombie")
    if env.UI.CAPABILITIES.navListLock then
        check(row.lock == true and row.switch == nil, "E1 gated nav row ends in a lock (navListLock)")
    else
        check(row.swEn == false, "E1 gated nav switch disabled (switch.enabled)")
    end
    local item
    for _, g in ipairs(navGroupsSeen or {}) do
        for _, it in ipairs(g.items) do if it.id == "zombie" then item = it end end
    end
    check(item and item.lock == true and item.switch and item.switch.enabled() == false,
        "E1 gated nav item: lock=true and switch.enabled()==false (older frameworks ignore lock)")
    local header = env.controls(function(el) return el._sec and el._sec.id == "zombie" and env.type(el) == "MinidoracatUICheckbox" end)[1]
    checkEq(header, nil, "E2 locked category has no header switch")
    local locks = env.controls(function(el) return el._icon == "lock" end)
    checkEq(#locks, 2, "E2 lock icon in the header and in the page-top box")
    check(locks[2] and locks[2]._frame ~= nil, "E2 page-top lock box is framed")
    check(textShown(env, T("UI_MinidoracatMiniMap_ServerDisabled")), "E3 lock box shows ServerDisabled")
    check(textShown(env, T("UI_MinidoracatMiniMap_StudioLockedKeep")), "E3 lock box says the settings are kept")
    checkEq(typed(env, "MinidoracatUIPreview")[1], nil, "E3 no preview while the category is locked")
    check(env.byKey("WMZombieDots"):isEnabled() == false and env.byKey("ZombieDots"):isEnabled() == false,
        "E4 gated Show on chips disabled")
    check(env.byKey("ZombieIntensity")._enabled ~= false,
        "E4 heat map has its own sandbox option: still usable when only the zombie-dot category is locked")
    local live = {}
    for _, el in ipairs(env.studio().controls) do
        if env.type(el) ~= SETTINGS_TEXT and el.setEnabled and enabledOf(el) and not el._sec then
            live[#live + 1] = tostring(el._findKey or env.type(el))
        end
    end
    checkEq(table.concat(live, ","), "ZombieIntensity", "E4 every other control on a locked page is disabled")
    local reset = env.controls(function(el) return el._sec and el.title == T("UI_MinidoracatMiniMap_StudioResetCategory") end)[1]
    check(reset and reset:isEnabled(), "E4 reset stays usable on a locked page")
    checkEq(env.lastGatePn, 0, "E5 gates read for the owning player slot")
end
env.gates.AllowZombieDots = nil
env.frame()
do
    local row = navRow(s.nav, "zombie")
    check(row.lock ~= true and row.swEn == true, "E5 nav lock clears when the server reopens the category")
end
-- E6 NPC 換色有自己的伺服器閘：關了只停用那一列，殭屍分類其他照常
env.gates.AllowNpcDotColor = false
s.selectSection("zombie")
check(env.byKey("NpcDotTint")._enabled == false and env.byKey("ZombieIntensity")._enabled == true,
    "E6 AllowNpcDotColor off disables only the NPC tick")
check(textShown(env, T("UI_MinidoracatMiniMap_ServerDisabled"))
    and typed(env, "MinidoracatUIPreview")[1] ~= nil
    and env.controls(function(el) return el._icon == "lock" end)[1] == nil,
    "E6 one gated row: reason under it, preview kept, no lock box")
env.gates.AllowNpcDotColor = nil
s.selectSection("zombie")
check(env.byKey("NpcDotTint")._enabled == true, "E6 NPC tick enabled again when the server allows it")
-- E7 沒有任何 NPC MOD 登記：說明行提示要相容包、沒有顏色列
check(textShown(env, T("UI_MinidoracatMiniMap_NpcTagsNone")), "E7 no registered NPC mod: the note asks for the compat pack")
check(findControl(env, function(el) return type(el._findKey) == "string" and el._findKey:find("^NpcDotColor_") end) == nil,
    "E7 no registered NPC mod: no NPC colour rows")

-- ── F 顯示距離：0＝不限、伺服器上限顯示且不寫回存值 ─────────────────────────────
env.values.ClientZombieDotDistance = 1500
env.dists.ZombieDotDistance = 300
s.rebuild()
do
    local row = env.byKey("ClientZombieDotDistance")
    row:prerender()
    checkEq(row._capNow, 300, "F1 distance slider capped by the server value")
    checkEq(row._slider.max, 300, "F1 capped slider maximum")
    checkEq(env.values.ClientZombieDotDistance, 1500, "F2 cap never rewrites the stored value")
    checkEq(row.tooltip, T("UI_MinidoracatMiniMap_DistNote"), "F3 distance slider explains value/server cap")
    env.values.ClientZombieDotDistance = 0
    s.rebuild()
    row = env.byKey("ClientZombieDotDistance")
    row:prerender()
    check(row._text and row._text:find(T("UI_MinidoracatMiniMap_DistUnlimited"), 1, true)
        and row._text:find("300", 1, true), "F4 0 reads as unlimited plus the cap (" .. tostring(row._text) .. ")")
    env.dists.ZombieDotDistance = nil
    row:prerender()
    checkEq(row._capNow, nil, "F5 cap function is polled live (removed cap)")
end

-- ── G 分類內容：世界地圖勾選搬進三類、ZombieIntensity 在殭屍、距離在各類、引擎勾選在底圖 ──
do
    local expect = {
        base = { "MapImagery", "RevealMap", "PlaceNames", "StreetNames", "TextAnnotations", "ChunkGrid", "ChunkGridLabels",
            "Isometric", "Symbols", "MapTextScale" },
        places = { "Players", "Places", "NavRoute", "KeepFinishedTrip", "GameContextMenu", "MarkerIconSize",
            "NewSymbolScale", "NewNoteScale" },
        tint = { "TintOnMini", "TintOnWorld", "TintClearedColor" },
        poicat = { "PoiBlocks", "PoiWholeBuilding", "PoiColorIcons", "Cat:military", "PoiIconSize", "PoiIconAlpha",
            "ClientPoiDisplayDistance" },
        zombie = { "ZombieDots", "WMZombieDots", "ZombieIntensity", "NpcDotTint", "ZombieDotColor", "ZombieDotMax",
            "ZombieDotSize", "ClientZombieDotDistance" },
        animals = { "AnimalWild", "AnimalLivestock", "WMAnimalWild", "WMAnimalLivestock", "AnimalSpeciesFilter:deer",
            "AnimalIconStyle", "AnimalIconSize", "AnimalNames", "AnimalNameDistance", "ClientAnimalIconDistance" },
        vehicles = { "WMVehicleDots", "VehicleCategoryFilter:heavy", "VehicleIconColor", "VehicleIconSize",
            "ClientVehicleIconDistance" },
        safehouse = { "Safehouses", "SafehouseIcons", "SafehouseNames", "SafehouseIconSize",
            "ClientSafehouseDisplayDistance", "ClientSafehouseNameDistance" },
        window = { "LockPosition", "FreeLook", "GhostMode", "FloatIcon", "MapSize", "AdornMode", "Opacity",
            "GhostAlpha", "ResetSize" },
    }
    for id, keys in pairs(expect) do
        s.selectSection(id)
        for _, key in ipairs(keys) do
            check(env.byKey(key) ~= nil, "G1 " .. id .. " shows " .. key)
        end
    end
    s.selectSection("base")
    check(env.byKey("RemotePlayers") == nil, "G2 RemotePlayers hidden in single player")
    s.selectSection("places")
    check(env.byKey("RemotePlayers") == nil and env.byKey("SharedTargets") == nil and env.byKey("FloorMarkStyle") == nil
        and env.byKey("FloorMarks") ~= nil and env.byKey("FloorMarks")._enabled == true,
        "G2 MP-only ticks and the floor style dropdown hidden in SP; the floor tick stays usable without a server")
    -- 引擎勾選直寫 mapAPI，重設不動
    s.selectSection("base")
    env.byKey("Isometric"):forceClick()
    checkEq(env.engine[0].Isometric, true, "G3 engine tick writes the owner's map API")
    env.values.MapImagery = false
    local reset = findControl(env, function(el) return el._sec and el.title == T("UI_MinidoracatMiniMap_StudioResetCategory") end)
    reset.onclick(reset.target, reset)
    checkEq(env.values.MapImagery, true, "G4 reset restores ModOptions defaults")
    checkEq(env.engine[0].Isometric, true, "G4 reset keeps engine options")
    -- 小地圖視窗：恢復預設尺寸清 CustomSize 並 apply
    s.selectSection("window")
    env.values.CustomSize = "500x400"
    local applies = env.applies
    local rs = env.byKey("ResetSize")
    checkEq(rs.title, T("UI_MinidoracatMiniMap_ResetSize"), "G5 window category has the reset-size button")
    checkEq(rs.tooltip, T("UI_MinidoracatMiniMap_ResetSize_tooltip"), "G5 reset-size tooltip")
    rs.onclick(rs.target, rs)
    check(env.values.CustomSize == "" and env.applies == applies + 1, "G5 reset size clears CustomSize and applies")
    -- PlaceNames 連動 Symbols：勾選後下一幀重建（引擎勾選重讀）
    s.selectSection("base")
    local before = env.byKey("Symbols")
    env.engine[0].Symbols = true
    env.byKey("PlaceNames"):forceClick()
    env.frame()
    check(env.byKey("Symbols") ~= before and env.byKey("Symbols").checked == true, "G6 PlaceNames rebuilds the engine ticks")
end

-- ── G7 顯示整張地圖（單人）：值走 Core.revealOn／revealSet（存檔），不寫 ModOptions；重設會關；多人不列 ──
do
    s.selectSection("base")
    local box = env.byKey("RevealMap")
    check(box and box.checked == false and box._enabled == true, "G7 reveal tick is listed in single player, off by default")
    check(box and box.y > env.byKey("MapImagery").y and box.y < env.byKey("PlaceNames").y, "G7 it sits right below image-based map")
    check(textShown(env, T("UI_MinidoracatMiniMap_RevealMap_note")), "G7 the note under it says what it does")
    local applies, saves = env.applies, env.saves
    box:forceClick()
    check(env.reveal == true and env.values.RevealMap == nil, "G7 tick writes the save, not ModOptions")
    check(env.applies == applies and env.saves == saves, "G7 nothing is applied or saved to ModOptions")
    s.rebuild()
    check(env.byKey("RevealMap").checked == true, "G7 tick reads the stored value back")
    local function reset()
        local btn = findControl(env, function(el) return el._sec and el.title == T("UI_MinidoracatMiniMap_StudioResetCategory") end)
        btn.onclick(btn.target, btn)
    end
    reset()
    checkEq(env.reveal, false, "G7 category reset turns it off")
    local sets = env.revealSets
    reset()
    checkEq(env.revealSets, sets, "G7 reset leaves an untouched save alone")
    -- 搜尋結果也讀寫同一個值
    env.reveal = true
    s.search._entry:setText(T("UI_MinidoracatMiniMap_RevealMap"))
    s.search:prerender()
    env.frame()
    local hit = findControl(env, function(el) return el._hit and el._hit.entry and el._hit.entry.id == "RevealMap" end)
    check(hit and hit.checked == true, "G7 search result mirrors the stored value")
    hit:forceClick()
    checkEq(env.reveal, false, "G7 search result writes the stored value")
    s.search._entry:setText("")
    s.search:prerender()
    env.frame()
end

-- ── H 篩選 chip：POI 類別、物種 CSV、全選／全不選 ───────────────────────────────
do
    s.selectSection("poicat")
    local chip = env.byKey("Cat:food")
    checkEq(chip.style, "chip", "H1 filters are chip buttons")
    check(chip:isActive() and chip.icon ~= nil, "H1 POI chip active with its category icon")
    chip.onclick(chip.target, chip)
    check(env.values.Cat_food == false and not chip:isActive(), "H2 POI chip writes Cat_ option")
    local none = byLabel(env, T("UI_MinidoracatMiniMap_SelectNone"))
    none.onclick(none.target, none)
    checkEq(env.values.Cat_military, false, "H3 select none clears every category")
    env.frame()
    check(not env.byKey("Cat:military"):isActive(), "H3 chips rebuilt after select none")
    s.selectSection("animals")
    local deer = env.byKey("AnimalSpeciesFilter:deer")
    deer.onclick(deer.target, deer)
    checkEq(env.values.AnimalSpeciesFilter, "deer", "H4 species chip writes the CSV filter")
    local all = byLabel(env, T("UI_MinidoracatMiniMap_SelectAll"))
    all.onclick(all.target, all)
    checkEq(env.values.AnimalSpeciesFilter, "-", "H4 select all writes the empty sentinel")
    s.selectSection("vehicles")
    check(byLabel(env, T("UI_MinidoracatMiniMap_SelectNone")) ~= nil, "H5 vehicle categories also get select all/none")
    -- chip 小圖染色與地圖同一套：POI 單色＝類別色、彩色＝原色；物種符號風格＝野生物種用野生色、其餘用牲畜色；物品風格＝原色
    local cats = MinidoracatMiniMapPOICategories.CATEGORIES
    s.selectSection("poicat")
    local food = env.byKey("Cat:food")
    check(food.icon and food.icon.poi == "food" and food.iconColor == cats.food.color,
        "H6 mono POI chip icon is tinted with the category colour")
    env.values.PoiColorIcons = true
    s.rebuild()
    food = env.byKey("Cat:food")
    check(food.icon and food.icon.poi == "food" and food.iconColor == nil, "H6 colour POI icons keep their original colour")
    env.values.PoiColorIcons = nil
    s.selectSection("animals")
    local deerChip = env.byKey("AnimalSpeciesFilter:deer")
    local dc = deerChip.iconColor
    check(deerChip.icon and deerChip.icon.sym == "deer.png" and dc and dc.r == 0.47 and dc.g == 0.88 and dc.b == 0.37,
        "H7 symbol-style wild species chip (deer) is tinted with the wild colour (default green)")
    local cc = env.byKey("AnimalSpeciesFilter:cow").iconColor
    check(cc and cc.r == 1 and cc.g == 1 and cc.b == 1,
        "H7 symbol-style farm species chip (cow) is tinted with the livestock colour (default white)")
    env.byKey("AnimalLivestockColor"):setSelected(3)
    env.frame()
    cc = env.byKey("AnimalSpeciesFilter:cow").iconColor
    check(env.values.AnimalLivestockColor == 3 and cc and cc.r == 0.9 and cc.g == 0.62 and cc.b == 0,
        "H7 changing the livestock colour rebuilds the chips with the new tint")
    env.byKey("AnimalWildColor"):setSelected(3)
    env.frame()
    dc = env.byKey("AnimalSpeciesFilter:deer").iconColor
    check(env.values.AnimalWildColor == 3 and dc and dc.r == 0.9 and dc.g == 0.62 and dc.b == 0,
        "H7 changing the wild colour rebuilds the chips with the new tint")
    env.values.AnimalIconStyle = 2
    s.rebuild()
    deerChip = env.byKey("AnimalSpeciesFilter:deer")
    check(deerChip.icon and deerChip.icon.item == "Item_Deer" and deerChip.iconColor == nil,
        "H8 item-style species chip keeps the original colour")
    env.values.AnimalIconStyle, env.values.AnimalLivestockColor, env.values.AnimalWildColor = nil, nil, nil
    local caps = MinidoracatUI.v1.CAPABILITIES
    caps.buttonIconColor = nil
    s.selectSection("poicat")
    food = env.byKey("Cat:food")
    check(food.icon ~= nil and food.iconColor == nil, "H9 rev 17 build without buttonIconColor: chip icon untinted")
    caps.buttonIconColor = true
end

-- ── I 牲畜模式 4、安全屋沙盒模式 1、伺服器鎖定資源版本 ─────────────────────────
do
    env.livestockMode = 4
    env.frame()
    s.selectSection("animals")
    check(env.byKey("AnimalLivestock"):isEnabled() == false and env.byKey("WMAnimalLivestock"):isEnabled() == false,
        "I1 livestock mode 4 disables both livestock chips")
    check(env.byKey("AnimalWild"):isEnabled() == true, "I1 wild animal chips stay enabled")
    check(textShown(env, T("UI_MinidoracatMiniMap_LivestockHiddenBySandbox")), "I1 livestock note")
    env.livestockMode = 1
    env.frame()
    env.safehouseNameMode = 1
    s.selectSection("safehouse")
    check(env.byKey("SafehouseNames")._enabled == false and env.byKey("Safehouses")._enabled == true,
        "I2 safehouse name mode 1 disables only the names tick")
    check(textShown(env, T("UI_MinidoracatMiniMap_SafehouseNamesHiddenBySandbox")), "I2 safehouse sandbox note")
    env.safehouseNameMode = nil
    -- 鎖定時下拉變灰、顯示「依伺服器設定」，玩家存的值不動；解除後回到玩家的選擇
    local lockedNow = true
    env.Core.poiSource = function() return "minimap", lockedNow end
    env.values.PoiSource = 3
    s.selectSection("poicat")
    local dd = env.byKey("PoiSource")
    check(dd:isEnabled() == false and dd:getSelected() == 1 and env.values.PoiSource == 3,
        "I3 server lock: version dropdown disabled, shows Server setting, saved choice kept")
    check(textShown(env, T("UI_MinidoracatMiniMap_PoiSourceLocked")), "I3 server lock note")
    lockedNow = false
    s.rebuild()
    dd = env.byKey("PoiSource")
    check(dd:isEnabled() and dd:getSelected() == 3 and not textShown(env, T("UI_MinidoracatMiniMap_PoiSourceLocked")),
        "I4 unlocked: dropdown back to the saved choice, no lock note")
    -- 預設收合：只有「目前使用：<生效的方式>」（這裡是伺服器解析出的「依房間」）與說明鈕；
    -- 按下展開兩種方式的說明與共同依據，再按收回
    env.Core.poiSource = function() return "rooms", false end
    s.rebuild()
    local help = env.byKey("PoiSourceHelp")
    check(textShown(env, getText("UI_MinidoracatMiniMap_PoiSourceCurrent", T("UI_MinidoracatMiniMap_PoiSource_Rooms")))
        and help ~= nil and help.title == T("UI_MinidoracatMiniMap_PoiSourceHelpShow")
        and not textShown(env, T("UI_MinidoracatMiniMap_PoiSourceNoteMinimap"))
        and not textShown(env, T("UI_MinidoracatMiniMap_PoiSourceBasis")),
        "I5 collapsed by default: one line names the method in effect, the details stay hidden")
    help.onclick(help.target, help)
    env.frame()
    help = env.byKey("PoiSourceHelp")
    check(help.title == T("UI_MinidoracatMiniMap_PoiSourceHelpHide")
        and textShown(env, T("UI_MinidoracatMiniMap_PoiSourceNoteMinimap"))
        and textShown(env, T("UI_MinidoracatMiniMap_PoiSourceNoteRooms"))
        and textShown(env, T("UI_MinidoracatMiniMap_PoiSourceBasis")),
        "I6 the button expands both methods and the shared basis")
    help.onclick(help.target, help)
    env.frame()
    check(env.byKey("PoiSourceHelp").title == T("UI_MinidoracatMiniMap_PoiSourceHelpShow")
        and not textShown(env, T("UI_MinidoracatMiniMap_PoiSourceNoteRooms")),
        "I6 pressing it again collapses the details")
    env.Core.poiSource, env.values.PoiSource = nil, nil
end

-- ── J 效果預覽：每個圖層分類頂端都有，畫法來自地圖 helper，現值即時反映 ─────────────
do
    local function previewOf(id)
        s.selectSection(id)
        local pv = typed(env, "MinidoracatUIPreview")[1]
        if pv then pv.draws = {}; pv:prerender() end
        return pv
    end
    local function count(pv, kind, pred)
        local n = 0
        for _, d in ipairs(pv.draws) do if d.kind == kind and (not pred or pred(d)) then n = n + 1 end end
        return n
    end
    -- roads：這個殼沒有 _RoadDraw（Core.drawRoadsPreview 缺）＝預覽留空、不能拋錯
    for _, id in ipairs({ "places", "roads", "poicat", "tint", "zombie", "animals", "vehicles", "safehouse" }) do
        local pv = previewOf(id)
        check(pv ~= nil, "J1 " .. id .. " has a preview")
        check(pv and not pv._failed, "J1 " .. id .. " preview draws without error")
    end
    for _, id in ipairs({ "base", "window", "clean", "perf" }) do
        check(previewOf(id) == nil, "J2 no preview on " .. id)
    end
    -- 房子上色：單機列四種狀態（隊友的不列），色塊和地圖同色、跟著「翻完的顏色」換；說明列寫明去哪裡改門檻
    local function swatches(pv)
        local t = {}
        for _, d in ipairs(pv.draws) do
            if d.kind == "rect" and d[5] == 0.85 then t[#t + 1] = string.format("%.0f,%.0f,%.0f", d[6] * 255, d[7] * 255, d[8] * 255) end
        end
        return table.concat(t, " ")
    end
    local pt = previewOf("tint")
    checkEq(swatches(pt), "255,238,120 255,140,25 60,200,90 190,110,255", "J2b tint preview: one swatch per state in single player")
    for _, key in ipairs({ "Visited", "Part", "Cleared", "Refreshed" }) do
        check(count(pt, "text", function(d) return d[1] == T("UI_MinidoracatMiniMap_ClearedLegend" .. key) end) == 1,
            "J2b tint preview names the state " .. key)
    end
    check(textShown(env, T("UI_MinidoracatMiniMap_TintHow")), "J2b tint category explains where the rules are set")
    env.byKey("TintClearedColor"):setSelected(2)
    env.frame()
    checkEq(swatches(previewOf("tint")), "255,238,120 255,140,25 0,205,175 190,110,255", "J2c teal option recolours the cleared swatch")
    env.values.TintClearedColor = nil
    env.values.ZombieDotColor = 2
    env.values.ZombieDotSize = 5
    local pv = previewOf("zombie")
    check(count(pv, "rect", function(d) return d[3] == 5 and d[6] == 1.0 and d[7] == 0.9 end) == 9,
        "J3 zombie preview draws 9 dots with the chosen colour and size (drawZombieDot)")
    env.values.AnimalNames = true
    env.values.AnimalIconStyle = 2
    pv = previewOf("animals")
    check(count(pv, "tex", function(d) return type(d[1]) == "table" and d[1].item ~= nil end) == 2,
        "J4 animal preview follows the item style")
    check(count(pv, "text", function(d) return d[1] == T("UI_MinidoracatMiniMap_Sp_Deer") end) == 1,
        "J4 animal names drawn when AnimalNames is on")
    env.values.AnimalNames = false
    pv = previewOf("animals")
    checkEq(count(pv, "text"), 0, "J4 names off = no labels")
    env.values.SafehouseNames = false
    pv = previewOf("safehouse")
    check(count(pv, "line") == 4 and count(pv, "text") == 0, "J5 safehouse preview: rectangle, no name when off")
    env.values.Places, env.values.WMPlaces = false, false
    pv = previewOf("places")
    checkEq(#pv.draws > 0 and count(pv, "tex"), 0, "J6 places preview hides markers when both maps are off")
    env.values.WMPlaces = nil
    pv = previewOf("places")
    check(count(pv, "tex") > 0, "J6 places preview stays while one map still shows them")
    env.values.Places = nil
    pv = previewOf("places")
    check(count(pv, "text", function(d) return d[1] == T("UI_MinidoracatMiniMap_PlaceHome") end) == 1,
        "J6 places preview draws the home label (drawPlaceAt)")
    -- 自己的朝向箭頭樣本：黑框、紅色本體兩層，紅色最後畫（蓋在最上面）；扇形墊在箭頭下面、頂點在箭頭中心；
    -- 各自的勾選關＝不畫
    local polys, firstPoly, cone, coneAt = {}, nil, nil, nil
    for i, d in ipairs(pv.draws) do
        if d.kind == "poly" then
            polys[#polys + 1] = d
            firstPoly = firstPoly or i
        elseif d.kind == "allpoint" then
            cone, coneAt = d, i
        end
    end
    check(#polys == 2 and polys[2][9] > 0.9 and polys[2][10] < 0.2 and polys[1][9] == 0,
        "J6 places preview draws the facing arrow sample: black outline, red body on top")
    -- 頂點＝箭頭中心：紅色本體尖端在中心前方 0.55×1.25×16 px、朝右上（x 分量 0.7071）
    local abs = pv:getAbsoluteX()
    local tipX = polys[2] and polys[2][1]
    check(count(pv, "allpoint") == 1 and coneAt < firstPoly and cone[9] == 1 and cone[10] < 0.3
        and tipX and math.abs(tipX - ((cone[1] + cone[7]) / 2 - abs) - 0.55 * 1.25 * 16 * 0.7071) < 0.01,
        "J6 places preview draws one red cone sample under the arrow, its apex at the arrow center")
    env.values.PlayerFacing = false
    pv = previewOf("places")
    checkEq(count(pv, "poly"), 0, "J6 PlayerFacing off hides the arrow sample")
    checkEq(count(pv, "allpoint"), 1, "J6 the cone sample has its own tick")
    env.values.PlayerFacing = nil
    env.values.PlayerCone = false
    pv = previewOf("places")
    check(count(pv, "allpoint") == 0 and count(pv, "poly") == 2, "J6 PlayerCone off hides only the cone sample")
    env.values.PlayerCone = nil
    -- 零配置：預覽繪製函式本身不建 table／closure（原始碼守衛：繪製段不得出現 `{` 或 function）
    local src = H.readFile(H.SETTINGS)
    for _, name in ipairs({ "previewZombie", "previewAnimals", "previewVehicles", "previewPoi", "previewSafehouse",
        "previewPlaces", "previewZones", "previewLayer" }) do
        local body = src:match("\nlocal function " .. name .. "%(.-\nend\n")
        check(body and not body:find("{", 1, true) and not body:find("function%(", 10),
            "J7 " .. name .. " allocates nothing per frame")
    end
end

-- ── K 搜尋：布林結果可直接切（受閘門）、其餘跳到分類並清空搜尋、無結果提示 ─────────
do
    local search = s.search
    search._entry:setText("  CHUNK  ")
    search:prerender()
    env.frame()
    local results = env.controls(function(el) return el._hit ~= nil end)
    check(#results > 0, "K1 search lists results across categories")
    search._entry:setText(T("UI_MinidoracatMiniMap_WMZombieDots"))
    search:prerender()
    env.gates.AllowZombieDots = false
    env.frame()
    local box = findControl(env, function(el) return el._hit and el._hit.entry and el._hit.entry.id == "WMZombieDots" end)
    check(box and env.type(box) == "MinidoracatUICheckbox", "K2 boolean result is a checkbox")
    check(box and box._enabled == false and box.label:find(T("UI_MinidoracatMiniMap_ServerDisabled"), 1, true),
        "K2 gated boolean result disabled with the server note")
    env.gates.AllowZombieDots = nil
    env.frame()
    box = findControl(env, function(el) return el._hit and el._hit.entry and el._hit.entry.id == "WMZombieDots" end)
    local was = env.values.WMZombieDots
    box:forceClick()
    checkEq(env.values.WMZombieDots, not was, "K3 boolean result writes the option")
    search._entry:setText(T("UI_MinidoracatMiniMap_DistVehicle"))
    search:prerender()
    env.frame()
    local nav = findControl(env, function(el) return el._hit and el._hit.kind == "navigate" end)
    check(nav and env.type(nav) == "MinidoracatUIButton", "K4 navigate result is a button")
    nav.onclick(nav.target, nav)
    env.frame()
    local st = env.studio()
    checkEq(st.selected, "vehicles", "K4 navigate jumps to the category")
    checkEq(search:getText(), "", "K4 navigate clears the search")
    check(env.byKey("ClientVehicleIconDistance") ~= nil, "K4 target control is in the inspector")
    search._entry:setText("zzzz-no-such-setting")
    search:prerender()
    env.frame()
    check(textShown(env, T("UI_MinidoracatMiniMap_StudioNoResults")), "K5 no-results text")
    search._entry:setText("")
    search:prerender()
    env.frame()
end

-- ── T 「顯示在」：分類開關＝兩格合計、內容勾選不受影響、重設、世界地圖圖層收起的說明 ──────────
do
    -- T1 資源點：開關關＝兩格都清（改前只清小地圖那格）；開＝兩格都回到開
    s.selectSection("poicat")
    local header = env.controls(function(el) return el._sec and el._sec.id == "poicat" and env.type(el) == "MinidoracatUICheckbox" end)[1]
    check(header.checked == true and env.byKey("PoiIcons"):isActive() and env.byKey("WMPoiIcons"):isActive(),
        "T1 resource points on both maps by default")
    header:forceClick()
    check(env.values.PoiIcons == false and env.values.WMPoiIcons == false, "T1 switch off clears both maps")
    header:forceClick()
    check(env.values.PoiIcons == true and env.values.WMPoiIcons == true, "T1 switch on restores both maps")
    -- T2 安全屋：開關只管兩格，範圍框／圖標／名稱三顆照舊
    s.selectSection("safehouse")
    header = env.controls(function(el) return el._sec and el._sec.id == "safehouse" and env.type(el) == "MinidoracatUICheckbox" end)[1]
    header:forceClick()
    check(env.values.SafehouseOnMini == false and env.values.SafehouseOnWorld == false, "T2 switch off clears both maps")
    check(env.values.Safehouses == nil and env.byKey("Safehouses").checked == true, "T2 content ticks untouched")
    -- T3 重設此分類：兩格回預設
    local reset = findControl(env, function(el) return el._sec and el._sec.id == "safehouse" and env.type(el) == "MinidoracatUIButton" end)
    reset.onclick(reset.target, reset)
    env.frame()
    check(env.values.SafehouseOnMini == true and env.values.SafehouseOnWorld == true, "T3 reset restores both maps")
    -- T4 伺服器把安全屋整層關了（範圍與名稱兩個模式都 1）：兩格停用；只關名稱不停用
    env.safehouseMode, env.safehouseNameMode = 1, 1
    env.frame()
    s.selectSection("safehouse")
    check(env.byKey("SafehouseOnWorld"):isEnabled() == false, "T4 both safehouse modes off disable the cells")
    env.safehouseMode = nil
    s.selectSection("safehouse")
    check(env.byKey("SafehouseOnWorld"):isEnabled() == true, "T4 names-only off keeps the cells")
    env.safehouseNameMode = nil
    -- T5 玩家與導航：家與收藏、導航路線各一列；自己圖標仍是單顆勾選
    s.selectSection("places")
    check(env.byKey("Places"):isActive() and env.byKey("WMPlaces"):isActive()
        and env.byKey("NavRoute") ~= nil and env.byKey("WMNavRoute") ~= nil, "T5 places and route rows")
    checkEq(env.type(env.byKey("Players")), "MinidoracatUICheckbox", "T5 own marker stays a mini-map tick")
    env.byKey("WMPlaces"):forceClick()
    check(env.values.WMPlaces == false and env.values.Places == nil, "T5 world chip writes only its cell")
    env.values.WMPlaces = nil
    -- T6 世界地圖選項收起「地圖圖層」：圖層分類說明世界地圖那格暫時沒作用；玩家與導航不是圖層，不說明
    env.values.WMLayers = false
    s.selectSection("zombie")
    check(textShown(env, T("UI_MinidoracatMiniMap_WMLayersOffNote")), "T6 layer category explains hidden world layers")
    s.selectSection("places")
    check(not textShown(env, T("UI_MinidoracatMiniMap_WMLayersOffNote")), "T6 places rows are not map layers")
    env.values.WMLayers = nil
    s.selectSection("zombie")
    check(not textShown(env, T("UI_MinidoracatMiniMap_WMLayersOffNote")), "T6 note gone when layers are shown")
    -- T7 搜尋找得到世界地圖那格，結果勾選寫那一格
    local search = s.search
    search._entry:setText(T("UI_MinidoracatMiniMap_WMParkingLayer"))
    search:prerender()
    env.frame()
    local box = findControl(env, function(el) return el._hit and el._hit.entry and el._hit.entry.id == "WMParkingLayer" end)
    check(box ~= nil, "T7 search lists the world-map cell")
    box:forceClick()
    checkEq(env.values.WMParkingLayer, false, "T7 search result writes the world-map cell")
    env.values.WMParkingLayer = nil
    search._entry:setText("")
    search:prerender()
    env.frame()
end

-- ── L 開關入口：同玩家再按＝關；被世界地圖蓋住＝置頂不關；分割畫面換擁有者；開窗重讀現值 ──
do
    env.values.ZombieDots = true
    env.Core.toggleSettingsWindow(env.minimap(0))
    check(not win:isVisible(), "L1 same player toggle closes")
    env.open(0)
    check(win:isVisible(), "L2 reopen")
    s = env.studio()
    s.selectSection("zombie")
    local header = env.controls(function(el) return el._sec and env.type(el) == "MinidoracatUICheckbox" end)[1]
    check(header.checked == true, "L2 opening rebuilds from current ModOptions values")
    env.behindWorldMap = 0
    local top = win.broughtToTop
    env.Core.toggleSettingsWindow(env.minimap(0))
    check(win:isVisible() and win.broughtToTop ~= top, "L3 covered by own world map: bring to top, not close")
    env.behindWorldMap = nil
    env.Core.toggleSettingsWindow(env.minimap(1))
    s = env.studio()
    check(win:isVisible() and win._playerNum == 1, "L4 other split-screen player re-owns the window")
    check(win.x >= 960 and win.x + win.width <= 1920 or win.width > 960, "L4 re-owned window moves into P1's viewport")
    s.selectSection("base")
    env.byKey("Isometric"):setChecked(not env.byKey("Isometric").checked)
    check(env.engine[1].Isometric ~= nil and env.engine[0].Isometric == true, "L5 engine writes go to the owner's minimap")
    env.Core.toggleSettingsWindow(env.minimap(1))
    check(not win:isVisible(), "L6 owner toggles it closed")
end

-- ── M 管理員組：資格三鑰匙、本機旗標、隱私子開關 ───────────────────────────────
do
    env.policy.can, env.policy.allowTactical = true, true
    s = env.open(0)
    checkEq(s.sections[#s.sections], "admin", "M1 eligible admin gets the admin category last")
    local last
    for _, row in ipairs(navRows(s.nav)) do if row.header then last = row.title end end
    checkEq(last, T("UI_MinidoracatMiniMap_GroupAdmin"), "M1 admin group header")
    checkEq(navRow(s.nav, "admin").icon, "shieldCheck", "M1 admin icon")
    s.selectSection("admin")
    local tactical = env.byKey("AdminTactical")
    local privacy = findControl(env, function(el) return el.label == T("UI_MinidoracatMiniMap_AdminPrivacy") end)
    check(privacy._enabled == false, "M2 privacy disabled until tactical is on and allowed")
    check(textShown(env, T("UI_MinidoracatMiniMap_AdminPrivacyDisabled")), "M2 privacy-not-allowed note")
    tactical:forceClick()
    check(env.policy.tactical == true and env.policy.lastPn == 0, "M3 tactical writes the owner's local flag")
    env.policy.allowTactical = false
    env.frame()
    check(table.concat(env.studio().sections, ","):find("admin") == nil, "M4 revoked policy removes admin live")
    env.policy.can, env.policy.allowTactical = false, false
    env.Core.toggleSettingsWindow(env.minimap(0))
end

-- ── P OnGameStart 銷毀單例；源碼守衛：舊 ISUI 視窗與私有斷行已刪 ───────────────────
do
    env.open(0)
    env.start()
    check(env.Core.settingsWindow() == nil and not win.inUIManager, "P1 OnGameStart destroys the singleton")
    local src = H.readFile(H.SETTINGS)
    for _, gone in ipairs({ "ISCollapsableWindow", "ISTickBox", "ISComboBox", "ISSliderPanel", "ISTextEntryBox",
        "wrapCut", "studioBuildNav", "studioAddMasterPill", "unifiedAddWrappedNote", "ADDON_SLIDER_METHODS",
        "addonSliderSetValue" }) do
        check(not src:find(gone, 1, true), "P2 old window code removed: " .. gone)
    end
    check(src:find("UI.Text.wrap", 1, true) ~= nil, "P3 notes wrap through UI.Text.wrap")
    -- 主 chunk 字面值 ASCII-only（Kahlua 截非 ASCII 字面值）
    local bad
    for line in src:gmatch("[^\n]+") do
        local code = line:gsub("%-%-.*$", "")
        for lit in code:gmatch('"([^"]*)"') do
            if lit:find("[\128-\255]") then bad = lit end
        end
    end
    check(bad == nil, "P4 Lua string literals are ASCII only (" .. tostring(bad) .. ")")
end

-- 以下各段自建環境（全域會換成新環境的假物件），主環境 env 之後不再使用
-- ── C 窄 viewport：單頁＋返回分類 ─────────────────────────────────────────────
do
    local e = H.load{}
    e.viewports[0] = { 0, 0, 520, 700 }
    e.boot()
    local st = e.open(0)
    checkEq(st.pane, "narrow", "C1 narrow viewport falls back to one pane")
    check(st.navScroll.visible and not st.inspector.visible, "C1 narrow starts on the category list")
    check(st.win.width <= 512, "C1 narrow window fits the viewport")
    st.nav.onSelect(st.nav.target, "zombie", st.nav)
    e.frame()
    st = e.studio()
    check(not st.navScroll.visible and st.inspector.visible, "C2 selecting a category opens its page")
    -- 車道不設上限後，標籤欄不能照最長標籤撐開：單頁被 viewport 縮窄時讓出 180，下拉框至少 172 寬
    local dd, thin = 0, {}
    for _, el in ipairs(st.controls) do
        if el._options then
            dd = dd + 1
            if el.width < 172 then thin[#thin + 1] = el.width end
        end
    end
    check(dd > 0 and #thin == 0, "C5 narrow page keeps every dropdown at least 172 px wide (" .. dd .. " dropdowns, too thin: "
        .. table.concat(thin, ",") .. ")")
    local back = byLabel(e, T("UI_MinidoracatMiniMap_StudioBack"))
    check(back ~= nil, "C2 narrow page has a back button")
    back.onclick(back.target, back)
    e.frame()
    st = e.studio()
    check(st.navScroll.visible and not st.inspector.visible, "C3 back returns to the category list")
    checkEq(st.nav:getSelected(), nil, "C4 list page marks no selection")
    st.nav:setSelected("zombie") -- 同一個分類再點一次也要打開（NavList 只在選取改變時回呼）
    e.frame()
    st = e.studio()
    check(st.inspector.visible and st.selected == "zombie", "C4 re-picking the last category opens it again")
end

-- ── N 自訂區域／MOD 地圖只在有 provider／地圖包時出現（擴充功能組 order 1／2）────────
do
    local e = H.load{}
    e.Core.registeredZoneProviders[1] = { owner = "Zones", internal = false, optionKey = "ZonesExtra",
        optionLabelKey = "ZonesExtraLabel", fn = function() return { { name = "Base", icon = { tex = {}, r = 1, g = 1, b = 1 },
            rects = {} } } end }
    e.Core.registeredPacks[1] = { id = "pack" }
    e.Core.registeredZoneActions[1] = { labelKey = "UI_MinidoracatMiniMapZones_GenTemplate",
        options = { { labelKey = "A", value = "a" }, { labelKey = "B", value = "b" } },
        onTrigger = function(v) e.triggered = v end }
    e.zoneCats = { "farm", "loot" }
    e.boot()
    local st = e.open(0)
    checkEq(table.concat(st.sections, ","), "base,places,roads,sketch,poicat,tint,parking,pumps,zombie,animals,vehicles,safehouse,window,clean,perf,zones,mappack",
        "N1 zones (order 1) then map packs (order 2) in the add-on group")
    checkEq(navRow(st.nav, "zones").icon, "zone", "N1 zones icon")
    check(navRow(st.nav, "zones").switch ~= nil and navRow(st.nav, "mappack").switch == nil, "N1 zones nav switch = ZoneLayer")
    st.selectSection("zones")
    for _, key in ipairs({ "ZonesExtra", "ZoneCategoryFilter:farm", "ZoneIconSize", "ZoneNames", "ZoneNamesFar",
        "ClientZoneDisplayDistance", "zoneAction:1" }) do
        check(e.byKey(key) ~= nil, "N2 zones shows " .. key)
    end
    local pv = typed(e, "MinidoracatUIPreview")[1]
    pv:prerender()
    check(pv and not pv._failed, "N3 zones preview draws (drawZoneIcon/drawZoneName)")
    local dd = e.controls(function(el) return el._action ~= nil and e.type(el) == "MinidoracatUIDropdown" end)[1]
    dd:setSelected(2)
    local btn = e.byKey("zoneAction:1")
    btn.onclick(btn.target, btn)
    checkEq(e.triggered, "b", "N4 zone action row = Dropdown + Button with the picked value")
    e.values.CleanZones = true
    e.Core.cleanApply()
    e.Core.toggleClean(0)
    st.selectSection("zones")
    check(textShown(e, T("UI_MinidoracatMiniMap_CleanMasked")), "N4 hidden zones tell you why")
    e.Core.toggleClean(0)
    st.selectSection("mappack")
    check(e.byKey("MapPackLayers") and e.byKey("MapBounds") and e.byKey("WMMapBounds") and e.byKey("MapBoundsColor")
        and e.byKey("MapBoundsAlpha"), "N5 map-pack options live in the MOD maps category")
    check(e.byKey("MapBounds"):isActive() and e.byKey("WMMapBounds"):isActive(), "N5 outlines on both maps by default")
    check(e.byKey("MapPackLayers").y < e.byKey("MapBounds").y and e.byKey("MapBounds").y < e.byKey("MapBoundsColor").y,
        "N5 design order: imagery tick first, then the outline row, then its color")
    check(e.byKey("MapBounds"):isEnabled() and not textShown(e, T("UI_MinidoracatMiniMap_ServerDisabled")),
        "N5 outline chips usable while the server allows them")
    -- 伺服器沙盒 AllowMapBounds 關：兩格停用、列下面寫原因；分類本身沒有閘，圖像開關照常
    e.gates.AllowMapBounds = false
    st.selectSection("zones")
    st.selectSection("mappack")
    check(e.byKey("MapBounds"):isEnabled() == false and e.byKey("WMMapBounds"):isEnabled() == false,
        "N5 server sandbox off disables both outline chips")
    check(textShown(e, T("UI_MinidoracatMiniMap_ServerDisabled")), "N5 the outline row says the server turned it off")
    check(e.byKey("MapPackLayers")._enabled == true, "N5 map imagery tick is not gated")
    e.gates.AllowMapBounds = nil
    -- 類別很多：換行後的按鈕不能疊在一起（沒有父元件時原版 setY 會把元件夾在螢幕內，ISUIElement.lua:188-220；
    -- 2026-10-08 實機 100 位作者，第 27 列以後的按鈕全疊在 y=981）
    local cats = {}
    for i = 1, 150 do cats[i] = string.format("category-name-%03d", i) end
    e.zoneCats = cats
    st.selectSection("zones")
    local chips = e.controls(function(el)
        return el._findKey ~= nil and el._findKey:find("ZoneCategoryFilter:", 1, true) == 1 end)
    local stacked
    for i = 2, #chips do
        local a, b = chips[i - 1], chips[i]
        if b.y < a.y or (b.y == a.y and b.x < a.x + a.width) then stacked = b._findKey break end
    end
    checkEq(#chips, 150, "N7 every category gets a chip")
    check(stacked == nil and chips[#chips].y > 1080, "N7 wrapped chips keep going down past the screen height: " .. tostring(stacked))
    local none = H.load{}
    none.boot()
    local ns = none.open(0)
    check(not table.concat(ns.sections, ","):find("zones") and not table.concat(ns.sections, ","):find("mappack"),
        "N6 no provider / no packs = no zones / mappack")
end

-- ── O 手把：擁有者在用手把才接手；B 關窗、焦點回小地圖；鍵盤焦點時不漏鍵 ─────────────
do
    local e = H.load{}
    e.boot()
    local mm = e.minimap(0)
    e.joypads[0] = { id = 0, focus = mm }
    JoypadState.players[1] = e.joypads[0]
    local st = e.open(0)
    check(e.joypads[0].focus == st.win, "O1 joypad owner: window takes joypad focus")
    e.UI.Focus.onJoypadDown(st.win, Joypad.BButton, e.joypads[0])
    check(not st.win:isVisible(), "O2 B closes the window")
    check(e.joypads[0].focus == mm, "O2 focus returns to the player's minimap")
    -- 原焦點已不在畫面上：仍回到自己的小地圖
    mm.visible = true
    e.joypads[0].focus = nil
    st = e.open(0)
    e.joypads[0].focus = st.win
    st.win._focusJoyRestore = nil
    e.UI.Focus.onJoypadDown(st.win, Joypad.BButton, e.joypads[0])
    check(e.joypads[0].focus == mm, "O3 lost restore target falls back to the minimap")
    -- 分割畫面：P1 用手把開窗，不搶 P0 的手把
    local e2 = H.load{}
    e2.boot()
    e2.joypads[0] = { id = 0, focus = "p0-ui" }
    e2.joypads[1] = { id = 1, focus = e2.minimap(1) }
    JoypadState.players[1], JoypadState.players[2] = e2.joypads[0], e2.joypads[1]
    local s2 = e2.open(1)
    check(e2.joypads[0].focus == "p0-ui" and e2.joypads[1].focus == s2.win, "O4 split-screen joypad goes to the owner only")
    -- 鍵盤：焦點框在控制項上時方向鍵被吃掉，不漏給遊戲
    local e3 = H.load{}
    e3.boot()
    local s3 = e3.open(0)
    local F = e3.UI.Focus
    F.onKeyPress(s3.win, Keyboard.KEY_TAB)
    F.onKeyPress(s3.win, Keyboard.KEY_DOWN)
    check(F.isKeyConsumed(s3.win, Keyboard.KEY_DOWN), "O5 arrow keys are consumed while a control is focused")
    check(s3.win.wantKeyEvents == true, "O5 window receives key events")
end

-- ── R 位置：從小地圖開，小地圖在 viewport 下半＝視窗底與小地圖外框底齊平（原版快捷列在它下面）；
--    上半＝視窗頂與小地圖頂齊平往下長；都不壓到看得見的快捷列；世界地圖開照舊 ─────────────
do
    local e = H.load{}
    e.boot()
    local mm = e.minimap(0)
    local st = e.open(0)
    local fullH = st.inspector.height
    checkEq(st.win.y + st.win.height, 1000, "R1 window bottom is level with the minimap bottom")
    checkEq(fullH, (18 + 8) * 24, "R1 enough room above: body keeps its full height (Medium rows)")
    st.win:close()
    mm.absY, mm.height = 200, 800 -- 小地圖比視窗高、中心在下半：照樣底對底
    st = e.open(0)
    checkEq(st.win.y + st.win.height, 1000, "R1 lower-half minimap taller than the window: still bottom-aligned")
    st.win:close()
    mm.absY, mm.height = 500, 150 -- 中心 575 在下半，底 650：上面放不下整個視窗
    st = e.open(0)
    checkEq(st.win.y, 0, "R2 short space: window starts at the viewport top")
    checkEq(st.win.y + st.win.height, 650, "R2 short space: bottom still level with the minimap bottom")
    check(st.inspector.height < fullH and st.inspector.height >= 26 * 8 and st.navScroll.height == st.inspector.height,
        "R2 body shrinks (not below the 8-row minimum)")
    st.selectSection("perf")
    st.inspector:setYScroll(-60)
    check(st.inspector:getScrollHeight() > st.inspector.height and st.inspector:getYScroll() == -60,
        "R2 shrunk inspector still scrolls")
    st.win:close()
    -- 上半：右上角的小地圖（頂 40、高 300）＝頂對頂，往下長到完整高度（以前被擠成底 340、8 列）
    mm.absY, mm.height = 40, 300
    st = e.open(0)
    checkEq(st.win.y, 40, "R3 upper-half minimap: window top level with the minimap top")
    checkEq(st.inspector.height, fullH, "R3 upper-half minimap: window grows downward to its full height")
    st.win:close()
    -- 快捷列：上半時視窗底不壓到看得見的快捷列，放不下才縮
    e.hotbar = { visible = true, y = 600 }
    st = e.open(0)
    check(st.win.y == 40 and st.win.y + st.win.height <= 600 and st.inspector.height < fullH,
        "R3 visible hotbar: the downward window stops above it and shrinks the body")
    st.win:close()
    e.hotbar.visible = false
    st = e.open(0)
    checkEq(st.inspector.height, fullH, "R3 hidden hotbar is ignored")
    st.win:close()
    e.hotbar = { visible = true, y = 200 } -- 空間比最小高度還小：最小高度贏、留在 viewport 內
    st = e.open(0)
    check(st.inspector.height == 26 * 8 and st.win.y == 0 and st.win.y + st.win.height <= 1080,
        "R3 minimum body height wins; the window stays inside the viewport")
    st.win:close()
    -- 下半＋快捷列頂比小地圖底高：視窗底停在快捷列頂
    mm.absY, mm.height = 700, 300
    e.hotbar = { visible = true, y = 980 }
    st = e.open(0)
    checkEq(st.win.y + st.win.height, 980, "R3 lower-half minimap: bottom stays above the hotbar")
    st.win:close()
    e.hotbar = nil
    mm.bottomPanel = { visible = false, height = 30, isVisible = function(self) return self.visible end,
        getHeight = function(self) return self.height end }
    st = e.open(0)
    checkEq(st.win.y + st.win.height, 1031, "R4 collapsed button bar (hover mode): its height is added back")
    mm.bottomPanel.visible = true
    st.win:setY(900)
    st.rebuild()
    checkEq(st.win.y + st.win.height, 1000, "R5 rebuild clamps a dragged window back above the minimap bottom")
    st.win:setY(100)
    st.rebuild()
    checkEq(st.win.y, 100, "R5 rebuild leaves a window that is already above the floor where it is")
    st.win:close()
    mm.absY, mm.height = 40, 300
    st = e.open(0)
    e.hotbar = { visible = true, y = 700 }
    st.rebuild()
    check(st.win.y + st.win.height <= 700, "R5 rebuild clamp uses the same rule (upper half: above the hotbar)")
    st.win:close()
    e.hotbar = nil
    local worldMap = { playerNum = 0, getAbsoluteX = function() return 1200 end, getAbsoluteY = function() return 100 end }
    e.Core.toggleSettingsWindow(worldMap)
    st = e.studio()
    check(st.win.y == 100 and st.inspector.height == fullH, "R6 world map: top aligned with the map, full body")
    st.win:setY(900)
    st.rebuild()
    checkEq(st.win.y + st.win.height, 1080, "R6 world map: rebuild clamps to the viewport bottom only")
end

-- ── F 字型：viewport 夠高（≥900）且 Small 字不大（≤18）＝Medium，內文元件全跟著；版面隨字高放大 ───
do
    local function openWith(h, smallH)
        local e = H.load{}
        e.viewports[0] = { 0, 0, 1920, h }
        e.fontH.Small = smallH
        e.boot()
        return e, e.open(0)
    end
    local e, st = openWith(1080, 14)
    checkEq(st.win.font, UIFont.Medium, "F1 tall viewport + small game font = Medium window")
    checkEq(select(2, openWith(900, 18)).win.font, UIFont.Medium, "F1 thresholds are inclusive (900 px, 18 px)")
    checkEq(select(2, openWith(899, 14)).win.font, UIFont.Small, "F2 viewport under 900 px keeps Small")
    checkEq(select(2, openWith(1080, 19)).win.font, UIFont.Small, "F2 large game font (Small > 18 px) keeps Small")
    -- 內文元件與文字塊：每個分類逐一看
    local function fonts(env, s, want)
        local bad = {}
        if s.nav.font ~= want then bad[#bad + 1] = "nav" end
        if s.search.font ~= want then bad[#bad + 1] = "search" end
        for _, id in ipairs(s.sections) do
            s.selectSection(id)
            for _, el in ipairs(env.studio().controls) do
                local f = el._lines and el._font or el.font
                local header = el._lines and el._font == UIFont.Medium -- 分類標題固定 Medium
                if f ~= nil and f ~= want and not header then bad[#bad + 1] = id .. ":" .. tostring(env.type(el)) end
            end
        end
        return table.concat(bad, ",")
    end
    checkEq(fonts(e, st, UIFont.Medium), "", "F3 large mode: nav, search, every control and text block use Medium")
    local es, ss = openWith(899, 14)
    checkEq(fonts(es, ss, UIFont.Small), "", "F3 small mode: everything stays Small")
    -- 版面：導覽寬＝字高×11 起；車道至少字高×21，放得下最長標籤＋最寬選項，不設上限（2026-11-02：舊上限字高×30
    -- 在 CatLang 拉丁字型與螢幕高不到 900 的 Small 字下把選項截成「…」）。三種字型（Medium、Small、遊戲字級調大的
    -- Small 30px）每個分類的滑桿標籤、下拉標籤與下拉選項都不截字（2026-10-09 八語 E2E：標籤欄夾在車道 45%、
    -- 車道沒算選項寬，EN 也截）
    e, st = openWith(1080, 14)
    es, ss = openWith(899, 14)
    local function cuts(env2, s)
        local cut = {}
        for _, id in ipairs(s.sections) do
            s.selectSection(id)
            for _, el in ipairs(env2.studio().controls) do
                if el._options then
                    for _, o in ipairs(el._options) do
                        if o.w > el.width - 33 then cut[#cut + 1] = id .. ":" .. o.label end
                    end
                elseif el._labelW and el.label then
                    if getTextManager():MeasureStringX(el.font, el.label) > el._labelW then cut[#cut + 1] = id .. ":" .. el.label end
                elseif el._lines and #el._lines == 1 and el.width == s.win._labelW and el._lines[1]:sub(-3) == "..." then
                    cut[#cut + 1] = id .. ":" .. el._lines[1]
                end
            end
        end
        return table.concat(cut, ",")
    end
    for _, c in ipairs({ { 1080, 14, 18 }, { 899, 14, 14 }, { 1080, 30, 30 } }) do
        local ec, sc = openWith(c[1], c[2])
        local lane = sc.inspector.width - 28
        check(sc.pane == "wide" and lane >= c[3] * 21,
            "F4 two panes, lane at least font height x 21 (" .. c[3] .. " px font: " .. lane .. ")")
        checkEq(cuts(ec, sc), "", "F4 no slider label, dropdown label or option is cut (" .. c[3] .. " px font)")
    end
    -- 說明段落用視窗字型斷行：每行以該字型量都不超出文字塊寬
    local over
    st.selectSection("perf")
    for _, el in ipairs(e.studio().controls) do
        for _, line in ipairs(el._lines or {}) do
            if getTextManager():MeasureStringX(el._font, line) > el.width then over = line end
        end
    end
    check(over == nil, "F4 notes wrap with the window font (" .. tostring(over) .. ")")
    check(st.win.width > ss.win.width and st.navScroll.width > ss.navScroll.width, "F4 window and nav grow with the font")
    -- 執行中換了 viewport（換解析度）：下一幀換成新字型的視窗、沿用分類
    st.selectSection("zombie")
    e.viewports[0] = { 0, 0, 1920, 800 }
    e.frame()
    local now = e.studio()
    check(now.win ~= st.win and now.win:isVisible() and now.win.font == UIFont.Small and now.selected == "zombie",
        "F5 viewport change: the window reopens with the new font on the same category")
end

-- ── S 其他玩家標記（多人）：主開關存 ModOptions、作者 chip 走 Core 的切換規則、20 位以上改清單視窗、
--    重設不放回、單機不列、總搜尋不找作者 ──
do
    local sp = H.load{}
    sp.boot()
    check(not table.concat(sp.open(0).sections, ","):find("remote", 1, true), "S1 single player has no remote-symbols category")

    local e = H.load{ mp = true }
    e.boot()
    local hidden, showAllCalls, listSig = {}, 0, "a"
    local authors = { { key = "alice", label = "alice（2）", count = 2 }, { key = "bob", label = "bob（1）", count = 1 } }
    e.Core.remoteSymbolAuthors = function() return authors end
    e.Core.remoteSymbolHidden = function(a) return hidden[a] == true end
    -- 切換規則本身（篩選、圈外作者、封包）在 test_remote_symbols；這裡只看設定視窗怎麼用它
    e.Core.remoteAuthorShown = function(it)
        return not hidden[it.key] and (it.trusted or e.values.RemoteTrustedOnly ~= true)
    end
    e.Core.remoteAuthorSet = function(key, on) hidden[key] = (not on) or nil end
    e.Core.remoteAuthorSetMany = function(list, on)
        for i = 1, #list do hidden[list[i].key] = (not on) or nil end
    end
    e.Core.remoteListSig = function() return listSig end
    e.Core.remoteShowAllAuthors = function() showAllCalls = showAllCalls + 1 end
    local st = e.open(0)
    checkEq(table.concat(st.sections, ","), "base,places,remote,roads,sketch,poicat,tint,parking,pumps,zombie,animals,vehicles,safehouse,window,clean,perf",
        "S1 multiplayer lists the category right after players and navigation")
    check(navRow(st.nav, "remote").switch ~= nil, "S2 nav shows the master switch")
    -- 顯示整張地圖只給單人：多人（存檔值是開也一樣）設定裡沒有、搜尋也找不到
    e.reveal = true
    st.selectSection("base")
    check(e.byKey("MapImagery") ~= nil and e.byKey("RevealMap") == nil
        and not textShown(e, T("UI_MinidoracatMiniMap_RevealMap_note")), "S1 reveal tick is not listed in multiplayer")
    st.search._entry:setText(T("UI_MinidoracatMiniMap_RevealMap"))
    st.search:prerender()
    e.frame()
    check(textShown(e, T("UI_MinidoracatMiniMap_StudioNoResults")), "S1 search does not find it in multiplayer")
    st.search._entry:setText("")
    st.search:prerender()
    e.frame()
    st.selectSection("places")
    check(e.byKey("FloorMarkStyle") ~= nil, "S1 multiplayer shows the floor style dropdown")
    -- 伺服器沙盒 AllowFloorMarks 預設開：勾選與樣式下拉都能用；伺服器關掉時兩個都停用
    check(e.byKey("FloorMarks")._enabled == true and e.byKey("FloorMarkStyle"):isEnabled() == true,
        "S1 floor marks are enabled by default")
    e.gates.AllowFloorMarks = false
    st.selectSection("places")
    check(e.byKey("FloorMarks")._enabled == false and e.byKey("FloorMarkStyle"):isEnabled() == false,
        "S1 a server that turns floor marks off disables the tick and its style")
    e.gates.AllowFloorMarks = nil
    st.selectSection("remote")
    local header = e.controls(function(el)
        return el._sec and el._sec.id == "remote" and e.type(el) == "MinidoracatUICheckbox" end)[1]
    check(header ~= nil and header.checked == true, "S2 master defaults to shown")
    checkEq(header and header.tooltip, T("IGUI_MapOption_RemoteSymbols_tooltip"), "S2 master tooltip explains per-author hiding")
    header:forceClick()
    checkEq(e.values.RemoteSymbols, false, "S2 master writes the RemoteSymbols option")
    local alice = e.byKey("RemoteAuthor:alice")
    check(alice ~= nil and alice.title == "alice（2）" and alice:isActive(), "S3 author chip shows the raw label, active = shown")
    alice.onclick(alice.target, alice)
    check(hidden.alice == true and not alice:isActive(), "S3 deselecting an author hides them in the vanilla list")
    local none = byLabel(e, T("UI_MinidoracatMiniMap_SelectNone"))
    none.onclick(none.target, none)
    check(hidden.alice and hidden.bob, "S4 select none hides every author")
    local reset = findControl(e, function(el) return el._sec and el.title == T("UI_MinidoracatMiniMap_StudioResetCategory") end)
    e.byKey("RemoteTrustedOnly"):forceClick()
    reset.onclick(reset.target, reset)
    check(e.values.RemoteSymbols == true and e.values.RemoteTrustedOnly == false and hidden.alice and hidden.bob,
        "S5 reset restores both switches; hidden authors stay hidden")
    e.frame()
    local all = byLabel(e, T("UI_MinidoracatMiniMap_SelectAll"))
    all.onclick(all.target, all)
    check(hidden.alice == nil and hidden.bob == nil, "S4 select all shows every author again")
    -- 只看陣營與安全屋：勾了之後，圈外作者的 chip 跟著重畫成關，圈內的照常
    authors[3] = { key = "dave", label = "dave（1）", count = 1, trusted = true }
    st.rebuild()
    local only = e.byKey("RemoteTrustedOnly")
    check(only ~= nil and only.checked == false, "S8 the faction and safehouse filter defaults to off")
    only:forceClick()
    checkEq(e.values.RemoteTrustedOnly, true, "S8 ticking the filter writes RemoteTrustedOnly")
    e.frame()
    alice = e.byKey("RemoteAuthor:alice")
    check(alice ~= nil and not alice:isActive() and e.byKey("RemoteAuthor:dave"):isActive(),
        "S8 filter on: the outsider's chip redraws as off, the member's stays on")
    -- 全部顯示：總開關開、篩選關、清單作者全部放回
    header = e.controls(function(el)
        return el._sec and el._sec.id == "remote" and e.type(el) == "MinidoracatUICheckbox" end)[1]
    header:forceClick()
    check(e.values.RemoteSymbols == false and e.values.RemoteTrustedOnly == true, "S10 setup: master off, filter on")
    local showAll = byLabel(e, T("UI_MinidoracatMiniMap_RemoteShowAll"))
    check(showAll ~= nil and showAll.tooltip == T("UI_MinidoracatMiniMap_RemoteShowAll_tooltip"), "S10 show all sits in the category")
    showAll.onclick(showAll.target, showAll)
    check(e.values.RemoteSymbols == true and e.values.RemoteTrustedOnly == false and showAllCalls == 1,
        "S10 show all turns the master on, the filter off and puts every author back")
    -- 停在這個分類時，作者清單簽章一變就重畫（新分享、陣營進出、世界地圖右鍵隱藏），不用切分類
    e.frame()
    for _ = 1, 30 do e.frame() end
    authors[#authors + 1] = { key = "erin", label = "erin（1）", count = 1 }
    for _ = 1, 30 do e.frame() end
    check(e.byKey("RemoteAuthor:erin") == nil, "S11 same signature: no rebuild")
    listSig = "b"
    for _ = 1, 30 do e.frame() end
    check(e.byKey("RemoteAuthor:erin") ~= nil, "S11 a changed signature redraws the chips while the category stays open")
    -- 20 位以內照舊列出；第 21 位起換成摘要＋「管理作者...」（使用者裁定 2026-10-08）
    authors = {}
    for i = 1, 20 do authors[i] = { key = string.format("p%02d", i), label = string.format("p%02d（1）", i), count = 1 } end
    hidden = { p03 = true }
    st.rebuild()
    check(e.byKey("RemoteAuthor:p20") ~= nil and e.byKey("RemoteAuthors") == nil, "S13 twenty authors are still listed as chips")
    authors[21] = { key = "p21", label = "p21（1）", count = 1 }
    st.rebuild()
    check(e.byKey("RemoteAuthor:p01") == nil and byLabel(e, T("UI_MinidoracatMiniMap_SelectAll")) == nil,
        "S13 the 21st author replaces the chips")
    check(textShown(e, getText("UI_MinidoracatMiniMap_RemoteSummary", "21", "1")), "S13 a summary counts authors and hidden ones")
    local manage = e.byKey("RemoteAuthors")
    check(manage ~= nil and manage.title == T("UI_MinidoracatMiniMap_RemoteManage"), "S13 the manage button takes their place")
    manage.onclick(manage.target, manage)
    local lw = e.Core.remoteListWindow()
    check(lw ~= nil and lw.win:isVisible() and #lw.items == 21, "S13 the manage button opens the list window with every author")
    lw.win:close()
    authors = {}
    st.rebuild()
    check(textShown(e, T("UI_MinidoracatMiniMap_RemoteNoAuthors")), "S6 an empty list says nobody shares with you")
    -- 設定視窗的總搜尋不找作者：找人到清單視窗裡搜（使用者裁定 2026-10-08）
    authors = { { key = "carol", label = "carol（1）", count = 1 } }
    st.win._sig = nil -- 讓索引用現在的作者重建（分類有變時才重建）
    st.rebuild()
    st.search._entry:setText("carol")
    st.search:prerender()
    e.frame()
    check(e.controls(function(el) return el._hit ~= nil end)[1] == nil
        and textShown(e, T("UI_MinidoracatMiniMap_StudioNoResults")), "S7 the settings search does not list authors")
    st.search._entry:setText("")
    st.search:prerender()
    e.frame()
end

-- ── L 作者清單視窗：搜尋（任一段、不分大小寫、中文）、只看已隱藏、整列切換、底部按鈕只作用在目前清單、自動重整 ──
do
    local e = H.load{ mp = true }
    e.boot()
    local hidden, calls, listSig = { Gunner27 = true }, {}, "a"
    local authors = {}
    for _, name in ipairs({ "BigGun99", "G_u_n", "Gunner07", "Gunner27", "gunslinger", "小明不在家", "我是小明" }) do
        authors[#authors + 1] = { key = name, label = name, count = #authors + 1 }
    end
    for i = 1, 20 do authors[#authors + 1] = { key = string.format("p%02d", i), label = "p", count = 1 } end
    e.Core.remoteSymbolAuthors = function() return authors end
    e.Core.remoteSymbolHidden = function(a) return hidden[a] == true end
    e.Core.remoteAuthorShown = function(it) return not hidden[it.key] end
    e.Core.remoteAuthorSet = function(key, on)
        calls[#calls + 1] = key .. (on and "+" or "-")
        hidden[key] = (not on) or nil
    end
    e.Core.remoteAuthorSetMany = function(list, on)
        local keys = {}
        for i = 1, #list do
            keys[i] = list[i].key
            hidden[list[i].key] = (not on) or nil
        end
        calls[#calls + 1] = table.concat(keys, ",") .. (on and "+" or "-")
    end
    e.Core.remoteListSig = function() return listSig end
    local st = e.open(0)
    st.selectSection("remote")
    local manage = e.byKey("RemoteAuthors")
    manage.onclick(manage.target, manage)
    local lw = e.Core.remoteListWindow()
    local function keys()
        local out = {}
        for i, it in ipairs(lw.list:getItems()) do out[i] = it.key end
        return table.concat(out, ",")
    end
    local function search(text)
        lw.search._entry:setText(text)
        lw.search:prerender()
    end
    checkEq(lw.meta, getText("UI_MinidoracatMiniMap_RemoteListCount", "27", "27", "1"), "L1 the count line shows totals")
    local lx, sx = lw.win:getX(), st.win:getAbsoluteX()
    check(lx >= sx + st.win.width or lx + lw.win.width <= sx, "L1 the window opens beside the settings window, not over it")
    check(lw.win.opaque == true and bodyAlpha(lw.win) == 1, "L1 the author list window body is opaque too")
    search("  GUN ")
    checkEq(keys(), "BigGun99,Gunner07,Gunner27,gunslinger", "L2 search matches any part of the name, ignoring case and spaces")
    checkEq(e.Core.remoteListWindow().meta, getText("UI_MinidoracatMiniMap_RemoteListCount", "27", "4", "1"),
        "L2 the count line follows the search")
    checkEq(lw.showBtn.title, getText("UI_MinidoracatMiniMap_RemoteShowThese", "4"), "L2 the bottom buttons name the count")
    search("小明")
    checkEq(keys(), "小明不在家,我是小明", "L3 Chinese names match too")
    search("gun")
    lw.only:forceClick()
    checkEq(keys(), "Gunner27", "L4 hidden only keeps the hidden authors among the matches")
    lw.only:forceClick()
    -- 整列點一下＝切換（滑鼠、Enter、手把 A 都走 onSelect）
    local items = lw.list:getItems()
    lw.list.onSelect(lw.list, items[2], 2)
    checkEq(calls[#calls], "Gunner07-", "L5 clicking a shown row hides that author")
    items = lw.list:getItems()
    lw.list.onSelect(lw.list, items[3], 3)
    checkEq(calls[#calls], "Gunner27+", "L5 clicking a hidden row shows that author")
    -- 底部按鈕只作用在目前清單上的作者
    lw.hideBtn.onclick(lw.hideBtn.target, lw.hideBtn)
    checkEq(calls[#calls], "BigGun99,Gunner07,Gunner27,gunslinger-", "L6 hide these only touches the listed authors")
    check(hidden.p01 == nil and hidden["我是小明"] == nil, "L6 authors outside the search stay as they were")
    lw.showBtn.onclick(lw.showBtn.target, lw.showBtn)
    checkEq(calls[#calls], "BigGun99,Gunner07,Gunner27,gunslinger+", "L6 show these puts the same authors back")
    search("zzz")
    check(#lw.list:getItems() == 0 and not lw.showBtn:isEnabled() and not lw.hideBtn:isEnabled(),
        "L7 no match: empty list and both buttons disabled")
    checkEq(e.Core.remoteListWindow().meta, T("UI_MinidoracatMiniMap_RemoteListEmpty"), "L7 the count line says nothing matches")
    -- 開著時簽章一變（新分享、陣營進出、別處改了隱藏）就重整
    search("")
    authors[#authors + 1] = { key = "zed", label = "zed", count = 1 }
    for _ = 1, 30 do e.frame() end
    check(not keys():find("zed", 1, true), "L8 same signature: no refresh")
    listSig = "b"
    for _ = 1, 30 do e.frame() end
    check(keys():find("zed", 1, true) ~= nil, "L8 a changed signature refreshes the open list")
end

-- ── RD 自訂道路分類（設計稿 minimap-road-style-1023）：欄位與預設照契約、ESC 頁同一份、「玩家與導航」不再有那一列、
--    分類開關＝兩格、重設、搜尋、分享的路只在多人、預覽交給 Core.drawRoadsPreview（缺＝留空不拋錯） ──
do
    local CONTRACT = {
        { id = "CustomRoadNames", kind = "tick", default = true, label = "UI_MinidoracatMiniMap_RoadNames" },
        { id = "CustomRoadReceived", kind = "tick", default = true, label = "UI_MinidoracatMiniMap_RoadReceived" },
        { id = "CustomRoadDisabled", kind = "tick", default = true, label = "UI_MinidoracatMiniMap_RoadDisabled" },
        { id = "CustomRoadStyle", kind = "combo", default = 1, label = "UI_MinidoracatMiniMap_RoadStyle",
            items = { "UI_MinidoracatMiniMap_RoadStyle_Band", "UI_MinidoracatMiniMap_RoadStyle_Corridor",
                "UI_MinidoracatMiniMap_RoadStyle_Line" } },
        { id = "CustomRoadAlpha", kind = "slider", default = 85, min = 30, max = 100, step = 5, text = "85%",
            label = "UI_MinidoracatMiniMap_RoadAlpha" },
        { id = "CustomRoadMinWidth", kind = "slider", default = 3, min = 1, max = 6, step = 1, text = "3px",
            label = "UI_MinidoracatMiniMap_RoadMinWidth" },
    }
    local main = assert(H.readFile((H.SETTINGS:gsub("_Settings%.lua$", ".lua"))))
    local function searchHit(e, st, labelKey, id)
        st.search._entry:setText(T(labelKey))
        st.search:prerender()
        e.frame()
        local hit = findControl(e, function(el) return el._hit and el._hit.entry and el._hit.entry.id == id end)
        st.search._entry:setText("")
        st.search:prerender()
        e.frame()
        return hit ~= nil
    end
    local e = H.load{ mp = true }
    e.boot()
    local st = e.open(0)
    st.selectSection("roads")
    -- RD1 每個鍵：型別、預設、有翻譯的標籤；ESC 頁（主檔 ModOptions 註冊）同 id、同標籤、同預設
    for _, c in ipairs(CONTRACT) do
        local el = e.byKey(c.id)
        local en = el and el._entry
        check(en ~= nil and en.default == c.default and en.label == c.label and getTextOrNull(c.label) ~= nil,
            "RD1 roads category has " .. c.id .. " (default, translated label)")
        if c.kind == "tick" then
            checkEq(e.type(el), "MinidoracatUICheckbox", "RD1 " .. c.id .. " is a checkbox")
            check(el and el.tooltip == getTextOrNull(c.label .. "_tooltip") and el.tooltip ~= nil,
                "RD1 " .. c.id .. " has its tooltip")
            local label, def = main:match('addTickBox%("' .. c.id .. '", "([%w_]+)", (%a+)')
            check(label == c.label and def == tostring(c.default), "RD1 ESC tick " .. c.id .. " has the same label and default")
        elseif c.kind == "combo" then
            checkEq(e.type(el), "MinidoracatUIDropdown", "RD1 " .. c.id .. " is a dropdown")
            check(en and table.concat(en.items, ",") == table.concat(c.items, ","), "RD1 style items are A/B/C")
            local block = main:match('addComboBox%("' .. c.id .. '", "' .. c.label .. '".-\n(.-)\n%s*modOptions:')
            local items, defIdx = {}, nil
            for key, on in (block or ""):gmatch('addItem%("([%w_]+)", (%a+)%)') do
                items[#items + 1] = key
                if on == "true" then defIdx = #items end
            end
            check(table.concat(items, ",") == table.concat(c.items, ",") and defIdx == c.default,
                "RD1 ESC combo " .. c.id .. " has the same items and default")
        else
            checkEq(e.type(el), "MinidoracatUISliderRow", "RD1 " .. c.id .. " is a slider")
            check(en and en.min == c.min and en.max == c.max and en.step == c.step, "RD1 " .. c.id .. " range and step")
            if el then el:prerender() end
            check(el and el._text and el._text:find(c.text, 1, true), "RD1 " .. c.id .. " reads " .. c.text
                .. " (" .. tostring(el and el._text) .. ")")
            local label, lo, hi, step, def = main:match('addSlider%("' .. c.id .. '", "([%w_]+)", (%d+), (%d+), (%d+), (%d+)')
            check(label == c.label and tonumber(lo) == c.min and tonumber(hi) == c.max and tonumber(step) == c.step
                and tonumber(def) == c.default, "RD1 ESC slider " .. c.id .. " has the same range and default")
        end
    end
    -- RD2 「顯示在」兩格在這裡；「玩家與導航」不再有（同一個選項只留一處）
    check(e.type(e.byKey("CustomRoads")) == "MinidoracatUIButton" and e.byKey("WMCustomRoads") ~= nil,
        "RD2 the Show on chips live in the roads category")
    st.selectSection("places")
    check(e.byKey("CustomRoads") == nil and e.byKey("WMCustomRoads") == nil,
        "RD2 players and navigation no longer has a custom roads row")
    -- RD3 分類開關＝兩格合計：關＝兩格都清、開＝兩格都回開
    navRow(st.nav, "roads").switch.set(false)
    check(e.values.CustomRoads == false and e.values.WMCustomRoads == false, "RD3 master off clears both maps")
    navRow(st.nav, "roads").switch.set(true)
    check(e.values.CustomRoads == true and e.values.WMCustomRoads == true, "RD3 master on restores both maps")
    -- RD4 重設此分類：六個鍵與兩格回預設
    e.values.CustomRoads, e.values.WMCustomRoads = false, false
    e.values.CustomRoadNames, e.values.CustomRoadReceived, e.values.CustomRoadDisabled = false, false, false
    e.values.CustomRoadStyle, e.values.CustomRoadAlpha, e.values.CustomRoadMinWidth = 3, 40, 6
    st.selectSection("roads")
    local reset = findControl(e, function(el)
        return el._sec and el._sec.id == "roads" and el.title == T("UI_MinidoracatMiniMap_StudioResetCategory") end)
    reset.onclick(reset.target, reset)
    for _, c in ipairs(CONTRACT) do checkEq(e.values[c.id], c.default, "RD4 reset restores " .. c.id) end
    check(e.values.CustomRoads == true and e.values.WMCustomRoads == true, "RD4 reset restores both Show on cells")
    -- RD5 搜尋索引走同一份欄位
    check(searchHit(e, st, "UI_MinidoracatMiniMap_RoadMinWidth", "CustomRoadMinWidth"), "RD5 search finds the minimum width")
    check(searchHit(e, st, "UI_MinidoracatMiniMap_RoadReceived", "CustomRoadReceived"),
        "RD5 multiplayer search finds the shared-roads tick")
    -- RD6 預覽只呼叫 Core.drawRoadsPreview（預覽元件＋內框矩形）；缺＝留空不拋錯。兩倍高：左三種路面、右兩條
    st.selectSection("places")
    local placesH = typed(e, "MinidoracatUIPreview")[1].height
    local calls = {}
    e.Core.drawRoadsPreview = function(el, x, y, w, h) calls[#calls + 1] = { el = el, w = w, h = h } end
    st.selectSection("roads")
    local pv = typed(e, "MinidoracatUIPreview")[1]
    pv:prerender()
    check(#calls == 1 and calls[1].el == pv and calls[1].w > 0 and calls[1].h > 0 and not pv._failed,
        "RD6 roads preview draws through Core.drawRoadsPreview")
    checkEq(pv.height, placesH * 2, "RD6 roads preview is twice as tall as the others")
    e.Core.drawRoadsPreview = nil
    pv:prerender()
    check(not pv._failed, "RD6 no Core.drawRoadsPreview = empty preview, no error")
    -- RD7 單機：分享的路不列，搜尋也找不到
    local sp = H.load{}
    sp.boot()
    local sst = sp.open(0)
    sst.selectSection("roads")
    check(sp.byKey("CustomRoadReceived") == nil and sp.byKey("CustomRoadNames") ~= nil,
        "RD7 single player hides the shared-roads tick")
    check(not searchHit(sp, sst, "UI_MinidoracatMiniMap_RoadReceived", "CustomRoadReceived"),
        "RD7 single player search skips it too")
    -- RD8 自訂道路分類只管顯示：翻設定找道路的人要在這裡看到怎麼建立（設計稿 minimap-roads-entry-1025 主張 2）
    check(textShown(sp, T("UI_MinidoracatMiniMap_RoadHow")), "RD8 roads category says how to add a road")
end

-- ── NP 殭屍點裡的 NPC：每個登記的 NPC MOD 一個顏色列（OnGameBoot 依登記追加）、說明行、預覽、閘門、重設 ──────
do
    local e = H.load{}
    local api = e.API
    checkEq(api.npcApiVersion, 1, "NP1 npcApiVersion is 1")
    check(api.registerNpcTag("Compat", "bandits", "Bandits", "Bandit") == true
        and api.registerNpcTag("Compat", "alife", "A-Life", "ALifeActor") == true, "NP1 two tags register before boot")
    e.boot()
    local reg = table.concat(e.registered, ",")
    check(reg:find("NpcDotTint", 1, true) == nil, "NP2 the NPC tick is a static main-file option, not boot-appended")
    check(reg:find("NpcDotColor_bandits,NpcDotColor_alife", 1, true) ~= nil,
        "NP2 OnGameBoot appends one ESC colour option per tag in registration order (" .. reg .. ")")
    -- ESC 頁的預設色是 addItem 的選取旗標（遊戲裡沒有存值時就是它），不是設定視窗的 entry.default
    checkEq(e.comboDefaults.NpcDotColor_bandits, 4, "NP2 ESC option of the first tag preselects sky blue (4)")
    checkEq(e.comboDefaults.NpcDotColor_alife, 2, "NP2 ESC option of the second tag preselects green (2)")
    -- NP3 開機後才登記：沒有選項、log 一次，預設色照樣排第 3 個（紫紅）
    local printed = #e.printed
    check(api.registerNpcTag("Late", "late", "Late", "LateVar") == true, "NP3 a tag registered after boot still registers")
    checkEq(#e.printed, printed + 1, "NP3 late registration logs once")
    check(e.printed[#e.printed]:find("after OnGameBoot", 1, true) ~= nil, "NP3 the log says it has no option")
    check(table.concat(e.registered, ","):find("NpcDotColor_late", 1, true) == nil, "NP3 no ESC option for the late tag")
    local st = e.open(0)
    st.selectSection("zombie")
    local dd = e.byKey("NpcDotColor_bandits")
    checkEq(e.type(dd), "MinidoracatUIDropdown", "NP4 the bandits colour row is a dropdown")
    check(textShown(e, getText("UI_MinidoracatMiniMap_NpcDotColorOf", "Bandits")), "NP4 row label is '<mod> dot colour'")
    checkEq(dd and dd:getSelected(), 4, "NP4 first tag defaults to sky blue (palette 4)")
    checkEq(e.byKey("NpcDotColor_alife") and e.byKey("NpcDotColor_alife"):getSelected(), 2,
        "NP4 second tag defaults to green (palette 2)")
    check(e.byKey("NpcDotColor_late") == nil, "NP4 the late tag has no row")
    local order = {}
    for _, el in ipairs(e.studio().controls) do
        if e.type(el) == "MinidoracatUIDropdown" and el._findKey then order[#order + 1] = el._findKey end
    end
    checkEq(table.concat(order, ","), "ZombieDotColor,NpcDotColor_bandits,NpcDotColor_alife,ZombieDotMax",
        "NP5 NPC colour rows sit right after the zombie colour")
    check(textShown(e, getText("UI_MinidoracatMiniMap_NpcTagsFound", "Bandits, A-Life, Late")),
        "NP6 the note lists every registered NPC mod (late one included)")
    check(not textShown(e, T("UI_MinidoracatMiniMap_NpcTagsNone")), "NP6 no compat-pack hint once something is registered")
    -- NP7 預覽：每個 tag 一顆（天藍、綠、紫紅），其餘殭屍色
    local function zombiePreview()
        st.selectSection("zombie")
        local pv = typed(e, "MinidoracatUIPreview")[1]
        pv.draws = {}
        pv:prerender()
        local byColor = {}
        for _, d in ipairs(pv.draws) do
            if d.kind == "rect" and not (d[6] == 0 and d[7] == 0 and d[8] == 0) then
                local k = string.format("%.2f,%.2f,%.2f", d[6], d[7], d[8])
                byColor[k] = (byColor[k] or 0) + 1
            end
        end
        return byColor
    end
    local c = zombiePreview()
    check(c["0.45,0.80,1.00"] == 1 and c["0.47,0.88,0.37"] == 1 and c["0.86,0.52,0.70"] == 1
        and c["1.00,0.62,0.05"] == 6, "NP7 preview: one dot per tag in its colour, six zombie dots")
    e.values["NpcDotColor_bandits"] = 8
    c = zombiePreview()
    check(c["0.90,0.42,0.10"] == 1 and c["0.45,0.80,1.00"] == nil, "NP7 preview follows the per-tag colour option")
    e.values.NpcDotTint = false
    c = zombiePreview()
    checkEq(c["1.00,0.62,0.05"], 9, "NP8 tick off: all nine preview dots in zombie colour")
    e.values.NpcDotTint = nil
    e.gates.AllowNpcDotColor = false
    c = zombiePreview()
    checkEq(c["1.00,0.62,0.05"], 9, "NP8 server off: all nine preview dots in zombie colour")
    check(e.byKey("NpcDotColor_bandits"):isEnabled() == false and e.byKey("NpcDotTint")._enabled == false,
        "NP8 server off disables the NPC tick and colour rows")
    e.gates.AllowNpcDotColor = nil
    -- NP9 重設此分類：顏色列回各自的預設
    st.selectSection("zombie")
    local reset = findControl(e, function(el) return el._sec and el.title == T("UI_MinidoracatMiniMap_StudioResetCategory") end)
    reset.onclick(reset.target, reset)
    checkEq(e.values["NpcDotColor_bandits"], 4, "NP9 reset restores the tag's default colour")
end

-- ── CL 資源點分類的去過／已清空（2026-11-08 設計稿 cleared）：三個勾選＋門檻滑桿與說明行；分享只在多人列，
-- 伺服器沙盒 AllowClearedShare 關時停用並寫明原因；ESC 頁（主檔 ModOptions 註冊）同 id、同預設 ─────────────
do
    local main = assert(io.open("MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap.lua", "rb")):read("*a")
    local sp = H.load{}
    sp.boot()
    local sst = sp.open(0)
    sst.selectSection("poicat")
    local defaults = { PoiVisitedOnly = "false", PoiVisitMarks = "true", ClearedAuto = "true" }
    for id, def in pairs(defaults) do
        local el = sp.byKey(id)
        check(el ~= nil and tostring(el._entry.default) == def, "CL1 poicat shows " .. id .. " (default " .. def .. ")")
        check(main:find('addTickBox%("' .. id .. '", "UI_MinidoracatMiniMap_' .. id .. '", ' .. def) ~= nil,
            "CL1 ESC page registers " .. id .. " with the same default")
    end
    local pct = sp.byKey("ClearedAutoPct")
    check(pct ~= nil and pct._entry.min == 50 and pct._entry.max == 100 and pct._entry.default == 90,
        "CL2 threshold slider 50-100, default 90")
    check(main:find('addSlider%("ClearedAutoPct", "UI_MinidoracatMiniMap_ClearedAutoPct", 50, 100, 5, 90') ~= nil,
        "CL2 ESC page slider matches")
    check(sp.byKey("ClearedShare") == nil, "CL3 single player hides the share tick")
    check(textShown(sp, T("UI_MinidoracatMiniMap_ClearedHow")), "CL4 how-to note under resource points")
    local mp = H.load{ mp = true }
    mp.boot()
    local mst = mp.open(0)
    mst.selectSection("poicat")
    check(mp.byKey("ClearedShare") ~= nil and mp.byKey("ClearedShare")._enabled == true
        and not textShown(mp, T("UI_MinidoracatMiniMap_ClearedShareOff")), "CL5 multiplayer share tick usable")
    mp.gates.AllowClearedShare = false
    mst.selectSection("base")
    mst.selectSection("poicat")
    check(mp.byKey("ClearedShare")._enabled == false, "CL6 server sandbox off disables the share tick")
    check(textShown(mp, T("UI_MinidoracatMiniMap_ClearedShareOff")), "CL6 and says why")
    check(mp.byKey("ClearedAuto")._enabled == true, "CL6 other cleared ticks are not gated")
    mp.gates.AllowClearedShare = nil
    check(not textShown(mp, T("UI_MinidoracatMiniMap_ClearedWhy_identity")), "CL7 main seat: no identity note")
    check(not textShown(mp, T("UI_MinidoracatMiniMap_ClearedServerReadOnly")), "CL8 server copy fine: no read-only note")
    MinidoracatMiniMapCore.clearedShareProblem = function(pn)
        return pn == 0 and "UI_MinidoracatMiniMap_ClearedServerReadOnly" or nil
    end
    mst.selectSection("base")
    mst.selectSection("poicat")
    check(textShown(mp, T("UI_MinidoracatMiniMap_ClearedServerReadOnly")), "CL8 server copy read-only: says uploads stopped")
    MinidoracatMiniMapCore.clearedShareProblem = nil
    local m1 = mp.open(1)
    m1.selectSection("poicat")
    check(textShown(mp, T("UI_MinidoracatMiniMap_ClearedWhy_identity")),
        "CL7 split-screen seat: says it cannot share and receives nothing")
end

-- ── UX 2026-12-12 重新設計：資源點四段＋類別四組、停用原因、搜尋不標選取、被關分類的搜尋結果 ─────────
do
    local ux = H.load{}
    ux.boot()
    local us = ux.open(0)
    local blockKeys = { "UI_MinidoracatMiniMap_PoiBlockMethod", "UI_MinidoracatMiniMap_PoiBlockCats",
        "UI_MinidoracatMiniMap_PoiBlockVisited", "UI_MinidoracatMiniMap_PoiBlockSize" }
    local groupKeys = { "UI_MinidoracatMiniMap_PoiGroupSupply", "UI_MinidoracatMiniMap_PoiGroupMedArms",
        "UI_MinidoracatMiniMap_PoiGroupTools", "UI_MinidoracatMiniMap_PoiGroupOther" }
    local wantBlock = { PoiSource = 1, PoiBlocks = 1, PoiWholeBuilding = 1, PoiColorIcons = 1,
        PoiVisitMarks = 3, PoiVisitedOnly = 3, ClearedAuto = 3, ClearedAutoPct = 3,
        PoiIconSize = 4, PoiIconAlpha = 4, ClientPoiDisplayDistance = 4 }
    local wantGroup = { grocery = 1, retail = 1, food = 1, farm = 1, gas = 1,
        medical = 2, pharmacy = 2, police = 2, gunstore = 2, military = 2, fire = 2,
        tools = 3, outdoor = 3, industry = 3, storage = 3, electronics = 3,
        books = 4, school = 4, church = 4, prison = 4 }
    -- 照畫面順序：每個控制項歸到它上面最近的段標題／組名
    local function scan()
        local block, group, keyBlock, catGroup, catCount, title = 0, 0, {}, {}, {}, nil
        for _, el in ipairs(ux.studio().controls) do
            local line = ux.type(el) == SETTINGS_TEXT and el._lines and el._lines[1]
            if line then
                for b = 1, 4 do
                    if line:find(T(blockKeys[b]), 1, true) == 1 then
                        block, group = b, 0
                        if b == 2 then title = el end
                    end
                end
                for g = 1, 4 do if line == T(groupKeys[g]) then group = g end end
            end
            local k = el._findKey
            if type(k) == "string" then
                if wantBlock[k] then keyBlock[k] = keyBlock[k] and -1 or block end
                local cat = k:match("^Cat:(.+)$")
                if cat then
                    catGroup[cat] = group
                    catCount[cat] = (catCount[cat] or 0) + 1
                    check(block == 2, "UX1 chip " .. cat .. " sits in the categories block")
                end
            end
        end
        return keyBlock, catGroup, catCount, title
    end
    us.selectSection("poicat")
    local keyBlock, catGroup, catCount, title = scan()
    for k, b in pairs(wantBlock) do checkEq(keyBlock[k], b, "UX1 " .. k .. " in block " .. b) end
    for k, g in pairs(wantGroup) do
        check(catCount[k] == 1 and catGroup[k] == g, "UX1 Cat:" .. k .. " shown once in group " .. g)
    end
    for k in pairs(catCount) do check(wantGroup[k] ~= nil, "UX1 no unexpected chip " .. k) end
    check(ux.controls(function(el) return el._findKey == "Cat:s" end)[1] == nil, "UX1 no trailing all/none row")
    local all = byLabel(ux, T("UI_MinidoracatMiniMap_SelectAll"))
    local none = byLabel(ux, T("UI_MinidoracatMiniMap_SelectNone"))
    check(all and none and title and all.y == none.y and title.y >= all.y and title.y < all.y + all.height
        and all.x < none.x, "UX1 select all / none sit on the categories title row, all first")
    local n = title and tonumber(title._lines[1]:match("%((%d+) / 20%)$"))
    check(n ~= nil, "UX1 categories title carries the on / total count")
    local food = ux.byKey("Cat:food")
    local wasOn = food:isActive()
    food.onclick(food.target, food)
    checkEq(tonumber(title._lines[1]:match("%((%d+) / 20%)$")), n + (wasOn and -1 or 1), "UX1 chip click updates the count in place")
    food.onclick(food.target, food)
    check(textShown(ux, getText("UI_MinidoracatMiniMap_StudioShownOn", T("UI_MinidoracatMiniMap_StudioShownBoth"))),
        "UX1 shown-on line: both maps")
    local cell = ux.byKey("WMPoiIcons")
    cell.onclick(cell.target, cell)
    check(textShown(ux, getText("UI_MinidoracatMiniMap_StudioShownOn", T("UI_MinidoracatMiniMap_MapMini"))),
        "UX1 shown-on line follows the Show on chips in place")
    cell.onclick(cell.target, cell)
    check(typed(ux, "MinidoracatUIPreview")[1] ~= nil, "UX1 resources page keeps its preview")
    -- 新類別（不在任何組）落在最後一組
    local cats = MinidoracatMiniMapPOICategories
    cats.ORDER[#cats.ORDER + 1] = "zzextra"
    cats.CATEGORIES.zzextra = { nameKey = "UI_ZZExtra", color = { 1, 1, 1 } }
    us.selectSection("base")
    us.selectSection("poicat")
    local _, g2, c2 = scan()
    check(c2.zzextra == 1 and g2.zzextra == 4, "UX1 an unlisted category lands in the last group")
    cats.ORDER[#cats.ORDER] = nil
    cats.CATEGORIES.zzextra = nil

    -- UX2 停用原因：與 settingsEntryEnabled 同一份判定，nil＝可操作
    local why, en = ux.Core.settingsEntryDisabledKey, ux.Core.settingsEntryEnabled
    local poiSource = ux.Core.poiSource
    ux.Core.poiSource = function() return "rooms", false end
    checkEq(why({ minimapOnly = true }, 0), "UI_MinidoracatMiniMap_PoiWholeBuildingRooms", "UX2 rooms mode: whole-building reason")
    us.selectSection("base")
    us.selectSection("poicat")
    check(ux.byKey("PoiWholeBuilding")._enabled == false
        and textShown(ux, T("UI_MinidoracatMiniMap_PoiWholeBuildingRooms")), "UX2 rooms mode: row disabled with its reason")
    ux.Core.poiSource = poiSource
    ux.gates.AllowNpcDotColor = false
    checkEq(why({ gate = "AllowNpcDotColor" }, 0), "UI_MinidoracatMiniMap_ServerDisabled", "UX2 entry gate: ServerDisabled")
    ux.gates.AllowNpcDotColor = nil
    checkEq(why({ gate = "AllowNpcDotColor" }, 0), nil, "UX2 usable entry: nil")
    ux.livestockMode = 4
    checkEq(why({ livestock = true }, 0), "UI_MinidoracatMiniMap_LivestockHiddenBySandbox", "UX2 livestock mode 4 reason")
    ux.livestockMode = 1
    ux.gates.AllowZombieDots = false
    checkEq(why({}, 0, { gate = "AllowZombieDots" }), "UI_MinidoracatMiniMap_ServerDisabled", "UX2 section gate counts when sec is passed")
    checkEq(why({}, 0), nil, "UX2 section gate ignored without sec")
    ux.gates.AllowZombieDots = nil
    local mismatch = {}
    for _, id in ipairs(ux.studio().sections) do
        us.selectSection(id)
        for _, el in ipairs(ux.studio().controls) do
            local e = el._entry
            if type(e) == "table" and e.id and en(e, 0) ~= (why(e, 0) == nil) then mismatch[#mismatch + 1] = e.id end
        end
    end
    checkEq(table.concat(mismatch, ","), "", "UX2 settingsEntryEnabled == (disabledKey == nil) for every row")

    -- UX3 搜尋結果不屬於任何分類：導覽列不標選取；清掉搜尋字回到原分類
    us.selectSection("poicat")
    us.search._entry:setText("CHUNK")
    us.search:prerender()
    ux.frame()
    checkEq(us.nav:getSelected(), nil, "UX3 search results: no nav row selected")
    -- UX5 熱度有自己的沙盒閘：只關殭屍點時搜尋結果仍可用；關了熱度自己的閘才停用並寫 ServerDisabled
    us.search._entry:setText(T("UI_MinidoracatMiniMap_ZombieIntensity"))
    us.search:prerender()
    local function heatBox()
        return findControl(ux, function(el) return el._hit and el._hit.entry and el._hit.entry.id == "ZombieIntensity" end)
    end
    ux.gates.AllowZombieDots = false
    ux.frame()
    local box = heatBox()
    check(box and box._enabled ~= false, "UX5 heat map search result stays usable when only zombie dots are locked")
    -- 測試的假閘不動 policy revision（遊戲裡改沙盒會動），清掉搜尋再搜一次讓結果重建
    us.search._entry:setText("")
    us.search:prerender()
    ux.frame()
    ux.gates.AllowZombieIntensity = false
    us.search._entry:setText(T("UI_MinidoracatMiniMap_ZombieIntensity"))
    us.search:prerender()
    ux.frame()
    box = heatBox()
    check(box and box._enabled == false and box.label:find(T("UI_MinidoracatMiniMap_ServerDisabled"), 1, true),
        "UX5 heat map search result is disabled with the server note when its own gate is off")
    ux.gates.AllowZombieDots, ux.gates.AllowZombieIntensity = nil, nil
    us.search._entry:setText("")
    us.search:prerender()
    ux.frame()
    checkEq(us.nav:getSelected(), "poicat", "UX3 clearing the search returns to the category")
end

-- ── CM 清爽模式分類（設計稿 minimap-quickmap-1214）：視窗之後、效能之前；啟用＝本座位暫時開關（不落盤）、快捷鍵、
--    空清單提示、收藏點三擇＋九開關、重設；開著時受影響分類寫 CleanMasked，控制項照常可改、不動一般設定 ─────
do
    local e = H.load{}
    local sec = e.Core.cleanSection
    e.boot()
    local st = e.open(0)
    local function masked() return textShown(e, T("UI_MinidoracatMiniMap_CleanMasked")) end
    local function enableBox() return e.byKey("CleanEnable") end
    -- CM1 視窗與操作組：視窗 → 清爽模式 → 效能；本 MOD 貼圖；沒有導覽開關（暫時開關不是設定值）
    checkEq(table.concat(st.sections, ","),
        "base,places,roads,sketch,poicat,tint,parking,pumps,zombie,animals,vehicles,safehouse,window,clean,perf",
        "CM1 clean sits between window and perf")
    local row = navRow(st.nav, "clean")
    check(row and type(row.icon) == "table" and row.icon.path == "media/ui/minimap_clean.png" and row.switch == nil,
        "CM1 nav row uses the clean texture and has no switch")
    -- CM2 頁面：標題 → 啟用 → 快捷鍵 → 小標題 → 收藏點 → 九個開關 → 說明 → 重設
    st.selectSection("clean")
    local order = {}
    for _, el in ipairs(e.studio().controls) do
        local line = el._lines and table.concat(el._lines)
        if el._findKey == "CleanEnable" then order[#order + 1] = "enable"
        elseif el._findKey == "CleanPins" then order[#order + 1] = "pins"
        elseif type(el._findKey) == "string" and el._findKey:find("^Clean") then order[#order + 1] = "tick"
        elseif el._sec and e.type(el) == "MinidoracatUIButton" then order[#order + 1] = "reset"
        elseif line == getText("UI_MinidoracatMiniMap_CleanKey", ",") then order[#order + 1] = "key"
        elseif line == T("UI_MinidoracatMiniMap_CleanHide") then order[#order + 1] = "hide"
        elseif line and line:gsub("%s", "") == T("UI_MinidoracatMiniMap_CleanNote"):gsub("%s", "") then
            order[#order + 1] = "note" end
    end
    checkEq(table.concat(order, ","), "enable,key,hide,pins,tick,tick,tick,tick,tick,tick,tick,tick,tick,note,reset",
        "CM2 clean page order")
    checkEq(e.byKey("CleanPins"):getSelected(), 1, "CM2 pins default = hide pins and names")
    local defaults = {}
    for _, t in ipairs(sec.ticks) do defaults[#defaults + 1] = t.id .. "=" .. tostring(e.byKey(t.id).checked) end
    checkEq(table.concat(defaults, ","), "CleanPoi=true,CleanTint=true,CleanParking=true,CleanPumps=true,CleanSketch=false,"
        .. "CleanZones=false,CleanMarkers=false,CleanScan=false,CleanZombie=false", "CM2 tick defaults")
    check(enableBox().checked == false and enableBox()._enabled ~= false, "CM2 enable box off and usable")
    check(not textShown(e, T("UI_MinidoracatMiniMap_CleanEmpty")), "CM2 no empty hint with default list")
    -- CM3 啟用：只呼叫 toggleClean，不寫 ModOptions、不存檔、不 apply；重建後勾選讀回實際狀態
    local before = {}
    for k, v in pairs(e.values) do before[k] = v end
    local saves, applies = e.saves, e.applies
    enableBox():forceClick()
    e.frame()
    check(e.Core.cleanOn(0) and enableBox().checked == true, "CM3 enable toggles the seat on")
    check(e.saves == saves and e.applies == applies, "CM3 seat toggle neither saves nor applies")
    local changed = {}
    for k, v in pairs(e.values) do if before[k] ~= v then changed[#changed + 1] = k end end
    for k in pairs(before) do if e.values[k] == nil then changed[#changed + 1] = k end end
    checkEq(table.concat(changed, ","), "", "CM3 seat toggle writes no ModOptions value")
    -- CM4 暫藏中：受影響分類在「顯示在」列下寫 CleanMasked；值不動、控制項可改，改了照常寫
    local want = { poicat = true, tint = true, parking = true, pumps = true, places = true }
    for _, id in ipairs(e.studio().sections) do
        st.selectSection(id)
        checkEq(masked(), want[id] == true, "CM4 masked note on " .. id)
    end
    for k, v in pairs(e.values) do if before[k] ~= v then changed[#changed + 1] = k end end
    checkEq(table.concat(changed, ","), "", "CM4 browsing masked pages writes nothing")
    e.values.CleanSketch, e.values.CleanScan = true, true
    e.Core.cleanApply()
    for _, id in ipairs({ "sketch", "animals", "vehicles" }) do
        st.selectSection(id)
        check(masked(), "CM4 custom mask note on " .. id)
    end
    e.values.CleanSketch, e.values.CleanScan = false, false
    e.Core.cleanApply()
    st.selectSection("parking")
    -- 「顯示在」第一格（小地圖）
    local cell = e.controls(function(el) return el._entry and e.type(el) == "MinidoracatUIButton"
        and el._findKey == el._entry.id end)[1]
    check(cell and enabledOf(cell) ~= false, "CM4 masked page controls stay usable")
    local wasActive = cell:isActive()
    cell.onclick(cell.target, cell)
    checkEq(e.values[cell._entry.id], not wasActive, "CM4 editing a masked layer writes its own option")
    cell.onclick(cell.target, cell)
    checkEq(e.values[cell._entry.id], wasActive, "CM4 and back")
    -- 收藏點只藏名稱仍算暫藏；照平常顯示＝不寫；殭屍點加入清單＝殭屍分類也寫
    st.selectSection("clean")
    e.byKey("CleanPins"):setSelected(2)
    e.byKey("CleanZombie"):forceClick()
    checkEq(e.values.CleanPins, 2, "CM4 pins dropdown writes its option")
    check(e.values.CleanZombie == true and e.applies > applies, "CM4 tick writes and applies")
    st.selectSection("places")
    check(masked(), "CM4 names-only pins still masks places")
    st.selectSection("zombie")
    check(masked(), "CM4 zombie dots join the list")
    st.selectSection("clean")
    e.byKey("CleanPins"):setSelected(3)
    st.selectSection("places")
    check(not masked(), "CM4 pins kept: places not masked")
    -- CM5 關掉：受影響分類不再寫
    st.selectSection("clean")
    enableBox():forceClick()
    e.frame()
    check(not e.Core.cleanOn(0) and enableBox().checked == false, "CM5 enable box turns the seat off")
    st.selectSection("poicat")
    check(not masked(), "CM5 seat off: no masked note")
    -- CM6 空清單：開著時清空＝主檔 apply 關閉；勾選停用並寫提示，按了也不會開
    st.selectSection("clean")
    enableBox():forceClick()
    e.frame()
    check(e.Core.cleanOn(0), "CM6 seat on again")
    for _, id in ipairs({ "CleanPoi", "CleanTint", "CleanParking", "CleanPumps", "CleanZombie" }) do
        e.byKey(id):forceClick()
        e.frame()
    end
    check(not e.Core.cleanOn(0) and enableBox().checked == false, "CM6 emptying the list turns the seat off")
    check(enableBox()._enabled == false and textShown(e, T("UI_MinidoracatMiniMap_CleanEmpty")),
        "CM6 empty list: enable box disabled with the hint")
    -- CM7 重設此分類：清單回預設、apply 一次；本座位開關與其他分類的設定不動
    e.values.PoiIconSize, e.values.ZombieDots = 30, true
    local reset = e.controls(function(el) return el._sec == sec and e.type(el) == "MinidoracatUIButton" end)[1]
    applies = e.applies
    reset.onclick(reset.target, reset)
    e.frame()
    check(e.values.CleanPins == 1 and e.values.CleanPoi == true and e.values.CleanParking == true
        and e.values.CleanPumps == true and e.values.CleanZombie == false, "CM7 reset restores the list defaults")
    check(e.applies == applies + 1, "CM7 reset applies once")
    check(e.values.PoiIconSize == 30 and e.values.ZombieDots == true, "CM7 reset leaves other categories alone")
    check(not e.Core.cleanOn(0) and enableBox()._enabled ~= false
        and not textShown(e, T("UI_MinidoracatMiniMap_CleanEmpty")), "CM7 reset does not touch the seat toggle")
    -- CM8 快捷鍵（占用／未綁定由模組組字）：ESC 套用後重建讀新字
    e.keyName = getText("UI_MinidoracatMiniMap_CleanTaken", ",")
    e.Core.modOptions:apply()
    e.frame()
    check(textShown(e, getText("UI_MinidoracatMiniMap_CleanKey", e.keyName)), "CM8 key line follows the binding text")
    -- CM9 鍵位／眼睛在別處切換（主檔通知 settingsAfterApply）：頁面跟上
    e.Core.toggleClean(0)
    e.frame()
    check(enableBox().checked == true, "CM9 outside toggle refreshes the enable box")
    e.Core.toggleClean(0)
    e.frame()
    -- CM10 搜尋：清單開關是可切的勾選；啟用只給跳轉
    st.search._entry:setText(T("UI_MinidoracatMiniMap_CleanSketch"))
    st.search:prerender()
    e.frame()
    local hit = findControl(e, function(el) return el._hit and el._hit.entry and el._hit.entry.id == "CleanSketch" end)
    check(hit and e.type(hit) == "MinidoracatUICheckbox", "CM10 list tick is a search checkbox")
    hit:forceClick()
    checkEq(e.values.CleanSketch, true, "CM10 search checkbox writes the list option")
    st.search._entry:setText(T("UI_MinidoracatMiniMap_CleanEnable"))
    st.search:prerender()
    e.frame()
    hit = findControl(e, function(el) return el._hit and el._hit.key == "CleanEnable" end)
    check(hit and hit._hit.kind == "navigate", "CM10 enable is a navigate result")
    hit.onclick(hit.target, hit)
    e.frame()
    checkEq(e.studio().selected, "clean", "CM10 enable result jumps to the clean page")
    check(not e.Core.cleanOn(0), "CM10 jumping does not toggle the seat")
end
-- CM11 窄 viewport＋大字＋長字串：每個控制項都在內容寬內、上下不重疊，內容高蓋到最後一項（可捲動）
do
    local e = H.load{}
    e.viewports[0] = { 0, 0, 520, 1000 }
    e.boot()
    e.keyName = string.rep("Ctrl+Shift+Comma ", 6) .. "(taken by Another Long Action Name)"
    local st = e.open(0)
    checkEq(e.studio().win._font, "Medium", "CM11 tall viewport uses the Medium font")
    st.selectSection("clean")
    st = e.studio()
    checkEq(st.pane, "narrow", "CM11 narrow single pane")
    local cw = st.inspector:contentWidth()
    local bad, bottom, els = {}, 0, st.controls
    for i, el in ipairs(els) do
        if el.x < 0 or el.x + el.width > cw then bad[#bad + 1] = tostring(el._findKey or e.labelOf(el)) end
        -- 同一列可並排（標籤＋下拉）；兩塊矩形真的相交才算擠在一起
        for j = 1, i - 1 do
            local o = els[j]
            if el.y < o.y + o.height and o.y < el.y + el.height and el.x < o.x + o.width and o.x < el.x + el.width then
                bad[#bad + 1] = "overlap:" .. tostring(el._findKey or e.labelOf(el)) .. "/" .. tostring(o._findKey or e.labelOf(o))
            end
        end
        bottom = math.max(bottom, el.y + el.height)
    end
    checkEq(table.concat(bad, ","), "", "CM11 clean controls fit the narrow lane without overlapping")
    check(textShown(e, getText("UI_MinidoracatMiniMap_CleanKey", e.keyName)), "CM11 long key text wraps instead of being cut")
    check(st.inspector:getScrollHeight() >= bottom, "CM11 scroll height covers the last control")
end

io.write(string.format("test_settings_studio: %d assertions, %d failures\n", assertions, failures))
if failures > 0 then os.exit(1) end
io.write("test_settings_studio: PASS (framework gate, four groups, zones/mappack, admin, gates, distance cap, "
    .. "search, toggle invariants, reset, previews, gamepad)\n")
