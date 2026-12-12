-- MinidoracatMiniMap_SketchTool.lua
-- 本檔範圍：世界地圖的手繪工具（筆、直線、橡皮擦、復原／重做、清除全部）、工具列、手把 X 的手繪選單、
-- Core.sketchToolStart（按鈕列筆鈕）與 Core.sketchToolDraw（正在畫的那一筆、橡皮擦圈）。
-- 工具掛在原版地圖符號面板的工具槽（ISWorldMapSymbols:setCurrentTool，ISWorldMapSymbols.lua:1431-1441），
-- 同 _RoadTool.lua：滑鼠、鍵盤、手把 A／B 由原版路由進來（ISWorldMap.lua:825-910、1203-1215、1343-1360），
-- Esc 與 B 由原版關工具＝deactivate（畫到一半的那筆存起來、立刻寫檔）。onMouseDown 回 true＝地圖不平移
-- （ISWorldMap.lua:830-832）；右鍵拖曳照原版平移公式（:856-858）呼叫 centerOn，右鍵點一下＝復原。
-- 筆照原版（2026-11-08 使用者裁定）：畫要筆或鉛筆、顏色只能選身上有的筆（判定同 ISWorldMapSymbols:checkInventory，
-- :1310-1330；全都沒有但 canWrite 為真時同原版用黑色），擦要橡皮擦（symbolsUI:canErase，:1412-1416）；
-- 復原、重做不用物品。原版 checkInventory 只關原版自己的工具（:1381-1398），所以本工具下筆時自己檢查、
-- 工具列每 INV_EVERY 幀刷新一次。資料一律走 _Sketch.lua（Core.Sketch）。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) or Core.sketchToolStart then return end
if not (ISWorldMapSymbolTool and ISWorldMapSymbolTool.derive) then return end

local ST = {
    SAMPLE_PX = 2,    -- 拖曳每移動幾 px 取一點
    SIMPLIFY_PX = 0.5, -- 停筆時抽點容差（畫的那個縮放下的 px）
    ERASER_PX = 10,   -- 橡皮擦半徑（畫面 px）
    PAN_PX = 4,       -- 右鍵拖曳門檻（同原版 ISWorldMap.lua:849）
    UNDO_MAX = 50,
    INV_EVERY = 30,   -- 每幾幀重查身上的筆與橡皮擦
    prefs = {},       -- [pn] = { mode, c, w, share }：只記在記憶體，每次遊戲重來（分享預設私人）
    COLOR_TIPS = { "Tooltip_Map_NeedBlackPen", "Tooltip_Map_NeedPencil", "Tooltip_Map_NeedRedPen",
        "Tooltip_Map_NeedBluePen", "Tooltip_Map_NeedGreenPen" },
    MODE_KEYS = { pen = "UI_MinidoracatMiniMap_SketchPen", line = "UI_MinidoracatMiniMap_SketchLine",
        erase = "UI_MinidoracatMiniMap_SketchEraser" },
    WIDTH_KEYS = { "UI_MinidoracatMiniMap_SketchThin", "UI_MinidoracatMiniMap_SketchMedium",
        "UI_MinidoracatMiniMap_SketchThick" },
}
Core.SketchTool = ST
local Tool = ISWorldMapSymbolTool:derive("MinidoracatSketchTool")
ST.Tool = Tool

local function SK() return Core.Sketch end

function ST.say(pn, key, ...)
    if Core.navMessage then Core.navMessage(pn or 0, getText(key, ...), false) end
end
function ST.sayGood(pn, key, ...)
    if Core.navMessage then Core.navMessage(pn or 0, getText(key, ...), true) end
end
-- 資料層拒絕的原因 → 提示（noplayer／empty 不說）
function ST.sayWhy(pn, why)
    local C = MinidoracatMiniMapSketchCodec
    if why == "full" then
        ST.say(pn, "UI_MinidoracatMiniMap_SketchFull", string.format("%d", C.DRAW_STROKES), string.format("%d", C.DRAW_POINTS))
    elseif why == "readonly" or why == "loading" then
        ST.say(pn, "UI_MinidoracatMiniMap_Sketch_" .. why)
    end
end

function ST.prefsOf(pn)
    local p = ST.prefs[pn]
    if not p then
        p = { mode = "pen", c = 1, w = 2, share = false }
        ST.prefs[pn] = p
    end
    return p
end

--------------------------------------------------------------------------------
-- 身上的筆與橡皮擦（原版寫法：containsTagRecurse(物品 tag) 或 containsTypeRecurse(物品)）
--------------------------------------------------------------------------------
function ST.hasItem(inv, item)
    if inv == nil then return true end
    local ok, tagged = pcall(function() return inv:containsTagRecurse(ItemTag.get(ResourceLocation.of(item))) end)
    return (ok and tagged) or inv:containsTypeRecurse(item)
end
-- 回 { canWrite, canErase, have[1..5] }；選的顏色身上沒有就換成第一個有的（同原版 checkInventory）
function Tool:refreshInv()
    local sym = self.symbolsUI
    local player = getSpecificPlayer(self.pn)
    local inv = player and player:getInventory() or nil
    local items = SK().ITEMS
    local have, any = {}, false
    for i = 1, #items do
        have[i] = ST.hasItem(inv, items[i])
        any = any or have[i]
    end
    local canWrite = any
    if sym and sym.canWrite then canWrite = sym:canWrite() == true end
    if canWrite and not any then have[1] = true end
    local canErase = inv == nil or inv:containsTypeRecurse("Base.Eraser")
    if sym and sym.canErase then canErase = sym:canErase() == true end
    local P = self.prefs
    if canWrite and not have[P.c] then
        for i = 1, #items do
            if have[i] then
                P.c = i
                break
            end
        end
    end
    self.inv = { canWrite = canWrite, canErase = canErase, have = have }
    return self.inv
end

--------------------------------------------------------------------------------
-- 工具狀態
--------------------------------------------------------------------------------
function Tool:new(symbolsUI)
    local o = ISWorldMapSymbolTool.new(self, symbolsUI)
    o.undoStack, o.redoStack = {}, {}
    return o
end

function Tool:toWorld(x, y)
    return self.mapAPI:uiToWorldX(x, y), self.mapAPI:uiToWorldY(x, y)
end
function Tool:scale()
    local s = self.mapAPI:getWorldScale()
    return (s and s > 0) and s or 1
end
function Tool:center()
    return self.mapUI.width / 2, self.mapUI.height / 2
end
-- 手把模式：準星在畫面中央（同 _RoadTool.lua Tool:isJoypad；分割畫面 pn≠0 一律手把）
function Tool:isJoypad()
    local pn = self.pn or 0
    return pn ~= 0 or (JoypadState and JoypadState.players[pn + 1] ~= nil
        and not (wasMouseActiveMoreRecentlyThanJoypad and wasMouseActiveMoreRecentlyThanJoypad()))
end
function Tool:cursor()
    if self:isJoypad() then return self:center() end
    return self:getMouseX(), self:getMouseY()
end

-- 一步改動：rem／add＝以 id 為鍵的表（同一次拖曳擦除合成一步：剛切出又被擦掉的片段兩邊抵銷）
function ST.newOp() return { rem = {}, add = {} } end
function ST.arr(map)
    local out, n = {}, 0
    for _, s in pairs(map) do
        n = n + 1
        out[n] = s
    end
    return out, n
end
function ST.opEmpty(op)
    for _ in pairs(op.rem) do return false end
    for _ in pairs(op.add) do return false end
    return true
end
function ST.opMerge(op, rem, nr, add, na)
    for k = 1, nr do
        local s = rem[k]
        if op.add[s.id] then op.add[s.id] = nil else op.rem[s.id] = s end
    end
    for k = 1, na do op.add[add[k].id] = add[k] end
end
function Tool:pushOp(op)
    if not op or ST.opEmpty(op) then return end
    local u = self.undoStack
    u[#u + 1] = op
    if #u > ST.UNDO_MAX then table.remove(u, 1) end
    self.redoStack = {}
end
-- 復原＝拿掉這一步加的、加回這一步拿掉的；重做反過來。資料層拒絕（只讀、超過硬上限）就留在原堆疊
function Tool:replay(from, to, undo)
    local op = from[#from]
    if not op then return false end
    local add, na = ST.arr(op.add)
    local rem, nr = ST.arr(op.rem)
    local ok, why
    if undo then ok, why = SK().apply(self.pn, add, na, rem, nr) else ok, why = SK().apply(self.pn, rem, nr, add, na) end
    if not ok then
        ST.sayWhy(self.pn, why)
        return false
    end
    from[#from] = nil
    to[#to + 1] = op
    return true
end
function Tool:undo()
    if self.cur or self.erasing then return false end
    return self:replay(self.undoStack, self.redoStack, true)
end
function Tool:redo()
    if self.cur or self.erasing then return false end
    return self:replay(self.redoStack, self.undoStack, false)
end
-- 清除全部（自己的）：也算一步，可以復原。擦要橡皮擦（2026-11-08 使用者裁定），工具列與手把選單都走這裡、當下重查
function Tool:clearAll()
    local slot = SK().slots[self.pn]
    local store = slot and slot.store
    if not store or store.count == 0 then return false end
    if not self:refreshInv().canErase then
        ST.say(self.pn, "Tooltip_Map_CantErase")
        return false
    end
    local rem, n = {}, store.count
    for i = 1, n do rem[i] = store.strokes[i] end
    local ok, why = SK().apply(self.pn, rem, n, {}, 0)
    if not ok then
        ST.sayWhy(self.pn, why)
        return false
    end
    local op = ST.newOp()
    ST.opMerge(op, rem, n, {}, 0)
    self:pushOp(op)
    ST.sayGood(self.pn, "UI_MinidoracatMiniMap_SketchCleared")
    return true
end

--------------------------------------------------------------------------------
-- 下筆、拖曳、停筆（滑鼠與手把共用；x, y＝地圖元件座標）
--------------------------------------------------------------------------------
function Tool:begin(x, y)
    local P, inv = self.prefs, self.inv or self:refreshInv()
    local _, why = SK().writable(self.pn)
    if why then
        ST.sayWhy(self.pn, why)
        return false
    end
    local wx, wy = self:toWorld(x, y)
    if P.mode == "erase" then
        if not inv.canErase then
            ST.say(self.pn, "Tooltip_Map_CantErase")
            return false
        end
        self.erasing, self.op = true, ST.newOp()
        self.lastX, self.lastY = wx, wy
        self:eraseAt(wx, wy)
        return true
    end
    if not inv.canWrite then
        ST.say(self.pn, "UI_MinidoracatMiniMap_SketchNeedPen")
        return false
    end
    if not inv.have[P.c] then
        ST.say(self.pn, ST.COLOR_TIPS[P.c])
        return false
    end
    self.cur = { pts = { wx, wy }, np = 1, line = P.mode == "line" }
    self.lastX, self.lastY = wx, wy
    return true
end

function Tool:eraseAt(wx, wy)
    local pn = self.pn
    local rem, nr, add, na = SK().eraseAt(pn, wx, wy, ST.ERASER_PX / self:scale())
    if not rem or nr == 0 then return end
    local ok, why = SK().apply(pn, rem, nr, add, na)
    if not ok then
        ST.sayWhy(pn, why)
        return
    end
    ST.opMerge(self.op, rem, nr, add, na)
end

function Tool:extend(x, y)
    local wx, wy = self:toWorld(x, y)
    local s = self:scale()
    local dx, dy = (wx - self.lastX) * s, (wy - self.lastY) * s
    if self.erasing then
        -- 移動太快時沿路每半個半徑擦一次，不跳過中間
        local d = math.sqrt(dx * dx + dy * dy)
        if d < 1 then return end
        local steps = math.ceil(d / (ST.ERASER_PX / 2))
        local lx, ly = self.lastX, self.lastY
        for k = 1, steps do
            self:eraseAt(lx + (wx - lx) * k / steps, ly + (wy - ly) * k / steps)
        end
        self.lastX, self.lastY = wx, wy
        return
    end
    local cur = self.cur
    if not cur then return end
    if cur.line or (isShiftKeyDown and isShiftKeyDown()) then
        -- 直線：只留起點與目前這一點
        cur.np = 2
        cur.pts[3], cur.pts[4] = wx, wy
        return
    end
    if dx * dx + dy * dy < ST.SAMPLE_PX * ST.SAMPLE_PX then return end
    local n = cur.np + 1
    cur.pts[n * 2 - 1], cur.pts[n * 2] = wx, wy
    cur.np = n
    self.lastX, self.lastY = wx, wy
    -- 每筆最多 MAX_STROKE_PTS 點：先存一段，從最後一點接著畫，畫的過程不中斷
    if n >= MinidoracatMiniMapSketchCodec.MAX_STROKE_PTS then
        self:commit(cur.pts, n)
        self.cur = { pts = { wx, wy }, np = 1 }
    end
end

function Tool:finishStroke()
    if self.erasing then
        self.erasing = false
        self:pushOp(self.op)
        self.op = nil
        return
    end
    local cur = self.cur
    self.cur = nil
    if cur then self:commit(cur.pts, cur.np) end
end

-- 停筆：在畫的縮放下抽掉不到 SIMPLIFY_PX 的點（RD.buildLevels 第 2 層），存成一筆、記一步
function Tool:commit(pts, np)
    local pn, P = self.pn, self.prefs
    local RD = Core.RoadDraw
    if np > 2 and RD and RD.buildLevels then
        local tol = ST.SIMPLIFY_PX / self:scale()
        local lv = RD.buildLevels(pts, np, nil, nil, tol)
        local pick = lv[2] and lv[2].tol <= tol and lv[2] or nil
        if pick then
            local out, m = {}, #pick
            for j = 1, m do
                local i = pick[j]
                out[j * 2 - 1], out[j * 2] = pts[i * 2 - 1], pts[i * 2]
            end
            pts, np = out, m
        end
    end
    local z = math.floor(self.mapAPI:getZoomF() + 0.5)
    if z < 1 then z = 1 elseif z > MinidoracatMiniMapSketchCodec.MAX_Z then z = MinidoracatMiniMapSketchCodec.MAX_Z end
    local share = P.share and Core.sketchShareAvailable ~= nil and Core.sketchShareAvailable(pn) == true
    if share and Core.sketchShareRoom and not Core.sketchShareRoom(pn, np) then
        share = false
        ST.say(pn, "UI_MinidoracatMiniMap_SketchShareFull")
    end
    local s, why = SK().newStroke(pn, { c = P.c, w = P.w, z = z, share = share }, pts, np)
    if not s then
        ST.sayWhy(pn, why)
        return false
    end
    local ok
    ok, why = SK().apply(pn, {}, 0, { s }, 1)
    if not ok then
        ST.sayWhy(pn, why)
        return false
    end
    local op = ST.newOp()
    op.add[s.id] = s
    self:pushOp(op)
    return true
end

--------------------------------------------------------------------------------
-- 輸入（原版經 ISWorldMapSymbols 轉來；回 true＝原版不再處理）
--------------------------------------------------------------------------------
function Tool:onMouseDown(x, y)
    ISWorldMapSymbolTool.onMouseDown(self, x, y)
    self:refreshInv()
    self:begin(x, y)
    return true -- 不論能不能畫，左鍵都不拿來平移（右鍵拖曳才平移）
end

function Tool:onMouseMove(dx, dy)
    local r = self.rdrag
    if r then
        if isMouseButtonDown and not isMouseButtonDown(1) then
            self.rdrag = nil
        else
            local x, y = self:getMouseX(), self:getMouseY()
            if not r.moved and (math.abs(x - r.x) > ST.PAN_PX or math.abs(y - r.y) > ST.PAN_PX) then r.moved = true end
            if r.moved then
                local api = self.mapAPI
                local wx = api:uiToWorldX(x, y, r.zoomF, r.cx, r.cy)
                local wy = api:uiToWorldY(x, y, r.zoomF, r.cx, r.cy)
                api:centerOn(r.cx + r.wx - wx, r.cy + r.wy - wy)
            end
            return true
        end
    end
    if self.cur or self.erasing then
        self:extend(self:getMouseX(), self:getMouseY())
        return true
    end
    return false
end

function Tool:onMouseUp(x, y)
    self.dragging = false
    if self.padDown then return false end
    if self.cur or self.erasing then
        self:finishStroke()
        return true
    end
    return false
end

function Tool:onRightMouseDown(x, y)
    local api = self.mapAPI
    self.rdrag = { x = x, y = y, cx = api:getCenterWorldX(), cy = api:getCenterWorldY(), zoomF = api:getZoomF(),
        wx = api:uiToWorldX(x, y), wy = api:uiToWorldY(x, y) }
    return true
end

function Tool:onRightMouseUp(x, y)
    local r = self.rdrag
    self.rdrag = nil
    if not (r and r.moved) then self:undo() end
    return true
end

function Tool:isKeyConsumed(key)
    return key == Keyboard.KEY_BACK
end

function Tool:onKeyRelease(key)
    if key == Keyboard.KEY_BACK then
        if isShiftKeyDown and isShiftKeyDown() then self:redo() else self:undo() end
        return true
    end
    return false -- Esc：原版關工具
end

-- 手把 A：下筆／停筆（下筆後隨搖桿捲動在準星取點）
function Tool:onJoypadDownInMap(button, joypadData)
    if button ~= Joypad.AButton then return end
    if self.padDown then
        self.padDown = false
        self:finishStroke()
        return
    end
    self:refreshInv()
    local cx, cy = self:center()
    self.padDown = self:begin(cx, cy) == true
end

function Tool:getJoypadAButtonText()
    return getText(self.padDown and "UI_MinidoracatMiniMap_SketchPadUp" or "UI_MinidoracatMiniMap_SketchPadDown")
end

-- 原版每幀在地圖 prerender 呼叫（ISWorldMap.lua:366 → ISWorldMapSymbols.lua:1459-1462）
function Tool:render()
    self.frame = (self.frame or 0) + 1
    if self.frame % ST.INV_EVERY == 0 then self:refreshInv() end
    if self.padDown then self:extend(self:center()) end
end

function Tool:activate()
    self:refreshInv()
    local ok, err = pcall(ST.makeBar, self, false)
    if not ok then print("[MinidoracatMiniMap] sketch tool bar failed: " .. tostring(err)) end
end

-- 原版關工具（Esc、手把 B、關地圖、按 S 收符號面板）都走這裡：畫到一半的那筆存起來、立刻寫檔
function Tool:deactivate()
    self.padDown, self.rdrag = false, nil
    self:finishStroke()
    if self.bar then
        if ST.isShareMenuOpen(self.bar) and self.bar._shareMenu.setVisible then
            self.bar._shareMenu:setVisible(false)
        end
        self.bar:setVisible(false)
        if self.bar.parent then self.bar.parent:removeChild(self.bar) end
        self.bar = nil
    end
    if Core.sketchFlush then Core.sketchFlush(self.pn) end
end

function Tool:exit()
    local sym = self.symbolsUI
    if sym and sym.currentTool == self then sym:setCurrentTool(nil) end
end

function Tool:setMode(mode) self.prefs.mode = mode end
function Tool:setColor(c)
    if self.inv and self.inv.have[c] then self.prefs.c = c end
end
function Tool:setWidth(w) self.prefs.w = w end
function Tool:setShare(on)
    if on then
        if Core.sketchShareAvailable and Core.sketchShareAvailable(self.pn) == true then
            self.prefs.share = true
        end
    else
        self.prefs.share = false
    end
end
function Tool:toggleShare()
    if Core.sketchShareAvailable and Core.sketchShareAvailable(self.pn) == true then
        self.prefs.share = not self.prefs.share
    end
end

--------------------------------------------------------------------------------
-- 工具列（地圖上方置中，單列）：模式｜五支筆（含名稱與鎖頭）｜細中粗｜復原／重做｜分享下拉（多人）｜清除全部（紅）｜離開
-- 下方僅顯示目前輸入裝置的一行操作說明（Tool:isJoypad）。
--------------------------------------------------------------------------------
-- 工具列配色表全部唯讀、不改：不用 ISButton:setEnable——它就地改寫 backgroundColor／borderColor 表（ISButton.lua:416-438），
-- 共用的配色表會被改成別顆的底色（2026-11-08 sketch-sp 實機：換到橡皮擦後所有選中的鈕都變黑），停用時底色也被塗黑、
-- 看不出是哪個顏色。這裡只設 btn.enable（停用時字變灰，ISButton.lua:250-257），色表由模組直接換唯讀參照
ST.COLORS = {
    BAR_BG        = { r = 0.04, g = 0.04, b = 0.04, a = 0.92 },
    BAR_BORDER    = { r = 0.40, g = 0.40, b = 0.40, a = 1.0 },
    ON_BG         = { r = 0.14, g = 0.14, b = 0.14, a = 1.0 },
    OFF_BG        = { r = 0.00, g = 0.00, b = 0.00, a = 1.0 },
    HOVER_BG      = { r = 0.12, g = 0.12, b = 0.12, a = 1.0 },
    DIS_BG        = { r = 0.04, g = 0.04, b = 0.04, a = 0.55 },
    BORDER        = { r = 0.40, g = 0.40, b = 0.40, a = 1.0 },
    BORDER_DIS    = { r = 0.25, g = 0.25, b = 0.25, a = 0.65 },
    ACCENT        = { r = 1.00, g = 0.85, b = 0.40, a = 1.0 },
    TEXT          = { r = 1.00, g = 1.00, b = 1.00, a = 1.0 },
    TEXT_MUTED    = { r = 0.62, g = 0.62, b = 0.62, a = 1.0 },
    TEXT_DIS      = { r = 0.40, g = 0.40, b = 0.40, a = 1.0 },
    DANGER_BG     = { r = 0.15, g = 0.02, b = 0.02, a = 1.0 },
    DANGER_HOVER  = { r = 0.28, g = 0.06, b = 0.06, a = 1.0 },
    DANGER_BORDER = { r = 0.90, g = 0.35, b = 0.30, a = 1.0 },
    DANGER_TEXT   = { r = 0.90, g = 0.35, b = 0.30, a = 1.0 },
    DANGER_DIS_BG = { r = 0.10, g = 0.02, b = 0.02, a = 0.55 },
    DANGER_DIS_BD = { r = 0.45, g = 0.20, b = 0.18, a = 0.60 },
}

-- 降飽和＋降透明度的停用筆色（保留色相辨識度，無鎖頭貼圖時也能看出停用與原色）
function ST.desatColor(c)
    local lum = c.r * 0.299 + c.g * 0.587 + c.b * 0.114
    local hasHue = math.max(c.r, c.g, c.b) - math.min(c.r, c.g, c.b) > 0.05
    return {
        r = c.r * 0.75 + lum * 0.25,
        g = c.g * 0.75 + lum * 0.25,
        b = c.b * 0.75 + lum * 0.25,
        a = hasHue and 0.60 or 0.50,
    }
end

-- 動態取 UI 框架的圖示貼圖（lock／check）；框架缺席時回 nil（fail-soft）
function ST.iconTex(name)
    local UI = MinidoracatUI and MinidoracatUI.v1
    if UI and UI.Icons and UI.Icons.get then
        local tex = UI.Icons.get(name)
        if tex then return tex end
    end
    local Skin = Core.Skin
    if Skin and Skin.iconTexture then return Skin.iconTexture(name) end
    return nil
end

function ST.applyBtnState(btn, ok)
    local C = ST.COLORS
    btn.enable = ok == true
    btn.backgroundColor = ok and C.OFF_BG or C.DIS_BG
    btn.backgroundColorMouseOver = ok and C.HOVER_BG or C.DIS_BG
    btn.borderColor = ok and C.BORDER or C.BORDER_DIS
    btn.textColor = C.TEXT
end

-- 7x4 階梯向下三角形（逐列 drawRect，不靠原版字型缺字的符號）
function ST.drawDownArrow(el, x, y, c)
    local a = c.a or 1
    for i = 0, 3 do
        el:drawRect(x + i, y + i, 7 - i * 2, 1, a, c.r, c.g, c.b)
    end
end

function ST.renderModeBtn(self)
    if ISButton and ISButton.render then ISButton.render(self) end
    if self.selected then
        local ac = ST.COLORS.ACCENT
        self:drawRect(1, self.height - 2, self.width - 2, 2, ac.a, ac.r, ac.g, ac.b)
    end
end

function ST.prerenderColorBtn(self)
    if self.mouseOver and self.enable then
        self:drawRect(0, 0, self.width, self.height, 0.10, 1, 1, 1)
    end
    if self.updateTooltip then self:updateTooltip() end
end

function ST.renderColorBtn(self)
    local s = self.swatchS
    local sx = math.floor((self.width - s) / 2)
    local sy = self.swatchY or 0
    local bg = self.backgroundColor
    self:drawRect(sx, sy, s, s, bg.a, bg.r, bg.g, bg.b)
    local bd = self.borderColor
    self:drawRectBorder(sx, sy, s, s, bd.a, bd.r, bd.g, bd.b)
    if self.selected and not self.locked then
        self:drawRectBorder(sx - 1, sy - 1, s + 2, s + 2, bd.a, bd.r, bd.g, bd.b)
        local ck = ST.iconTex("check")
        if ck and self.drawTextureScaled then
            local isz = math.max(10, s - 6)
            local ix = sx + math.floor((s - isz) / 2)
            local iy = sy + math.floor((s - isz) / 2)
            self:drawTextureScaled(ck, ix, iy, isz, isz, 1, 1, 1, 1)
        end
    elseif self.locked then
        local lk = self.lockTex
        if lk and self.drawTextureScaled then
            local isz = math.max(10, s - 6)
            local ix = sx + math.floor((s - isz) / 2)
            local iy = sy + math.floor((s - isz) / 2)
            self:drawTextureScaled(lk, ix, iy, isz, isz, 0.9, 1, 1, 1)
        end
    end
    local C = ST.COLORS
    local tc = self.locked and C.TEXT_DIS or (self.selected and C.ACCENT or C.TEXT)
    if self.compact then return end
    local tx = math.floor((self.width - self.penNameW) / 2)
    self:drawText(self.penName, tx, sy + s + 2, tc.r, tc.g, tc.b, tc.a, UIFont.Small)
end

function ST.renderShareBtn(self)
    local title = self.title or ""
    local tm = getTextManager()
    local tw = tm:MeasureStringX(UIFont.Small, title)
    local th = tm:getFontHeight(UIFont.Small)
    local arrowArea = 14
    local tx = math.max(6, math.floor((self.width - arrowArea - tw) / 2))
    local ty = math.floor((self.height - th) / 2)
    if self.enable then
        local tc = self.textColor or ST.COLORS.TEXT
        self:drawText(title, tx, ty, tc.r, tc.g, tc.b, tc.a or 1, UIFont.Small)
    else
        self:drawText(title, tx, ty, 0.3, 0.3, 0.3, 1, UIFont.Small)
    end
    local ax = self.width - 11
    local ay = math.floor((self.height - 4) / 2)
    local ac = self.enable and ST.COLORS.TEXT_MUTED or ST.COLORS.TEXT_DIS
    ST.drawDownArrow(self, ax, ay, ac)
end

function ST.shareTitle(on)
    return getText(on and "UI_MinidoracatMiniMap_SketchShareGroup" or "UI_MinidoracatMiniMap_SketchSharePrivate")
end

function ST.shareMenuPick(tool, on)
    tool:setShare(on)
end

function ST.isShareMenuOpen(bar)
    local m = bar and bar._shareMenu
    if not (m and m.isVisible and m:isVisible()) then return false end
    local opts = m.options
    local o1 = opts and opts[1]
    return o1 ~= nil and o1.onSelect == ST.shareMenuPick
end

function ST.openShareMenu(tool, btn)
    local pn = tool.pn or 0
    local avail = Core.sketchShareAvailable and Core.sketchShareAvailable(pn) == true
    if not avail then return nil end
    if not (ISContextMenu and ISContextMenu.get) then
        tool:toggleShare()
        return nil
    end
    local bar = tool.bar
    local ax = btn.getAbsoluteX and btn:getAbsoluteX() or ((bar and bar.x or 0) + btn.x)
    local ay = btn.getAbsoluteY and btn:getAbsoluteY() or ((bar and bar.y or 0) + btn.y)
    local menu = ISContextMenu.get(pn, ax, ay + btn.height)
    if not menu then return nil end
    menu.origin = bar or tool.mapUI
    local curOn = tool.prefs.share == true
    local optPriv = menu:addOption(ST.shareTitle(false), tool, ST.shareMenuPick, false)
    local optGroup = menu:addOption(ST.shareTitle(true), tool, ST.shareMenuPick, true)
    if menu.setOptionChecked then
        menu:setOptionChecked(optPriv, not curOn)
        menu:setOptionChecked(optGroup, curOn)
    end
    if getPlayerScreenLeft and getPlayerScreenWidth and getPlayerScreenTop and getPlayerScreenHeight then
        local left, top = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
        local sw, sh = getPlayerScreenWidth(pn), getPlayerScreenHeight(pn)
        local mw, mh = menu.width or 0, menu.height or 0
        local x = math.max(left, math.min(ax, left + sw - mw))
        local y = ay + btn.height
        if y + mh > top + sh then y = math.max(top, ay - mh) end
        menu.requestX, menu.requestY = x, y
        if menu.setSlideGoalX then menu:setSlideGoalX(x, x) end
        if menu.setSlideGoalY then menu:setSlideGoalY(y, y) end
    end
    if bar then bar._shareMenu = menu end
    return menu
end

-- 原生選單在滑鼠按下時先由 onMouseDownOutside 收起，放開再點若不擋會「收起又彈開」（engine-ui.md）
function ST.onShareBtnMouseDown(bar)
    bar._shareMenuSkip = bar._shareMenuOpen == true
end

function ST.onShareBtnClick(bar, btn)
    local skip = bar._shareMenuSkip
    bar._shareMenuSkip = nil
    if skip then return end
    ST.openShareMenu(bar.tool, btn)
end

-- 依目前輸入裝置只回傳一行操作說明
function ST.barHints(tool)
    if tool:isJoypad() then
        return { getText("UI_MinidoracatMiniMap_SketchHintPad") }
    end
    return { getText("UI_MinidoracatMiniMap_SketchHint") }
end

-- 說明比工具列寬（工具列被夾到地圖寬、大字級長語言）時按字寬換行，空白處優先；不截字
function ST.wrapHint(text, maxW)
    local tm = getTextManager()
    local out, rest = {}, text or ""
    while rest ~= "" do
        if maxW <= 0 or tm:MeasureStringX(UIFont.Small, rest) <= maxW then
            out[#out + 1] = rest
            break
        end
        local cut = 1
        for i = 2, #rest do
            if tm:MeasureStringX(UIFont.Small, rest:sub(1, i)) > maxW then break end
            cut = i
        end
        for i = cut + 1, 2, -1 do
            if rest:sub(i, i) == " " then
                cut = i - 1
                break
            end
        end
        out[#out + 1] = rest:sub(1, cut)
        rest = rest:sub(cut + 1):match("^%s*(.*)$")
    end
    return out
end

function ST.syncBarHint(bar)
    local pad = bar.tool:isJoypad() == true
    if bar._lastPad == pad and bar.hints then return end
    bar._lastPad = pad
    bar.hints = ST.barHints(bar.tool)
    bar.hintLines = ST.wrapHint(bar.hints[1], bar.hintTextW or 0)
    bar._hintW = {}
    for i = 1, #bar.hintLines do
        bar._hintW[i] = getTextManager():MeasureStringX(UIFont.Small, bar.hintLines[i])
    end
end

function ST.renderBar(self)
    local lines = self.hintLines
    if not lines then return end
    local tc = ST.COLORS.TEXT_MUTED
    for i = 1, #lines do
        local hx = math.max(10, math.floor((self.width - (self._hintW[i] or 0)) / 2))
        self:drawText(lines[i], hx, self.hintY + (i - 1) * (self.fontH or 0), tc.r, tc.g, tc.b, tc.a, UIFont.Small)
    end
end

local function barPrerender(self)
    local C = ST.COLORS
    local Skin = Core.Skin
    if Skin and Skin.fill and Skin.border then
        Skin.fill(self, 0, 0, self.width, self.height, C.BAR_BG)
        Skin.border(self, 0, 0, self.width, self.height, C.BAR_BORDER)
    else
        ISPanel.prerender(self)
    end
    ST.syncBarHint(self)
    local tool = self.tool
    local P, inv = tool.prefs, tool.inv or tool:refreshInv()
    local b = self.btns
    for mode, btn in pairs(b.mode) do
        local on = P.mode == mode
        local ok = (mode == "erase" and inv.canErase or (mode ~= "erase" and inv.canWrite)) == true
        btn.enable = ok
        btn.selected = on and ok
        btn.backgroundColor = not ok and C.DIS_BG or (on and C.ON_BG or C.OFF_BG)
        btn.backgroundColorMouseOver = ok and C.HOVER_BG or C.DIS_BG
        btn.borderColor = ok and C.BORDER or C.BORDER_DIS
        btn.textColor = on and C.TEXT or C.TEXT_MUTED
        btn.tooltip = not ok and getText(mode == "erase" and "Tooltip_Map_CantErase"
            or "UI_MinidoracatMiniMap_SketchNeedPen") or nil
    end
    local lockTex = ST.iconTex("lock")
    for i = 1, #b.color do
        local btn = b.color[i]
        local have = inv.have[i] == true
        btn.enable = have
        btn.locked = not have
        btn.lockTex = not have and lockTex or nil
        btn.selected = have and P.c == i
        btn.backgroundColor = have and btn.full or btn.dim
        btn.backgroundColorMouseOver = btn.backgroundColor
        btn.tooltip = not have and getText(ST.COLOR_TIPS[i]) or (btn.compact and btn.penName or nil)
        btn.borderColor = not have and C.BORDER_DIS or (P.c == i and C.ACCENT or C.BORDER)
    end
    for i = 1, #b.width do
        local btn = b.width[i]
        local on = P.w == i
        btn.selected = on
        btn.backgroundColor = on and C.ON_BG or C.OFF_BG
        btn.backgroundColorMouseOver = C.HOVER_BG
        btn.borderColor = on and C.ACCENT or C.BORDER
        btn.textColor = on and C.ACCENT or C.TEXT_MUTED
    end
    ST.applyBtnState(b.undo, #tool.undoStack > 0)
    ST.applyBtnState(b.redo, #tool.redoStack > 0)
    if b.share then
        local avail, whyKey = false, nil
        if Core.sketchShareAvailable then avail, whyKey = Core.sketchShareAvailable(tool.pn) end
        local ok = avail == true
        local on = P.share and ok
        b.share:setTitle(ST.shareTitle(on))
        b.share.enable = ok
        b.share.selected = on
        b.share.backgroundColor = not ok and C.DIS_BG or (on and C.ON_BG or C.OFF_BG)
        b.share.backgroundColorMouseOver = ok and C.HOVER_BG or C.DIS_BG
        b.share.borderColor = not ok and C.BORDER_DIS or (on and C.ACCENT or C.BORDER)
        b.share.textColor = on and C.ACCENT or C.TEXT
        b.share.tooltip = not ok and whyKey and getText(whyKey) or getText("UI_MinidoracatMiniMap_SketchShare_tooltip")
        self._shareMenuOpen = ST.isShareMenuOpen(self)
    end
    local slot = Core.Sketch.slots[tool.pn]
    local canClear = slot ~= nil and slot.store ~= nil and slot.store.count > 0 and inv.canErase == true
    b.clear.enable = canClear
    b.clear.backgroundColor = canClear and C.DANGER_BG or C.DANGER_DIS_BG
    b.clear.backgroundColorMouseOver = canClear and C.DANGER_HOVER or C.DANGER_DIS_BG
    b.clear.borderColor = canClear and C.DANGER_BORDER or C.DANGER_DIS_BD
    b.clear.textColor = C.DANGER_TEXT
    b.clear.tooltip = not inv.canErase and getText("Tooltip_Map_CantErase") or nil
    local x = math.floor((self.parent.width - self.width) / 2)
    if self.x ~= x then self:setX(x) end
end

-- compact：第一次排完超出地圖寬時重排一次，五支筆只畫色塊（筆名改放 tooltip）；
-- 仍放不下的按鈕換到下一列（1280 寬的長語言多人、分割畫面）
function ST.makeBar(tool, compact)
    local map = tool.mapUI
    local tm = getTextManager()
    local fh = tm:getFontHeight(UIFont.Small)
    local bh = fh + 10
    local pad, btnY, gap, groupGap = 10, 8, 4, 12
    local C = ST.COLORS
    local bar = ISPanel:new(0, 10, 100, 100)
    bar:initialise()
    bar.backgroundColor = C.BAR_BG
    bar.borderColor = C.BAR_BORDER
    bar.tool = tool
    local btns = { mode = {}, color = {}, width = {} }
    bar.btns = btns
    local allBtns = {}
    local x, rowW, lastRight = pad, 0, pad
    local maxRight = map.width - 20 - pad
    local rowTop, rowMaxH, wrapped = btnY, 0, false
    local function add(label, fn, w, h, stepGap)
        w = w or (tm:MeasureStringX(UIFont.Small, label) + 16)
        h = h or bh
        if x > pad and x + w > maxRight then
            rowTop, x, rowMaxH, wrapped = rowTop + rowMaxH + 6, pad, 0, true
        end
        local b = ISButton:new(x, rowTop, w, h, label, bar, fn)
        b:initialise()
        bar:addChild(b)
        allBtns[#allBtns + 1] = b
        local right = x + w
        if right > rowW then rowW = right end
        if h > rowMaxH then rowMaxH = h end
        lastRight = right
        x = right + (stepGap or gap)
        return b
    end
    local function space() x = lastRight + groupGap end
    -- 1. 筆／直線／橡皮擦（分段樣式）
    for _, mode in ipairs({ "pen", "line", "erase" }) do
        local b = add(getText(ST.MODE_KEYS[mode]), function() tool:setMode(mode) end, nil, bh, 0)
        b.render = ST.renderModeBtn
        btns.mode[mode] = b
    end
    space()
    -- 2. 五支筆（上方色塊＋下方筆名 SketchColor1..5，沒有的筆降飽和＋停用＋鎖頭）
    local colors = Core.Sketch.COLORS
    local swatchS = math.max(18, bh - 4)
    local swatchY = math.floor((bh - swatchS) / 2)
    local colH = compact and bh or swatchY + swatchS + 2 + fh
    for i = 1, #colors do
        local name = getText("UI_MinidoracatMiniMap_SketchColor" .. i)
        local nw = tm:MeasureStringX(UIFont.Small, name)
        local cw = compact and swatchS + 8 or math.max(swatchS + 8, nw + 4)
        local b = add("", function() tool:setColor(i) end, cw, colH, 6)
        local c = colors[i]
        b.full = { r = c.r, g = c.g, b = c.b, a = 1 }
        b.dim = ST.desatColor(c)
        b.backgroundColor, b.backgroundColorMouseOver = b.full, b.full
        b.borderColor = C.BORDER
        b.penName, b.penNameW, b.compact = name, nw, compact
        b.swatchS, b.swatchY = swatchS, swatchY
        b.locked, b.selected = false, false
        b.prerender = ST.prerenderColorBtn
        b.render = ST.renderColorBtn
        btns.color[i] = b
    end
    space()
    -- 3. 細／中／粗
    for i = 1, 3 do
        local b = add(getText(ST.WIDTH_KEYS[i]), function() tool:setWidth(i) end, nil, nil, nil)
        b.render = ST.renderModeBtn
        btns.width[i] = b
    end
    space()
    -- 4. 復原／重做
    btns.undo = add(getText("UI_MinidoracatMiniMap_SketchUndo"), function() tool:undo() end, nil, nil, nil)
    btns.redo = add(getText("UI_MinidoracatMiniMap_SketchRedo"), function() tool:redo() end, nil, nil, nil)
    -- 5. 分享（多人下拉）
    if isClient() then
        space()
        local sw = math.max(tm:MeasureStringX(UIFont.Small, ST.shareTitle(false)),
            tm:MeasureStringX(UIFont.Small, ST.shareTitle(true))) + 16 + 14
        local sb = add(ST.shareTitle(false), ST.onShareBtnClick, sw, nil, nil)
        sb.onmousedown = ST.onShareBtnMouseDown
        sb.render = ST.renderShareBtn
        btns.share = sb
    end
    space()
    -- 6. 清除全部（紅色，可復原、不加確認）＋離開
    btns.clear = add(getText("UI_MinidoracatMiniMap_SketchClear"), function() tool:clearAll() end, nil, nil, nil)
    btns.clear.backgroundColor = C.DANGER_BG
    btns.clear.backgroundColorMouseOver = C.DANGER_HOVER
    btns.clear.borderColor = C.DANGER_BORDER
    btns.clear.textColor = C.DANGER_TEXT
    btns.exit = add(getText("UI_MinidoracatMiniMap_SketchExit"), function() tool:exit() end, nil, nil, nil)
    ST.applyBtnState(btns.exit, true)
    if wrapped and not compact then return ST.makeBar(tool, true) end

    local hintY = rowTop + rowMaxH + 6
    local contentW = rowW + pad
    local hintKbd, hintPad = getText("UI_MinidoracatMiniMap_SketchHint"), getText("UI_MinidoracatMiniMap_SketchHintPad")
    local hintKbdW = tm:MeasureStringX(UIFont.Small, hintKbd) + pad * 2
    local hintPadW = tm:MeasureStringX(UIFont.Small, hintPad) + pad * 2
    local w = math.max(contentW, hintKbdW, hintPadW)
    if w > map.width - 20 then w = map.width - 20 end
    -- 兩種說明照較多行的那種留高，切換輸入裝置時工具列不跳
    bar.hintTextW = w - pad * 2
    local hintN = math.max(#ST.wrapHint(hintKbd, bar.hintTextW), #ST.wrapHint(hintPad, bar.hintTextW), 1)
    if w > contentW then
        local shift = math.floor((w - contentW) / 2)
        for k = 1, #allBtns do allBtns[k]:setX(allBtns[k].x + shift) end
    end
    bar:setWidth(w)
    bar:setHeight(hintY + fh * hintN + 8)
    bar:setX(math.floor((map.width - w) / 2))
    bar.hintY, bar.fontH = hintY, fh
    ST.syncBarHint(bar)
    bar.prerender = barPrerender
    bar.render = ST.renderBar
    map:addChild(bar)
    tool.bar = bar
end

--------------------------------------------------------------------------------
-- 手把 X：手繪選單（_WorldMapNav.lua 的 ISWorldMap.onJoypadDown 包裝只在本工具作用中時轉來）
--------------------------------------------------------------------------------
function ST.menuDo(tool, op, arg)
    if op == "mode" then tool:setMode(arg)
    elseif op == "color" then tool:setColor(arg)
    elseif op == "width" then tool:setWidth(arg)
    elseif op == "undo" then tool:undo()
    elseif op == "redo" then tool:redo()
    elseif op == "clear" then tool:clearAll()
    elseif op == "share" then tool:toggleShare()
    elseif op == "exit" then tool:exit()
    end
end
-- 回選單的項目 { text, op, arg, off（灰掉的原因文字） }（離線測試直接看）
function ST.menuItems(tool)
    local inv, P = tool.inv or tool:refreshInv(), tool.prefs
    local items = {}
    local function add(text, op, arg, off) items[#items + 1] = { text = text, op = op, arg = arg, off = off } end
    for _, mode in ipairs({ "pen", "line", "erase" }) do
        local off
        if mode == "erase" and not inv.canErase then off = getText("Tooltip_Map_CantErase") end
        if mode ~= "erase" and not inv.canWrite then off = getText("UI_MinidoracatMiniMap_SketchNeedPen") end
        add(getText(ST.MODE_KEYS[mode]), "mode", mode, off)
    end
    for i = 1, #Core.Sketch.COLORS do
        add(getText("UI_MinidoracatMiniMap_SketchColor" .. i), "color", i, not inv.have[i] and getText(ST.COLOR_TIPS[i]) or nil)
    end
    for i = 1, 3 do add(getText(ST.WIDTH_KEYS[i]), "width", i) end
    add(getText("UI_MinidoracatMiniMap_SketchUndo"), "undo", nil, #tool.undoStack == 0 and "" or nil)
    add(getText("UI_MinidoracatMiniMap_SketchRedo"), "redo", nil, #tool.redoStack == 0 and "" or nil)
    add(getText("UI_MinidoracatMiniMap_SketchClear"), "clear", nil, not inv.canErase and getText("Tooltip_Map_CantErase") or nil)
    if isClient() then
        local avail, whyKey = false, nil
        if Core.sketchShareAvailable then avail, whyKey = Core.sketchShareAvailable(tool.pn) end
        add(ST.shareTitle(P.share and avail == true), "share", nil, avail ~= true and whyKey and getText(whyKey) or nil)
    end
    add(getText("UI_MinidoracatMiniMap_SketchExit"), "exit")
    return items
end
Core.sketchPadMenu = function(map, joypadData)
    local tool = Core.sketchToolOf(map)
    if not tool then return false end
    if tool.padDown then
        tool.padDown = false
        tool:finishStroke()
    end
    local pn = tool.pn or 0
    local cx, cy = tool:center()
    local menu = ISContextMenu.get(pn, cx + map:getAbsoluteX(), cy + map:getAbsoluteY())
    if not menu then return false end
    local items = ST.menuItems(tool)
    for k = 1, #items do
        local it = items[k]
        local opt = menu:addOption(it.text, tool, ST.menuDo, it.op, it.arg)
        if it.off then
            opt.notAvailable = true
            if it.off ~= "" and Core.navMenuLock then Core.navMenuLock(opt, it.off) end
        end
    end
    if JoypadState and JoypadState.players[pn + 1] then
        menu.origin = map
        menu.mouseOver = 1
        setJoypadFocus(pn, menu)
    end
    return true
end

--------------------------------------------------------------------------------
-- 地圖上的工具畫面（_WorldMapNav.lua 世界地圖 prerender 在導航之後呼叫）：正在畫的那一筆、橡皮擦圈
--------------------------------------------------------------------------------
Core.sketchToolOf = function(map)
    local sym = map and map.symbolsUI
    local tool = sym and sym.currentTool
    if tool and getmetatable(tool) == Tool then return tool end
    return nil
end

function Tool:drawOverlay()
    local map, api = self.mapUI, self.mapAPI
    local cur = self.cur
    if cur then
        local SKm = SK()
        local col = SKm.COLORS[self.prefs.c] or SKm.COLORS[1]
        local hw = (SKm.WPX[self.prefs.w] or 4) / 2
        local acx, acy = math.floor(cur.pts[1]), math.floor(cur.pts[2])
        local p0x, p0y, sxx, sxy, syx, syy = Core.deriveAffine(api, acx, acy)
        local jo = map.javaObject
        local pts = cur.pts
        local function at(i)
            local dx, dy = pts[i * 2 - 1] - acx, pts[i * 2] - acy
            return p0x + dx * sxx + dy * syx, p0y + dx * sxy + dy * syy
        end
        local lx, ly = at(1)
        if cur.np == 1 then
            SKm.seg(jo, lx - hw, ly, lx + hw, ly, hw, col, 1)
        else
            map:setStencilRect(0, 0, map.width, map.height)
            local ok, err = pcall(function()
                for i = 2, cur.np do
                    local x, y = at(i)
                    SKm.seg(jo, lx, ly, x, y, hw, col, 1)
                    lx, ly = x, y
                end
            end)
            map:clearStencilRect()
            if not ok then error(err, 0) end
        end
    end
    if self.prefs.mode == "erase" then
        local x, y = self:cursor()
        local r, seg = ST.ERASER_PX, 20
        local px, py = x + r, y
        for k = 1, seg do
            local t = k / seg * 2 * math.pi
            local nx, ny = x + r * math.cos(t), y + r * math.sin(t)
            map:drawLine(nil, px, py, nx, ny, 1, 1, 1, 1, 1)
            px, py = nx, ny
        end
    end
end

Core.sketchToolDraw = function(map)
    local tool = Core.sketchToolOf(map)
    if tool then tool:drawOverlay() end
end

-- 按鈕列筆鈕：開這位玩家的世界地圖並開工具；工具已經開著＝關掉
Core.sketchToolStart = function(pn)
    pn = pn or 0
    if not getSpecificPlayer(pn) then return false end
    local map = ISWorldMap_instance
    if not (map and map:isVisible() and map.playerNum == pn) then
        if not (ISWorldMap and ISWorldMap.ShowWorldMap) then return false end
        ISWorldMap.ShowWorldMap(pn)
        map = ISWorldMap_instance
        if not (map and map:isVisible()) then return false end
    end
    local sym = map.symbolsUI
    if not (sym and sym.setCurrentTool) then return false end
    local open = Core.sketchToolOf(map)
    if open then
        open:exit()
        return true
    end
    SK().ensure(pn)
    local tool = Tool:new(sym)
    tool.pn, tool.prefs = pn, ST.prefsOf(pn)
    sym:setCurrentTool(tool)
    if JoypadState and JoypadState.players[pn + 1] then setJoypadFocus(pn, map) end
    return true
end
