-- 地圖街道載入協調：街名翻譯、語系無關的道路修正、addon 補充道路各自提供資料。
-- WorldMap.java:193-218 同步 combine。只在副本建立窗口暫改 raw 名稱／點列，
-- 結束後恢復；不碰來源 XML、不 dirty 玩家地圖、不使用 editor setter。
-- 42.21 起 raw 名稱是 untranslated（WorldMapStreet.java:178-188）：原名一律讀
-- getUntranslatedText()；getTranslatedText() = Translator.getText(raw)，debug 會加前綴。
-- clipToObscuredCells（:577-634）以 getTranslatedText() 固化 split；窗口寫入的是已驗證的
-- 譯文字串（非 UI_ 鍵，Translator 原樣回傳），保留 Java 空白正規化的 rejectedText 守衛。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) then return end

-- test:street-i18n:start
local function buildStreetSourceIndex(packs, logFn)
    local byDir = {}
    for _, pack in ipairs(packs or {}) do
        if type(pack) == "table" and type(pack.owner) == "string" and type(pack.entries) == "table" then
            for _, entry in ipairs(pack.entries) do
                if type(entry) == "table" and (entry.streetNames ~= nil or entry.streetRepairs ~= nil
                    or entry.streetSupplement ~= nil) then
                    local valid = type(entry.mapDir) == "string" and entry.mapDir ~= ""
                        and (entry.mapMod == nil or type(entry.mapMod) == "string")
                    local names = entry.streetNames
                    if names ~= nil then
                        local validNames = type(names) == "table"
                        if validNames then
                            for original, key in pairs(names) do
                                if type(original) ~= "string" or original == ""
                                    or type(key) ~= "string" or not key:match("^UI_[%w_.%-]+$") then
                                    validNames = false
                                    break
                                end
                            end
                        end
                        if not validNames then
                            names = nil
                            if logFn then logFn("invalid street name dictionary from " .. pack.owner) end
                        end
                    end
                    if valid then
                        local dir = entry.mapDir:lower()
                        local candidates = byDir[dir]
                        if not candidates then candidates = {}; byDir[dir] = candidates end
                        candidates[#candidates + 1] = {
                            owner = pack.owner, mapMod = entry.mapMod,
                            names = names, repairs = entry.streetRepairs,
                            supplement = entry.streetSupplement,
                        }
                    elseif logFn then logFn("invalid street source from " .. pack.owner) end
                end
            end
        end
    end
    return byDir
end

local function resolveStreetSource(candidates, activeSet)
    local chosen
    for _, candidate in ipairs(candidates or {}) do
        if candidate.mapMod == nil or (activeSet and activeSet[candidate.mapMod]) then
            if chosen and (chosen.owner ~= candidate.owner or not rawequal(chosen.names, candidate.names)
                or not rawequal(chosen.repairs, candidate.repairs)
                or not rawequal(chosen.supplement, candidate.supplement)) then
                return nil
            end
            chosen = candidate
        end
    end
    return chosen
end

local logged = {}
local function logOnce(key, message)
    if logged[key] then return end
    logged[key] = true
    print("[MinidoracatMiniMap] " .. message)
end
local rejectedText = {}
local function translateStreetName(original, key, translate)
    if not key then return original end
    local ok, value = pcall(translate, key)
    if not ok then
        logOnce("translation", "street name lookup failed: " .. tostring(value) .. "; keeping original names")
        return original
    end
    if type(value) ~= "string" or value:match("^%s*$") or value == key or rejectedText[value] then return original end
    return value
end

-- addon 補充道路（作者沒放進 streets.xml 的路）只驗結構；作者資料比對另做。
-- file 不得位於 media/maps/：那是地圖目錄自己的 streets.xml 命名空間，不能冒充。
local function validSupplement(sup, mapMod, dir)
    if type(sup) ~= "table" or sup.schemaVersion ~= 1 or sup.mapMod ~= mapMod
        or type(sup.mapDir) ~= "string" or type(dir) ~= "string" or sup.mapDir:lower() ~= dir:lower()
        or type(sup.file) ~= "string" or not sup.file:match("^media/[^%c]+%.xml$")
        or sup.file:lower():find("^media/maps/")
        or type(sup.upstreamStreetCount) ~= "number" or sup.upstreamStreetCount < 0
        or sup.upstreamStreetCount % 1 ~= 0
        or type(sup.roadCount) ~= "number" or sup.roadCount < 1 or sup.roadCount % 1 ~= 0
        or type(sup.names) ~= "table" then
        return false
    end
    for original, key in pairs(sup.names) do
        if type(original) ~= "string" or original == ""
            or type(key) ~= "string" or not key:match("^UI_[%w_.%-]+$") then
            return false
        end
    end
    return true
end
-- test:street-i18n:end

local index
local resolvedSources = {}
local inFlight = {}

local function activeModSet()
    local active, mods = {}, getActivatedMods()
    for i = 0, mods:size() - 1 do active[mods:get(i)] = true end
    return active
end

local function sourceForDirectory(dir)
    if type(dir) ~= "string" then return nil end
    if not index then
        index = buildStreetSourceIndex(Core.registeredPacks, function(message)
            logOnce(message, message)
        end)
    end
    local candidates = index[dir:lower()]
    if not candidates then return nil end
    local chosen = resolveStreetSource(candidates, activeModSet())
    resolvedSources[dir:lower()] = chosen or false
    if not chosen then
        logOnce("conflict:" .. dir, "street names source ambiguous or inactive: " .. dir .. "; keeping original")
        return nil
    end
    return chosen
end

local function currentTranslation(key)
    local lang = Translator.getLanguage():name()
    if lang == "CH" or lang == "CN" or lang == "JP" then return getTextOrNull(key) end
    return nil
end

Core.streetSource = function(dir)
    if type(dir) ~= "string" then return nil end
    local source = resolvedSources[dir:lower()]
    if source == nil then source = sourceForDirectory(dir) end
    return source or nil
end

-- 用一次性 scratch 讀原生 raw 快取計數（同下方顯示窗口的 scratch 用法，只讀不改）；讀不到回 nil。
local function scratchStreetCount(rel)
    local api
    local ok, count = pcall(function()
        api = UIWorldMap.new({}):getAPIv3():getStreetsAPI()
        api:addStreetData(rel)
        local data = api:getStreetDataByRelativeFileName(rel)
        return data and getStreets(data):size() or nil
    end)
    if api then pcall(function() api:clearStreetData() end) end
    return ok and count or nil
end

-- 作者自己的街道數：沒有 streets.xml＝0。讀不到回 nil＝狀態未知，補充道路不套。
local function upstreamStreetCount(dir)
    local rel = "media/maps/" .. dir .. "/streets.xml"
    if not fileExists(rel) then return 0 end
    return scratchStreetCount(rel)
end

-- 世界實際載入的地圖目錄（主檔 getLoadedMapDirs＝引擎 lot dirs）→ 優先序（1＝最高），鍵轉小寫；
-- 只差大小寫的目錄取較高的那個。拿不到＝目錄未就緒，回 nil。
local function loadedDirPriority()
    if type(Core.getLoadedMapDirs) ~= "function" then return nil end
    local ok, dirs = pcall(Core.getLoadedMapDirs)
    if not ok or type(dirs) ~= "table" then return nil end
    local out, any = {}, false
    for d, idx in pairs(dirs) do
        if type(d) == "string" and type(idx) == "number" then
            local low = d:lower()
            if not out[low] or idx < out[low] then out[low] = idx end
            any = true
        end
    end
    return any and out or nil
end

-- 藏原版道路（registerMaps 條目的 hideVanillaRoads＝世界座標矩形清單 { x1, y1, x2, y2 }，含左上、不含右下）：
-- 這張地圖載入時，矩形裡的原版道路不畫、不導航。寫錯只丟掉這個欄位，圖片與其他街道資料照用。
local function validHideRects(rects, bounds)
    if type(rects) ~= "table" or #rects < 1 or #rects > 64 then return false end
    for i = 1, #rects do
        local r = rects[i]
        if type(r) ~= "table" or #r ~= 4 then return false end
        for k = 1, 4 do
            if type(r[k]) ~= "number" or bounds and (k < 3 and r[k] < bounds[k] or k > 2 and r[k] > bounds[k]) then return false end
        end
        for k = 1, 2 do
            local side = r[k + 2] - r[k]
            -- 座標範圍同路網；NaN／無限大也落在這裡
            if not (r[k] >= -32768 and r[k + 2] <= 262143 and side >= 1 and side <= 2048) then return false end
        end
    end
    return true
end

-- 矩形碰到的地塊（256 格一塊）是不是每一塊 dir 都有：沒有的那塊，地面一定不是它的。
local function ownsLand(dir, r)
    for ly = math.floor(r[2] / 256), math.ceil(r[4] / 256) - 1 do
        for lx = math.floor(r[1] / 256), math.ceil(r[3] / 256) - 1 do
            if not fileExists("media/maps/" .. dir .. "/" .. lx .. "_" .. ly .. ".lotheader") then return false end
        end
    end
    return true
end

-- hideEntries＝寫對的條目（nil＝還沒掃）；hideState＝這個世界的判定（nil＝還沒判、false＝沒有要藏的）。
local hideEntries, hideState
local function resolveHiddenRoads()
    if not hideEntries then
        hideEntries = {}
        for _, pack in ipairs(Core.registeredPacks or {}) do
            for _, entry in ipairs(pack.entries) do
                if entry.hideVanillaRoads ~= nil then
                    if type(entry.mapDir) == "string" and entry.mapDir ~= ""
                        and validHideRects(entry.hideVanillaRoads, entry.bounds) then
                        hideEntries[#hideEntries + 1] = entry
                    else
                        logOnce("hide-invalid:" .. pack.owner .. ":" .. tostring(entry.mapDir),
                            "invalid hideVanillaRoads from " .. pack.owner .. " for " .. tostring(entry.mapDir) .. "; ignored")
                    end
                end
            end
        end
    end
    if not hideEntries[1] then return false end
    local loaded = loadedDirPriority()
    if not loaded then return nil end -- 目錄未就緒：先不藏、不記住，下次再判
    local active, rects, vanilla = activeModSet(), {}, loaded["muldraugh, ky"] or math.huge
    for _, entry in ipairs(hideEntries) do
        -- 引擎逐格合併地圖（CellLoader.java:379-404）：原版每一格都有地面，排在上面時看到的是原版的地；其他地圖有沒有蓋住
        -- 這一塊從地塊檔看不出來，不管（同一塊地塊兩張圖各佔一邊很常見）
        if (loaded[entry.mapDir:lower()] or math.huge) < vanilla and (entry.mapMod == nil or active[entry.mapMod]) then
            for _, r in ipairs(entry.hideVanillaRoads) do
                if ownsLand(entry.mapDir, r) then
                    rects[#rects + 1] = r
                else
                    local at = entry.mapDir .. " { " .. r[1] .. ", " .. r[2] .. ", " .. r[3] .. ", " .. r[4] .. " }"
                    logOnce("hide-land:" .. at, "hideVanillaRoads for " .. at .. " reaches a 256-square lot that map does not have; ignored")
                end
            end
        end
    end
    return rects[1] and rects or false
end

-- 這個世界要藏哪幾塊矩形裡的原版道路；沒有回 nil。
Core.hiddenRoads = function()
    if hideState == nil then hideState = resolveHiddenRoads() end
    return hideState or nil
end

-- 預設補充道路可附一份 alternate：另一份完整補線（含預設那些路），同目錄、同作者街道數，
-- 不可巢狀；absentMapDir＝它要替代的另一張地圖目錄。
local function validAlternate(alt, sup, mapMod, dir)
    return validSupplement(alt, mapMod, dir) and alt.alternate == nil
        and alt.upstreamStreetCount == sup.upstreamStreetCount
        and alt.file:lower() ~= sup.file:lower()
        and type(alt.absentMapDir) == "string" and alt.absentMapDir ~= ""
        and alt.absentMapDir:lower() ~= dir:lower()
end

-- 每個目錄只驗一次（檔案與啟用清單在同一次 Lua 載入內不變；回主選單引擎會重載 Lua，快取隨之重建）：false＝整份不套；
-- 否則 { default＝sup 或 false（缺檔）, alternate＝alt 或 false, altCounted＝alt 條數已核對 }。
-- 作者一改 streets.xml（街道數不同）整份停用（alternate 綁同一街道數），改回作者資料。
local function checkSupplement(dir, key)
    local source = Core.streetSource(dir)
    local sup = source and source.supplement
    if sup == nil then return false end
    if not validSupplement(sup, source.mapMod, dir) then
        logOnce("supplement-invalid:" .. key, "street supplement invalid for " .. dir .. "; ignored")
        return false
    end
    local count = upstreamStreetCount(dir)
    if count ~= sup.upstreamStreetCount then
        logOnce("supplement-pin:" .. key, "street supplement disabled for " .. dir
            .. ": author street data changed (expected " .. sup.upstreamStreetCount
            .. " streets, found " .. tostring(count) .. ")")
        return false
    end
    local default, alt = sup, sup.alternate
    if not fileExists(sup.file) then
        logOnce("supplement-file:" .. sup.file:lower(), "street supplement file missing: " .. sup.file)
        default = false
    end
    if alt ~= nil and not validAlternate(alt, sup, source.mapMod, dir) then
        logOnce("supplement-alt-invalid:" .. key, "street supplement alternate invalid for " .. dir .. "; ignored")
        alt = nil
    elseif alt ~= nil and not fileExists(alt.file) then
        logOnce("supplement-file:" .. alt.file:lower(), "street supplement file missing: " .. alt.file)
        alt = nil
    end
    if not default and not alt then return false end
    return { default = default, alternate = alt or false, altCounted = false }
end

-- 這個世界要掛的補充道路（只會是 default 或 alternate 其中一份，不混用）；否則 nil。
-- alternate 只在世界確實載了本目錄、且沒載 absentMapDir 時整份取代預設；判定只看世界實際載入的
-- 目錄，不看訂閱、啟用清單或檔案存在（啟用了但 Map= 沒載＝沒載）。目錄未就緒先回預設、不記住，
-- 下次再判；判定每個世界記一次，換世界由 OnInitWorld 清掉。
local supplementChecked, supplementState = {}, {}
Core.streetSupplement = function(dir)
    if type(dir) ~= "string" then return nil end
    local key = dir:lower()
    local state = supplementState[key]
    if state ~= nil then return state or nil end
    local checked = supplementChecked[key]
    if checked == nil then
        checked = checkSupplement(dir, key)
        supplementChecked[key] = checked
    end
    if not checked then
        supplementState[key] = false
        return nil
    end
    state = checked.default
    local alt = checked.alternate
    if alt then
        local loaded = loadedDirPriority()
        if not loaded then return state or nil end
        if loaded[key] and not loaded[alt.absentMapDir:lower()] then
            -- 條數只在第一次選到時核對（多數玩家兩張都載、用不到它）；不符＝整份不用，維持預設。
            if not checked.altCounted then
                checked.altCounted = true
                local count = scratchStreetCount(alt.file)
                if count ~= alt.roadCount then
                    logOnce("supplement-alt-count:" .. key, "street supplement alternate skipped for " .. dir
                        .. ": expected " .. alt.roadCount .. " roads, file has " .. tostring(count))
                    checked.alternate = false
                end
            end
            if checked.alternate then state = alt end
        end
        logOnce("supplement-choice:" .. key .. ":" .. tostring(state and state.file),
            "street supplement for " .. dir .. ": " .. (state == alt and ("alternate (" .. alt.absentMapDir
            .. " not loaded)") or "default") .. " " .. tostring(state and state.file))
    end
    supplementState[key] = state or false
    return state or nil
end
-- 判定以世界為界：回主選單時 IngameState.exit 會 LuaManager.init()＋LoadDirBase() 重載 Lua
-- （IngameState.java:999、1068，42.23.0），快取本來就隨之重建；這裡仍在每個世界開始時清一次，
-- 不靠重載時機。OnInitWorld 在引擎定好地圖目錄之後、建玩家與小地圖之前（IsoWorld.java:1918）；
-- OnGameStart 晚於小地圖 InitPlayer，會清掉新世界已用的判定。
Events.OnInitWorld.Add(function()
    for key in pairs(supplementState) do supplementState[key] = nil end
    hideState = nil
end)

-- 完整補線互斥：alternate 使用中時，它取代的 absentMapDir 沒列在世界目錄裡，第三方 loader 仍可能經
-- MapUtils.initDirectoryStreetData 替它補載作者街道（Dirkerdam Map Fix 的 OnGameBoot wrapper：Fix 目錄沒列進
-- Map= 就在本體之後載 Fix 的 streets.xml）。兩份同掛＝hover 撿到作者舊線、導航把它當未知容器併進路網。
-- 回傳選了 alternate 的本體目錄＝這個目錄的街道不載（選得到 alternate 就表示這個目錄不在世界目錄裡）。
-- 只有被登記為 absentMapDir 的目錄才讀世界目錄（地圖初始化逐目錄呼叫，不為每個目錄問引擎）；
-- 目錄讀不到照常載入（streetSupplement 同樣先用預設）。
local function replacedByAlternate(dir)
    local low = dir:lower()
    Core.streetSource(dir) -- 建來源索引
    local declared = false
    for _, candidates in pairs(index or {}) do
        for _, c in ipairs(candidates) do
            local alt = type(c.supplement) == "table" and c.supplement.alternate
            if type(alt) == "table" and type(alt.absentMapDir) == "string" and alt.absentMapDir:lower() == low then
                declared = true
            end
        end
    end
    if not declared or type(Core.getLoadedMapDirs) ~= "function" then return nil end
    local ok, dirs = pcall(Core.getLoadedMapDirs)
    if not ok or type(dirs) ~= "table" then return nil end
    for d in pairs(dirs) do
        local sup = type(d) == "string" and Core.streetSupplement(d)
        local checked = sup and supplementChecked[d:lower()]
        if checked and rawequal(sup, checked.alternate) and sup.absentMapDir:lower() == low then return d end
    end
    return nil
end

-- 顯示譯名不影響 raw 原名與道路型別辨識。
Core.streetDisplayName = function(original, dir)
    local source = Core.streetSource(dir)
    local key = source and source.names and source.names[original]
    if not key then
        local sup = Core.streetSupplement(dir)
        key = sup and sup.names[original] or nil
    end
    if not key and type(dir) == "string" and dir:lower() == "muldraugh, ky" then
        return translateStreetName(original, "UI_WorldMapStreet_" .. original, getTextOrNull)
    end
    local shown = translateStreetName(original, key, currentTranslation)
    -- 地圖作者把街名寫成翻譯代號時，引擎畫路名會查作者附的 MapLabel.json（WorldMapStreet.java:178、
    -- Translator.java:473，42.23.0）；這裡查同一份，搜尋與導航才不會顯示代號。
    if shown == original and original:find("^MapLabel_") then
        return translateStreetName(original, original, getTextOrNull)
    end
    return shown
end

local origInit = MapUtils and MapUtils.initDirectoryStreetData
if type(origInit) ~= "function" then
    print("[MinidoracatMiniMap] StreetData DISABLED: directory loader unavailable")
    return
end

-- change.width＝套用後的路寬、originalWidth＝raw 路寬（省略＝不換路寬）；split 副本照抄路寬
-- （WorldMapStreet.java:630），所以換路寬和改點列一樣只在窗口內做、結束還原。
local function applyChange(change)
    local street = change.street
    if change.replacement then
        Core.replaceStreetPoints(street, change.replacement)
        if street:getWidth() ~= change.width then street:setWidth(change.width) end
        change.pointsApplied = true
    end
    street:setUntranslatedText(change.translated)
    if street:getUntranslatedText() == "" and change.translated ~= "" then
        rejectedText[change.translated] = true
        street:setUntranslatedText(change.original)
    end
    change.translated = street:getUntranslatedText()
    street:clipToObscuredCells()
end

-- changes.hidden＝藏路時換進 raw 清單的副本：{ at＝原件的序號, old＝原件, new＝副本 }，沒有 at＝接在尾端的其餘幾截。
-- 只動清單、不呼叫 owner 的 addStreet／removeStreet：不改 lookup 與 changeCount（WorldMapStreets.java:70-101），
-- combine 逐條複製清單裡的 split（:266-317），原件的點列完全沒動。on＝換進去，否則換回原件。
local function swapHidden(changes, on)
    local hidden = changes.hidden
    if not hidden then return end
    for i = on and 1 or #hidden, on and #hidden or 1, on and 1 or -1 do
        local h = hidden[i]
        local ok, err = pcall(function()
            if h.at then
                hidden.streets:set(h.at, on and h.new or h.old)
            elseif on then
                hidden.streets:add(h.new)
            else
                hidden.streets:remove(h.new)
            end
        end)
        if not ok then logOnce("hide-swap", "hidden road swap failed: " .. tostring(err)) end
    end
end

local function restoreChanges(changes)
    if not changes then return end
    swapHidden(changes, false)
    changes.hidden = nil -- 這個窗口結束了：之後的巢狀載入不能再把副本換回來
    for i = #changes, 1, -1 do
        local change = changes[i]
        local ok, err = pcall(function()
            if change.replacement and (not change.pointsApplied
                or Core.matchesStreetRepair(change.street, change.width, change.replacement)) then
                Core.replaceStreetPoints(change.street, change.originalPoints)
                local width = change.originalWidth or change.width
                if change.street:getWidth() ~= width then change.street:setWidth(width) end
            end
            if change.street:getUntranslatedText() == change.translated then
                change.street:setUntranslatedText(change.original)
            end
            change.street:clipToObscuredCells()
        end)
        if not ok then logOnce("restore", "street data restore failed: " .. tostring(err)) end
    end
end

local function suspendWindow(parent, suspended)
    swapHidden(parent, false)
    for i = #parent, 1, -1 do
        local old = parent[i]
        local current = old.street:getUntranslatedText()
        local ownsPoints = old.replacement and old.pointsApplied
            and Core.matchesStreetRepair(old.street, old.width, old.replacement)
        local name = current == old.translated and old.original or current
        if ownsPoints or name ~= current then
            -- 反向交易：先還原外層，inner 完成後 restoreChanges 會恢復外層窗口。
            local change = {
                street = old.street, original = current, translated = name,
                replacement = ownsPoints and old.originalPoints,
                originalPoints = ownsPoints and old.replacement,
                width = old.originalWidth or old.width, originalWidth = old.width,
            }
            suspended[#suspended + 1] = change
            applyChange(change)
        end
    end
end

local function streetPoints(street)
    local pts = {}
    for i = 0, street:getNumPoints() - 1 do
        pts[#pts + 1] = street:getPointX(i)
        pts[#pts + 1] = street:getPointY(i)
    end
    return pts
end

-- 已知翻譯載體（主檔 Core.carrierStreets：統一漢化 B42Trans_CN 的 Riverside, KY/streets.xml）整包
-- 帶上一版官方街道。導航由 patch.legacy 在整包認證後升級；顯示端在副本建立窗口把完整指紋等於
-- 上一版官方的街暫換成現行幾何（加入玩家地圖時同步 combine 成顯示副本，隨後還原 raw，導航照舊
-- 讀 raw 自行升級），小地圖與世界地圖、目錄 loader 與兜底載入都走這裡。只認已知載體＋其 MOD
-- 啟用中：真正的地圖 MOD 自帶的舊版副本不動（它的路可能本來就該照舊線）。
local function activeCarrierFile(file)
    local list = Core.carrierStreets
    if type(list) ~= "table" or type(file) ~= "string" then return false end
    local low = file:lower()
    for _, carrier in ipairs(list) do
        if carrier.langs and type(carrier.file) == "string" and carrier.file:lower() == low then
            local mods = getActivatedMods()
            for i = 0, mods:size() - 1 do
                if mods:get(i) == carrier.mod then return true end
            end
            return false
        end
    end
    return false
end

local legacyCounts
local function legacyGeometryChanges(data, changes)
    local patch, nav = MinidoracatMiniMapRoadPatches, Core.NavRouteCore
    local legacy = type(patch) == "table" and type(patch.legacy) == "table"
        and type(patch.geometrySet) == "table" and patch.legacy
    if not (legacy and nav) then return 0 end
    if not legacyCounts then
        legacyCounts = {}
        for key in pairs(legacy) do
            local count = type(key) == "string" and tonumber(key:match("^(%d+):"))
            if count then legacyCounts[count] = true end
        end
    end
    local streets, upgraded = getStreets(data), 0
    for i = 0, streets:size() - 1 do
        local street = streets:get(i)
        if legacyCounts[street:getNumPoints()] then -- 點數先篩，其餘街只花一次跨界呼叫
            local points, width = streetPoints(street), street:getWidth()
            local entry = legacy[nav.fingerprintKey({ pts = points, width = width }) or ""]
            if type(entry) == "table" and entry.width == width
                and patch.geometrySet[nav.fingerprintKey(entry) or ""] then
                local original = street:getUntranslatedText() or ""
                local change = {
                    street = street, original = original, translated = original,
                    replacement = entry.pts, originalPoints = points, width = width,
                }
                changes[#changes + 1] = change
                applyChange(change)
                upgraded = upgraded + 1
            end
        end
    end
    return upgraded
end

-- 把矩形裡的原版道路從這個顯示窗口拿掉（疊在改名、修路、舊幾何升級之後）：路中間挖空會剩兩截，一條 raw 只能
-- 給一條折線，所以用副本換掉原件、其餘幾截接在清單尾端。file＝官方檔時整份都是原版道路；別的檔只動照抄原版幾何的路（同
-- NavCore.hiddenRows），carrier＝已知翻譯載體，另認鐵路（指紋表不收鐵路）。
local function hideRoads(data, file, changes, carrier)
    local rects, nav = Core.hiddenRoads(), Core.NavRouteCore
    if not (rects and nav) then return end
    local streets = getStreets(data)
    local hidden, vanilla = { streets = streets }, file:lower() == "media/maps/muldraugh, ky/streets.xml"
    changes.hidden = hidden
    for i = 0, streets:size() - 1 do
        local street = streets:get(i)
        local points = streetPoints(street)
        local parts = nav.rectParts(points, rects)
        if parts and (vanilla or carrier and nav.isRailroadStreet(street:getUntranslatedText(), points[1], points[2])
            or nav.isVanillaRoad({ pts = points, width = street:getWidth() }, MinidoracatMiniMapRoadPatches)) then
            local pieces = nav.keptPieces(points, parts)
            -- 整條都藏：退化成點，原生 Clipper 不產生副本（同 hideLabel）
            if not pieces[1] then pieces[1] = { points[1], points[2], points[1], points[2] } end
            for k = 1, #pieces do
                local copy = street:createCopy(street:getOwner())
                Core.replaceStreetPoints(copy, pieces[k])
                copy:clipToObscuredCells()
                hidden[#hidden + 1] = { at = k == 1 and i or nil, old = street, new = copy }
                if k == 1 then streets:set(i, copy) else streets:add(copy) end
            end
        end
    end
    if hidden[1] then logOnce("hide:" .. file, "vanilla roads hidden by map packs in " .. file .. " street labels") end
end

-- 補充道路的檔案不在 media/maps/<dir>/ 之下，引擎不會依地圖優先序裁切它
-- （WorldMapStreets.initObscuredCells 以檔案絕對路徑判定所屬地圖目錄）。外框涉及的
-- 300 格只要有一格被別的地圖勝出，就把路名退化成不產生副本的點（同 hideLabel 手法）；
-- 導航另由路網建置的 cell winner 以 src 裁切，不受這裡影響。
-- priority（只有 alternate 完整檔傳）＝小寫目錄→優先序：本目錄缺該格對角 lot 時 winner 會落到
-- 優先序更低的地圖（常是原版），那不是真的被蓋住，不藏；優先序高於本目錄的地圖照樣藏。
local function supplementVisible(street, dir, winner, priority)
    if not winner then return true end
    local x0, y0 = street:getPointX(0), street:getPointY(0)
    local x1, y1 = x0, y0
    for i = 1, street:getNumPoints() - 1 do
        local x, y = street:getPointX(i), street:getPointY(i)
        if x < x0 then x0 = x elseif x > x1 then x1 = x end
        if y < y0 then y0 = y elseif y > y1 then y1 = y end
    end
    local low = dir:lower()
    local own = priority and priority[low]
    for cy = math.floor(y0 / 300), math.floor(y1 / 300) do
        for cx = math.floor(x0 / 300), math.floor(x1 / 300) do
            local owner = winner(cx, cy)
            if owner and owner:lower() ~= low then
                local rank = own and priority[owner:lower()]
                if not (rank and rank > own) then return false end
            end
        end
    end
    return true
end

-- addon 補充道路掛進玩家地圖：與作者 streets.xml 同一套顯示窗口（scratch 暫改 raw 譯名
-- → 目標地圖 addStreetData 建副本 → 還原），hover、搜尋、導航都讀同一個容器。
-- 檔案條數與 roadCount 不符＝生成物不一致，整份不掛（fail-closed）。
local function loadStreetSupplement(mapUI, directory, lang)
    local dir = type(directory) == "string" and directory:match("^media/maps/(.+)$") or nil
    local sup = dir and Core.streetSupplement(dir)
    if not sup then return end
    local targetAPI = mapUI.javaObject:getAPIv3():getStreetsAPI()
    -- 已掛過任一份（預設或 alternate）就不再掛：同一張地圖不能兩份混用。
    local checked = supplementChecked[dir:lower()]
    for _, variant in ipairs({ checked.default, checked.alternate }) do
        if variant and targetAPI:getStreetDataByRelativeFileName(variant.file) then return end
    end
    local winner = mapUI._minidoracatStreetReferenceWinner
    if not winner and Core.makeStreetWinner then
        winner = Core.makeStreetWinner()
        mapUI._minidoracatStreetReferenceWinner = winner
    end
    -- 只有 alternate 完整檔放寬低優先序地圖的遮蔽；目錄每次掛載讀一次，不逐條讀。
    local priority = winner and sup == checked.alternate and loadedDirPriority() or nil
    local translate = lang == "CH" or lang == "CN" or lang == "JP"
    local changes, scratchAPI, hidden = {}, nil, 0
    local ok, err = pcall(function()
        scratchAPI = UIWorldMap.new({}):getAPIv3():getStreetsAPI()
        scratchAPI:addStreetData(sup.file)
        local data = scratchAPI:getStreetDataByRelativeFileName(sup.file)
        if not data then error("native street data unavailable") end
        local streets = getStreets(data)
        if streets:size() ~= sup.roadCount then
            error("expected " .. sup.roadCount .. " roads, file has " .. streets:size())
        end
        for i = 0, streets:size() - 1 do
            local street = streets:get(i)
            local original = street:getUntranslatedText() or ""
            local translated = translate
                and translateStreetName(original, sup.names[original], getTextOrNull) or original
            local replacement, originalPoints
            if not supplementVisible(street, dir, winner, priority) then
                originalPoints = streetPoints(street)
                replacement = { originalPoints[1], originalPoints[2], originalPoints[1], originalPoints[2] }
                hidden = hidden + 1
            end
            if translated ~= original or replacement then
                local change = {
                    street = street, original = original, translated = translated,
                    replacement = replacement, originalPoints = originalPoints,
                    width = replacement and street:getWidth(),
                }
                changes[#changes + 1] = change
                applyChange(change)
            end
        end
        hideRoads(data, sup.file, changes, false)
        targetAPI:addStreetData(sup.file)
    end)
    restoreChanges(changes)
    if scratchAPI then pcall(function() scratchAPI:clearStreetData() end) end
    if ok then
        logOnce("supplement:" .. dir .. ":" .. sup.file .. ":" .. lang, "street supplement loaded: " .. dir .. " ("
            .. sup.roadCount .. " roads, " .. lang
            .. (hidden > 0 and (", " .. hidden .. " labels under other maps") or "") .. ")")
    else
        logOnce("supplement-load:" .. dir, "street supplement skipped for " .. dir .. ": " .. tostring(err))
    end
end

function MapUtils.initDirectoryStreetData(mapUI, directory)
    local mapDir = type(directory) == "string" and directory:match("^media/maps/(.+)$") or nil
    if mapDir then
        local okReplaced, replacedBy = pcall(replacedByAlternate, mapDir)
        if not okReplaced then
            logOnce("supplement-replaced-error", "street supplement exclusivity check failed: " .. tostring(replacedBy))
        elseif replacedBy then
            logOnce("supplement-replaced:" .. mapDir:lower(), "street data skipped: " .. mapDir
                .. " (not a loaded map directory; the alternate supplement of " .. replacedBy .. " replaces it)")
            return
        end
    end
    local lang = Translator.getLanguage():name()
    local translate = lang == "CH" or lang == "CN" or lang == "JP"
    local changes, scratchAPI, window, parent, suspended = {}, nil, nil, nil, nil
    local prepared, prepareErr = pcall(function()
        local dir = type(directory) == "string" and directory:match("^media/maps/(.+)$") or nil
        local source = sourceForDirectory(dir)
        local carrier = dir and not source and activeCarrierFile(directory .. "/streets.xml")
        local sourced = source and (source.repairs or translate and source.names)
        if not (carrier or sourced or dir and Core.hiddenRoads()) then return end
        local names = source and source.names
        local relative = directory .. "/streets.xml"
        if not fileExists(relative) then return end
        local targetAPI = mapUI.javaObject:getAPIv3():getStreetsAPI()
        -- 不清除／重組已存在的玩家地圖副本；第三方已先載入者維持原狀。
        if targetAPI:getStreetDataByRelativeFileName(relative) then return end
        -- 一次性 scratch 不加入 UIManager，不 render/pick；僅取得原生 raw 快取。
        -- vanilla 建構用例：ISWorldMap.lua stashMapBoundsUI。
        local scratch = UIWorldMap.new({})
        scratchAPI = scratch:getAPIv3():getStreetsAPI()
        scratchAPI:addStreetData(relative)
        local data = scratchAPI:getStreetDataByRelativeFileName(relative)
        if not data then error("native street data unavailable") end
        -- 顯示抑制屬於特定 map；重入不能借用外層的隱藏結果。
        window, parent = data, inFlight[data]
        inFlight[data] = changes
        if parent then
            suspended = {}
            suspendWindow(parent, suspended)
        end
        local streets = getStreets(data)
        if carrier then
            local upgraded = legacyGeometryChanges(data, changes)
            logOnce("carrier-display:" .. dir, "street carrier display: " .. dir .. " upgraded "
                .. upgraded .. " previous-official street geometries")
        end
        for i = 0, sourced and streets:size() - 1 or -1 do
            local street = streets:get(i)
            local original = street:getUntranslatedText() or ""
            local repair = Core.streetRepair and Core.streetRepair(street, dir, i)
            local newWidth = repair and repair.replacementWidth
            -- 只換路寬時以原點列當 replacement，沿用同一套套用／還原／巢狀窗口邏輯。
            local replacement = repair and (repair.replacementPoints or (newWidth and repair.expectedPoints))
            local translated = translate and translateStreetName(original, names and names[original], getTextOrNull) or original
            local hidden = repair and repair.hideLabel and Core.canHideStreetLabel
                and Core.canHideStreetLabel(repair, mapUI, dir, translated)
            if hidden then
                -- 退化顯示路徑使原生 Clipper 不產生重複副本；不是刪除 raw／導航道路。
                -- 不用空名稱，避免 pickStreet 選到一個空的 hover 標籤框。
                local x, y = repair.expectedPoints[1], repair.expectedPoints[2]
                replacement = { x, y, x, y }
            end
            if translated ~= original or replacement then
                local change = {
                    street = street, original = original, translated = translated,
                    replacement = replacement, originalPoints = replacement and repair.expectedPoints,
                    width = replacement and (newWidth or repair.expectedWidth),
                    originalWidth = replacement and repair.expectedWidth,
                }
                changes[#changes + 1] = change
                applyChange(change)
            end
        end
        if sourced then
            logOnce("loaded:" .. dir .. ":" .. lang,
                "street data prepared: " .. dir .. " (" .. lang .. ", " .. #changes .. " display changes)")
        end
        hideRoads(data, relative, changes, carrier)
    end)
    -- prepare 失敗時先回到 raw，再呼叫原 loader；此時外層窗口仍保持暫停。
    if not prepared then
        restoreChanges(changes)
        logOnce("prepare", "street data unavailable: " .. tostring(prepareErr) .. "; using original loader")
    end
    local loaded, result = pcall(origInit, mapUI, directory)
    if prepared then restoreChanges(changes) end
    restoreChanges(suspended)
    if parent then swapHidden(parent, true) end
    if scratchAPI then
        -- 只清從未顯示、永不重用的 scratch（WorldMap.java:241-248 removeListener）。
        -- 死 lookup 隨 scratch 回收；絕不清玩家 map，也不呼叫 editor setter 標 dirty。
        local ok, err = pcall(function() scratchAPI:clearStreetData() end)
        if not ok then logOnce("cleanup", "street names scratch cleanup failed: " .. tostring(err)) end
    end
    if window then inFlight[window] = parent end
    if not loaded then error(result) end
    local okSupplement, supplementErr = pcall(loadStreetSupplement, mapUI, directory, lang)
    if not okSupplement then
        logOnce("supplement-error", "street supplement failed: " .. tostring(supplementErr))
    end
    return result
end

-- 已知載體的兜底載入（主檔 ensureStreetData：地圖清單沒有載體目錄時直接 addStreetData）：
-- 同一個顯示窗口，副本建好後還原 raw。另一個窗口正改同一份 raw 時不疊加，照原樣載入。
-- 有要藏的路時，主檔退回官方英文檔也走這裡。
Core.addCarrierStreetData = function(mapUI, file)
    local targetAPI = mapUI.mapAPI:getStreetsAPI()
    local changes, scratchAPI, upgraded = {}, nil, 0
    local prepared, prepareErr = pcall(function()
        scratchAPI = UIWorldMap.new({}):getAPIv3():getStreetsAPI()
        scratchAPI:addStreetData(file)
        local data = scratchAPI:getStreetDataByRelativeFileName(file)
        if not data then error("native street data unavailable") end
        if inFlight[data] then return end
        upgraded = legacyGeometryChanges(data, changes)
        hideRoads(data, file, changes, true)
    end)
    if not prepared then
        restoreChanges(changes)
        logOnce("carrier-prepare", "street carrier display unavailable: " .. tostring(prepareErr))
    end
    local loaded, err = pcall(function() targetAPI:addStreetData(file) end)
    if prepared then restoreChanges(changes) end
    if scratchAPI then pcall(function() scratchAPI:clearStreetData() end) end
    if upgraded > 0 then
        logOnce("carrier-display:" .. file, "street carrier display: " .. file .. " upgraded "
            .. upgraded .. " previous-official street geometries")
    end
    if not loaded then error(err) end
end
print("[MinidoracatMiniMap] StreetData armed (names, independent repairs, supplements and carrier geometry)")
