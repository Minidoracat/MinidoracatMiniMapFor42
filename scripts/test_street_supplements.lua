-- 真 runtime 模組聯測：addon 補充道路（作者沒放進 streets.xml 的路）掛進玩家地圖後，
-- 顯示譯名、搜尋原名／譯名、導航都讀同一份；作者資料一變（街道數不同）或檔案條數不符就整份不掛。
local root = arg[1] or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/"
local function javaList(items)
    return { size = function() return #items end, get = function(_, i) return items[i + 1] end }
end
local function copy(points)
    local out = {}; for i = 1, #points do out[i] = points[i] end; return out
end
local function same(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
end
local SUP_NAME = "Fixture Rd 01 (MiniMap)"
local SUP_LINE = { 100, 105, 200, 105 }
local SUP_FILE = "media/minimap/streets/fixture.xml"
local OWN_FILE = "media/maps/Fixture/streets.xml"
-- alternate：沒載 "Fixture Fix" 時整份取代預設的完整補線（01 同預設，02 只在完整檔）。
local ALT_FILE = "media/minimap/streets/fixture-standalone.xml"
local ALT_NAME = "Fixture Rd 02 (MiniMap)"
-- "Fixture Fix" 的作者街道：一條斜向捷徑，混進路網時到 (200,300) 的路線會變短。
local FIX_FILE = "media/maps/Fixture Fix/streets.xml"
local FIX_NAME = "Fix Hwy"
-- 42.21 WorldMapStreet：raw＝untranslated；getTranslatedText＝Translator.getText(raw)：UI_ 鍵查得到
-- 回譯文、否則原樣，debug translationPrefix 時加 "*"／"!"（Translator.java:480-503）。
-- clipToObscuredCells 以 getTranslatedText() 固化 split（WorldMapStreet.java:577-634）。
local translationPrefix, lookupText = false, function() return nil end
local function translatorText(text)
    local value = text:find("^UI_") and lookupText(text)
    if value then return (translationPrefix and "*" or "") .. value end
    return (translationPrefix and "!" or "") .. text
end
local function rawStreet(points, name, width)
    local st = { points = copy(points), name = name, width = width or 6 }
    function st:getNumPoints() return #self.points / 2 end
    function st:getPointX(i) return self.points[i * 2 + 1] end
    function st:getPointY(i) return self.points[i * 2 + 2] end
    function st:getWidth() return self.width end
    function st:getUntranslatedText() return self.name end
    function st:setUntranslatedText(name) self.name = name:match("^%s*$") and "" or name end
    function st:getTranslatedText() return translatorText(self.name) end
    function st:removePoint(i) table.remove(self.points, i * 2 + 2); table.remove(self.points, i * 2 + 1) end
    function st:setPoint(i, x, y) self.points[i * 2 + 1], self.points[i * 2 + 2] = x, y end
    function st:addPoint(x, y) self.points[#self.points + 1] = x; self.points[#self.points + 1] = y end
    function st:clipToObscuredCells()
        if #self.points == 4 and self.points[1] == self.points[3] and self.points[2] == self.points[4] then
            self.split = nil
        else self.split = { name = self:getTranslatedText(), points = copy(self.points) } end
    end
    st:clipToObscuredCells()
    return st
end
local function event()
    local fns = {}
    return { Add = function(fn) fns[#fns + 1] = fn end, fire = function() for _, fn in ipairs(fns) do fn() end end }
end

local function setup(lang, options)
    options = options or {}
    translationPrefix = options.translationPrefix == true
    local supStreet = rawStreet(SUP_LINE, SUP_NAME)
    local data = { [SUP_FILE] = (not options.noSupFile) and { supStreet } or nil }
    if options.alternate and not options.noAltFile then
        data[ALT_FILE] = { rawStreet(SUP_LINE, SUP_NAME), rawStreet({ 200, 105, 200, 300 }, ALT_NAME) }
    end
    if options.extraSupplementStreet then data[SUP_FILE][2] = rawStreet({ 100, 300, 200, 300 }, "Fixture Rd 02 (MiniMap)") end
    if options.fixFallback then data[FIX_FILE] = { rawStreet({ 100, 105, 200, 300 }, FIX_NAME) } end
    local ownStreet
    if options.ownStreets then
        -- 作者自己的街：index 0 與補充檔 index 0 撞號，驗補充道路不吃作者 XML 的修正
        ownStreet = rawStreet({ 100, 400, 200, 400 }, "Own St")
        data[OWN_FILE] = { ownStreet }
    end
    local visibleClears, scratchClears = 0, 0
    local function makeMap(scratch)
        local loaded, order, shown = {}, {}, {}
        local api = {
            addStreetData = function(_, path)
                if data[path] and not loaded[path] then
                    loaded[path] = data[path]; order[#order + 1] = data[path]
                    for _, st in ipairs(data[path]) do
                        if st.split then shown[#shown + 1] = { name = st.split.name, points = copy(st.split.points), file = path } end
                    end
                end
            end,
            getStreetDataCount = function() return #order end,
            getStreetDataByIndex = function(_, at) return order[at + 1] end,
            getStreetDataByRelativeFileName = function(_, path) return loaded[path] end,
            clearStreetData = function()
                if scratch then scratchClears = scratchClears + 1 else visibleClears = visibleClears + 1 end
            end,
        }
        local mapAPI = { getStreetsAPI = function() return api end }
        return { javaObject = { getAPIv3 = function() return mapAPI end }, mapAPI = mapAPI }, shown, api
    end
    local sup = {
        schemaVersion = 1, mapMod = "FixtureMod", mapDir = "Fixture", file = options.file or SUP_FILE,
        upstreamStreetCount = options.pinCount or 0, roadCount = options.roadCount or 1,
        names = { [SUP_NAME] = "UI_Fixture_road_01" },
    }
    if options.alternate then
        sup.alternate = {
            schemaVersion = 1, mapMod = "FixtureMod", mapDir = "Fixture", file = ALT_FILE,
            upstreamStreetCount = options.pinCount or 0, roadCount = 2, absentMapDir = "Fixture Fix",
            names = { [SUP_NAME] = "UI_Fixture_road_01", [ALT_NAME] = "UI_Fixture_road_02" },
        }
        if type(options.alternate) == "function" then options.alternate(sup.alternate) end
    end
    local repairs = options.ownStreets and {
        schemaVersion = 1, mapMod = "FixtureMod", mapDir = "Fixture",
        operations = { [0] = { expectedWidth = 6, expectedPoints = { 100, 400, 200, 400 },
            replacementPoints = { 100, 401, 200, 401 } } },
    } or nil
    local ticks, initWorld, gameStart = event(), event(), event()
    -- false＝世界還沒定目錄（主檔回 nil）；function＝查詢本身（可拋錯）
    local dirs = options.dirs
    if dirs == nil then dirs = options.occluded and { Other = 1, Fixture = 2 } or { Fixture = 1 } end
    local dirReads = 0
    local core = {
        ready = true, getBoolOption = function(_, d) return d end,
        getLoadedMapDirs = function()
            dirReads = dirReads + 1
            if type(dirs) == "function" then return dirs() end
            return dirs or nil
        end,
        registeredPacks = { { owner = "Pack", entries = { {
            mapDir = "Fixture", mapMod = "FixtureMod", streetSupplement = sup, streetRepairs = repairs,
        } } } },
    }
    if options.fixFallback then
        -- 伴隨 MOD 的街名條目（同地圖包的 alias），讓它的街道會走顯示窗口
        core.registeredPacks[1].entries[2] = { mapDir = "Fixture Fix", mapMod = "FixtureFixMod",
            streetNames = { [FIX_NAME] = "UI_Fixture_fix_hwy" } }
    end
    if options.conflict then
        -- 另一包對同目錄註冊不同的補充道路：來源含糊，整份不套
        core.registeredPacks[2] = { owner = "Other Pack", entries = { {
            mapDir = "Fixture", mapMod = "FixtureMod", streetSupplement = {
                schemaVersion = 1, mapMod = "FixtureMod", mapDir = "Fixture", file = SUP_FILE,
                upstreamStreetCount = 0, roadCount = 1, names = {},
            },
        } } }
    end
    local logs = {}
    local env = setmetatable({
        MinidoracatMiniMapCore = core, MinidoracatMiniMapAPI = {},
        Events = { OnTick = event(), OnTickEvenPaused = ticks, OnGameStart = gameStart, OnInitWorld = initWorld },
        Translator = { getLanguage = function() return { name = function() return lang end } end },
        getTextOrNull = function(key)
            if key == "UI_Fixture_road_01" then return "Localized " .. lang end
            if key == "UI_Fixture_road_02" then return "Second " .. lang end
            if key == "UI_Fixture_fix_hwy" then return "Fix Highway " .. lang end
        end,
        getActivatedMods = function()
            return javaList(options.inactive and {} or options.fixFallback and { "FixtureMod", "FixtureFixMod" } or { "FixtureMod" })
        end,
        getLotDirectories = function() return javaList(options.occluded and { "Other", "Fixture" } or { "Fixture" }) end,
        fileExists = function(path)
            if data[path] ~= nil then return true end
            -- lots[dir]＝true（全有）或 function(lx, ly)：該目錄有哪些 256 格 lotheader
            local lotDir, lx, ly = path:match("^media/maps/(.+)/(%-?%d+)_(%-?%d+)%.lotheader$")
            local owns = lotDir and options.lots and options.lots[lotDir]
            if owns then return owns == true or owns(tonumber(lx), tonumber(ly)) end
            -- 遮蔽：Other 佔 Fixture 所有 300 格（lotheader 兩角都在）
            return options.occluded == true and path:match("^media/maps/Other/.*%.lotheader$") ~= nil
        end,
        getStreets = function(raw) return javaList(raw) end,
        getTimestampMs = function() return 1000 end,
        getSpecificPlayer = function() return { getX = function() return 100 end, getY = function() return 105 end, getVehicle = function() return nil end } end,
        print = function(msg) logs[#logs + 1] = tostring(msg) end,
    }, { __index = _G })
    env.UIWorldMap = { new = function() return makeMap(true).javaObject end }
    lookupText = env.getTextOrNull
    env.MapUtils = { initDirectoryStreetData = function(ui, dir)
        ui.mapAPI:getStreetsAPI():addStreetData(dir .. "/streets.xml")
    end }
    for _, file in ipairs({ "MinidoracatMiniMap_NavRoute.lua", "MinidoracatMiniMap_StreetData.lua", "MinidoracatMiniMap_StreetRepairs.lua" }) do
        assert(loadfile(root .. file, "t", env))()
    end
    if options.fixFallback then
        -- 照 Dirkerdam Map Fix 的 OnGameBoot wrapper（包在本 MOD 之外）：Fix 目錄沒列在世界目錄（區分大小寫）
        -- 就在本體之後替它載自己的 streets.xml
        local inner = env.MapUtils.initDirectoryStreetData
        env.MapUtils.initDirectoryStreetData = function(ui, dir)
            inner(ui, dir)
            local listed = type(dirs) == "table" and dirs["Fixture Fix"] ~= nil
            if dir == "media/maps/Fixture" and not listed then inner(ui, "media/maps/Fixture Fix") end
        end
    end
    local w = { core = core, sup = sup, supStreet = supStreet, ownStreet = ownStreet,
        clears = function() return visibleClears, scratchClears end, dirReads = function() return dirReads end }
    function w.load() w.ok, w.err = pcall(env.MapUtils.initDirectoryStreetData, w.ui, "media/maps/Fixture") end
    function w.loadDir(dir) return pcall(env.MapUtils.initDirectoryStreetData, w.ui, dir) end
    function w.newMap() w.ui, w.shown = makeMap(false) end
    w.ui, w.shown = makeMap(false)
    if not options.deferLoad then w.load() end
    function w.logged(needle)
        for _, line in ipairs(logs) do if line:find(needle, 1, true) then return true end end
        return false
    end
    function w.route(tx, ty)
        core.navKickEngine(w.ui)
        for _ = 1, 100 do ticks.fire() end
        return env.MinidoracatMiniMapAPI.requestRoute(0, tx or 200, ty or 105)
    end
    function w.setDirs(next) dirs = next end
    -- 換世界：OnInitWorld（引擎定好目錄）→ 新小地圖載街道 → OnGameStart（導航重置）
    function w.world(next)
        dirs = next
        initWorld.fire()
        w.ui, w.shown = makeMap(false)
        w.load()
        gameStart.fire()
    end
    return w
end

local function shownFrom(w, file)
    local out = {}
    for _, s in ipairs(w.shown) do if s.file == file then out[#out + 1] = s end end
    return out
end
local function indexFor(w, low)
    for _, e in ipairs(w.core.navStreetIndex() or {}) do
        if e.low == low or e.originalLow == low then return e end
    end
end

for _, lang in ipairs({ "CH", "CN", "JP", "EN" }) do
    local w = setup(lang)
    assert(w.ok, w.err)
    local sup = shownFrom(w, SUP_FILE)
    assert(#sup == 1, lang .. " supplement must be mounted on the player map")
    local expected = lang == "EN" and SUP_NAME or ("Localized " .. lang)
    assert(sup[1].name == expected, lang .. " display name: " .. tostring(sup[1].name))
    assert(same(sup[1].points, SUP_LINE), "display geometry is the supplement line")
    assert(w.supStreet.name == SUP_NAME and same(w.supStreet.points, SUP_LINE), "raw supplement data must be restored")
    assert(w.logged("street supplement loaded: Fixture (1 roads, " .. lang .. ")"), lang .. " load must be logged")
    local r, state = w.route()
    assert(state == "ok" and r.len == 100, lang .. " navigation must use the supplement road: " .. tostring(state))
    local byOriginal = indexFor(w, SUP_NAME:lower())
    assert(byOriginal and byOriginal.sourceDir == "Fixture", lang .. " original name must be searchable with map source")
    if lang ~= "EN" then
        assert(byOriginal.name == expected and byOriginal.originalLow == SUP_NAME:lower(),
            lang .. " search keeps translated and original names on one anchor")
    end
    assert(w.clears() == 0, "player map must never be cleared")
end

local inactive = setup("CH", { inactive = true })
assert(inactive.ok and #shownFrom(inactive, SUP_FILE) == 0, "inactive map MOD: supplement must not load")

local changed = setup("CH", { ownStreets = true, pinCount = 0 })
assert(changed.ok and #shownFrom(changed, SUP_FILE) == 0, "author streets.xml appeared: supplement must retire")
assert(changed.logged("author street data changed (expected 0 streets, found 1)"), "retirement must say why")
local _, changedState = changed.route()
assert(changedState ~= "ok" or indexFor(changed, SUP_NAME:lower()) == nil, "retired supplement must not reach navigation")

local pinned = setup("CH", { ownStreets = true, pinCount = 1 })
assert(pinned.ok and #shownFrom(pinned, SUP_FILE) == 1, "pinned author count still matches: supplement stays")
assert(same(pinned.supStreet.points, SUP_LINE), "author repair op #0 must not touch supplement road #0")
local pinnedRoute = pinned.route()
assert(pinnedRoute and pinnedRoute.len == 100, "supplement road keeps its own geometry in navigation")
assert(not pinned.logged("upstream geometry changed"), "supplement streets must not be matched against author repairs")

local mismatch = setup("CH", { roadCount = 2 })
assert(mismatch.ok and #shownFrom(mismatch, SUP_FILE) == 0, "file/table road count mismatch fails closed")
assert(mismatch.logged("expected 2 roads, file has 1"), "count mismatch must be logged")
assert(mismatch.supStreet.name == SUP_NAME, "failed load restores raw data")

local fake = setup("CH", { file = "media/maps/Fixture/streets.xml" })
assert(fake.ok and #shownFrom(fake, SUP_FILE) == 0, "supplement must not pose as a map directory streets.xml")
assert(fake.logged("street supplement invalid for Fixture"), "invalid supplement must be logged")

local occluded = setup("CH", { occluded = true })
assert(occluded.ok, occluded.err)
assert(#shownFrom(occluded, SUP_FILE) == 0, "label under a higher-priority map must not be displayed")
assert(same(occluded.supStreet.points, SUP_LINE), "occlusion hiding restores raw points")
assert(occluded.logged("1 labels under other maps"), "occlusion must be counted in the load log")

-- debug translationPrefix：顯示副本帶前綴，但補充道路原名、還原與原名搜尋仍讀 untranslated。
local prefixed = setup("CH", { translationPrefix = true })
assert(prefixed.ok and shownFrom(prefixed, SUP_FILE)[1].name == "!Localized CH", "debug prefix keeps supplement translation")
assert(prefixed.supStreet.name == SUP_NAME, "debug prefix restores raw supplement name")
prefixed.route()
local prefixedEntry = indexFor(prefixed, SUP_NAME:lower())
assert(prefixedEntry and prefixedEntry.originalLow == SUP_NAME:lower(), "debug prefix keeps original-name search alias")

-- alternate：只在世界載了本體、沒載 absentMapDir 時整份換成完整檔；顯示、hover、搜尋、導航同一份，不混用。
local ALT_LOW = ALT_NAME:lower()
local function only(w, file)
    local other = file == SUP_FILE and ALT_FILE or SUP_FILE
    return #shownFrom(w, file) > 0 and #shownFrom(w, other) == 0
end
local function none(w) return #shownFrom(w, SUP_FILE) == 0 and #shownFrom(w, ALT_FILE) == 0 end

-- 未知到已知：目錄未就緒先用預設、不記住；已掛預設的地圖不再補掛完整檔。
local auto = setup("CH", { alternate = true, dirs = false })
assert(auto.ok and only(auto, SUP_FILE), "directories not ready: default supplement")
auto.setDirs({ Fixture = 1 })
assert(auto.core.streetSupplement("Fixture").file == ALT_FILE, "an unknown directory list must not be remembered")
auto.load()
assert(only(auto, SUP_FILE), "a map that already has the default must not also get the alternate")
assert(auto.logged("street supplement for Fixture: alternate (Fixture Fix not loaded) " .. ALT_FILE), "choice must be logged")

-- 換世界兩個方向：沒載 Fix（就算 MOD 有啟用）→ 完整檔；有載（大小寫不同）→ 預設；再換回 → 完整檔。
auto.world({ Fixture = 1 })
assert(auto.ok and only(auto, ALT_FILE), "world without the fix directory: alternate replaces the default")
local altShown = shownFrom(auto, ALT_FILE)
assert(#altShown == 2 and altShown[1].name == "Localized CH" and altShown[2].name == "Second CH", "alternate display names")
local altRoute, altState = auto.route(200, 300)
assert(altState == "ok" and altRoute.len == 295, "navigation uses the alternate's extra road: " .. tostring(altState))
local altEntry = indexFor(auto, ALT_LOW)
assert(altEntry and altEntry.name == "Second CH" and altEntry.sourceDir == "Fixture", "alternate road is searchable")
auto.world({ ["fixture fix"] = 1, FIXTURE = 2 })
assert(auto.ok and only(auto, SUP_FILE), "fix directory loaded (case-insensitive): default supplement")
assert(rawequal(auto.core.streetSupplement("Fixture"), auto.sup), "with the fix loaded the default table is used as is")
-- 預設世界只剩 01：路線停在 01 尾端 (200,105)，其後是越野接近段。
local fixRoute = auto.route(200, 300)
assert(fixRoute and fixRoute.len == 100 and fixRoute.ey == 105 and indexFor(auto, ALT_LOW) == nil,
    "default world must not keep the alternate road")
auto.world({ Fixture = 1, Other = 2 })
assert(auto.ok and only(auto, ALT_FILE), "switching back to a world without the fix selects the alternate again")
assert(auto.clears() == 0, "world switches never clear a player map")

-- 查目錄拋錯：同未就緒，先用預設、不記住。
local thrown = setup("CH", { alternate = true, dirs = function() error("boom") end })
assert(thrown.ok and only(thrown, SUP_FILE), "directory query error: default supplement")
thrown.setDirs({ Fixture = 1 })
assert(thrown.core.streetSupplement("Fixture").file == ALT_FILE, "a failed directory query must not be remembered")

-- 本體沒載（兩張都不在清單裡）不會改用完整檔。
local noBase = setup("CH", { alternate = true, dirs = { Other = 1 } })
assert(rawequal(noBase.core.streetSupplement("Fixture"), noBase.sup), "base directory not loaded: default only")

-- 無效的 alternate 一律退回預設，log 一次；不能讓壞資料把整份補路拿掉。
for _, case in ipairs({
    { function(a) a.alternate = {} end, "alternate invalid for Fixture" },
    { function(a) a.absentMapDir = 7 end, "alternate invalid for Fixture" },
    { function(a) a.absentMapDir = "FIXTURE" end, "alternate invalid for Fixture" },
    { function(a) a.mapDir = "Elsewhere" end, "alternate invalid for Fixture" },
    { function(a) a.mapMod = "OtherMod" end, "alternate invalid for Fixture" },
    { function(a) a.upstreamStreetCount = 5 end, "alternate invalid for Fixture" },
    { function(a) a.file = SUP_FILE end, "alternate invalid for Fixture" },
    { function(a) a.roadCount = 3 end, "expected 3 roads, file has 2" },
}) do
    local bad = setup("CH", { alternate = case[1] })
    assert(bad.ok and only(bad, SUP_FILE) and bad.logged(case[2]), "invalid alternate falls back to default: " .. case[2])
end
local missingAlt = setup("CH", { alternate = true, noAltFile = true })
assert(missingAlt.ok and only(missingAlt, SUP_FILE), "missing alternate file falls back to default")
assert(missingAlt.logged("street supplement file missing: " .. ALT_FILE), "missing alternate file must be logged")
-- 預設缺檔：Fix 有載＝不掛；沒載＝完整檔照用。
local missingDefault = setup("CH", { alternate = true, noSupFile = true, dirs = { Fixture = 1, ["Fixture Fix"] = 2 } })
assert(missingDefault.ok and none(missingDefault), "default file missing and fix loaded: nothing mounted")
missingDefault.world({ Fixture = 1 })
assert(missingDefault.ok and only(missingDefault, ALT_FILE), "default file missing: alternate still serves worlds without the fix")
-- 作者 streets.xml 出現（上游街數改變）：兩份都停；來源衝突：兩份都不套。
local retired = setup("CH", { alternate = true, ownStreets = true, pinCount = 0 })
assert(retired.ok and none(retired), "author street data changed: neither supplement loads")
local conflict = setup("CH", { alternate = true, conflict = true })
assert(conflict.ok and none(conflict), "conflicting supplement sources: neither supplement loads")

-- alternate 的顯示遮蔽：本目錄缺某 300 格的對角 lot（0,1 格要 0_1＋1_2，缺 1_2）時，winner 落到
-- 優先序更低的 Low（原版的角色）。完整檔不能因此整條藏掉；優先序更高的 High 蓋住同一格仍要藏。
-- 外層預設維持原規則（有 Fix 的世界照舊藏），導航照舊以來源 cell 裁切、兩份都不受影響。
local corner = function(lx, ly) return not (lx == 1 and ly == 2) end
local lowWins = setup("CH", { alternate = true, dirs = { Fixture = 1, Low = 2 }, lots = { Fixture = corner, Low = true } })
assert(lowWins.ok and only(lowWins, ALT_FILE), lowWins.err)
assert(#shownFrom(lowWins, ALT_FILE) == 2 and not lowWins.logged("labels under other maps"),
    "alternate: a lower-priority map winning a corner cell must not hide the road")
local reads = lowWins.dirReads()
lowWins.world({ Fixture = 1, Low = 2 })
assert(lowWins.dirReads() - reads <= 3, "directory list is read per load, not per road: " .. (lowWins.dirReads() - reads))
local lowRoute, lowState = lowWins.route(200, 300)
assert(lowState == "ok" and lowRoute.len == 295 and indexFor(lowWins, ALT_LOW), "alternate navigation unchanged")

local highWins = setup("CH", { alternate = true, dirs = { High = 1, Fixture = 2, Low = 3 }, lots = {
    Fixture = corner, Low = true, High = function(lx, ly) return lx <= 1 and (ly == 1 or ly == 2) end } })
local highShown = shownFrom(highWins, ALT_FILE)
assert(highWins.ok and only(highWins, ALT_FILE) and #highShown == 1 and highShown[1].name == "Localized CH",
    "alternate: a higher-priority map covering the cell still hides the road, even where the base lacks the lot")
assert(highWins.logged("1 labels under other maps"), "higher-priority occlusion must be counted")

local defaultFix = setup("CH", { alternate = true, extraSupplementStreet = true, roadCount = 2,
    dirs = { ["Fixture Fix"] = 1, Fixture = 2, Low = 3 }, lots = { Fixture = corner, Low = true } })
assert(defaultFix.ok and only(defaultFix, SUP_FILE) and #shownFrom(defaultFix, SUP_FILE) == 1,
    "default supplement keeps the old occlusion rule")
assert(defaultFix.logged("1 labels under other maps"), "default occlusion count unchanged")

-- 完整補線互斥：Fix MOD 有啟用但世界沒載它的目錄時，它自己的 wrapper 仍會替本體補載 Fix 街道
-- （E2E omitlast：PICK 撿到作者線「13號國道」、導航把它當未知容器併進路網）。用完整檔時這份不得進地圖。
local FIX_LOW = FIX_NAME:lower()
local function fixShown(w) return #shownFrom(w, FIX_FILE) end
local fixAlt = setup("CH", { alternate = true, fixFallback = true })
assert(fixAlt.ok and only(fixAlt, ALT_FILE), fixAlt.err)
assert(fixShown(fixAlt) == 0 and not fixAlt.logged("street data prepared: Fixture Fix"),
    "alternate in use: the fix's fallback streets must not reach the player map")
assert(fixAlt.logged("street data skipped: Fixture Fix (not a loaded map directory; the alternate supplement of Fixture replaces it)"),
    "skipping the fallback must be logged")
local fixAltRoute, fixAltState = fixAlt.route(200, 300)
assert(fixAltState == "ok" and fixAltRoute.len == 295 and indexFor(fixAlt, FIX_LOW) == nil
    and not fixAlt.logged("by-index fallback"), "navigation reads only the alternate: " .. tostring(fixAltRoute and fixAltRoute.len))
-- 換到有載 Fix 的世界：Fix 自己的 wrapper 不補載，原版目錄迴圈載它；預設補線＋Fix 街道照常。
fixAlt.world({ ["Fixture Fix"] = 1, Fixture = 2 })
assert(fixAlt.loadDir("media/maps/Fixture Fix"))
local fixLoaded = shownFrom(fixAlt, FIX_FILE)
assert(only(fixAlt, SUP_FILE) and #fixLoaded == 1 and fixLoaded[1].name == "Fix Highway CH",
    "fix directory loaded: its own streets load with the default supplement")
fixAlt.world({ Fixture = 1 })
assert(fixAlt.ok and only(fixAlt, ALT_FILE) and fixShown(fixAlt) == 0, "back without the fix: exclusive again")
-- 目錄未就緒：先用預設，Fix 街道照常（同有 Fix 的組合，不混用完整檔）；就緒後就算 Fix 目錄先被要求載入也擋下。
local early = setup("CH", { alternate = true, fixFallback = true, dirs = false })
assert(early.ok and only(early, SUP_FILE) and fixShown(early) == 1, "directories unknown: default with the fix streets")
early.setDirs({ Fixture = 1 })
early.newMap()
assert(early.loadDir("media/maps/Fixture Fix"))
early.load()
assert(early.ok and only(early, ALT_FILE) and fixShown(early) == 0, "fix directory requested before the base is still skipped")
-- 這次 Lua 載入的第一個目錄呼叫就是 Fix 目錄（來源索引還沒建）也要擋。
local first = setup("CH", { alternate = true, fixFallback = true, deferLoad = true })
assert(first.loadDir("media/maps/Fixture Fix"))
first.load()
assert(first.ok and only(first, ALT_FILE) and fixShown(first) == 0, "fix directory as the very first load is still skipped")
-- 沒用完整檔（alternate 條數不符）時不擋：預設補線＋Fix 街道照舊。
local badAlt = setup("CH", { alternate = function(a) a.roadCount = 3 end, fixFallback = true })
assert(badAlt.ok and only(badAlt, SUP_FILE) and fixShown(badAlt) == 1, "alternate unused: the fix's streets are not blocked")

print("test_street_supplements: PASS (four languages, search, navigation, author retirement, repair isolation, fail-closed, occlusion, alternate selection, occlusion and exclusivity)")
