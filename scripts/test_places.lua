-- 家／收藏點回歸：真 _Itinerary.lua＋真 _Places.lua 同環境載入，驗回家取代行程、
-- 確認門檻、自駕 claim、帳號檔持久化與格式相容、壞檔與寫入失敗、舊版 modData 搬移、
-- 分割畫面與死亡重生、檔名轉義與右鍵選單。
-- 用法：lua scripts/test_places.lua [places.lua] [itinerary.lua]
local dir = "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/"
local placesPath = arg[1] or (dir .. "MinidoracatMiniMap_Places.lua")
local itineraryPath = arg[2] or (dir .. "MinidoracatMiniMap_Itinerary.lua")
local function readFile(path)
    local f = assert(io.open(path, "rb")); local text = f:read("*a"); f:close(); return text
end
-- 收藏檔的讀寫在 shared RoadCodec（遊戲裡 shared 先於 client 載入）
local shared = dir .. "../shared/MinidoracatMiniMap_"
local sources = { readFile(shared .. "RoadCodec.lua"), readFile(shared .. "ClearedCodec.lua"),
    readFile(itineraryPath), readFile(placesPath) }
-- 主檔地圖文字／標記大小 helper：抽 test:map-text 真實作，滑條值由 placeSliders 控制
local mainSource = readFile(dir .. "MinidoracatMiniMap.lua"):gsub("\r\n", "\n")
local mapTextSource = assert(mainSource:match(
    "%-%- test:map%-text:start\n(.-)\n%-%- test:map%-text:end"), "找不到主檔 map-text 測試區段")
-- 「顯示在」兩格（Core.layerOn）：抽 test:layer-maps 真實作，選項值由 placeOpts 控制
local layerMapsSource = assert(mainSource:match(
    "%-%- test:layer%-maps:start\n(.-)\n%-%- test:layer%-maps:end"), "找不到主檔 layer-maps 測試區段")
-- 右鍵導航項鎖定 helper（Core.navMenuLock）：抽 _Nav.lua 的真實作
local menuLockSource = assert(readFile(dir .. "MinidoracatMiniMap_Nav.lua"):gsub("\r\n", "\n"):match(
    "%-%- test:nav%-menu%-lock:start\n(.-)\n%-%- test:nav%-menu%-lock:end"), "找不到 _Nav nav-menu-lock 測試區段")
local placeSliders, placeOpts = {}, {}

-- 假的 Zomboid/Lua 目錄，語意照 LuaManager.java：路徑含 ".." 回 nil（hasRelativePath）、寫入只收
-- 白名單副檔名、開寫就截斷（FileOutputStream append=false）、readLine 剝行尾。broken＝檔在卻打不開；
-- lossy＝寫入被吞掉（PrintWriter 不拋例外），留下截斷的空檔；給路徑＝只有那個檔，lossyOnce＝只壞一次。
-- 位元組讀寫（getFileInput／getFileOutput）：noInput、noOutput＝路徑，開不了；cutInput＝路徑，讀到一半出錯；flip＝路徑，
-- 長度對但最後一個位元組寫錯；onOutput[路徑]＝那個檔開來寫時先做的事（模擬別人同時動檔案）。
-- 引擎把 Java 例外記進 log 後照樣往下跑、不回值（MethodCaller.java:29-49），這裡也不拋錯。
local function newFs() return { files = {}, broken = {}, lossy = false } end
local DEFAULT_WORLD = { mode = "Sandbox", name = "Save1" }
local function fixture(opts)
    opts = opts or {}
    local fs, world = opts.fs or newFs(), opts.world or DEFAULT_WORLD
    local handlers, players, client = {}, {}, false
    local events = {}
    for _, name in ipairs({ "OnCreatePlayer", "OnGameStart", "OnTick", "OnFillWorldObjectContextMenu",
        "OnFillInventoryObjectContextMenu" }) do
        handlers[name] = {}
        events[name] = { Add = function(fn) handlers[name][#handlers[name] + 1] = fn end }
    end
    -- 世界右鍵的原版環境：fetch＝ISWorldObjectContextMenu.fetchVars、car＝滑鼠下的車、joypad＝手把玩家、
    -- titles＝容器標題翻譯、tests＝手把試探（setTest）次數
    local wm = { fetch = {}, titles = {}, joypad = {}, tests = 0 }
    local log = { messages = {}, prompts = {}, dialogs = {}, prints = {} }
    local core = { ready = true, navGateAllows = function() return true end,
        getBoolOption = function(id, default)
            if placeOpts[id] == nil then return default end
            return placeOpts[id]
        end }
    assert(load(mapTextSource, "map-text", "t", setmetatable({ Core = core,
        getSliderValue = function(id, default)
            if placeSliders[id] == nil then return default end
            return placeSliders[id]
        end }, { __index = _G })))()
    assert(load(layerMapsSource, "layer-maps", "t", setmetatable({ Core = core,
        getBoolOption = core.getBoolOption }, { __index = _G })))()
    -- 白 glyph 染色畫法（_Dots.lua adotsDrawGlyph）：記錄貼圖、邊長、左上角與顏色
    core.adotsDrawGlyph = function(inner, tex, x, y, size, r, g, b)
        inner.glyphs[#inner.glyphs + 1] = { tex = tex, x = x, y = y, size = size, r = r, g = g, b = b }
    end
    core.navMessage = function(pn, text, good) log.messages[#log.messages + 1] = { pn = pn, text = text, good = good } end
    core.navPromptTarget = function(pn, x, y, label, op)
        log.prompts[#log.prompts + 1] = { pn = pn, x = x, y = y, label = label, op = op }
    end
    local api = {}
    local function tooltip()
        local t = {}
        function t:initialise() end
        function t:setVisible() end
        return t
    end
    local TextBox = {}
    function TextBox:new(_, _, _, _, title, default, target, onclick, pn)
        local box = { title = title, default = default, target = target, onclick = onclick, pn = pn }
        function box:initialise() end
        function box:addToUIManager() log.dialogs[#log.dialogs + 1] = self end
        function box:press(internal, text)
            self.onclick(self.target, { internal = internal, parent = { entry = { getText = function() return text end } } })
        end
        return box
    end
    local env = setmetatable({ MinidoracatMiniMapCore = core, MinidoracatMiniMapAPI = api,
        print = function(line) log.prints[#log.prints + 1] = line end,
        Events = events, getSpecificPlayer = function(pn) return players[pn] end,
        isClient = function() return client end,
        getText = function(key, ...)
            local args = { ... }
            if #args == 0 then return key end
            for i = 1, #args do args[i] = tostring(args[i]) end
            return key .. "|" .. table.concat(args, "|")
        end,
        getTextOrNull = function(key) return wm.titles[key] end,
        JoypadState = { players = wm.joypad },
        IsoObjectPicker = { Instance = { PickVehicle = function() return wm.car end } },
        getMouseXScaled = function() return 0 end, getMouseYScaled = function() return 0 end,
        ISVehicleMenu = { getVehicleDisplayName = function(car) return car.name end },
        ISWorldObjectContextMenu = { fetchVars = wm.fetch,
            setTest = function() wm.tests = wm.tests + 1; return true end },
        Translator = { getMoveableDisplayName = function(name) return "MV:" .. name end },
        ISInventoryPane = { getActualItems = function(items) return items end },
        ISTextBox = TextBox, ISToolTip = { new = function() return tooltip() end },
        getJoypadData = function() return nil end,
        HaloTextHelper = { addGoodText = function() end, addBadText = function() end },
        UIFont = { Small = "Small" }, getTexture = function(path) return path end,
        getTextManager = function()
            return { getFontHeight = function() return 10 end,
                MeasureStringX = function(_, _, s) return #s * 5 end }
        end,
        getWorld = function()
            return { getGameMode = function() return world.mode end, getWorld = function() return world.name end }
        end,
        cacheFileExists = function(path) return fs.files[path] ~= nil end,
        getMyDocumentFolder = function() return "test-cache" end,
        fileExists = function(path) return fs.files[path:match("^test%-cache/mod_storage/minidoracatminimapfor42/(.+)$")] ~= nil end,
        getFileReader = function(path)
            local text = fs.files[path]
            if path:find("..", 1, true) or fs.broken[path] or text == nil then return nil end
            local pos = 1
            return { close = function() end, readLine = function()
                if fs.interrupt and pos > 1 then return end
                if pos > #text then return nil end
                local nl = text:find("\n", pos, true) or #text + 1
                local line = text:sub(pos, nl - 1)
                pos = nl + 1
                return line
            end }
        end,
        getFileInput = function(path)
            local text, pos = fs.files[path], 0
            if text == nil or fs.noInput == path then return nil end
            return { close = function() end, available = function() return #text - pos end,
                readUnsignedByte = function()
                    if fs.cutInput == path and pos >= #text / 2 then return end
                    pos = pos + 1
                    return text:byte(pos)
                end }
        end,
        getFileOutput = function(path)
            if fs.noOutput == path then return nil end
            if fs.onOutput and fs.onOutput[path] then fs.onOutput[path]() end
            fs.files[path] = ""
            return { close = function() end, writeBytes = function(_, s)
                if fs.lossy == true or fs.lossy == path then s = s:sub(1, math.floor(#s / 2)) end -- 磁碟滿：只寫進一半
                if fs.flip == path then s = s:sub(1, -2) .. string.char((s:byte(-1) + 1) % 256) end
                fs.files[path] = s
            end }
        end,
        getFileWriter = function(path)
            if path:find("..", 1, true) or not path:match("%.txt$") then return nil end
            fs.files[path] = ""
            local buf = {}
            return { write = function(_, s) buf[#buf + 1] = s end,
                close = function()
                    local lost = fs.lossy == true or fs.lossy == path
                    fs.files[path] = lost and "" or table.concat(buf)
                    if lost and fs.lossyOnce then fs.lossy = false end
                end }
        end,
    }, { __index = _G })
    for i, source in ipairs(sources) do
        local chunk
        if setfenv then chunk = assert(loadstring(source)); setfenv(chunk, env)
        else chunk = assert(load(source, "module" .. i, "t", env)) end
        chunk()
    end
    assert(load(menuLockSource, "nav-menu-lock", "t", setmetatable({ Core = core }, { __index = env })))()
    local function player(pn, md)
        local p = { pn = pn, x = 0, y = 0, md = md or {}, sync = 0, online = -1 }
        function p:getModData() return self.md end
        function p:getVehicle() return self.vehicle end
        function p:getX() return self.x end
        function p:getY() return self.y end
        function p:getZ() return self.z or 0 end
        function p:isDead() return self.dead == true end
        function p:getOnlineID() return self.online end
        function p:transmitModData() self.sync = self.sync + 1 end
        function p:getInventory() return { containsRecursive = function(_, item) return item.onPlayer == true end } end
        players[pn] = p
        core.navLoadItinerary(pn)
        return p
    end
    return { core = core, api = api, player = player, players = players, log = log, fs = fs, wm = wm,
        client = function(v) client = v end,
        fire = function(event, ...) for _, fn in ipairs(handlers[event]) do fn(...) end end }
end
local function vehicle(p)
    local v = { stopped = true, driver = p, x = p.x, y = p.y }
    function v:isStopped() return self.stopped end
    function v:isDriver(who) return self.driver == who end
    function v:getX() return self.x end
    function v:getY() return self.y end
    p.vehicle = v
    return v
end
local function eq(a, b, why) assert(a == b, why .. ": " .. tostring(a) .. " != " .. tostring(b)) end
local function lastMessage(t) local m = t.log.messages[#t.log.messages]; return m and m.text end
local function edit(t, op, a, b, c)
    local it = t.api.getNavItinerary(0)
    return t.core.navEditItinerary(0, it and it.revision or 0, op, a, b, c)
end
local function menu()
    local m = { options = {} }
    function m:addOption(name, target, fn, a, b, c)
        local o = { name = name, target = target, fn = fn, a = a, b = b, c = c }
        self.options[#self.options + 1] = o
        return o
    end
    function m:find(name) for _, o in ipairs(self.options) do if o.name == name then return o end end end
    function m:addSubMenu(option, sub) option.subOption = sub.subOptionNums end -- ISContextMenu.lua:1075
    return m
end
-- 原版選單（ISContextMenu.lua）：player 單例才有 subMenuPool／instanceMap（get :1166-1197）；getNew 開的子選單
-- 登記在單例的 instanceMap、自己記編號（:1199-1224）；父項只記編號。vanillaMenu＝這次右鍵的單例；
-- subOf＝某一項底下的子選單（原版 getSubMenu 也是回單例查）。menu() 沒有這些＝別的 MOD 自己做的選單
local rootMenu
local function vanillaMenu()
    rootMenu = menu()
    rootMenu.player, rootMenu.subMenuPool, rootMenu.instanceMap, rootMenu.subOptionNums = 0, {}, {}, 0
    return rootMenu
end
local function subOf(option) return rootMenu.instanceMap[option.subOption] end
function getPlayerContextMenu() return rootMenu end
ISContextMenu = {}
function ISContextMenu:getNew(parent)
    local root, sub = getPlayerContextMenu(parent.player), menu()
    root.subOptionNums = root.subOptionNums + 1
    sub.player, sub.subOptionNums = parent.player, root.subOptionNums
    root.instanceMap[sub.subOptionNums] = sub
    return sub
end

-- 未設家：API 回 nohome；UI 入口顯示設定方法（不是灰掉不說話）；右鍵「回家」不可用並附說明。
do
    local t = fixture(); t.player(0)
    local ok, why = t.api.goNavHome(0)
    eq(ok, false, "未設家不可回家"); eq(why, "nohome", "未設家原因")
    eq(t.core.placesGoHome(0), false, "UI 入口回報失敗")
    eq(lastMessage(t), "UI_MinidoracatMiniMap_HomeNotSet", "按下說明如何設定家")
    eq(select(2, t.api.getNavHome(0)), "nohome", "getNavHome 未設家")
    local m = menu(); t.core.placesAddMenu(m, 0, 10, 20)
    local go = assert(m:find("UI_MinidoracatMiniMap_GoHome"), "右鍵有回家")
    eq(go.notAvailable, true, "未設家時右鍵回家不可用")
    eq(go.toolTip.description, "UI_MinidoracatMiniMap_HomeNotSet", "不可用項附說明")
    -- 未設家又遇導航被擋：仍先說明怎麼設家（設了家才有意義談導航設備）
    local mb = menu(); t.core.placesAddMenu(mb, 0, 10, 20, "NeedGPS")
    eq(mb:find("UI_MinidoracatMiniMap_GoHome").toolTip.description, "UI_MinidoracatMiniMap_HomeNotSet",
        "未設家時導航被擋仍說明設定家")
    local set = assert(m:find("UI_MinidoracatMiniMap_SetHome"), "右鍵有設為家")
    set.fn(set.target, set.a, set.b)
    eq(lastMessage(t), "UI_MinidoracatMiniMap_HomeSet", "設為家回饋")
    local hx, hy, label = t.api.getNavHome(0)
    eq(hx, 10, "家 x"); eq(hy, 20, "家 y"); eq(label, "UI_MinidoracatMiniMap_PlaceHome", "無名家顯示「家」")
    m = menu(); t.core.placesAddMenu(m, 0, 30, 40)
    eq(m:find("UI_MinidoracatMiniMap_GoHome").notAvailable, nil, "設家後右鍵回家可用")
    -- 導航被擋（navBlocked＝原因文字）：已設家的回家變灰並說原因；設為家／加入收藏不受影響
    m = menu(); t.core.placesAddMenu(m, 0, 30, 40, "NeedGPS")
    go = m:find("UI_MinidoracatMiniMap_GoHome")
    eq(go.notAvailable, true, "導航被擋時右鍵回家不可用")
    eq(go.toolTip.description, "NeedGPS", "被擋的回家附導航被擋原因")
    eq(m:find("UI_MinidoracatMiniMap_SetHome").notAvailable, nil, "導航被擋不影響設為家")
    eq(m:find("UI_MinidoracatMiniMap_PlaceAdd").notAvailable, nil, "導航被擋不影響加入收藏")
    -- 已有家再「設為家」＝這裡另建一筆當家，舊家留在收藏（同搜尋視窗「設為家」：不刪地點，
    -- 誤點不會弄丟舊家座標；2026-10-11 設計稿作答）
    assert(t.core.placesSetHomeAt(0, 50, 60))
    local s = t.core.placesState(0)
    eq(s.count, 2, "設為家不覆蓋舊家：多一筆收藏")
    eq((t.api.getNavHome(0)), 50, "家換到新座標")
    eq(t.core.placeLabel(0, s.places[1]), "10, 20", "舊家留在收藏（無名顯示座標）")
end

-- 有名稱的家再「設為家」：舊家連名稱留在收藏，新家無名顯示「家」
do
    local t = fixture(); t.player(0)
    assert(t.core.placesSetHome(0, assert(t.core.placesAdd(0, 1, 2, "Base"))))
    assert(t.core.placesSetHomeAt(0, 7, 8))
    local s = t.core.placesState(0)
    eq(s.count, 2, "有名稱的舊家不被覆蓋")
    eq(s.places[1].label, "Base", "舊家名稱留在收藏"); eq(s.places[1].x, 1, "舊家座標留在收藏")
    local hx, _, label = t.api.getNavHome(0)
    eq(hx, 7, "家換到新座標"); eq(label, "UI_MinidoracatMiniMap_PlaceHome", "新家無名顯示「家」")
end

-- 一鍵回家：沒有行程或只有一站時直接取代成單站並開始導航；站名為家的顯示名。
do
    local t = fixture(); t.player(0)
    assert(t.core.placesSetHomeAt(0, 100, 0))
    local ok, why = t.api.goNavHome(0)
    eq(ok, true, "無行程直接回家"); eq(why, "ok", "直接開始")
    local it = t.api.getNavItinerary(0)
    eq(it.count, 1, "單站"); eq(it.phase, "navigating", "立即導航")
    eq(it.stops[1].label, "UI_MinidoracatMiniMap_PlaceHome", "站名＝家")
    eq(#t.log.prompts, 0, "不跳確認")
    assert(t.core.navSetTarget(0, 300, 300, "Elsewhere"))
    ok, why = t.api.goNavHome(0)
    eq(why, "ok", "只有一個目的地時直接取代"); eq(#t.log.prompts, 0, "單站不確認")
    eq(t.api.getNavItinerary(0).stops[1].x, 100, "目的地換成家")
end

-- 會丟掉 2 個以上待前往站才確認；確認前行程不變。多站自駕中直接回 busy，不開沒用的確認窗。
do
    local t = fixture(); local p = t.player(0)
    assert(t.core.placesSetHomeAt(0, 100, 0))
    assert(edit(t, "append", 10, 0)); assert(edit(t, "append", 20, 0))
    local before = t.api.getNavItinerary(0).revision
    local ok, why = t.api.goNavHome(0)
    eq(ok, true, "多站時開確認"); eq(why, "prompted", "回報已開確認")
    eq(#t.log.prompts, 1, "確認窗一次"); eq(t.log.prompts[1].op, "replace", "確認後走既有取代")
    eq(t.log.prompts[1].x, 100, "確認的是家座標")
    eq(t.api.getNavItinerary(0).revision, before, "確認前行程不變")
    -- 已完成一站、只剩一站待前往：只丟 1 站，不確認
    local t2 = fixture(); t2.player(0)
    assert(t2.core.placesSetHomeAt(0, 100, 0))
    assert(edit(t2, "append", 0, 0)); assert(edit(t2, "append", 20, 0))
    assert(t2.api.startNavItinerary(0, t2.api.getNavItinerary(0).revision))
    assert(t2.api.setNavContinuation(0, t2.api.getNavItinerary(0).revision, false))
    t2.fire("OnTick")
    eq(t2.api.getNavItinerary(0).phase, "waiting", "第一站到達")
    ok, why = t2.api.goNavHome(0)
    eq(why, "ok", "只剩一站待前往時一鍵取代"); eq(#t2.log.prompts, 0, "不確認")
    -- 車還在動：確認後必定失敗，先擋
    local v = vehicle(p); v.stopped = false
    ok, why = t.api.goNavHome(0)
    eq(ok, false, "行駛中不開確認窗"); eq(why, "notstopped", "請先停車")
    v.stopped = true
    assert(t.api.claimNavLeg(0, "Auto", assert(t.api.startNavItinerary(0, t.api.getNavItinerary(0).revision))))
    ok, why = t.api.goNavHome(0)
    eq(ok, false, "多站自駕中不可回家"); eq(why, "busy", "先停止自駕")
    eq(#t.log.prompts, 1, "busy 不開確認窗")
end

-- 單站自駕中回家：沿用同一 claim／token，只換目的地（AutoDrive 不中斷）。
do
    local t = fixture(); local p = t.player(0); local v = vehicle(p)
    assert(t.core.placesSetHomeAt(0, 400, 0))
    assert(t.core.navSetTarget(0, 100, 0))
    local claimed = assert(t.api.claimNavLeg(0, "Auto", t.api.getNavLeg(0)))
    v.stopped = false
    local ok, why = t.api.goNavHome(0)
    eq(ok, true, "單站自駕中可回家"); eq(why, "ok", "直接換目的地")
    local leg, _, lx = t.api.getNavLeg(0)
    eq(leg, claimed, "沿用 claim token"); eq(lx, 400, "目的地是家")
end

-- 已在家：不建立會立刻完成的行程；API 不顯示 MiniMap 訊息，UI 入口才顯示。
do
    local t = fixture(); local p = t.player(0)
    assert(t.core.placesSetHomeAt(0, 3, 4))
    local ok, why = t.api.goNavHome(0)
    eq(ok, false, "5 格內不回家"); eq(why, "athome", "已在家")
    eq(#t.log.messages, 0, "API 呼叫不顯示訊息")
    eq(t.api.getNavItinerary(0), nil, "沒有建立行程")
    t.core.placesGoHome(0)
    eq(lastMessage(t), "UI_MinidoracatMiniMap_AlreadyHome", "UI 顯示已在家")
    p.x = 9
    eq(select(2, t.api.goNavHome(0)), "ok", "超過 5 格才回家")
end

-- 公開 setNavTarget（navApiVersion 12）：任意座標走回家同一路徑；站名可自訂、nil／空白顯示座標；
-- 壞參數一律 badargs 且不建立行程；API 不顯示 MiniMap 訊息。
do
    local t = fixture(); local p = t.player(0)
    eq(t.api.navApiVersion >= 12, true, "setNavTarget 隨 navApiVersion 12 宣告（之後的版本照樣有）")
    local ok, why = t.api.setNavTarget(0, 100, 50, "  My car  ")
    eq(ok, true, "設定成功"); eq(why, "ok", "直接開始")
    local it = t.api.getNavItinerary(0)
    eq(it.count, 1, "單站"); eq(it.phase, "navigating", "立即導航")
    eq(it.stops[1].label, "My car", "站名去頭尾空白")
    local gx, gy = t.api.getNavTarget(0)
    eq(gx, 100, "目標 x"); eq(gy, 50, "目標 y")
    assert(t.api.setNavTarget(0, 200.5, -7))
    it = t.api.getNavItinerary(0)
    eq(it.count, 1, "單站時直接取代"); eq(it.stops[1].x, 200.5, "小數座標照存")
    eq(it.stops[1].label, nil, "nil 站名＝顯示座標")
    assert(t.api.setNavTarget(0, 300, 0, " \t"))
    eq(t.api.getNavItinerary(0).stops[1].label, nil, "空白站名＝顯示座標")
    eq(#t.log.messages, 0, "API 呼叫不顯示訊息"); eq(#t.log.prompts, 0, "單站不確認")
    -- 壞參數：playerNum 非 0-3 整數、座標非有限數或超界、站名非字串或過長
    local before = t.api.getNavItinerary(0).revision
    local huge, nan = math.huge, 0 / 0
    local bad = {
        { -1, 1, 1 }, { 4, 1, 1 }, { 0.5, 1, 1 }, { nan, 1, 1 }, { "0", 1, 1 }, { nil, 1, 1 },
        { 0, nan, 1 }, { 0, huge, 1 }, { 0, -huge, 1 }, { 0, "1", 1 }, { 0, nil, 1 }, { 0, 2e9, 1 },
        { 0, 1, nan }, { 0, 1, huge }, { 0, 1, nil }, { 0, 1, {} },
        { 0, 1, 1, 5 }, { 0, 1, 1, {} }, { 0, 1, 1, string.rep("x", 129) },
    }
    for i = 1, #bad do
        local b = bad[i]
        local bok, bwhy = t.api.setNavTarget(b[1], b[2], b[3], b[4])
        eq(bok, false, "壞參數不成功 case " .. i); eq(bwhy, "badargs", "壞參數原因 case " .. i)
    end
    eq(t.api.getNavItinerary(0).revision, before, "壞參數不動行程")
    assert(t.api.setNavTarget(0, 50, 50, string.rep("x", 128)), "128 字站名可用")
    -- 沒有玩家／已死亡
    eq(select(2, t.api.setNavTarget(1, 10, 10)), "noplayer", "空槽位")
    p.dead = true
    eq(select(2, t.api.setNavTarget(0, 10, 10)), "noplayer", "死亡")
    p.dead = nil
    -- 5 格內不建立會立刻到站的行程
    local near = fixture(); near.player(0)
    eq(select(2, near.api.setNavTarget(0, 3, 4)), "nearby", "5 格內")
    eq(near.api.getNavItinerary(0), nil, "nearby 不建行程")
    eq(select(2, near.api.setNavTarget(0, 9, 0)), "ok", "超過 5 格才導航")
    -- set 閘門擋住：回 blocked＋detailKey，原目標不變
    local gated = fixture(); gated.player(0)
    assert(gated.api.setNavTarget(0, 100, 0, "A"))
    gated.core.navGateAllows = function() return false, "UI_Test_NeedGPS" end
    local gok, gwhy, gkey = gated.api.setNavTarget(0, 200, 0, "B")
    eq(gok, false, "閘門擋住"); eq(gwhy, "blocked", "閘門原因"); eq(gkey, "UI_Test_NeedGPS", "閘門 detailKey")
    eq(gated.api.getNavTarget(0), 100, "被擋不覆蓋原目標")
end

-- setNavTarget 的確認門檻與自駕同回家：丟 ≥2 待前往站開確認（帶自訂站名）、多站 claim 中 busy、
-- 單站自駕中沿用 claim 只換目的地。
do
    local t = fixture(); vehicle(t.player(0))
    assert(edit(t, "append", 10, 0)); assert(edit(t, "append", 20, 0))
    local before = t.api.getNavItinerary(0).revision
    local ok, why = t.api.setNavTarget(0, 500, 0, "My car")
    eq(ok, true, "多站時開確認"); eq(why, "prompted", "回報已開確認")
    eq(#t.log.prompts, 1, "確認窗一次"); eq(t.log.prompts[1].op, "replace", "確認後走既有取代")
    eq(t.log.prompts[1].x, 500, "確認的是目標座標"); eq(t.log.prompts[1].label, "My car", "確認帶站名")
    eq(t.api.getNavItinerary(0).revision, before, "確認前行程不變")
    assert(t.api.claimNavLeg(0, "Auto", assert(t.api.startNavItinerary(0, t.api.getNavItinerary(0).revision))))
    eq(select(2, t.api.setNavTarget(0, 500, 0)), "busy", "多站自駕中")
    local s = fixture(); local sp = s.player(0); local v = vehicle(sp)
    assert(s.core.navSetTarget(0, 100, 0))
    local claimed = assert(s.api.claimNavLeg(0, "Auto", s.api.getNavLeg(0)))
    v.stopped = false
    eq(select(2, s.api.setNavTarget(0, 400, 0, "My car")), "ok", "單站自駕中直接換目的地")
    local leg, _, lx = s.api.getNavLeg(0)
    eq(leg, claimed, "沿用 claim token"); eq(lx, 400, "目的地換成新座標")
end

-- 收藏：新增／改名／移除／設為家；超過 16 筆可保存載回；移除家清掉家；長度與空白。
do
    local t = fixture(); t.player(0)
    local a = assert(t.core.placesAdd(0, 1, 2, "  Base  "))
    local s = t.core.placesState(0)
    eq(s.places[1].label, "Base", "名稱去頭尾空白")
    local b = assert(t.core.placesAdd(0, 5, 6, "   "))
    eq(t.core.placeLabel(0, t.core.placesState(0).places[2]), "5, 6", "無名顯示座標")
    assert(t.core.placesUpdate(0, b, "Farm"))
    eq(t.core.placesState(0).places[2].label, "Farm", "改名")
    local ok, why = t.core.placesAdd(0, 1, 1, string.rep("x", 129))
    eq(ok, nil, "過長名稱拒收"); eq(why, "badargs", "過長原因")
    assert(t.core.placesSetHome(0, a))
    eq((t.api.getNavHome(0)), 1, "把既有收藏設為家")
    eq(select(3, t.api.getNavHome(0)), "Base", "有名稱的家顯示名稱")
    for i = 3, 64 do assert(t.core.placesAdd(0, i, i, "Place " .. i)) end
    local restored = fixture({ fs = t.fs }); restored.player(0)
    local loaded = restored.core.placesState(0)
    eq(loaded.count, 64, "超過 16 筆完整載回")
    eq(loaded.homeId, a, "載回保留家")
    for i = 3, 64 do
        eq(loaded.places[i].x, i, "載回收藏座標")
        eq(loaded.places[i].label, "Place " .. i, "載回收藏名稱")
    end
    assert(restored.core.placesSetHome(0, loaded.places[64].id))
    eq((restored.api.getNavHome(0)), 64, "第 64 筆可設為家")
    assert(restored.api.goNavHome(0))
    eq(restored.api.getNavItinerary(0).stops[1].x, 64, "可導航到第 64 筆收藏")
    -- 遊戲開著時檔案被換過（這裡是 restored 寫的）：這次不蓋、清單換成檔案裡的，再做一次就成功
    ok, why = t.core.placesUpdate(0, b, "Lost")
    eq(ok, false, "檔案被換過：不蓋掉"); eq(why, "failed", "回報沒存成")
    eq(t.core.placesState(0).homeId, loaded.places[64].id, "清單換成檔案裡的")
    eq(t.core.placesState(0).places[2].label, "Farm", "沒存成的修改不留在清單上")
    assert(t.core.placesSetHome(0, a), "再做一次就成功")
    local rev = t.core.placesState(0).revision
    assert(t.core.placesRemove(0, a))
    assert(t.core.placesState(0).revision ~= rev, "變更換新 revision")
    eq(t.core.placesState(0).homeId, nil, "移除家即無家")
    eq(t.core.placesState(0).count, 63, "移除一筆")
    ok, why = t.core.placesRemove(0, a)
    eq(ok, false, "重複移除"); eq(why, "gone", "已不存在")
end

-- 持久化：寫進帳號檔 places/<模式>/<世界>_p<序號>.txt，不寫角色 modData；同存檔的新 fixture 完整
-- 載回（小數座標、名稱裡的 tab／%／換行原樣回來）；較新版本只讀、原檔不動。
do
    local t = fixture(); local p = t.player(0)
    local id = assert(t.core.placesAdd(0, 11.5, 12, "Shop\t1%\n2"))
    assert(t.core.placesSetHome(0, id))
    local path = "MinidoracatMiniMap/places/Sandbox/Save1_p0.txt"
    local text = assert(t.fs.files[path], "寫進帳號檔")
    eq(p.md.MinidoracatMiniMapPlaces, nil, "不寫角色 modData")
    local t2 = fixture({ fs = t.fs }); t2.player(0)
    local x, y, label = t2.api.getNavHome(0)
    eq(x, 11.5, "載回 x"); eq(y, 12, "載回 y"); eq(label, "Shop\t1%\n2", "名稱原樣載回")
    eq(t.fs.files["MinidoracatMiniMap/places/Sandbox/Save1_p0.bak.txt"], text, "備份與主檔同內容")
    local future = "MMPLACES\t3\tnew-format"
    t.fs.files[path] = future
    local t4 = fixture({ fs = t.fs }); t4.player(0)
    eq(t4.core.placesError(0), "unsupported", "較新版本")
    local ok, why = t4.core.placesSetHomeAt(0, 1, 1)
    eq(ok, false, "較新版本拒絕寫入"); eq(why, "unsupported", "原因")
    eq(t.fs.files[path], future, "原檔未被覆寫")
    -- 遊戲開著時才換上較新版本的檔：下一次存檔就看到，不蓋、轉成只讀
    eq(select(2, t2.core.placesAdd(0, 1, 1)), "failed", "遊戲中換成較新版本：這次不寫")
    eq(t.fs.files[path], future, "較新版本的檔沒被蓋掉")
    eq(select(2, t2.core.placesAdd(0, 1, 1)), "unsupported", "之後說明原因")
    -- 遊戲開著時檔案被刪掉：手上的還在，照樣寫回去
    local t5 = fixture(); t5.player(0)
    assert(t5.core.placesAdd(0, 1, 2, "A"))
    t5.fs.files[path] = nil
    assert(t5.core.placesAdd(0, 3, 4, "B"))
    assert(t5.fs.files[path]:find("\n1\t1\t2\tA\n2\t3\t4\tB\n", 1, true), "檔案不見：整份寫回去")
end

-- 存到一半斷掉（卡 #524）：主檔截斷、空檔、整份變 NUL、不見了，都從 .bak.txt 救回並當場補好主檔；
-- 沒有一份讀得懂時只讀，兩個檔一個位元組都不動，說明寫進 log，檔案放回來後不必重進遊戲。
do
    local PATH = "MinidoracatMiniMap/places/Sandbox/Save1_p0.txt"
    local BAK = "MinidoracatMiniMap/places/Sandbox/Save1_p0.bak.txt"
    local GOOD = table.concat({ "MMPLACES\t1\t3\t2", "1\t10\t20\tFarm", "2\t30\t40\t", "END\t2" }, "\n")
    local CUT, NEWER = "MMPLACES\t1\t3\t2\n1\t10\t20\tFa", "MMPLACES\t3\tnew-format"
    local function open(main, backup)
        local fs = newFs()
        fs.files[PATH], fs.files[BAK] = main, backup
        local t = fixture({ fs = fs }); t.player(0)
        return t, t.core.placesState(0)
    end
    local function logged(t, text)
        for _, line in ipairs(t.log.prints) do if line:find(text, 1, true) then return true end end
        return false
    end
    for name, main in pairs({ cut = CUT, empty = "", nul = "\0\0\0\0", missing = false }) do
        local t, s = open(main or nil, GOOD)
        eq(t.core.placesError(0), nil, name .. "：救回後沒有錯誤")
        eq(s.count, 2, name .. "：兩筆都救回"); eq(s.places[1].label, "Farm", name .. "：名稱救回")
        eq(select(1, t.api.getNavHome(0)), 30, name .. "：家救回")
        eq(t.fs.files[PATH], GOOD, name .. "：主檔當場補好"); eq(t.fs.files[BAK], GOOD, name .. "：備份不動")
        assert(logged(t, "read backup"), name .. "：log 說讀了備份")
        assert(t.core.placesAdd(0, 1, 1, "New"))
        eq(t.fs.files[PATH], t.fs.files[BAK], name .. "：之後兩份一起更新")
    end
    -- 只有舊主檔（以前的版本不寫備份）：照常讀、讀取時不寫任何檔；下一次存檔才有備份
    local old, s = open(GOOD, nil)
    eq(old.core.placesError(0), nil, "舊玩家沒有備份照常讀"); eq(s.count, 2, "舊玩家兩筆都在")
    eq(old.fs.files[BAK], nil, "只是讀取不寫備份"); eq(#old.log.prints, 0, "正常讀取不寫 log")
    assert(old.core.placesAdd(0, 1, 1)); eq(old.fs.files[BAK], old.fs.files[PATH], "存檔後有備份")
    -- 備份壞了、主檔好：主檔為準
    local half, hs = open(GOOD, CUT)
    eq(half.core.placesError(0), nil, "備份壞了不影響主檔"); eq(hs.count, 2, "備份壞了兩筆都在")
    -- 沒有一份讀得懂：新增、改名、移除、設為家都拒絕，兩個檔原樣保留
    for name, files in pairs({ both = { CUT, CUT }, empty = { "", "" }, noBackup = { CUT, nil }, mixed = { "", CUT } }) do
        local t, ds = open(files[1], files[2])
        eq(t.core.placesError(0), "damaged", name .. "：回報損壞"); eq(ds.count, 0, name .. "：沒有可顯示的收藏")
        eq(select(2, t.core.placesAdd(0, 1, 1, "New")), "damaged", name .. "：不新增")
        eq(select(2, t.core.placesSetHomeAt(0, 1, 1)), "damaged", name .. "：不設家")
        eq(t.fs.files[PATH], files[1], name .. "：主檔原樣"); eq(t.fs.files[BAK], files[2], name .. "：備份原樣")
        assert(logged(t, PATH) and logged(t, BAK), name .. "：log 寫出兩個檔的位置")
        eq(t.core.placesErrorText("damaged"), "UI_MinidoracatMiniMap_PlaceError_damaged", name .. "：畫面有專用說明")
        t.fs.files[PATH] = GOOD
        assert(t.core.placesAdd(0, 1, 1, "New"), name .. "：檔案放回來就能存")
        eq(t.core.placesState(0).count, 3, name .. "：放回來的收藏都在")
    end
    -- 第一次存檔就斷在備份（從來沒有主檔）：沒有舊資料要保護，照常可存
    local first = open(nil, CUT)
    assert(first.core.placesAdd(0, 1, 1, "New")); eq(first.core.placesError(0), nil, "第一次存檔中斷不鎖住")
    -- 主檔壞了、備份是較新版本存的：只讀、都不動
    local newer = open(CUT, NEWER)
    eq(select(2, newer.core.placesAdd(0, 1, 1)), "unsupported", "備份版本較新時拒絕寫入")
    eq(newer.fs.files[PATH], CUT, "主檔原樣"); eq(newer.fs.files[BAK], NEWER, "較新的備份原樣")
    -- 主檔補不回去（磁碟滿）：備份是唯一一份好的，補好主檔以前不能動它
    local fs = newFs(); fs.files[PATH], fs.files[BAK], fs.lossy = CUT, GOOD, PATH
    local full = fixture({ fs = fs }); full.player(0)
    eq(full.core.placesState(0).count, 2, "補不回主檔仍顯示備份的收藏")
    eq(select(2, full.core.placesAdd(0, 1, 1)), "failed", "補不回主檔時存檔失敗")
    eq(fs.files[BAK], GOOD, "唯一一份好的備份沒被動到")
    fs.lossy = false
    assert(full.core.placesAdd(0, 1, 1)); eq(full.core.placesState(0).count, 3, "磁碟恢復後照常存")
    -- 玩到一半主檔寫壞：備份已經有這一筆，清單跟著顯示；再存一次也不能先動備份
    fs.lossy = PATH
    eq(select(2, full.core.placesAdd(0, 2, 2, "Cabin")), "failed", "主檔寫壞回報失敗")
    eq(full.core.placesState(0).count, 4, "清單和備份一致"); eq(full.core.placesState(0).places[4].label, "Cabin", "看得到那一筆")
    local kept = fs.files[BAK]
    fs.lossy = true
    eq(select(2, full.core.placesAdd(0, 3, 3)), "failed", "再存一次仍失敗")
    eq(fs.files[BAK], kept, "連續失敗也留著一份好的")
    fs.lossy = false
    local again = fixture({ fs = fs }); again.player(0)
    eq(again.core.placesError(0), nil, "重開後讀得回來"); eq(again.core.placesState(0).count, 4, "重開後四筆都在")
    eq(again.core.placesState(0).places[4].label, "Cabin", "重開後內容正確")
    assert(full.core.placesRemove(0, 4)); eq(full.core.placesState(0).count, 3, "磁碟恢復後照常移除")
    eq(fs.files[PATH], fs.files[BAK], "兩份一起更新")
    -- 備份寫不成：主檔不動，清單維持原樣
    local before = fs.files[PATH]
    fs.lossy = BAK
    eq(select(2, full.core.placesAdd(0, 5, 5)), "failed", "備份寫不成回報失敗")
    eq(fs.files[PATH], before, "主檔沒動"); eq(full.core.placesState(0).count, 3, "清單沒多")
    fs.lossy = false
    assert(full.core.placesAdd(0, 5, 5)); eq(full.core.placesState(0).count, 4, "重試只加一筆")
    -- 只有主檔第一次寫壞、重讀時就補好了：內容已經是新的，算存成功
    local once = open(GOOD, GOOD)
    once.fs.lossy, once.fs.lossyOnce = PATH, true
    assert(once.core.placesAdd(0, 6, 6)); eq(once.core.placesState(0).count, 3, "補好主檔就算存成功")
    eq(once.fs.files[PATH], once.fs.files[BAK], "補好後兩份一致")
    -- 角色上留著空的舊收藏（舊版刪光時會留下）：不能拿它蓋掉壞掉的檔
    local blank = fixture({ fs = (function() local f = newFs(); f.files[PATH], f.files[BAK] = CUT, CUT; return f end)() })
    local p = blank.player(0, { MinidoracatMiniMapPlaces = { schemaVersion = 1, nextId = 2, places = {} } })
    eq(blank.core.placesError(0), "damaged", "空的舊收藏不算備份")
    eq(blank.fs.files[PATH], CUT, "主檔原樣"); assert(p.md.MinidoracatMiniMapPlaces, "舊鍵也不動")
end

-- 壞檔另存、重新開始（卡 #524 收藏頁的按鈕）：兩個壞檔逐位元組另存、不蓋掉以前另存的，全部存好才清空；
-- 沒存成就不清空、照舊只讀。檔案讀得懂時（正常、救回、按第二下、玩家放回好的檔）什麼都不動。
do
    local STEM = "MinidoracatMiniMap/places/Sandbox/Save1_p0"
    local PATH, BAK = STEM .. ".txt", STEM .. ".bak.txt"
    local GOOD = table.concat({ "MMPLACES\t1\t3\t2", "1\t10\t20\tFarm", "2\t30\t40\t", "END\t2" }, "\n")
    -- CRLF、結尾換行、NUL 與解不開的 UTF-8：逐行讀寫的複製都留不住
    local BAD, BADBAK = "MMPLACES\t1\t3\t2\r\n1\t10\t20\tFa\0\255\254\r\n", "\0\0\192\0"
    local DONE, FAILED = "UI_MinidoracatMiniMap_PlacesStartedOver", "UI_MinidoracatMiniMap_PlaceError_notsaved"
    local function open(files)
        local fs = newFs()
        for name, text in pairs(files) do fs.files[name] = text end
        local t = fixture({ fs = fs }); t.player(0)
        t.core.placesState(0)
        return t, fs
    end
    local function count(fs) local n = 0; for _ in pairs(fs.files) do n = n + 1 end; return n end
    local function saved(i) return STEM .. ".damaged" .. i .. ".txt", STEM .. ".damaged" .. i .. ".bak.txt" end
    local main1, bak1 = saved(1)

    local t, fs = open({ [PATH] = BAD, [BAK] = BADBAK })
    eq(t.core.placesError(0), "damaged", "先是損壞")
    eq(t.core.placesStartOver(0), true, "重新開始")
    eq(fs.files[main1], BAD, "主檔逐位元組另存"); eq(fs.files[bak1], BADBAK, "備份逐位元組另存")
    eq(t.core.placesError(0), nil, "解鎖"); eq(t.core.placesState(0).count, 0, "空的收藏")
    eq(fs.files[PATH], fs.files[BAK], "主檔與備份一起換成空收藏")
    eq(lastMessage(t), DONE, "說已重新開始"); eq(t.log.messages[#t.log.messages].good, true, "成功用成功色")
    local told = false
    for _, line in ipairs(t.log.prints) do told = told or line:find(main1, 1, true) ~= nil end
    assert(told, "log 寫出另存的檔名")
    -- 連按：第二下已經讀得懂，不清空、不另存、也不出聲
    assert(t.core.placesAdd(0, 7, 8, "New"), "馬上可以加入收藏")
    local files, messages = count(fs), #t.log.messages
    eq(t.core.placesStartOver(0), false, "第二下不做事")
    eq(t.core.placesState(0).count, 1, "第二下不清掉剛加的收藏"); eq(count(fs), files, "第二下不多存檔")
    eq(#t.log.messages, messages, "第二下不出聲")
    -- 重開後那一筆還在、沒有錯誤，另存的檔沒被動過
    local again = fixture({ fs = fs }); again.player(0)
    eq(again.core.placesError(0), nil, "重開後正常"); eq(again.core.placesState(0).places[1].label, "New", "重開後還在")
    eq(fs.files[main1], BAD, "另存的主檔原樣"); eq(fs.files[bak1], BADBAK, "另存的備份原樣")

    -- 以前另存過（主檔或備份只占用其中一個名字也算）：換下一個編號，舊的不動
    local _, bak2 = saved(2)
    local main3, bak3 = saved(3)
    t, fs = open({ [PATH] = BAD, [BAK] = BADBAK, [main1] = "old main", [bak2] = "old backup" })
    eq(t.core.placesStartOver(0), true, "有舊的另存檔照樣能做")
    eq(fs.files[main1], "old main", "舊的另存主檔不蓋掉"); eq(fs.files[bak2], "old backup", "舊的另存備份不蓋掉")
    eq(fs.files[main3], BAD, "主檔存到沒用過的編號"); eq(fs.files[bak3], BADBAK, "備份跟著同一個編號")
    eq(count(fs), 6, "沒有多出別的檔")

    -- 只有主檔（舊版不寫備份）、空檔：照樣另存
    t, fs = open({ [PATH] = "" })
    eq(t.core.placesStartOver(0), true, "沒有備份也能做")
    eq(fs.files[main1], "", "空檔另存成空檔"); eq(fs.files[bak1], nil, "沒有備份就不另存備份")

    -- 有一步沒存成：原檔一個位元組都不動、照舊只讀、說明原因；排除後再按就成功
    for name, fault in pairs({ mainOut = { "noOutput", main1 }, bakOut = { "noOutput", bak1 }, diskFull = { "lossy", true },
        bakFull = { "lossy", bak1 }, mainFlip = { "flip", main1 }, bakFlip = { "flip", bak1 },
        bakIn = { "noInput", BAK }, mainCut = { "cutInput", PATH }, bakCut = { "cutInput", BAK }, readBack = { "noInput", main1 } }) do
        t, fs = open({ [PATH] = BAD, [BAK] = BADBAK })
        fs[fault[1]] = fault[2]
        eq(t.core.placesStartOver(0), false, name .. "：沒成功")
        eq(fs.files[PATH], BAD, name .. "：主檔沒清"); eq(fs.files[BAK], BADBAK, name .. "：備份沒清")
        eq(t.core.placesError(0), "damaged", name .. "：不解鎖")
        eq(select(2, t.core.placesAdd(0, 1, 1)), "damaged", name .. "：照舊不能加入")
        eq(lastMessage(t), FAILED, name .. "：說明原因")
        fs[fault[1]] = nil
        eq(t.core.placesStartOver(0), true, name .. "：排除後再按就成功")
        local kept = false
        for i = 1, 2 do
            local m, b = saved(i)
            kept = kept or fs.files[m] == BAD and fs.files[b] == BADBAK
        end
        assert(kept, name .. "：兩個壞檔都有完整的另存"); eq(t.core.placesState(0).count, 0, name .. "：空的收藏")
    end

    -- 另存好了、清空時才寫壞：回報沒成功，另存的檔都在；磁碟恢復後可以存
    t, fs = open({ [PATH] = BAD, [BAK] = BADBAK })
    fs.lossy = PATH
    eq(t.core.placesStartOver(0), false, "清空寫壞＝沒成功"); eq(lastMessage(t), FAILED, "清空寫壞也說明")
    eq(fs.files[main1], BAD, "另存的主檔在"); eq(fs.files[bak1], BADBAK, "另存的備份在")
    eq(t.core.placesError(0), "damaged", "清空寫壞時說明和按鈕還在")
    fs.lossy = false
    assert(t.core.placesAdd(0, 1, 1, "Later")); eq(t.core.placesState(0).count, 1, "恢復後照常存")

    -- 不該做事的時候：檔案正常、玩家剛把好的檔放回來、備份是較新版本、打不開、角色已死
    t, fs = open({ [PATH] = GOOD, [BAK] = GOOD })
    eq(t.core.placesStartOver(0), false, "正常時不做"); eq(fs.files[PATH], GOOD, "正常的收藏不動")
    eq(count(fs), 2, "正常時不另存"); eq(#t.log.messages, 0, "正常時不出聲")
    t, fs = open({ [PATH] = BAD, [BAK] = BADBAK })
    fs.files[PATH] = GOOD
    eq(t.core.placesStartOver(0), false, "放回好的檔就不清"); eq(t.core.placesState(0).count, 2, "放回來的收藏直接能用")
    eq(count(fs), 2, "放回好的檔不另存"); eq(fs.files[PATH], GOOD, "放回來的檔不動")
    t, fs = open({ [PATH] = BAD, [BAK] = "MMPLACES\t3\tnew-format" })
    eq(t.core.placesStartOver(0), false, "備份版本較新不清"); eq(fs.files[PATH], BAD, "較新版本時主檔不動")
    eq(lastMessage(t), "UI_MinidoracatMiniMap_PlaceError_unsupported", "較新版本說明要更新")
    t, fs = open({ [PATH] = BAD, [BAK] = BADBAK })
    fs.broken[BAK] = true
    eq(t.core.placesStartOver(0), false, "備份打不開不清"); eq(fs.files[PATH], BAD, "備份打不開時主檔不動")
    eq(count(fs), 2, "備份打不開不另存"); eq(lastMessage(t), FAILED, "備份打不開說明原因")
    eq(t.core.placesError(0), "damaged", "備份打不開時按鈕還在")
    fs.broken[BAK] = nil
    eq(t.core.placesStartOver(0), true, "打得開後直接再按就成功"); eq(fs.files[bak1], BADBAK, "這次有另存備份")
    -- 另存到一半時玩家把好的檔放回來（主檔或備份）：不清空，那份收藏直接能用
    for during, back in pairs({ [main1] = BAK, [bak1] = PATH }) do
        t, fs = open({ [PATH] = BAD, [BAK] = BADBAK })
        fs.onOutput = { [during] = function() fs.files[back] = GOOD end }
        eq(t.core.placesStartOver(0), false, back .. "：另存期間換上好檔就不清"); eq(fs.files[back], GOOD, back .. "：換上的好檔不動")
        eq(t.core.placesStartOver(0), false, back .. "：再按時讀得懂"); eq(t.core.placesError(0), nil, back .. "：解鎖")
        eq(t.core.placesState(0).count, 2, back .. "：換上的收藏直接能用")
    end
    -- 換上的是另一份壞檔：副本不是那一份，也不清；換上較新版本的備份：說明要更新
    t, fs = open({ [PATH] = BAD, [BAK] = BADBAK })
    fs.onOutput = { [bak1] = function() fs.files[PATH] = BAD .. "\255" end }
    eq(t.core.placesStartOver(0), false, "另存期間壞檔內容變了就不清"); eq(fs.files[PATH], BAD .. "\255", "變了的壞檔不動")
    t, fs = open({ [PATH] = BAD, [BAK] = BADBAK })
    fs.onOutput = { [main1] = function() fs.files[BAK] = "MMPLACES\t3\tnew-format" end }
    eq(t.core.placesStartOver(0), false, "另存期間換上較新版本就不清"); eq(t.core.placesError(0), "unsupported", "照實說版本較新")
    eq(lastMessage(t), "UI_MinidoracatMiniMap_PlaceError_unsupported", "訊息也說要更新")
    -- 另存完備份突然打不開：不知道裡面是什麼，不清；打得開後再按就成功
    t, fs = open({ [PATH] = BAD, [BAK] = BADBAK })
    fs.onOutput = { [bak1] = function() fs.broken[BAK] = true end }
    eq(t.core.placesStartOver(0), false, "另存期間備份變成打不開就不清"); eq(fs.files[PATH], BAD, "這時主檔不動")
    fs.broken[BAK] = nil
    eq(t.core.placesStartOver(0), true, "備份打得開後再按就成功")
    -- 放回好的備份、主檔卻打不開：看得到收藏，不說成沒有可用的備份
    t, fs = open({ [PATH] = BAD, [BAK] = BADBAK })
    fs.files[BAK] = GOOD; fs.broken[PATH] = true; fs.lossy = PATH
    eq(t.core.placesStartOver(0), false, "主檔打不開不清"); eq(fs.files[BAK], GOOD, "好的備份不動")
    eq(t.core.placesState(0).count, 2, "備份的收藏看得到"); eq(t.core.placesError(0), "unreadable", "只讀但不出現按鈕")
    t, fs = open({ [PATH] = BAD, [BAK] = BADBAK })
    t.players[0].dead = true
    eq(t.core.placesStartOver(0), false, "死亡時不做"); eq(fs.files[PATH], BAD, "死亡時檔案不動")
end

-- 格式相容：這一版寫出的檔，往後的版本都要讀得懂（要改格式就升版本、舊檔照讀）。
do
    local fs = newFs()
    fs.files["MinidoracatMiniMap/places/Sandbox/Save1_p0.txt"] = table.concat({ "MMPLACES\t1\t4\t2",
        "1\t10\t20\tFarm %25 %09tab", "2\t30.5\t-40\t", "3\t50\t60\tShop", "END\t3" }, "\n")
    local t = fixture({ fs = fs }); t.player(0)
    local s = t.core.placesState(0)
    eq(t.core.placesError(0), nil, "既有格式沒有錯誤")
    eq(s.count, 3, "三筆"); eq(s.homeId, 2, "家")
    eq(s.places[1].label, "Farm % \ttab", "名稱解轉義")
    eq(s.places[2].x, 30.5, "小數座標"); eq(s.places[2].label, nil, "無名")
    eq(select(3, t.api.getNavHome(0)), "UI_MinidoracatMiniMap_PlaceHome", "無名的家顯示「家」")
    assert(t.core.placesAdd(0, 1, 1))
    eq(t.core.placesState(0).places[4].id, 4, "新筆接續 nextId")
end

-- 檔在卻打不開（被鎖、權限）：不當成沒有檔，寫入回 failed 且不蓋掉；打得開後下一次寫入先重讀再寫。
-- 寫入被吞掉（讀回不符）：回 failed，畫面與 revision 不變。
do
    local t = fixture(); t.player(0)
    assert(t.core.placesAdd(0, 1, 1, "Keep"))
    local path = "MinidoracatMiniMap/places/Sandbox/Save1_p0.txt"
    local before = t.fs.files[path]
    t.fs.broken[path] = true
    local t2 = fixture({ fs = t.fs }); t2.player(0)
    eq(t2.core.placesError(0), "unreadable", "打不開不是沒有檔")
    local ok, why = t2.core.placesAdd(0, 2, 2, "New")
    eq(ok, nil, "打不開時不寫"); eq(why, "failed", "原因")
    eq(t.fs.files[path], before, "沒有蓋掉打不開的檔")
    t.fs.broken[path] = nil
    t.fs.interrupt = true
    eq(t2.core.placesAdd(0, 2, 2, "New"), nil, "讀過第一行後中斷，不能把半份收藏當壞檔重建")
    eq(t.fs.files[path], before, "讀取中斷不覆寫")
    t.fs.interrupt = nil
    assert(t2.core.placesAdd(0, 2, 2, "New"))
    local s = t2.core.placesState(0)
    eq(s.count, 2, "重讀後原本的收藏還在"); eq(s.places[1].label, "Keep", "原本那筆")
    t.fs.lossy = true
    ok, why = t2.core.placesAdd(0, 3, 3)
    eq(ok, nil, "讀回不符不套用"); eq(why, "failed", "原因")
    eq(t2.core.placesState(0).count, 2, "清單維持原狀")
end

-- 舊版收藏（角色 modData）：第一次載入搬進帳號檔並清掉舊鍵，MP 等有 onlineID 才傳回伺服器一次，
-- 之後一般寫入不再傳；寫檔失敗保留舊鍵、照樣顯示，下一次寫入成功再清；已有帳號檔時舊鍵只清不用；
-- 舊鍵是壞資料照舊可覆寫，是較新版本只讀。
do
    local legacy = { schemaVersion = 1, nextId = 3, homeId = 2,
        places = { { id = 1, x = 5, y = 6, label = "Farm" }, { id = 2, x = 7, y = 8 } } }
    local t = fixture(); t.client(true)
    local p = t.player(0, { MinidoracatMiniMapPlaces = legacy })
    eq(t.core.placesState(0).count, 2, "舊收藏載入"); eq((t.api.getNavHome(0)), 7, "舊的家")
    eq(p.md.MinidoracatMiniMapPlaces, nil, "搬完清掉舊鍵")
    assert(t.fs.files["MinidoracatMiniMap/places/Sandbox/Save1_p0.txt"], "搬進帳號檔")
    t.fire("OnTick"); eq(p.sync, 0, "尚無 onlineID 不傳")
    p.online = 2
    t.fire("OnTick"); eq(p.sync, 1, "清掉舊鍵後傳回伺服器一次")
    t.fire("OnTick"); eq(p.sync, 1, "之後不重傳")
    assert(t.core.placesAdd(0, 9, 9)); t.fire("OnTick")
    eq(p.sync, 1, "一般寫入只寫帳號檔、不傳角色資料")
    local sp = fixture(); local sp0 = sp.player(0, { MinidoracatMiniMapPlaces = legacy }); sp0.online = 1
    sp.core.placesState(0); sp.fire("OnTick")
    eq(sp0.sync, 0, "單機不傳"); eq(sp0.md.MinidoracatMiniMapPlaces, nil, "單機也清掉舊鍵")
    local t2 = fixture(); t2.fs.lossy = true
    local p2 = t2.player(0, { MinidoracatMiniMapPlaces = legacy })
    eq(t2.core.placesState(0).count, 2, "搬移失敗仍顯示舊收藏")
    eq(p2.md.MinidoracatMiniMapPlaces, legacy, "搬移失敗保留舊鍵")
    t2.core.placesUpdate(0, 1, "Farm")
    eq(p2.md.MinidoracatMiniMapPlaces, legacy, "還沒搬成：改成同名也不清舊鍵")
    -- 寫入失敗留下截斷的空備份（主檔還沒寫到）；主檔也是空檔時同樣改用角色上的舊收藏
    eq(t2.fs.files["MinidoracatMiniMap/places/Sandbox/Save1_p0.bak.txt"], "", "寫入失敗留下空備份")
    for _, main in ipairs({ false, "" }) do
        t2.fs.files["MinidoracatMiniMap/places/Sandbox/Save1_p0.txt"] = main or nil
        local t2b = fixture({ fs = t2.fs }); t2b.player(0, { MinidoracatMiniMapPlaces = legacy })
        eq(t2b.core.placesError(0), nil, "空檔不是打不開"); eq(t2b.core.placesState(0).count, 2, "空檔時仍用舊收藏")
    end
    t2.fs.lossy = false
    assert(t2.core.placesAdd(0, 1, 1))
    eq(p2.md.MinidoracatMiniMapPlaces, nil, "寫入成功後清掉舊鍵")
    eq(t2.core.placesState(0).count, 3, "舊收藏連同新增的都在")
    local stale = { schemaVersion = 1, nextId = 2, places = { { id = 1, x = 0, y = 0, label = "Stale" } } }
    local t3 = fixture({ fs = t.fs }); local p3 = t3.player(0, { MinidoracatMiniMapPlaces = stale })
    eq(t3.core.placesState(0).count, 3, "已有帳號檔時以帳號檔為準")
    eq(p3.md.MinidoracatMiniMapPlaces, nil, "角色上的舊鍵清掉")
    local bad = { schemaVersion = 1, nextId = 2, homeId = 9, places = { { id = 1, x = 0, y = 0 } } }
    local t4 = fixture(); local p4 = t4.player(0, { MinidoracatMiniMapPlaces = bad })
    eq(t4.core.placesError(0), "invalid", "舊鍵 homeId 指向不存在者＝壞資料")
    eq(t4.core.placesState(0).count, 0, "壞資料當空清單")
    assert(t4.core.placesAdd(0, 1, 1, "New"))
    eq(p4.md.MinidoracatMiniMapPlaces, nil, "覆寫成功後清掉壞的舊鍵")
    local future = { schemaVersion = 3, whatever = true }
    local t5 = fixture(); local p5 = t5.player(0, { MinidoracatMiniMapPlaces = future })
    eq(t5.core.placesError(0), "unsupported", "舊鍵是較新版本")
    eq(select(2, t5.core.placesSetHomeAt(0, 1, 1)), "unsupported", "較新版本拒絕寫入")
    eq(p5.md.MinidoracatMiniMapPlaces, future, "原資料未被覆寫")
    local fs6, main6 = newFs(), "MinidoracatMiniMap/places/Sandbox/Save1_p0.txt"
    fs6.files[main6], fs6.files[main6:gsub("%.txt$", ".bak.txt")] = "bad", "bad"
    local t6 = fixture({ fs = fs6 }); local p6 = t6.player(0, { MinidoracatMiniMapPlaces = future })
    eq(t6.core.placesError(0), "unsupported", "壞檔加較新版本的舊鍵：要更新，不給重新開始")
    eq(t6.core.placesStartOver(0), false, "較新版本的舊鍵在就不清"); eq(fs6.files[main6], "bad", "壞檔不動")
    eq(p6.md.MinidoracatMiniMapPlaces, future, "較新版本的舊鍵留著")
end

-- 分割畫面各自一份；同槽位換角色（死亡重生）讀同一份；另一個存檔（多人＝另一個伺服器帳號）是另一份，
-- 檔名就是存檔資料夾名稱。
do
    local t = fixture(); t.player(0); t.player(1)
    assert(t.core.placesSetHomeAt(0, 10, 10))
    eq(select(2, t.api.getNavHome(1)), "nohome", "P2 沒有 P1 的家")
    assert(t.core.placesSetHomeAt(1, 20, 20))
    eq((t.api.getNavHome(0)), 10, "P1 的家不受影響")
    t.player(0, {})
    eq((t.api.getNavHome(0)), 10, "死亡重生的新角色看得到原本的家")
    local account = "127.0.0.1_16261_098f6bcd4621d373cade4e832627b4f6"
    local mp = fixture({ fs = t.fs, world = { mode = "Multiplayer", name = account } }); mp.player(0)
    eq(select(2, mp.api.getNavHome(0)), "nohome", "另一個存檔沒有這份")
    assert(mp.core.placesSetHomeAt(0, 30, 30))
    assert(t.fs.files["MinidoracatMiniMap/places/Multiplayer/" .. account .. "_p0.txt"], "多人檔名＝存檔資料夾名")
    local again = fixture({ fs = t.fs }); again.player(0)
    eq((again.api.getNavHome(0)), 10, "單機那份不受影響")
    eq(select(2, t.api.goNavHome(4)), "badargs", "壞槽位")
end

-- 檔名轉義：% / \ 與 ".." 轉成 %xx；路徑不含 ".."（否則 getFileWriter 回 nil）、不多出子目錄，
-- 不同世界名不撞檔。
do
    local seen = {}
    for _, name in ipairs({ "a..b", "a.%2eb", "a%b", "a%25b", "a/b", "a\\b", "a...b", "a.b" }) do
        local t = fixture({ world = { mode = "Sandbox", name = name } }); t.player(0)
        assert(t.core.placesAdd(0, 1, 1), "可寫入: " .. name)
        local count = 0
        for path in pairs(t.fs.files) do
            count = count + 1
            assert(path:gsub("%.bak%.txt$", ".txt"):match("^MinidoracatMiniMap/places/Sandbox/[^/\\]+_p0%.txt$")
                and not path:find("..", 1, true), "安全路徑: " .. path)
            assert(not seen[path], "不撞檔: " .. name); seen[path] = true
        end
        eq(count, 2, "主檔與備份各一個: " .. name)
    end
end

-- 命名對話框：OK 才寫入；取消或換角色後才按 OK 都不寫。
do
    local t = fixture(); t.player(0)
    t.core.placesPromptAdd(0, 5, 5, "Default")
    local box = t.log.dialogs[1]
    eq(box.default, "Default", "預填名稱"); eq(box.pn, 0, "對話框屬於該玩家")
    box:press("CANCEL", "X")
    eq(t.core.placesState(0).count, 0, "取消不寫入")
    box:press("OK", "Named")
    eq(t.core.placesState(0).places[1].label, "Named", "OK 寫入")
    eq(lastMessage(t), "UI_MinidoracatMiniMap_PlaceAdded", "新增回饋")
    t.core.placesEdit(0, t.core.placesState(0).places[1].id)
    local rename = t.log.dialogs[2]
    eq(rename.default, "Named", "改名預填現名")
    rename:press("OK", "Renamed")
    eq(t.core.placesState(0).places[1].label, "Renamed", "改名寫入")
    t.core.placesPromptAdd(0, 9, 9, nil)
    local stale = t.log.dialogs[3]
    t.player(0, {})
    stale:press("OK", "Hijack")
    eq(t.core.placesState(0).count, 1, "換角色後舊對話框不寫入（新角色讀同一份，仍只有原本 1 筆）")
end

-- 地圖標記：圖示邊長跟「標記大小」滑條（預設 16），名稱跟「地圖文字大小」並掛在圖示正下方。
do
    local t = fixture(); t.player(0)
    assert(t.core.placesSetHomeAt(0, 500, 50))
    local function surface()
        local s = { playerNum = 0, width = 1000, height = 200, glyphs = {}, texts = {},
            mapAPI = { worldToUIX = function(_, x) return x end, worldToUIY = function(_, _, y) return y end } }
        function s:drawRect() end
        function s:drawText(txt, x, y) self.texts[#self.texts + 1] = { s = txt, x = x, y = y, zoom = 1 } end
        function s:drawTextZoomed(txt, x, y, z) self.texts[#self.texts + 1] = { s = txt, x = x, y = y, zoom = z } end
        return s
    end
    local s1 = surface(); t.core.drawPlaces(s1)
    eq(s1.glyphs[1].size, 16, "預設標記 16px"); eq(s1.glyphs[1].x, 492, "預設標記置中")
    eq(s1.texts[1].zoom, 1, "預設名稱原尺寸"); eq(s1.texts[1].y, 50 + 8 + 2, "名稱在圖示下方")
    placeSliders.MarkerIconSize, placeSliders.MapTextScale = 32, 200
    local s2 = surface(); t.core.drawPlaces(s2)
    eq(s2.glyphs[1].size, 32, "標記大小 32px"); eq(s2.glyphs[1].x, 484, "放大後仍置中")
    eq(s2.texts[1].zoom, 2, "名稱兩倍字"); eq(s2.texts[1].y, 50 + 16 + 2, "名稱在放大後的圖示下方")
    -- 字寬 #"UI_MinidoracatMiniMap_PlaceHome"*5*2 置中於 x=500
    eq(s2.texts[1].x, 500 - #"UI_MinidoracatMiniMap_PlaceHome" * 5, "兩倍名稱置中")
    placeSliders.MarkerIconSize, placeSliders.MapTextScale = nil, nil
    -- 「顯示在」小地圖那格關＝小地圖不畫標記與名稱；收藏資料不動；世界地圖那格照畫
    placeOpts.Places = false
    local s3 = surface(); t.core.drawPlaces(s3)
    eq(#s3.glyphs + #s3.texts, 0, "Places 關＝小地圖不畫家與收藏點")
    eq(t.core.placesState(0).count, 1, "Places 關不動收藏資料")
    local s4 = surface()
    ISWorldMap_instance = s4
    t.core.drawPlaces(s4)
    eq(#s4.glyphs, 1, "世界地圖那格開＝世界地圖照畫")
    placeOpts.WMPlaces = false
    local s5 = surface()
    ISWorldMap_instance = s5
    t.core.drawPlaces(s5)
    eq(#s5.glyphs + #s5.texts, 0, "WMPlaces 關＝世界地圖不畫")
    ISWorldMap_instance = nil
    placeOpts.Places, placeOpts.WMPlaces = nil, nil
end

-- 雙地圖右鍵的收藏圖標（Core.placeAt）：圖標至少算 24px 見方（標記 8px 也一樣）、名稱底框也算（要等
-- drawPlaces 建好字寬快取）、重疊取最後畫的那筆；這張地圖不畫收藏、或圖示在邊界外沒畫出來＝沒有目標。
-- 子選單（placesAddMenu 第 6 參）換成這一筆：設為家（家本身不列）／改名／從收藏移除，不列加入收藏；
-- 父項「收藏：名稱」（Core.placeMenuTitle）名稱太長截短。
do
    local t = fixture(); t.player(0)
    local shop = assert(t.core.placesAdd(0, 100, 50, "Shop"))
    local barn = assert(t.core.placesAdd(0, 300, 50, "Barn"))
    local over = assert(t.core.placesAdd(0, 310, 50, "Over")) -- 比 Barn 晚畫＝疊在上面
    assert(t.core.placesAdd(0, 3, 50, "Edge")) -- 圖示超出左緣，drawPlaces 不畫
    local s = { playerNum = 0, width = 1000, height = 200, glyphs = {},
        mapAPI = { worldToUIX = function(_, x) return x end, worldToUIY = function(_, _, y) return y end } }
    function s:drawRect() end
    function s:drawText() end
    function s:drawTextZoomed() end
    local function hit(x, y)
        local p = t.core.placeAt(s, x, y)
        return p and p.id
    end
    eq(hit(100, 50), shop, "點在圖標中心")
    eq(hit(111, 50), shop, "標記 16px 時仍算 24px 見方（右緣 12px 內）")
    eq(hit(113, 50), nil, "超出 24px 見方")
    eq(hit(112, 68), nil, "還沒畫過（沒有字寬快取）時名稱不算")
    t.core.drawPlaces(s)
    -- 名稱 "Shop" 寬 20：底框 x 90-110（±3）、y 60-70（圖示下緣＋2、字高 10）
    eq(hit(112, 68), shop, "名稱底框也算")
    eq(hit(305, 50), over, "重疊時取最後畫的那筆（最上層）")
    eq(hit(3, 50), nil, "超出邊界沒畫出來的不算")
    placeSliders.MarkerIconSize = 8
    eq(hit(111, 50), shop, "標記 8px 仍算 24px 見方")
    placeSliders.MarkerIconSize = 32
    eq(hit(115, 50), shop, "標記 32px 照圖示大小算")
    placeSliders.MarkerIconSize = nil
    placeOpts.Places = false
    eq(hit(100, 50), nil, "小地圖那格關＝小地圖沒有目標")
    ISWorldMap_instance = s
    eq(hit(100, 50), shop, "世界地圖那格開＝世界地圖照認")
    placeOpts.WMPlaces = false
    eq(hit(100, 50), nil, "世界地圖那格關＝世界地圖沒有目標")
    ISWorldMap_instance = nil
    placeOpts.Places, placeOpts.WMPlaces = nil, nil

    local function names(m)
        local out = {}
        for i, o in ipairs(m.options) do out[i] = o.name:gsub("^UI_MinidoracatMiniMap_", "") end
        return table.concat(out, ",")
    end
    local removed = {}
    t.core.navPromptPlaceRemove = function(pn, id) removed[#removed + 1] = pn .. ":" .. id end
    local m = menu(); t.core.placesAddMenu(m, 0, 100, 50, nil, t.core.placeAt(s, 100, 50))
    eq(names(m), "GoHome,SetHome,PlaceRename,PlaceRemove", "收藏上的子選單＝這一筆的動作、不列加入收藏")
    local set = m:find("UI_MinidoracatMiniMap_SetHome")
    set.fn(set.target, set.a)
    eq((t.api.getNavHome(0)), 100, "設為家＝這一筆變成家")
    eq(t.core.placesState(0).count, 4, "設為家不新增地點")
    eq(lastMessage(t), "UI_MinidoracatMiniMap_HomeSet", "設為家回饋")
    m = menu(); t.core.placesAddMenu(m, 0, 100, 50, nil, t.core.placeAt(s, 100, 50))
    eq(names(m), "GoHome,PlaceRename,PlaceRemove", "家本身不列設為家")
    local rename = m:find("UI_MinidoracatMiniMap_PlaceRename")
    rename.fn(rename.target, rename.a)
    local box = t.log.dialogs[#t.log.dialogs]
    eq(box.default, "Shop", "改名預填這一筆的名稱")
    box:press("OK", "Mall")
    eq(t.core.placeLabel(0, t.core.placesState(0).places[1]), "Mall", "改名寫進這一筆")
    local remove = m:find("UI_MinidoracatMiniMap_PlaceRemove")
    remove.fn(remove.target, remove.a)
    eq(removed[1], "0:" .. shop, "移除交給共用確認框（帶 pn 與這一筆的 id）")
    t.core.navPromptPlaceRemove = nil
    m = menu(); t.core.placesAddMenu(m, 0, 300, 50, nil, t.core.placeAt(s, 300, 50))
    eq(names(m), "GoHome,SetHome,PlaceRename", "缺確認框（_Search）時不列移除")
    m = menu(); t.core.placesAddMenu(m, 0, 600, 50, nil, t.core.placeAt(s, 600, 50))
    eq(names(m), "GoHome,SetHome,PlaceAdd", "空白處照舊：設為家（這裡）／加入收藏；缺搜尋視窗時不列管理收藏")
    -- 「管理收藏...」（2026-10-21 設計稿 minimap-places-entry-1021 作答）：空白處子選單最後一項，開搜尋視窗的
    -- 收藏頁（帶頁名＝視窗開著就切頁、不關）；收藏圖標上的子選單只管那一筆，不列
    local opened = {}
    t.core.toggleSearchWindow = function(pn, page) opened[#opened + 1] = tostring(pn) .. ":" .. tostring(page) end
    m = menu(); t.core.placesAddMenu(m, 0, 600, 50, nil, t.core.placeAt(s, 600, 50))
    eq(names(m), "GoHome,SetHome,PlaceAdd,PlaceManage", "空白處子選單最後是管理收藏")
    local manage = m:find("UI_MinidoracatMiniMap_PlaceManage")
    manage.fn(manage.target, manage.a)
    eq(opened[1], "0:places", "管理收藏開這位玩家的收藏頁")
    m = menu(); t.core.placesAddMenu(m, 0, 300, 50, nil, t.core.placeAt(s, 300, 50))
    eq(m:find("UI_MinidoracatMiniMap_PlaceManage"), nil, "收藏圖標上的子選單不列管理收藏")
    t.core.toggleSearchWindow = nil
    eq(t.core.placeMenuTitle(0, t.core.placesState(0).places[2]), "UI_MinidoracatMiniMap_PlaceMenuOf|Barn",
        "父項帶這一筆的名稱")
    assert(t.core.placesUpdate(0, barn, "Abcdefghijklmnopqrstuvwxyz"))
    eq(t.core.placeMenuTitle(0, t.core.placesState(0).places[2]),
        "UI_MinidoracatMiniMap_PlaceMenuOf|Abcdefghijklmnopqrs...", "名稱超過 20 字截短")
end

-- 自訂圖標、顏色、大小的存檔：沒有任何一筆自訂就照舊寫版本 1（逐位元相同）；有自訂才寫版本 2，升級前先把
-- 版本 1 的主檔另存成 .v1.txt，另存不成就不寫；欄位壞掉整份拒收。
do
    local PATH = "MinidoracatMiniMap/places/Sandbox/Save1_p0.txt"
    local BAK, V1 = PATH:gsub("%.txt$", ".bak.txt"), PATH:gsub("%.txt$", ".v1.txt")
    local OLD = table.concat({ "MMPLACES\t1\t3\t2", "1\t10\t20\tFarm", "2\t30\t40\t", "END\t2" }, "\n")
    local STYLE = { icon = "sym:Odd\t100%", color = "38BDF8", size = 150 }
    local NEW = table.concat({ "MMPLACES\t2\t3\t2", "1\t10\t20\tFarm\tsym:Odd%09100%25\t38BDF8\t150",
        "2\t30\t40\t\t\t\t", "END\t2" }, "\n")
    local function open(files)
        local fs = newFs()
        fs.files = files
        local t = fixture({ fs = fs }); t.player(0)
        return t, fs
    end
    local t, fs = open({ [PATH] = OLD, [BAK] = OLD })
    assert(t.core.placesUpdate(0, 2, nil, {}))
    eq(fs.files[PATH], OLD, "沒有自訂：版本 1 讀進來再寫出去逐位元不變"); eq(fs.files[V1], nil, "沒升級不另存")
    assert(t.core.placesUpdate(0, 1, "Farm", STYLE))
    eq(fs.files[PATH], NEW, "有自訂才寫版本 2"); eq(fs.files[BAK], NEW, "備份同內容")
    eq(fs.files[V1], OLD, "升級前先留版本 1 的主檔")
    local back = fixture({ fs = fs }); back.player(0)
    local p = back.core.placesState(0).places
    eq(p[1].icon, STYLE.icon, "載回圖標"); eq(p[1].color, "38BDF8", "載回顏色"); eq(p[1].size, 150, "載回大小")
    eq(p[1].label, "Farm", "載回名稱"); eq(p[2].icon or p[2].color or p[2].size, nil, "另一筆仍是預設")
    fs.files[V1] = "keep"
    assert(back.core.placesSetHome(0, 1)); assert(back.core.placesUpdate(0, 1, "Barn"))
    eq(back.core.placesState(0).places[1].size, 150, "只改名稱、設為家都不動樣式")
    eq(fs.files[V1], "keep", "已經是版本 2 就不再另存")
    assert(back.core.placesUpdate(0, 1, "Farm", {}))
    eq(fs.files[PATH], (OLD:gsub("\t3\t2\n", "\t3\t1\n", 1):gsub("^MMPLACES\t1\t3\t2", "MMPLACES\t1\t3\t1")),
        "全部清成預設就回到版本 1")
    local again = fs.files[PATH]
    assert(back.core.placesUpdate(0, 1, "Farm", STYLE))
    eq(fs.files[V1], again, "再升級一次就更新那份")

    t, fs = open({ [PATH] = OLD, [BAK] = OLD })
    fs.noOutput = V1
    local ok, why = t.core.placesUpdate(0, 1, "Farm", STYLE)
    eq(ok, false, "版本 1 另存不成就不寫"); eq(why, "failed", "回報存檔失敗")
    eq(fs.files[PATH], OLD, "主檔沒動"); eq(fs.files[BAK], OLD, "備份沒動")
    eq(t.core.placesState(0).places[1].icon, nil, "清單也沒變"); eq(t.core.placesError(0), nil, "收藏照常能用")
    fs.noOutput = nil
    eq((t.core.placesUpdate(0, 1, "Farm", STYLE)), true, "存得下時再存就成功")

    t, fs = open({})
    assert(t.core.placesAdd(0, 1, 2, "New", { size = 200 }))
    eq(fs.files[PATH], "MMPLACES\t2\t2\t\n1\t1\t2\tNew\t\t\t200\nEND\t1", "第一筆就自訂：直接寫版本 2")
    eq(fs.files[V1], nil, "沒有舊檔可留")
    for _, bad in ipairs({ { icon = "house" }, { icon = "ui:" }, { icon = "sym:" .. string.rep("x", 200) },
        { color = "38BDF" }, { color = "38BDFG" }, { size = 49 }, { size = 301 }, { size = 120.5 }, { size = "100" } }) do
        eq(select(2, t.core.placesAdd(0, 1, 1, nil, bad)), "badargs", "壞樣式不收（新增）")
        eq(select(2, t.core.placesUpdate(0, 1, nil, bad)), "badargs", "壞樣式不收（編輯）")
    end
    for _, cols in ipairs({ "\t38BDF\t", "\tGGGGGG\t", "\t\t49", "\t\t301", "\t\t120.5", "\t\tbig", "house\t\t", "foo:bar\t\t",
        "\t", "\t\t\t" }) do
        local text = "MMPLACES\t2\t3\t\n1\t10\t20\tFarm\t" .. cols .. "\n2\t30\t40\tOk\t\t\t\nEND\t2"
        t, fs = open({ [PATH] = text })
        eq(t.core.placesError(0), "damaged", "任何一筆的樣式壞掉就整份拒收: " .. cols)
        eq(t.core.placesState(0).count, 0, "不偷偷留下好的那幾筆"); eq(fs.files[PATH], text, "原檔不動")
    end
end

-- 自訂的畫法：貼圖、顏色、大小；圖不見了或還沒載好先畫預設圖釘，檔裡的 id 留著；裁邊與右鍵命中照每筆的大小
do
    local symbols, icons = {}, { house = "icon:house", pin = "icon:pin" }
    MapSymbolDefinitions = { getInstance = function()
        return { getSymbolById = function(_, id)
            return symbols[id] and { getTexturePath = function() return symbols[id] end }
        end }
    end }
    local function open(fs)
        local t = fixture({ fs = fs }); t.player(0)
        t.core.Skin = { iconTexture = function(key) return icons[key] end }
        return t
    end
    local function draw(t)
        local s = { playerNum = 0, width = 1000, height = 400, glyphs = {},
            mapAPI = { worldToUIX = function(_, x) return x end, worldToUIY = function(_, _, y) return y end } }
        function s:drawRect() end
        function s:drawText() end
        function s:drawTextZoomed() end
        t.core.drawPlaces(s)
        return s, s.glyphs
    end
    local t = open()
    assert(t.core.placesAdd(0, 100, 100, "Plain"))
    assert(t.core.placesAdd(0, 200, 100, "Gone", { icon = "sym:Gone" }))
    assert(t.core.placesAdd(0, 300, 100, "Gas", { icon = "poi:gas", color = "FF0080" }))
    assert(t.core.placesAdd(0, 400, 100, "Late", { icon = "ui:markerStar", size = 200 }))
    assert(t.core.placesSetHome(0, assert(t.core.placesAdd(0, 500, 100, "Home", { color = "0000FF" }))))
    local _, g = draw(t)
    eq(g[1].tex, "icon:pin", "沒自訂＝圖釘"); eq(g[1].g, 0.9, "沒自訂＝原本的黃色")
    eq(g[2].tex, "icon:pin", "符號不見了畫圖釘"); eq(t.core.placesState(0).places[2].icon, "sym:Gone", "id 留著")
    eq(g[3].tex, "media/ui/poi_icons/poi_gas.png", "資源點圖標")
    eq(g[3].r, 1, "自訂顏色 r"); eq(g[3].g, 0, "自訂顏色 g"); eq(g[3].b, 128 / 255, "自訂顏色 b")
    eq(g[4].tex, "icon:pin", "貼圖還沒好先畫圖釘"); eq(g[4].size, 32, "200%＝兩倍邊長")
    eq(g[5].tex, "icon:house", "家只換顏色仍是房子"); eq(g[5].r, 0, "家的自訂顏色"); eq(g[5].b, 1, "家的自訂顏色")
    icons.markerStar = "icon:star"
    _, g = draw(t)
    eq(g[4].tex, "icon:star", "貼圖好了就補上（收藏沒有變動也一樣）")
    symbols.Gone = "media/ui/gone.png"
    _, g = draw(open(t.fs))
    eq(g[2].tex, "media/ui/gone.png", "提供符號的 MOD 裝回來就恢復")

    -- 300%＝48px：命中框 24px 內、離邊界不到 24px 就不畫也點不到；預設大小在同一個位置照畫照點
    local big = open()
    local id = assert(big.core.placesAdd(0, 20, 100, "Edge"))
    local mid = assert(big.core.placesAdd(0, 500, 200, "Big", { size = 300 }))
    local function hit(s, x, y)
        local p = big.core.placeAt(s, x, y)
        return p and p.id
    end
    local s, glyphs = draw(big)
    eq(#glyphs, 2, "都畫得出來"); eq(glyphs[2].size, 48, "300%＝48px"); eq(glyphs[2].x, 476, "放大仍置中")
    eq(hit(s, 523, 177), mid, "放大後的圖示角落點得到"); eq(hit(s, 525, 200), nil, "圖示外點不到")
    eq(hit(s, 20, 100), id, "預設大小靠邊點得到")
    assert(big.core.placesUpdate(0, id, "Edge", { size = 300 }))
    s, glyphs = draw(big)
    eq(#glyphs, 1, "放大後超出邊界就不畫"); eq(hit(s, 20, 100), nil, "沒畫出來的點不到")
    MapSymbolDefinitions = nil
end

-- 編輯視窗的交接（Core.openPlaceEditor 的 spec）：初始樣式＝呼叫端圖標＞「新收藏也用這個樣式」＞內建；
-- 存檔只留和預設不同的欄；開關寫進或清掉 ModOptions 的 PlaceStyle，收藏沒存成就不動它。
do
    local value, saves = "", 0
    PZAPI = { ModOptions = { save = function() saves = saves + 1 end } }
    local t = fixture(); t.player(0)
    local spec, opens
    t.core.openPlaceEditor = function(_, s) spec, opens = s, true; return true end
    local option = { getValue = function() return value end, setValue = function(_, v) value = v end }
    t.core.modOptions = { getOption = function(_, id) return id == "PlaceStyle" and option or nil end }
    local function style(why, icon, color, size)
        eq(spec.style.icon, icon, why .. "：圖標"); eq(spec.style.color, color, why .. "：顏色")
        eq(spec.style.size, size, why .. "：大小")
    end
    t.core.placesPromptAdd(0, 5, 6, "Shop")
    style("內建", "ui:pin", "FFE68C", 100)
    eq(spec.adding, true, "新增"); eq(spec.label, "Shop", "預填名稱"); eq(spec.blank, "5, 6", "留空顯示的字")
    eq(spec.asDefault, false, "沒有記過樣式：開關沒勾")
    t.core.placesPromptAdd(0, 5, 6, nil, "poi:gas")
    style("呼叫端給圖標", "poi:gas", "FFE68C", 100)
    value = "150,38BDF8,ui:skull"
    t.core.placesPromptAdd(0, 5, 6)
    style("記過的樣式", "ui:skull", "38BDF8", 150); eq(spec.asDefault, true, "開關勾著")
    t.core.placesPromptAdd(0, 5, 6, nil, "poi:gas")
    style("呼叫端的圖標蓋過記過的", "poi:gas", "38BDF8", 150); eq(spec.asDefault, false, "和記過的不同：沒勾")
    for _, bad in ipairs({ "junk", "150,38BDF8,skull", "999,38BDF8,ui:skull", "150,38BDF,ui:skull", ",," }) do
        value = bad
        t.core.placesPromptAdd(0, 5, 6)
        style("壞掉的設定當作沒有 " .. bad, "ui:pin", "FFE68C", 100)
    end

    value = ""
    t.core.placesPromptAdd(0, 5, 6)
    eq((spec.save("Mine", { icon = "ui:pin", color = "38BDF8", size = 100 }, true)), true, "存成")
    local p = t.core.placesState(0).places[1]
    eq(p.label, "Mine", "名稱"); eq(p.color, "38BDF8", "自訂的欄"); eq(p.icon or p.size, nil, "等於預設的欄不存")
    eq(value, "100,38BDF8,ui:pin", "記成新收藏的樣式"); eq(saves, 1, "設定存檔一次")
    t.core.placesEdit(0, p.id)
    style("編輯帶目前樣式", "ui:pin", "38BDF8", 100); eq(spec.asDefault, true, "就是記過的那個樣式")
    eq(spec.adding, nil, "編輯"); eq(spec.home, false, "不是家")
    assert(spec.save("Mine", { icon = "ui:lock", color = "FFE68C", size = 100 }))
    eq(value, "100,38BDF8,ui:pin", "沒動開關就不改設定"); eq(saves, 1, "也不重存")
    assert(t.core.placesSetHome(0, p.id))
    t.core.placesEdit(0, p.id)
    eq(spec.home, true, "家"); eq(spec.defaults.icon, "ui:house", "家的預設圖標"); eq(spec.defaults.color, "FFFFFF", "家的預設顏色")
    eq(spec.blank, "UI_MinidoracatMiniMap_PlaceHome", "家留空顯示「家」")
    assert(spec.save(nil, spec.defaults, false))
    p = t.core.placesState(0).places[1]
    eq(p.icon or p.color or p.size or p.label, nil, "家用預設樣式＝不存"); eq(value, "", "關掉開關＝清掉")
    -- 沒存成：設定不動、說明原因
    t.fs.lossy = true
    local ok, why = spec.save("X", { icon = "ui:lock", color = "FFFFFF", size = 100 }, true)
    eq(ok, false, "寫不進去"); eq(why, "failed", "原因"); eq(value, "", "收藏沒存成就不改設定")
    t.fs.lossy = false
    assert(t.core.placesRemove(0, p.id))
    local said = #t.log.messages
    ok, why = spec.save("X", spec.style)
    eq(ok, false, "開著的期間被刪"); eq(why, "gone", "原因"); eq(#t.log.messages, said + 1, "有提示")
    eq(t.core.placesState(0).count, 0, "不寫入")
    -- 已經不在的收藏不開視窗；主檔還沒有 PlaceStyle 這個設定時照樣能存
    opens = nil
    t.core.placesEdit(0, p.id)
    eq(opens, nil, "不在的收藏不開視窗"); eq(#t.log.messages, said + 2, "直接提示")
    t.core.modOptions = { getOption = function() return nil end }
    t.core.placesPromptAdd(0, 5, 6)
    eq((spec.save("Y", spec.style, true)), true, "沒有這個設定也能存")
    -- 退回原版命名框：呼叫端的圖標照樣帶進去
    t.core.openPlaceEditor = function() return false end
    t.core.placesPromptAdd(0, 7, 7, "Gas", "poi:gas")
    t.log.dialogs[1]:press("OK", "Gas")
    eq(t.core.placesState(0).places[2].icon, "poi:gas", "命名框存檔也帶圖標")
    PZAPI = nil
end

-- 清爽模式的收藏（_Clean.lua Core.cleanMask：只有開著的角落小地圖回表，這裡由元件 clean 欄位扮演）：
-- pins 1＝藏一般釘與名稱、2＝只藏名稱、3＝照舊，家永遠照舊；右鍵命中跟著畫出來的走；世界地圖沒有表照舊
do
    local t = fixture(); t.player(0)
    assert(t.core.placesSetHomeAt(0, 500, 50))
    local shop = assert(t.core.placesAdd(0, 100, 50, "Shop"))
    local homeId = t.core.placesState(0).homeId
    t.core.cleanMask = function(s) return s.clean end
    local function surface(clean)
        local s = { playerNum = 0, width = 1000, height = 200, glyphs = {}, texts = {}, clean = clean,
            mapAPI = { worldToUIX = function(_, x) return x end, worldToUIY = function(_, _, y) return y end } }
        function s:drawRect() end
        function s:drawText(txt) self.texts[#self.texts + 1] = txt end
        function s:drawTextZoomed(txt) self.texts[#self.texts + 1] = txt end
        t.core.drawPlaces(s)
        return s
    end
    local function hit(s, x, y)
        local p = t.core.placeAt(s, x, y)
        return p and p.id
    end
    local s1 = surface({ pins = 1 })
    eq(#s1.glyphs, 1, "pins 1：只畫家"); eq(s1.glyphs[1].x, 492, "留下的是家")
    eq(#s1.texts, 1, "pins 1：只剩家的名稱"); eq(s1.texts[1], "UI_MinidoracatMiniMap_PlaceHome", "家的名稱照畫")
    eq(hit(s1, 100, 50), nil, "pins 1：藏起來的收藏沒有右鍵目標")
    eq(hit(s1, 500, 50), homeId, "pins 1：家照樣能點")
    eq(hit(s1, 500, 66), homeId, "pins 1：家的名稱照樣能點")
    local s2 = surface({ pins = 2 })
    eq(#s2.glyphs, 2, "pins 2：圖示都畫"); eq(#s2.texts, 1, "pins 2：只剩家的名稱")
    eq(hit(s2, 100, 50), shop, "pins 2：收藏圖示能點")
    eq(hit(s2, 112, 68), nil, "pins 2：藏起來的名稱不算")
    eq(hit(s2, 500, 66), homeId, "pins 2：家的名稱照樣能點")
    local s3 = surface({ pins = 3, poi = true })
    eq(#s3.glyphs + #s3.texts, 4, "pins 3（只藏其他項目）：照平常")
    local s4 = surface(nil)
    eq(#s4.glyphs + #s4.texts, 4, "清爽關閉：立刻恢復")
    eq(hit(s4, 112, 68), shop, "清爽關閉：名稱命中恢復")
    eq(t.core.placesState(0).count, 2, "清爽模式不動收藏資料")
    ISWorldMap_instance = { playerNum = 0, width = 1000, height = 200, glyphs = {}, texts = {},
        mapAPI = s4.mapAPI, drawRect = s4.drawRect, drawText = s4.drawText, drawTextZoomed = s4.drawTextZoomed }
    t.core.drawPlaces(ISWorldMap_instance)
    eq(#ISWorldMap_instance.glyphs + #ISWorldMap_instance.texts, 4, "世界地圖沒有清爽表：照畫")
    ISWorldMap_instance = nil
end

-- 世界右鍵與物品欄右鍵的假物件：格子、帶 sprite 屬性的物件、容器、物品、車
local function square(x, y, z, car)
    return { getX = function() return x end, getY = function() return y end, getZ = function() return z end,
        getVehicleContainer = function() return car end }
end
local function object(sq, props, container)
    local o = {}
    function o:getSquare() return sq end
    function o:getSprite()
        if not props then return nil end
        return { getProperties = function()
            return { has = function(_, k) return props[k] ~= nil end, get = function(_, k) return props[k] end }
        end }
    end
    function o:getContainer() return container end
    return o
end
local function itemContainer(kind, sq, custom)
    return { getType = function() return kind end, getDisplayType = function() return kind end,
        getCustomName = function() return custom end, getSquare = function() return sq end }
end
local function item(name, opts)
    opts = opts or {}
    local it = { onPlayer = opts.onPlayer }
    function it:getDisplayName() return name end
    function it:getWorldItem() return opts.world end
    function it:getContainer() return opts.container end
    return it
end
local function worldItem(sq, name)
    return { getSquare = function() return sq end, getItem = function() return item(name) end }
end
local function car(name, x, y, z)
    return { name = name, getX = function() return x end, getY = function() return y end,
        getZ = function() return z end }
end
-- 世界右鍵一次：fetchVars 換成這次的內容（同一張表，原版每次 clearFetch 後由 Java 重填），回第一層選單
-- （into 省略＝原版的 player 單例）
local function rightClick(t, worldobjects, fetch, test, into)
    for k in pairs(t.wm.fetch) do t.wm.fetch[k] = nil end
    for k, v in pairs(fetch) do t.wm.fetch[k] = v end
    local m = into or vanillaMenu()
    t.fire("OnFillWorldObjectContextMenu", 0, m, worldobjects, test)
    return m
end
local ADD_HERE = "UI_MinidoracatMiniMap_PlaceAddHere"
-- 「小地圖 ▸」底下那張：本 MOD 在遊戲右鍵的項目都收在這一項裡（2026-11-17 使用者指示），第一層只多這一項
local function mini(m)
    eq(#m.options, 1, "第一層只多一項")
    eq(m.options[1].name, "UI_MinidoracatMiniMap_DockLabel", "第一層那一項是「小地圖」")
    return assert(subOf(m.options[1]), "「小地圖」底下是子選單")
end

-- 世界右鍵「加入地圖收藏...」（2026-11-02 設計稿 minimap-world-fav-1102 作答：先跳命名框、名稱預填）：
-- 預填名稱依序取車＞地上物品＞容器（玩家改的名字＞搜刮視窗標題＞家具名）＞家具；格子取中心點、車取車的
-- 中心；不在地面層的把樓層寫進名稱。沒有格子不列；手把試探只回答有沒有選項。
do
    local t = fixture(); t.player(0)
    local function add(m) return assert(mini(m):find(ADD_HERE), "有加入地圖收藏") end
    local floorSq = square(7, 8, 0)
    local floor = object(floorSq)
    t.wm.car = car("Pickup", 100.25, 200.75, 0.4) -- 斜坡上的車 z 有小數，仍算這一層
    local o = add(rightClick(t, { floor }, { clickedSquare = floorSq, worldItem = worldItem(floorSq, "Axe") }))
    eq(o.a, 100.25, "車取車的中心 x"); eq(o.b, 200.75, "車取車的中心 y"); eq(o.c, "Pickup", "滑鼠下的車優先")
    -- PickVehicle 只比平面範圍：玩家在樓上（z=1）時樓下那台車不算，收藏點到的東西
    t.players[0].z = 1
    local upSq = square(7, 8, 1)
    o = add(rightClick(t, { object(upSq) }, { clickedSquare = upSq, worldItem = worldItem(upSq, "Axe") }))
    eq(o.c, "UI_MinidoracatMiniMap_PlaceFloor|Axe|2F", "樓下的車不算，取樓上的物品")
    t.players[0].z = nil
    -- 手把不看滑鼠，看互動的那幾格上有沒有車
    t.wm.car = car("Ghost", 1, 1, 0)
    t.wm.joypad[1] = true
    o = add(rightClick(t, { floor, object(square(9, 9, 0, car("Van", 50, 60, 0))) }, { clickedSquare = floorSq }))
    eq(o.c, "Van", "手把用面前格子上的車")
    t.wm.car, t.wm.joypad[1] = nil, nil
    -- 地上物品＞容器；座標取物品那一格的中心
    local crateSq = square(20, 30, 1)
    local crate = object(crateSq, { CustomName = "Crate" }, itemContainer("crate", crateSq))
    t.wm.titles.IGUI_ContainerTitle_crate = "CrateTitle"
    o = add(rightClick(t, { crate }, { clickedSquare = crateSq, container = crate,
        worldItem = worldItem(square(5, 6, 0), "Axe") }))
    eq(o.a, 5.5, "格子取中心 x"); eq(o.b, 6.5, "格子取中心 y"); eq(o.c, "Axe", "地上物品優先於容器")
    -- 容器：搜刮視窗的標題；在 2 樓（z=1）把樓層寫進名稱
    o = add(rightClick(t, { crate }, { clickedSquare = crateSq, container = crate }))
    eq(o.a, 20.5, "容器那格中心"); eq(o.c, "UI_MinidoracatMiniMap_PlaceFloor|CrateTitle|2F", "容器標題＋樓層")
    local named = object(crateSq, nil, itemContainer("crate", crateSq, "My stash"))
    o = add(rightClick(t, { named }, { clickedSquare = crateSq, container = named }))
    eq(o.c, "UI_MinidoracatMiniMap_PlaceFloor|My stash|2F", "玩家改過的容器名優先")
    -- 沒有標題翻譯的容器退家具名（GroupName＋CustomName，原版 getMoveableDisplayName）
    t.wm.titles.IGUI_ContainerTitle_crate = nil
    local counterSq = square(3, 4, 0)
    local counter = object(counterSq, { CustomName = "Counter", GroupName = "Wooden" },
        itemContainer("counter", counterSq))
    o = add(rightClick(t, { counter }, { clickedSquare = counterSq, container = counter }))
    eq(o.c, "MV:Wooden Counter", "沒有標題翻譯退家具名")
    -- 一般格子：第一個有名字的家具；地下室寫 B1
    local cellar = square(7, 8, -1)
    o = add(rightClick(t, { object(cellar), object(cellar, { CustomName = "Sofa" }) }, { clickedSquare = cellar }))
    eq(o.c, "UI_MinidoracatMiniMap_PlaceFloor|MV:Sofa|B1", "家具名＋地下樓層")
    -- 手把的 worldobjects 跨好幾格、clickedSquare 是最後一格：座標跟著取名的那個家具
    local sofaSq, lastSq = square(3, 4, 0), square(4, 4, 0)
    o = add(rightClick(t, { object(sofaSq, { CustomName = "Sofa" }), object(lastSq) }, { clickedSquare = lastSq }))
    eq(o.a, 3.5, "座標是家具那格"); eq(o.c, "MV:Sofa", "名稱是同一個家具")
    o = add(rightClick(t, { floor }, { clickedSquare = floorSq }))
    eq(o.c, nil, "沒有可用的名字＝不預填（清單顯示座標）")
    -- 樓上沒有名字時用座標（同 labelOf 沒有名稱時的顯示），樓層才不會不見
    local upFloor = square(7, 8, 1)
    o = add(rightClick(t, { object(upFloor) }, { clickedSquare = upFloor }))
    eq(o.c, "UI_MinidoracatMiniMap_PlaceFloor|7, 8|2F", "樓上空地：座標＋樓層")
    -- 按下去先跳命名框（預填名稱），按確定才寫進收藏
    o = add(rightClick(t, { crate }, { clickedSquare = crateSq, container = crate }))
    o.fn(o.target, o.a, o.b, o.c)
    local box = t.log.dialogs[#t.log.dialogs]
    eq(box.default, "UI_MinidoracatMiniMap_PlaceFloor|MV:Crate|2F", "命名框預填")
    eq(t.core.placesState(0).count, 0, "按確定前不寫入")
    box:press("OK", "Loot room")
    local p = t.core.placesState(0).places[1]
    eq(p.x, 20.5, "收藏 x"); eq(p.y, 30.5, "收藏 y"); eq(p.label, "Loot room", "收藏名稱＝命名框的字")
    eq(lastMessage(t), "UI_MinidoracatMiniMap_PlaceAdded", "加入回饋")
    eq(#rightClick(t, {}, {}).options, 0, "沒有格子、車、物品、容器不列")
    local before = t.wm.tests
    eq(#rightClick(t, { floor }, { clickedSquare = floorSq }, true).options, 0, "手把試探不加選項")
    eq(t.wm.tests, before + 1, "手把試探回報有選項（setTest）")
    rightClick(t, {}, {}, true)
    eq(t.wm.tests, before + 1, "沒有格子時手把試探不回報")
end

-- 旁邊 2 格內有收藏：「小地圖 ▸」裡另列「地圖收藏：名稱 ▸」（最近的那一筆）＝改名／從收藏移除；超過 2 格不列
do
    local t = fixture(); t.player(0)
    local removed = {}
    t.core.navPromptPlaceRemove = function(pn, id) removed[#removed + 1] = pn .. ":" .. id end
    assert(t.core.placesAdd(0, 13.5, 10.5, "Far"))
    local base = assert(t.core.placesAdd(0, 10.5, 10.5, "Base"))
    local sq = square(11, 11, 0) -- 中心 11.5,11.5：離 Base 約 1.4 格、離 Far 約 2.2 格
    local m = mini(rightClick(t, { object(sq) }, { clickedSquare = sq }))
    eq(#m.options, 2, "加入地圖收藏＋旁邊那一筆")
    local parent = m.options[2]
    eq(parent.name, "UI_MinidoracatMiniMap_PlaceMenuOfHere|Base", "父項寫「地圖收藏」與最近那一筆的名稱")
    local sub = assert(subOf(parent), "旁邊那一筆是「小地圖」底下的第二層子選單")
    local rename = assert(sub:find("UI_MinidoracatMiniMap_PlaceRename"), "子選單有改名")
    rename.fn(rename.target, rename.a)
    local box = t.log.dialogs[#t.log.dialogs]
    eq(box.default, "Base", "改名預填這一筆的名稱")
    box:press("OK", "Home base")
    eq(t.core.placeLabel(0, t.core.placesState(0).places[2]), "Home base", "改名寫進這一筆")
    local remove = assert(sub:find("UI_MinidoracatMiniMap_PlaceRemove"), "子選單有移除")
    remove.fn(remove.target, remove.a)
    eq(removed[1], "0:" .. base, "移除交給共用確認框（帶 pn 與這一筆的 id）")
    sq = square(12, 10, 0) -- 中心 12.5,10.5：離 Base 2 格、離 Far 1 格
    eq(mini(rightClick(t, { object(sq) }, { clickedSquare = sq })).options[2].name,
        "UI_MinidoracatMiniMap_PlaceMenuOfHere|Far", "取最近的那一筆")
    sq = square(8, 10, 0) -- 中心 8.5,10.5：離 Base 正好 2 格
    eq(#mini(rightClick(t, { object(sq) }, { clickedSquare = sq })).options, 2, "正好 2 格還算旁邊")
    sq = square(16, 10, 0) -- 中心 16.5,10.5：離 Far 3 格
    eq(#mini(rightClick(t, { object(sq) }, { clickedSquare = sq })).options, 1, "超過 2 格不列")
    -- 資源點建築裡（_ClearedUI.lua clearedWorldMenu 決定列不列）：「資源點：名稱」排在加入地圖收藏之後、旁邊收藏之前
    local asked = 0
    t.core.clearedWorldMenu = function(pn, context, x, y, z)
        asked = asked + 1
        context:addOption("Cleared|" .. pn .. "|" .. x .. "," .. y .. "," .. z)
    end
    sq = square(11, 11, 0)
    local mm = mini(rightClick(t, { object(sq) }, { clickedSquare = sq }))
    eq(#mm.options, 3, "加入地圖收藏＋資源點＋旁邊那一筆")
    eq(mm.options[2].name, "Cleared|0|11.5,11.5,0", "資源點選單收到這位玩家與點到的格子")
    assert(mm.options[3].name:find("PlaceMenuOfHere", 1, true), "旁邊收藏排在資源點之後")
    -- 掛不了子選單的選單（別的 MOD 自己做的選單，不是 player 單例）：項目平鋪在原選單，一項都不少
    local flat = rightClick(t, { object(sq) }, { clickedSquare = sq }, false, menu())
    eq(#flat.options, 4, "平鋪：加入地圖收藏、資源點、改名、移除")
    assert(flat:find(ADD_HERE) and flat:find("UI_MinidoracatMiniMap_PlaceRename")
        and flat:find("UI_MinidoracatMiniMap_PlaceRemove"), "平鋪時項目都在第一層")
    -- 巢狀只認「登記在單例 instanceMap 的那一個實例」：編號相同但不是那個實例（池子重用前的舊子選單）、
    -- 別的 MOD 自己 new 的選單（subOptionNums＝0，ISContextMenu.lua:1156-1157）都照平鋪
    local stale = menu(); stale.player, stale.subOptionNums = 0, 1
    assert(rootMenu.instanceMap[1] and rootMenu.instanceMap[1] ~= stale, "單例的 1 號子選單是別的實例")
    eq(#rightClick(t, { object(sq) }, { clickedSquare = sq }, false, stale).options, 4, "不是登記的那個子選單：平鋪")
    local own = menu(); own.player, own.subOptionNums = 0, 0
    eq(#rightClick(t, { object(sq) }, { clickedSquare = sq }, false, own).options, 4, "別的 MOD 自己 new 的選單：平鋪")
    -- 選項 GameContextMenu 關：不加任何項目、不問資源點；帶 test 觸發時也不經 setTest 回報有項目
    placeOpts.GameContextMenu = false
    asked = 0
    eq(#rightClick(t, { object(sq) }, { clickedSquare = sq }).options, 0, "選項關：世界右鍵不加項目")
    eq(asked, 0, "選項關：不問資源點")
    local before = t.wm.tests
    rightClick(t, { object(sq) }, { clickedSquare = sq }, true)
    eq(t.wm.tests, before, "選項關：手把試探不回報有選項")
    placeOpts.GameContextMenu = nil
    t.core.clearedWorldMenu = nil
end

-- 物品欄右鍵：只列不在自己身上的物品（收在「小地圖 ▸」裡）；地上的取物品那一格、容器裡的交給引擎
-- ItemContainer.getSquare；選項 GameContextMenu 關＝不列
do
    local t = fixture(); t.player(0)
    local function inv(it)
        local m = vanillaMenu()
        t.fire("OnFillInventoryObjectContextMenu", 0, m, { it })
        return #m.options > 0 and mini(m):find(ADD_HERE) or nil
    end
    eq(inv(item("Hammer", { onPlayer = true, container = itemContainer("bag", square(1, 1, 0)) })), nil,
        "自己身上（含背包裡）的物品不列")
    local o = assert(inv(item("Hammer", { world = worldItem(square(20, 30, 0), "Hammer") })), "地上物品有")
    eq(o.a, 20.5, "地上物品那格中心 x"); eq(o.b, 30.5, "中心 y"); eq(o.c, "Hammer", "預填物品名稱")
    o = assert(inv(item("Saw", { container = itemContainer("crate", square(40, 50, 1)) })), "容器裡的有")
    eq(o.a, 40.5, "容器那格中心"); eq(o.c, "UI_MinidoracatMiniMap_PlaceFloor|Saw|2F", "物品名稱＋樓層")
    eq(inv(item("Saw", { container = itemContainer("crate", nil) })), nil, "找不到格子不列")
    eq(inv(item("Saw")), nil, "不在任何容器也不在地上不列")
    placeOpts.GameContextMenu = false
    eq(inv(item("Hammer", { world = worldItem(square(20, 30, 0), "Hammer") })), nil, "選項關：物品欄右鍵不加項目")
    placeOpts.GameContextMenu = nil
end

print("test_places: ok")
