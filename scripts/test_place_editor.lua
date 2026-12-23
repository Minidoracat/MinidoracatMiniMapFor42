-- 收藏編輯視窗回歸：真 _Places.lua＋真 _PlaceEditor.lua 同環境載入，UI 框架與檔案系統用假的。驗行為（存／
-- 不存、交回的樣式、視窗去留、退回原版命名框），不驗版面座標。
-- 用法：lua scripts/test_place_editor.lua [place_editor.lua] [places.lua]
local dir = "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/"
local function readFile(path)
    local f = assert(io.open(path, "rb")); local text = f:read("*a"); f:close(); return text
end
local shared = dir .. "../shared/MinidoracatMiniMap_"
-- 載入順序同遊戲：_PlaceEditor 字母序早於 _Places
local sources = { readFile(shared .. "RoadCodec.lua"), readFile(shared .. "ClearedCodec.lua"),
    readFile(arg[1] or (dir .. "MinidoracatMiniMap_PlaceEditor.lua")),
    readFile(arg[2] or (dir .. "MinidoracatMiniMap_Places.lua")) }
local PATH = "MinidoracatMiniMap/places/Sandbox/Save1_p0.txt"
local K = "UI_MinidoracatMiniMap_Place"
local function eq(a, b, why) assert(a == b, why .. ": " .. tostring(a) .. " != " .. tostring(b)) end

-- 假框架：只有本視窗用到的公開 API。made＝最近一次開窗建出來的控制項（按鈕用標題找）
local function framework(env, log)
    local UI = { API_MAJOR = 1, API_REVISION = 22, CAPABILITIES = {} }
    for _, cap in ipairs({ "window", "opaqueWindow", "controls", "colorPicker", "focus", "scrollPanel", "sliderRow",
        "preview", "tileGrid" }) do UI.CAPABILITIES[cap] = true end
    local made = { buttons = {}, grids = {} }
    local function class(height, init)
        local C = {}
        C.__index = C
        function C.new(opts)
            local o = setmetatable({}, C)
            for k, v in pairs(opts) do o[k] = v end
            o.x, o.y, o.width, o.height, o.visible = o.x or 0, o.y or 0, o.width or 60, o.height or height, true
            if init then init(o) end
            return o
        end
        function C:setX(v) self.x = v end
        function C:setY(v) self.y = v end
        function C:getY() return self.y end
        function C:setWidth(v) self.width = v end
        function C:setHeight(v) self.height = v end
        function C:setVisible(v) self.visible = v == true end
        function C:getIsVisible() return self.visible end
        function C:addChild(el) el.parent = self end
        function C:initialise() end
        return C
    end
    env.ISPanel = { setVisible = function(self, v) self.visible = v == true end }
    local Label = class(10)
    env.ISLabel = { new = function() return Label.new({}) end }
    UI.Window = class(200, function(o)
        o.theme = { colors = { textMuted = { r = 1, g = 1, b = 1 } } }
        for k in pairs(made.buttons) do made.buttons[k] = nil end
        made.grids, made.win = {}, o
    end)
    function UI.Window:addToUIManager() self.inUI = true end
    function UI.Window:removeFromUIManager() self.inUI = false end
    function UI.Window:contentTop() return 30 end
    function UI.Window:bringToTop() log.front = self end
    function UI.Window:close() self:setVisible(false) end
    UI.ScrollPanel = class(100)
    function UI.ScrollPanel:contentWidth() return self.width - 12 end
    function UI.ScrollPanel:setScrollHeight(v) self.scrollHeight = v end
    function UI.ScrollPanel:scrollTo(el) self.revealed = el end
    UI.Preview = class(80, function(o) made.preview = o end)
    function UI.Preview:drawRect() end
    UI.Button = class(20, function(o) made.buttons[o.title] = o end)
    function UI.Button:click() self.onClick(self.target, self) end
    UI.TextField = class(20, function(o) o._entry = {}; made.name = o end)
    function UI.TextField:getText() return self.text end
    function UI.TextField:type(text) self.text = text; self.onChange(self, text) end
    function UI.TextField:enter() self._entry.onCommandEntered(self._entry) end
    function UI.TextField:focus() self.focused = true end
    UI.Tabs = class(20, function(o) made.tabs = o end)
    function UI.Tabs:setSelected(id, silent)
        self.selected = id
        if not silent then self.onSelect(self.target, id, self) end
    end
    UI.TileGrid = class(30, function(o) o.items = {}; made.grids[#made.grids + 1] = o end)
    function UI.TileGrid:setItems(items) self.items = items end
    function UI.TileGrid:getItems() return self.items end
    function UI.TileGrid:setSelectedIndex(i) self.picked = i end
    function UI.TileGrid:scrollToIndex() end
    function UI.TileGrid:setScrollOffset() end
    function UI.TileGrid:pick(field, value)
        for i, item in ipairs(self.items) do
            if item[field] == value then
                self.picked = i
                return self.onPick(self.target, item, i, self)
            end
        end
        error("沒有這一格: " .. tostring(value))
    end
    UI.ColorPicker = class(150, function(o) made.picker = o end)
    function UI.ColorPicker:setColor(c, silent)
        self.c = c
        if not silent then self.onChange(self.target, c, self) end
    end
    UI.SliderRow = class(20, function(o) made.size = o end)
    function UI.SliderRow:setValue(v, silent)
        self.value = v
        if not silent then self.onChange(self.target, v, self) end
    end
    UI.Checkbox = class(20, function(o) made.keep = o end)
    function UI.Checkbox:getChecked() return self.checked end
    function UI.Checkbox:setChecked(v) self.checked = v end
    UI.Focus = {
        onFocus = function(root) log.focus = root end,
        clear = function(root) if log.focus == root then log.focus = nil end end,
        takeJoypad = function(root, pn) log.joypad = { root = root, pn = pn } end,
        releaseJoypad = function(root) if log.joypad and log.joypad.root == root then log.joypad = nil end end,
        close = function(root) root.closing = true end, -- 同框架：等 Esc 放開後的那一幀才隱藏
    }
    return UI, made
end

local function fixture(opts)
    opts = opts or {}
    local log = { messages = {}, dialogs = {}, glyphs = {}, texts = {}, listed = 0 }
    local files, players, joypads = {}, {}, {}
    local screen = opts.screen or { w = 1920, h = 1080, font = 16 }
    local style = { value = "", saves = 0 }
    local core = { ready = true, markerIconSize = function() return 16 end, mapTextZoom = function() return 1 end,
        Skin = { iconTexture = function(key) return "icon:" .. key end },
        adotsDrawGlyph = function(_, tex, _, _, size, r, g, b)
            log.glyphs[#log.glyphs + 1] = { tex = tex, size = size, r = r, g = g, b = b }
        end,
        drawMapText = function(_, text) log.texts[#log.texts + 1] = text end,
        navMessage = function(_, text, good) log.messages[#log.messages + 1] = { text = text, good = good } end,
        modOptions = { getOption = function(_, id)
            return id == "PlaceStyle" and { getValue = function() return style.value end,
                setValue = function(_, v) style.value = v end } or nil
        end } }
    local TextBox = {}
    function TextBox:new(_, _, _, _, title, default, target, onclick)
        local box = { title = title, default = default }
        function box:initialise() end
        function box:addToUIManager() log.dialogs[#log.dialogs + 1] = self end
        function box:press(internal, text)
            onclick(target, { internal = internal, parent = { entry = { getText = function() return text end } } })
        end
        return box
    end
    local ids = { "Star", "Skull", "Mod.Odd,1" }
    local events = setmetatable({}, { __index = function() return { Add = function() end } end })
    local env = setmetatable({ MinidoracatMiniMapCore = core, MinidoracatMiniMapAPI = {}, Events = events,
        print = function() end, isClient = function() return false end,
        getSpecificPlayer = function(pn) return players[pn] end,
        getText = function(key, ...)
            return select("#", ...) == 0 and key or key .. "|" .. table.concat({ ... }, "|")
        end,
        getTexture = function(path) return path end, ISTextBox = TextBox, getJoypadData = function() return nil end,
        JoypadState = { players = joypads },
        PZAPI = { ModOptions = { save = function() style.saves = style.saves + 1 end } },
        MapSymbolDefinitions = { getInstance = function()
            local function def(id)
                return { getId = function() return id end, getTexturePath = function() return "sym/" .. id end }
            end
            return { getSymbolCount = function() return #ids end,
                getSymbolByIndex = function(_, i) log.listed = log.listed + 1; return def(ids[i + 1]) end,
                getSymbolById = function(_, id)
                    for _, known in ipairs(ids) do if known == id then return def(id) end end
                end }
        end },
        UIFont = { Small = "Small", Medium = "Medium" },
        getTextManager = function()
            return { getFontHeight = function() return screen.font end, MeasureStringX = function(_, _, s) return #s * 5 end }
        end,
        getPlayerScreenLeft = function(pn) return pn * screen.w end, getPlayerScreenTop = function() return 0 end,
        getPlayerScreenWidth = function() return screen.w end, getPlayerScreenHeight = function() return screen.h end,
        getWorld = function()
            return { getGameMode = function() return "Sandbox" end, getWorld = function() return "Save1" end }
        end,
        getMyDocumentFolder = function() return "test-cache" end,
        fileExists = function(path)
            return files[path:match("^test%-cache/mod_storage/minidoracatminimapfor42/(.+)$")] ~= nil
        end,
        cacheFileExists = function(path) return files[path] ~= nil end,
        getFileReader = function(path)
            if not files[path] then return nil end
            local nextLine = (files[path] .. "\n"):gmatch("(.-)\n")
            return { readLine = function() return (nextLine()) end, close = function() end } -- 檔尾＝一個 nil
        end,
        getFileInput = function(path)
            local text, pos = files[path], 0
            return text and { close = function() end, available = function() return #text - pos end,
                readUnsignedByte = function() pos = pos + 1; return text:byte(pos) end }
        end,
        getFileOutput = function(path)
            files[path] = ""
            return { close = function() end, writeBytes = function(_, s) files[path] = s end }
        end,
        getFileWriter = function(path)
            local buf = {}
            return { write = function(_, s) buf[#buf + 1] = s end,
                close = function() files[path] = log.diskFull and "" or table.concat(buf) end }
        end,
    }, { __index = _G })
    local UI, made = framework(env, log)
    env.MinidoracatUI = { v1 = UI }
    for i, source in ipairs(sources) do assert(load(source, "module" .. i, "t", env))() end
    local function player(pn)
        local md = {}
        players[pn] = { getModData = function() return md end, isDead = function(self) return self.dead == true end }
        return players[pn]
    end
    player(0)
    return { core = core, UI = UI, made = made, log = log, files = files, player = player, style = style, env = env,
        joypads = joypads, places = function() return core.placesState(0).places end,
        count = function() return core.placesState(0).count end,
        button = function(key) return assert(made.buttons[K .. key], "有按鈕 " .. key) end,
        icons = function() return made.grids[1] end, swatches = function() return made.grids[2] end,
        -- 預覽框畫一次，回圖示與名稱
        preview = function()
            log.glyphs, log.texts = {}, {}
            made.preview.draw(made.preview, 0, 0, made.preview.width, made.preview.height)
            return log.glyphs[1], log.texts[1]
        end,
        lastMessage = function() local m = log.messages[#log.messages]; return m and m.text end }
end
local function closed(t, win, why)
    eq(win:getIsVisible(), false, why .. "：關窗"); eq(win.inUI, false, why .. "：離開畫面")
    eq(t.log.focus, nil, why .. "：放掉鍵盤焦點")
end

local function escape(win)
    eq(win:onEscape(), true, "Esc 已處理")
    eq(win:getIsVisible(), true, "放開 Esc 前不關：放開鍵才不會落到後面的世界地圖")
    if win.closing then win:setVisible(false) end
end

-- 新增：開窗就能打字，按 Enter 就存檔關窗；沒動樣式＝存成預設（檔案仍是版本 1）
do
    local t = fixture()
    t.core.placesPromptAdd(0, 5, 6, "Shop")
    local win = t.made.win
    eq(win.title, K .. "EditorAdd", "新增的標題"); eq(t.log.front, win, "疊在世界地圖上面")
    eq(t.made.name.text, "Shop", "預填名稱"); eq(t.made.name.focused, true, "名稱欄直接有焦點")
    eq(t.made.name.placeholder, K .. "NameBlank|5, 6", "說明留空會顯示什麼")
    t.made.name:type("Mall")
    eq(t.count(), 0, "按 Enter 前不寫入")
    t.made.name:enter()
    eq(t.places()[1].label, "Mall", "Enter 存檔"); eq(t.lastMessage(), K .. "Added", "加入回饋")
    closed(t, win, "存檔後")
    assert(t.files[PATH]:find("^MMPLACES\t1\t"), "沒自訂的收藏檔仍是版本 1")
end

-- Esc、取消、右上角關閉都不寫入；Esc 由這個視窗吃掉（不會連世界地圖一起關）
do
    local t = fixture()
    for name, leave in pairs({ esc = escape,
        cancel = function() t.button("Cancel"):click() end, x = function(win) win:close() end }) do
        t.core.placesPromptAdd(0, 5, 6)
        t.made.name:type("Nope")
        t.icons():pick("icon", "ui:skull")
        leave(t.made.win)
        closed(t, t.made.win, name)
        eq(t.count(), 0, name .. "：不寫入"); eq(#t.log.messages, 0, name .. "：不出聲")
    end
end

-- 圖標、顏色、大小、名稱：改什麼預覽立刻跟著變，按儲存寫進這一筆
do
    local t = fixture()
    local id = assert(t.core.placesAdd(0, 5, 6, "Shop"))
    t.core.placesEdit(0, id)
    eq(t.made.win.title, K .. "EditorEdit", "編輯的標題")
    eq(t.made.tabs.selected, "ui", "開在目前圖標那一頁"); eq(#t.icons().items, 24, "常用 24 個")
    eq(t.icons().items[t.icons().picked].icon, "ui:pin", "目前的圖標標出來")
    local g, text = t.preview()
    eq(g.tex, "icon:pin", "預覽目前圖標"); eq(g.size, 16, "預覽目前大小"); eq(text, "Shop", "預覽目前名稱")
    t.made.tabs:setSelected("poi")
    eq(#t.icons().items, 22, "資源點 22 個"); eq(t.icons().picked, nil, "目前的圖標不在這頁")
    t.icons():pick("icon", "poi:gas")
    t.swatches():pick("hex", "38BDF8")
    t.made.size:setValue(150)
    t.made.name:type("  ")
    g, text = t.preview()
    eq(g.tex, "media/ui/poi_icons/poi_gas.png", "預覽換圖標"); eq(g.r, 0x38 / 255, "預覽換顏色")
    eq(g.size, 24, "預覽換大小"); eq(text, "5, 6", "名稱留空顯示座標")
    eq(t.made.size.format(150), "150% (24 px)", "大小寫百分比與實際 px")
    -- 自訂顏色：平常收著，按了才展開；不在色票裡就不標色票
    eq(t.made.picker:getIsVisible(), false, "顏色選擇器先收著")
    t.button("ColorCustom"):click()
    eq(t.made.picker:getIsVisible(), true, "按「自訂」展開"); eq(t.made.picker.parent.revealed, t.made.picker, "捲到看得見")
    t.made.picker:setColor({ r = 1, g = 0, b = 128 / 255 })
    eq(t.swatches().picked, nil, "自訂顏色不在色票裡")
    t.button("Save"):click()
    local p = t.places()[1]
    eq(p.icon, "poi:gas", "存圖標"); eq(p.color, "FF0080", "存顏色"); eq(p.size, 150, "存大小"); eq(p.label, nil, "存空白名稱")
    closed(t, t.made.win, "儲存後")
    t.core.placesEdit(0, id)
    eq(t.made.tabs.selected, "poi", "再開就在資源點那頁"); eq(t.made.size.value, 150, "帶回大小")
end

-- 地圖標記那頁：開到才列、同一個視窗只列一次；其他 MOD 的符號（id 帶逗號）也能選、能記成新收藏的樣式
do
    local t = fixture()
    t.core.placesPromptAdd(0, 5, 6)
    eq(t.log.listed, 0, "沒開到那頁不列符號")
    t.made.tabs:setSelected("sym"); t.made.tabs:setSelected("ui"); t.made.tabs:setSelected("sym")
    eq(#t.icons().items, 3, "列出全部符號"); eq(t.log.listed, 3, "只列一次")
    t.icons():pick("icon", "sym:Mod.Odd,1")
    t.made.keep:setChecked(true)
    t.button("Save"):click()
    eq(t.places()[1].icon, "sym:Mod.Odd,1", "存符號 id")
    t.core.placesEdit(0, t.places()[1].id)
    eq(t.made.tabs.selected, "sym", "開在地圖標記那頁"); eq(t.icons().picked, 3, "標出目前的符號")
    t.core.placesPromptAdd(0, 7, 8)
    eq(t.preview().tex, "sym/Mod.Odd,1", "新收藏用同一個符號")
end

-- 恢復預設只換圖標、顏色、大小；名稱與開關不動，按儲存前也不寫
do
    local t = fixture()
    local id = assert(t.core.placesAdd(0, 5, 6, "Base", { icon = "poi:gas", color = "FF0080", size = 200 }))
    assert(t.core.placesSetHome(0, id))
    t.core.placesEdit(0, id)
    t.made.name:type("Fort"); t.made.keep:setChecked(true)
    t.button("Reset"):click()
    local g, text = t.preview()
    eq(g.tex, "icon:house", "家恢復成房子"); eq(g.g, 1, "家恢復成白色"); eq(g.size, 16, "恢復 100%")
    eq(text, "Fort", "名稱不動"); eq(t.made.keep.checked, true, "開關不動")
    eq(t.made.tabs.selected, "ui", "切回那一頁"); eq(t.made.size.value, 100, "滑桿跟著回去")
    eq(t.places()[1].icon, "poi:gas", "還沒寫入")
    t.button("Save"):click()
    local p = t.places()[1]
    eq(p.icon or p.color or p.size, nil, "存成預設"); eq(p.label, "Fort", "名稱照存")
    -- 再改一次又恢復：恢復出來的那份不會被後面的操作改掉
    t.core.placesEdit(0, id)
    t.button("Reset"):click(); t.icons():pick("icon", "ui:skull"); t.button("Reset"):click()
    eq(t.preview().tex, "icon:house", "第二次恢復仍是房子")
end

-- 「新收藏也用這個樣式」：勾了並儲存才記；之後新增就帶它。編輯樣式不同的收藏不誤清；取消勾選並儲存＝清掉
do
    local t = fixture()
    t.core.placesPromptAdd(0, 5, 6)
    eq(t.made.keep.checked, false, "沒記過就沒勾")
    t.icons():pick("icon", "ui:skull"); t.made.keep:setChecked(true)
    t.button("Cancel"):click()
    eq(t.style.value, "", "取消就不記")
    t.core.placesPromptAdd(0, 5, 6)
    t.icons():pick("icon", "ui:skull"); t.made.keep:setChecked(true)
    t.made.name:enter()
    eq(t.style.value, "100,FFE68C,ui:skull", "記下樣式")
    local plain = assert(t.core.placesAdd(0, 9, 9, "Plain"))
    t.core.placesEdit(0, plain)
    eq(t.made.keep.checked, false, "樣式不同的收藏沒勾")
    t.made.name:enter()
    eq(t.style.value, "100,FFE68C,ui:skull", "編輯別的收藏不誤清")
    t.core.placesPromptAdd(0, 7, 8)
    eq(t.preview().tex, "icon:skull", "新收藏帶記下的樣式"); eq(t.made.keep.checked, true, "開關勾著")
    t.made.keep:setChecked(false)
    t.made.name:enter()
    eq(t.style.value, "", "取消勾選並儲存＝清掉"); eq(t.places()[3].icon, "ui:skull", "這一筆照存")
end

-- 開著的期間收藏被刪、角色死亡或換人：不寫入、說明原因、關窗
do
    for why, happen in pairs({
        removed = function(t, id) assert(t.core.placesRemove(0, id)) end,
        dead = function(t) t.env.getSpecificPlayer(0).dead = true end,
        respawned = function(t) t.player(0) end,
    }) do
        local t = fixture()
        local id = assert(t.core.placesAdd(0, 5, 6, "Shop"))
        t.core.placesEdit(0, id)
        t.made.name:type("Hijack"); t.icons():pick("icon", "ui:skull")
        happen(t, id)
        local before = t.files[PATH]
        t.made.name:enter()
        eq(t.files[PATH], before, why .. "：檔案不變"); eq(#t.log.messages, 1, why .. "：有提示")
        closed(t, t.made.win, why)
    end
end

-- 磁碟寫不進去：視窗與打好的字都留著，能寫了再按一次就好
do
    local t = fixture()
    t.core.placesPromptAdd(0, 5, 6)
    t.made.name:type("Keep me")
    t.log.diskFull = true
    t.button("Save"):click()
    eq(t.made.win:getIsVisible(), true, "存檔失敗不關窗"); eq(t.made.name.text, "Keep me", "字還在")
    eq(#t.log.messages, 1, "說明失敗")
    t.log.diskFull = nil
    t.button("Save"):click()
    eq(t.places()[1].label, "Keep me", "再按一次就存成"); closed(t, t.made.win, "存成後")
end

-- 同一位玩家只開一個（舊的不存）；另一位玩家的不受影響。手把玩家由框架接焦點、不搶進輸入框，關窗還回去
do
    local t = fixture()
    t.player(1)
    t.core.placesPromptAdd(0, 1, 1, "First")
    local first = t.made.win
    t.joypads[2] = {}
    t.core.placesPromptAdd(1, 2, 2, "Other")
    local other = t.made.win
    eq(t.log.joypad.root, other, "手把交給這個視窗"); eq(t.log.joypad.pn, 1, "交給開窗的玩家")
    eq(t.made.name.focused, nil, "手把玩家不聚焦輸入框")
    assert(other.x >= 1920, "開在那位玩家的半邊")
    eq(first:getIsVisible(), true, "另一位玩家的視窗不受影響")
    t.core.placesPromptAdd(0, 3, 3, "Second")
    eq(first:getIsVisible(), false, "同一位玩家的舊視窗關掉"); eq(first.inUI, false, "舊視窗離開畫面")
    eq(t.core.placeEditorWindow(0), t.made.win, "只剩新的"); eq(t.count(), 0, "舊的不存")
    escape(other)
    eq(t.log.joypad, nil, "關窗還回手把"); eq(t.core.placeEditorWindow(1), nil, "收乾淨")
end

-- 小畫面、大字：展開自訂顏色後視窗仍在畫面內，底部三顆按鈕都在視窗裡，放不下的內容改用捲的
do
    local t = fixture({ screen = { w = 640, h = 480, font = 34 } })
    t.core.placesPromptAdd(0, 5, 6)
    for pass = 1, 2 do
        local win = t.made.win
        assert(win.y >= 0 and win.y + win.height <= 480 and win.width <= 640, "視窗在畫面內 " .. pass)
        for _, key in ipairs({ "Reset", "Cancel", "Save" }) do
            local b = t.button(key)
            assert(b.x >= 0 and b.x + b.width <= win.width and b.y + b.height <= win.height, key .. " 看得到 " .. pass)
        end
        local scroll = t.made.name.parent
        assert(scroll.scrollHeight > scroll.height, "內容可捲 " .. pass)
        local gap = t.button("Save").y - scroll.y - scroll.height
        assert(gap >= 0 and gap <= 20, "內容區接到按鈕上緣，不重疊 " .. pass)
        t.button("ColorCustom"):click()
    end
end

-- 框架缺席、版本太舊、少一項能力：退回原版命名框，只改名稱、樣式留著
do
    for why, break_ in pairs({
        missing = function(t) t.env.MinidoracatUI = nil end,
        old = function(t) t.UI.API_REVISION = 21 end,
        nogrid = function(t) t.UI.CAPABILITIES.tileGrid = nil end,
    }) do
        local t = fixture()
        break_(t)
        local id = assert(t.core.placesAdd(0, 5, 6, "Shop", { icon = "ui:skull", size = 200 }))
        t.core.placesEdit(0, id)
        eq(#t.log.dialogs, 1, why .. "：開原版命名框"); eq(t.log.dialogs[1].default, "Shop", why .. "：預填名稱")
        t.log.dialogs[1]:press("OK", "Mall")
        local p = t.places()[1]
        eq(p.label, "Mall", why .. "：改名"); eq(p.icon, "ui:skull", why .. "：圖標留著"); eq(p.size, 200, why .. "：大小留著")
        t.core.placesPromptAdd(0, 7, 8)
        t.log.dialogs[2]:press("CANCEL", "X")
        eq(t.count(), 1, why .. "：取消不寫入")
    end
end

print("test_place_editor: ok")
