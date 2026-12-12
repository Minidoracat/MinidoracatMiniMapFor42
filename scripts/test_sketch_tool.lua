-- 手繪工具（client/MinidoracatMiniMap_SketchTool.lua）離線回歸：原版工具基底照 ISWorldMapSymbols.lua:11-88 的
-- 語意換成假件，地圖投影用固定比例。守的是玩家碰得到的行為：按下回 true（地圖不平移）、拖曳每 2 px 取一點、
-- Shift 與直線模式只存 2 點、右鍵拖曳平移、右鍵點一下＝復原、Backspace／Shift+Backspace、沒有筆拒畫、
-- 各色是否可選和原版寫法一致、沒有橡皮擦不能擦、拖曳擦除合成一步、手把 A 下筆／停筆、X 只在本工具作用中才攔、
-- deactivate 把畫到一半的那筆存起來並寫檔、復原最多 50 步、清除全部可復原、500 點自動接成下一筆。
-- 用法：lua scripts/test_sketch_tool.lua
local H = dofile("scripts/sketch_harness.lua")
local Core = H.boot({ tool = true })
local SK, ST, check = H.SK, Core.SketchTool, H.check
local C = MinidoracatMiniMapSketchCodec
local player = H.player("alice", 0)
H.players[0] = player
H.fire("OnCreatePlayer", 0)
local slot = H.loadSlot(0)
-- 假 getText 回翻譯鍵本身（字很長），地圖要夠寬工具列才排得成一列；TB11 另測窄地圖
local map = H.worldMap({ S = 4, cx = 1000, cy = 1000, zoom = 16.6, w = 8000 })
local sym = map.symbolsUI
local P0 = "MinidoracatMiniMap/sketch/Sandbox/w1_p0.txt"

local function at(wx, wy) return (wx - map.mapAPI.cx) * 4 + map.width / 2, (wy - map.mapAPI.cy) * 4 + map.height / 2 end
local function down(t, wx, wy)
    map.mouse.x, map.mouse.y = at(wx, wy)
    return t:onMouseDown(map.mouse.x, map.mouse.y)
end
local function move(t, wx, wy)
    map.mouse.x, map.mouse.y = at(wx, wy)
    return t:onMouseMove(0, 0)
end
local function up(t) return t:onMouseUp(map.mouse.x, map.mouse.y) end
local function last() return slot.store.strokes[slot.store.count] end

check(Core.sketchToolStart(0) == true, "T0 筆鈕開工具")
local tool = Core.sketchToolOf(map)
check(tool ~= nil and tool.bar ~= nil and tool.bar.parent == map, "T1 工具開著、工具列掛在地圖上")

-- 沒有筆：按下回 true（地圖不平移）但不畫，提示要筆
H.messages = {}
check(down(tool, 1000, 1000) == true, "N1 按下回 true，地圖不平移")
move(tool, 1010, 1000)
up(tool)
check(slot.store.count == 0 and H.messages[1] == "UI_MinidoracatMiniMap_SketchNeedPen", "N2 沒有筆或鉛筆拒畫並提示")

-- 有黑筆與紅筆：各色是否可選與原版一致；選了沒有的色不換
player.items = { Pen = true, RedPen = true }
local inv = tool:refreshInv()
check(inv.canWrite and inv.have[1] and not inv.have[2] and inv.have[3] and not inv.have[4] and not inv.have[5],
    "I1 身上有的筆才可選（黑、紅）")
tool:setColor(4)
check(tool.prefs.c == 1, "I2 沒有藍筆選不了")
tool:setColor(3)
check(tool.prefs.c == 3, "I3 紅筆可選")
player.items = { Pen = true }
tool:refreshInv()
check(tool.prefs.c == 1, "I4 紅筆不見了：自動換回第一個有的色（同原版 checkInventory）")
player.items = { Pen = true, RedPen = true }
tool:refreshInv()

-- 自由畫：每 2 px 取一點；停筆存一筆、縮放四捨五入
down(tool, 1000, 1000)
move(tool, 1000.2, 1000) -- 0.8 px：不取
check(tool.cur.np == 1, "D1 不到 2 px 不取點")
move(tool, 1001, 1000.5)
move(tool, 1002, 1002)
move(tool, 1004, 1001)
up(tool)
local s = last()
check(slot.store.count == 1 and s.np == 4 and s.z == 17 and s.c == 1 and s.w == 2, "D2 停筆存一筆（4 點、縮放 17）")
check(#tool.undoStack == 1, "D3 記一步")

-- Shift 只存起點與終點；直線模式同
H.shift = true
down(tool, 1000, 1010)
move(tool, 1003, 1012)
move(tool, 1006, 1010)
up(tool)
H.shift = false
check(last().np == 2 and last().pts[3] == 1006, "S1 按住 Shift 只存 2 點")
tool:setMode("line")
down(tool, 1000, 1020)
move(tool, 1005, 1025)
move(tool, 1010, 1020)
up(tool)
check(last().np == 2 and last().pts[3] == 1010 and last().pts[4] == 1020, "S2 直線模式只存 2 點")
tool:setMode("pen")

-- 右鍵拖曳＝平移（照原版公式 centerOn），不復原；右鍵點一下＝復原
local n0 = slot.store.count
H.rightDown = true
map.mouse.x, map.mouse.y = 400, 300
check(tool:onRightMouseDown(400, 300) == true, "R1 右鍵按下回 true")
map.mouse.x = 440
tool:onMouseMove(40, 0)
check(math.abs(map.mapAPI.cx - 990) < 1e-6, "R2 右鍵拖曳把地圖往左移 10 格")
H.rightDown = false
tool:onRightMouseUp(440, 300)
check(slot.store.count == n0, "R3 拖曳後放開不復原")
map.mapAPI.cx = 1000
tool:onRightMouseDown(400, 300)
tool:onRightMouseUp(400, 300)
check(slot.store.count == n0 - 1 and #tool.redoStack == 1, "R4 右鍵點一下＝復原")

-- Backspace 復原、Shift+Backspace 重做；isKeyConsumed 吃 Backspace
check(tool:isKeyConsumed(Keyboard.KEY_BACK) == true and tool:isKeyConsumed(Keyboard.KEY_RETURN) == false, "K1 只吃 Backspace")
H.shift = true
tool:onKeyRelease(Keyboard.KEY_BACK)
H.shift = false
check(slot.store.count == n0, "K2 Shift+Backspace 重做")
tool:onKeyRelease(Keyboard.KEY_BACK)
check(slot.store.count == n0 - 1, "K3 Backspace 復原")
tool:onKeyRelease(Keyboard.KEY_BACK)
tool:onKeyRelease(Keyboard.KEY_BACK)
check(slot.store.count == 0 and #tool.undoStack == 0, "K4 一路復原到空")
tool:onKeyRelease(Keyboard.KEY_BACK)
check(slot.store.count == 0, "K5 沒有可復原的不出錯")
H.shift = true
for _ = 1, 3 do tool:onKeyRelease(Keyboard.KEY_BACK) end
H.shift = false
check(slot.store.count == 3, "K6 一路重做回來")

-- 橡皮擦：沒有就不能擦；拖曳擦除合成一步、復原一次全部回來
tool:setMode("erase")
H.messages = {}
down(tool, 1002, 1002)
up(tool)
check(slot.store.count == 3 and H.messages[1] == "Tooltip_Map_CantErase", "E1 沒有橡皮擦不能擦")
player.items["Base.Eraser"] = true
local before = slot.store.count
down(tool, 1005, 1020) -- 直線（1000..1010, 1020）的中間
move(tool, 1003, 1010)
move(tool, 1001, 1001)
up(tool)
check(slot.store.count ~= before and #tool.undoStack == 4, "E2 拖曳擦除合成一步")
tool:undo()
check(slot.store.count == before and last().np == 2, "E3 復原一次全部回來")
tool:setMode("pen")

-- 手把：A 下筆，準星跟著地圖移動取點；再按 A 停筆
local n1 = slot.store.count
map.mapAPI.cx, map.mapAPI.cy = 1100, 1100
tool:onJoypadDownInMap(Joypad.AButton)
check(tool.padDown == true and tool:getJoypadAButtonText() == "UI_MinidoracatMiniMap_SketchPadUp", "J1 A 下筆")
for k = 1, 5 do
    map.mapAPI.cx = 1100 + k
    tool:render()
end
check(tool:onMouseUp(0, 0) == false and tool.cur.np == 6, "J2 搖桿捲動時在準星取點（滑鼠放開不停筆）")
tool:onJoypadDownInMap(Joypad.AButton)
check(not tool.padDown and slot.store.count == n1 + 1 and last().pts[1] == 1100, "J3 再按 A 停筆存一筆")

-- 手把 X：只在手繪工具作用中攔，其他情況照原版
do
    local src = H.read(H.LUA .. "client/MinidoracatMiniMap_WorldMapNav.lua")
    local snippet = assert(src:match("(if ISWorldMap and ISWorldMap.onJoypadDown then.-\nend)\n%-%- test:wm%-prerender:end"))
    local vanilla = {}
    ISWorldMap = { onJoypadDown = function(self, b) vanilla[#vanilla + 1] = b end }
    assert(load(snippet, "=joypad-x", "t", setmetatable({ Core = Core }, { __index = _G })))()
    H.menus = {}
    ISWorldMap.onJoypadDown(map, Joypad.XButton, { player = 0 })
    check(#vanilla == 0 and #H.menus == 1, "X1 手繪中 X 開手繪選單、不走原版")
    ISWorldMap.onJoypadDown(map, Joypad.AButton, { player = 0 })
    check(#vanilla == 1, "X2 其他鍵照原版")
    local items = H.menus[1].options
    local hasBlue
    for _, o in ipairs(items) do
        if o.a == "color" and o.b == 4 then hasBlue = o.notAvailable end
    end
    check(#items == 3 + 5 + 3 + 4 and hasBlue == true, "X3 選單：模式、五色（藍灰）、粗細、復原重做清除離開")
    sym:setCurrentTool(nil)
    ISWorldMap.onJoypadDown(map, Joypad.XButton, { player = 0 })
    check(#vanilla == 2, "X4 工具沒開時 X 照原版")
    Core.sketchToolStart(0)
    tool = Core.sketchToolOf(map)
end

-- deactivate：畫到一半的那筆存起來，並立刻寫檔
H.writes = {}
local n2 = slot.store.count
down(tool, 1000, 1030)
move(tool, 1005, 1030)
sym:setCurrentTool(nil)
check(slot.store.count == n2 + 1 and #H.writes == 2 and H.writes[2] == P0, "Q1 關工具存下畫到一半的那筆並寫檔")
check(tool.bar == nil, "Q2 工具列拿掉")

-- 再開一次：復原堆疊是新的；最多 50 步；清除全部可復原
Core.sketchToolStart(0)
tool = Core.sketchToolOf(map)
check(#tool.undoStack == 0, "U1 每次開工具一份復原堆疊")
for k = 1, 55 do
    down(tool, 1200 + k, 1200)
    up(tool)
end
check(#tool.undoStack == ST.UNDO_MAX, "U2 復原最多 50 步")
local total = slot.store.count
-- 清除全部也是擦：沒有橡皮擦就拒（工具列與手把選單同一個判定；復原、重做不用物品）
player.items["Base.Eraser"] = nil
H.messages = {}
check(tool:clearAll() == false and slot.store.count == total and H.messages[1] == "Tooltip_Map_CantErase",
    "U3a 沒有橡皮擦不能清除全部")
local clearItem
for _, it in ipairs(ST.menuItems(tool)) do if it.op == "clear" then clearItem = it end end
tool.bar:prerender()
check(clearItem and clearItem.off ~= nil and tool.bar.btns.clear.enable == false, "U3b 手把選單與工具列的清除全部都灰掉")
player.items["Base.Eraser"] = true
H.messages, H.messageGoods = {}, {}
check(tool:clearAll() == true and slot.store.count == 0, "U3 清除全部")
check(#H.messages == 1 and H.messages[1] == "UI_MinidoracatMiniMap_SketchCleared" and H.messageGoods[1] == true,
    "U3c 清除全部後送出可按復原的完成回饋")
H.messages = {}
check(tool:clearAll() == false and #H.messages == 0, "U3d 已無筆時清除全部不送回饋")
tool:undo()
check(slot.store.count == total, "U4 清除全部也能復原")

-- 工具列：單列排法、換模式選中色、五支筆名稱與鎖頭（有／無框架）、不呼叫 setEnable、紅色清除全部、單行裝置說明、多人分享下拉
do
    local bar, b = tool.bar, tool.bar.btns
    local function pre() bar:prerender() end
    player.items = { Pen = true, RedPen = true, ["Base.Eraser"] = true }
    tool:refreshInv()
    H.setEnableCalls = 0
    tool:setMode("pen")
    pre()
    tool:setMode("erase")
    pre()
    tool:setMode("line")
    pre()
    local on = b.mode.line.backgroundColor
    check(on == ST.COLORS.ON_BG and b.mode.line.selected == true
        and b.mode.pen.backgroundColor == ST.COLORS.OFF_BG and b.mode.pen.selected == false,
        "TB1 換模式後只有目前模式是選中色")
    local blue = b.color[4].backgroundColor
    check(b.color[4].enable == false and b.color[4].locked == true and blue.b > 0.4 and blue.a < 1,
        "TB2 沒有藍筆：藍色鈕停用、帶鎖頭標記且降飽和看得出是藍色")
    check(b.color[3].enable == true and b.color[3].locked == false
        and b.color[3].backgroundColor.r > 0.6 and b.color[3].backgroundColor.a == 1,
        "TB3 有紅筆：紅色鈕原色可按、無鎖頭")
    check(b.undo.enable == (#tool.undoStack > 0) and b.redo.enable == (#tool.redoStack > 0) and b.redo.enable == true,
        "TB4 復原／重做依堆疊啟用")

    -- TB5：所有鈕同一個 y，且單列順序為 模式 → 五色（帶 SketchColor1..5 名稱）→ 細中粗 → 復原／重做 → 清除全部 → 離開
    local seq = {
        b.mode.pen, b.mode.line, b.mode.erase,
        b.color[1], b.color[2], b.color[3], b.color[4], b.color[5],
        b.width[1], b.width[2], b.width[3],
        b.undo, b.redo, b.clear, b.exit,
    }
    local y0, sameY, monoX = seq[1].y, true, true
    for i = 2, #seq do
        if seq[i].y ~= y0 then sameY = false end
        if seq[i].x <= seq[i - 1].x then monoX = false end
    end
    local namesOk = true
    for i = 1, 5 do
        if b.color[i].penName ~= "UI_MinidoracatMiniMap_SketchColor" .. i then namesOk = false end
    end
    check(sameY and monoX and b.share == nil, "TB5 單機工具列所有鈕同一個 y 且由左至右依序排成一列")
    check(namesOk, "TB5b 五支筆名字使用既有鍵 SketchColor1..5")

    -- TB6：鎖頭貼圖（框架在取 UI.Icons lock 貼圖並繪製；框架不在只降飽和＋停用不繪製貼圖）
    local fakeLock, fakeCheck = { tag = "lock" }, { tag = "check" }
    MinidoracatUI = { v1 = { Icons = { get = function(name)
        if name == "lock" then return fakeLock elseif name == "check" then return fakeCheck end
        return nil
    end } } }
    tool:setColor(3)
    pre()
    b.color[4].drawnTextures = {}
    b.color[4]:render()
    b.color[3].drawnTextures = {}
    b.color[3]:render()
    check(b.color[4].enable == false and b.color[4].locked == true and b.color[4].lockTex == fakeLock
        and #b.color[4].drawnTextures == 1 and b.color[4].drawnTextures[1].tex == fakeLock,
        "TB6a 框架在時沒有的筆帶 UI.Icons lock 貼圖並畫出鎖頭")
    check(b.color[3].enable == true and b.color[3].locked == false and b.color[3].lockTex == nil
        and #b.color[3].drawnTextures == 1 and b.color[3].drawnTextures[1].tex == fakeCheck,
        "TB6b 框架在時選中的筆無鎖頭並畫出勾號")
    MinidoracatUI = nil
    pre()
    b.color[4].drawnTextures = {}
    b.color[4]:render()
    local c4 = Core.Sketch.COLORS[4]
    local satFull = math.max(c4.r, c4.g, c4.b) - math.min(c4.r, c4.g, c4.b)
    local d4 = b.color[4].backgroundColor
    local satDim = math.max(d4.r, d4.g, d4.b) - math.min(d4.r, d4.g, d4.b)
    check(b.color[4].enable == false and b.color[4].locked == true and b.color[4].lockTex == nil
        and #b.color[4].drawnTextures == 0 and satDim < satFull and d4.a < 1,
        "TB6c 框架不在時只降飽和＋停用、無貼圖也不報錯")

    -- TB7：barPrerender 連跑多幀絕不呼叫 ISButton:setEnable，且唯讀色表不被改寫
    H.setEnableCalls = 0
    for f = 1, 12 do
        tool:setMode(f % 3 == 0 and "erase" or (f % 2 == 0 and "line" or "pen"))
        tool:setWidth((f % 3) + 1)
        if f == 5 then player.items["Base.Eraser"] = nil; tool:refreshInv() end
        if f == 9 then player.items["Base.Eraser"] = true; tool:refreshInv() end
        pre()
    end
    check(H.setEnableCalls == 0 and ST.COLORS.ON_BG.r == 0.14 and ST.COLORS.DANGER_BORDER.r == 0.9,
        "TB7 barPrerender 連跑 12 幀不呼叫 setEnable 且唯讀色表不變")

    -- TB8：清除全部按鈕採紅色樣式（啟用亮紅、停用暗紅）
    check(b.clear.enable == true and b.clear.borderColor == ST.COLORS.DANGER_BORDER
        and b.clear.textColor == ST.COLORS.DANGER_TEXT and b.clear.borderColor.r > 0.7 and b.clear.borderColor.g < 0.5,
        "TB8a 清除全部啟用時為紅色危險按鈕樣式")
    player.items["Base.Eraser"] = nil
    tool:refreshInv()
    pre()
    check(b.clear.enable == false and b.clear.borderColor == ST.COLORS.DANGER_DIS_BD,
        "TB8b 沒有橡皮擦時清除全部停用並換暗紅框")
    player.items["Base.Eraser"] = true
    tool:refreshInv()
    pre()

    -- TB9：isJoypad 真假各只產一行說明（且 bar:render 只畫 1 行）
    JoypadState.players[1] = nil
    pre()
    bar.drawnTexts = {}
    bar:render()
    local kh = ST.barHints(tool)
    check(tool:isJoypad() == false and #kh == 1 and kh[1] == "UI_MinidoracatMiniMap_SketchHint"
        and #bar.hints == 1 and #bar.drawnTexts == 1 and bar.drawnTexts[1].text == "UI_MinidoracatMiniMap_SketchHint",
        "TB9a isJoypad=false 只產一行鍵鼠說明")
    JoypadState.players[1] = { player = 0 }
    pre()
    bar.drawnTexts = {}
    bar:render()
    local ph = ST.barHints(tool)
    check(tool:isJoypad() == true and #ph == 1 and ph[1] == "UI_MinidoracatMiniMap_SketchHintPad"
        and #bar.hints == 1 and #bar.drawnTexts == 1 and bar.drawnTexts[1].text == "UI_MinidoracatMiniMap_SketchHintPad",
        "TB9b isJoypad=true 只產一行手把說明")
    JoypadState.players[1] = nil
    pre()
    check(#bar.hints == 1 and bar.hints[1] == "UI_MinidoracatMiniMap_SketchHint",
        "TB9c 切回鍵鼠後 barPrerender 自動回到鍵鼠單行說明")

    -- TB10：多人分享下拉（單列同 y、順序在重做與清除全部之間、點擊開選單並打勾、防收起又彈開、不可用時停用）
    local shareAvail, shareWhy = true, nil
    H.clientFlag = true
    Core.sketchShareAvailable = function() return shareAvail, shareWhy end
    sym:setCurrentTool(nil)
    Core.sketchToolStart(0)
    tool = Core.sketchToolOf(map)
    bar, b = tool.bar, tool.bar.btns
    H.setEnableCalls = 0
    bar:prerender()
    local mpSeq = {
        b.mode.pen, b.mode.line, b.mode.erase,
        b.color[1], b.color[2], b.color[3], b.color[4], b.color[5],
        b.width[1], b.width[2], b.width[3],
        b.undo, b.redo, b.share, b.clear, b.exit,
    }
    local mpSameY, mpMonoX = true, true
    for i = 2, #mpSeq do
        if mpSeq[i].y ~= mpSeq[1].y then mpSameY = false end
        if mpSeq[i].x <= mpSeq[i - 1].x then mpMonoX = false end
    end
    check(b.share ~= nil and mpSameY and mpMonoX and H.setEnableCalls == 0,
        "TB10a 多人工具列含分享下拉鈕、所有鈕同一個 y 且順序在重做與清除全部之間")
    b.share.drawnRects, b.share.drawnTexts = {}, {}
    b.share:render()
    check(#b.share.drawnTexts == 1 and b.share.drawnTexts[1].text == "UI_MinidoracatMiniMap_SketchSharePrivate"
        and #b.share.drawnRects == 4,
        "TB10b 分享下拉鈕畫出標題與 4 行手繪倒三角")
    H.menus = {}
    b.share.onmousedown(bar)
    b.share.onclick(bar, b.share)
    local sm = H.menus[1]
    check(sm ~= nil and #sm.options == 2 and sm.options[1].checkMark == true and sm.options[2].checkMark == false,
        "TB10c 點擊分享鈕開下拉選單，私人已打勾")
    bar:prerender()
    check(bar._shareMenuOpen == true, "TB10d 選單開著時 barPrerender 偵測到 _shareMenuOpen")
    -- 模擬再點分享鈕：原版先收起選單，再進 onmousedown → onclick，不得立刻彈開
    sm:setVisible(false)
    b.share.onmousedown(bar)
    b.share.onclick(bar, b.share)
    check(#H.menus == 1, "TB10e 再點分享鈕收起後不立刻重開")
    -- 選「陣營與安全屋」後狀態與標題切換
    sm.options[2].onSelect(sm.options[2].target, sm.options[2].param1)
    bar:prerender()
    check(tool.prefs.share == true and b.share.title == "UI_MinidoracatMiniMap_SketchShareGroup",
        "TB10f 下拉選擇陣營與安全屋後切換分享狀態與標題")
    -- 再次開啟下拉：陣營項打勾
    b.share.onmousedown(bar)
    b.share.onclick(bar, b.share)
    local sm2 = H.menus[2]
    check(sm2 ~= nil and sm2.options[1].checkMark == false and sm2.options[2].checkMark == true,
        "TB10g 再次開啟下拉時陣營項打勾")
    -- 分享被伺服器停用時按鈕停用、帶原因 tooltip、不開選單
    shareAvail, shareWhy = false, "UI_MinidoracatMiniMap_SketchShareWhy_disabled"
    bar:prerender()
    check(b.share.enable == false and b.share.tooltip == shareWhy and ST.openShareMenu(tool, b.share) == nil,
        "TB10h 分享不可用時停用並顯示原因、不開選單")
    -- 還原單機狀態給後續測試
    H.clientFlag = false
    Core.sketchShareAvailable = nil
    sym:setCurrentTool(nil)
    Core.sketchToolStart(0)
    tool = Core.sketchToolOf(map)
    tool:setMode("pen")
    tool:setColor(1)
    tool:setWidth(2)

    -- TB11：地圖窄到一列放不下（1280 寬的長語言多人、分割畫面）→ 筆只畫色塊、換列，每顆鈕都在工具列與地圖內
    local wideW = map.width
    map.width = 1400
    H.clientFlag = true
    Core.sketchShareAvailable = function() return true, nil end
    sym:setCurrentTool(nil)
    Core.sketchToolStart(0)
    tool = Core.sketchToolOf(map)
    bar, b = tool.bar, tool.bar.btns
    local inside, rows = true, {}
    for _, el in ipairs(bar.kids) do
        if el.x < 0 or el.x + el.width > bar.width then inside = false end
        rows[el.y] = true
    end
    local nRows = 0
    for _ in pairs(rows) do nRows = nRows + 1 end
    check(b.color[1].compact == true and b.color[1].width < 60 and b.exit ~= nil and b.share ~= nil,
        "TB11a 放不下時重排成精簡版：筆只畫色塊")
    check(inside and nRows >= 2 and bar.width <= map.width - 20 and bar.x >= 0
        and bar.height > b.exit.y + b.exit.height,
        "TB11b 精簡後仍放不下就換列：每顆鈕都在工具列內、工具列不超出地圖、說明行在最後一列之下")
    bar:prerender()
    check(b.color[1].tooltip == "UI_MinidoracatMiniMap_SketchColor1", "TB11c 精簡版的筆名放在 tooltip")

    -- TB12：說明比工具列寬（720p 大字級長語言）→ 換行，每行都在工具列內，工具列照較多行的那種說明留高
    local oldGetText = getText
    local longHint = string.rep("Lorem ipsum dolor ", 14)
    getText = function(k, ...)
        if k == "UI_MinidoracatMiniMap_SketchHint" then return longHint end
        return oldGetText(k, ...)
    end
    map.width = 600
    sym:setCurrentTool(nil)
    Core.sketchToolStart(0)
    tool = Core.sketchToolOf(map)
    bar = tool.bar
    bar:prerender()
    bar.drawnTexts = {}
    bar:render()
    local linesIn, joined = true, {}
    for _, d in ipairs(bar.drawnTexts) do
        if d.x < 0 or d.x + #d.text * 7 > bar.width then linesIn = false end
        joined[#joined + 1] = d.text
    end
    local last = bar.drawnTexts[#bar.drawnTexts]
    check(#bar.drawnTexts >= 2 and linesIn and bar.width <= map.width - 20
        and table.concat(joined, " ") == longHint
        and last.y + bar.fontH <= bar.height,
        "TB12 說明太寬時換行：每行在工具列內、字不丟、工具列高度包得住最後一行")
    getText = oldGetText
    map.width = wideW
    H.clientFlag = false
    Core.sketchShareAvailable = nil
    sym:setCurrentTool(nil)
    Core.sketchToolStart(0)
    tool = Core.sketchToolOf(map)
    tool:setMode("pen")
    tool:setColor(1)
    tool:setWidth(2)
end

-- 500 點自動接成下一筆，不中斷
do
    local n3 = slot.store.count
    down(tool, 0, 0)
    for k = 1, C.MAX_STROKE_PTS + 10 do move(tool, k * 0.6, (k % 2) * 0.6) end
    up(tool)
    check(slot.store.count == n3 + 2, "P1 畫到 500 點自動接成下一筆")
end

-- 筆鈕再按一次＝關工具
Core.sketchToolStart(0)
check(Core.sketchToolOf(map) == nil, "B1 筆鈕再按一次關工具")

H.finish("test_sketch_tool")
