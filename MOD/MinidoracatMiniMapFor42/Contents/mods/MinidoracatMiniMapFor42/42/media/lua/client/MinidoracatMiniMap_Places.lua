-- MinidoracatMiniMap_Places.lua
-- 家與收藏點：每位本機玩家一份，存在玩家電腦的帳號檔（多人每個伺服器帳號一份、單機每個存檔
-- 一份，見 placesPath），角色死亡後新角色照樣讀得到。「家」是收藏中被標記的那一筆。回家＝
-- 把行程取代成單站並立即導航，只有會丟掉 2 個以上待前往站（或行程資料損壞）時才經既有確認面板。
-- 行程寫入仍只走 Core.navSetTarget／navPromptTarget；本檔不碰行程內部。
-- PZ API：cacheFileExists／getFileReader／getFileWriter（LuaManager.java:5544-5550、5936-5964、
-- 6727-6763）；getWorld():getGameMode()／getWorld()（IsoWorld.java:541、3208）；舊版搬移用
-- getModData／transmitModData（同 _Itinerary.lua）；ISTextBox（ISAnimalUI.lua:459-469 改名用例，
-- maxChars 由 ISTextBox.lua:178 擋 OK）；ISToolTip＋notAvailable（原版右鍵慣例）；地圖符號的貼圖路徑
-- MapSymbolDefinitions.getSymbolById／getTexturePath（zombie/worldMap/symbols/MapSymbolDefinitions.java:62、85）。
-- 每筆可自選圖標、顏色、大小（2026-12-24 核准）；新增／編輯視窗在 _PlaceEditor.lua。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) or Core.placesState then return end
local API = MinidoracatMiniMapAPI
local DATA_KEY = "MinidoracatMiniMapPlaces" -- 舊版存在角色 modData 的鍵：只剩搬移用（loadState）
local SCHEMA, MAX_LABEL = 2, 128
local MAX_COORD, MAX_INTEGER = 1e9, 9007199254740991
local HOME_RADIUS2 = 25 -- 與行程到站判定同為 5 格
local slots, warned = {}, {}
local sequence = 0

local function validPlayerNum(pn)
    return type(pn) == "number" and pn == pn and pn >= 0 and pn <= 3 and pn % 1 == 0
end
local function integer(value)
    return type(value) == "number" and value == value and value >= 1
        and value < MAX_INTEGER and value % 1 == 0
end
local function coordinate(value)
    return type(value) == "number" and value == value and value >= -MAX_COORD and value <= MAX_COORD
end
-- nil／空白＝無名；回 (label|nil, ok)。長度以 Kahlua String.len（UTF-16 units）計
local function cleanLabel(label)
    if label == nil then return nil, true end
    if type(label) ~= "string" then return nil, false end
    label = label:match("^%s*(.-)%s*$")
    if label == "" then return nil, true end
    return label, #label <= MAX_LABEL
end
-- 每筆選用的樣式三欄（沒有＝預設）。icon 只驗前綴與長度，不驗圖在不在：提供符號的 MOD 移除時 id 要留著，
-- 裝回來就恢復
local function validStyle(style)
    local icon, color, size = style.icon, style.color, style.size
    return (icon == nil or type(icon) == "string" and #icon <= 128
            and (icon:find("^ui:.") or icon:find("^poi:.") or icon:find("^sym:.")) ~= nil)
        and (color == nil or type(color) == "string" and color:find("^%x%x%x%x%x%x$") ~= nil)
        and (size == nil or type(size) == "number" and size >= 50 and size <= 300 and size % 1 == 0)
end
local function warn(pn, kind, err)
    local key = kind .. tostring(pn) .. tostring(err)
    if warned[key] then return end
    warned[key] = true
    print("[MinidoracatMiniMap] Places " .. kind .. ": " .. tostring(err))
end
local function serial()
    sequence = sequence + 1
    return sequence
end
local function emptyState()
    return { revision = serial(), count = 0, nextId = 1, places = {} }
end
local function copyState(state)
    local out = { revision = state.revision, count = state.count, nextId = state.nextId,
        homeId = state.homeId, places = {} }
    for i = 1, state.count do
        local p = state.places[i]
        out.places[i] = { id = p.id, x = p.x, y = p.y, label = p.label,
            icon = p.icon, color = p.color, size = p.size }
    end
    return out
end
local function indexOf(state, id)
    for i = 1, state.count do if state.places[i].id == id then return i end end
    return nil
end

-- 載回整份驗證：任何一筆不合即整份拒收（不偷偷裁掉壞筆）。較新 schema 回 unsupported，
-- 之後拒絕寫入，避免降級時用舊格式覆蓋新資料。
local function validate(value)
    if type(value) ~= "table" then return nil, "invalid" end
    local schema = rawget(value, "schemaVersion")
    if type(schema) == "number" and schema > SCHEMA then return nil, "unsupported" end
    if schema ~= 1 and schema ~= SCHEMA then return nil, "invalid" end
    local rows, nextId, homeId = rawget(value, "places"), rawget(value, "nextId"), rawget(value, "homeId")
    if type(rows) ~= "table" or not integer(nextId) then return nil, "invalid" end
    local count = 0
    for key in pairs(rows) do
        if not integer(key) then return nil, "invalid" end
        count = count + 1
    end
    local state = { count = count, nextId = nextId, places = {} }
    local seen = {}
    for i = 1, count do
        local row = rawget(rows, i)
        if type(row) ~= "table" then return nil, "invalid" end
        local id, x, y = rawget(row, "id"), rawget(row, "x"), rawget(row, "y")
        local label, ok = cleanLabel(rawget(row, "label"))
        local place = { id = id, x = x, y = y, label = label,
            icon = rawget(row, "icon"), color = rawget(row, "color"), size = rawget(row, "size") }
        if not integer(id) or seen[id] or id >= nextId or not coordinate(x) or not coordinate(y)
            or not ok or not validStyle(place) then return nil, "invalid" end
        seen[id] = true
        state.places[i] = place
    end
    if homeId ~= nil and not seen[homeId] then return nil, "invalid" end
    state.homeId = homeId
    return state
end

-- 帳號檔（2026-10-14 設計稿 minimap-account-places-1014 作答：存在玩家電腦、只存家與收藏、
-- 單機每個存檔一份）：MinidoracatMiniMap/places/<模式>/<世界>_p<pn>.txt。
-- <模式>/<世界> 就是存檔資料夾 Saves/<模式>/<世界>（ZomboidFileSystem.getCurrentSaveDir）；MP 客戶端
-- 的世界名是 <IP>_<埠>_<帳號 MD5>（GameClient.doConnect，ConnectToServerState 經 createWorld 消毒），
-- 所以多人每個伺服器帳號一份，同原版私人地圖標記 map_symbols.bin；死亡重生的新角色讀同一檔。
-- 檔名轉義與寫檔（fileKey／writeSafe）在 shared/MinidoracatMiniMap_RoadCodec.lua，讀檔（readSafe）在
-- shared/MinidoracatMiniMap_ClearedCodec.lua，和其他帳號檔共用：先寫 .bak.txt 再寫主檔、讀回全等才算
-- 寫成，主檔壞了讀備份；路徑含 / \ ".." 可逆轉義。
local Codec = MinidoracatMiniMapRoadCodec
local fileKey = Codec.fileKey
local function placesPath(pn)
    local world = getWorld()
    return "MinidoracatMiniMap/places/" .. fileKey(world:getGameMode()) .. "/"
        .. fileKey(world:getWorld()) .. string.format("_p%d.txt", pn)
end

-- 檔案格式（UTF-8，tab 分欄）：第一行 MMPLACES、版本、nextId、家的 id（無家留空）；每筆一行
-- id、x、y、名稱（名稱的 % tab CR LF 寫成 %25 %09 %0d %0a）；最後一行 END 與筆數。讀回交給
-- validate()：缺 END 或筆數不符（寫到一半）＝壞資料；版本較新只看第一行＝unsupported。
-- 版本 2 每筆多三欄：圖標（轉義同名稱）、顏色、大小，空字串＝預設。沒有任何一筆自訂就照舊寫版本 1，
-- 舊版 MOD 才讀得懂。
-- gsub 查表用整段比對、不用 capture：Kahlua 查不到時換成 capture 而不是原字串（StringLib.java:1434-1451）。
-- table.concat 一律給範圍（Kahlua # 不可信）。
local FILE_TAG = "MMPLACES"
local LABEL_ESC = { ["%"] = "%25", ["\t"] = "%09", ["\r"] = "%0d", ["\n"] = "%0a" }
local LABEL_UNESC = { ["%25"] = "%", ["%09"] = "\t", ["%0d"] = "\r", ["%0a"] = "\n" }
local ROW_V1 = "^([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)$"
local ROW_V2 = "^([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)$"
local function escapeText(text)
    return text and text:gsub("[%%\t\r\n]", LABEL_ESC) or ""
end
local function unescapeText(text)
    return text and text ~= "" and text:gsub("%%%x%x", LABEL_UNESC) or nil
end
local function schemaOf(state)
    for i = 1, state.count do
        local p = state.places[i]
        if p.icon or p.color or p.size then return SCHEMA end
    end
    return 1
end
local function encodeState(state)
    local n, schema = state.count, schemaOf(state)
    local lines = { FILE_TAG .. "\t" .. schema .. "\t" .. state.nextId .. "\t" .. (state.homeId or "") }
    for i = 1, n do
        local p = state.places[i]
        local line = p.id .. "\t" .. tostring(p.x) .. "\t" .. tostring(p.y) .. "\t" .. escapeText(p.label)
        if schema > 1 then
            line = line .. "\t" .. escapeText(p.icon) .. "\t" .. (p.color or "") .. "\t" .. (p.size or "")
        end
        lines[i + 1] = line
    end
    lines[n + 2] = "END\t" .. n
    return table.concat(lines, "\n", 1, n + 2)
end
local function decodeLines(lines, n)
    local head = n > 0 and lines[1] or ""
    local schema = tonumber(head:match("^" .. FILE_TAG .. "\t(%d+)"))
    if not schema then return nil end
    if schema > SCHEMA then return { schemaVersion = schema } end
    local nextId, homeId = head:match("^" .. FILE_TAG .. "\t%d+\t([^\t]*)\t([^\t]*)$")
    if not nextId or n < 2 or lines[n] ~= "END\t" .. (n - 2) then return nil end
    local rows = {}
    for i = 2, n - 1 do
        local id, x, y, label, icon, color, size = lines[i]:match(schema == 1 and ROW_V1 or ROW_V2)
        if not id then return nil end
        -- 數字欄壞了留原字串，交給 validate() 判 invalid
        rows[i - 1] = { id = tonumber(id) or id, x = tonumber(x) or x, y = tonumber(y) or y,
            label = unescapeText(label), icon = unescapeText(icon), color = color ~= "" and color or nil,
            size = size ~= "" and (tonumber(size) or size) or nil }
    end
    return { schemaVersion = schema, nextId = tonumber(nextId) or nextId,
        homeId = homeId ~= "" and (tonumber(homeId) or homeId) or nil, places = rows }
end
local ROOTS = " (under Zomboid/mod_storage/minidoracatminimapfor42 or Zomboid/Lua)" -- log 用：檔案在哪個資料夾
-- 給 readSafe 解一個檔：回 state／nil, reason（invalid、unsupported）
local function decodeState(lines, n)
    local value = decodeLines(lines, n)
    if not value then return nil, "invalid" end
    return validate(value)
end
local function readLegacy(player)
    local md = player:getModData()
    local data = type(md) == "table" and rawget(md, DATA_KEY) or nil
    if data == nil then return nil end
    return validate(data)
end
local function dropLegacy(slot)
    local md = slot.player:getModData()
    if type(md) ~= "table" or rawget(md, DATA_KEY) == nil then return end
    md[DATA_KEY] = nil
    -- MP 要讓伺服器那份角色資料也清掉，否則下次登入舊收藏又回來；OnCreatePlayer 時可能還沒有
    -- onlineID，下一個可送出的 tick 才傳（檔尾 OnTick）
    slot.syncDirty = isClient()
end
-- 帳號檔為準，角色上的舊鍵只剩待清；沒有帳號檔（或主檔與備份都壞）才搬角色上的舊收藏，寫檔成功才清
-- 舊鍵（失敗就保留，下一次寫入成功再清）。檔打不開或版本較新：只讀，舊鍵也不動。
-- 回 state, reason, log 說明；主檔在、卻沒有一份讀得懂＝damaged：只讀，留著原檔讓人救。
local function loadState(slot)
    local path = placesPath(slot.pn)
    local state, reason, recovered = MinidoracatMiniMapClearedCodec.readSafe(path, decodeState)
    if reason == "unreadable" or reason == "unsupported" then return state, reason end
    local note = recovered and (recovered .. ", read backup")
    if recovered then
        -- 存檔會先動備份，主檔還壞著時它是唯一一份好的：先補好主檔，補不了就只讀、下次寫入前再試
        if not Codec.writeVerified(path, encodeState(state)) then return state, "unreadable", note end
    elseif not state then
        local legacy, why = readLegacy(slot.player)
        if why == "unsupported" then return nil, why end -- 較新版本留下的舊鍵：不能重新開始，成功後會把它清掉
        if reason and cacheFileExists(path) and (not legacy or legacy.count == 0) then
            return nil, "damaged", "damaged and no usable backup. Favorites are read-only and the files are left"
                .. " untouched. Restore a good copy, or use the button on the Favorites page to start over: "
                .. path .. " and " .. Codec.backupPath(path) .. ROOTS
        end
        if not legacy then return nil, why or reason end
        state = legacy
        if not Codec.writeSafe(path, encodeState(state)) then return state end
    end
    dropLegacy(slot)
    return state, nil, note
end
-- 例外一律當 unreadable：寧可只讀，也不蓋掉讀不到的檔
local function reload(slot)
    local ok, state, reason, note = pcall(loadState, slot)
    if not ok then
        warn(slot.pn, "load", state)
        state, reason = nil, "unreadable"
    elseif note or reason then
        warn(slot.pn, "load", note or reason)
    end
    slot.error = reason
    slot.state = state or emptyState()
    slot.state.revision = serial()
end

-- 角色生命週期：同槽位換角色（死亡重生、換世界）就重讀；同一帳號／存檔讀到同一個帳號檔
local function ensure(pn)
    if not validPlayerNum(pn) then return nil end
    local player = getSpecificPlayer(pn)
    local slot = slots[pn]
    if slot and slot.player == player then return slot end
    if not player then
        slots[pn] = nil
        return nil
    end
    slot = { pn = pn, player = player }
    slots[pn] = slot
    reload(slot)
    return slot
end
local function writable(pn)
    if not validPlayerNum(pn) then return nil, "badargs" end
    local slot = ensure(pn)
    if not slot or slot.player:isDead() then return nil, "noplayer" end
    if slot.error == "unreadable" or slot.error == "damaged" then reload(slot) end
    if slot.error == "unreadable" then return nil, "failed" end
    if slot.error == "unsupported" or slot.error == "damaged" then return nil, slot.error end
    return slot
end
-- 寫之前先看磁碟上的主檔。內容和手上那份不同＝遊戲開著時被換掉（還原備份、同步軟體、較新版本的格式）：不蓋，
-- 回 false 讓 commit 重讀。舊版 MOD 讀不懂版本 2：主檔還是版本 1 時先另存成 <原名>.v1.txt（每次升級都更新），
-- 退回舊版還有得救，沒存好也回 false
local function readyToWrite(slot, draft, path)
    if cacheFileExists(path) == false then return true end
    local lines, n = Codec.readLines(path)
    if not lines then return false end
    local state, reason = decodeState(lines, n)
    if reason == "unsupported" or state and encodeState(state) ~= encodeState(slot.state) then return false end
    if schemaOf(draft) == 1 or not (lines[1] or ""):find("^" .. FILE_TAG .. "\t1\t") then return true end
    return Codec.copyVerified(path, (path:gsub("%.txt$", ".v1.txt")))
end
-- 寫檔並讀回成功才換上 draft；失敗就改以檔案裡讀得回來的為準。回有沒有存成
local function commit(slot, draft)
    draft.revision = serial()
    local text = encodeState(draft)
    local ok, saved = pcall(function()
        local path = placesPath(slot.pn)
        return readyToWrite(slot, draft, path) and Codec.writeSafe(path, text)
    end)
    if not (ok and saved) then
        warn(slot.pn, "save", ok and "read-back mismatch or file changed on disk" or saved)
        -- 主檔寫壞時備份已經是新內容：馬上重讀（順便補好主檔），清單才和檔案一致。角色上的舊收藏由 reload 決定
        -- 清不清：搬移還沒寫成時它是唯一一份
        reload(slot)
        return not slot.error and encodeState(slot.state) == text
    end
    slot.state, slot.error = draft, nil
    dropLegacy(slot)
    return true
end
-- 單筆原子變更：先在複本上改，存成才算
local function mutate(pn, change)
    local slot, reason = writable(pn)
    if not slot then return nil, reason end
    local draft = copyState(slot.state)
    local result, why = change(draft)
    if result == nil then return nil, why end
    if not commit(slot, draft) then return nil, "failed" end
    return result
end
-- 壞掉的主檔與備份（還在的）另存成 <原名>.damaged<編號>.txt 與 .damaged<編號>.bak.txt，編號取第一個都沒用過的。
-- 全部存好、主檔這段期間內容也沒變才回主檔的新路徑，否則回 nil。遊戲沒給 Lua 改名或搬檔（ModStorage.java），只能複製
local function keepDamaged(path)
    local stem, backup = path:gsub("%.txt$", ""), Codec.backupPath(path)
    for i = 1, 999 do
        local to = stem .. ".damaged" .. i .. ".txt"
        if cacheFileExists(to) == false and cacheFileExists(Codec.backupPath(to)) == false then
            local saved = Codec.copyVerified(path, to)
                and (cacheFileExists(backup) == false or Codec.copyVerified(backup, Codec.backupPath(to)))
                and Codec.sameBytes(path, to)
            return saved and to or nil
        end
    end
end
-- 兩份都讀不懂時重新開始（收藏頁的按鈕，卡 #524）：壞檔全部另存好才用空收藏蓋掉原檔，沒存成就不清空、照舊只讀。
-- writable 會先重讀，所以按第二下、或玩家已把好的檔放回來時什麼都不做（回 false、沒有原因）
local function startOver(pn)
    local _, reason = writable(pn)
    if reason ~= "damaged" and reason ~= "failed" then return false, reason end
    local slot = slots[pn]
    if reason == "damaged" then
        local ok, saved = pcall(keepDamaged, placesPath(pn))
        if ok and saved then
            warn(pn, "start over", "damaged file kept as " .. saved .. ", its backup (if any) as "
                .. Codec.backupPath(saved) .. ROOTS)
            _, reason = writable(pn) -- 另存期間玩家可能放回好的檔：再重讀一次，還是壞的才清空
            if reason ~= "damaged" and reason ~= "failed" then return false, reason end
            if reason == "damaged" and commit(slot, emptyState()) then return true end
        else
            warn(pn, "start over", ok and "could not copy the damaged files" or saved)
        end
    end
    -- 重讀變成「讀不到」、又沒有收藏可看：說明和按鈕留著，玩家處理好直接再按，下次照樣先重讀
    if slot.error == "unreadable" and slot.state.count == 0 then slot.error = "damaged" end
    return false, "failed"
end
-- style（選用）的欄是 nil＝用預設
local function setStyle(place, style)
    place.icon, place.color, place.size = style.icon, style.color, style.size
end
local function append(state, x, y, label, style)
    local id = state.nextId
    state.count, state.nextId = state.count + 1, id + 1
    state.places[state.count] = { id = id, x = x, y = y, label = label }
    if style then setStyle(state.places[state.count], style) end
    return id
end

local function homeOf(pn)
    local slot = ensure(pn)
    local state = slot and slot.state
    local index = state and state.homeId and indexOf(state, state.homeId)
    return index and state.places[index] or nil
end
local function labelOf(pn, place)
    if place.label then return place.label end
    local slot = slots[pn]
    if slot and slot.state.homeId == place.id then return getText("UI_MinidoracatMiniMap_PlaceHome") end
    return string.format("%d, %d", math.floor(place.x), math.floor(place.y))
end

local function addPlace(pn, x, y, label, style)
    if not coordinate(x) or not coordinate(y) then return nil, "badargs" end
    local clean, ok = cleanLabel(label)
    if not ok or style and not validStyle(style) then return nil, "badargs" end
    return mutate(pn, function(state) return append(state, x, y, clean, style) end)
end
-- 改名稱；給 style 就連樣式一起改（同一次寫檔）
local function updatePlace(pn, id, label, style)
    local clean, ok = cleanLabel(label)
    if not ok or not integer(id) or style and not validStyle(style) then return false, "badargs" end
    local done, why = mutate(pn, function(state)
        local index = indexOf(state, id)
        if not index then return nil, "gone" end
        state.places[index].label = clean
        if style then setStyle(state.places[index], style) end
        return true
    end)
    return done == true, why
end
local function removePlace(pn, id)
    if not integer(id) then return false, "badargs" end
    local done, why = mutate(pn, function(state)
        local index = indexOf(state, id)
        if not index then return nil, "gone" end
        for i = index, state.count - 1 do state.places[i] = state.places[i + 1] end
        state.places[state.count], state.count = nil, state.count - 1
        if state.homeId == id then state.homeId = nil end
        return true
    end)
    return done == true, why
end
local function setHome(pn, id)
    if not integer(id) then return false, "badargs" end
    local done, why = mutate(pn, function(state)
        if not indexOf(state, id) then return nil, "gone" end
        state.homeId = id
        return true
    end)
    return done == true, why
end
-- 這裡新增一筆無名收藏並設為家；已有的家留在收藏（同搜尋視窗「設為家」只換哪一筆是家、不刪地點：
-- 右鍵誤點不會弄丟舊家座標，2026-10-11 設計稿 minimap-rightclick-1011 作答）
local function setHomeAt(pn, x, y)
    if not coordinate(x) or not coordinate(y) then return false, "badargs" end
    local done, why = mutate(pn, function(state)
        local id, reason = append(state, x, y, nil, nil)
        if not id then return nil, reason end
        state.homeId = id
        return true
    end)
    return done == true, why
end

-- 導航到 (x, y)（回家與公開 setNavTarget 共用；本函式不顯示訊息，呼叫端已驗過 pn、玩家與座標）。
-- 回 (true,"ok")／(true,"prompted")／(false, reason, detailKey)。確認窗之後才真正取代，所以先擋掉
-- 「確認後必定失敗」的情況。
local function navigateTo(pn, player, x, y, label)
    local trip = Core.navItineraryState and Core.navItineraryState(pn)
    local pending = 0
    for i = 1, (trip and trip.count or 0) do
        if trip.stops[i].status == "pending" then pending = pending + 1 end
    end
    local broken = Core.navItineraryError and Core.navItineraryError(pn)
    if pending >= 2 or broken then
        local snapshot = API.getNavItinerary and API.getNavItinerary(pn)
        if type(snapshot) == "table" and snapshot.claimed then return false, "busy" end
        local vehicle = player:getVehicle()
        if vehicle and not vehicle:isStopped() then return false, "notstopped" end
        if not Core.navPromptTarget then return false, "failed" end
        Core.navPromptTarget(pn, x, y, label, "replace")
        return true, "prompted"
    end
    if not Core.navSetTarget then return false, "failed" end
    local ok, reason, detailKey = Core.navSetTarget(pn, x, y, label)
    if not ok then return false, reason, detailKey end
    return true, "ok"
end
local function near(player, x, y)
    local dx, dy = player:getX() - x, player:getY() - y
    return dx * dx + dy * dy <= HOME_RADIUS2
end
-- 回家（公開 API 與 UI 共用）
local function goHome(pn)
    if not validPlayerNum(pn) then return false, "badargs" end
    local player = getSpecificPlayer(pn)
    if not player or player:isDead() then return false, "noplayer" end
    local home = homeOf(pn)
    if not home then return false, "nohome" end
    if near(player, home.x, home.y) then return false, "athome" end
    return navigateTo(pn, player, home.x, home.y, labelOf(pn, home))
end

local ERROR_KEYS = {
    nohome = "UI_MinidoracatMiniMap_HomeNotSet", athome = "UI_MinidoracatMiniMap_AlreadyHome",
    unsupported = "UI_MinidoracatMiniMap_PlaceError_unsupported",
    damaged = "UI_MinidoracatMiniMap_PlaceError_damaged",
    notsaved = "UI_MinidoracatMiniMap_PlaceError_notsaved",
    gone = "UI_MinidoracatMiniMap_PlaceError_gone", -- 操作期間那筆收藏已被移除
}
local function errorText(reason, detailKey)
    local key = ERROR_KEYS[reason]
    if key then return getText(key) end
    if Core.navErrorText then return Core.navErrorText(reason, detailKey) end
    return getText("UI_MinidoracatMiniMap_TripError_failed")
end
-- 訊息走搜尋視窗的共用通道（開著寫訊息列，否則 halo）；缺席時直接 halo
local function notify(pn, text, good)
    if Core.navMessage then return Core.navMessage(pn, text, good) end
    local player = getSpecificPlayer(pn)
    if not player then return end
    if good then HaloTextHelper.addGoodText(player, text) else HaloTextHelper.addBadText(player, text) end
end
local function report(pn, ok, reason, okKey)
    if ok then
        if okKey then notify(pn, getText(okKey), true) end
    else
        notify(pn, errorText(reason, nil), false)
    end
    return ok
end

--------------------------------------------------------------------------------
-- 樣式：圖標（ui:<框架圖示>／poi:<資源點分類>／sym:<原版地圖符號 id>）、顏色 RRGGBB、大小 %。
-- 存檔只留和預設不同的欄（cleanStyle）；編輯視窗拿到的一律是補滿的三欄（styleOf）
--------------------------------------------------------------------------------
local HOME_STYLE = { icon = "ui:house", color = "FFFFFF", size = 100 }
local PIN_STYLE = { icon = "ui:pin", color = "FFE68C", size = 100 } -- 地圖上沒自訂時畫的 (1, 0.9, 0.55)
local function styleOf(place, home)
    local d = home and HOME_STYLE or PIN_STYLE
    return { icon = place.icon or d.icon, color = place.color or d.color, size = place.size or d.size }
end
local function cleanStyle(style, home)
    local d = home and HOME_STYLE or PIN_STYLE
    return { icon = style.icon ~= d.icon and style.icon or nil, color = style.color ~= d.color and style.color or nil,
        size = style.size ~= d.size and style.size or nil }
end
-- 「新收藏也用這個樣式」：ModOptions 文字欄 PlaceStyle＝"<大小>,<顏色>,<圖標>"（這台電腦一份，讀寫同
-- _Markers.lua 的 MarkerLayers）。圖標放最後：其他 MOD 的符號 id 可能有逗號。空的或壞的＝沒有
local function styleOption()
    local mo = Core.modOptions
    return mo and mo:getOption("PlaceStyle"), mo
end
local function styleText(style)
    return style.size .. "," .. style.color .. "," .. style.icon
end
local function savedStyle()
    local opt = styleOption()
    local raw = opt and opt:getValue()
    if type(raw) ~= "string" then return nil end
    -- 不用 %d：遊戲的 %d 連全形數字都算，tonumber 卻轉不出來（StringLib.java matchClass）
    local size, color, icon = raw:match("^([0-9]+),(%x+),(.+)$")
    if not size then return nil end
    local style = { icon = icon, color = color, size = tonumber(size) }
    return validStyle(style) and style or nil
end
local function saveStyle(style)
    local opt, mo = styleOption()
    local raw = style and styleText(style) or ""
    if not opt or opt:getValue() == raw then return end
    opt:setValue(raw)
    if mo.apply then mo:apply() end
    PZAPI.ModOptions:save()
end

-- 原版命名框（手把依原版慣例接焦點）：編輯視窗開不起來時用，只能改名稱
local function promptName(pn, default, apply)
    local modal = ISTextBox:new(0, 0, 280, 180, getText("UI_MinidoracatMiniMap_PlaceNameTitle"),
        default or "", nil, function(_, button)
            if button.internal == "OK" then apply(button.parent.entry:getText()) end
        end, pn)
    modal:initialise()
    modal:addToUIManager()
    modal.maxChars = MAX_LABEL
    if getJoypadData(pn) then
        modal:centerOnScreen(pn)
        modal.prevFocus = getJoypadFocus(pn)
        setJoypadFocus(pn, modal)
    end
end
-- 開新增／編輯視窗（_PlaceEditor.lua；框架缺席或太舊就退回 promptName）。write(name, style)＝真正寫檔，
-- 回 ok, reason；style 已清掉等於預設的欄（家與否以開窗時為準：沒自訂的收藏期間改成家，仍是沒自訂）。
-- asDefault：true＝記成新收藏的樣式、false＝清掉、nil＝不動
local function openEditor(pn, spec, write)
    local player = getSpecificPlayer(pn)
    if not player then return end
    local saved = savedStyle()
    spec.asDefault = saved ~= nil and styleText(saved) == styleText(spec.style)
    spec.defaults, spec.maxLabel = styleOf({}, spec.home), MAX_LABEL
    spec.save = function(name, style, asDefault)
        -- 開著的期間角色換人（死亡重生、換世界）＝不寫進新角色
        if getSpecificPlayer(pn) ~= player then return report(pn, false, "noplayer", nil), "noplayer" end
        local ok, reason = write(name, cleanStyle(style, spec.home))
        if ok and asDefault ~= nil then saveStyle(asDefault and style or nil) end
        return ok, reason
    end
    if Core.openPlaceEditor and Core.openPlaceEditor(pn, spec) then return end
    promptName(pn, spec.label, function(name) spec.save(name, spec.style, nil) end)
end

local function menuGoHome(pn) Core.placesGoHome(pn) end
local function menuSetHome(pn, x, y)
    local ok, reason = setHomeAt(pn, x, y)
    report(pn, ok, reason, "UI_MinidoracatMiniMap_HomeSet")
end
-- 游標下的那筆設為家（雙地圖右鍵；同搜尋視窗「設為家」：只換哪一筆是家，不新增地點）
local function menuSetHomeId(pn, id)
    local ok, reason = setHome(pn, id)
    report(pn, ok, reason, "UI_MinidoracatMiniMap_HomeSet")
end
local function menuAddPlace(pn, x, y) Core.placesPromptAdd(pn, x, y, nil, nil) end

--------------------------------------------------------------------------------
-- 地圖標記：家＝house、其他收藏＝pin（框架 art/line 圖示，缺框架退原版地圖符號），
-- 名稱畫在圖示下方。形狀＋文字區分，不靠顏色。雙地圖經 Core.drawNavTargets 共用
--------------------------------------------------------------------------------
local HOUSE_SYM = "media/ui/LootableMaps/map_house.png"
local PIN_SYM = "media/ui/LootableMaps/map_star.png"
local labelCache = {}
-- 自訂圖標或顏色的畫法（drawPlaceAt 的 look）；兩者都沒自訂回 nil＝照預設畫。只在 revision 變時建
-- （labelCache），不每幀查符號定義。圖還沒載好或找不到時 look.tex 是 nil，畫的時候再試、先用預設圖標
local function lookOf(place, home)
    local icon, color = place.icon, place.color
    if not icon and not color then return nil end
    local look = { r = 1, g = home and 1 or 0.9, b = home and 1 or 0.55 }
    if color then
        look.r = tonumber(color:sub(1, 2), 16) / 255
        look.g = tonumber(color:sub(3, 4), 16) / 255
        look.b = tonumber(color:sub(5, 6), 16) / 255
    end
    local kind, name = (icon or ""):match("^(%a+):(.+)$")
    if kind == "ui" then
        look.key = name
    elseif kind == "poi" then
        look.path = "media/ui/poi_icons/poi_" .. name .. ".png"
    elseif kind == "sym" then
        local def = MapSymbolDefinitions.getInstance():getSymbolById(name)
        look.path = def and def:getTexturePath()
    end
    return look
end
Core.placeLook = lookOf
Core.placeLookTexture = function(look)
    if look.key then
        local Skin = Core.Skin
        look.tex = Skin and Skin.iconTexture and Skin.iconTexture(look.key)
    elseif look.path then
        look.tex = Core.adotsTexture and Core.adotsTexture(look.path) or getTexture(look.path)
    end
    return look.tex
end
-- 圖標邊長：「標記大小」滑條乘上這一筆的大小 %
local function iconPx(base, place)
    local size = place.size
    return size and math.floor(base * size / 100 + 0.5) or base
end
Core.placeIconPx = iconPx
local function iconTexture(key, fallback)
    local Skin = Core.Skin
    local tex = Skin and Skin.iconTexture and Skin.iconTexture(key)
    if tex then return tex end
    return Core.adotsTexture and Core.adotsTexture(fallback) or getTexture(fallback)
end
-- 名稱底框的位置（繪製與右鍵命中共用）：預設在圖示下方；靠左右邊夾回，碰到底改放上方
local function labelBox(inner, ux, uy, half, lw, lblH)
    local lx, ly = ux - lw / 2, uy + half + 2
    if lx < 2 then lx = 2 elseif lx > inner.width - lw - 2 then lx = inner.width - lw - 2 end
    if ly > inner.height - lblH - 2 then ly = uy - half - lblH - 2 end
    return lx, ly
end
-- 一個家／收藏標記（圖示＋下方名稱；地圖與設定視窗預覽共用）：(ux, uy)＝UI 中心，
-- text／textW＝名稱與未縮放字寬（text 為 nil＝只畫圖示，清爽模式只藏名稱），lblH＝已乘倍率的字高；
-- look（選用）＝{ tex, r, g, b } 自訂的圖標與顏色（Core.placeLook），tex 還沒有就先用預設圖標
local function drawPlaceAt(inner, home, ux, uy, iconSize, text, textW, tz, lblH, look)
    local drawGlyph = Core.adotsDrawGlyph
    if not drawGlyph then return end
    local half = iconSize / 2
    local tex = look and (look.tex or Core.placeLookTexture(look))
        or home and iconTexture("house", HOUSE_SYM) or iconTexture("pin", PIN_SYM)
    if tex then
        if look then
            drawGlyph(inner, tex, ux - half, uy - half, iconSize, look.r, look.g, look.b, 1)
        elseif home then
            drawGlyph(inner, tex, ux - half, uy - half, iconSize, 1, 1, 1, 1)
        else
            drawGlyph(inner, tex, ux - half, uy - half, iconSize, 1, 0.9, 0.55, 1)
        end
    end
    if not text then return end
    local lw = textW * tz
    local lx, ly = labelBox(inner, ux, uy, half, lw, lblH)
    inner:drawRect(lx - 3, ly, lw + 6, lblH, 0.55, 0, 0, 0)
    Core.drawMapText(inner, text, lx, ly, 1, 1, 1, 0.95, UIFont.Small, tz)
end

-- 清爽模式（_Clean.lua Core.cleanMask，只有開著的角落小地圖才有表）的收藏處理：1＝藏一般釘與名稱、
-- 2＝只藏名稱、3＝照舊；家永遠照舊。繪製與右鍵命中同一份判斷
local function pinsMode(inner)
    local m = Core.cleanMask and Core.cleanMask(inner)
    return m and m.pins or 3
end

local function drawPlaces(inner)
    -- 「顯示在」這張地圖的格（Places／WMPlaces）關＝這張地圖不畫；回家、收藏清單與右鍵選單照常（只是顯示開關）
    if not Core.layerOn("places", inner == ISWorldMap_instance and "world" or "mini") then return end
    local pins = pinsMode(inner)
    local pn = inner.playerNum or 0
    local slot = ensure(pn)
    local state = slot and slot.state
    if not state or state.count == 0 then return end
    if not Core.adotsDrawGlyph then return end
    local tm = getTextManager()
    local fontH = tm:getFontHeight(UIFont.Small)
    local cache = labelCache[pn]
    if not cache or cache.revision ~= state.revision or cache.fontH ~= fontH then
        cache = { revision = state.revision, fontH = fontH }
        for i = 1, state.count do
            local p = state.places[i]
            local text = labelOf(pn, p)
            cache[i] = { text = text, w = tm:MeasureStringX(UIFont.Small, text), look = lookOf(p, p.id == state.homeId) }
        end
        labelCache[pn] = cache
    end
    local mapAPI = inner.mapAPI
    local w, h = inner.width, inner.height
    -- 圖示邊長＝「標記大小」滑條（預設 16）乘每筆的大小，名稱跟「地圖文字大小」；滑條每幀讀值
    local base = Core.markerIconSize()
    local tz = Core.mapTextZoom()
    local lblH = fontH * tz
    for i = 1, state.count do
        local p = state.places[i]
        local iconSize = iconPx(base, p)
        local half = iconSize / 2
        local ux, uy = mapAPI:worldToUIX(p.x, p.y), mapAPI:worldToUIY(p.x, p.y)
        if ux >= half and uy >= half and ux <= w - half and uy <= h - half then
            local home = p.id == state.homeId
            if home or pins ~= 1 then
                local lbl = cache[i]
                drawPlaceAt(inner, home, ux, uy, iconSize, (home or pins == 3) and lbl.text or nil, lbl.w, tz, lblH,
                    lbl.look)
            end
        end
    end
end

-- 游標下的收藏（雙地圖右鍵用，Core.mapMenuFill）：圖標至少算 HIT_MIN 見方（WCAG 2.5.8 最小目標；
-- 標記大小滑條最小 8px），名稱底框也算；重疊時取最後畫的那筆（最上層，同 _Zones.lua iconPointer）。
-- 只認 drawPlaces 畫得出來的：這張地圖的「顯示在」那格關、圖示在邊界外、清爽模式藏掉的圖示或名稱都沒有目標
local HIT_MIN = 24
Core.placeAt = function(inner, wx, wy)
    if not Core.layerOn("places", inner == ISWorldMap_instance and "world" or "mini") then return nil end
    local pins = pinsMode(inner)
    local pn = inner.playerNum or 0
    local slot = ensure(pn)
    local state, api = slot and slot.state, inner.mapAPI
    if not (state and api) then return nil end
    local cx, cy = api:worldToUIX(wx, wy), api:worldToUIY(wx, wy)
    local base = Core.markerIconSize()
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local tz = Core.mapTextZoom()
    local lblH = fontH * tz
    -- 名稱字寬沿用 drawPlaces 的快取；快取還沒跟上（剛改名、換字級）就只認圖標
    local cache = labelCache[pn]
    if cache and (cache.revision ~= state.revision or cache.fontH ~= fontH) then cache = nil end
    for i = state.count, 1, -1 do
        local p = state.places[i]
        local home = p.id == state.homeId
        local size = iconPx(base, p)
        local half, hit = size / 2, math.max(size, HIT_MIN) / 2
        local ux, uy = api:worldToUIX(p.x, p.y), api:worldToUIY(p.x, p.y)
        if (home or pins ~= 1)
            and ux >= half and uy >= half and ux <= inner.width - half and uy <= inner.height - half then
            if math.abs(cx - ux) <= hit and math.abs(cy - uy) <= hit then return p end
            local lbl = (home or pins == 3) and cache and cache[i]
            if lbl then
                local lw = lbl.w * tz
                local lx, ly = labelBox(inner, ux, uy, half, lw, lblH)
                if cx >= lx - 3 and cx <= lx + lw + 3 and cy >= ly and cy <= ly + lblH then return p end
            end
        end
    end
    return nil
end

Core.placesState = function(pn)
    local slot = ensure(pn)
    return slot and slot.state or nil
end
Core.placesError = function(pn)
    local slot = ensure(pn)
    return slot and slot.error or nil
end
Core.placesHome = homeOf
Core.placeLabel = labelOf
Core.placesAdd = addPlace
Core.placesUpdate = updatePlace
Core.placesRemove = removePlace
Core.placesSetHome = setHome
Core.placesSetHomeAt = setHomeAt
Core.placesErrorText = errorText
Core.drawPlaces = drawPlaces
Core.drawPlaceAt = drawPlaceAt -- 設定視窗效果預覽
Core.placesGoHome = function(pn)
    local ok, reason, detailKey = goHome(pn)
    if not ok then notify(pn, errorText(reason, detailKey), false) end
    return ok
end
-- 收藏頁「壞檔另存、重新開始」確認後呼叫；檔案已經讀得懂時不出聲，清單自己會更新
Core.placesStartOver = function(pn)
    local ok, reason = startOver(pn)
    if not ok and not reason then return false end
    return report(pn, ok, reason == "failed" and "notsaved" or reason, "UI_MinidoracatMiniMap_PlacesStartedOver")
end
-- 新增視窗。icon（選用）＝呼叫端指定的圖標，蓋過「新收藏也用這個樣式」；顏色與大小仍照它
Core.placesPromptAdd = function(pn, x, y, defaultLabel, icon)
    local style = savedStyle() or styleOf({}, false)
    style.icon = icon or style.icon
    openEditor(pn, { adding = true, home = false, label = defaultLabel, style = style,
        blank = labelOf(pn, { id = 0, x = x, y = y }) }, function(name, clean)
        local id, reason = addPlace(pn, x, y, name, clean)
        return report(pn, id ~= nil, reason, "UI_MinidoracatMiniMap_PlaceAdded"), reason
    end)
end
-- 編輯視窗：名稱、圖標、顏色、大小
Core.placesEdit = function(pn, id)
    local slot = ensure(pn)
    local index = slot and indexOf(slot.state, id)
    if not index then
        report(pn, false, "gone", nil)
        return
    end
    local place, home = slot.state.places[index], slot.state.homeId == id
    openEditor(pn, { home = home, label = place.label, style = styleOf(place, home),
        blank = labelOf(pn, { id = id, x = place.x, y = place.y }) }, function(name, clean)
        local ok, reason = updatePlace(pn, id, name, clean)
        return report(pn, ok, reason, nil), reason
    end)
end
-- 「收藏：名稱」父項（Core.mapMenuFill；世界右鍵傳 key＝「地圖收藏：名稱」）：名稱太長就截短，完整名稱在
-- 地圖標籤與確認框
local MENU_NAME_MAX = 20
Core.placeMenuTitle = function(pn, place, key)
    local name = labelOf(pn, place)
    if #name > MENU_NAME_MAX then name = name:sub(1, MENU_NAME_MAX - 1) .. "..." end
    return getText(key or "UI_MinidoracatMiniMap_PlaceMenuOf", name)
end
-- 雙地圖右鍵「收藏」子選單（Core.mapMenuFill 傳子選單；不能掛子選單時是第一層）：回家（依原版慣例
-- notAvailable＋說明：未設家優先說明設定方法，否則 navBlocked＝Core.navMenuBlocked 的導航被擋原因）、
-- 設為家、加入收藏，最後是「管理收藏...」：開搜尋視窗的收藏頁（2026-10-21 設計稿 minimap-places-entry-1021
-- 作答：玩家找改家、改收藏的地方會先看這裡）。place＝游標下的收藏（Core.placeAt）時改成這一筆的設為家
-- （已是家不列）／編輯／從收藏移除，不列加入收藏與管理收藏（同搜尋視窗收藏列；2026-10-18 設計稿
-- minimap-places-remove-1018 作答：這個子選單只管這一筆）
Core.placesAddMenu = function(context, pn, worldX, worldY, navBlocked, place)
    local option = context:addOption(getText("UI_MinidoracatMiniMap_GoHome"), pn, menuGoHome)
    Core.navMenuLock(option, not homeOf(pn) and getText("UI_MinidoracatMiniMap_HomeNotSet") or navBlocked)
    if place then
        local home = homeOf(pn)
        if not home or home.id ~= place.id then
            context:addOption(getText("UI_MinidoracatMiniMap_SetHome"), pn, menuSetHomeId, place.id)
        end
        context:addOption(getText("UI_MinidoracatMiniMap_PlaceRename"), pn, Core.placesEdit, place.id)
        if Core.navPromptPlaceRemove then -- 確認框在 _Search.lua（同搜尋視窗）
            context:addOption(getText("UI_MinidoracatMiniMap_PlaceRemove"), pn, Core.navPromptPlaceRemove, place.id)
        end
        return
    end
    context:addOption(getText("UI_MinidoracatMiniMap_SetHome"), pn, menuSetHome, worldX, worldY)
    context:addOption(getText("UI_MinidoracatMiniMap_PlaceAdd"), pn, menuAddPlace, worldX, worldY)
    if Core.toggleSearchWindow then -- 視窗在 _Search.lua；帶頁名＝開著就切頁，不關窗
        context:addOption(getText("UI_MinidoracatMiniMap_PlaceManage"), pn, Core.toggleSearchWindow, "places")
    end
end

API.getNavHome = function(pn)
    if not validPlayerNum(pn) then return nil, "badargs" end
    local player = getSpecificPlayer(pn)
    if not player then return nil, "noplayer" end
    local home = homeOf(pn)
    if not home then return nil, "nohome" end
    return home.x, home.y, labelOf(pn, home)
end
API.goNavHome = goHome
-- 導航到任意世界座標（navApiVersion 12；例：手機 App「導航到車」）。與回家同一路徑、同樣不顯示訊息；
-- label 只是顯示用站名（nil／空白＝清單顯示座標）。5 格內回 nearby，不建立會立刻到站的行程。
API.setNavTarget = function(pn, x, y, label)
    local text, labelOk = cleanLabel(label)
    if not validPlayerNum(pn) or not coordinate(x) or not coordinate(y) or not labelOk then
        return false, "badargs"
    end
    local player = getSpecificPlayer(pn)
    if not player or player:isDead() then return false, "noplayer" end
    if near(player, x, y) then return false, "nearby" end
    return navigateTo(pn, player, x, y, text)
end

--------------------------------------------------------------------------------
-- 遊戲世界與物品欄右鍵「加入地圖收藏...」（2026-11-02 設計稿 minimap-world-fav-1102 作答：先跳命名框、
-- 名稱預填；旁邊 2 格內有收藏時另列那一筆的編輯／移除；物品欄右鍵別處的物品也列）。預填名稱依序取車、
-- 地上物品、容器、家具；不在地面層的把樓層寫進名稱（收藏檔沒有樓層欄）。原版只在能互動的地方發世界
-- 右鍵事件（別人的安全屋不發，ISWorldObjectContextMenu.lua:211-214）
--------------------------------------------------------------------------------
local NEAR_PLACE2 = 4 -- 旁邊＝2 格內（距離平方）
-- 不在地面層的把樓層寫進名稱；沒有名字時用座標（同 labelOf 沒有名稱時的顯示），樓層才不會不見
local function withFloor(name, z, x, y)
    z = math.floor(tonumber(z) or 0)
    if z == 0 then return name end
    name = name or string.format("%d, %d", math.floor(x), math.floor(y))
    local floor = z > 0 and string.format("%dF", z + 1) or string.format("B%d", -z)
    return getText("UI_MinidoracatMiniMap_PlaceFloor", name, floor)
end
-- 家具名（同原版 ISWorldObjectContextMenu.lua:93-105 getMoveableDisplayName）
local function moveableName(obj)
    local sprite = obj and obj.getSprite and obj:getSprite()
    local props = sprite and sprite:getProperties()
    if not (props and props:has("CustomName")) then return nil end
    local name = props:get("CustomName")
    if props:has("GroupName") then name = props:get("GroupName") .. " " .. name end
    return Translator.getMoveableDisplayName(name)
end
-- 容器名：玩家改過的名字優先，否則同搜刮視窗的標題（ISInventoryPage.lua:1740-1741）
local function containerName(obj)
    local c = obj:getContainer()
    if not c then return nil end
    return c:getCustomName() or getTextOrNull("IGUI_ContainerTitle_" .. c:getType())
        or getTextOrNull("IGUI_ContainerTitle_" .. c:getDisplayType())
end
-- 車：滑鼠用原版 PickVehicle；手把看互動的那幾格上有沒有車（同 ISVehicleMenu.lua:21-55，手把的 worldobjects
-- 就是腳下與面前三格，ISButtonPrompt.lua:1037-1120）。PickVehicle 把滑鼠投影到玩家那層、只比車在地面的平面
-- 範圍（IsoObjectPicker.java:554-565），所以別層的車不算：樓上點容器時樓下剛好停著車，要收藏的是容器
local function pickVehicle(pn, worldobjects)
    if JoypadState.players[pn + 1] then
        for i = 1, #worldobjects do
            local sq = worldobjects[i]:getSquare()
            local car = sq and sq:getVehicleContainer()
            if car then return car end
        end
        return nil
    end
    local car = IsoObjectPicker.Instance:PickVehicle(getMouseXScaled(), getMouseYScaled())
    local player = getSpecificPlayer(pn)
    if car and player and math.floor(car:getZ()) == math.floor(player:getZ()) then return car end
    return nil
end
-- 回 (x, y, z, 預填名稱)；格子取中心點，車取車的中心
local function worldSpot(pn, worldobjects)
    local car = pickVehicle(pn, worldobjects)
    if car then return car:getX(), car:getY(), car:getZ(), ISVehicleMenu.getVehicleDisplayName(car) end
    local fetch = ISWorldObjectContextMenu.fetchVars
    local w, obj, sq, name = fetch.worldItem, fetch.container, nil, nil
    if w and w:getSquare() then
        sq, name = w:getSquare(), w:getItem() and w:getItem():getDisplayName()
    elseif obj and obj:getSquare() then
        sq, name = obj:getSquare(), containerName(obj) or moveableName(obj)
    else
        -- 手把的 worldobjects 跨好幾格，clickedSquare 是最後處理的那一格（ISWorldObjectContextMenuLogic.java:445）：
        -- 座標跟著取名的那個家具
        for i = 1, #worldobjects do
            name = moveableName(worldobjects[i])
            if name then sq = worldobjects[i]:getSquare(); break end
        end
        sq = sq or fetch.clickedSquare
        if not sq then return nil end
    end
    return sq:getX() + 0.5, sq:getY() + 0.5, sq:getZ(), name
end
-- 2 格內最近的一筆（不比樓層：收藏沒有樓層）
local function nearestPlace(pn, x, y)
    local state = Core.placesState(pn)
    if not state then return nil end
    local best, bestD2 = nil, NEAR_PLACE2
    for i = 1, state.count do
        local p = state.places[i]
        local d2 = (p.x - x) * (p.x - x) + (p.y - y) * (p.y - y)
        if d2 <= bestD2 then best, bestD2 = p, d2 end
    end
    return best
end
-- 世界與物品欄右鍵的項目都收在「小地圖 ▸」一項底下（2026-11-17 使用者指示；父項文字同家族工具列的
-- DockLabel）。選項 GameContextMenu 關＝兩個選單都不加，也不經 setTest 回報有項目（42.22.2 原版的手把
-- 試探由 Java 先回 true、不發這個事件，ISWorldObjectContextMenuLogic.java:850-853；別的 MOD 自己帶 test
-- 觸發事件時才有差）。掛不了子選單（Core.mapSubMenu 回 nil）時平鋪在原選單
local function onFillWorld(pn, context, worldobjects, test)
    if not Core.getBoolOption("GameContextMenu", true) then return end
    local x, y, z, name = worldSpot(pn, worldobjects)
    if not x then return end
    if test then return ISWorldObjectContextMenu.setTest() end -- 手把只問有沒有選項（原版規則 :122-128）
    local menu = Core.mapSubMenu(context, "UI_MinidoracatMiniMap_DockLabel") or context
    menu:addOption(getText("UI_MinidoracatMiniMap_PlaceAddHere"), pn, Core.placesPromptAdd,
        x, y, withFloor(name, z, x, y))
    -- 點到的那格在資源點建築裡：「資源點：名稱」（標為已清空／取消、忘記這裡；_ClearedUI.lua）
    if Core.clearedWorldMenu then Core.clearedWorldMenu(pn, menu, x, y, z) end
    local place = nearestPlace(pn, x, y)
    if not place then return end
    local sub = Core.mapSubMenu(menu, nil, Core.placeMenuTitle(pn, place, "UI_MinidoracatMiniMap_PlaceMenuOfHere"))
        or menu
    sub:addOption(getText("UI_MinidoracatMiniMap_PlaceRename"), pn, Core.placesEdit, place.id)
    if Core.navPromptPlaceRemove then -- 確認框在 _Search.lua（同搜尋視窗）
        sub:addOption(getText("UI_MinidoracatMiniMap_PlaceRemove"), pn, Core.navPromptPlaceRemove, place.id)
    end
end
-- 物品欄右鍵：只列不在自己身上的物品（地上、容器、車裡、屍體）；位置交給引擎 ItemContainer.getSquare
-- （背包裡的背包往外找到最外層，再看車、地面、所屬物件；ItemContainer.java:3563-3595）
local function onFillInventory(pn, context, items)
    if not Core.getBoolOption("GameContextMenu", true) then return end
    local player = getSpecificPlayer(pn)
    local item = player and ISInventoryPane.getActualItems(items)[1]
    if not item or player:getInventory():containsRecursive(item) then return end
    local w, c = item:getWorldItem(), item:getContainer()
    local sq = w and w:getSquare() or c and c:getSquare()
    if not sq then return end
    local menu = Core.mapSubMenu(context, "UI_MinidoracatMiniMap_DockLabel") or context
    menu:addOption(getText("UI_MinidoracatMiniMap_PlaceAddHere"), pn, Core.placesPromptAdd,
        sq:getX() + 0.5, sq:getY() + 0.5, withFloor(item:getDisplayName(), sq:getZ(), nil, nil))
end
Events.OnFillWorldObjectContextMenu.Add(onFillWorld)
Events.OnFillInventoryObjectContextMenu.Add(onFillInventory)

Events.OnGameStart.Add(function()
    for pn = 0, 3 do slots[pn], labelCache[pn] = nil, nil end
    for key in pairs(warned) do warned[key] = nil end
end)
-- 只有清掉角色上的舊版收藏時要傳（dropLegacy）；收藏本身存在帳號檔，不經伺服器
Events.OnTick.Add(function()
    for pn = 0, 3 do
        local slot = slots[pn]
        if slot and slot.syncDirty and isClient() and getSpecificPlayer(pn) == slot.player
            and slot.player:getOnlineID() >= 0 then
            local sent, err = pcall(slot.player.transmitModData, slot.player)
            if sent then slot.syncDirty = false else warn(pn, "sync", err) end
        end
    end
end)
