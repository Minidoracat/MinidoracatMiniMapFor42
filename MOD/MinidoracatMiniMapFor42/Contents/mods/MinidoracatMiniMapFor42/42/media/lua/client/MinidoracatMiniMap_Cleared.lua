-- MinidoracatMiniMap_Cleared.lua — 建築的「去過／翻過／已清空」：資料與偵測（客戶端；2026-11-08 設計稿 cleared、
-- 2026-12-24 設計稿 minimap-place-tint-1224 作答）
-- 兩本資料：資源點（s.store，多人會分享）與其他房子（s.homes，標記帶 home＝true，只存自己的電腦、不上傳）。
-- 帳號檔 MinidoracatMiniMap/cleared/<模式>/<世界>_p<pn>.txt（資源點；整份重寫，先寫 .bak.txt 再寫主檔，讀檔規則見
-- C.readSafe）與 <世界>_p<pn>_homes.txt（其他房子；只把改到的接在檔尾，見 CL.loadHomes）。路徑規則同收藏檔
-- _Places.lua placesPath，格式在 shared/MinidoracatMiniMap_ClearedCodec.lua。
--
-- 去過：OnTick 每 CHECK_TICKS 查一次 player:getCurrentBuildingDef()（IsoGameCharacter.java:4173，站在室內格才有），
--   換了建築才問 MinidoracatMiniMapResourceAPI.buildingCategories（房間資料版判定，同步；有類別＝資源點，兩種標示方式都算），
--   結果依 BuildingDef 的識別碼快取。識別碼一律用字串（getIDString）：它是 64 位元整數（cellY 在 48 位元以上，
--   BuildingID.java），getID() 到 Lua 變成 double，cellY ≥ 32 起隔壁兩棟會變成同一個數字，民宅就被當成資源點分享出去。
--   玩家自己蓋的房子（isUserDefined）不記：外框跟著蓋的範圍變，識別碼也會重新分配
--   （WorldRegionToMetaGrid.java recalculateBuildingAndRoomIDs）。
-- 容器掃描：只掃玩家正在裡面（進門、出門；沒整棟載入時每 RESCAN_MS 補一次）的那棟：getRooms → RoomDef:getIsoRoom
--   （RoomDef.java:191）→ IsoRoom:getSquares（只有已載入的格子，IsoRoom.java:318）→ 物件的容器。排除屍體、
--   玩家蓋的箱子（IsoThumpable）、堆肥箱、地上物品（同 LootRespawn.java:131-133 的排除）。有工作才掛 OnTickEvenPaused，
--   每 tick 最多 SCAN_BUDGET_MS、每 CHECK_EVERY 格看一次時鐘（同 shared/MinidoracatMiniMapResources.lua）。
--   整棟載入＝外框蓋到的每個 chunk 都在 IsoCell:getChunk（IsoCell.java:359）；沒整棟載入不更新容器數（n 留舊值或 0）。
-- 翻過：搜刮視窗開著、選到這棟的同一個容器滿 LOOK_MS，或從裡面拿過東西（2026-12-24 使用者裁定「真的打開才算」；
--   原本視窗一列出來就算，走過去就會記到周圍 3×3 的櫃子）。每 CHECK_TICKS 看一次 getPlayerLoot(pn).inventory
--   （ISPlayerData.lua:93；開著的判斷同原版 ISInventoryPage.lua:1075）；合併檢視的 MOD（CL.MERGED）列出的都算看到。
-- 自動已清空：翻過數 ≥ 門檻（ClearedAutoPct）×容器數，而且容器數來自整棟掃描（n>0；其他房子掃過沒有半個容器也算翻完）。
--   進門掃描排了還沒完成時（s.entering）照樣記翻過、不判門檻，留給 CL.finish（不然重置前的舊進度加上新看的容器，會在 F3
--   判之前就自動已清空並上傳）；出門、換建築清掉，沒整棟載入時 finish 照舊用上次的容器數判。
-- 拿過：原版搬移動作 ISInventoryTransferAction:perform 做完、而且真的搬到東西（「拿全部」與拖曳都經
--   ISInventoryPane:transferItemsByWeight → ISInventoryTransferUtil.newInventoryTransferAction，ISInventoryPane.lua:655、:709、:1248）。
--   物品已不在來源時 isValid 設 dontAdd、start 直接 setTime(0) 不建交易（ISInventoryTransferAction.lua:36-41、:258-269），
--   引擎照樣呼叫 perform，所以要看成功的證據，而且要在呼叫原版之前取：多人＝這次的交易
--   （start 建 transactionId，:313）已完成而且沒被拒（全域 isItemTransactionDone／Rejected，LuaManager.java:12060-12070；
--   逾時被引擎丟掉的那次兩個都回 true，TransactionManager.java）；原版 perform 會把 transactionId 清成 0（:509-510）、
--   被拒走 forceStop 不會到 perform（:161-166）。單機＝來源容器物品數變少（perform 裡
--   transferItem，:501-503）。搬移當下先同步目前建築（CL.sync），不等下一次 CHECK_TICKS。
--   來源要是目前這棟的計入容器（C.counted，同翻過）；身上、背包、載具、屍體、地上的不算。多人只有「拿過」或已清空、
--   已刷新的才上傳（C.relevant；2026-11-08 使用者裁定）。
-- 再走進去比對（B1）：進門的整棟掃描「被拿過的容器數變少、物品總數變多」＝補過貨（LootRespawn.java:156-161 會把
--   hasBeenLooted 改回 false），標「已刷新」（同 B2、B3，留到下次走進去）。自己拿東西、搬走家具都是反方向。
--   多人客戶端的 hasBeenLooted 只在 chunk 從伺服器載入時更新（RemoveInventoryItemFromContainerPacket.processClient
--   不設、Transaction 只在伺服器 update，42.21 反編譯），出門掃描記到的 l 偏低：多人時 B1 只會漏判、不會誤判。
--   多人、進門前沒拿過（排程當下的 t＝0）的資源點不上傳，伺服器 B2／B3 碰不到、B1 也不比：進門整棟掃描物品總數和上次
--   不同（不看 l；重新生成時沒探索過的容器重擲戰利品，LoadGridsquarePerformanceWorkaround.java:65-69，總數可能變少；
--   LootRespawn 只補被拿過的，LootRespawn.java:138）＝別人動過或被重置，只清本機翻過進度（不標已刷新）；掃描期間剛拿、
--   已上傳的舊進度經 CL.touch 送 drop 撤掉，拿過留著。誤判（別人動過容器）的代價只是清掉本機進度。
--   其他房子不上傳，B1 照單機比；多人伺服器不知道這些房子，重置要走進去才看得到，所以拿過東西的再多一條：
--   一個被拿過的容器都不剩、物品變多也算補過貨（l 偏低，只看變少會漏）。
-- 一筆標記可能對到兩個 BuildingDef（地上／地下、兩種外框，C.same）：容器數、被拿過、物品數、翻過的容器只算
--   外框和標記相同的那個 def（curOwn），合併只用在顯示與查找；否則換 def 時 n 被另一棟的掃描蓋掉、翻過數卻跨 def 累加。
--   資源點和其他房子不互相合併（地下酒吧和上面的民宅是兩筆）。外框完全一樣、那裡又沒有資源點圖標＝同一棟、分類後來
--   改過（CL.moved）：顯示時兩本都認（CL.find），走進去或標記時整筆搬到現在該放的那本（CL.own），民宅的進度不會寫進
--   會上傳的那本。
-- 單機的 B2：LoadChunk（IsoChunk.java:3969）時 chunk:isNewChunk()（IsoChunk.java:5170，存檔不存在而重新生成才為真）
--   ＝那個 chunk 被重置，碰到它的已清空／有進度標記改「已刷新」。多人由伺服器做（server/MinidoracatMiniMapClearedShare.lua）。
-- 單機的 B4：箱子被重新裝填（C.noteFill）就改「已刷新」，不必走進去。多人的資源點由伺服器做；多人的其他房子伺服器
--   沒有資料，還是靠 B1。
-- 狀態改變（新去過、第一次有進度、清空、刷新、隊友的已清空）才 CL.bump；提示文字在停留時現查。
-- helper 全掛 CL（主 chunk local 上限）。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) or Core.Cleared then return end

local CL = {
    CHECK_TICKS = 10,     -- 每幾個 tick 查一次在哪棟、搜刮視窗選著哪個容器、有沒有到期的寫檔
    LOOK_MS = 1000,       -- 同一個容器選著多久才算翻過（真實時間）
    SCAN_BUDGET_MS = 2,
    CHECK_EVERY = 16,
    RESCAN_MS = 30000,
    SAVE_DELAY_MS = 2000,
    HOME_SAVE_MS = 10000, -- 其他房子的檔一次多接一行：等久一點，把同一棟連續的改動併成一行
    RETRY_MS = 30000,
    GRID = 64,            -- 格子索引的邊長（世界格；chunk 邊長 8 的倍數，一個 chunk 只落在一格）
    PATCH_MAX = 16,
    MERGED = { proxInv = true, ["local"] = true }, -- 合併檢視的虛擬容器（Proximity Inventory、CleanUI）
    slots = {},         -- [pn] = { path, store, homes, readOnly, dirtyAt, lastDef, lastDefId, cur, rescanAt, drops, looks }
    team = {},          -- [pn] = { n, list = { { a = 作者, m = 標記 } } }（_ClearedShare.lua 寫）
    poiCache = {},      -- [BuildingDef:getIDString()] = true|false
    jobs = {}, jobN = 0,
    hooked = false,
    rev = 0,            -- 任何一棟的狀態變了（上色、圖例）
    poiRev = 0,         -- 資源點的狀態變了
    allRev = 0,         -- 圖標清單要整份重建
    patches = {}, patchN = 0, -- 圖標清單還沒補的標記（CL.bump）
    tickN = 0,
    teamRev = 0,        -- 隊友資料改了但已清空集合沒變（不必動圖標，只讓搜尋讀到新的）
    dataRev = 0,        -- 資源點帳號檔的資料改了（CL.dirty；搜尋清單的快取鍵用）
    warned = {},
    newChunks = {}, newN = 0, -- 單機這次遊戲載入過的新 chunk { cx, cy }：每個 slot 建立時補套一次（帳號檔讀進來前就載完的）
    adopted = false,    -- 新 chunk 記滿時已把有帳號檔的玩家都建了 slot（CL.adopt）
}
Core.Cleared = CL

function CL.codec() return MinidoracatMiniMapClearedCodec end
function CL.warn(key, msg)
    if CL.warned[key] then return end
    CL.warned[key] = true
    print("[MinidoracatMiniMap] Cleared " .. key .. ": " .. tostring(msg))
end
-- 遊戲時數。資料裡 0＝沒有，早上 7 點開局的第一刻就是 0，墊高到 0.01
function CL.now()
    local gt = getGameTime()
    return math.max(gt and gt:getWorldAgeHours() or 0, 0.01)
end
-- 狀態改變。給了 m＝只有這一棟變了：圖標清單（MinidoracatMiniMapPOI.lua）只補那一棟的 zone，其他房子沒有圖標、不必補；
-- 不知道是哪一棟、或累積超過 PATCH_MAX 才整份重建（1,669 個 zone 約 18 ms）
function CL.bump(m)
    CL.rev = CL.rev + 1
    if m and m.home then return end
    CL.poiRev = CL.poiRev + 1
    if m and CL.patchN < CL.PATCH_MAX then
        CL.patchN = CL.patchN + 1
        CL.patches[CL.patchN] = m
    else
        CL.allRev = CL.rev
    end
end
Core.clearedRevision = function() return CL.rev end
-- 圖標清單的簽章用：「只顯示去過的」篩的是哪幾棟，資源點一有變就要整份重建
Core.clearedIconRevision = function(visitedOnly) return visitedOnly and CL.poiRev or CL.allRev end
-- 每幀都會問：沒有要補的就不建新表
Core.clearedPatches = function()
    local list, n = CL.patches, CL.patchN
    if n > 0 then CL.patches, CL.patchN = {}, 0 end
    return list, n
end
-- 資料版本（搜尋清單用，只列資源點）：狀態＋隊友進度＋自己的進度，任何一個變就變（三個都只增不減）
Core.clearedDataRevision = function() return CL.poiRev + CL.teamRev + CL.dataRev end

-- 帳號檔 ------------------------------------------------------------------------------
function CL.path(pn)
    local Codec, w = MinidoracatMiniMapRoadCodec, getWorld()
    return "MinidoracatMiniMap/cleared/" .. Codec.fileKey(w:getGameMode()) .. "/" .. Codec.fileKey(w:getWorld())
        .. string.format("_p%d.txt", pn)
end
function CL.homePath(path) return (path:gsub("%.txt$", "")) .. "_homes.txt" end

-- 讀檔規則見 C.readSafe：主檔打不開或版本較新＝只讀（讀不懂的檔不覆寫）；主檔與備份都壞＝空、可寫
function CL.read(path)
    local C = CL.codec()
    local store, err, recovered = C.readSafe(path, C.decodeClient)
    if err then CL.warn("load:" .. path, err) end
    if recovered then CL.warn("load:" .. path, recovered .. ", read backup") end
    return store or C.emptyStore(), err == "unreadable" or err == "unsupported"
end

-- 其他房子的檔：平常只在檔尾接上改到的（CL.saveHomes），讀檔時才整理。檔尾不帶換行、每次接寫先寫換行，
-- 上次寫到一半的那行就會自己斷開（C.decodeHomes 只丟那一行）。備份＝上次整理時的整份：主檔沒有、檔頭壞了、
-- 或整理寫到一半（筆數比檔頭寫的少）時先讀備份、再把主檔疊上去。打不開或版本較新＝只讀（同 C.readSafe）。
-- h＝{ path, marks, count, pend＝還沒寫的, dirtyAt, size＝上次讀寫完的檔案大小, tidy＝下次整份重寫,
--      broken＝主檔是壞的（整理時先補主檔）, readOnly }
function CL.loadHomes(path)
    local C, Codec = CL.codec(), MinidoracatMiniMapRoadCodec
    local function read(p, byKey)
        local exists = cacheFileExists(p)
        if exists == false then return nil, "missing" end
        local lines, n
        if exists == true then lines, n = Codec.readLines(p) end
        if not lines then return nil, "unreadable" end
        return C.decodeHomes(lines, n, byKey)
    end
    local function locked(e) return e == "unreadable" or e == "unsupported" end
    local byKey = {}
    local info, err = read(path, byKey)
    local broken, backup, backupErr = not info or info.n < info.base, nil, nil
    if broken and err ~= "unsupported" then
        byKey = {}
        backup, backupErr = read(Codec.backupPath(path), byKey)
        if info then info, err = read(path, byKey) end -- 這次讀不到＝只讀，不能只拿備份的內容回寫
    end
    local h = { path = path, count = 0, marks = {}, pend = {}, size = CL.fileSize(path),
        readOnly = locked(err) or locked(backupErr) }
    for _, m in pairs(byKey) do
        h.count = h.count + 1
        h.marks[h.count] = m
    end
    if broken and not (err == "missing" and backupErr == "missing") then
        CL.warn("load:" .. path, tostring(err or "incomplete") .. ", backup " .. tostring(backup and "ok" or backupErr))
        h.tidy, h.broken = true, true
    elseif info then
        h.tidy = info.bad > 0 or info.lines > 2 * h.count + 500
    end
    if h.tidy and not h.readOnly then CL.tidyHomes(h) end
    return h
end

-- 檔案大小（位元組）；沒有檔＝0
function CL.fileSize(path)
    local input = cacheFileExists(path) == true and getFileInput(path)
    if not input then return 0 end
    local n = input:available()
    input:close()
    return n
end

function CL.homesFailed(h, msg)
    CL.warn("save:" .. h.path, msg)
    h.tidy, h.dirtyAt = true, getTimestampMs() + CL.RETRY_MS -- 不知道檔尾寫到哪：下次整份重寫
    return false
end

-- 整份重寫，一棟一行（讀檔時整理、接寫失敗之後）。平常先寫備份再寫主檔；主檔壞的時候備份是唯一一份好的，
-- 反過來先補主檔，補好了才動備份（同 _Places.lua loadState）
function CL.tidyHomes(h)
    local C, Codec, lines = CL.codec(), MinidoracatMiniMapRoadCodec, {}
    lines[1] = C.homeHead(h.count)
    for i = 1, h.count do lines[i + 1] = C.encodeHome(h.marks[i]) end
    local text = table.concat(lines, "\n", 1, h.count + 1)
    local first, second = Codec.backupPath(h.path), h.path
    if h.broken then first, second = second, first end
    local ok, saved = pcall(function() return Codec.writeVerified(first, text) and Codec.writeVerified(second, text) end)
    if not (ok and saved) then return CL.homesFailed(h, ok and "read-back mismatch" or saved) end
    h.size, h.tidy, h.broken, h.pend = CL.fileSize(h.path), nil, nil, {}
    return true
end

-- 遊戲開著時檔案被換掉或刪掉（還原備份、同步軟體）：不能直接接在後面（可能沒有檔頭、或是較新版本的格式）。
-- 讀不懂的就停手、只讀；其他的整份重寫，以記憶體為準（同資源點那個檔）
function CL.homesMoved(h)
    local lines, n = MinidoracatMiniMapRoadCodec.readLines(h.path)
    if cacheFileExists(h.path) ~= false and not (lines and CL.codec().decodeHomes(lines, n, {})) then
        CL.warn("save:" .. h.path, "replaced while playing, left untouched")
        h.readOnly = true
        return false
    end
    return CL.tidyHomes(h)
end

-- 把改到的接在檔尾：先寫忘記的（D）再寫有改的（H），忘記之後又走進去的那棟以後面那行為準。
-- PrintWriter 遇到磁碟錯誤不拋例外（ModStorage.java open），靠檔案大小確認真的寫進去了
function CL.saveHomes(h)
    h.dirtyAt = nil
    if h.readOnly then return false end
    if h.tidy then return CL.tidyHomes(h) end
    local size = CL.fileSize(h.path)
    if size ~= h.size then return CL.homesMoved(h) end
    local C = CL.codec()
    local out, n = { size > 0 and "" or C.homeHead(0) }, 1
    for pass = 1, 2 do
        for m in pairs(h.pend) do
            if (m.dead == true) == (pass == 1) then
                n = n + 1
                out[n] = "\n" .. C.encodeHome(m)
            end
        end
    end
    if n == 1 then return true end
    local text = table.concat(out, "", 1, n)
    local writer = getFileWriter(h.path, true, true)
    local ok = writer ~= nil and pcall(function()
        writer:write(text)
        writer:close()
    end)
    h.size = CL.fileSize(h.path)
    if not ok or h.size < size + #text then return CL.homesFailed(h, "append") end
    h.pend = {}
    return true
end

function CL.slot(pn)
    if not (MinidoracatMiniMapRoadCodec and CL.codec()) then return nil end
    local ok, path = pcall(CL.path, pn)
    if not ok then return nil end
    local s = CL.slots[pn]
    if s and s.path == path then return s end
    local okRead, store, readOnly = pcall(CL.read, path)
    if not okRead then
        CL.warn("load:" .. path, tostring(store))
        store, readOnly = CL.codec().emptyStore(), true
    end
    local okHomes, homes = pcall(CL.loadHomes, CL.homePath(path))
    if not okHomes then
        CL.warn("load:" .. CL.homePath(path), tostring(homes))
        homes = { path = CL.homePath(path), count = 0, marks = {}, pend = {}, readOnly = true }
    end
    s = { path = path, store = store, homes = homes, readOnly = readOnly, drops = {} }
    CL.slots[pn] = s
    -- 來源碼：這台電腦這個帳號檔固定（同自訂道路），伺服器以（來源碼, 建築）存，兩台電腦不互刪
    if not store.origin then
        store.origin = MinidoracatMiniMapRoadCodec.newOrigin()
        CL.dirty(s, nil)
    end
    CL.catchUp(s)
    CL.bump(nil)
    return s
end

-- m＝改到的那筆（其他房子只存改到的；資源點整份重寫，不必給）
function CL.dirty(s, m)
    if m and m.home then
        local h = s.homes
        h.pend[m] = true
        if not h.dirtyAt then h.dirtyAt = getTimestampMs() + CL.HOME_SAVE_MS end
        return
    end
    CL.dataRev = CL.dataRev + 1
    if not s.dirtyAt then s.dirtyAt = getTimestampMs() + CL.SAVE_DELAY_MS end
end

function CL.save(s)
    s.dirtyAt = nil
    if s.readOnly then return false end
    local ok, saved = pcall(MinidoracatMiniMapRoadCodec.writeSafe, s.path, CL.codec().encodeClient(s.store))
    if not (ok and saved) then
        CL.warn("save:" .. s.path, ok and "read-back mismatch" or tostring(saved))
        CL.dirty(s, nil) -- 留著下次再寫
    end
    return ok and saved
end

-- 到期的寫檔（nowMs＝nil：不等，全部寫）
function CL.saveDue(s, nowMs)
    if s.dirtyAt and (not nowMs or nowMs >= s.dirtyAt) then CL.save(s) end
    if s.homes.dirtyAt and (not nowMs or nowMs >= s.homes.dirtyAt) then CL.saveHomes(s.homes) end
end
function CL.flush()
    for pn = 0, 3 do
        if CL.slots[pn] then CL.saveDue(CL.slots[pn], nil) end
    end
end

-- 多人：會存到伺服器的標記改了就標待上傳；從「會存」變「不存」記待刪（_ClearedShare.lua 送 clrDrop）。
-- 其他房子、外框超過網路上限（C.MAX_EDGE）的只留在本機
function CL.touch(s, m, wasRelevant)
    local C = CL.codec()
    if not m.home and isClient() and m.w <= C.MAX_EDGE and m.h <= C.MAX_EDGE then
        if C.relevant(m) then
            m.u = true
            s.upload = true
        elseif wasRelevant then
            s.drops[C.key(m)] = true
            s.upload = true
        end
    end
    CL.dirty(s, m)
end

-- 標記查找 ----------------------------------------------------------------------------
-- 格子索引掛在那本資料上（store／homes／team[pn]），第一次用到才建，之後增刪就地改。一筆登記到外框蓋到的
-- 每一格，所以「中心落在哪」「含某一點」「碰到某個 chunk」都只查一格
function CL.cellKey(x, y) return math.floor(x / CL.GRID) * 100000 + math.floor(y / CL.GRID) end
function CL.cellSet(cells, m, v, add)
    local g = CL.GRID
    for gx = math.floor(m.x / g), math.floor((m.x + m.w - 1) / g) do
        for gy = math.floor(m.y / g), math.floor((m.y + m.h - 1) / g) do
            local k = gx * 100000 + gy
            local list = cells[k]
            if not list then
                list = { n = 0 }
                cells[k] = list
            end
            if add then
                list.n = list.n + 1
                list[list.n] = v
            else
                for i = 1, list.n do
                    if list[i] == v then
                        list[i] = list[list.n]
                        list[list.n] = nil
                        list.n = list.n - 1
                        break
                    end
                end
            end
        end
    end
end
function CL.cells(book)
    if not book.cells then
        book.cells = {}
        for i = 1, book.count do CL.cellSet(book.cells, book.marks[i], book.marks[i], true) end
    end
    return book.cells
end
-- 隊友的索引：整份換掉或增減過（_ClearedShare.lua 每次都換新的 list）就重建；沒有隊友資料回 nil
function CL.teamCells(pn)
    local t = CL.team[pn]
    if not t or t.n == 0 then return nil end
    if t.cellsOf ~= t.list or t.cellsN ~= t.n then
        t.cells, t.cellsOf, t.cellsN = {}, t.list, t.n
        for i = 1, t.n do CL.cellSet(t.cells, t.list[i].m, t.list[i], true) end
    end
    return t.cells
end

function CL.findIn(book, box, exact)
    local C, list = CL.codec(), CL.cells(book)[CL.cellKey(box.x + box.w / 2, box.y + box.h / 2)]
    for i = 1, list and list.n or 0 do
        local m = list[i]
        if C.same(m, box) and (not exact or C.key(m) == C.key(box)) then return m end
    end
    return nil
end
-- 有沒有外框一樣的資源點圖標。記在標記上（m.icon，不存檔）：圖標重建時每顆都會問到這裡
function CL.hasIcon(m)
    if m.icon == nil then
        local C, icon = CL.codec(), false
        local list, n = MinidoracatMiniMapResourceAPI.buildingsIn(m.x, m.y, m.w, m.h, "minimap")
        for i = 1, list and n or 0 do icon = icon or C.key(list[i]) == C.key(m) end
        m.icon = icon
    end
    return m.icon
end
-- 另一本裡外框完全一樣的那筆＝同一棟、分類後來改過（或 0.66.0 以前誤記的）。那裡有資源點圖標就不是同一筆：圖標的
-- 外框是整棟（連地下），和地下酒吧上面那棟民宅一樣，搬走會把從圖標標的、分享出去的那筆收回來
function CL.moved(s, box)
    local m = CL.findIn(box.home and s.store or s.homes, box, true)
    return m and not CL.hasIcon(m) and m or nil
end
-- 顯示用。box.home＝其他房子（標記本身也能當 box）
function CL.find(s, box)
    return CL.findIn(box.home and s.homes or s.store, box, false) or CL.moved(s, box)
end
-- 寫入用：只認現在該放的那本；在另一本的（CL.moved）整筆搬過來，伺服器上的副本一起刪。
-- 新的那本馬上寫檔，寫成了才拿掉舊的：兩個檔各自到期才存，中間當掉或這本只讀，進度就兩邊都沒有。
-- 寫不成或沒拿掉就當掉，兩本都有：下次到這裡再清。這本找到的外框不同＝同一處的另一層，不是搬來的：兩筆都不動
function CL.own(s, box)
    local C = CL.codec()
    local m, old = CL.findIn(box.home and s.homes or s.store, box, false), CL.moved(s, box)
    if not old or m and C.key(m) ~= C.key(old) then return m end
    m = m or CL.add(s, box)
    if not m then return nil end
    if not C.progress(m) then
        local vh = math.max(m.vh, old.vh)
        for k, v in pairs(old) do m[k] = v end
        m.home, m.u, m.rs, m.vh = box.home, nil, 0, vh
        CL.touch(s, m, false)
    elseif old.ch > math.max(m.ch, m.rh) then
        m.ch, m.cs, m.rh = old.ch, old.cs, 0
        CL.touch(s, m, false)
    end
    local saved
    if box.home then saved = CL.saveHomes(s.homes) else saved = CL.save(s) end
    if saved then CL.drop(s, old, C.relevant(old)) end
    CL.bump(m)
    return m
end
-- 伺服器限制資源點顯示距離時，隊友的資料照資源點圖標的規則：太遠當作沒有（自己的是自己走進去過，不限）。
-- fr＝Core.zoneFrame(inner)，nil＝不管距離
function CL.beyond(fr, m)
    if not (fr and fr.pdist2) then return false end
    local dx = math.max(m.x - fr.ppx, fr.ppx - m.x - m.w, 0)
    local dy = math.max(m.y - fr.ppy, fr.ppy - m.y - m.h, 0)
    return dx * dx + dy * dy > fr.pdist2, dx * dx + dy * dy
end
-- 隊友的標記（只有資源點）：同一棟可能有好幾位，優先已清空的
function CL.findTeam(pn, box, fr)
    local cells = CL.teamCells(pn)
    local list = cells and cells[CL.cellKey(box.x + box.w / 2, box.y + box.h / 2)]
    local C, any = CL.codec(), nil
    for i = 1, list and list.n or 0 do
        local e = list[i]
        if C.same(e.m, box) and not CL.beyond(fr, e.m) then
            if e.m.ch > 0 then return e end
            any = any or e
        end
    end
    return any
end
-- 其他房子上疊著資源點（地下酒吧與上面的民宅）：上色、提示都只算資源點那筆（自己的，或隊友已清空的）
function CL.covered(pn, s, m, fr)
    if CL.findIn(s.store, m, false) then return true end
    local e = CL.findTeam(pn, m, fr)
    return e ~= nil and e.m.ch > 0
end

function CL.remove(s, m)
    local book = m.home and s.homes or s.store
    m.dead = true
    for i = 1, book.count do
        if book.marks[i] == m then
            book.marks[i] = book.marks[book.count]
            book.marks[book.count] = nil
            book.count = book.count - 1
            break
        end
    end
    if book.cells then CL.cellSet(book.cells, m, m, false) end
end

-- 上限滿了先刪最舊的「只有去過」；全部都有進度就不新增。外框超過本機上限的不記（讀檔會整份拒收）
function CL.add(s, box)
    local C = CL.codec()
    if box.w > C.MAX_LOCAL_EDGE or box.h > C.MAX_LOCAL_EDGE then return nil end
    local book = box.home and s.homes or s.store
    if book.count >= (box.home and C.MAX_HOMES or C.MAX_MARKS) then
        local oldest = nil
        for i = 1, book.count do
            local m = book.marks[i]
            if not C.progress(m) and (not oldest or m.vh < oldest.vh) then oldest = m end
        end
        if not oldest then return nil end
        CL.remove(s, oldest)
        CL.dirty(s, oldest)
        CL.bump(oldest)
    end
    local m = C.newMark(box.x, box.y, box.w, box.h)
    m.home = box.home or nil
    book.count = book.count + 1
    book.marks[book.count] = m
    if book.cells then CL.cellSet(book.cells, m, m, true) end
    return m
end

-- 這棟的自己標記、隊友標記
function CL.lookup(pn, box, fr)
    local s = CL.slots[pn]
    if not s then return nil, nil end
    return CL.find(s, box), not box.home and CL.findTeam(pn, box, fr) or nil
end

-- 狀態代碼：1 去過、2 已清空、3 隊友已清空、4 已刷新、5 翻過一部分（nil＝沒有標記）。
-- 刷新之後隊友又清空過的算隊友已清空
function CL.state(own, team)
    local th = team and team.m.ch or 0
    if own and own.ch > 0 then return 2 end
    if own and own.rh > 0 and own.rh >= th then return 4 end
    if th > 0 then return 3 end
    if not own then return nil end
    return own.s > 0 and 5 or 1
end
-- 第二值＝自己真的走進去過（vh>0；沒去過就手動標已清空的那筆不算，「只顯示去過的資源點」與搜尋「只看沒去過」都用它）
function CL.code(pn, box)
    local own, team = CL.lookup(pn, box, nil)
    return CL.state(own, team), own ~= nil and own.vh > 0, own, team
end
Core.clearedCode = CL.code

-- 含這一點而且有上色的標記，外框最小的那筆（自己的兩本、隊友已清空的）；沒有回 nil
function CL.at(pn, x, y, fr)
    local s, k, best = CL.slots[pn], CL.cellKey(x, y), nil
    if not s then return nil end
    for b = 1, 3 do
        local cells
        if b == 3 then cells = CL.teamCells(pn) else cells = CL.cells(b == 1 and s.store or s.homes) end
        local list = cells and cells[k]
        for i = 1, list and list.n or 0 do
            local m = b == 3 and list[i].m or list[i]
            if x >= m.x and x < m.x + m.w and y >= m.y and y < m.y + m.h
                and (not best or m.w * m.h < best.w * best.h)
                and (b == 1 or b == 2 and not CL.covered(pn, s, m, fr) or b == 3 and m.ch > 0 and not CL.beyond(fr, m)) then
                best = m
            end
        end
    end
    return best
end

-- 那本資料裡碰到範圍的每一筆，一筆一次。範圍蓋到的格子比總筆數少就查索引（小地圖），不然從頭看一遍（拉遠看整張地圖）
function CL.each(book, x1, y1, x2, y2, fn)
    local floor, max, g = math.floor, math.max, CL.GRID
    local gx1, gy1, gx2, gy2 = floor(x1 / g), floor(y1 / g), floor(x2 / g), floor(y2 / g)
    local function hit(m) return m.x < x2 and m.x + m.w > x1 and m.y < y2 and m.y + m.h > y1 end
    if (gx2 - gx1 + 1) * (gy2 - gy1 + 1) >= book.count then
        for i = 1, book.count do
            if hit(book.marks[i]) then fn(book.marks[i]) end
        end
        return
    end
    local cells = CL.cells(book)
    for gx = gx1, gx2 do
        for gy = gy1, gy2 do
            local list = cells[gx * 100000 + gy]
            for i = 1, list and list.n or 0 do
                local m = list[i]
                -- 跨好幾格的那筆只在範圍內最左上的那一格算
                if max(floor(m.x / g), gx1) == gx and max(floor(m.y / g), gy1) == gy and hit(m) then fn(m) end
            end
        end
    end
end

-- 範圍內每一棟的狀態（上色用，_Tint.lua）：out[i]＝標記、codes[i]＝代碼。同一棟自己和隊友只回一次；資源點和其他房子
-- 疊在同一棟只回資源點那筆（CL.covered）。回筆數、有顯示距離限制時離最近那條「隊友資料看不看得到」界線幾格
-- 代碼記在標記上（m.tint，不存檔；false＝蓋在資源點底下不畫）到下次 CL.bump，拖著世界地圖跑才不必每棟重算；
-- 有隊友資料又限制顯示距離時會隨玩家位置變，每次都算
function CL.inRect(pn, x1, y1, x2, y2, out, codes, fr)
    local s, t, n, slack = CL.slots[pn], CL.team[pn], 0, nil
    if not s then return 0, nil end
    local teamN = t and t.n or 0
    local rev = (teamN == 0 or not (fr and fr.pdist2)) and CL.rev or nil
    local function put(m, code)
        n = n + 1
        out[n], codes[n] = m, code
    end
    local function own(m)
        if not rev or m.tintRev ~= rev then
            local hidden = m.home and CL.covered(pn, s, m, fr)
            m.tint = not hidden and CL.state(m, not m.home and CL.findTeam(pn, m, fr) or nil)
            m.tintRev = rev
        end
        if m.tint then put(m, m.tint) end
    end
    CL.each(s.store, x1, y1, x2, y2, own)
    CL.each(s.homes, x1, y1, x2, y2, own)
    for i = 1, teamN do
        local e = t.list[i]
        local m = e.m
        if m.ch > 0 and m.x < x2 and m.x + m.w > x1 and m.y < y2 and m.y + m.h > y1 then
            local _, d2 = CL.beyond(fr, m)
            if d2 then slack = math.min(slack or math.huge, math.abs(math.sqrt(d2) - math.sqrt(fr.pdist2))) end
            if CL.findTeam(pn, m, fr) == e and not CL.findIn(s.store, m, false) then put(m, 3) end
        end
    end
    return n, slack
end

-- 圖標重建（MinidoracatMiniMapPOI.lua）：先 clearedBuildStart 一次（記下有資料的本機玩家；回 false＝沒有任何
-- 標記，整次重建不必查），再每筆 clearedZoneMarks：每位本機玩家的代碼表，沒有標記回 nil；第二值＝有本機玩家
-- 自己的標記（「只顯示去過的資源點」）。去過的白點畫不畫由 _Zones.lua 決定
Core.clearedBuildStart = function()
    local pns, n = {}, 0
    for pn = 0, 3 do
        local s = CL.slots[pn]
        local t = CL.team[pn]
        if s and getSpecificPlayer(pn) and (s.store.count > 0 or (t and t.n > 0)) then
            n = n + 1
            pns[n] = pn
        end
    end
    CL.build = { pns = pns, n = n, box = {} }
    return n > 0
end
Core.clearedZoneMarks = function(x, y, w, h)
    local b = CL.build
    if not b or b.n == 0 then return nil, false end
    local box = b.box
    box.x, box.y, box.w, box.h = x, y, w, h
    local out, own = nil, false
    for k = 1, b.n do
        local pn = b.pns[k]
        local code, mine = CL.code(pn, box)
        own = own or mine
        if code then
            out = out or {}
            out[pn] = code
        end
    end
    return out, own
end

-- 去過 ------------------------------------------------------------------------------
function CL.isPoi(def)
    local id = def:getIDString()
    local hit = CL.poiCache[id]
    if hit == nil then
        local API = MinidoracatMiniMapResourceAPI
        hit = API and API.buildingCategories and API.buildingCategories(def) ~= nil or false
        CL.poiCache[id] = hit
    end
    return hit
end

function CL.defBox(def)
    return { x = def:getX(), y = def:getY(), w = def:getW(), h = def:getH(), home = not CL.isPoi(def) or nil }
end

function CL.visit(pn, s, def)
    local box = CL.defBox(def)
    if box.w < 1 or box.h < 1 then return nil end
    local C = CL.codec()
    local m = CL.own(s, box) or CL.add(s, box)
    if not m then return nil end
    -- 第一次真的走進去（手動標過的原本不算去過）、已刷新變回去過（留到下次走進去）：狀態變了
    local was, changed = C.relevant(m), m.vh == 0 or m.rh > 0
    m.vh, m.rh = CL.now(), 0
    CL.touch(s, m, was)
    if changed then CL.bump(m) end
    return m
end

-- 容器掃描 ----------------------------------------------------------------------------
-- 外框蓋到的每個 chunk 都已載入
function CL.loaded(m)
    local cell = getCell()
    if not cell then return false end
    local C = CL.codec()
    for cx = math.floor(m.x / C.CHUNK), math.floor((m.x + m.w - 1) / C.CHUNK) do
        for cy = math.floor(m.y / C.CHUNK), math.floor((m.y + m.h - 1) / C.CHUNK) do
            if not cell:getChunk(cx, cy) then return false end
        end
    end
    return true
end

-- 進門掃描排了還沒完成（s.entering，只在記憶體）：照樣記翻過，但自動判斷等 finish（見 CL.searched）。
-- job.t＝排程當下的拿過（F3 看的是進門前有沒有拿過，不看掃描期間剛拿的）；job.g＝排程當下的刷新次數（CL.refresh）
function CL.queue(pn, s, m, def, phase)
    if phase == "enter" then s.entering = m end
    for i = 1, CL.jobN do
        local j = CL.jobs[i]
        if j.mark == m and j.phase == phase then return end
    end
    local rooms = def:getRooms()
    local job = { pn = pn, slot = s, mark = m, phase = phase, rooms = rooms, rn = rooms and rooms:size() or 0,
        ri = 0, n = 0, l = 0, i = 0, seen = {}, full = CL.loaded(m), t = m.t, g = m.g }
    CL.jobN = CL.jobN + 1
    CL.jobs[CL.jobN] = job
    if not CL.hooked then
        CL.hooked = true
        Events.OnTickEvenPaused.Add(CL.step)
    end
end

-- 這一格計入的容器，逐個 fn(容器, 容器鍵)。整棟掃描、翻過、拿過都用它：分子分母要同一套鍵，否則全部翻完也到不了 100%
function CL.onSquare(m, sq, fn)
    local C, objs, kinds = CL.codec(), sq:getObjects(), nil
    for k = 0, objs:size() - 1 do
        local o = objs:get(k)
        local cc = o and o:getContainerCount() or 0
        if cc > 0 and not C.excluded(o) then
            kinds = kinds or {} -- 同一格同類型的第幾個
            for c = 0, cc - 1 do
                local cont = o:getContainerByIndex(c)
                if cont then
                    local kind = cont:getType() or "?"
                    kinds[kind] = (kinds[kind] or 0) + 1
                    fn(cont, C.containerKey(m, sq:getX(), sq:getY(), sq:getZ(), kind, kinds[kind]))
                end
            end
        end
    end
end
-- n＝不同容器鍵的數目；l、i 逐容器算（只給 B1 比對）
function CL.scanSquare(job, sq)
    job.each = job.each or function(cont, key)
        if not job.seen[key] then
            job.seen[key] = true
            job.n = job.n + 1
        end
        if cont:isHasBeenLooted() then job.l = job.l + 1 end
        job.i = job.i + cont:getItems():size()
    end
    CL.onSquare(job.mark, sq, job.each)
end

-- 回 true＝做完；false＝預算用完，下個 tick 接著做
function CL.stepJob(job, t0)
    -- IsoRoom:getSquares() 是活的 ArrayList：兩個 tick 之間 chunk 卸載或載入（IsoChunk.removeFromWorld →
    -- IsoRoom.removeSquare）會改它，接著用舊索引會丟 IndexOutOfBounds（2026-11-09 玩家回報：Index 519 out of
    -- bounds for length 451）。清單變了＝這次沒掃到整棟，收工交給 finish 排補掃
    if job.sqs and job.sqs:size() ~= job.sn then
        job.full = false
        return true
    end
    local k = 0
    while true do
        if not job.sqs then
            if job.ri >= job.rn then return true end
            local rd = job.rooms:get(job.ri)
            job.ri = job.ri + 1
            local room = rd and rd:getIsoRoom()
            if room then
                job.sqs = room:getSquares()
                job.sn, job.si = job.sqs:size(), 0
            else
                job.full = false
            end
        elseif job.si >= job.sn then
            job.sqs = nil
        else
            local sq = job.sqs:get(job.si)
            job.si = job.si + 1
            if sq then CL.scanSquare(job, sq) end
            k = k + 1
            if k % CL.CHECK_EVERY == 0 and getTimestampMs() - t0 >= CL.SCAN_BUDGET_MS then return false end
        end
    end
end

function CL.step()
    local t0 = getTimestampMs()
    CL.drainFills() -- 先於掃描：補貨發生在掃到一半時，這次掃描要作廢（CL.tick 每 10 個 tick 才確認一次，會來不及）
    while CL.jobN > 0 do
        local job = CL.jobs[1]
        local ok, done = pcall(CL.stepJob, job, t0)
        if not ok then
            CL.warn("scan", done)
            job.full, done = false, true
        end
        if not done then return end
        for i = 1, CL.jobN - 1 do CL.jobs[i] = CL.jobs[i + 1] end
        CL.jobs[CL.jobN] = nil
        CL.jobN = CL.jobN - 1
        CL.finish(job)
        if getTimestampMs() - t0 >= CL.SCAN_BUDGET_MS then return end
    end
    CL.hooked = false
    Events.OnTickEvenPaused.Remove(CL.step)
end

function CL.finish(job)
    local m, s = job.mark, job.slot
    local held = job.phase == "enter" and s.entering == m
    if held then s.entering = nil end
    if m.dead or CL.slots[job.pn] ~= s then return end
    local C = CL.codec()
    if m.g ~= job.g then
        -- 掃到一半被刷新：數字混了補貨前的，丟掉；人還在這棟就從頭掃（掃完前照樣壓著自動判斷）
        if s.cur == m and s.curOwn then CL.queue(job.pn, s, m, s.lastDef, "enter") end
        return
    end
    if not job.full then
        -- 站在同一筆的另一個 def（curOwn 為假）不補掃：掃到的是那一層的數字
        if s.cur == m and s.curOwn then s.rescanAt = getTimestampMs() + CL.RESCAN_MS end
        -- 掃描期間壓著的自動判斷：沒整棟載入，照舊用上次的容器數判
        if held and s.cur == m then
            local was = C.relevant(m)
            if CL.autoCheck(m) then
                CL.bump(m)
                CL.touch(s, m, was)
            end
        end
        return
    end
    if s.cur == m then s.rescanAt = nil end
    local was = C.relevant(m)
    -- B1：被拿過的變少、物品變多＝補過貨，標已刷新（留到下次走進去）。多人只翻過沒拿的資源點不比：已刷新會上傳，
    -- 等於把沒拿東西的建築分享出去（C.relevant 的裁定）。其他房子不上傳，都比；l 在多人偏低，拿過東西的另看
    -- 「一個被拿過的容器都不剩」（見檔頭）
    local had = m.ch > 0 or m.s > 0 and (m.t > 0 or m.home or not isClient())
    local fewer = job.l < m.l or m.home and m.t > 0 and job.l == 0
    local refilled = job.phase == "enter" and m.n > 0 and had and fewer and job.i > m.i
    if refilled then
        C.refresh(m, CL.now())
        CL.bump(m)
    end
    -- 多人、進門前沒拿過的：物品總數有變＝別人動過或被重置，只清本機進度（見檔頭）。掃描期間剛拿、已經上傳的
    -- 舊進度，下面 C.relevant 變了會經 CL.touch 送 drop 撤掉
    if job.phase == "enter" and isClient() and m.ch == 0 and m.rh == 0 and job.t == 0 and m.s > 0 and m.n > 0
        and job.i ~= m.i then
        m.s, m.keys, m.kn = 0, nil, nil
        CL.bump(m)
    end
    local gone = CL.prune(m, job.seen)
    if gone and m.s == 0 then CL.bump(m) end
    local changed = gone or m.n ~= job.n
    m.n, m.l, m.i, m.oh = job.n, job.l, job.i, CL.now()
    local auto = CL.autoCheck(m)
    if auto then CL.bump(m) end
    -- 對帳摘要裡的欄位（n、ch、rh）變了一定要上傳；l、i、oh 只寫本機
    if changed or auto or refilled or C.relevant(m) ~= was then CL.touch(s, m, was) else CL.dirty(s, m) end
end

-- 翻過之後搬走、打掉的容器不再算進度（整棟掃過才知道還在的有哪些）；回有沒有變
function CL.prune(m, seen)
    local keep, kn = {}, 0
    for key in pairs(m.keys or keep) do
        if seen[key] then
            keep[key] = true
            kn = kn + 1
        end
    end
    local gone = (m.kn or 0) - kn
    if gone <= 0 then return false end
    m.s = math.max(m.s - gone, 0)
    if kn > 0 then m.keys, m.kn = keep, kn else m.keys, m.kn = nil, nil end
    return true
end

-- 自動已清空：門檻 ClearedAutoPct（50–100），容器數要來自整棟掃描。其他房子掃過整棟（oh>0）沒有半個容器＝沒有東西可翻，
-- 也算翻完（車庫、涼亭）；沒容器的資源點照舊只算去過
function CL.autoCheck(m)
    if m.ch > 0 or not Core.getBoolOption("ClearedAuto", true) then return false end
    if m.n <= 0 and not (m.home and m.oh > 0) then return false end
    local pct = Core.getSliderValue("ClearedAutoPct", 90, 50, 100)
    if m.s * 100 < pct * m.n then return false end
    m.ch, m.cs, m.keys, m.kn = CL.now(), "a", nil, nil
    return true
end

-- 容器在目前這棟：回容器鍵；不計（C.counted，翻過、拿過共用，同整棟掃描）或在別棟回 nil
function CL.keyHere(s, cont)
    local sq = CL.codec().counted(cont)
    local bd = sq and sq:getBuildingDef()
    if not (bd and bd:getIDString() == s.lastDefId) then return nil end
    local key = nil
    CL.onSquare(s.cur, sq, function(c, k)
        if c == cont then key = k end
    end)
    return key
end

-- 翻過 --------------------------------------------------------------------------------
-- keys＝n 個容器鍵；took＝從裡面拿過東西
function CL.searched(s, m, keys, n, took)
    local C = CL.codec()
    local was, first, added = C.relevant(m), m.s == 0, false
    for i = 1, n do
        if not (m.keys and m.keys[keys[i]]) and (m.kn or 0) < C.MAX_COUNT then
            m.keys = m.keys or {}
            m.keys[keys[i]] = true
            m.kn = (m.kn or 0) + 1
            m.s = m.s + 1
            added = true
        end
    end
    if took and m.t == 0 then m.t = 1 elseif not added then return end
    -- 進門掃描還沒完成：容器數、F3 都還沒判，自動判斷留給 CL.finish
    local auto = s.entering ~= m and CL.autoCheck(m)
    if auto or first then CL.bump(m) end -- 第一次有進度：去過變成翻過一部分
    CL.touch(s, m, was)
end

-- 搜刮視窗選著的容器停滿 LOOK_MS 就算翻過（每 CHECK_TICKS 看一次）；合併檢視看得到列出的每一個
function CL.look(pn, s, nowMs)
    local m, page = s.cur, nil
    if m and s.curOwn and m.ch <= 0 and not m.dead then page = getPlayerLoot(pn) end
    local cont = page and page.inventory
    if not cont or page.isCollapsed or not page:isReallyVisible() then
        s.looks = nil
        return
    end
    local conts, n = { cont }, 1
    if CL.MERGED[cont:getType()] and page.backpacks then
        n = #page.backpacks
        for i = 1, n do conts[i] = page.backpacks[i].inventory end
    end
    local since, looks, keys, kn = s.looks or {}, {}, {}, 0
    for i = 1, n do
        local key = CL.keyHere(s, conts[i])
        if key and not (m.keys and m.keys[key]) then
            looks[key] = since[key] or nowMs
            if nowMs - looks[key] >= CL.LOOK_MS then
                kn = kn + 1
                keys[kn] = key
            end
        end
    end
    s.looks = looks
    if kn > 0 then CL.searched(s, m, keys, kn, false) end
end

-- 拿過：本機玩家的原版搬移動作做完（見檔頭）。分割畫面依 playerNum 各記各的
function CL.onTransfer(action)
    local p = action.character
    local pn = p and p:getPlayerNum()
    local s = pn and getSpecificPlayer(pn) == p and CL.slots[pn]
    if not s or p:isDead() then return end
    CL.sync(pn, s, p, getTimestampMs()) -- 剛進門、還沒到下一次 CHECK_TICKS 就拿完
    local m = s.cur
    if not m or not s.curOwn or m.dead or m.ch > 0 then return end
    local key = CL.keyHere(s, action.srcContainer)
    if key then CL.searched(s, m, { key }, 1, true) end
end
-- 成功的證據（呼叫原版之前取，見檔頭）：多人 true／false，單機來源容器的物品數
function CL.transferBefore(action)
    if isClient() then
        local tid = action.transactionId
        return tid ~= nil and tid ~= 0 and isItemTransactionDone(tid) == true and isItemTransactionRejected(tid) ~= true
    end
    local src = action.srcContainer
    return src and src:getItems():size() or false
end
function CL.transferAfter(action, before)
    if isClient() then
        if before ~= true then return end
    elseif type(before) ~= "number" or action.srcContainer:getItems():size() >= before then
        return
    end
    CL.onTransfer(action)
end
function CL.hookTransfer()
    if CL.transferHooked or not ISInventoryTransferAction then return end
    CL.transferHooked = true
    local perform = ISInventoryTransferAction.perform
    ISInventoryTransferAction.perform = function(self)
        -- 原版 perform 一定要呼叫：我們的擷取與判斷丟錯都只記 log
        local ok, before = pcall(CL.transferBefore, self)
        if not ok then
            CL.warn("transfer:before", before)
            before = nil
        end
        local r = perform(self)
        if before ~= nil then
            local ok2, err = pcall(CL.transferAfter, self, before)
            if not ok2 then CL.warn("transfer:after", err) end
        end
        return r
    end
end

-- 手動標記、取消、忘記（地圖右鍵、世界右鍵、搜尋「動作…」）-------------------------------
-- 整筆刪掉；伺服器上的副本一起刪
function CL.drop(s, m, wasRelevant)
    if wasRelevant and isClient() and not m.home then
        s.drops[CL.codec().key(m)] = true
        s.upload = true
    end
    CL.remove(s, m)
    if s.cur == m then s.cur = nil end
    CL.dirty(s, m)
end
-- 標為已清空：沒去過的也可以標（建立一筆 vh＝0 的紀錄）；取消：退回去過、進度歸零（從沒去過的整筆刪掉）
Core.clearedSet = function(pn, box, on)
    local s = CL.slot(pn)
    if not s then return false end
    local C = CL.codec()
    local m = CL.own(s, box)
    if on then
        if not m then
            m = CL.add(s, box)
            if not m then return false end
        end
        if m.ch > 0 then return true end
        local was = C.relevant(m)
        m.ch, m.cs, m.rh, m.keys, m.kn = CL.now(), "m", 0, nil, nil
        CL.touch(s, m, was)
    else
        if not m or m.ch <= 0 then return true end
        local was = C.relevant(m)
        m.ch, m.cs, m.s, m.t, m.keys, m.kn = 0, "-", 0, 0, nil, nil
        if m.vh <= 0 then CL.drop(s, m, was) else CL.touch(s, m, was) end
    end
    CL.bump(m)
    return true
end

-- 忘記這裡
Core.clearedForget = function(pn, box)
    local s = CL.slot(pn)
    local m = s and CL.find(s, box)
    if not m then return false end
    CL.drop(s, m, CL.codec().relevant(m))
    CL.bump(m)
    return true
end

-- 伺服器刷新（_ClearedShare.lua）：伺服器刷新序號 rs 比本機處理過的新才算（不比遊戲時數：管理員可以把時鐘往回撥，
-- 刷新時數就會早於本機最後一次掃描）。伺服器那筆現在不是已刷新（之後又清空過）只記下序號
function CL.applyRefresh(pn, srv)
    local s = CL.slots[pn]
    -- 伺服器存的就是這台上傳的外框：只認完全一樣的，中心互含的另一層不動
    local m = s and CL.findIn(s.store, srv, true)
    if not m or srv.rs <= (m.rs or 0) then return false end
    m.rs = srv.rs
    CL.dirty(s, m)
    if srv.rh <= 0 then return false end
    CL.refresh(s, m, srv.rh)
    m.u = nil -- 伺服器那份已經是刷新後的狀態
    return true
end

-- 單機 B2 ----------------------------------------------------------------------------
function CL.chunkXY(chunk)
    for x = 0, 7 do
        local sq = chunk:getGridSquare(x, 0, 0)
        if sq then return math.floor(sq:getX() / 8), math.floor(sq:getY() / 8) end
    end
    return nil
end

-- m.g＝刷新過幾次（只在記憶體）：排著還沒掃完的工作靠它作廢（CL.finish）
function CL.refresh(s, m, rh)
    CL.codec().refresh(m, rh)
    m.g = (m.g or 0) + 1
    CL.dirty(s, m)
    CL.bump(m)
end

-- 單機看到這棟補了貨或重新生成：已清空／有進度的改已刷新；只有去過的不改標，但補貨前的比對基準一樣作廢（之後手動標
-- 已清空，走進去不能拿它再算一次）
function CL.renewed(s, m)
    if m.ch > 0 or m.s > 0 then return CL.refresh(s, m, CL.now()) end
    m.g = (m.g or 0) + 1
    if m.l > 0 or m.t > 0 then
        m.l, m.t = 0, 0 -- B1 的兩條比對各看一個
        CL.dirty(s, m)
    end
end

-- 這個 chunk 重新生成：碰到它的標記都通知（一個 chunk 只在一格裡，CL.GRID）
function CL.refreshChunk(s, cx, cy)
    local C = CL.codec()
    local k = CL.cellKey(cx * C.CHUNK, cy * C.CHUNK)
    for b = 1, 2 do
        local list = CL.cells(b == 1 and s.store or s.homes)[k]
        for i = 1, list and list.n or 0 do
            local m = list[i]
            -- 沒走進去過的（vh＝0，手動標的）不算：isNewChunk 第一次生成也是真（IsoChunk.java:2260、:5170）
            if m.vh > 0 and C.touchesChunk(m, cx, cy) then CL.renewed(s, m) end
        end
    end
end

-- 讀檔進遊戲時玩家周圍的 chunk 在帳號檔讀進來之前就載完了（2026-11-08 E2E：已清空建築在出生點旁、離線被重置，
-- 讀檔後沒變已刷新），分割畫面的玩家也可能晚加入：這次遊戲載入過的新 chunk 都記在 CL.newChunks，
-- 每個 slot 建立時（CL.slot）補套一次，之後載入的當下套給已有的 slot。
-- 超過 NEW_MAX 要丟之前，先把有帳號檔、還沒建 slot 的玩家的 slot 建起來（CL.adopt：讀檔＋補套已記的），
-- 之後載入的當下就套給它們；沒有帳號檔的玩家沒有標記，不會漏
CL.NEW_MAX = 4096
function CL.adopt()
    local C = CL.codec()
    for pn = 0, 3 do
        if not CL.slots[pn] then
            local ok, path = pcall(CL.path, pn)
            local data, err
            if ok then data, err = C.readSafe(path, C.decodeClient) end
            -- 有檔（讀得懂或讀不懂）就建；都沒有＝沒有標記
            if data ~= nil or err ~= nil or ok and cacheFileExists(CL.homePath(path)) == true then CL.slot(pn) end
        end
    end
end
function CL.onLoadChunk(chunk)
    if isClient() or isServer() or not chunk:isNewChunk() then return end
    local cx, cy = CL.chunkXY(chunk)
    if not cx then return end
    if CL.newN < CL.NEW_MAX then
        CL.newN = CL.newN + 1
        CL.newChunks[CL.newN] = { cx, cy }
    elseif not CL.adopted then
        CL.adopted = true
        CL.adopt()
    end
    for pn = 0, 3 do
        if CL.slots[pn] then CL.refreshChunk(CL.slots[pn], cx, cy) end
    end
end

-- slot 剛建立：補套這次遊戲已載入的新 chunk
function CL.catchUp(s)
    for i = 1, CL.newN do CL.refreshChunk(s, CL.newChunks[i][1], CL.newChunks[i][2]) end
end

-- 單機 B4 ----------------------------------------------------------------------------
function CL.occupied(def)
    for pn = 0, 3 do
        local p = getSpecificPlayer(pn)
        if p and CL.codec().beside(p, def) then return true end
    end
    return false
end
function CL.onFill(_, _, cont)
    if isClient() or isServer() then return end
    CL.codec().noteFill(cont, CL.occupied)
end
-- 這棟補了貨。只認同一本裡外框一樣的那筆（同 B1）：外框一樣、分類不同的可能是疊在同一處的另一棟（地下酒吧與上面的
-- 民宅），不走 CL.find。分割畫面還沒加入的玩家也要改到：先把有帳號檔的 slot 建起來
function CL.restocked(def)
    if not CL.adopted then
        CL.adopted = true
        CL.adopt()
    end
    local box = CL.defBox(def)
    for pn = 0, 3 do
        local s = CL.slots[pn]
        local m = s and CL.findIn(box.home and s.homes or s.store, box, true)
        if m then CL.renewed(s, m) end
    end
end
function CL.drainFills()
    local C = CL.codec()
    if C.fillN > 0 then C.eachRestocked(CL.restocked) end
end

-- 換建築：去過判定、進門／出門掃描；同一棟時到期補掃（CL.tick 每 CHECK_TICKS、CL.onTransfer 搬移當下）
function CL.sync(pn, s, p, nowMs)
    local def = p:getCurrentBuildingDef()
    if def and def:isUserDefined() then def = nil end -- 玩家自己蓋的
    local id = def and def:getIDString() or nil
    if id ~= s.lastDefId then
        if s.cur and s.curOwn and s.lastDef and not s.cur.dead then
            CL.queue(pn, s, s.cur, s.lastDef, "exit")
        end
        s.lastDef, s.lastDefId, s.cur, s.curOwn, s.rescanAt, s.entering, s.looks = def, id, nil, false, nil, nil, nil
        if def then
            s.cur = CL.visit(pn, s, def)
            -- 標記外框和這個 def 一樣才掃描、記翻過（另一個 def 只算去過；見檔頭）
            s.curOwn = s.cur ~= nil and CL.codec().key(s.cur) == CL.codec().key(CL.defBox(def))
            if s.curOwn then CL.queue(pn, s, s.cur, def, "enter") end
        end
    elseif s.cur and s.rescanAt and nowMs >= s.rescanAt then
        s.rescanAt = nil
        CL.queue(pn, s, s.cur, def, "rescan")
    end
end

-- 每 CHECK_TICKS：去過判定、補掃、搜刮視窗、延遲寫檔 ------------------------------------------
function CL.tick()
    CL.tickN = CL.tickN + 1
    if CL.tickN < CL.CHECK_TICKS then return end
    CL.tickN = 0
    local nowMs = getTimestampMs()
    for pn = 0, 3 do
        local p = getSpecificPlayer(pn)
        local s = p and not p:isDead() and CL.slot(pn)
        if s then
            CL.sync(pn, s, p, nowMs)
            if s.cur then CL.look(pn, s, nowMs) end
        end
        if CL.slots[pn] then CL.saveDue(CL.slots[pn], nowMs) end
    end
    CL.drainFills()
end

Events.OnTick.Add(CL.tick)
Events.LoadChunk.Add(CL.onLoadChunk)
Events.OnFillContainer.Add(CL.onFill)
Events.OnSave.Add(CL.flush)
Events.OnCreatePlayer.Add(function(pn)
    local s = CL.slots[pn]
    if s then s.lastDef, s.lastDefId, s.cur, s.curOwn, s.entering, s.looks = nil, nil, nil, false, nil, nil end
end)
Events.OnGameStart.Add(function()
    CL.slots, CL.team, CL.poiCache = {}, {}, {}
    CL.hookTransfer() -- 進遊戲才包，不靠 client 檔的載入順序（同 ItemCleaner 包 ISInventoryTransferAction.perform）
    CL.bump(nil)
end)
