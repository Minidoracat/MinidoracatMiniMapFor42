-- 其他玩家標記：主開關存 ModOptions、三個入口同步兩張地圖（主檔切片），
-- 作者清單的可見規則、「只看陣營與安全屋成員」篩選（含 TwisTonFire 手繪重設可見度後再藏回）、世界地圖右鍵「隱藏 X 的標記」、
-- 新標記預設分享，與小地圖附近沒有分享標記時壓掉引擎 RemoteSymbols 的閘門（_RemoteSymbols.lua）。
-- 標準 Lua，不是 Kahlua；原版符號 API 是假物件，介面照 WorldMapSymbolsV2.java:72-149、293-299、401-513。
local CLIENT = arg and arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/"
local compile = loadstring or load
local assertions, failures = 0, 0
local function check(value, label)
    assertions = assertions + 1
    if not value then failures = failures + 1; io.write("FAIL " .. label .. "\n") end
end
local function checkEq(actual, expected, label)
    check(actual == expected, label .. " (expected=" .. tostring(expected) .. ", actual=" .. tostring(actual) .. ")")
end
local function readFile(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return s
end

-- ── 一、作者清單與右鍵（_RemoteSymbols.lua 整檔載入）────────────────────────────
-- t: author, everyone, faction, safehouse, players（指名清單）, own（自己分享的）, private（沒分享）, text（文字標記）, x／y（世界座標）
local env = { mp = true, minimap = nil, factions = {}, houses = {}, opts = {}, sets = 0, now = 1000, events = {} }
local function symbol(t)
    local s = { t = t }
    function s:setVisible(v) t.visible = v; env.sets = env.sets + 1 end
    function s:isShared() return not t.private end
    function s:isAuthorLocalPlayer() return t.own == true end
    function s:isText() return t.text == true end
    function s:getSymbolID() return t.id or "ArrowNorth" end
    function s:getMinZoom() return t.min or 0 end
    function s:getMaxZoom() return t.max or 24 end
    function s:getAlpha() return t.alpha or 1 end
    function s:isVisible() return t.visible ~= false and t.everyone and not t.blocked end
    function s:getWorldX() return t.x or 0 end
    function s:getWorldY() return t.y or 0 end
    function s:getAuthor() return t.author end
    function s:isVisibleToEveryone() return t.everyone == true end
    function s:isVisibleToFaction() return t.faction == true end
    function s:isVisibleToSafehouse() return t.safehouse == true end
    function s:getVisibleToPlayerCount() return t.players and #t.players or 0 end
    function s:getVisibleToPlayerByIndex(i) return t.players[i + 1] end
    function s:getDisplayWidth() return t.w or 20 end   -- 顯示大小：w／h＝寬高 px，d＝getDisplayScale，zoom＝isApplyZoom
    function s:getDisplayHeight() return t.h or 20 end
    function s:getDisplayScale() return t.d or 1 end
    function s:isApplyZoom() return t.zoom ~= false end
    function s:getAnchorX() return t.ax or 0.5 end -- 錨點：原版 UI 放的都是 0.5
    function s:getAnchorY() return t.ay or 0.5 end
    return s
end
local function symbolsApi(list)
    local api = { list = list, hidden = {}, hit = -1, calls = 0 }
    function api:getSymbolCount() return #self.list end
    function api:getSymbolByIndex(i) return self.list[i + 1] end
    function api:hitTest() return self.hit end
    function api:setAuthorHidden(author, hidden) self.hidden[author] = hidden or nil; self.calls = self.calls + 1 end
    function api:isAuthorHidden(author) return self.hidden[author] == true end
    return api
end
local function mapOf(api) return { mapAPI = { getSymbolsAPIv2 = function() return api end } } end

-- 陣營／安全屋：getPlayers():size() 是篩選的「圈內人數」簽章
local function group()
    local g = { n = 1 }
    function g:getPlayers() local owner = self; return { size = function() return owner.n end } end
    return g
end
function isClient() return env.mp end
function getClientUsername() return "me" end -- 引擎的可見主體＝GameClient.username
function getTimestampMs() return env.now + (env.wallSkew or 0) end -- 系統時鐘：wallSkew＝被往回調了多少
GameTime = { getServerTimeMills = function() return env.unsynced and 0 or env.now end } -- 單調的伺服器時間
function getText(key, ...) return key .. ":" .. table.concat({ ... }, ",") end
function getSpecificPlayer(pn)
    if pn == 0 then return { getUsername = function() return "me" end } end
end
function getPlayerMiniMap(pn)
    if pn == 0 and env.minimap then return { inner = env.minimap } end
end
ISWorldMap_instance = nil
Faction = { getPlayerFaction = function(name) return env.factions[name] end }
SafeHouse = { hasSafehouse = function(name) return env.houses[name] end }
local function event(name) return { Add = function(fn) env.events[name] = fn end } end
Events = { OnTick = { Add = function(fn) env.tick = fn end }, OnGameStart = { Add = function(fn) env.gameStart = fn end },
    OnSafehousesChanged = event("OnSafehousesChanged"), SyncFaction = event("SyncFaction"), OnPreUIDraw = event("OnPreUIDraw") }
-- 原版齒輪面板（ISMiniMap.lua:128-153）：勾選框讀引擎值
ISMiniMapOptionsPanel = { synchUI = function(self) env.panelSaw = self.map.mapAPI:getBoolean("RemoteSymbols") end }
env.applies, env.saves = 0, 0
MinidoracatMiniMapCore = { ready = true, getBoolOption = function(id, default)
    if env.opts[id] == nil then return default end
    return env.opts[id]
end, getComboIndex = function(id, default) return env.opts[id] or default end, modOptions = {
    getOption = function(_, id) return { setValue = function(_, v) env.opts[id] = v end } end,
    apply = function() env.applies = env.applies + 1 end,
} }
-- 原版放標記與放文字（ISWorldMapSymbols.lua:127-144、239-285）：先把新的一則加到清單尾端，再設顏色等；
-- 放文字時空字或按取消就直接返回。本檔載入時包它們，所以要在載入前建好
local function ownSymbol()
    local s = { calls = {} }
    function s:setRGBA() self.calls[#self.calls + 1] = "rgba" end
    function s:isPrivate() return self.sharing == nil end
    function s:setSharing(t) self.calls[#self.calls + 1] = "share"; self.sharing = t end
    return s
end
ISWorldMapSymbolTool_AddSymbol = {}
function ISWorldMapSymbolTool_AddSymbol:addSymbol()
    local s = ownSymbol()
    table.insert(self.symbolsAPI.list, s)
    s:setRGBA(1, 0, 0, 1)
end
ISWorldMapSymbolTool_AddNote = {}
function ISWorldMapSymbolTool_AddNote:onNoteAdded(button)
    if button.internal ~= "OK" or button.text == "" then return end
    local s = ownSymbol()
    table.insert(self.symbolsAPI.list, s)
    s:setRGBA(1, 1, 1, 1)
end
-- 移動工具（ISWorldMapSymbols.lua:560-573）：放開時拖的那則已分享就送修改、放回原位，然後放掉；按住 Shift 拖時
-- dragging 是複本。先分享再交給原版，原版會對已經送走的那則送修改
ISWorldMapSymbolTool_MoveAnnotation = {}
function ISWorldMapSymbolTool_MoveAnnotation:onMouseUp()
    if not self.dragging then return false end
    if self.dragging.sharing then self.dragging.calls[#self.dragging.calls + 1] = "modify" end
    self.dragging = nil
    return true
end
-- 小地圖的縮放入口（ISMiniMap.lua:271-274、569-575）：本檔載入時包它們，閘門靠它們知道剛按了縮放
ISMiniMapInner = { onMouseWheel = function(self, del) self.wheel = del; return true end }
ISMiniMapOuter = { onButton2 = function(self) self.zoomed = 1 end, onButton3 = function(self) self.zoomed = -1 end }
PZAPI = { ModOptions = { save = function() env.saves = env.saves + 1 end } }
assert(compile(readFile(CLIENT .. "MinidoracatMiniMap_RemoteSymbols.lua"), "@_RemoteSymbols.lua"))()
local Core = MinidoracatMiniMapCore

local F1, F2, H1, H2 = group(), group(), group(), group()
env.factions = { me = F1, dave = F1, carol = F2 }
env.houses = { me = H1, erin = H1, frank = H2 }
local api = symbolsApi({
    symbol{ author = "bob", everyone = true },
    symbol{ author = "alice", everyone = true },
    symbol{ author = "alice", everyone = true },
    symbol{ author = "me", everyone = true, own = true },
    symbol{ author = "me", private = true },
    symbol{ author = "carol", faction = true },          -- 別的陣營：看不到
    symbol{ author = "dave", faction = true },           -- 同陣營
    symbol{ author = "erin", safehouse = true },         -- 同安全屋
    symbol{ author = "frank", safehouse = true },        -- 別的安全屋：看不到
    symbol{ author = "gina", players = { "x", "me" } },  -- 指名給我
    symbol{ author = "hank", players = { "x" } },        -- 沒指名我：看不到
})
env.minimap = mapOf(api)

local function keys(items)
    local out = {}
    for i = 1, #items do out[i] = items[i].key end
    return table.concat(out, ",")
end
local items = Core.remoteSymbolAuthors(0)
checkEq(keys(items), "alice,bob,dave,erin,gina", "R1 lists authors I can see, sorted")
checkEq(items[1].label, "UI_MinidoracatMiniMap_RemoteAuthorChip:alice,2", "R1 label carries the symbol count")
check(not keys(items):find("me", 1, true), "R2 own and private symbols are not listed")
check(not keys(items):find("carol", 1, true), "R3 a faction-only share from another faction leaks no author name")
check(not keys(items):find("frank", 1, true), "R4 a safehouse-only share from another safehouse is not listed")
check(not keys(items):find("hank", 1, true), "R5 a share naming other players only is not listed")

api.hidden.alice = true
checkEq(keys(Core.remoteSymbolAuthors(0)), "alice,bob,dave,erin,gina", "R6 hidden authors stay listed so they can come back")
check(Core.remoteSymbolHidden("alice") and not Core.remoteSymbolHidden("bob"), "R6 hidden state reads the vanilla list")
Core.setRemoteSymbolHidden("alice", false)
check(api.hidden.alice == nil, "R6 un-hiding writes the vanilla list")
Core.setRemoteSymbolHidden("bob", true)
check(api.hidden.bob == true, "R6 hiding writes the vanilla list")
api.hidden.bob = nil

env.minimap = nil
checkEq(#Core.remoteSymbolAuthors(0), 0, "R7 no open map: empty list")
ISWorldMap_instance = mapOf(api)
checkEq(keys(Core.remoteSymbolAuthors(0)), "alice,bob,dave,erin,gina", "R7 falls back to the world map without a mini-map")
ISWorldMap_instance = nil
env.minimap = mapOf(api)
env.mp = false
checkEq(#Core.remoteSymbolAuthors(0), 0, "R8 single player: empty list")
env.mp = true

-- 右鍵：只對游標下、別人分享的標記加一項；選了就把作者藏起來
local function menuAt(index)
    api.hit = index
    local context = { options = {} }
    function context:addOption(name, target, fn) self.options[#self.options + 1] = { name = name, target = target, fn = fn } end
    Core.remoteSymbolHideOption(context, mapOf(api), 10, 20)
    return context.options
end
checkEq(#menuAt(-1), 0, "H1 nothing under the cursor: no option")
checkEq(#menuAt(3), 0, "H2 own shared symbol: no option")
checkEq(#menuAt(4), 0, "H2 private symbol: no option")
local opts = menuAt(1)
checkEq(#opts, 1, "H3 another player's shared symbol: one option")
checkEq(opts[1] and opts[1].name, "UI_MinidoracatMiniMap_HideAuthor:alice", "H3 option names the author")
opts[1].fn(opts[1].target)
check(api.hidden.alice == true, "H3 choosing it hides the author")
api.hidden.alice = nil
env.mp = false
checkEq(#menuAt(1), 0, "H4 single player: no option")
env.mp = true

-- 只看陣營與安全屋成員：本機可見旗標，圈外不畫、圈內照常；自己的與私人標記不碰
local function vis(i) return api.list[i].t.visible end
Core.remoteScopeApply()
checkEq(env.sets, 0, "T1 filter never turned on: no symbol is touched")
env.opts.RemoteTrustedOnly = true
Core.remoteScopeApply()
check(vis(1) == false and vis(2) == false and vis(10) == false, "T2 outsiders' shares are hidden (bob, alice, gina)")
check(vis(6) == false and vis(9) == false, "T2 shares from another faction or safehouse are hidden")
check(vis(7) == nil and vis(8) == nil, "T2 faction and safehouse members are left alone, so they stay shown (dave, erin)")
check(vis(4) == nil and vis(5) == nil, "T2 own and private symbols are left alone")
local sets = env.sets
for _ = 1, 30 do env.tick() end
checkEq(env.sets, sets, "T3 nothing changed: the periodic check does not rescan")
api.list[#api.list + 1] = symbol{ author = "ivan", everyone = true }
for _ = 1, 29 do env.tick() end
checkEq(vis(12), nil, "T4 the check runs every 30 ticks")
env.tick()
checkEq(vis(12), false, "T4 a share that arrives later is hidden on the next check")
env.factions.bob, F1.n = F1, 2
for _ = 1, 30 do env.tick() end
check(vis(1) == true, "T5 an author who joins my faction comes back on the next check")
env.factions.bob, F1.n = nil, 1
env.opts.RemoteTrustedOnly = false
Core.remoteScopeApply()
check(vis(1) == true and vis(2) == true and vis(6) == true and vis(12) == true, "T6 filter off shows the outsiders again")
sets = env.sets
Core.remoteScopeApply()
checkEq(env.sets, sets, "T6 filter off: later checks do no work")
table.remove(api.list)
env.mp = false
env.opts.RemoteTrustedOnly = true
Core.remoteScopeApply()
checkEq(env.sets, sets, "T7 single player: nothing to filter")
env.mp = true

-- chip：亮＝畫得出來；開著篩選時點開圈外作者前，其他圈外作者先記進原版隱藏名單
local byKey = {}
for _, it in ipairs(Core.remoteSymbolAuthors(0)) do byKey[it.key] = it end
check(byKey.dave.trusted and byKey.erin.trusted, "C1 faction and safehouse members are marked trusted")
check(not byKey.alice.trusted and not byKey.gina.trusted, "C1 others, including a player who named me, are not")
check(not Core.remoteAuthorShown(byKey.alice) and Core.remoteAuthorShown(byKey.dave), "C2 filter on: outsiders off, members on")
env.opts.RemoteTrustedOnly = false
check(Core.remoteAuthorShown(byKey.alice), "C2 filter off: an outsider's chip is on")
api.hidden.dave = true
check(not Core.remoteAuthorShown(byKey.dave), "C2 a hidden member's chip is off")
api.hidden.dave = nil
Core.remoteHideOutsiders("alice", 0)
check(api.hidden.bob == true and api.hidden.gina == true, "C3 the other outsiders are written to the vanilla list")
check(api.hidden.alice == nil and api.hidden.dave == nil and api.hidden.erin == nil, "C3 the kept author and members are not")
local calls = api.calls
Core.setRemoteSymbolHidden("bob", true)
checkEq(api.calls, calls, "C4 hiding an author who is already hidden sends no packet")
Core.remoteShowAllAuthors(0)
check(next(api.hidden) == nil, "C5 show all puts every listed author back")
env.factions.gina = F1
check(Core.remoteAuthorTrusted("gina") and not byKey.gina.trusted, "C6 trust is looked up now, not from the list snapshot")
env.factions.gina = nil
check(not Core.remoteAuthorTrusted("gina"), "C6 leaving the faction makes the author an outsider again")
check(byKey.dave.tag == "faction" and byKey.erin.tag == "safehouse" and byKey.alice.tag == nil,
    "C7 the tag tells a faction member from a safehouse member")
checkEq(byKey.alice.count, 2, "C7 count carries the symbol count")

-- 切換規則（設定分類的作者按鈕與清單視窗共用）
env.opts.RemoteTrustedOnly = true
api.hidden = { alice = true }
local applies, saves = env.applies, env.saves
Core.remoteAuthorSet("alice", true, 0)
check(api.hidden.alice == nil, "M1 turning an outsider on shows that author")
check(api.hidden.bob == true and api.hidden.gina == true and api.hidden.dave == nil and api.hidden.erin == nil,
    "M1 the other outsiders stay hidden through the vanilla list; members are untouched")
check(env.opts.RemoteTrustedOnly == false and env.applies == applies + 1 and env.saves == saves + 1,
    "M1 the filter turns off, is applied and saved")
api.hidden = {}
env.opts.RemoteTrustedOnly = true
Core.remoteAuthorSet("dave", true, 0)
check(env.opts.RemoteTrustedOnly == true and next(api.hidden) == nil, "M2 turning a member on changes nothing else")
Core.remoteAuthorSet("bob", false, 0)
check(api.hidden.bob == true and env.opts.RemoteTrustedOnly == true, "M3 hiding an author keeps the filter")
api.hidden = {}
env.factions.gina = F1
Core.remoteAuthorSet("gina", true, 0)
check(env.opts.RemoteTrustedOnly == true and next(api.hidden) == nil, "M4 an author who just joined my faction counts as a member")
env.factions.gina = nil
Core.remoteAuthorSetMany({ byKey.alice, byKey.dave }, true)
check(env.opts.RemoteTrustedOnly == false and next(api.hidden) == nil,
    "M5 showing several including an outsider turns the filter off without hiding anyone")
env.opts.RemoteTrustedOnly = true
Core.remoteAuthorSetMany({ byKey.alice, byKey.bob }, false)
check(api.hidden.alice and api.hidden.bob and api.hidden.gina == nil and env.opts.RemoteTrustedOnly == true,
    "M6 hiding several touches only those and keeps the filter")
api.hidden = {}
env.opts.RemoteTrustedOnly = false
-- 作者清單簽章：新分享、圈內人數、本 MOD 改隱藏名單都會讓它變；什麼都沒變就不變
local sig0 = Core.remoteListSig(0)
checkEq(Core.remoteListSig(0), sig0, "L1 nothing changed: same signature")
api.list[#api.list + 1] = symbol{ author = "ivan", everyone = true }
local sig1 = Core.remoteListSig(0)
check(sig1 ~= sig0, "L2 a new share changes the signature")
table.remove(api.list)
F1.n = 3
check(Core.remoteListSig(0) ~= sig0, "L3 my faction's size changes the signature")
F1.n = 1
opts = menuAt(1)
opts[1].fn(opts[1].target)
check(api.hidden.alice == true and Core.remoteListSig(0) ~= sig0, "L4 hiding from the right-click menu changes the signature")
-- 分割畫面第 2 位角色（帳號 p2）：可見主體還是連線的主帳號（GameClient.username），簽章跟著主帳號的群組走
local realSpecific, realMiniMapOf = getSpecificPlayer, getPlayerMiniMap
function getSpecificPlayer(pn)
    if pn == 1 then return { getUsername = function() return "p2" end } end
    return realSpecific(pn)
end
function getPlayerMiniMap(pn) return realMiniMapOf(pn == 1 and 0 or pn) end
local sigP2 = Core.remoteListSig(1)
env.factions.p2 = F2
checkEq(Core.remoteListSig(1), sigP2, "L5 player 2's own faction does not change their signature (the engine uses the connected account)")
env.factions.me = F2
check(Core.remoteListSig(1) ~= sigP2, "L5 the connected account's faction changes player 2's signature")
env.factions.me, env.factions.p2 = F1, nil
getSpecificPlayer, getPlayerMiniMap = realSpecific, realMiniMapOf
api.hidden.alice = nil
env.opts.RemoteTrustedOnly = nil

-- 新標記預設分享：世界地圖放好的標記或文字照選項分享，原版設好顏色之後才送；私人（預設）、單機、紙本地圖都不分享
local function tool(isWorldMap) return { symbolsUI = { isWorldMap = isWorldMap }, symbolsAPI = symbolsApi({}) } end
local function placeSymbol(t)
    ISWorldMapSymbolTool_AddSymbol.addSymbol(t, 1, 2)
    return t.symbolsAPI.list[#t.symbolsAPI.list]
end
local function placeNote(t, text)
    ISWorldMapSymbolTool_AddNote.onNoteAdded(t, { internal = "OK", text = text }, 0)
    return t.symbolsAPI.list[#t.symbolsAPI.list]
end
local wm = tool(true)
check(placeSymbol(wm).sharing == nil, "D1 default (private): a new symbol stays private")
env.opts.SymbolShareDefault = 2
local placed = placeSymbol(wm)
check(placed.sharing and placed.sharing.everyone == true, "D2 everyone: a new symbol is shared with everyone")
checkEq(table.concat(placed.calls, ","), "rgba,share", "D2 shared after vanilla finished setting it up")
env.opts.SymbolShareDefault = 3
placed = placeNote(wm, "camp")
check(placed.sharing and placed.sharing.everyone == false and placed.sharing.faction == true
    and placed.sharing.safehouse == true, "D3 faction and safehouse: a new note is shared with both")
env.opts.SymbolShareDefault = 1
local mine = placeSymbol(wm)
env.opts.SymbolShareDefault = 2
placeNote(wm, "")
check(mine.sharing == nil, "D4 nothing added (empty note): the last old symbol is not shared")
check(placeSymbol(tool(false)).sharing == nil, "D5 paper map symbols are never shared")
env.mp = false
check(placeSymbol(wm).sharing == nil, "D6 single player: nothing is shared")
env.mp = true
-- 移動工具：按住 Shift 拖出的複本放開才分享；單純移動自己的私人標記不分享
local function release(t, dragged, copying)
    t.dragging, t.isCopying = dragged, copying
    ISWorldMapSymbolTool_MoveAnnotation.onMouseUp(t, 1, 2)
    return dragged
end
local copied = release(wm, ownSymbol(), true)
check(copied.sharing and copied.sharing.everyone == true, "D7 Shift-drag copy: shared on release")
checkEq(table.concat(copied.calls, ","), "share", "D7 shared after vanilla released the drag (no stray modify)")
check(release(wm, ownSymbol(), false).sharing == nil, "D7 plain move of my private symbol: stays private")
check(release(tool(false), ownSymbol(), true).sharing == nil, "D7 copy on a paper map: never shared")
env.opts.SymbolShareDefault = 1
check(release(wm, ownSymbol(), true).sharing == nil, "D7 default (private): the copy stays private")
env.opts.SymbolShareDefault = nil

-- TwisTonFire 手繪相容：它的世界地圖 prerenderMap 對手繪點 setVisible(縮放門檻)（TTF_MapInk_Boot.lua:462-468、
-- TTF_MapInk_Tools.lua:683-727），本檔包它，重設過就把藏的再藏回去。假的 TwisTonFire 照抄它的提早返回規則：
-- tracker 不髒、標記數與縮放跟上次一樣就不動；否則每個手繪點照縮放門檻（> 4）重設
local wmUi = { zoom = 10 }
ISWorldMap_instance = { symbolsUI = wmUi }
local ttfLoops = 0
local function ttfApply(ui)
    local t = ui.ttf_mapInkSketchTracker
    if not t then t = { dirty = true }; ui.ttf_mapInkSketchTracker = t end
    if t.symbolCount ~= #api.list then t.dirty = true end
    if not t.dirty and t.lastZoomF == ui.zoom and t.lastBaseMinZoom == 4 then return end
    ttfLoops = ttfLoops + 1
    for _, s in ipairs(api.list) do if s.t.ttf then s.t.visible = ui.zoom > 4 end end
    t.dirty, t.lastZoomF, t.lastBaseMinZoom, t.symbolCount = false, ui.zoom, 4, #api.list
end
TTF_MapInk = nil
env.gameStart()
checkEq(TTF_MapInk, nil, "W1 TwisTonFire not installed: nothing is created or wrapped")
TTF_MapInk = { ApplySketchZoomVisibility = ttfApply }
env.mp = false
env.gameStart()
check(TTF_MapInk.ApplySketchZoomVisibility == ttfApply, "W1 single player: not wrapped")
env.mp = true
env.gameStart()
local wrapped = TTF_MapInk.ApplySketchZoomVisibility
check(wrapped ~= ttfApply, "W2 installed and loaded after this file: wrapped at game start")
env.gameStart()
check(TTF_MapInk.ApplySketchZoomVisibility == wrapped, "W2 a second game start does not wrap again")

local bobDot = symbol{ author = "bob", everyone = true, ttf = true }    -- 圈外分享的手繪點
local daveDot = symbol{ author = "dave", faction = true, ttf = true }   -- 同陣營分享的手繪點
local myDot = symbol{ author = "me", private = true, ttf = true }       -- 自己的私人手繪點
for _, s in ipairs({ bobDot, daveDot, myDot }) do api.list[#api.list + 1] = s end
env.opts.RemoteTrustedOnly = true
Core.remoteScopeApply()
checkEq(bobDot.t.visible, false, "W3 the filter hides an outsider's shared sketch dot")
TTF_MapInk.ApplySketchZoomVisibility(wmUi)
checkEq(ttfLoops, 1, "W3 opening the world map: TwisTonFire resets every sketch dot")
checkEq(bobDot.t.visible, false, "W3 after TwisTonFire's reset the outsider's dot is still hidden")
check(daveDot.t.visible == true and myDot.t.visible == true, "W4 dots the filter did not hide keep TwisTonFire's zoom rule")
sets = env.sets
TTF_MapInk.ApplySketchZoomVisibility(wmUi)
check(ttfLoops == 1 and env.sets == sets, "W5 TwisTonFire did not reset (same zoom and count): no extra work")
wmUi.zoom = 3
TTF_MapInk.ApplySketchZoomVisibility(wmUi)
check(daveDot.t.visible == false and myDot.t.visible == false, "W4 zoomed out: TwisTonFire hides its dots")
api.list[#api.list + 1] = symbol{ author = "ivan", everyone = true }
for _ = 1, 30 do env.tick() end
checkEq(api.list[#api.list].t.visible, false, "W4 a new outsider share is hidden on the next check")
check(daveDot.t.visible == false and myDot.t.visible == false, "W4 the rescan does not show dots TwisTonFire hid by zoom")
wmUi.zoom = 10
TTF_MapInk.ApplySketchZoomVisibility(wmUi)
check(bobDot.t.visible == false and daveDot.t.visible == true, "W3 zooming back in: outsider stays hidden, member shows")
-- 池化的包裝物件：藏過的那則被移除後，包裝接給自己新畫的點（WorldMapSymbolsV2.java:245-263）；不能把它藏起來
bobDot.t.author, bobDot.t.everyone, bobDot.t.private = "me", nil, true
wmUi.zoom = 12
TTF_MapInk.ApplySketchZoomVisibility(wmUi)
checkEq(bobDot.t.visible, true, "W6 a pooled wrapper reused for another symbol is not re-hidden")
bobDot.t.author, bobDot.t.everyone, bobDot.t.private = "bob", true, nil
-- 關掉篩選：放回藏過的，並請 TwisTonFire 重套縮放門檻
wmUi.zoom = 3
TTF_MapInk.ApplySketchZoomVisibility(wmUi)
env.opts.RemoteTrustedOnly = false
Core.remoteScopeApply()
checkEq(wmUi.ttf_mapInkSketchTracker.dirty, true, "W7 un-hiding asks TwisTonFire to reapply its zoom rule")
TTF_MapInk.ApplySketchZoomVisibility(wmUi)
checkEq(bobDot.t.visible, false, "W7 the outsider's dot follows TwisTonFire's zoom rule again")
-- 本檔重載（TwisTonFire 先載入）：不再包一層，包裝讀到新的藏起名單
assert(compile(readFile(CLIENT .. "MinidoracatMiniMap_RemoteSymbols.lua"), "@_RemoteSymbols.lua"))()
env.gameStart()
check(TTF_MapInk.ApplySketchZoomVisibility == wrapped, "W2 reloading this file does not wrap again")
env.opts.RemoteTrustedOnly = true
Core.remoteScopeApply()
wmUi.zoom = 10
TTF_MapInk.ApplySketchZoomVisibility(wmUi)
check(bobDot.t.visible == false and daveDot.t.visible == true, "W2 after reload the wrapper still re-hides")
env.opts.RemoteTrustedOnly = nil
for _ = 1, 4 do table.remove(api.list) end
TTF_MapInk, ISWorldMap_instance = nil, nil

-- ── 一之二、小地圖的分享標記閘門（_RemoteSymbols.lua 檔尾）──────────────────────────────
-- 小地圖視野 (1000..1100)²：外擴一倍＝(900..1200)²，落在 256 格的第 3、4 格；NEAR 在裡面，FAR 不在。小地圖 200×200 px。
-- 閘門在外框 prerender 跑：視野讀 Core.visibleWorldAABB、遮蔽讀 Core.miniMapCovered（主檔，這裡換成假的）
do
    local view = { vMinX = 1000, vMaxX = 1100, vMinY = 1000, vMaxY = 1100 }
    Core.visibleWorldAABB = function(inner)
        local v = inner.view
        return v.vMinX, v.vMaxX, v.vMinY, v.vMaxY
    end
    Core.miniMapCovered = function(inner) return inner.covered == true end
    local gapi = symbolsApi({})
    local function miniMap(v, api)
        local m = { values = { RemoteSymbols = true, Symbols = true, MiniMapSymbols = true, Isometric = true }, parent = {},
            view = v, width = 200, height = 200, zoom = 19 }
        function m:isVisible() return true end
        m.mapAPI = { getBoolean = function(_, n) return m.values[n] end,
            worldToUIX = function(_, x) return (x - v.vMinX) * 2 ^ (m.zoom - 18) end,
            worldToUIY = function(_, _, y) return (y - v.vMinY) * 2 ^ (m.zoom - 18) end,
            setBoolean = function(_, n, value) m.values[n] = value end,
            getZoomF = function() return m.zoom end, -- 顯示縮放（UIWorldMapV1.java:270-272）
            getSymbolsAPIv2 = function() return api or gapi end }
        return m
    end
    local mm = miniMap(view)
    local function frame(ms, covered)
        env.now = env.now + (ms or 16)
        env.events.OnPreUIDraw() -- 新的 UI 幀
        mm.covered = covered
        Core.remoteSymbolsGate(mm)
        return mm.values.RemoteSymbols
    end
    local function settle() -- 等這一輪掃完（有上限，壞了也不會卡住）
        for _ = 1, 40 do if not frame(50) then return end end
    end
    local NEAR, FAR = 1150, 3000
    local function add(t)
        t.x, t.y = t.x or NEAR, t.y or NEAR
        gapi.list[#gapi.list + 1] = symbol(t)
        return gapi.list[#gapi.list]
    end

    checkEq(frame(), true, "G1 a mini-map's first frame: wanted value (the view read here is the previous frame's)")
    checkEq(frame(), false, "G1 no shared symbol nearby: the mini-map's engine RemoteSymbols is off")
    add{ author = "carol", faction = true }                -- 別的陣營
    add{ author = "frank", safehouse = true }              -- 別的安全屋
    add{ author = "hank", players = { "x" } }              -- 沒指名我
    add{ author = "me", everyone = true, own = true }      -- 自己分享的：引擎不看 RemoteSymbols
    add{ author = "bob", everyone = true, text = true }    -- 文字標記：小地圖本來就不畫
    add{ author = "me", private = true }
    add{ author = "bob", everyone = true, x = FAR, y = FAR }
    checkEq(frame(), false, "G2 nearby symbols I cannot see, my own, text, private or far ones keep it off")
    for _, t in ipairs({ { author = "bob", everyone = true }, { author = "dave", faction = true },
            { author = "erin", safehouse = true }, { author = "gina", players = { "x", "me" } } }) do
        add(t)
        checkEq(frame(), true, "G3 a symbol I can see nearby turns it on at once (only the new one is scanned): " .. t.author)
        table.remove(gapi.list) -- 刪除：整份重來，重建完之前照想要值（標記少時當幀就建完）
        frame()
        settle()
        checkEq(mm.values.RemoteSymbols, false, "G3 removing it: off again once the index is rebuilt: " .. t.author)
    end

    -- 數量不變的修改（別人把標記拖進視野）：下一輪重掃才看到，最多 2 秒
    local moved = add{ author = "bob", everyone = true, x = FAR, y = FAR }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 3 } -- 最後兩則不動（動到它們會被尾端比對認出來、當下重來）
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 4 }
    checkEq(frame(), false, "G4 setup: far symbols")
    moved.t.x, moved.t.y = NEAR, NEAR
    checkEq(frame(), false, "G4 a moved symbol (same count, same last two) is not seen at once")
    local seenAfter, t4 = nil, env.now
    while env.now - t4 < 3000 do
        if frame(50) then
            seenAfter = env.now - t4
            break
        end
    end
    check(seenAfter ~= nil and seenAfter <= 2050, "G4 the next rescan picks it up within about 2 s (" .. tostring(seenAfter) .. " ms)")
    moved.t.x, moved.t.y = FAR, FAR
    frame(2000)
    checkEq(frame(), false, "G4 moving it away turns it off after the next rescan")

    -- 成員關係每幀現查附近的作者（不等事件、不快取）：誰進出我的陣營或安全屋，當幀就照原版
    env.factions.carol = F1
    checkEq(frame(), true, "G5 carol joins my faction (no event): her nearby faction symbol shows on that frame")
    env.factions.carol = F2
    checkEq(frame(), false, "G5 she leaves: off on that frame")
    env.houses.frank = H1
    checkEq(frame(), true, "G5 frank joins my safehouse (no event): his nearby safehouse symbol shows on that frame")
    env.houses.frank = H2
    checkEq(frame(), false, "G5 he leaves: off on that frame")

    -- 世界地圖蓋住、小地圖「符號」關：照樣關。「無訊號」、文字註記、齒輪面板開著、對照開關：照想要值
    add{ author = "bob", everyone = true }
    checkEq(frame(), true, "G6 setup: a visible symbol nearby")
    checkEq(frame(16, true), false, "G6 covered by the world map: off")
    Core.featureAllowed = function(_, feature) return feature ~= "minimap" end
    checkEq(frame(), true, "G6 the mini-map shows \"no signal\" (feature gate): wanted value (the inner prerender asks the gate again)")
    Core.featureAllowed = nil
    mm.values.Symbols = false
    checkEq(frame(), false, "G6 mini-map symbols off: off (renderMain ignores Symbols)")
    mm.values.Symbols = true
    table.remove(gapi.list)
    checkEq(frame(50), false, "G7 setup: nothing nearby")
    mm.values.MiniMapSymbols = false
    checkEq(frame(), true, "G7 not in compact symbol mode (text annotations, debug panel; symbols can be hundreds of px): wanted value")
    mm.values.MiniMapSymbols = true
    mm.parent.optionsUI = { isVisible = function() return true end }
    checkEq(frame(), true, "G7 gear panel open: wanted value")
    mm.parent.optionsUI = nil
    Core.remoteGateOff = true
    checkEq(frame(), true, "G7 comparison switch: wanted value")
    Core.remoteGateOff = nil
    checkEq(frame(), false, "G7 gated again")
    ISMiniMapOptionsPanel.synchUI({ map = mm })
    checkEq(env.panelSaw, true, "G7 opening the gear panel shows the saved value, not the gated one")

    -- 想要值關：永遠關；沒有 ModOptions：不碰引擎值
    add{ author = "bob", everyone = true }
    env.opts.RemoteSymbols = false
    checkEq(frame(), false, "G8 the player turned other players' symbols off: off even with one nearby")
    env.opts.RemoteSymbols = nil
    checkEq(frame(), true, "G8 turned back on with one nearby: on")
    table.remove(gapi.list)
    local savedOptions = Core.modOptions
    Core.modOptions = nil
    frame()
    checkEq(mm.values.RemoteSymbols, true, "G8 without ModOptions the engine value is left alone")
    Core.modOptions = savedOptions
    checkEq(frame(50), false, "G8 setup back: nothing nearby")

    -- 標記多時分幀掃（每 50ms 128 則）：一次加太多、小地圖一陣子沒畫，掃完新的一輪之前照想要值
    for i = 1, 300 do add{ author = "bob", everyone = true, x = FAR + i, y = FAR } end
    checkEq(frame(), true, "G9 count changed: on until the new index is complete")
    checkEq(frame(16), true, "G9 still scanning between 50 ms steps")
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G9 the scan finishes: off")
    env.now = env.now + 1500
    checkEq(frame(), true, "G9 not drawn for over a second (closed or covered): on until rescanned")
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G9 settles off again")

    -- 拉得很遠（外擴後超過 400 格）、視野還沒就緒（外框四邊各加 2 格，寬高 4）：照想要值
    view.vMinX, view.vMaxX, view.vMinY, view.vMaxY = 0, 8000, 0, 8000
    checkEq(frame(), true, "G10 zoomed far out: wanted value")
    view.vMinX, view.vMaxX, view.vMinY, view.vMaxY = 1000, 1004, 1000, 1004
    checkEq(frame(), true, "G10 not ready yet (4x4 tile view): wanted value")
    view.vMinX, view.vMaxX, view.vMinY, view.vMaxY = 1000, 1100, 1000, 1100
    checkEq(frame(), false, "G10 back to the normal view: off")

    -- 索引出錯：照想要值（只會多畫），log 一次
    local realGet, printed, realPrint = gapi.getSymbolByIndex, {}, print
    gapi.getSymbolByIndex = function() error("boom") end
    print = function(s) printed[#printed + 1] = s end
    env.now = env.now + 1500 -- 一陣子沒畫：整份重建，掃描就會出錯
    local onAfterError = frame()
    frame(50)
    print = realPrint
    gapi.getSymbolByIndex = realGet
    checkEq(onAfterError, true, "G11 an index error: on")
    checkEq(#printed, 1, "G11 the error is logged once")
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G11 recovers once the index works")

    -- 只有新增：當下只掃新的那幾則，遠處的新標記不打開閘門
    local farNew = add{ author = "bob", everyone = true, x = FAR + 999, y = FAR }
    checkEq(frame(), false, "G12 a new far symbol: stays off (only the new one is scanned)")
    -- 同一幀刪掉最後一則又加兩則，池化的包裝接給第一則（換了位置）：認得出不只新增，整份重來
    table.remove(gapi.list)
    farNew.t.x, farNew.t.y = NEAR, NEAR
    gapi.list[#gapi.list + 1] = farNew
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 5 }
    checkEq(frame(), true, "G12 a removal hidden by two adds (pooled wrapper reused): wanted value until rescanned")
    for _ = 1, 10 do frame(50) end
    checkEq(mm.values.RemoteSymbols, true, "G12 the rescan finds the reused wrapper's new nearby symbol")
    table.remove(gapi.list)
    table.remove(gapi.list)
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G12 cleaned up: off")
    -- 最後一則被刪、同作者在同一點放了分享對象不同的新標記，再加一則遠處的：原本最後一則也重掃，新的當下就看得到
    add{ author = "hank", players = { "x" } }
    checkEq(frame(), false, "G12 setup: a nearby symbol not shared with me")
    table.remove(gapi.list)
    add{ author = "hank", everyone = true }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 9 }
    checkEq(frame(), true, "G12 the last symbol replaced at the same spot by the same author, plus a far add: shows at once")
    table.remove(gapi.list)
    table.remove(gapi.list)
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G12 cleaned up again: off")

    -- 掃到一半有新增：還沒有索引時重來；定時重掃中則記進新的一輪（300 則遠處的還在，一輪 3 段）
    env.now = env.now + 1500
    frame(50)
    add{ author = "bob", everyone = true }
    for _ = 1, 10 do frame(50) end
    checkEq(mm.values.RemoteSymbols, true, "G13 added while the first index is being built: the scan in progress records it")
    table.remove(gapi.list)
    settle()
    local realByIndex, reads = gapi.getSymbolByIndex, 0
    -- 等定時重掃剛開始：上一幀只核對最後兩則（兩輪之間）或剛掃完上一輪（掃了 0 號；清單大時兩輪接著開），這一幀倒著
    -- 掃了尾端（倒數第 3 則）、還沒到 0 號和 keep 號
    local function firstStep(keep)
        local seen, idle, n = {}, false, 0
        gapi.getSymbolByIndex = function(self, i) seen[i] = true; return realByIndex(self, i) end
        local function ok() return idle and seen[n - 3] == true and not seen[0] and not seen[keep or 0] end
        for _ = 1, 80 do
            seen, n = {}, #gapi.list
            frame(50)
            if ok() then break end
            idle = seen[0] == true
            if not idle then
                idle = true
                for i in pairs(seen) do if i < n - 2 then idle = false end end
            end
        end
        gapi.getSymbolByIndex = realByIndex
        return ok()
    end
    check(firstStep(), "G13 setup: in the middle of a periodic rescan")
    add{ author = "bob", everyone = true }
    checkEq(frame(), true, "G13 added during a periodic rescan: on at once")
    for _ = 1, 10 do frame(50) end
    checkEq(mm.values.RemoteSymbols, true, "G13 the finished rescan still has it")
    table.remove(gapi.list)
    settle()

    -- 每幀都有刪除：每 50ms 最多重來一輪（第一段 128 則，加上記最後兩則）
    gapi.getSymbolByIndex = function(self, i) reads = reads + 1; return realByIndex(self, i) end
    reads = 0
    for _ = 1, 6 do
        table.remove(gapi.list)
        frame()
    end
    gapi.getSymbolByIndex = realByIndex
    check(reads <= 2 * (128 + 3), "G14 removals every frame for 96 ms: at most two rounds of one 128-symbol step (reads="
        .. reads .. ")")
    settle()

    -- 成員關係只查附近的作者：遠處 50 位分享給陣營的不查（附近只有 carol：查我和她各 1 次）
    for i = 1, 50 do add{ author = "far" .. i, faction = true, x = FAR + i * 3, y = FAR } end
    settle()
    local realPF, pf = Faction.getPlayerFaction, 0
    Faction.getPlayerFaction = function(name) pf = pf + 1; return realPF(name) end
    checkEq(frame(), false, "G15 setup: 50 far faction-shared authors, nothing visible nearby")
    Faction.getPlayerFaction = realPF
    check(pf <= 2, "G15 only nearby authors are checked each frame (getPlayerFaction calls=" .. pf .. ")")
    for _ = 1, 50 do table.remove(gapi.list) end
    settle()

    -- 標記本身大到小地圖短邊（200 px）、或錨點遠在 0～1 外：哪裡都可能畫進來，照想要值
    add{ author = "bob", everyone = true, x = FAR, y = FAR, zoom = false, w = 300, h = 40 }
    checkEq(frame(), true, "G16 a far symbol larger than the mini-map (no applyZoom, 300 px): on")
    table.remove(gapi.list)
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G16 removed: off after the rescan")
    add{ author = "bob", everyone = true, x = FAR, y = FAR, w = 25, h = 25, d = 0.1 }
    checkEq(frame(), true, "G16 applyZoom symbol shown at 0.1 (25 px now, 250 px zoomed in): on")
    table.remove(gapi.list)
    settle()
    add{ author = "bob", everyone = true, x = FAR, y = FAR, ax = 30 }
    checkEq(frame(), true, "G16 a far symbol anchored 30 widths away from its picture: on")
    table.remove(gapi.list)
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G16 removed again: off")

    -- 標記很多：每一段掃的則數跟著放大，一輪約 1 秒、每 1 秒開一輪；剛掃過就被拖進視野的，在 50／40／33 ms 一幀時都
    -- 最多晚約 2 秒
    local base = #gapi.list
    for i = 1, 6000 do gapi.list[base + i] = symbol{ author = "bob", everyone = true, x = FAR + i % 500, y = FAR + 7 } end
    for _ = 1, 200 do if not frame(50) then break end end
    checkEq(mm.values.RemoteSymbols, false, "G17 setup: " .. #gapi.list .. " symbols indexed")
    local target, targetIndex = gapi.list[base + 3000], base + 2999
    for _, ms in ipairs({ 50, 40, 33 }) do
        local scanned = false
        gapi.getSymbolByIndex = function(self, i)
            if i == targetIndex then scanned = true end
            return realByIndex(self, i)
        end
        for _ = 1, 200 do
            frame(ms)
            if scanned then break end
        end
        gapi.getSymbolByIndex = realByIndex
        target.t.x, target.t.y = NEAR, NEAR
        local waited, t0 = nil, env.now
        while env.now - t0 < 4000 do
            if frame(ms) then
                waited = env.now - t0
                break
            end
        end
        check(scanned and waited ~= nil and waited <= 2100, "G17 at " .. ms .. " ms a frame, a symbol moved into view right after"
            .. " it was scanned shows within about 2 s (" .. tostring(waited) .. " ms)")
        target.t.x, target.t.y = FAR, FAR + 7
        for _ = 1, 200 do if not frame(ms) then break end end
    end
    for i = #gapi.list, base + 1, -1 do gapi.list[i] = nil end
    settle()

    -- 分割畫面：兩張小地圖共用索引、各自判自己的視野。每張地圖各有一份 V2 包裝（UIWorldMapV2.java:20-25），
    -- 認「只有新增」不能比包裝物件
    local wraps = {}
    local mirror = { getSymbolCount = function() return #gapi.list end,
        getSymbolByIndex = function(_, i)
            local s = gapi.list[i + 1]
            local w = wraps[s]
            if not w then
                w = symbol(s.t)
                wraps[s] = w
            end
            return w
        end }
    local view2 = { vMinX = 5000, vMaxX = 5100, vMinY = 5000, vMaxY = 5100 }
    local mm2 = miniMap(view2, mirror)
    local function frame2(ms)
        frame(ms)
        Core.remoteSymbolsGate(mm2)
        return mm.values.RemoteSymbols, mm2.values.RemoteSymbols
    end
    frame2(50)
    local a, b = frame2()
    check(a == false and b == false, "G18 setup: two mini-maps, nothing nearby")
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 11 }
    a, b = frame2()
    check(a == false and b == false, "G18 a far add with two mini-maps (own wrappers each): only the new one is scanned, both stay off")
    add{ author = "bob", everyone = true }
    a, b = frame2()
    check(a == true and b == false, "G18 split screen: the near mini-map on, the far one off")
    view2.vMinX, view2.vMaxX, view2.vMinY, view2.vMaxY = 1000, 1100, 1000, 1100
    a, b = frame2()
    checkEq(b, true, "G18 the second mini-map moves near: on")
    table.remove(gapi.list)
    table.remove(gapi.list)

    -- 定時重掃中，還沒掃到的那段裡刪一則、尾端加一則（數量不變）：附近那則沒動過，不能因為位移被這一輪跳過
    local near19 = symbol{ author = "bob", everyone = true, x = NEAR, y = NEAR }
    table.insert(gapi.list, 129, near19) -- 索引 128
    env.now = env.now + 1500 -- 測試直接插在中間（引擎只接在最後）：整份重建
    for _ = 1, 10 do frame(50) end
    checkEq(mm.values.RemoteSymbols, true, "G19 setup: an untouched nearby symbol at index 128")
    check(firstStep(128), "G19 setup: the periodic rescan has scanned only the end of the list")
    table.remove(gapi.list, 1)
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 13 }
    local alwaysOn = true
    for _ = 1, 60 do if not frame(50) then alwaysOn = false end end
    check(alwaysOn, "G19 a removal in the unscanned part plus an add (same count) mid-rescan: the untouched nearby symbol stays on")
    for i = #gapi.list, 1, -1 do if gapi.list[i] == near19 then table.remove(gapi.list, i) end end
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G20 setup: nothing nearby")

    -- 視野在動（剛按縮放、縮放動畫、等軸測轉場、改大小）：這裡讀到的是上一幀的視野，照想要值；停下來一幀才再壓
    ISMiniMapInner.onMouseWheel(mm, -1)
    checkEq(frame(), true, "G20 the mouse wheel zoomed (the target zoom is unreadable): wanted value")
    checkEq(frame(), false, "G20 the display zoom did not move (already at its limit): off on the next frame")
    ISMiniMapOuter.onButton2({ inner = mm })
    checkEq(frame(), true, "G20 the zoom-out button (-): wanted value")
    checkEq(frame(), false, "G20 the display zoom did not move: off on the next frame")
    ISMiniMapOuter.onButton3({ inner = mm })
    checkEq(frame(), true, "G20 the zoom-in button (+): wanted value")
    mm.zoom = 18.6
    checkEq(frame(), true, "G20 the zoom animation is running: wanted value")
    mm.zoom = 18.5
    checkEq(frame(), true, "G20 the animation's last step: wanted value")
    checkEq(frame(), false, "G20 the zoom held for a frame: off")
    mm.values.Isometric = false
    checkEq(frame(), true, "G20 isometric switched: wanted value during the 175 ms turn")
    checkEq(frame(200), true, "G20 still turning 200 ms later")
    -- 起點取切換後下一幀（本體 render 在兩次之間才記起點），250 ms 從那裡算
    checkEq(frame(250), true, "G20 the first frame after the turn window (its own render may finish the turn): wanted value")
    checkEq(frame(), false, "G20 the turn is over: off")
    mm.values.Isometric = true
    for _ = 1, 4 do frame(150) end
    checkEq(frame(), false, "G20 turned back: off once settled")
    mm.values.Symbols = false -- 符號關著時不查索引，視野照樣每幀記：切走又切回，恢復時認得出還在轉
    mm.values.Isometric = false
    frame()
    frame(300)
    mm.values.Isometric = true
    frame()
    mm.values.Symbols = true
    checkEq(frame(100), true, "G20 isometric switched back while symbols were off: wanted value when they come back (still turning)")
    for _ = 1, 3 do frame(150) end
    checkEq(frame(), false, "G20 that turn is over: off")
    mm.width = 300
    checkEq(frame(), true, "G20 the mini-map was resized (its projection changes in its own render): wanted value")
    checkEq(frame(), false, "G20 the next frame: off")
    mm.width = 200
    frame()

    -- 同一幀刪掉原本最後一則前面的兩則、再加三則（附近的新標記、和原本最後一則同作者同位置的另一則、遠處的）：
    -- 數量變多，但原本最後一則往前移了、尾端那格換了包裝：整份重來，附近的新標記當下照想要值
    local u21 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 21 }
    local v21 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 22 }
    local t21 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 23 }
    checkEq(frame(), false, "G21 setup: three far symbols at the end")
    table.remove(gapi.list, #gapi.list - 2)
    table.remove(gapi.list, #gapi.list - 1)
    check(gapi.list[#gapi.list] == t21 and u21 ~= v21, "G21 setup: the old last symbol moved up two places")
    add{ author = "bob", everyone = true }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 23 }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 24 }
    checkEq(frame(), true, "G21 two removals plus three adds (one a copy of the old last symbol at its spot): the new nearby symbol shows at once")
    for _ = 1, 4 do table.remove(gapi.list) end
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G21 cleaned up: off")

    -- 還在建第一份索引（倒著掃，尾端那段掃過了、附近那則還沒掃）時，刪掉 0 號、尾端加一則和原本最後一則同作者同位置的：
    -- 數量不變，附近那則往前移、照樣在還沒掃的那段，不能漏掉
    local near22 = symbol{ author = "bob", everyone = true, x = NEAR, y = NEAR }
    table.insert(gapi.list, 129, near22) -- 索引 128
    env.now = env.now + 1500 -- 測試直接插在中間（引擎只接在最後）：整份重建
    frame(50)
    local copy22 = {}
    for k, value in pairs(gapi.list[#gapi.list].t) do copy22[k] = value end
    table.remove(gapi.list, 1)
    gapi.list[#gapi.list + 1] = symbol(copy22)
    local alwaysOn22 = true
    for _ = 1, 60 do if not frame(50) then alwaysOn22 = false end end
    check(alwaysOn22, "G22 a removal of index 0 plus a copy of the last symbol (same count) while the first index is built:"
        .. " the untouched nearby symbol stays on")
    for i = #gapi.list, 1, -1 do if gapi.list[i] == near22 then table.remove(gapi.list, i) end end
    settle()

    -- 一輪掃描中一直有新增：新增的當下就記了，這一輪照樣掃到開輪時的數量就結束；剛掃過就被拖進視野的，最多晚約 2 秒
    local base23 = #gapi.list
    for i = 1, 5120 do gapi.list[base23 + i] = symbol{ author = "bob", everyone = true, x = FAR + i % 500, y = FAR + 7 } end
    for _ = 1, 200 do if not frame(50) then break end end
    checkEq(mm.values.RemoteSymbols, false, "G23 setup: " .. #gapi.list .. " symbols indexed")
    local target23, index23
    for i = 1, 128 do
        local t = gapi.list[i].t
        if t.everyone and not (t.own or t.text or t.private) and t.x ~= NEAR then
            target23, index23 = gapi.list[i], i - 1
            break
        end
    end
    local scanned23 = false
    gapi.getSymbolByIndex = function(self, i)
        if i == index23 then scanned23 = true end
        return realByIndex(self, i)
    end
    for _ = 1, 200 do
        frame(50)
        if scanned23 then break end
    end
    gapi.getSymbolByIndex = realByIndex
    local x23, y23 = target23.t.x, target23.t.y
    target23.t.x, target23.t.y = NEAR, NEAR
    local t23, waited23 = env.now, nil
    for k = 1, 8 do
        for i = 1, 128 do add{ author = "bob", everyone = true, x = FAR + i, y = FAR + 30 + k } end
        if frame(50) then waited23 = env.now - t23 end
    end
    while not waited23 and env.now - t23 < 4000 do
        if frame(50) then waited23 = env.now - t23 end
    end
    check(scanned23 and waited23 ~= nil and waited23 <= 2100, "G23 1024 adds during the round do not delay a symbol moved into"
        .. " view right after it was scanned (" .. tostring(waited23) .. " ms)")

    -- 一輪剛開始時新增三則遠處的，下一幀把最早那則（新增的、不在最後兩則）拖進視野：新增的在這一輪的 top 之後、
    -- 這一輪不再掃，下一輪倒著掃最先掃到，照樣在 2 秒內重看到
    target23.t.x, target23.t.y = x23, y23
    for _ = 1, 200 do if not frame(50) then break end end
    local start26 = firstStep()
    local a23 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 40 }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 41 }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 42 }
    frame(50)
    a23.t.x, a23.t.y = NEAR, NEAR
    local t23b, waited23b = env.now, nil
    while not waited23b and env.now - t23b < 5000 do
        if frame(50) then waited23b = env.now - t23b end
    end
    check(start26 and waited23b ~= nil and waited23b <= 2100, "G26 a symbol added as a round starts and moved into view on the"
        .. " next frame shows within about 2 s (" .. tostring(waited23b) .. " ms)")
    for i = #gapi.list, base23 + 1, -1 do gapi.list[i] = nil end
    settle()

    -- 一輪剛掃完（換上新索引）、下一輪開始前連續新增 16 批、每批 128 則遠處的，再把最後一批的第一則（不在最後兩則）
    -- 拖進視野：新增的當下就掃了，下一輪最晚 1 秒後開、倒著掃最先掃到，照樣在 2 秒內重看到
    local base26, ended26, first26 = #gapi.list, false, nil
    gapi.getSymbolByIndex = function(self, i)
        if i == 0 then ended26 = true end
        return realByIndex(self, i)
    end
    for _ = 1, 80 do
        ended26 = false
        frame(25)
        if ended26 then break end
    end
    gapi.getSymbolByIndex = realByIndex
    check(ended26, "G26 setup: a round just finished")
    for b = 1, 16 do
        for j = 1, 128 do
            local o = add{ author = "bob", everyone = true, x = FAR, y = FAR + 100 + j }
            if b == 16 and j == 1 then first26 = o end
        end
        frame(25)
    end
    first26.t.x, first26.t.y = NEAR, NEAR
    local t26, waited26 = env.now, nil
    while not waited26 and env.now - t26 < 5000 do
        if frame(25) then waited26 = env.now - t26 end
    end
    check(waited26 ~= nil and waited26 <= 2100, "G26 2048 adds after a round finished, one of the last batch moved into view:"
        .. " shows within about 2 s (" .. tostring(waited26) .. " ms)")
    for i = #gapi.list, base26 + 1, -1 do gapi.list[i] = nil end
    settle()

    -- 一輪剛開始（倒著掃完尾端那段），把剛掃過的倒數第 3 則拖進視野，接著連續新增 16 批、每批 128 則遠處的：它在下一輪
    -- 被推到中段才掃到，兩次相隔照樣在 2 秒內
    local x26 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 299 }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 298 }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 297 }
    settle()
    check(firstStep(), "G26 setup: a round just started")
    x26.t.x, x26.t.y = NEAR, NEAR
    local t26c, waited26c = env.now, nil
    for _ = 1, 16 do
        for j = 1, 128 do add{ author = "bob", everyone = true, x = FAR, y = FAR + 300 + j } end
        if frame(25) and not waited26c then waited26c = env.now - t26c end
    end
    while not waited26c and env.now - t26c < 5000 do
        if frame(25) then waited26c = env.now - t26c end
    end
    check(waited26c ~= nil and waited26c <= 2100, "G26 a symbol moved into view right after a round scanned it, then 2048 adds:"
        .. " shows within about 2 s (" .. tostring(waited26c) .. " ms)")
    for i = #gapi.list, base26 + 1, -1 do gapi.list[i] = nil end
    settle()

    -- 一輪剛開始時把剛掃過的倒數第 3 則拖進視野，接著每幀新增 128 則、清單長到約 7,500 則，然後小地圖被蓋住快 1 秒
    -- （不到要整份重來的長度）：回來那一幀照固定排程補掃（不是從那一幀重新起算），照樣在 2 秒加一幀內
    local x30 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 599 }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 598 }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 597 }
    settle()
    check(firstStep(), "G30 setup: a round just started")
    x30.t.x, x30.t.y = NEAR, NEAR
    local t30, waited30 = env.now, nil
    for _ = 1, 56 do
        for j = 1, 128 do add{ author = "bob", everyone = true, x = FAR, y = FAR + 600 + j } end
        if frame(16) and not waited30 then waited30 = env.now - t30 end
    end
    for _ = 1, 60 do frame(16, true) end
    while not waited30 and env.now - t30 < 5000 do
        if frame(16) then waited30 = env.now - t30 end
    end
    check(waited30 ~= nil and waited30 <= 2016, "G30 a symbol moved into view, 7168 adds, then the mini-map covered for almost"
        .. " 1 s: shows within 2 s plus a frame (" .. tostring(waited30) .. " ms)")
    for i = #gapi.list, base26 + 1, -1 do gapi.list[i] = nil end
    settle()

    -- 附近分享給陣營或安全屋的作者超過 8 位（carol、frank 加 9 位，沒有一位跟我同屋）：不逐一查，照想要值
    for i = 1, 9 do add{ author = "near" .. i, safehouse = true } end
    settle()
    local realHS, hs = SafeHouse.hasSafehouse, 0
    SafeHouse.hasSafehouse = function(name) hs = hs + 1; return realHS(name) end
    checkEq(frame(), true, "G24 eleven nearby faction or safehouse authors: wanted value, left to the engine")
    SafeHouse.hasSafehouse = realHS
    check(hs <= 1, "G24 only my own safehouse is looked up (hasSafehouse calls=" .. hs .. ")")
    for _ = 1, 9 do table.remove(gapi.list) end
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G24 cleaned up: off")

    -- 讀索引的那張小地圖超過 1 秒沒畫、另一張還在畫：改讀這張的包裝、整份重來，之後照常壓、照常認新增
    view2.vMinX, view2.vMaxX, view2.vMinY, view2.vMaxY = 5000, 5100, 5000, 5100
    for _ = 1, 40 do
        env.now = env.now + 50
        env.events.OnPreUIDraw()
        Core.remoteSymbolsGate(mm2)
    end
    checkEq(mm2.values.RemoteSymbols, false, "G25 only the second mini-map draws for 2 s: it takes over the index and settles off")
    add{ author = "bob", everyone = true, x = 5050, y = 5050 }
    env.now = env.now + 16
    env.events.OnPreUIDraw()
    Core.remoteSymbolsGate(mm2)
    checkEq(mm2.values.RemoteSymbols, true, "G25 a new symbol in its view shows at once (only the new one is scanned)")
    table.remove(gapi.list)

    -- 定時重掃中（倒著掃完尾端那段，附近那則在還沒掃的那段裡、沒動過），同一幀刪掉最後兩則、0 號、剛掃過的最低那則，
    -- 再依序加回剛掃過那則的原物件、一則遠處的、最後兩則的原物件（池化後進先出：包裝、位置、作者都一樣，比對全部通過）：
    -- 刪除只讓還沒掃的往前移，附近那則照樣會被這一輪掃到，不能漏
    local near27 = symbol{ author = "bob", everyone = true, x = NEAR, y = NEAR }
    table.insert(gapi.list, 129, near27) -- 索引 128
    env.now = env.now + 1500 -- 第二張小地圖不畫了、這張接回來；測試直接插在中間：整份重建
    settle()
    check(firstStep(128), "G27 setup: the periodic rescan has scanned only the end of the list")
    local n27 = #gapi.list
    local p27, s27, t27, u27 = gapi.list[n27 - 127], gapi.list[n27 - 1], gapi.list[n27], gapi.list[1]
    for _, o in ipairs({ t27, s27, u27, p27 }) do
        for i = #gapi.list, 1, -1 do if gapi.list[i] == o then table.remove(gapi.list, i) end end
    end
    gapi.list[#gapi.list + 1] = p27
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 50 }
    gapi.list[#gapi.list + 1] = s27
    gapi.list[#gapi.list + 1] = t27
    local on27 = true
    for _ = 1, 60 do if not frame(50) then on27 = false end end
    check(on27, "G27 removals at both ends mid-rescan while the removed come back on their own wrappers: the untouched nearby"
        .. " symbol stays on")
    for i = #gapi.list, 1, -1 do if gapi.list[i] == near27 then table.remove(gapi.list, i) end end
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G28 setup: nothing nearby, the round just finished")

    -- 有完整索引時，同一幀刪掉中間一則和最後一則、加一則附近的新標記，最後一則的原物件照原樣接回去：最後一則比不出來，
    -- 倒數第二則換了，整份重來，附近的新標記當下照想要值
    local t28 = gapi.list[#gapi.list]
    table.remove(gapi.list)
    table.remove(gapi.list, 5)
    add{ author = "bob", everyone = true }
    gapi.list[#gapi.list + 1] = t28
    checkEq(frame(), true, "G28 a removal and a nearby add while the last symbol comes back on its own wrapper: shows at once")
    table.remove(gapi.list, #gapi.list - 1)
    settle()

    -- 最後兩則是同作者疊在同一點、只分享給陣營（我看不到）；同一幀刪掉中間一則、同作者在同一點加一則分享給所有人的：
    -- 最後兩則的位置和作者都對得上，只有包裝不同，要比包裝才認得出新增、當下照想要值
    local p29 = add{ author = "bob", faction = true }
    local q29 = add{ author = "bob", faction = true }
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G29 setup: two stacked symbols nearby, neither shared with me")
    table.remove(gapi.list, 5)
    local r29 = add{ author = "bob", everyone = true }
    checkEq(frame(), true, "G29 a removal plus a visible add stacked on the last two: shows at once")
    for i = #gapi.list, 1, -1 do
        local o = gapi.list[i]
        if o == p29 or o == q29 or o == r29 then table.remove(gapi.list, i) end
    end
    settle()

    -- 齒輪面板開著時（閘門照想要值、不壓）也每個 UI 幀核對清單：先單獨加一則附近的 X，下一幀刪掉中間一則和最後兩則，
    -- 再下一幀把最後兩則的原物件接回去（數量回到原本、最後兩則全部比得過）。幾幀合在一起看會把 X 當成同幀的修改；
    -- 關掉面板後 X 不能被壓掉
    local u31 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 700 }
    local s31 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 701 }
    local t31 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 702 }
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G31 setup: nothing nearby")
    mm.parent.optionsUI = { isVisible = function() return true end }
    local x31 = add{ author = "bob", everyone = true }
    frame()
    for i = #gapi.list, 1, -1 do
        local o = gapi.list[i]
        if o == u31 or o == s31 or o == t31 then table.remove(gapi.list, i) end
    end
    frame()
    gapi.list[#gapi.list + 1] = s31
    gapi.list[#gapi.list + 1] = t31
    frame()
    mm.parent.optionsUI = nil
    local on31 = true
    for _ = 1, 40 do if not frame(50) then on31 = false end end
    check(on31, "G31 a nearby add, then removals, then the last two back on their wrappers while the gear panel is open:"
        .. " stays on after the panel closes")
    for i = #gapi.list, 1, -1 do
        local o = gapi.list[i]
        if o == x31 or o == s31 or o == t31 then table.remove(gapi.list, i) end
    end
    settle()

    -- 同樣的序列發生在小地圖沒畫的幾個 UI 幀裡（閘門沒被呼叫）：回來那一幀看不出是幾幀合在一起，整份重來
    s31 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 703 }
    t31 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 704 }
    u31 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 705 }
    settle()
    local function skipFrame()
        env.now = env.now + 16
        env.events.OnPreUIDraw()
    end
    x31 = add{ author = "bob", everyone = true }
    skipFrame()
    for i = #gapi.list, 1, -1 do
        local o = gapi.list[i]
        if o == s31 or o == t31 or o == u31 then table.remove(gapi.list, i) end
    end
    skipFrame()
    gapi.list[#gapi.list + 1] = t31
    gapi.list[#gapi.list + 1] = u31
    skipFrame()
    on31 = true
    for _ = 1, 40 do if not frame(50) then on31 = false end end
    check(on31, "G31 the same sequence while the mini-map is not drawn: stays on once it draws again")
    for i = #gapi.list, 1, -1 do
        local o = gapi.list[i]
        if o == x31 or o == t31 or o == u31 then table.remove(gapi.list, i) end
    end
    settle()

    -- 分割畫面只剩另一張在畫（讀索引的那張不到 1 秒沒畫），時間倒退 800 ms（防呆：伺服器時間只在進遊戲時校準一次）：
    -- 照排程算的時間不可信，整份重來、照想要值。剛掃過就被拖進另一張視野的那則，加上 1024 則新增把它推到下一輪的中段，照樣在 2 秒加一幀內
    local function frameB(ms)
        env.now = env.now + ms
        env.events.OnPreUIDraw()
        Core.remoteSymbolsGate(mm2)
        return mm2.values.RemoteSymbols
    end
    local x32 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 800 }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 801 }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 802 }
    local base32 = #gapi.list - 3
    settle()
    check(firstStep(), "G32 setup: a round just started")
    x32.t.x, x32.t.y = 5050, 5050
    local real32, waited32 = 0, nil
    while not waited32 and real32 < 5000 do
        if real32 == 864 then env.now = env.now - 800 end
        if real32 < 128 then
            for j = 1, 128 do add{ author = "bob", everyone = true, x = FAR, y = FAR + 900 + j } end
        end
        real32 = real32 + 16
        local b
        if real32 >= 896 then _, b = frame2(16) else b = frameB(16) end -- 讀索引的那張 896 ms 後回來
        if b then waited32 = real32 end
    end
    check(waited32 ~= nil and waited32 <= 2016, "G32 time set back 800 ms while only the other mini-map draws: the moved"
        .. " symbol shows within 2 s plus a frame (" .. tostring(waited32) .. " ms)")
    for i = #gapi.list, base32 + 1, -1 do gapi.list[i] = nil end
    settle()

    -- 系統時鐘往回調 144 ms、又剛好藏在一個 160 ms 的長幀裡（讀值仍往前）：排程照伺服器時間，不受影響。清單只有 3 則
    -- （一段就掃完，下一輪排在 2 秒後），一輪剛掃到第 0 則就把它拖進視野；之後 16 ms 一幀，只有實際 400→560、2080→2240
    -- 兩幀長 160 ms：照樣在 2 秒加最長一幀內
    local saved33 = gapi.list
    gapi.list = {}
    local s33 = add{ author = "bob", everyone = true, x = FAR, y = FAR + 1100 }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 1101 }
    add{ author = "bob", everyone = true, x = FAR, y = FAR + 1102 }
    frame()
    settle()
    local seen33, guard33 = false, 0
    gapi.getSymbolByIndex = function(self, i)
        if i == 0 then seen33 = true end
        return realByIndex(self, i)
    end
    repeat
        seen33, guard33 = false, guard33 + 1
        frame()
    until seen33 or guard33 > 400
    gapi.getSymbolByIndex = realByIndex
    check(seen33, "G33 setup: a round just scanned index 0")
    s33.t.x, s33.t.y = NEAR, NEAR
    local real33, waited33 = 0, nil
    while not waited33 and real33 < 5000 do
        local ms = (real33 == 400 or real33 == 2080) and 160 or 16
        if real33 == 400 then env.wallSkew = -144 end
        real33 = real33 + ms
        if frame(ms) then waited33 = real33 end
    end
    check(waited33 ~= nil and waited33 <= 2160, "G33 the wall clock set back inside a long frame: the moved symbol shows"
        .. " within 2 s plus the longest frame (" .. tostring(waited33) .. " ms)")
    env.wallSkew = nil
    s33.t.x, s33.t.y = FAR, FAR + 1100
    settle() -- 拖回遠處：最多 2 秒後重掃才關
    settle()

    -- 伺服器時間還沒校準（連線剛完成；單人也是 0，不會往前走）：照想要值。剛打開、沒切過等軸測的小地圖（不靠
    -- 「轉場中」照想要值），清單短到一幀就掃完，照樣不壓
    checkEq(mm.values.RemoteSymbols, false, "G34 setup: nothing nearby")
    local mm34 = miniMap(view)
    local function frame34(ms)
        env.now = env.now + ms
        env.events.OnPreUIDraw()
        Core.remoteSymbolsGate(mm34)
        return mm34.values.RemoteSymbols
    end
    frame34(16)
    env.unsynced = true
    local on34 = true
    for _ = 1, 40 do if not frame34(50) then on34 = false end end
    check(on34, "G34 server time not synced yet: stays on")
    env.unsynced = nil
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G34 once synced: off again after the rebuild")
    gapi.list = saved33
    frame()
    settle()

    -- 從還沒有 OnPreUIDraw 回呼的舊版熱重載：新回呼不會補註冊（Event.java:93-100），幀號一直是 0、認不出漏掉的幀，照想要值
    local addPre = Events.OnPreUIDraw.Add
    Events.OnPreUIDraw.Add = function() end
    assert(compile(readFile(CLIENT .. "MinidoracatMiniMap_RemoteSymbols.lua"), "@_RemoteSymbols.lua"))()
    env.gameStart()
    Events.OnPreUIDraw.Add = addPre
    local on35 = true
    for _ = 1, 40 do if not frame(50) then on35 = false end end
    check(on35, "G35 reloaded without a UI frame event: stays on")
    assert(compile(readFile(CLIENT .. "MinidoracatMiniMap_RemoteSymbols.lua"), "@_RemoteSymbols.lua"))()
    env.gameStart()
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G35 reloaded with the event: off again once the index is rebuilt")

    -- 等軸測轉場跟原版一樣看系統時鐘（WorldMapRenderer.java:513-552）：轉場結束後系統時鐘退回切換當刻、或退到更早，
    -- 原版又在轉場（插值照時鐘重算），照想要值，直到系統時鐘走過切換後 RG_TURN_MS
    mm.values.Isometric = not mm.values.Isometric
    for _ = 1, 20 do frame() end
    checkEq(mm.values.RemoteSymbols, false, "G36 setup: 320 ms after switching the view, nothing nearby: off")
    env.wallSkew = -320
    checkEq(frame(), true, "G36 the wall clock set back to the switch: the wanted value")
    env.wallSkew = -10000
    local on36 = true
    for _ = 1, 60 do if not frame() then on36 = false end end
    check(on36, "G36 the wall clock set back 10 s: the wanted value while it is still before the switch")
    env.wallSkew = nil
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G36 the wall clock back to normal: off again")
    mm.values.Isometric = not mm.values.Isometric
    settle()

    -- 原版在切換那幀的本體 render 才記起點（:513-520），比閘門晚；中間卡 260 ms、系統時鐘又往前調 320 ms，原版從
    -- 實際 260 ms、調過的時鐘起算，到 435 ms 才轉完，閘門要撐到那之後再一幀（第 8、9 輪審查）
    mm.values.Isometric = not mm.values.Isometric
    checkEq(frame(), true, "G37 switched: the wanted value")
    env.now, env.wallSkew = env.now + 260, 320
    checkEq(frame(10), true, "G37 a 260 ms stall and the wall clock 320 ms ahead before the map's own render: still turning")
    checkEq(frame(180), true, "G37 450 ms after the switch (the map turned from 260 ms to 435 ms): the wanted value")
    env.wallSkew = nil
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G37 settled: off")
    mm.values.Isometric = not mm.values.Isometric
    settle()
    -- 本體記下起點後、下一幀前系統時鐘往回調 300 ms：原版照舊的起點算到實際 475 ms，下一幀的系統時鐘比起點早，
    -- 要用切換時的系統時鐘加經過的伺服器時間當上界（第 9 輪審查）
    mm.values.Isometric = not mm.values.Isometric
    checkEq(frame(), true, "G37b switched: the wanted value")
    env.wallSkew = -300
    checkEq(frame(10), true, "G37b the wall clock set back 300 ms after the map's own render: still turning")
    frame(240)
    frame(200)
    checkEq(frame(20), true, "G37b 470 ms after the switch (the map turns until 475 ms): the wanted value")
    env.wallSkew = nil
    settle()
    checkEq(mm.values.RemoteSymbols, false, "G37b settled: off")
    mm.values.Isometric = not mm.values.Isometric
    settle()
    -- 收合只跨過 Java 取副本；原件仍可用作 P0 的命中目標。
    do
        gapi.list = {}
        local function mark(x, t)
            t = t or {}
            t.author, t.everyone, t.x, t.y = t.author or "bob", not t.faction, x, 1050
            return add(t)
        end
        local a, b = mark(1055), mark(1058)
        local other = mark(1056, { author = "carol" })
        local filtered = mark(1057, { visible = false })
        mark(1058, { faction = true })
        mark(1056, { w = 9 })
        mark(1056, { h = 9 })
        mark(1056, { min = 20 })
        mark(1056, { max = 18 })
        mark(1056, { alpha = 0 })
        mark(1056, { id = "TTF_mapInkDot" })
        mark(1056, { private = true })
        for i = 1, 3 do mark(1056, { own = true, author = "me" }) end
        local c = mark(1067.5)
        local function shown() return mm._minidoracatClusters ~= nil end
        local function restore()
            Core.restoreRemoteClusters()
            check(a.t.visible == nil, "representative has no visibility override")
            check(filtered.t.visible == false, "never restore pre-hidden symbols")
        end
        mm.zoom = 19 -- 前一組縮放動畫停在 18.5；本組固定每格 2 px
        frame(2050)
        frame()
        check(not shown() and b:isVisible() and other:isVisible(), "2 + another author, own, private, filtered, ink, small or 25 px: no badge")
        c.t.x = 1067
        frame(300)
        check(shown() and a:isVisible() and not b:isVisible() and not c:isVisible() and other:isVisible(),
            "24 px includes a third point across a bin boundary, leaves the first and other author")
        restore()
        check(b:isVisible() and c:isVisible(), "world map and hitTest see both originals after render")
        local label
        UIFont = { Small = "test" }
        function getTextManager() return { getFontHeight = function() return 12 end, MeasureStringX = function() return 15 end } end
        function Core.mapTextZoom() return 1 end
        function Core.drawMapText(_, text) label = text end
        function mm:drawRect(x, y, w, h) assert(x >= 0 and x+w <= self.width and y >= 0 and y+h <= self.height) end
        if shown() then Core.drawRemoteClusters(mm) end
        checkEq(label, "x3", "badge is the total, not the number removed")
        gapi.hidden.bob = true
        frame()
        check(not shown() and b:isVisible(), "native sharing panel may reveal hidden authors but no count")
        gapi.hidden.bob = nil
        frame(300)
        restore()
        c.t.blocked = true
        frame()
        check(not shown() and b:isVisible(), "visibility revoked between scans, no stale count")
        restore()
        c.t.blocked = false
        frame(300)
        check(shown(), "unhide restores a dense group")
        restore()
        b.t.visible = false
        frame()
        restore()
        check(not shown() and not b:isVisible(), "another layer hides a member during cache lifetime")
        b.t.visible = true
        frame(300)
        restore()
        mm.zoom = 20
        frame(); frame()
        check(not shown() and b:isVisible() and c:isVisible(), "zoom apart")
        mm.zoom = 19
        frame(); frame()
        check(shown(), "zoom back")
        restore()
        mm.parent._minidoracatEditing = true
        frame()
        check(not shown() and b:isVisible(), "P0 editor exposes originals")
        mm.parent._minidoracatEditing = nil
        frame(300, true)
        check(not shown(), "world map covers the mini-map")
        env.opts.RemoteSymbols = false
        frame()
        check(not shown(), "master off")
        env.opts.RemoteSymbols = nil
        mm.values.Symbols = false
        frame()
        check(not shown(), "symbol layer off")
        mm.values.Symbols = true
        frame(300)
        restore()
        c.t.author = "carol"
        frame()
        check(not shown() and c:isVisible(), "a recycled wrapper cannot be counted under the previous author")
        c.t.author = "bob"
        frame(300)
        restore()
        table.remove(gapi.list, #gapi.list)
        frame(60)
        check(not shown() and b:isVisible(), "deletion discards membership")
        local text = mark(1060, { text = true })
        mm.values.MiniMapSymbols = false
        frame(300)
        check(shown() and not text:isVisible(), "a visible note joins the icons when annotations are enabled")
        restore()
        mm.values.MiniMapSymbols = true
        frame()
        check(not shown() and text:isVisible(), "compact mode never includes a note")
        local d = mark(1060)
        frame(300)
        check(shown(), "cluster is visible before panning")
        restore()
        view.vMinX = 1056
        frame()
        check(not shown() and d:isVisible(), "off-screen member is no longer counted while panning")
        view.vMinX = 1000
        frame(300)
        restore()
        d.t.x = 1090
        frame()
        check(not shown() and d:isVisible(), "same-count move invalidates cached group immediately")
        d.t.x = 1060
        local set = d.setVisible
        d.setVisible = function(s, v) if not v then error("paint") end; set(s, v) end
        local oldPrint, warned = print, false
        print = function(line) warned = line:find("paint", 1, true) ~= nil end
        frame(300)
        print, d.setVisible = oldPrint, set
        check(warned and not shown() and b:isVisible(), "partial hide recovers earlier flags and warns")
        gapi.list = {}
        for i = 1, 1000 do mark(1052, { author = "bulk" }) end
        frame(2050)
        for i = 1, 8 do Core.restoreRemoteClusters(); frame(50) end
        label = nil
        if shown() then Core.drawRemoteClusters(mm) end
        checkEq(label, "x1000", "one thousand identical markers yield one exact count")
        restore()
        check(gapi.list[1000]:isVisible(), "last symbol restored")
    end
    Core.visibleWorldAABB, Core.miniMapCovered = nil, nil
end

-- ── 二、主開關：存 ModOptions、三個入口同步兩張地圖（主檔切片）────────────────────────
local mainSource = readFile(CLIENT .. "MinidoracatMiniMap.lua")
local function section(name)
    return assert(mainSource:match("%-%- test:" .. name .. ":start\n(.-)\n%-%- test:" .. name .. ":end"), name)
end
local prefix = [=[
local client, values, saves = true, {}, 0
local function isClient() return client end
local function getBoolOption(id, default)
    if values[id] == nil then return default end
    return values[id]
end
local modOptions = { getOption = function(_, id) return { setValue = function(_, v) values[id] = v end } end }
local PZAPI = { ModOptions = { save = function() saves = saves + 1 end } }
local function log() end
local function applyMiniMapPyramids() end
local Core = { revealOn = function() return false end }
local function surface()
    local s = { values = {} }
    s.mapAPI = { setBoolean = function(_, n, v) s.values[n] = v end, getBoolean = function(_, n) return s.values[n] end }
    return s
end
local minis = {}
local function getPlayerMiniMap(pn) return minis[pn] and { inner = minis[pn] } or nil end
local ISWorldMap_instance
local ISWorldMap = { initDataAndStyle = function() end }
local WorldMapOptions = { onTickBox = function(_, _, selected, option) option:setValue(selected) end }
local ISMiniMapOptionsPanel = { onTickBox = function(self, _, selected, option) option:setValue(selected) end }
]=]
local suffix = [=[
return {
    values = values, saves = function() return saves end, Core = Core,
    setClient = function(v) client = v end,
    mini = function(pn) minis[pn] = surface(); return minis[pn] end,
    world = function()
        local wm = surface()
        setmetatable(wm, { __index = ISWorldMap })
        ISWorldMap_instance = wm
        wm:initDataAndStyle()
        return wm
    end,
    apply = applyToggleOptions,
    worldOptions = WorldMapOptions, gearPanel = ISMiniMapOptionsPanel,
}
]=]
local M = assert(compile(prefix .. section("map%-toggles") .. "\n" .. section("remote%-symbols%-sync") .. "\n"
    .. section("worldmap%-init") .. "\n" .. section("remote%-symbols%-wm") .. "\n" .. section("panel%-sync")
    .. "\n" .. suffix, "remote-symbols-main"))()

-- 預設＝顯示（跟原版一樣，更新後沒有人看到變化）
local mini = M.mini(0)
M.apply(mini.mapAPI)
checkEq(mini.values.RemoteSymbols, true, "S1 default keeps other players' symbols shown")
-- 存的值在下次登入套回兩張地圖（原版兩個面板都不存，ISMiniMap.lua:605-616、ISWorldMap.lua:1385-1404）
M.values.RemoteSymbols = false
M.apply(mini.mapAPI)
local world = M.world()
checkEq(mini.values.RemoteSymbols, false, "S2 a new mini-map applies the saved value")
checkEq(world.values.RemoteSymbols, false, "S2 the world map applies the saved value when it opens")

-- 小地圖齒輪：存檔並帶動世界地圖
local function option(name) return { getName = function() return name end,
    setValue = function(_, v) mini.values[name] = v end } end
local saves = M.saves()
M.gearPanel.onTickBox({ map = mini }, 1, true, option("RemoteSymbols"))
checkEq(M.values.RemoteSymbols, true, "S3 gear panel tick is saved to ModOptions")
check(M.saves() == saves + 1, "S3 gear panel tick writes ModOptions.ini")
checkEq(world.values.RemoteSymbols, true, "S3 gear panel tick reaches the world map")

-- 世界地圖選項：存檔並帶動小地圖
local wmOption = { getName = function() return "RemoteSymbols" end,
    setValue = function(_, v) world.values.RemoteSymbols = v end }
M.worldOptions.onTickBox({}, 1, false, wmOption)
checkEq(M.values.RemoteSymbols, false, "S4 world map options tick is saved to ModOptions")
checkEq(mini.values.RemoteSymbols, false, "S4 world map options tick reaches the mini-map")
-- 世界地圖選項的其他勾選不碰這個值
local other = { getName = function() return "Isometric" end, setValue = function() end }
M.worldOptions.onTickBox({}, 1, true, other)
checkEq(M.values.RemoteSymbols, false, "S5 other world map options leave the saved value alone")

-- 設定視窗／ESC 頁：apply 路徑同步兩張地圖
M.values.RemoteSymbols = true
M.Core.syncRemoteSymbols(true)
check(mini.values.RemoteSymbols == true and world.values.RemoteSymbols == true, "S6 sync reaches both maps")

-- 單機：不碰原版值
M.setClient(false)
local sp = M.mini(1)
M.apply(sp.mapAPI)
checkEq(sp.values.RemoteSymbols, nil, "S7 single player leaves the vanilla option alone")
M.Core.syncRemoteSymbols(false)
checkEq(world.values.RemoteSymbols, true, "S7 single player sync is a no-op")

-- ── 三、世界地圖蓋住小地圖（主檔 Core.miniMapCovered 切片）──────────────────────────────────
do
    local order = {}
    local UIManager = { getUI = function()
        return { indexOf = function(_, obj)
            for i, v in ipairs(order) do if v == obj then return i - 1 end end
            return -1
        end }
    end }
    local C, setWorldMap = assert(compile("local Core, UIManager, ISWorldMap_instance = {}, ...\n"
        .. section("minimap%-covered") .. "\nreturn Core, function(wm) ISWorldMap_instance = wm end", "minimap-covered"))(UIManager)
    local function element(x, y, w, h)
        local e = { javaObject = {}, x = x, y = y, width = w, height = h, visible = true }
        function e:getX() return self.x end
        function e:getY() return self.y end
        function e:getWidth() return self.width end
        function e:getHeight() return self.height end
        function e:getAbsoluteX() return self.x end
        function e:getAbsoluteY() return self.y end
        function e:isVisible() return self.visible end
        return e
    end
    local outer, inner = element(900, 500, 340, 330), element(908, 540, 324, 252)
    inner.parent, inner.playerNum = outer, 0
    local wm = element(0, 0, 1920, 1080)
    wm.playerNum = 0
    checkEq(C.miniMapCovered(inner), false, "C1 no world map: not covered")
    setWorldMap(wm)
    order = { outer.javaObject, wm.javaObject }
    checkEq(C.miniMapCovered(inner), true, "C2 my full-screen world map drawn after the mini-map: covered")
    order = { wm.javaObject, outer.javaObject }
    checkEq(C.miniMapCovered(inner), false, "C3 the mini-map opened while the world map is up (drawn on top): not covered")
    order = { outer.javaObject, wm.javaObject }
    wm.width = 800
    checkEq(C.miniMapCovered(inner), false, "C4 a windowed world map (third-party) that does not span the mini-map: not covered")
    wm.width = 1920
    wm.playerNum = 1
    checkEq(C.miniMapCovered(inner), false, "C5 another split-screen player's world map: not covered")
    wm.playerNum, wm.visible = 0, false
    checkEq(C.miniMapCovered(inner), false, "C6 world map hidden: not covered")
    -- 被蓋住＝整張小地圖不畫（Core.hideCoveredMap，2026-12-24）：只藏本體、關掉世界地圖的同一幀回來
    local flags = { ZombieIntensity = true }
    inner.mapAPI = { getBoolean = function(_, k) return flags[k] end, setBoolean = function(_, k, v) flags[k] = v end }
    function inner:setVisible(v) self.visible = v end
    C.hideCoveredMap(inner)
    check(inner.visible and flags.ZombieIntensity, "C7 not covered: nothing changes")
    wm.visible = true
    inner._minidoracatNavBarH, inner._minidoracatHeatAt = 12, 5
    C.hideCoveredMap(inner)
    check(not inner.visible, "C8 covered: the mini-map body is not drawn")
    check(flags.ZombieIntensity == false and inner._minidoracatZISuppressed and inner._minidoracatHeatAt == nil,
        "C8 zombie heat is switched off until the per-frame safety check runs again")
    checkEq(inner._minidoracatNavBarH, nil, "C8 the title bar stops drawing coordinates")
    C.hideCoveredMap(inner)
    check(not inner.visible, "C8 stays hidden while covered")
    wm.visible = false
    C.hideCoveredMap(inner)
    check(inner.visible and inner._minidoracatCovered == nil, "C9 world map closed: back in the same frame")
    -- 別人藏的不還原
    inner.visible = false
    wm.visible = true
    C.hideCoveredMap(inner)
    wm.visible = false
    C.hideCoveredMap(inner)
    check(not inner.visible, "C10 a mini-map hidden by someone else stays hidden")
end

print(string.format("test_remote_symbols: %d assertions, %d failures", assertions, failures))
if failures > 0 then os.exit(1) end
