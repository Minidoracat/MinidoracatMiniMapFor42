-- 資源點區塊 JSON 匯出（poi_blocks.json）離線測試。
-- 三段：(1) 抽 test:poi-export 區段（純字串組裝）打黃金字串鎖格式；
-- (2) 真實 POIData 結構煙霧測試；(3) production boundary——整檔 stub 載入，
-- 覆蓋事件掛點／isClient 閘／writer 生命週期／缺席／資料缺失／寫入失敗讀回驗證。
-- 用法：lua scripts/test_poi_export.lua
local exportPath = arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/shared/MinidoracatMiniMapPOIExport.lua"
local dataPath = arg[2]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/shared/MinidoracatMiniMapPOIData.lua"

local function readSource(path)
    local file = assert(io.open(path, "rb"))
    local content = file:read("*a"):gsub("\r\n", "\n")
    file:close()
    return content
end

local compile = loadstring or load
local body = assert(readSource(exportPath):match(
    "%-%- test:poi%-export:start\n(.-)\n%-%- test:poi%-export:end"),
    "找不到 poi-export 測試區段")
local buildPoiBlocksJson, jsonString = assert(compile(
    body .. "\nreturn buildPoiBlocksJson, jsonString", "poi-export"))()

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL: " .. name .. (detail and ("\n  " .. detail) or ""))
    end
end

--------------------------------------------------------------------------------
-- 黃金字串：跨類別分組、同類逗號續行、缺 b 條目省略欄位、多矩形 r、modversion、
-- u=1 地下欄（b 之後 r 之前；僅地下時輸出——additive 契約鎖位）
--------------------------------------------------------------------------------
local fixture = {
    { cat = "books", rn = 2, b = { x = 9, y = 19, w = 8, h = 6 },
      r = { { x = 10, y = 20, w = 5, h = 4 }, { x = 15, y = 20, w = 2, h = 2 } } },
    { cat = "books", rn = 1,
      r = { { x = 100, y = 200, w = 3, h = 3 } } },
    { cat = "food", rn = 1, b = { x = 70, y = 80, w = 6, h = 11 }, u = 1,
      r = { { x = 71, y = 83, w = 6, h = 5 } } },
    { cat = "police", rn = 1, b = { x = 50, y = 60, w = 7, h = 8 },
      r = { { x = 50, y = 60, w = 7, h = 8 } } },
    count = 4,
}
local golden = table.concat({
    '{"v":1,"modversion":"42.20.0-0.13.0","count":4,"categories":{',
    '"books":[{"b":[9,19,8,6],"r":[[10,20,5,4],[15,20,2,2]]}',
    ',{"r":[[100,200,3,3]]}',
    '],"food":[{"b":[70,80,6,11],"u":1,"r":[[71,83,6,5]]}',
    '],"police":[{"b":[50,60,7,8],"r":[[50,60,7,8]]}',
    ']}}',
}, "\n")
local got = buildPoiBlocksJson(fixture, "42.20.0-0.13.0")
check("黃金字串全等", got == golden,
    "got:\n" .. got .. "\nwant:\n" .. golden)

-- modversion 防禦：nil/空字串→unknown；JSON 危險字元被消毒（引號/反斜線/控制字元
-- 進不了字串字面值）、消毒後空→unknown
check("modversion nil→unknown", buildPoiBlocksJson({ count = 0 })
    == '{"v":1,"modversion":"unknown","count":0,"categories":{\n}}')
check("modversion 空→unknown", buildPoiBlocksJson({ count = 0 }, "")
    == '{"v":1,"modversion":"unknown","count":0,"categories":{\n}}')
check("modversion 消毒", buildPoiBlocksJson({ count = 0 }, 'a"b\\c 1.2-3')
    == '{"v":1,"modversion":"abc1.2-3","count":0,"categories":{\n}}')
check("modversion 全異常→unknown", buildPoiBlocksJson({ count = 0 }, '"\\"')
    == '{"v":1,"modversion":"unknown","count":0,"categories":{\n}}')

--------------------------------------------------------------------------------
-- maps（2026-10-10，additive）：根層照舊、"maps" 接在 categories 後、每張圖一個物件、
-- 物件開頭在行首（第二張起逗號在行首）、根物件到 EOF 才閉合；名稱是 jsonString 的結果
--------------------------------------------------------------------------------
check("jsonString 跳脫", jsonString('a"b\\c') == '"a\\"b\\\\c"')
check("jsonString 控制字元寫成 \\u00xx", jsonString("x\1y\127") == '"x\\u0001y\\u007f"')
check("jsonString 空白、逗號、撇號、非 ASCII 原樣", jsonString("Constown, KY's 回音河") == "\"Constown, KY's 回音河\"")
check("jsonString 非字串、空字串回 nil", jsonString(nil) == nil and jsonString("") == nil and jsonString(5) == nil)
local mapFixture = {
    count = 2,
    { mapMod = jsonString("CamdenCountyB42"), mapDir = jsonString("Camden County B42"), data = {
        { cat = "food", rn = 1, b = { x = 5000, y = 6000, w = 8, h = 8 }, r = { { x = 5000, y = 6000, w = 4, h = 4 } } },
        { cat = "gas", rn = 1, b = { x = 5100, y = 6100, w = 6, h = 6 }, u = 1, r = { { x = 5100, y = 6100, w = 3, h = 3 } } },
        count = 2 } },
    { mapMod = jsonString('Odd"Mod'), mapDir = jsonString("Constown, KY"), data = {
        { cat = "books", rn = 1, b = { x = 7000, y = 7000, w = 5, h = 5 }, r = { { x = 7000, y = 7000, w = 5, h = 5 } } },
        count = 1 } },
}
local goldenMaps = table.concat({
    '{"v":1,"modversion":"42.21.0-0.42.0","count":1,"categories":{',
    '"police":[{"b":[50,60,7,8],"r":[[50,60,7,8]]}',
    ']},"maps":[',
    '{"mapMod":"CamdenCountyB42","mapDir":"Camden County B42","count":2,"categories":{',
    '"food":[{"b":[5000,6000,8,8],"r":[[5000,6000,4,4]]}',
    '],"gas":[{"b":[5100,6100,6,6],"u":1,"r":[[5100,6100,3,3]]}',
    ']}}',
    ',{"mapMod":"Odd\\"Mod","mapDir":"Constown, KY","count":1,"categories":{',
    '"books":[{"b":[7000,7000,5,5],"r":[[7000,7000,5,5]]}',
    ']}}',
    ']}',
}, "\n")
local vanillaOne = { fixture[4], count = 1 }
got = buildPoiBlocksJson(vanillaOne, "42.21.0-0.42.0", mapFixture)
check("maps 黃金字串全等", got == goldenMaps, "got:\n" .. got .. "\nwant:\n" .. goldenMaps)
check("maps 空清單與不帶 maps 逐 byte 相同", buildPoiBlocksJson(fixture, "42.20.0-0.13.0", { count = 0 }) == golden)
check("原版 0 筆、只有地圖 MOD", buildPoiBlocksJson({ count = 0 }, "1", { mapFixture[2], count = 1 }) == table.concat({
    '{"v":1,"modversion":"1","count":0,"categories":{',
    '},"maps":[',
    '{"mapMod":"Odd\\"Mod","mapDir":"Constown, KY","count":1,"categories":{',
    '"books":[{"b":[7000,7000,5,5],"r":[[7000,7000,5,5]]}',
    ']}}',
    ']}',
}, "\n"))

--------------------------------------------------------------------------------
-- 真實 POIData 煙霧測試：頭尾、逐條目結構數、括號守恆、座標整數性
--------------------------------------------------------------------------------
dofile(dataPath)
local data = MinidoracatMiniMapPOIData
check("POIData 載入", type(data) == "table" and type(data.count) == "number"
    and data.count > 0)
local real = buildPoiBlocksJson(data, "9.9.9-t")
local prefix = '{"v":1,"modversion":"9.9.9-t","count":' .. data.count
    .. ',"categories":{'
check("真實資料頭", real:sub(1, #prefix) == prefix)
check("真實資料尾", real:sub(-3) == "]}}")

local function countPat(s, pat)
    local n = 0
    for _ in s:gmatch(pat) do n = n + 1 end
    return n
end
-- 每條目恰好一個 "r":[ 與一個 "b":[（真實資料全帶外框）
check('條目數（"r":[）', countPat(real, '"r":%[') == data.count)
check('外框數（"b":[）', countPat(real, '"b":%[') == data.count)
-- 類別開頭必在行首：首類別 \n"cat":[、其餘 \n],"cat":[（條目內的 ],"r":[
-- 永遠在行中，不會被行首錨定誤數）
local cats, catCount = {}, 0
for i = 1, data.count do
    local c = data[i].cat
    if not cats[c] then
        cats[c] = true
        catCount = catCount + 1
    end
end
check("類別段數", countPat(real, '\n"%a+":%[') == 1
    and countPat(real, '\n%],"%a+":%[') == catCount - 1)
-- 括號守恆（配對數相等；黃金測試已鎖排列正確性）
check("[] 守恆", countPat(real, "%[") == countPat(real, "%]"))
check("{} 守恆", countPat(real, "{") == countPat(real, "}"))
-- 座標整數性：header（modversion 帶點）之後不得出現小數點——未來 poi_raw 重生
-- 若滲入浮點字面值（Python 會寫 12.0），JSON 雖合法但破壞 determinism 且
-- Kahlua/桌面 Lua 格式化不一致，這裡鎖死
local headerEnd = real:find("\n", 1, true)
check("座標無小數點", headerEnd ~= nil
    and real:find(".", headerEnd, true) == nil)

--------------------------------------------------------------------------------
-- Production boundary（codex review 缺口）：整檔 stub 載入，覆蓋 writer 生命週期、
-- 事件掛點、isClient 閘、writer 缺席、資料缺失、寫入失敗（讀回驗證擋撕裂）。
-- 仿 test_key_migration.lua：stub 以 prelude local 遮蔽引擎全域，串接整份原始碼。
--------------------------------------------------------------------------------
local FIXTURE_SRC = [[{
    { cat = "books", rn = 1, b = { x = 1, y = 2, w = 3, h = 4 },
      r = { { x = 1, y = 2, w = 3, h = 4 } } },
    { cat = "police", rn = 1, b = { x = 9, y = 8, w = 7, h = 6 },
      r = { { x = 9, y = 8, w = 7, h = 6 } } },
    count = 2,
}]]
local bootFixture = assert(compile("return " .. FIXTURE_SRC))()
local expectedBoot = buildPoiBlocksJson(bootFixture, "42.20.1-9.9.9")
local EXPORT_PATH = "MinidoracatMiniMap/poi_blocks.json"

local fullSource = readSource(exportPath)
local PRELUDE = [==[
local written, oldRoot = {}, {}
local getModStorage, checkFailed, missingSource, silent = nil, false, false, false
local function getMyDocumentFolder() return "test-cache" end
local function fileExists(path)
    if checkFailed then return nil end
    return written[assert(path:match("^test%-cache/mod_storage/minidoracatminimapfor42/(.+)$"))] ~= nil
end
local function cacheFileExists(path) return written[path] ~= nil or oldRoot[path] ~= nil end
local writerAvailable = true
local writeShouldFail = false
local logs = {}
local isClientVal = false
local onServerStarted, onGameStart = {}, {}
local Events = {
    OnServerStarted = { Add = function(f) onServerStarted[#onServerStarted + 1] = f end },
    OnGameStart = { Add = function(f) onGameStart[#onGameStart + 1] = f end },
}
local function isClient() return isClientVal end
local function print(s) logs[#logs + 1] = tostring(s) end
local function getModInfoByID(id)
    if id ~= "MinidoracatMiniMapFor42" then return nil end
    return { getModVersion = function() return "42.20.1-9.9.9" end }
end
local function getFileWriter(path, createIfNull, append)
    if not writerAvailable then return nil end
    local buf = {}
    return {
        -- 模擬真實 LuaFileWriter：write 失敗＝內容沒進去；close 永遠落檔
        -- （截斷檔就是這樣產生的）
        write = function(_, s)
            if writeShouldFail then error("disk full") end
            buf[#buf + 1] = s
        end,
        close = function(_) if not silent then written[path] = table.concat(buf) end end,
    }
end
local function getFileReader(path, createIfNull)
    local content = written[path] or oldRoot[path]
    if content == nil then return nil end
    local rest = content
    return {
        readLine = function(_)
            -- BufferedReader 不會把檔尾換行當成多一行。
            if not rest or rest == "" then return nil end
            local nl = string.find(rest, "\n", 1, true)
            if nl then
                local line = string.sub(rest, 1, nl - 1)
                rest = string.sub(rest, nl + 1)
                return line
            end
            local line = rest
            rest = nil
            return line
        end,
        close = function(_) end,
    }
end
local function getModFileReader(id, src)
    if missingSource == true or id ~= "MinidoracatMiniMapFor42" then return nil end
    local file = assert(io.open("MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/" .. src, "rb"))
    return { readLine = function()
        if missingSource == "partial" and file:seek() > 0 then return end
        return file:read("*l")
    end, close = function() file:close() end }
end
local MinidoracatMiniMapPOIData = ]==] .. FIXTURE_SRC .. [==[
local MinidoracatMiniMapResources = { minimapSpans = function()
    if not MinidoracatMiniMapPOIData then return nil end
    return { count = 1, { vanilla = true, from = 1, to = MinidoracatMiniMapPOIData.count } }, MinidoracatMiniMapPOIData, true
end }
]==]
local CONTROLS = [==[
return {
    fireServer = function()
        for i = 1, #onServerStarted do onServerStarted[i]() end
    end,
    fireGame = function()
        for i = 1, #onGameStart do onGameStart[i]() end
    end,
    written = written,
    oldRoot = oldRoot,
    logs = logs,
    set = function(k, v)
        if k == "isClient" then isClientVal = v
        elseif k == "writer" then writerAvailable = v
        elseif k == "writeFail" then writeShouldFail = v
        elseif k == "rc4" then getModStorage = function() return {} end
        elseif k == "checkFailed" then checkFailed = v
        elseif k == "missingSource" then missingSource = v
        elseif k == "silent" then silent = v
        elseif k == "data" then MinidoracatMiniMapPOIData = v
        elseif k == "resources" then MinidoracatMiniMapResources = v end
    end,
}
]==]
local media = "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/"
local codec = readSource(media .. "lua/shared/MinidoracatMiniMap_RoadCodec.lua")
local function makeHarness(source)
    return assert(compile(PRELUDE .. "\nlocal MinidoracatMiniMapRoadCodec\ndo\n" .. codec .. "\nend\n" .. (source or fullSource) .. "\n" .. CONTROLS,
        "poi-export-boundary"))()
end
local function hasLog(h, needle)
    for i = 1, #h.logs do
        if h.logs[i]:find(needle, 1, true) then return true end
    end
    return false
end

-- S1 單機（isClient=false）：OnGameStart 寫檔、內容逐 byte 等於 builder 輸出、成功 log
local h = makeHarness()
h.fireGame()
check("S1 單機寫檔內容全等", h.written[EXPORT_PATH] == expectedBoot,
    "got:\n" .. tostring(h.written[EXPORT_PATH]))
check("S1 成功 log", hasLog(h, "exported (2 buildings"))

-- S2 MP 純 client：不寫、不出聲
h = makeHarness()
h.set("isClient", true)
h.fireGame()
check("S2 client 不寫", h.written[EXPORT_PATH] == nil)
check("S2 無 log", #h.logs == 0)

-- S3 專用伺服器：OnServerStarted 寫檔
h = makeHarness()
h.fireServer()
check("S3 伺服器寫檔", h.written[EXPORT_PATH] == expectedBoot)

-- S4 writer 缺席（42.20.0 白名單情境）：不寫、STALE 警告、無成功 log
h = makeHarness()
h.set("writer", false)
h.fireGame()
check("S4 不寫", h.written[EXPORT_PATH] == nil)
check("S4 STALE 警告", hasLog(h, "STALE"))
check("S4 無成功 log", not hasLog(h, "exported ("))

-- S5 資料缺失：中和既有舊檔，但不發成功收據
h = makeHarness()
h.written[EXPORT_PATH] = "OLD-STALE-CONTENT"
h.set("data", nil)
h.fireGame()
local emptyDoc = h.written[EXPORT_PATH]
check("S5 空文件覆寫舊檔", emptyDoc ~= nil
    and emptyDoc:find('"count":0', 1, true) ~= nil
    and emptyDoc:find("OLD-STALE-CONTENT", 1, true) == nil)
check("S5 中和 log", hasLog(h, "EMPTY document"))
check("S5 空文件無成功 log", not hasLog(h, "exported ("))

-- S6 寫入失敗→截斷檔：讀回驗證抓到、TORN 警告、無成功 log
h = makeHarness()
h.set("writeFail", true)
h.fireGame()
check("S6 讀回驗證失敗警告", hasLog(h, "verify FAILED"))
check("S6 無成功 log", not hasLog(h, "exported ("))

-- S7 有合併清單：原版只留沒被地圖優先序藏掉的那段、另附有資源點的地圖 MOD（空區段的地圖不輸出）；
-- 內容全等 builder 輸出、成功 log 帶地圖 MOD 筆數
h = makeHarness()
local spanEntries = {
    { cat = "food", rn = 1, b = { x = 5000, y = 6000, w = 8, h = 8 }, r = { { x = 5000, y = 6000, w = 4, h = 4 } } },
    bootFixture[2], -- 原版 police；原版 books 被藏掉，不在合併清單裡
    count = 2,
}
h.set("resources", { minimapSpans = function()
    return { count = 3,
        { vanilla = false, mapMod = "CamdenCountyB42", mapDir = "Camden County B42", from = 1, to = 1 },
        { vanilla = false, mapMod = "EmptyMod", mapDir = "Empty", from = 2, to = 1 },
        { vanilla = true, from = 2, to = 2 } }, spanEntries, true
end })
h.fireServer()
local expectS7 = buildPoiBlocksJson({ bootFixture[2], count = 1 }, "42.20.1-9.9.9", { count = 1,
    { mapMod = jsonString("CamdenCountyB42"), mapDir = jsonString("Camden County B42"), data = { spanEntries[1], count = 1 } } })
check("S7 原版去掉被藏的、附地圖 MOD", h.written[EXPORT_PATH] == expectS7,
    "got:\n" .. tostring(h.written[EXPORT_PATH]) .. "\nwant:\n" .. expectS7)
check("S7 log 帶地圖 MOD 筆數", hasLog(h, "exported (1 buildings, plus 1 in 1 map mods"))

local function checkUnavailable(label, resources)
    local bad = makeHarness()
    bad.written[EXPORT_PATH] = expectedBoot
    bad.set("resources", resources)
    bad.fireServer()
    check("S8 " .. label, bad.written[EXPORT_PATH] == emptyDoc
        and hasLog(bad, "merged map list unavailable") and not hasLog(bad, "exported ("))
end
checkUnavailable("沒有資源表", nil)
checkUnavailable("缺 API", {})
checkUnavailable("取清單例外", { minimapSpans = function() error("boom") end })
checkUnavailable("未就緒的原版暫存", { minimapSpans = function()
    return { count = 1, { vanilla = true, from = 1, to = 2 } }, bootFixture, false
end })

h = makeHarness()
h.set("rc4", true)
h.oldRoot[EXPORT_PATH] = expectedBoot
h.set("silent", true)
h.fireServer()
check("S9 舊根內容相同不能當作本次寫入成功", h.written[EXPORT_PATH] == nil
    and hasLog(h, "verify FAILED") and not hasLog(h, "exported ("))

local doc = readSource(arg[3] or media .. "lua/server/MinidoracatMiniMapExportReadme.lua")
local ch = "MinidoracatMiniMap/_README_CH.txt"
for _, rc4 in ipairs({ false, true }) do
    h = makeHarness(doc)
    if rc4 then h.set("rc4", true); h.oldRoot[ch] = "old notes" end
    h.fireServer()
    for _, lang in ipairs({ "CH", "EN", "JP" }) do
        local name = "_README_" .. lang .. ".txt"
        check("管理說明 " .. lang .. " rc4=" .. tostring(rc4),
            h.written["MinidoracatMiniMap/" .. name] == readSource(media .. "exportdoc/" .. name)
            and (not rc4 or h.oldRoot[ch] == "old notes"))
    end
    local reboot = makeHarness(doc)
    if rc4 then reboot.set("rc4", true) end
    reboot.written[ch] = "notes"
    reboot.fireGame()
    check("保留管理員註記", reboot.written[ch] == "notes" and hasLog(reboot, "wrote 2, failed 0"))
end
h = makeHarness(doc)
h.set("missingSource", "partial")
h.fireServer()
check("來源讀一行後零回傳，不發半份管理說明", not next(h.written) and hasLog(h, "wrote 0, failed 3"))
for _, failure in ipairs({ "checkFailed", "missingSource", "silent", "writeFail" }) do
    h = makeHarness(doc)
    h.set("rc4", true)
    h.set(failure, true)
    h.fireServer()
    check("說明寫入失敗不可報成功：" .. failure, hasLog(h, "wrote 0, failed 3")
        and (failure == "writeFail" or h.written[ch] == nil))
end
h = makeHarness(doc)
h.set("isClient", true)
h.fireGame()
check("MP 客戶端不寫管理說明", not next(h.written) and #h.logs == 0)

print(string.format("poi-export tests: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
