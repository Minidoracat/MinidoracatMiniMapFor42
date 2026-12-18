-- 小地圖按鈕列收納（Core.toolbarPlan／toolbarMenuItems／toolbarMenuRun／toolbarJoypadInsert）離線回歸測試。
-- 抽主檔標記區段離線跑（純函式）。核心不變量：關閉鈕永遠在、放不下時多一顆「更多」、
-- 顯示的按鈕不超出 inner 寬、每顆可收納的按鈕恰好在按鈕列或「更多」選單其中一處。
-- 用法：lua scripts/test_toolbar_plan.lua
local mainPath = arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap.lua"
local file = assert(io.open(mainPath, "rb"))
local source = file:read("*a"):gsub("\r\n", "\n")
file:close()
local body = assert(source:match("%-%- test:toolbar%-plan:start\n(.-)\n%-%- test:toolbar%-plan:end"),
    "missing toolbar-plan test block")
local Core = assert((loadstring or load)("local Core = {}\n" .. body .. "\nreturn Core", "toolbar-plan"))()

local assertions, failures = 0, 0
local function check(value, label)
    assertions = assertions + 1
    if not value then failures = failures + 1; print("FAIL " .. label) end
end

local SHORT = { button1 = "M", button2 = "-", button3 = "+", _minidoracatPerspBtn = "V",
    _minidoracatCenterBtn = "C", _minidoracatCopyBtn = "XY", _minidoracatSearchBtn = "S",
    _minidoracatHomeBtn = "H", _minidoracatSymbolBtn = "P", _minidoracatCleanBtn = "E", button4 = "G",
    _minidoracatMoreBtn = "...", button6 = "X" }
local function allButtons(noPersp)
    local has = {}
    for name in pairs(SHORT) do has[name] = true end
    if noPersp then has._minidoracatPerspBtn = nil end
    return has
end
local BORDER = 8 -- 主檔 CHROME_BORDER：inner 寬＝外框寬 − 2×8

-- 回畫面上由左到右的按鈕、選單項目、顯示顆數
local function layout(outerW, bw, has)
    local shown, more = Core.toolbarPlan(outerW - BORDER * 2, bw, has)
    local row, count = {}, 0
    for i = 1, #Core.TOOLBAR_ORDER do
        local name = Core.TOOLBAR_ORDER[i]
        if has[name] and (shown[name] or name == "button6" or (more and name == "_minidoracatMoreBtn")) then
            count = count + 1
            row[count] = SHORT[name]
        end
    end
    local items, n = Core.toolbarMenuItems(has, shown)
    local menu = {}
    for i = 1, n do menu[i] = SHORT[items[i][1]] end
    return table.concat(row, " "), table.concat(menu, " "), count, shown, more
end

-- 1x 字級（bw=25）：圖釘在回家右邊、10 格起才在列上，否則是「更多」第一項；放得下時眼睛在圖釘和齒輪之間，
-- 放不下時留在「更多」末項。
local has = allButtons()
local cases = {
    { 338, "M - + V C XY S H P E G X", "" }, -- 12 格：全部顯示
    { 311, "M - + C XY S H P G ... X", "V E" }, -- 11 格：收起視角與清爽模式
    { 288, "M - + C S H P G ... X", "XY V E" }, -- 10 格：圖釘出現，複製座標收進「更多」
    { 257, "M - + C S H G ... X", "P XY V E" }, -- 9 格：圖釘在「更多」第一項
    { 240, "M C S H G ... X", "P + - XY V E" }, -- 8 格只放得下「+」：放大、縮小成對收，空一格（不補圖釘）
    { 226, "M C S H G ... X", "P + - XY V E" },
    { 180, "M C S G ... X", "P + - H XY V E" },
    { 126, "M G ... X", "P + - C S H XY V E" },
}
for i = 1, #cases do
    local row, menu = layout(cases[i][1], 25, has)
    check(row == cases[i][2], "P" .. i .. " row at " .. cases[i][1] .. " px: " .. row)
    check(menu == cases[i][3], "P" .. i .. " menu at " .. cases[i][1] .. " px: " .. menu)
end

-- 視角鈕缺材質（不存在）：少一顆，311 px 就全部顯示；選單不列視角
local row, menu = layout(311, 25, allButtons(true))
check(row == "M - + C XY S H P E G X" and menu == "", "no perspective button: all shown at 311 px: " .. row)
row, menu = layout(126, 25, allButtons(true))
check(row == "M G ... X" and menu == "P + - C S H XY E", "no perspective button: menu omits it: " .. menu)

-- P8: 五個字級，從最小寬（4 格）到全顯寬逐像素：最小寬恰好 4 顆；顯示的不溢出；
-- 每顆可收納的按鈕恰好在按鈕列或選單其中一處；12 顆以 2px 間距放得下（fitW）起沒有「更多」。
for _, bw in ipairs({ 22, 25, 32, 39, 44 }) do
    local minW = 4 * bw + 26
    local fitW = 12 * bw + 11 * 2 + BORDER * 2
    local okFit, okOnce, okMin, okFull = true, true, true, true
    for w = minW, fitW + 40 do
        local _, _, count, shown, more = layout(w, bw, has)
        if count * bw + (count - 1) * 2 > w - BORDER * 2 then okFit = false end
        local items, n = Core.toolbarMenuItems(has, shown)
        local inMenu = {}
        for i = 1, n do inMenu[items[i][1]] = true end
        for i = 1, #Core.TOOLBAR_KEEP do
            local name = Core.TOOLBAR_KEEP[i]
            local menuable = false
            for j = 1, #Core.TOOLBAR_MENU do
                if Core.TOOLBAR_MENU[j][1] == name then menuable = true end
            end
            -- 世界地圖與設定不在選單表裡：4 格下限保證它們一定顯示
            if menuable and ((shown[name] and true or false) == (inMenu[name] and true or false)) then okOnce = false end
            if not menuable and not shown[name] then okOnce = false end
        end
        if w == minW and count ~= 4 then okMin = false end
        if w >= fitW and (more or count ~= 12) then okFull = false end
        if w < fitW and not more then okFull = false end
    end
    check(okFit, "P8 bw=" .. bw .. " shown buttons fit the inner width")
    check(okOnce, "P8 bw=" .. bw .. " every button is on the row or in the menu, never both or neither")
    check(okMin, "P8 bw=" .. bw .. " minimum width shows exactly 4 buttons")
    check(okFull, "P8 bw=" .. bw .. " the more button appears exactly when 12 buttons do not fit")
end

-- P12: 五個字級，恰好 k 格（inner＝k 鈕＋(k-1)×2px）時圖釘與成對縮放：8 格留空一格且不補圖釘、
-- 9 格圖釘是「更多」第一項、10 格圖釘上列而複製座標收起、11 格只收視角與清爽、12 格全顯
for _, bw in ipairs({ 22, 25, 32, 39, 44 }) do
    local function at(k) return layout(k * bw + (k - 1) * 2 + BORDER * 2, bw, has) end
    local _, menu8, count8, shown8 = at(8)
    check(count8 == 7 and not shown8._minidoracatSymbolBtn and not shown8.button3 and not shown8.button2
        and menu8:sub(1, 1) == "P", "P12 bw=" .. bw .. " 8 slots: zoom pair folded, slot left empty, pin stays in the menu")
    local _, menu9, count9, shown9 = at(9)
    check(count9 == 9 and shown9.button3 and shown9.button2 and not shown9._minidoracatSymbolBtn
        and menu9 == "P XY V E", "P12 bw=" .. bw .. " 9 slots: pin is the first menu item: " .. menu9)
    local row10, menu10, count10 = at(10)
    check(count10 == 10 and row10 == "M - + C S H P G ... X" and menu10 == "XY V E",
        "P12 bw=" .. bw .. " 10 slots: pin shown before copy: " .. row10)
    local row11, menu11 = at(11)
    check(row11 == "M - + C XY S H P G ... X" and menu11 == "V E", "P12 bw=" .. bw .. " 11 slots: " .. row11)
    local row12, menu12, _, _, more12 = at(12)
    check(row12 == "M - + V C XY S H P E G X" and menu12 == "" and not more12, "P12 bw=" .. bw .. " 12 slots: " .. row12)
    -- 最窄 4 格不因多一顆而增寬：下限仍是 4 鈕＋3 間距＋外框×2＋4（主檔 Core.toolbarMinWidth）
    local row4, menu4, count4 = at(4)
    check(count4 == 4 and row4 == "M G ... X" and menu4 == "P + - C S H XY V E",
        "P12 bw=" .. bw .. " 4 slots: pin heads the full menu: " .. menu4)
end

-- P13: 三張表不漏不重：排列與收納順序各列一次；除了世界地圖、設定外，每顆收納鈕在選單表恰好一項，
-- 選單表不列表外的鈕；排列表＝收納表＋「更多」＋關閉
local function counts(list, pick)
    local seen, dup = {}, false
    for i = 1, #list do
        local name = pick and list[i][1] or list[i]
        if seen[name] then dup = true end
        seen[name] = true
    end
    return seen, dup
end
local keepSet, keepDup = counts(Core.TOOLBAR_KEEP)
local orderSet, orderDup = counts(Core.TOOLBAR_ORDER)
local menuSet, menuDup = counts(Core.TOOLBAR_MENU, true)
check(not keepDup and not orderDup and not menuDup, "P13 no table lists a button twice")
local okSets = #Core.TOOLBAR_ORDER == #Core.TOOLBAR_KEEP + 2 and orderSet._minidoracatMoreBtn and orderSet.button6
for name in pairs(keepSet) do
    if not orderSet[name] then okSets = false end
    if (name == "button1" or name == "button4") == (menuSet[name] == true) then okSets = false end
end
for name in pairs(menuSet) do
    if not keepSet[name] then okSets = false end
end
for name in pairs(SHORT) do
    if not orderSet[name] then okSets = false end
end
check(okSets, "P13 order = keep + more + close; menu = keep minus world map and settings")
check(Core.TOOLBAR_MENU[1][1] == "_minidoracatSymbolBtn" and Core.TOOLBAR_MENU[1][2] == "IGUI_Map_MapSymbol"
    and not Core.TOOLBAR_MENU[1][3], "P13 the map symbol item is first, reuses the vanilla label, and closes the menu")

-- P14: 手把列：圖釘、眼睛插在設定前，「更多」在關閉前；方向鍵鄰居表每顆恰好一次（眼睛缺席也一樣）
local function joypad(withClean)
    local pad = {}
    for name in pairs(SHORT) do pad[name] = { name = SHORT[name] } end
    if not withClean then pad._minidoracatCleanBtn = nil end
    local line = { pad.button1, pad.button2, pad.button3, pad.button4, pad.button6 }
    pad.joypadButtonsY = { line }
    pad.allJoypadButtons = { pad.button1, pad.button2, pad.button3, pad.button4, pad.button6 }
    Core.toolbarJoypadInsert(pad)
    local names = {}
    for i = 1, #line do names[i] = line[i].name end
    local seen, okAll = {}, true
    for i = 1, #pad.allJoypadButtons do
        local b = pad.allJoypadButtons[i]
        if seen[b] then okAll = false end
        seen[b] = true
    end
    for i = 1, #line do
        if not seen[line[i]] then okAll = false end
    end
    return table.concat(names, " "), okAll and #pad.allJoypadButtons == #line
end
local padRow, padAll = joypad(true)
check(padRow == "M - + P E G ... X" and padAll, "P14 joypad row with clean mode: " .. padRow)
padRow, padAll = joypad(false)
check(padRow == "M - + P G ... X" and padAll, "P14 joypad row without clean mode: " .. padRow)

-- P9: 寬到連兩格都沒有也不報錯（下限擋在前面，這裡只防算出負數），關閉鈕仍在列上
local ok, row9 = pcall(layout, 30, 25, has)
check(ok and row9:sub(-1) == "X", "P9 fewer than two slots does not error and keeps the close button")

-- P10: 選單項執行按鈕自己的動作：放大／縮小用 repeatWhilePressedFunc，其餘用 onclick；again 重開選單
local calls, reopened = {}, nil
Core.toolbarOpenMore = function(mm, at) reopened = { mm, at } end
local mm = {}
local zoom = { target = mm, onclick = function() calls[#calls + 1] = "noop" end,
    repeatWhilePressedFunc = function(target, btn) calls[#calls + 1] = target == mm and btn and "zoom" or "bad" end }
local plain = { target = mm, onclick = function(target, btn) calls[#calls + 1] = target == mm and btn and "click" or "bad" end }
Core.toolbarMenuRun(mm, zoom, 2)
check(calls[1] == "zoom" and reopened and reopened[1] == mm and reopened[2] == 2,
    "P10 zoom item runs repeatWhilePressedFunc and reopens the menu on the same row")
reopened = nil
Core.toolbarMenuRun(mm, plain, nil)
check(calls[2] == "click" and reopened == nil, "P10 other items run onclick and leave the menu closed")

-- P11: 「更多」選單的位置。參數：鈕 x, y, 高；選單寬, 高；小地圖 x, 寬；viewport 左, 上, 右, 下
local function pos(...) local x, y = Core.toolbarMenuPos(...); return x .. "," .. y end
check(pos(100, 50, 22, 150, 200, 40, 114, 0, 0, 1280, 720) == "100,72", "P11 enough room below: under the button")
check(pos(1210, 50, 22, 150, 200, 1156, 114, 0, 0, 1280, 720) == "1130,72", "P11 below: pulled inside the right edge")
check(pos(1210, 610, 22, 150, 200, 1156, 114, 0, 0, 1280, 720) == "1006,432",
    "P11 no room below: left of the mini-map, bottom on the button row")
check(pos(64, 610, 22, 150, 200, 10, 114, 0, 0, 1280, 720) == "124,432", "P11 no room on the left: right of the mini-map")
check(pos(1210, 60, 22, 150, 200, 1156, 114, 0, 0, 1280, 100) == "1006,0", "P11 beside the map: kept below the top edge")
check(pos(64, 610, 22, 150, 200, 10, 114, 0, 0, 240, 720) == "64,410", "P11 no room on either side: above the button")
check(pos(704, 250, 22, 150, 200, 650, 114, 640, 0, 1280, 360) == "764,72",
    "P11 split screen: stays inside the right-hand player viewport")

print(string.format("toolbar plan: %d assertions, %d failures", assertions, failures))
os.exit(failures == 0 and 0 or 1)
