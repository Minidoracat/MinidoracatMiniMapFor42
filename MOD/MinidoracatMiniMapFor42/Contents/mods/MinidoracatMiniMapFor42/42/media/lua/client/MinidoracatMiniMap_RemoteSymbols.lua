-- MinidoracatMiniMap_RemoteSymbols.lua
-- 本檔範圍：其他玩家分享的地圖標記（原版 B42 多人的「分享」）——作者清單資料、切換作者的規則
-- （設定分類的作者按鈕與清單視窗 _RemoteList.lua 共用）、「只看陣營與安全屋成員」篩選、世界地圖右鍵「隱藏 X 的標記」，
-- 與自己新放的標記預設分享給誰，以及小地圖附近沒有分享標記時省掉原版逐則可見判定的閘門（檔尾兩段）。
-- 隱藏名單是原版的：WorldMapSymbolsV2.setAuthorHidden 送伺服器、存 hidden_authors.ini，
-- 玩家登入時送回（HiddenAuthors.java:64-99、GameServer.java:2877-2895），本 MOD 不另存；
-- 小地圖與世界地圖共用 MapItem 單例的同一份標記（ISMiniMap.lua:193），隱藏對兩張地圖同時生效。
-- 「只看陣營與安全屋成員」（ModOptions RemoteTrustedOnly）不碰這份名單，改用每則標記的本機可見旗標
-- （WorldMapBaseSymbolV2.setVisible：畫圖與 hitTest 都看它，WorldMapBaseSymbol.java:233-275、
-- SymbolsRenderData.java:30、WorldMapSymbols.java:182），不存檔也不上傳。
-- 主開關 RemoteSymbols 的存檔與兩張地圖同步在主檔（applyToggleOptions、Core.syncRemoteSymbols）。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) then return end

-- 任一張開著的地圖的符號 API：先找該玩家的小地圖，沒有（沙盒關小地圖）就用世界地圖單例
local function symbolsApi(pn)
    local mm = getPlayerMiniMap(pn)
    local mapAPI = mm and mm.inner and mm.inner.mapAPI
    if not mapAPI and ISWorldMap_instance then mapAPI = ISWorldMap_instance.mapAPI end
    return mapAPI and mapAPI:getSymbolsAPIv2() or nil
end

-- 作者跟我同不同陣營（kind＝"faction"）或安全屋（"house"）：getPlayerFaction／hasSafehouse 取第一個符合的，同一個物件
-- 才算（WorldMapBaseSymbol.java:252-262）。用到才查，記在 memo[作者]（呼叫端一次查詢一份）
local function sameGroup(memo, author, me, kind)
    local m = memo[author]
    if not m then
        m = {}
        memo[author] = m
    end
    local v = m[kind]
    if v == nil then
        if kind == "faction" then
            local mine = Faction.getPlayerFaction(me)
            v = mine ~= nil and mine == Faction.getPlayerFaction(author)
        else
            local mine = SafeHouse.hasSafehouse(me)
            v = mine ~= nil and mine == SafeHouse.hasSafehouse(author)
        end
        m[kind] = v
    end
    return v
end

-- 照抄原版可見規則（WorldMapBaseSymbol.java:250-270）：全部可見／同陣營／同安全屋／指名給我。
-- me＝GameClient.username（引擎只認這個帳號，分割畫面第 2～4 位也一樣）
local function visibleToMe(s, me, memo)
    if s:isVisibleToEveryone() then return true end
    local author = s:getAuthor()
    if s:isVisibleToFaction() and sameGroup(memo, author, me, "faction") then return true end
    if s:isVisibleToSafehouse() and sameGroup(memo, author, me, "house") then return true end
    for i = 0, s:getVisibleToPlayerCount() - 1 do
        if s:getVisibleToPlayerByIndex(i) == me then return true end
    end
    return false
end

-- 圈內人：跟我同陣營（回 "faction"），或跟我同一間安全屋（回 "safehouse"）；圈外回 nil。判法同原版可見規則的
-- 身分比對（WorldMapBaseSymbol.java:252-262，getPlayerFaction／hasSafehouse 取第一個符合的，同一個物件才算）；
-- 同一輪查詢記在 memo
local function circle(faction, house)
    local memo = {}
    return function(author)
        local t = memo[author]
        if t == nil then
            t = (faction ~= nil and Faction.getPlayerFaction(author) == faction and "faction")
                or (house ~= nil and SafeHouse.hasSafehouse(author) == house and "safehouse") or false
            memo[author] = t
        end
        return t or nil
    end
end

-- 作者清單資料：{ key = 帳號, count = 標記數, tag = "faction"|"safehouse"|nil, trusted = 圈內人,
-- label = "帳號（標記數）" }，依帳號排序（設定分類的作者按鈕用 label，清單視窗用 key／count／tag）。
-- 只列別人分享、而且沒被隱藏時你本來就看得到的：引擎把每則分享標記送給每個客戶端
-- （WorldMapServer.java:154-163、238-249），不套可見規則會露出只分享給陣營的作者名。
-- 已隱藏的作者照列（清單要能把他放回來）
function Core.remoteSymbolAuthors(pn)
    if not isClient() then return {} end
    local player = getSpecificPlayer(pn)
    local api = player and symbolsApi(pn)
    if not api then return {} end
    local me = getClientUsername()
    local inCircle = circle(Faction.getPlayerFaction(me), SafeHouse.hasSafehouse(me))
    local count, keys, memo = {}, {}, {}
    for i = 0, api:getSymbolCount() - 1 do
        local s = api:getSymbolByIndex(i)
        if s:isShared() and not s:isAuthorLocalPlayer() and visibleToMe(s, me, memo) then
            local author = s:getAuthor()
            if not count[author] then
                -- 依帳號插入排序（家規禁 table.sort：Kahlua 遞迴 quicksort，verify_mod.py 守衛）；
                -- 作者數小，O(n²) 無妨
                local pos = #keys + 1
                while pos > 1 and keys[pos - 1] > author do
                    keys[pos] = keys[pos - 1]
                    pos = pos - 1
                end
                keys[pos] = author
            end
            count[author] = (count[author] or 0) + 1
        end
    end
    local items = {}
    for i = 1, #keys do
        local author = keys[i]
        local tag = inCircle(author)
        items[i] = { key = author, count = count[author], tag = tag, trusted = tag ~= nil,
            label = getText("UI_MinidoracatMiniMap_RemoteAuthorChip", author, tostring(count[author])) }
    end
    return items
end

function Core.remoteSymbolHidden(author)
    local api = symbolsApi(0)
    return api ~= nil and api:isAuthorHidden(author) == true
end

-- 本 MOD 改隱藏名單的次數（右鍵、chip、全部顯示都走下面這支）；設定視窗用它判斷 chip 要不要重畫
local hiddenRevision = 0
-- 陣營或安全屋的成員數（沒有＝-1），簽章用
local function groupSize(group) return group and group:getPlayers():size() or -1 end

-- 原版每呼叫一次就送一個封包（HiddenAuthors.java:109-114）：值沒變就不送
function Core.setRemoteSymbolHidden(author, hidden)
    local api = symbolsApi(0)
    if api and api:isAuthorHidden(author) ~= hidden then
        api:setAuthorHidden(author, hidden)
        hiddenRevision = hiddenRevision + 1
    end
end

-- 作者清單的簽章：標記數、我的陣營與安全屋和人數、本 MOD 改過隱藏名單幾次。設定視窗停在這個分類時
-- 定期比對，變了就重畫 chip（新分享、有人加入或退出、在世界地圖右鍵隱藏）。原版「分享」面板改的
-- 隱藏名單不在簽章裡，要切換分類或重開視窗才會反映
function Core.remoteListSig(pn)
    local player = getSpecificPlayer(pn or 0)
    local api = player and symbolsApi(pn or 0)
    if not api then return "" end
    local me = getClientUsername() or player:getUsername() -- 同作者清單（Core.remoteSymbolAuthors）的可見主體
    local faction, house = Faction.getPlayerFaction(me), SafeHouse.hasSafehouse(me)
    return table.concat({ api:getSymbolCount(), tostring(faction), groupSize(faction), tostring(house),
        groupSize(house), hiddenRevision }, "|")
end

-- chip 亮不亮＝這位作者的標記畫不畫（主開關另計）：沒被隱藏，而且沒開「只看陣營與安全屋」或他是圈內人
function Core.remoteAuthorShown(item)
    if Core.remoteSymbolHidden(item.key) then return false end
    return item.trusted or Core.getBoolOption("RemoteTrustedOnly", false) ~= true
end

-- 現在是不是圈內人（現查：設定視窗開著時有人加入或退出陣營，chip 上的 trusted 還是建清單那一刻的）
function Core.remoteAuthorTrusted(author)
    local player = getSpecificPlayer(0)
    if not player then return false end
    local me = getClientUsername() or player:getUsername() -- 同作者清單（Core.remoteSymbolAuthors）的可見主體
    return circle(Faction.getPlayerFaction(me), SafeHouse.hasSafehouse(me))(author) ~= nil
end

-- 開著「只看陣營與安全屋」時點開圈外作者 keep：離開這個模式前，其他圈外作者先記進原版隱藏名單，
-- 畫面上維持關閉、只放出 keep（使用者裁定 2026-10-08）。圈內人不動
function Core.remoteHideOutsiders(keep, pn)
    local items = Core.remoteSymbolAuthors(pn or 0)
    for i = 1, #items do
        local it = items[i]
        if not it.trusted and it.key ~= keep then Core.setRemoteSymbolHidden(it.key, true) end
    end
end

-- 「全部顯示」：清單上的作者全部放回。原版名單沒有列舉 API（HiddenAuthors.java:101-118），
-- 目前沒分享給你的作者放不回來，等他再分享時會出現在清單上
function Core.remoteShowAllAuthors(pn)
    local items = Core.remoteSymbolAuthors(pn or 0)
    for i = 1, #items do Core.setRemoteSymbolHidden(items[i].key, false) end
end

-- 改「只看陣營與安全屋」並套用；套用尾端的 Core.settingsAfterApply 讓開著的設定視窗重畫
local function setTrustedOnly(on)
    local opt = Core.modOptions and Core.modOptions:getOption("RemoteTrustedOnly")
    if not opt then return end
    opt:setValue(on)
    Core.modOptions:apply()
    PZAPI.ModOptions:save()
end

-- 切換一位作者（設定分類的作者按鈕、清單視窗的列共用）。開著「只看陣營與安全屋」時點亮圈外作者＝離開
-- 這個模式：其他圈外作者先記進隱藏名單維持關閉，只放出這一位（使用者裁定 2026-10-08）。
-- 圈內人現查，不用清單建立時的 trusted：視窗開著時有人加入陣營，快照會讓點擊誤關篩選
function Core.remoteAuthorSet(author, on, pn)
    if on and Core.getBoolOption("RemoteTrustedOnly", false) and not Core.remoteAuthorTrusted(author) then
        Core.remoteHideOutsiders(author, pn)
        setTrustedOnly(false)
    end
    Core.setRemoteSymbolHidden(author, not on)
end

-- 一次切換多位（設定分類的全選／全不選、清單視窗底部兩顆按鈕只傳目前清單上的作者）。點亮的人裡有
-- 圈外作者＝直接離開「只看陣營與安全屋」，不必先把其他圈外作者記進隱藏名單
function Core.remoteAuthorSetMany(list, on)
    if on and Core.getBoolOption("RemoteTrustedOnly", false) then
        for i = 1, #list do
            if not Core.remoteAuthorTrusted(list[i].key) then
                setTrustedOnly(false)
                break
            end
        end
    end
    for i = 1, #list do Core.setRemoteSymbolHidden(list[i].key, not on) end
end

-- 上次套用「只看陣營與安全屋」時的狀態：模式、標記數、我的陣營與安全屋和它們的人數
local applied = { on = false, n = -1 }
-- 本 MOD 藏起來的標記：包裝物件 -> 作者。標記增刪會讓索引位移，所以記物件；包裝物件是池化的，
-- 那則被移除後可能接給另一則新標記（WorldMapSymbolsV2.java:245-263），動它之前先核對作者
local scopeHidden = {}

-- 把「只看陣營與安全屋」套到目前所有別人分享的標記：圈外的不畫，圈內的不碰。新收到的標記預設可見
-- （WorldMapBaseSymbol.java:42），所以標記數或圈內人數一變就重套；作者改內容沿用同一個物件
-- （WorldMapClient.java:107-121），旗標不會被洗掉。一直沒開＝直接返回，不掃標記。
-- 只放回自己藏過的：圈內與沒藏過的標記交給原版或別的 MOD（TwisTonFire 的縮放門檻）決定畫不畫
-- ponytail: 同一個檢查間隔內標記一增一減、或圈內一進一出，會等到下一次變動才重套；要更準得自己記標記 ID
function Core.remoteScopeApply()
    if not isClient() then return end
    local on = Core.getBoolOption("RemoteTrustedOnly", false) == true
    if not (on or applied.on) then return end
    local player = getSpecificPlayer(0)
    local api = player and symbolsApi(0)
    if not api then return end
    local me = getClientUsername() or player:getUsername() -- 同作者清單的可見主體
    local faction, house = Faction.getPlayerFaction(me), SafeHouse.hasSafehouse(me)
    local n, fn, hn = api:getSymbolCount(), groupSize(faction), groupSize(house)
    if on == applied.on and n == applied.n and faction == applied.faction and fn == applied.fn
            and house == applied.house and hn == applied.hn then
        return
    end
    applied.on, applied.n, applied.faction, applied.fn, applied.house, applied.hn = on, n, faction, fn, house, hn
    local inCircle = circle(faction, house)
    local was = scopeHidden
    scopeHidden = {}
    for i = 0, (on and n or 0) - 1 do
        local s = api:getSymbolByIndex(i)
        if s:isShared() and not s:isAuthorLocalPlayer() and not inCircle(s:getAuthor()) then
            scopeHidden[s] = s:getAuthor()
            s:setVisible(false)
        end
    end
    local shown = false
    for s, author in pairs(was) do
        if not scopeHidden[s] and s:getAuthor() == author then s:setVisible(true); shown = true end
    end
    -- 放回的若是 TwisTonFire 手繪點，請它下一幀重套縮放門檻（它的 tracker.dirty，TTF_MapInk_Tools.lua:697）
    local ui = shown and ISWorldMap_instance and ISWorldMap_instance.symbolsUI
    local tracker = ui and ui.ttf_mapInkSketchTracker
    if tracker then tracker.dirty = true end
end

-- 每 30 tick 比一次狀態（約半秒；原版用例 client/Chat/ISChat.lua:943）
local scopeTicks = 0
Events.OnTick.Add(function()
    scopeTicks = scopeTicks + 1
    if scopeTicks < 30 then return end
    scopeTicks = 0
    Core.remoteScopeApply()
end)

-- 把本 MOD 藏的再藏一次（下面的 TwisTonFire 包裝用；經 Core 呼叫，本檔重載後包裝讀到的是新的 scopeHidden）
function Core.remoteScopeRehide()
    for s, author in pairs(scopeHidden) do
        if s:getAuthor() == author then s:setVisible(false) end
    end
end

-- TwisTonFire 手繪（mod twistmapimprovements）：世界地圖每次 prerenderMap 先呼叫 TTF_MapInk.ApplySketchZoomVisibility
-- （TTF_MapInk_Boot.lua:462-468）；縮放、標記數或它的設定一變，就對所有手繪點（symbolID TTF_mapInkDot 與長得像的）
-- setVisible(縮放門檻)（TTF_MapInk_Tools.lua:683-727），會把上面藏的圈外手繪點放出來。包它：它真的重設過
-- （重設前 tracker 是髒的，或縮放、門檻、標記數記錄變了），就在畫之前把本 MOD 藏的再藏回去，不必等下次檢查。
-- 它的 tracker 欄位改名時退成每次都重藏。沒裝或單機＝不包；兩邊載入順序不定，遊戲開始才包，包過的不再包
Events.OnGameStart.Add(function()
    local ttf = TTF_MapInk
    local base = isClient() and ttf and ttf.ApplySketchZoomVisibility
    if not base or base == ttf.minidoracatScopeWrap then return end
    ttf.minidoracatScopeWrap = function(ui, ...)
        local t = ui and ui.ttf_mapInkSketchTracker
        local quiet = t and not t.dirty and not t.rebuild
        local zoom, minZoom, count = quiet and t.lastZoomF, quiet and t.lastBaseMinZoom, quiet and t.symbolCount
        base(ui, ...)
        if quiet and t.lastZoomF == zoom and t.lastBaseMinZoom == minZoom and t.symbolCount == count then return end
        Core.remoteScopeRehide()
    end
    ttf.ApplySketchZoomVisibility = ttf.minidoracatScopeWrap
end)

-- 世界地圖右鍵：游標下是別人分享的標記，就加「隱藏 X 的標記」。hitTest 只命中畫得出來、
-- 至少 10px 的使用者標記（WorldMapSymbols.java:181-197），所以已隱藏的作者、關掉「其他玩家
-- 標記」時的、被「只看陣營與安全屋」篩掉的、縮得太小的都不會出現；自己的標記與私人標記也不出現
function Core.remoteSymbolHideOption(context, mapUI, x, y)
    if not isClient() then return end
    local api = mapUI.mapAPI and mapUI.mapAPI:getSymbolsAPIv2()
    if not api then return end
    local index = api:hitTest(x, y)
    if index < 0 then return end
    local s = api:getSymbolByIndex(index)
    if not s:isShared() or s:isAuthorLocalPlayer() then return end
    local author = s:getAuthor()
    context:addOption(getText("UI_MinidoracatMiniMap_HideAuthor", author), author, function(name)
        Core.setRemoteSymbolHidden(name, true)
    end)
end

-- 自己新放的標記預設分享（ModOptions SymbolShareDefault：1 私人＝原版、2 全部可見、3 陣營與安全屋）。原版放好的
-- 標記一律私人（WorldMapBaseSymbol.java:67-73），要按符號面板的「分享」再點標記才分享（ISWorldMapSharing.lua:429-459）。
-- 包原版放標記與放文字（ISWorldMapSymbols.lua:127-144、239-285），加好後照選項 setSharing，表的寫法同 applyChanges。
-- setSharing 把本機那份送上伺服器並移除，伺服器加好再廣播回來（WorldMapClient.java:221-241、WorldMapServer.java:80-98），
-- 所以要等原版把顏色、大小、角度都設好才送。只管世界地圖：紙本地圖的標記存在地圖物品裡，原版也只在世界地圖給「分享」
-- （ISWorldMapSymbols.lua:1281）
local SHARE_DEFAULT = { [2] = { everyone = true }, [3] = { everyone = false, faction = true, safehouse = true } }
local function shareNewSymbol(tool, s)
    if not (isClient() and tool.symbolsUI and tool.symbolsUI.isWorldMap) then return end
    local sharing = SHARE_DEFAULT[Core.getComboIndex("SymbolShareDefault", 1)]
    if sharing and s:isPrivate() then s:setSharing(sharing) end
end
for _, hook in ipairs({ { ISWorldMapSymbolTool_AddSymbol, "addSymbol" }, { ISWorldMapSymbolTool_AddNote, "onNoteAdded" } }) do
    local class, method = hook[1], hook[2]
    local original = class and class[method]
    if original then
        class[method] = function(self, ...)
            local api = self.symbolsAPI
            local before = api:getSymbolCount()
            local result = original(self, ...)
            -- 新的一則接在清單最後（WorldMapSymbols.java:99-105）；沒加成（空字、按取消）數量不變
            local n = api:getSymbolCount()
            if n == before + 1 then shareNewSymbol(self, api:getSymbolByIndex(n - 1)) end
            return result
        end
    end
end
-- 移動工具按住 Shift 拖＝複製（ISWorldMapSymbols.lua:601-617）：複本在拖曳開始就加進清單、放開才定位，而且不帶
-- 分享資訊（WorldMapBaseSymbol.java:510-534）。拖曳中分享會把正在拖的本機那則移除，所以放開後才分享。
-- 手把 A 放下（onJoypadDownInMap）不包：手把要另按鍵盤 Shift 才會複製
local originalMoveUp = ISWorldMapSymbolTool_MoveAnnotation and ISWorldMapSymbolTool_MoveAnnotation.onMouseUp
if originalMoveUp then
    function ISWorldMapSymbolTool_MoveAnnotation:onMouseUp(x, y)
        local copy = self.isCopying and self.dragging
        local result = originalMoveUp(self, x, y)
        if copy then shareNewSymbol(self, copy) end
        return result
    end
end

-- ── 小地圖的分享標記閘門 ──────────────────────────────────────────────────────────────
-- 原版每幀對清單裡每一則標記跑可見判定（SymbolsRenderData.java:25-30 → WorldMapBaseSymbol.java:237-276），
-- 畫面外的也算：別人分享、又不是全部可見的那幾種，每則都查一次陣營與安全屋（hasSafehouse 逐間掃全服），
-- 成本是「分享標記數 × 安全屋數」（2026-12-06 本機：1200 則 × 596 間時小地圖每幀 11.6–27.2ms）。
-- 小地圖引擎的 RemoteSymbols 是 false 時，別人分享的標記在判定第一步就返回（:241-244），自己的不受影響。
-- 這裡在「小地圖視野各向外擴一倍寬高」的範圍裡沒有我看得到的別人分享的標記時，把這張小地圖的 RemoteSymbols
-- 壓成 false——範圍外的標記畫不進小地圖：文字標記不畫（WorldMapTextSymbol.java:167-169）；索引記最大的標記邊長，
-- 大到小地圖短邊就不壓（精簡符號模式下 applyZoom 的最大到原圖大小、不 applyZoom 的照 scale，WorldMapBaseSymbol.java:188-197）。
-- 在外框 prerender 回中之後、小地圖本體畫之前跑（外框的 Lua prerender 先於子元件，UIElement.java:1616-1619；
-- 小地圖本體則是先畫才跑自己的 Lua prerender，UIWorldMap.java:189/327），所以清單、中心點、世界地圖開關都是這一幀
-- 本體要用的。縮放、等軸測轉場和小地圖改大小要到本體 render 的 setMap／updateView 才套用（WorldMapRenderer.java:
-- 492-551），這裡算出的視野是上一幀的、一幀可以動到底：視野在動或剛按了縮放就照想要值（rgMoving，每幀都記，
-- 略過查詢的那幾幀也記）。外擴的那一倍給錨點在外、圖畫進來的標記。
-- 世界地圖蓋住這張小地圖（主檔 Core.miniMapCovered）或小地圖「符號」關著（renderMain 不看 Symbols，
-- WorldMapRenderer.java:830）時也壓。功能閘門的「無訊號」不壓：主檔 inner prerender 會再問一次閘門才決定蓋不蓋，
-- 兩次答案可能不同（地圖錶的快取剛好在中間過期），壓了又沒蓋上就少畫一幀。
-- 想要值一律讀 ModOptions，引擎值是有效值（三個入口照舊寫想要值，下一幀這裡再修正）；
-- 不在精簡符號模式（MiniMapSymbols 關：開文字註記或原版 debug 面板，標記可大到數百 px）、齒輪面板開著時照想要值。
-- 索引：256 格一格，記別人分享的貼圖標記。全部可見或指名給我的只記格；分享給陣營或安全屋的記格與作者，
-- 每幀現查我跟附近這幾位作者的關係（不快取：成員怎麼變都當下照原版；附近超過 RG_MAX_AUTHORS 位就不查、照想要值）。
-- 作者被隱藏、被「只看陣營與安全屋」藏起來的照記——只會多開，不會少畫。分幀倒著掃：一輪掃開輪時的 [0, top)，從尾端
-- 往前，每 50ms 一段，每段掃到「top × 段數 / 20」（至少每段 128 則），一輪最多 20 段（約 1 秒）；下一輪在上一輪
-- 開始後「2 秒−下一輪要掃的時間」開（標記少隔得久，多時約每 1 秒一輪），掃到的新格立刻加進正在用的索引。
-- 倒著掃是因為刪除只讓後面的往前移、新增只接在最後：還沒掃的永遠留在游標前面，數量不變的刪除加新增、包裝怎麼
-- 重用都不會讓它被這一輪跳過。任何一則兩次被掃到最多隔約 2 秒（加一幀）。
-- 每個 UI 幀核對清單：只有新增（數量變多、原本最後兩則還在原處）時當下掃新的幾則和原本最後兩則，記進用中的索引，
-- 也記進掃描中的一輪（新的在 top 之後，這一輪不再掃，下一輪最先掃到）；有刪除、數量不變但最後兩則換了、上一個
-- UI 幀沒核對到、或小地圖一陣子沒掃：先照想要值，掃完新的一輪才再壓。
-- 剩下的差異：數量不變的修改（別人拖動標記、改分享對象，含刪掉最後一兩則、同一位作者在同一點放新的又接到原包裝，
-- 那一幀別的新增也一起晚）最多晚約 2 秒出現在小地圖；世界地圖不受影響。
local RG_CELL = 256
local RG_STEP_MS, RG_STEP_N, RG_STEPS = 50, 128, 20
local RG_GAP_MS = 2000
local RG_STALE_MS = 1000
-- 等軸測切換後這麼久照想要值（原版轉場 175ms，WorldMapRenderer.java:513-551；多的給這裡到 updateView 的時間差）
local RG_TURN_MS = 250
-- 附近分享給陣營或安全屋的作者超過這麼多位就不逐一查成員、照想要值：原版先擋掉小於 10px 的才查成員
-- （WorldMapSymbols.java:181-183），這裡不看大小，作者一多反而比原版貴
local RG_MAX_AUTHORS = 8
-- 外擴後超過這麼多格（拉得很遠）就照想要值：格數多了查索引不划算。不 applyZoom 的標記拉遠照樣是原尺寸
-- （WorldMapBaseSymbol.java:188-197），不能當成小於 10px 被原版擋掉
local RG_MAX_CELLS = 400
-- api＝索引讀的那一份 V2 包裝：每張地圖各有一份、內容是同一份清單（UIWorldMapV2.java:20-25），包裝是池化的
-- （WorldMapSymbolsV2.java:245-263），比包裝物件只能比同一份的，所以分割畫面的另一張小地圖也讀這份；讀它的那張
-- 小地圖超過 RG_STALE_MS 沒掃（seenAt＝它上次走到掃描的時間），就換成正在畫的這張、整份重來。
-- live＝用中的索引（nil＝還沒有完整的一份）：vis[格鍵]＝true（全部可見或指名給我），grp[格鍵][作者]＝1 分享給陣營、
-- 2 安全屋、3 兩者；count＝核對到的標記數（nil＝沒在核對：沒有索引也沒在掃），lastW／lastX／lastY／lastA 與
-- prevW／prevX／prevY／prevA＝那時最後一則、倒數第二則的包裝、位置和作者；px＝live 裡最大的標記邊長（錨點不在 0～1
-- 的照伸出錨點的距離放大）；scan＝掃描中的一輪（ix＝它的新索引，top＝開輪時的數量，i＝游標：[0, i) 還沒掃）；
-- startAt＝live 那一輪開始的時間；roundAt＝上一輪開始的時間；ver＝live 每變一次 +1、gen＝這次載入的記號
-- （各小地圖的查詢快取用：熱重載 ver 會從 0 重來）；frame＝UI 幀號（OnPreUIDraw 每幀 +1，UIManager.java:292-294；
-- 從沒有這個回呼的舊版熱重載時新回呼不會註冊、一直是 0，Event.java:93-100），checkedAt＝上次核對清單時的幀號，
-- lastNow＝上次核對的時間
local RG = { ver = 0, px = 0, gen = {}, frame = 0 }
Events.OnPreUIDraw.Add(function() RG.frame = RG.frame + 1 end)

local function rgDirty()
    RG.live, RG.scan, RG.count = nil, nil, nil
end

local function rgKey(x, y)
    if x < 0 then x = 0 end
    if y < 0 then y = 0 end
    return (x - x % RG_CELL) / RG_CELL * 65536 + (y - y % RG_CELL) / RG_CELL
end

-- 別人分享的貼圖標記要怎麼記：0＝一定看得到（全部可見、指名給我）；1／2／3＝看我跟作者同不同陣營／安全屋；nil＝看不到
local function rgShare(s, me)
    if s:isVisibleToEveryone() then return 0 end
    for j = 0, s:getVisibleToPlayerCount() - 1 do
        if s:getVisibleToPlayerByIndex(j) == me then return 0 end
    end
    local f = (s:isVisibleToFaction() and 1 or 0) + (s:isVisibleToSafehouse() and 2 or 0)
    return f > 0 and f or nil
end

-- 記進一份索引；多了格或作者的分享種類回 true
local function rgPut(ix, k, author, f)
    if f == 0 then
        if ix.vis[k] then return false end
        ix.vis[k] = true
        return true
    end
    local g = ix.grp[k]
    if not g then
        g = {}
        ix.grp[k] = g
    end
    local old = g[author] or 0
    if old == 3 or old == f then return false end
    g[author] = old == 0 and f or 3
    return true
end

-- 收合只記格內的索引，不持有可能被回收的別張地圖的 V2 包裝。增量掃描會重讀最後兩筆。
local function rgPoint(ix, k, i)
    local cell = ix.points[k]
    if not cell then cell = {}; ix.points[k] = cell end
    cell[i] = true
end

-- [i1, i2) 的標記記進 ix（可為 nil）與用中的索引；回這段最大的標記邊長
local function rgScan(api, i1, i2, ix)
    local me, live, px = RG.me, RG.live, 0
    for i = i1, i2 - 1 do
        local s = api:getSymbolByIndex(i)
        local remote = s:isShared() and not s:isAuthorLocalPlayer()
        local text = remote and s:isText()
        local f = remote and not text and rgShare(s, me)
        local k
        if text or f then
            k = rgKey(s:getWorldX(), s:getWorldY())
            -- TwisTonFire 的一筆線由許多貼圖組成，不拆成數量標籤。
            if text or s:getSymbolID() ~= "TTF_mapInkDot" then
                if ix then rgPoint(ix, k, i) end
                if live then rgPoint(live, k, i) end
            end
        end
        if f then
            local author = s:getAuthor()
            if ix then rgPut(ix, k, author, f) end
            if live and rgPut(live, k, author, f) then RG.ver = RG.ver + 1 end
            local w, h = s:getDisplayWidth(), s:getDisplayHeight()
            local d = s:isApplyZoom() and s:getDisplayScale() or 1
            if d > 0 and d < 1 then w, h = w / d, h / d end -- 放大到 1 為止（精簡模式的上限）
            -- 錨點是作者的客戶端送來的、可以不在 0～1（版面＝錨點減寬高×錨點，WorldMapBaseSymbol.java:207-212）：
            -- 圖離錨點最遠 寬×max(|a|, |1-a|)
            local ax, ay = s:getAnchorX(), s:getAnchorY()
            w = w * math.max(1, math.abs(ax), math.abs(1 - ax))
            h = h * math.max(1, math.abs(ay), math.abs(1 - ay))
            if w > px then px = w end
            if h > px then px = h end
        end
    end
    if live and px > RG.px then RG.px = px end
    return px
end

-- 第 i 則還是那一則：同一個包裝、同位置、同作者。清單只在尾端加（WorldMapSymbols.java:99-105），它前面有刪除它就
-- 往前移、原處換成別的包裝；刪掉的那則的包裝可能接給新的一則（池化，後進先出），所以位置和作者也要比
local function rgSame(api, i, w, x, y, a)
    local s = api:getSymbolByIndex(i)
    return s == w and s:getWorldX() == x and s:getWorldY() == y and s:getAuthor() == a
end

-- 記下核對到哪：數量與那時最後兩則的包裝、位置和作者
local function rgMark(api, n)
    RG.count = n
    local s = n > 0 and api:getSymbolByIndex(n - 1) or nil
    RG.lastW, RG.lastX, RG.lastY, RG.lastA = s, s and s:getWorldX(), s and s:getWorldY(), s and s:getAuthor()
    s = n > 1 and api:getSymbolByIndex(n - 2) or nil
    RG.prevW, RG.prevX, RG.prevY, RG.prevA = s, s and s:getWorldX(), s and s:getWorldY(), s and s:getAuthor()
end

-- 那時的最後兩則還在原處。認不出來的只剩最後一兩則被刪、各自的作者在同一點放了新的又剛好接到原本的包裝：
-- 這一幀的變動（連同別的新增）當成修改，下一輪重掃才補上（最多約 2 秒）；還沒掃的標記照樣留在游標前面，不會少掃
local function rgTailSame(api, c)
    return (c < 1 or rgSame(api, c - 1, RG.lastW, RG.lastX, RG.lastY, RG.lastA))
        and (c < 2 or rgSame(api, c - 2, RG.prevW, RG.prevX, RG.prevY, RG.prevA))
end

-- 倒著掃：照這一輪開始的時間算第幾段，把游標降到「top − top × 段數 / RG_STEPS」（至少每段 RG_STEP_N 則），幀率低時
-- 一幀掃幾段。刪除只讓索引往前移，[0, i) 裡還沒掃的只會更往前、不會跑到游標後面。掃完就換上新索引，再看下一輪
-- 是不是已經該開（幀率低時同一幀接著開）
local function rgStep(api, now)
    local sc = RG.scan
    if not sc then
        -- n 則要掃 min(⌈n/128⌉, 20) 段、最後一段在開輪後 (段數−1)×50ms：下一輪排在上一輪開始後「2 秒−這段時間」，
        -- 上一輪掃到的每一則，下一輪最晚在上一輪開始後 2 秒（加一幀）再掃到
        local n = RG.count or api:getSymbolCount() -- 核對中就是這一幀剛核對的數量
        local steps = math.min(math.ceil(n / RG_STEP_N), RG_STEPS)
        local due = RG.live and RG.startAt + RG_GAP_MS - (steps > 1 and (steps - 1) * RG_STEP_MS or 0)
        if due and now >= RG.startAt and now < due then return end
        -- 新的一輪最快隔 RG_STEP_MS 開：刪除連發時每 50ms 最多重來一次
        if RG.roundAt and now >= RG.roundAt and now - RG.roundAt < RG_STEP_MS then return end
        RG.roundAt = now
        -- 有索引時照排程算開輪時間：小地圖被蓋住一陣子（不到 RG_STALE_MS）再回來，照樣當作準時開、這一幀補掃幾段；
        -- 落後一輪以上就這一幀整輪掃完
        local at = due and math.min(math.max(due, now - RG_STEPS * RG_STEP_MS), now) or now
        if not RG.count then rgMark(api, n) end -- 剛重來：從這一輪開始核對
        sc = { i = n, top = n, ix = { vis = {}, grp = {}, points = {} }, px = 0, startAt = at }
        RG.scan = sc
    elseif now < sc.startAt then
        sc.startAt = now -- 時鐘倒退
    end
    if sc.i > 0 then
        local top = sc.top
        local k = math.floor((now - sc.startAt) / RG_STEP_MS) + 1
        local lo = top - math.min(math.max(k * RG_STEP_N, math.ceil(top * k / RG_STEPS)), top)
        if lo >= sc.i then return end
        local px = rgScan(api, lo, sc.i, sc.ix)
        if px > sc.px then sc.px = px end
        sc.i = lo
        if lo > 0 then return end
    end
    RG.live, RG.startAt, RG.scan, RG.px = sc.ix, sc.startAt, nil, sc.px
    RG.ver = RG.ver + 1
    return rgStep(api, now) -- 還沒到下一輪就直接回；這一幀剛開的輪不會再開（roundAt）
end

-- 數量變多、原本最後兩則還在原處＝只有新增（新的一律接在最後）：掃新的那段，連原本最後兩則也重掃（它們可能是
-- 包裝接給同作者、同一點的新標記），記進用中的索引，也記進掃描中的一輪（新的在它的 top 之後，這一輪不會再掃）。
-- 一次加太多、或有刪除：回 false，整份重來
local function rgAppend(api, n)
    local c = RG.count
    if n < c or n - c > RG_STEP_N or not rgTailSame(api, c) then return false end
    local sc = RG.scan
    local px = rgScan(api, c > 1 and c - 2 or 0, n, sc and sc.ix)
    if sc and px > sc.px then sc.px = px end
    rgMark(api, n)
    return true
end

-- 附近只有分享給陣營或安全屋的：現查我跟這幾位作者的關係（同原版，WorldMapBaseSymbol.java:252-262）。
-- cand＝nil：附近一位都沒有（Kahlua 沒有 next，空表由 rgNear 存成 nil）；nc＝cand 裡幾位
local function rgMember(cand, nc)
    if not cand then return false end
    local me = RG.me
    local faction, house = Faction.getPlayerFaction(me), SafeHouse.hasSafehouse(me)
    if faction == nil and house == nil then return false end
    if nc > RG_MAX_AUTHORS then return true end
    for author, f in pairs(cand) do
        if faction ~= nil and f ~= 2 and Faction.getPlayerFaction(author) == faction then return true end
        if house ~= nil and f >= 2 and SafeHouse.hasSafehouse(author) == house then return true end
    end
    return false
end

-- 視野在動：縮放（動畫每幀走剩下的 diff×ms/187.5，WorldMapRenderer.java:492-505）、等軸測轉場（:513-551）、
-- 小地圖改大小（投影在本體 render 的 setMap 才換）都到本體 render 才套用。顯示縮放或大小跟上一幀不同、等軸測切換後
-- RG_TURN_MS 內和那之後的一幀、剛按了縮放（滾輪、兩顆按鈕記的旗標；目標縮放 Lua 讀不到）都算；第一次畫也算。
-- wall＝系統時鐘：原版轉場用 System.currentTimeMillis 算（:515-520、544-546），時鐘往回調到切換後 175ms 以前，原版
-- 又在轉場；所以留著起點，系統時鐘還沒走過它加 RG_TURN_MS 都算在轉。原版的起點在切換那幀的本體 render 才取樣，比這裡晚，
-- 中間可能卡頓或校時：下一次呼叫時本體已經畫過，起點取這次的系統時鐘（中間往前調也算到）與切換時的系統時鐘加經過的
-- 伺服器時間（mono，往回調也算到）的大者。伺服器時間有一端是 0 時只取前者
local function rgMoving(inner, wall, mono)
    local q = inner._minidoracatRSGate
    if not q then
        q = {}
        inner._minidoracatRSGate = q
    end
    local mapAPI = inner.mapAPI
    local z, iso, w, h = mapAPI:getZoomF(), mapAPI:getBoolean("Isometric"), inner.width, inner.height
    if q.z ~= nil and iso ~= q.iso then
        q.isoAt, q.isoMono, q.isoNext = wall, mono, true
    elseif q.isoNext then
        local up = (mono ~= 0 and q.isoMono ~= 0) and q.isoAt + mono - q.isoMono or wall
        q.isoAt, q.isoNext = math.max(wall, up), nil
    end
    local turning = q.isoAt ~= nil and wall < q.isoAt + RG_TURN_MS
    local moving = inner._minidoracatRSZoom or turning or q.turning or z ~= q.z or w ~= q.w or h ~= q.h
    inner._minidoracatRSZoom, q.z, q.iso, q.w, q.h, q.turning = nil, z, iso, w, h, turning
    return moving
end

-- 視野外擴一倍內有沒有我看得到的；同一份索引、格範圍沒變就沿用這張小地圖上次找到的格與作者（q 由 rgMoving 建）。
-- 作者超過 RG_MAX_AUTHORS 位就不再收（rgMember 照想要值），全部可見的格照樣看完
local function rgNear(inner)
    if RG.px >= math.min(inner.width, inner.height) then return true end
    local x1, x2, y1, y2 = Core.visibleWorldAABB(inner)
    local w, h = x2 - x1, y2 - y1
    if not (w > 4 and h > 4) then return true end -- 還沒就緒：視野外框四邊各加 2 格，寬高至少 4
    local k1, k2 = rgKey(x1 - w, y1 - h), rgKey(x2 + w, y2 + h)
    local bx1, by1 = (k1 - k1 % 65536) / 65536, k1 % 65536
    local bx2, by2 = (k2 - k2 % 65536) / 65536, k2 % 65536
    if (bx2 - bx1 + 1) * (by2 - by1 + 1) > RG_MAX_CELLS then return true end
    local q = inner._minidoracatRSGate
    if not (q.gen == RG.gen and q.ver == RG.ver and q.k1 == k1 and q.k2 == k2) then
        local vis, grp, near, cand, nc = RG.live.vis, RG.live.grp, false, {}, 0
        for bx = bx1, bx2 do
            local base = bx * 65536
            for by = by1, by2 do
                local k = base + by
                if vis[k] then
                    near = true
                    break
                end
                local g = nc <= RG_MAX_AUTHORS and grp[k]
                if g then
                    for author, f in pairs(g) do
                        local o = cand[author]
                        if o == nil then nc = nc + 1 end
                        cand[author] = (o == nil or o == f) and f or 3
                        if nc > RG_MAX_AUTHORS then break end
                    end
                end
            end
            if near then break end
        end
        q.gen, q.ver, q.k1, q.k2, q.near, q.cand, q.nc = RG.gen, RG.ver, k1, k2, near, nc > 0 and cand or nil, nc
    end
    return q.near or rgMember(q.cand, q.nc)
end

-- 照索引判這張小地圖附近有沒有：true＝要畫（索引還沒好、視野在動也算）。gate＝false（想要值關、E2E 對照）時只記視野。
-- 清單每個 UI 幀都要核對（齒輪面板開著、被蓋住、「符號」關著也核對）：漏掉一幀，幾幀的增刪合在一起看，最後兩則可能
-- 剛好對得上，別幀的新增會被當成同一幀的修改。所以上一個 UI 幀沒核對（小地圖沒畫、想要值或閘門關著）、時間倒退，
-- 都整份重來。時間用 MP 客戶端的伺服器時間：System.nanoTime 加連線時校準好的位移（GameTime.java:140-172、
-- TimeSyncPacket.java:31-35,52），系統時鐘被調整不跟著跳；getTimestampMs 是系統時鐘，往回調可以藏在一幀裡看不出來、
-- 讓重掃晚超過 2 秒。還沒校準（0，單人也是）照想要值。視野照樣每次都記（等軸測轉場跟原版一樣看系統時鐘）
local function rgCheck(inner, mapAPI, gate)
    local now = GameTime.getServerTimeMills()
    local moving = rgMoving(inner, getTimestampMs(), now)
    if now == 0 or not gate then return true end
    if RG.checkedAt and (RG.frame - RG.checkedAt > 1 or now < RG.lastNow) then rgDirty() end
    RG.checkedAt, RG.lastNow = RG.frame, now
    RG.me = RG.me or getClientUsername()
    if RG.count then
        local n = RG.api:getSymbolCount()
        if n == RG.count then
            if not rgTailSame(RG.api, n) then rgDirty() end
        elseif not rgAppend(RG.api, n) then
            rgDirty()
        end
    end
    if not mapAPI:getBoolean("Symbols") or (Core.miniMapCovered and Core.miniMapCovered(inner)) then return false end
    if inner.parent and inner.parent._minidoracatEditing then return true end
    local panel = inner.parent and inner.parent.optionsUI
    if panel and panel:isVisible() then return true end
    local own = mapAPI:getSymbolsAPIv2()
    if not RG.seenAt or now < RG.seenAt or now - RG.seenAt > RG_STALE_MS then
        rgDirty() -- 讀的那張小地圖一陣子沒掃（關著、被蓋住）：整份重來、改讀這張的
        RG.api = own
    end
    if own == RG.api then RG.seenAt = now end
    rgStep(RG.api, now)
    -- frame＝0：沒收到 UI 幀事件，認不出漏掉的幀，照想要值
    if moving or not RG.live or RG.frame == 0 then return true end
    return not mapAPI:getBoolean("MiniMapSymbols") or rgNear(inner), now
end

-- 以第一筆為圓心，不把一整條路上的標記串起來。16 px 格的對角線 < 24 px，
-- 每格最多一個圓心；查左右各兩格，跨格也能收合，密集時不做兩兩比較。
local function clusterAt(grid, x, y)
    local key = math.floor(x / 16) * 65536 + math.floor(y / 16)
    if grid[key] then return grid[key] end
    for i = -2, 2 do
        for j = -2, 2 do
            local g = grid[key + i * 65536 + j]
            if g then
                local dx, dy = g.x - x, g.y - y
                if dx * dx + dy * dy <= 24 * 24 then return g end
            end
        end
    end
    local g = { x = x, y = y }
    grid[key] = g
    return g
end

-- 位置及可見性都取本張圖，不把索引中的「可能可見」當成授權。按原版清單順序選代表。
local function clusterGroups(inner, api, zoom, compact)
    local x1, x2, y1, y2 = Core.visibleWorldAABB(inner)
    local first, last = rgKey(x1, y1), rgKey(x2, y2)
    local indices, groups = {}, {}
    local left, right = first - first % 65536, last - last % 65536
    local top, bottom = first % 65536, last % 65536
    local cells = RG.live.points
    if ((right - left) / 65536 + 1) * (bottom - top + 1) > RG_MAX_CELLS then
        -- 極遠視野改走有標記的格，不逐格查大片空地。
        for key, cell in pairs(cells) do
            if key >= first and key <= last and key % 65536 >= top and key % 65536 <= bottom then
                for i in pairs(cell) do indices[#indices + 1] = i end
            end
        end
    else
        for bx = left, right, 65536 do
            for by = top, bottom do
                local cell = cells[bx + by]
                if cell then
                    for i in pairs(cell) do indices[#indices + 1] = i end
                end
            end
        end
    end
    if #indices < 3 then return groups end
    -- Kahlua 遞迴快排有堆疊上限，改用不配置暫存陣列的 Shell 排序。
    local gap = 1
    while gap * 3 + 1 < #indices do gap = gap * 3 + 1 end
    while gap >= 1 do
        for i = gap + 1, #indices do
            local v, j = indices[i], i
            while j > gap and indices[j - gap] > v do
                indices[j] = indices[j - gap]
                j = j - gap
            end
            indices[j] = v
        end
        gap = (gap - 1) / 3
    end
    local authors = {}
    for n = 1, #indices do
        local i = indices[n]
        if i ~= indices[n - 1] then -- 移動中的標記可能同時在新舊格
            local s = api:getSymbolByIndex(i)
            local wx, wy = s:getWorldX(), s:getWorldY()
            if wx >= x1 and wx <= x2 and wy >= y1 and wy <= y2 and s:isShared() and not s:isAuthorLocalPlayer()
                and (not compact or not s:isText()) and (s:isText() or s:getSymbolID() ~= "TTF_mapInkDot") then
                local x, y = inner.mapAPI:worldToUIX(wx, wy), inner.mapAPI:worldToUIY(wx, wy)
                if x >= 0 and x < inner.width and y >= 0 and y < inner.height
                    and s:getDisplayWidth() >= 10 and s:getDisplayHeight() >= 10 and s:isVisible()
                    and s:getAlpha() > 0 and s:getMinZoom() <= zoom and s:getMaxZoom() >= zoom then
                    local author = s:getAuthor()
                    if author and author ~= "" then
                        local grid = authors[author]
                        if not grid then grid = {}; authors[author] = grid end
                        local g = clusterAt(grid, x, y)
                        g[#g + 1] = { i = i, s = s, wx = wx, wy = wy, dx = x - g.x, dy = y - g.y }
                        if #g == 3 then
                            g.author = author
                            groups[#groups + 1] = g
                        end
                    end
                end
            end
        end
    end
    return groups
end

-- UIWorldMap 先複製可見標記才進 inner 的 Lua prerender。只在這段同步呼叫內暫藏，
-- 還原早於任何加繪、命中或下一張地圖；子元件沒畫到時由外框 render 兜底。
local hidden = {}
function Core.restoreRemoteClusters()
    for i = #hidden, 1, -1 do
        hidden[i]:setVisible(true)
        hidden[i] = nil
    end
end

local function clusterVisible(inner, api, g)
    -- 開著原版分享設定時 isVisible 會放行隱藏作者，數量仍不該洩漏。
    if api:isAuthorHidden(g.author) then return false end
    local first = g[1]
    g.x, g.y = inner.mapAPI:worldToUIX(first.wx, first.wy), inner.mapAPI:worldToUIY(first.wx, first.wy)
    for i = 1, #g do
        local p = g[i]
        local x, y = g.x + p.dx, g.y + p.dy
        if x < 0 or x >= inner.width or y < 0 or y >= inner.height
            or not rgSame(api, p.i, p.s, p.wx, p.wy, g.author)
            or not p.s:isShared() or p.s:isAuthorLocalPlayer() or not p.s:isVisible() then return false end
    end
    return true
end

local function prepareClusters(inner, now)
    local q = inner._minidoracatRSGate
    local api = inner.mapAPI:getSymbolsAPIv2()
    local compact = inner.mapAPI:getBoolean("MiniMapSymbols")
    local c = q.clusters
    if not c or c.index ~= RG.live or c.count ~= RG.count or c.compact ~= compact or now >= c.expires then
        c = { index = RG.live, count = RG.count, compact = compact, expires = now + 250,
            groups = clusterGroups(inner, api, q.z, compact) }
        q.clusters = c
    end
    for i = 1, #c.groups do
        local g = c.groups[i]
        g.show = clusterVisible(inner, api, g)
        if g.show then
            for j = 2, #g do
                local s = g[j].s
                hidden[#hidden + 1] = s
                s:setVisible(false)
            end
        else
            q.clusters = nil
        end
    end
    if #hidden > 0 then inner._minidoracatClusters = c.groups end
end

function Core.drawRemoteClusters(inner)
    local tm, font, tz = getTextManager(), UIFont.Small, Core.mapTextZoom()
    local h = tm:getFontHeight(font) * tz + 2
    local bottom = inner.height - (inner._minidoracatNavBarH or 0)
    for _, g in ipairs(inner._minidoracatClusters) do
        if g.show then
            local label = "x" .. tostring(#g)
            local w = tm:MeasureStringX(font, label) * tz + 8
            if w <= inner.width and h <= bottom then
                local x = math.floor(math.max(0, math.min(inner.width - w, g.x + 7)))
                local y = math.floor(math.max(0, math.min(bottom - h, g.y - h - 4)))
                inner:drawRect(x, y, w, h, 0.93, 0.07, 0.09, 0.11)
                Core.drawMapText(inner, label, x + 4, y + 1, 1, 0.85, 0.4, 1, font, tz)
            end
        end
    end
end

-- 小地圖外框 prerender 每幀呼叫（主檔的實例 prerender、_Resize.lua 的類別包裝），在回中（prerenderHack）之後。
-- Core.remoteGateOff＝E2E 對照用，照想要值。索引或查詢出錯＝照想要值（只會多畫），log 一次
function Core.remoteSymbolsGate(inner)
    inner._minidoracatClusters = nil
    if not (isClient() and Core.modOptions) then return end
    local mapAPI = inner.mapAPI
    local want = Core.getBoolOption("RemoteSymbols", true) == true
    local gate = want and not Core.remoteGateOff
    local ok, near, now = pcall(rgCheck, inner, mapAPI, gate)
    if not ok then
        rgDirty()
        if not RG.errLogged then
            RG.errLogged = true
            print("[MinidoracatMiniMap] remote symbols gate failed: " .. tostring(near))
        end
        near = true
    end
    local eff = want and (not gate or near)
    if mapAPI:getBoolean("RemoteSymbols") ~= eff then mapAPI:setBoolean("RemoteSymbols", eff) end
    -- remoteClusterOff：實機 A/B 僅停收合，原版可見性閘門照跑。
    if not (ok and eff and now and RG.count >= 3 and not Core.remoteClusterOff and inner:isVisible()) then
        if inner._minidoracatRSGate then inner._minidoracatRSGate.clusters = nil end
        return
    end
    local ready, err = pcall(prepareClusters, inner, now)
    if not ready then
        Core.restoreRemoteClusters()
        inner._minidoracatRSGate.clusters = nil
        if not RG.clusterError then
            RG.clusterError = true
            print("[MinidoracatMiniMap] remote symbol clustering failed: " .. tostring(err))
        end
    end
end

-- 齒輪面板的勾選框讀引擎值（synchUI＝ISMiniMap.lua:128-153，打開面板時先 synchUI 再顯示，:585-599）：
-- 先把被閘門壓著的值還原成想要值；面板開著時閘門不壓
local originalSynchUI = ISMiniMapOptionsPanel and ISMiniMapOptionsPanel.synchUI
if originalSynchUI then
    function ISMiniMapOptionsPanel:synchUI()
        local mapAPI = self.map and self.map.mapAPI
        if mapAPI and isClient() and Core.modOptions then
            local want = Core.getBoolOption("RemoteSymbols", true) == true
            if mapAPI:getBoolean("RemoteSymbols") ~= want then mapAPI:setBoolean("RemoteSymbols", want) end
        end
        return originalSynchUI(self)
    end
end

-- 小地圖的縮放入口（ISMiniMap.lua:271-274 滾輪、:569-575 兩顆按鈕，按鈕在建立時才取這兩個函式，:429-434）：
-- zoomAt 只改目標縮放，顯示縮放到本體 render 才動，閘門看不到第一步：記一筆，下一次閘門照想要值（rgMoving）
for _, hook in ipairs({ { ISMiniMapInner, "onMouseWheel" }, { ISMiniMapOuter, "onButton2", true },
        { ISMiniMapOuter, "onButton3", true } }) do
    local class, name, outer = hook[1], hook[2], hook[3]
    local orig = class and class[name]
    if orig then
        class[name] = function(self, ...)
            local inner = outer and self.inner or self
            if inner then inner._minidoracatRSZoom = true end
            return orig(self, ...)
        end
    end
end
