-- 穿透模式（GhostMode）離線回歸測試：gate 契約＋applyGhost 清理面。
-- 仿 test_key_migration.lua：抽 _Ghost.lua 標記區段→補最小 stub→組裝離線跑。
-- 核心不變量：gate 在 ghost 時「必須 return false 不是 nil」——UIElement.java
-- 右鍵收尾對 nil 是無條件消費，改成裸 return 會讓右鍵從穿透翻轉成消費且症狀隱晦。
-- 用法：lua scripts/test_ghost_gate.lua
local ghostPath = arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_Ghost.lua"

local function readSource(path)
    local file = assert(io.open(path, "rb"))
    local content = file:read("*a"):gsub("\r\n", "\n")
    file:close()
    return content
end
local source = readSource(ghostPath)
local compile = loadstring or load

--------------------------------------------------------------------------------
-- gate 契約：ghost 回 false 且不呼叫 orig；非 ghost 原樣轉發（含 nil）；
-- orig 缺失時回 false（≠nil）；class nil 不炸
--------------------------------------------------------------------------------
local gateBody = assert(source:match(
    "%-%- test:ghost%-gate:start\n(.-)\n%-%- test:ghost%-gate:end"),
    "找不到 ghost-gate 測試區段")
-- 注意：長字串 [=[ 後的首個換行會被 Lua 吃掉，body 與 suffix 之間須補顯式 "\n"
-- marker 涵蓋 gate 函式＋GATED 佈線迴圈（三 class × 五事件）：prelude 提供三個
-- class stub，佈線在抽取執行時真的跑——漏列 class/handler 會被 G6 抓到
local gateChunk = assert(compile([=[
local ghostOn = false
local function isGhost() return ghostOn end
-- 三個 class 都有回 true 的原版 handler：G7 靠它分辨「放行到原 handler」與「穿透回 false」
local ISMiniMapInner = { onMouseDown = function() return true end } -- 原版主動消費代表
local ISMiniMapOuter = { onMouseDown = function() return true end }
local ISMiniMapTitleBar = { onMouseDown = function() return true end }
]=] .. gateBody .. "\n" .. [=[
return {
    classes = { inner = ISMiniMapInner, outer = ISMiniMapOuter, titleBar = ISMiniMapTitleBar },
    GATED = GATED,
    gate = gate,
    setGhost = function(v) ghostOn = v end,
}
]=], "ghost-gate"))()

local calls
local class = {}
function class.onMouseDown(self, x, y)
    calls[#calls + 1] = { x = x, y = y }
    return true
end
class.onRightMouseUp = nil -- 原本不存在的 handler

gateChunk.gate(class, "onMouseDown")
gateChunk.gate(class, "onRightMouseUp")
gateChunk.gate(nil, "onMouseDown") -- G4: class nil 不炸

-- G1: ghost on → 回 false（明確 false，非 nil）且不呼叫 orig
calls = {}
gateChunk.setGhost(true)
local r = class.onMouseDown({}, 1, 2)
assert(r == false, "G1: ghost 時必須 return false（不是 nil/true）")
assert(#calls == 0, "G1: ghost 時不得呼叫 orig")

-- G2: ghost off → 轉發引數與回傳值
gateChunk.setGhost(false)
r = class.onMouseDown({}, 7, 9)
assert(r == true, "G2: 非 ghost 須回傳 orig 的值")
assert(#calls == 1 and calls[1].x == 7 and calls[1].y == 9, "G2: 引數須原樣轉發")

-- G3: orig 缺失＋非 ghost → 回 false（與未定義在 Java 路徑同義；不得回 nil）
r = class.onRightMouseUp({}, 0, 0)
assert(r == false, "G3: orig 缺失時必須 return false（不是 nil）")

-- G5: orig 回 nil 的語意保留（原版 onMouseUp 常回 nil→由 consume 旗標決定）
class.onMouseUpNilOrig = function(self) return nil end
gateChunk.gate(class, "onMouseUpNilOrig")
r = class.onMouseUpNilOrig({})
assert(r == nil, "G5: orig 回 nil 須原樣轉發（不得變 false）")

-- G6: 佈線覆蓋面——三 class × 五事件共 15 個 slot 全部被 gate 換上、ghost 時回 false；
--     inner 的原版 onMouseDown（回 true）在非 ghost 時仍原樣轉發。own＝本 MOD 自己的小地圖
--     （原版 outer 的 inner：parent.inner 是自己）
local own = {}
own.parent = { inner = own }
assert(#gateChunk.GATED == 5, "G6: GATED 清單須為五事件")
for cname, cls in pairs(gateChunk.classes) do
    for _, ev in ipairs(gateChunk.GATED) do
        assert(type(cls[ev]) == "function", "G6: " .. cname .. "." .. ev .. " 未被 gate 佈線")
        gateChunk.setGhost(true)
        assert(cls[ev](own) == false, "G6: ghost 時 " .. cname .. "." .. ev .. " 須回 false")
    end
end
gateChunk.setGhost(false)
assert(gateChunk.classes.inner.onMouseDown(own) == true, "G6: 非 ghost 時 inner 原版 handler 須生效")

-- G7: 別的 MOD 自己 new 的獨立 inner（沒有 parent，或 parent.inner 不是自己；例：Navigator 導航螢幕）
--     穿透開著也交給原 handler——不放行的話那張地圖拖不動、右鍵選單出不來；outer／titleBar 沒有這條
--     放行（守衛誤接到它們就會回 true）
local lone, adopted = {}, { parent = { inner = {} } }
gateChunk.setGhost(true)
assert(gateChunk.classes.inner.onMouseDown(lone) == true, "G7: 沒有 parent 的 inner 須走原 handler")
assert(gateChunk.classes.inner.onMouseDown(adopted) == true, "G7: parent.inner 不是自己的 inner 須走原 handler")
assert(gateChunk.classes.inner.onMouseUp(lone) == false, "G7: 獨立 inner 原 handler 缺失仍回 false（不是 nil）")
assert(gateChunk.classes.outer.onMouseDown(lone) == false and gateChunk.classes.titleBar.onMouseDown(lone) == false,
    "G7: outer／titleBar 穿透時一律回 false")
gateChunk.setGhost(false)

--------------------------------------------------------------------------------
-- applyGhost 清理面：want 旗標只動 inner；進穿透清 inner/titleBar 拖曳、
-- 右鍵旗標、freelook、capture；nil 引數＝套全玩家＋cancelResize
--------------------------------------------------------------------------------
local applyBody = assert(source:match(
    "%-%- test:ghost%-apply:start\n(.-)\n%-%- test:ghost%-apply:end"),
    "找不到 ghost-apply 測試區段")

local function mkPart(name, rec, want0)
    local p = { dragging = true, rightMouseDown = true, _minidoracatFreelook = true,
        _want = want0 }
    function p:isWantMouseEvents() return self._want end
    function p:setWantMouseEvents(v)
        self._want = v
        rec[name .. ".want"] = v
    end
    p.setCapture = function(self, v) rec[name .. ".capture"] = v end
    return p
end
-- outer 本身也是 part（stale picker 修正：全組都要放行）；bottomPanel 原值 false
-- 驗證快照忠實還原（不得硬編 true）
local function mkMM(rec)
    local mm = mkPart("outer", rec, true)
    mm.inner = mkPart("inner", rec, true)
    mm.inner.parent = mm -- 原版 outer:createChildren 的 addChild（ISMiniMap.lua:406-409）
    mm.titleBar = mkPart("titleBar", rec, true)
    mm.bottomPanel = mkPart("bottomPanel", rec, false)
    return mm
end

local applyEnv = [=[
local printed = {}
local function print(msg) printed[#printed + 1] = tostring(msg) end
local fakeNow = 0 -- 假時鐘：重試節流（retryAt）測試用
local function getTimestampMs() return fakeNow end
local ghostOn = true
local sliderVal = 50
local function isGhost() return ghostOn end
local function getSliderValue(id, d, mn, mx) return sliderVal end
local Core = {
    chromeCalls = 0, cancelCalls = 0,
}
Core.applyChromeOpacity = function() Core.chromeCalls = Core.chromeCalls + 1 end
Core.cancelResize = function() Core.cancelCalls = Core.cancelCalls + 1 end
local minimaps = {}
local function getPlayerMiniMap(pn) return minimaps[pn] end
]=]
local applyChunk = assert(compile(applyEnv .. applyBody .. "\n" .. [=[
return {
    applyGhost = applyGhost,
    ghostFrameTick = ghostFrameTick,
    Core = Core,
    printed = printed,
    setGhost = function(v) ghostOn = v end,
    setMiniMaps = function(t) minimaps = t end,
    setSlider = function(v) sliderVal = v end,
    setNow = function(v) fakeNow = v end,
}
]=], "ghost-apply"))()

-- A1: 進穿透（mm 給定）：全組（outer/inner/titleBar/bottomPanel）want=false
--     （stale picker 修正——outer 消費 mouse-move 會讓世界指向不更新）＋原值快照；
--     拖曳/右鍵旗標/freelook/capture 全清（黏鼠 bug 防線）
local rec = {}
local mm = mkMM(rec)
applyChunk.setGhost(true)
applyChunk.applyGhost(mm)
assert(rec["outer.want"] == false and rec["inner.want"] == false
    and rec["titleBar.want"] == false and rec["bottomPanel.want"] == false,
    "A1: 全組須 setWantMouseEvents(false)（僅設 inner＝outer 吃 mouse-move、stale picker）")
assert(mm._minidoracatWantMouse == true and mm.bottomPanel._minidoracatWantMouse == false,
    "A1: 原值須快照（bottomPanel 原 false 也要照實記）")
assert(mm.inner.dragging == false and mm.inner.rightMouseDown == false
    and mm.inner._minidoracatFreelook == nil, "A1: inner 手勢殘留須清")
assert(mm.titleBar.dragging == false, "A1: titleBar.dragging 須清（黏鼠 bug）")
assert(rec["inner.capture"] == false and rec["titleBar.capture"] == false,
    "A1: inner/titleBar capture 須釋放")
assert(applyChunk.Core.chromeCalls == 1, "A1: 須重套 applyChromeOpacity")

-- A2a: 退出穿透（同一 mm）：want 依快照忠實還原（inner→true、bottomPanel→false，
--      不得硬編 true）、快照欄位清除
applyChunk.setGhost(false)
applyChunk.applyGhost(mm)
assert(mm.inner._want == true and mm._want == true and mm.titleBar._want == true,
    "A2a: 原值 true 的元件須還原 true")
assert(mm.bottomPanel._want == false, "A2a: 原值 false 的元件須還原 false（非硬編 true）")
assert(mm._minidoracatWantMouse == nil, "A2a: 快照欄位須清除")

-- A2b: 從未進過穿透的 mm 在 ghost off 下：不動 want、不清手勢
rec = {}
mm = mkMM(rec)
applyChunk.applyGhost(mm)
assert(rec["inner.want"] == nil, "A2b: 未進過穿透不得動 want 旗標")
assert(mm.inner.dragging == true and mm.titleBar.dragging == true,
    "A2b: 非進穿透不得清拖曳狀態")

-- A3: nil 引數＝套所有現存小地圖＋進穿透時 cancelResize
rec = {}
local mm0, mm2 = mkMM(rec), { inner = mkPart("inner2", rec, true) }
applyChunk.setMiniMaps({ [0] = mm0, [2] = mm2 })
applyChunk.setGhost(true)
local before = applyChunk.Core.cancelCalls
applyChunk.applyGhost(nil)
assert(rec["inner.want"] == false and rec["inner2.want"] == false,
    "A3: nil 引數須套用到所有現存小地圖（分割畫面 P2+）")
assert(applyChunk.Core.cancelCalls == before + 1, "A3: 進穿透須 cancelResize")

--------------------------------------------------------------------------------
-- 地圖本體壓暗（dimMapBody，分層策略）：內容層（pyramid/text）×0.5、被蓋住的
-- polygon 與底紙/背景歸零（疊層不透明度相乘累積＝奶霧感的根因）、向量模式
-- （無 pyramid）polygon 即內容 ×0.5；RGB 不動、快照還原、冪等不複利、
-- 無 fill 存取器的層（Line）pcall 跳過不炸
--------------------------------------------------------------------------------
local function mkLayer(count, alpha0, kind, id)
    local L = { fills = {}, n = count }
    for i = 0, count - 1 do
        L.fills[i] = { r = 10 + i, g = 20 + i, b = 30 + i, a = alpha0 }
    end
    function L:getFillStops() return self.n end
    function L:getFillRed(i) return self.fills[i].r end
    function L:getFillGreen(i) return self.fills[i].g end
    function L:getFillBlue(i) return self.fills[i].b end
    function L:getFillAlpha(i) return self.fills[i].a end
    function L:setFillRGBA(i, r, g, b, a)
        local f = self.fills[i]
        f.r, f.g, f.b, f.a = r, g, b, a
    end
    -- 分類走 layer:getTypeString()（"Pyramid"/"Texture"/"Text"/"Polygon"/"Line"；
    -- 引擎穩定型別字串，Kahlua 免探測缺失 method）；快照鍵走 getID()
    function L:getTypeString() return kind end
    function L:getID() return id end
    return L
end
local pyr = mkLayer(2, 255, "Pyramid", "pyr1")
local txt = mkLayer(1, 200, "Text", "txt1")
local poly = mkLayer(1, 255, "Polygon", "poly1")
local paper = mkLayer(1, 255, "Texture", "paper1") -- 底紙/背景 texture
local lineLayer = { getTypeString = function() return "Line" end,
    getID = function() return "line1" end } -- Line：分類 skip、完全不碰
local function mkStyle(layers)
    return {
        getLayerCount = function() return #layers + 1 end, -- 0-based：n = #+1
        getLayerByIndex = function(_, i) return layers[i] end,
    }
end
-- mapAPI stub：底紙/未探索遮罩三方法記錄最後一次呼叫的 alpha 與未探索 rgb
-- （引擎 shader 不吃未探索 col.a——worldMapVisited.frag:13，穿透以 rgb×滑條暗化）
local function mkMapAPI(style)
    local A = { calls = {} }
    A.getStyleAPI = function() return style end
    A.setBackgroundRGBA = function(_, r, g, b, a) A.calls.bg = a end
    A.setUnvisitedRGBA = function(_, r, g, b, a) A.calls.uv = a; A.calls.uvR = r end
    A.setUnvisitedGridRGBA = function(_, r, g, b, a) A.calls.uvg = a; A.calls.uvgR = r end
    return A
end
rec = {}
local mmD = mkMM(rec)
local apiD = mkMapAPI(mkStyle({ [0] = paper, [1] = poly, [2] = lineLayer, [3] = txt, [4] = pyr }))
mmD.inner.mapAPI = apiD

-- A4: 進穿透（圖片模式）：pyramid 255→128、text 200→100、polygon→0、底紙→0、
--     背景→0；RGB 保留；冪等不複利
applyChunk.setGhost(true)
applyChunk.applyGhost(mmD)
assert(pyr.fills[0].a == 128 and pyr.fills[1].a == 128, "A4: pyramid＝內容層 ×0.5")
assert(txt.fills[0].a == 100, "A4: text ×0.5")
assert(poly.fills[0].a == 0, "A4: polygon 被 pyramid 蓋住＝歸零（防疊層累積）")
assert(paper.fills[0].a == 0, "A4: 底紙 texture 歸零")
assert(pyr.fills[0].r == 10 and pyr.fills[1].g == 21, "A4: RGB 不得變動")
assert(apiD.calls.bg == 0, "A4: 底紙 quad setBackgroundRGBA alpha 須歸零（第一死點）")
assert(apiD.calls.uv == 0.5 and apiD.calls.uvg == 0.5, "A4: 未探索遮罩 alpha 須壓 0.5")
local UV_BASE = (219 / 255) * 0.915 -- BG_R×0.915（Ghost.lua 常數）
assert(math.abs(apiD.calls.uvR - UV_BASE * 0.5) < 1e-9,
    "A4: 未探索 rgb 須 ×滑條值（shader 不吃 col.a——worldMapVisited.frag:13）")
assert(math.abs(apiD.calls.uvgR - (219 / 255) * 0.777) < 1e-9,
    "A4: 網格 rgb 不縮放（grid shader 吃 col.a——worldMapGrid.frag:15）")
applyChunk.applyGhost(mmD) -- 第二次套用（多入口重複呼叫）
assert(pyr.fills[0].a == 128, "A4: 冪等——重複套用不得複利遞減")

-- A5: 退出＝全數還原、快照清除
applyChunk.setGhost(false)
applyChunk.applyGhost(mmD)
assert(pyr.fills[0].a == 255 and txt.fills[0].a == 200
    and poly.fills[0].a == 255 and paper.fills[0].a == 255, "A5: alpha 須還原快照值")
assert(apiD.calls.bg == 1.0 and apiD.calls.uv == 1.0 and apiD.calls.uvg == 1.0,
    "A5: 底紙/未探索遮罩須還原 vanilla alpha=1.0")
assert(mmD.inner._minidoracatGhostSnap == nil, "A5: 快照須清除")

-- A6: 向量模式（無 pyramid）：polygon 即內容 ×0.5、底紙仍歸零
local poly2, paper2 = mkLayer(1, 255, "Polygon", "p2"), mkLayer(1, 255, "Texture", "pa2")
rec = {}
local mmV = mkMM(rec)
mmV.inner.mapAPI = mkMapAPI(mkStyle({ [0] = paper2, [1] = poly2 }))
applyChunk.setGhost(true)
applyChunk.applyGhost(mmV)
assert(poly2.fills[0].a == 128, "A6: 向量模式 polygon＝內容 ×0.5")
assert(paper2.fills[0].a == 0, "A6: 向量模式底紙仍歸零")

-- A7: 滑條改動＝先還原再以新值重壓（穿透中調整即時生效、不複利）
applyChunk.setSlider(20)
applyChunk.applyGhost(mmV)
assert(poly2.fills[0].a == 51, "A7: 滑條 20% 須以原值重壓（255×0.2=51，非 128×0.2）")
applyChunk.setGhost(false)
applyChunk.applyGhost(mmV)
assert(poly2.fills[0].a == 255, "A7: 滑條改動後退出仍還原原始值")
-- A7b: 房子上色（_Tint.lua）也是 Texture 層，濃度由它自己乘 ghostMapAlpha：不可跟著底紙歸零
do
    local tint = mkLayer(2, 130, "Texture", "minidoracat_tint_1")
    local mmT = mkMM({})
    mmT.inner.mapAPI = mkMapAPI(mkStyle({ [0] = mkLayer(1, 255, "Texture", "pa3"), [1] = tint }))
    applyChunk.setGhost(true)
    applyChunk.applyGhost(mmT)
    assert(tint.fills[0].a == 130 and tint.fills[1].a == 130, "A7b: 上色層不歸這裡管")
    applyChunk.setGhost(false)
    applyChunk.applyGhost(mmT)
end
applyChunk.setSlider(50)

-- A8: in-place 重掛（index 漂移）：快照鍵＝getID，layer 順序調換後退出仍還原到
--     「正確的那一層」，不會把 A 層 alpha 寫進 B 層
local pyr3 = mkLayer(1, 255, "Pyramid", "p3")
local txt3 = mkLayer(1, 200, "Text", "t3")
local layers3 = { [0] = txt3, [1] = pyr3 }
rec = {}
local mmR = mkMM(rec)
mmR.inner.mapAPI = mkMapAPI(mkStyle(layers3))
applyChunk.setGhost(true)
applyChunk.applyGhost(mmR)
assert(pyr3.fills[0].a == 128 and txt3.fills[0].a == 100, "A8: 前置壓暗")
layers3[0], layers3[1] = layers3[1], layers3[0] -- 模擬第三方 in-place 重掛：index 對調
applyChunk.setGhost(false)
applyChunk.applyGhost(mmR)
assert(pyr3.fills[0].a == 255 and txt3.fills[0].a == 200,
    "A8: index 對調後仍須以 id 反查還原（255/200，不得互換成 200/255 系錯值）")

-- A9: ghostFrameTick 自癒——無快照（Recreate 後/applyGhost 套到 stale 實例/曾靜默
--     跳過）＋穿透中 → 現場補壓＋每幀重壓 bg/未探索遮罩（實測回歸：穿透開著
--     卻整片不透明、影像層看似消失）
applyChunk.setSlider(50)
local pyr9 = mkLayer(1, 255, "Pyramid", "p9")
local paper9 = mkLayer(1, 255, "Texture", "pa9")
rec = {}
local mmH = mkMM(rec)
mmH.inner.mapAPI = mkMapAPI(mkStyle({ [0] = paper9, [1] = pyr9 }))
applyChunk.setGhost(true)
applyChunk.ghostFrameTick(mmH.inner)
assert(pyr9.fills[0].a == 128 and paper9.fills[0].a == 0, "A9: 自癒須現場壓暗")
assert(mmH.inner._minidoracatGhostSnap ~= nil, "A9: 自癒須建立快照")
assert(mmH.inner.mapAPI.calls.bg == 0 and mmH.inner.mapAPI.calls.uv == 0.5,
    "A9: tick 須重壓底紙 quad 與未探索遮罩")
assert(math.abs(mmH.inner.mapAPI.calls.uvR - (219 / 255) * 0.915 * 0.5) < 1e-9,
    "A9: tick 未探索 rgb 須 ×滑條值")

-- A10: 掛載重建失效契約（主檔 applyMiniMapPyramids 清 alphaUsed）：重建層以全
--      alpha 掛回 → tick 先還原再以現值重壓
pyr9.fills[0].a = 255 -- 模擬 mountPyramidLayers 拆掛重建
mmH.inner._minidoracatGhostSnap.alphaUsed = nil
applyChunk.ghostFrameTick(mmH.inner)
assert(pyr9.fills[0].a == 128, "A10: 重掛失效後 tick 須重壓 pyramid")
assert(paper9.fills[0].a == 0, "A10: 重掛失效後 texture 仍歸零")

-- A11: 穿透已關但殘留快照（漏套退場路徑）→ tick 收斂還原＋清快照
applyChunk.setGhost(false)
applyChunk.ghostFrameTick(mmH.inner)
assert(pyr9.fills[0].a == 255 and paper9.fills[0].a == 255, "A11: 退場收斂須還原")
assert(mmH.inner._minidoracatGhostSnap == nil, "A11: 還原成功須清快照")

-- A12: 寫入中途失敗（多 stop 層第 2 stop 拋錯）：先照後寫＝整層快照在手；
--      alphaUsed 被清（強制下幀重試）＋log-once；修好後 tick 收斂重壓
local failing = mkLayer(2, 255, "Pyramid", "pf")
local origSet = failing.setFillRGBA
failing.setFillRGBA = function(self, i, r, g, b, a)
    if i == 1 then error("injected setFillRGBA failure") end
    origSet(self, i, r, g, b, a)
end
rec = {}
local mmF = mkMM(rec)
mmF.inner.mapAPI = mkMapAPI(mkStyle({ [0] = failing }))
applyChunk.setGhost(true)
applyChunk.applyGhost(mmF)
local snapF = mmF.inner._minidoracatGhostSnap
assert(snapF and snapF.layers.pf and snapF.layers.pf[0] == 255 and snapF.layers.pf[1] == 255,
    "A12: 寫入失敗仍須有整層快照（先照後寫，不得丟憑證）")
assert(failing.fills[0].a == 128, "A12: 失敗前已寫入的 stop 保持壓暗值（快照可還原）")
assert(snapF.alphaUsed == nil, "A12: 部分壓暗須清 alphaUsed（強制重試）")
assert(applyChunk.printed[1]
    and applyChunk.printed[1]:find("dim layer write failed", 1, true),
    "A12: 寫入失敗須 log-once 進 console")
failing.setFillRGBA = origSet -- 修好：節流窗內 tick 不重試、跨窗後收斂（先還原再重壓）
applyChunk.ghostFrameTick(mmF.inner)
assert(failing.fills[1].a == 255, "A12: 節流窗內不得重試（每幀重試風暴防護）")
applyChunk.setNow(1001) -- 跨過 1s 節流窗
applyChunk.ghostFrameTick(mmF.inner)
assert(failing.fills[0].a == 128 and failing.fills[1].a == 128, "A12: 修復後跨節流窗 tick 須收斂重壓")

-- A13: 還原失敗：快照必須保留（清掉＝該層永久卡在壓暗值）＋獨立旗標 log-once；
--      修好後跨節流窗重試成功才清快照
failing.setFillRGBA = function() error("injected restore failure") end
applyChunk.setGhost(false)
applyChunk.setNow(2002) -- 跨過 A12 失敗設下的節流窗，讓還原真的執行
applyChunk.ghostFrameTick(mmF.inner)
assert(mmF.inner._minidoracatGhostSnap ~= nil, "A13: 還原失敗須保留快照供重試")
assert(#applyChunk.printed == 2
    and applyChunk.printed[2]:find("restore layer failed", 1, true),
    "A13: 還原失敗須獨立旗標 log-once（不得被寫入失敗旗標靜音）")
applyChunk.ghostFrameTick(mmF.inner)
assert(#applyChunk.printed == 2, "A13: log-once——重試不得刷屏")
failing.setFillRGBA = origSet
applyChunk.setNow(3003) -- 跨節流窗
applyChunk.ghostFrameTick(mmF.inner)
assert(failing.fills[0].a == 255 and failing.fills[1].a == 255, "A13: 重試後須還原")
assert(mmF.inner._minidoracatGhostSnap == nil, "A13: 還原成功後才清快照")

-- A14: 分類失敗（getTypeString 拋錯）：pyramid 誤 skip 留 255、pyramidFound 誤 false
--      使 polygon 誤當內容被壓；dimIncomplete → 修好後跨節流窗收斂成正確分層
local badType = mkLayer(1, 255, "Pyramid", "bt")
local origTS = badType.getTypeString
badType.getTypeString = function() error("injected classify failure") end
local poly14 = mkLayer(1, 255, "Polygon", "po14")
rec = {}
local mmC = mkMM(rec)
mmC.inner.mapAPI = mkMapAPI(mkStyle({ [0] = badType, [1] = poly14 }))
applyChunk.setGhost(true)
applyChunk.applyGhost(mmC)
assert(badType.fills[0].a == 255, "A14: 分類失敗層本輪不得被寫入")
assert(poly14.fills[0].a == 128, "A14: pyramidFound 誤 false 時 polygon 被誤當內容（現狀行為）")
assert(mmC.inner._minidoracatGhostSnap.alphaUsed == nil, "A14: 分類失敗須清 alphaUsed（強制重試）")
badType.getTypeString = origTS -- 修好：跨節流窗後 tick 收斂
applyChunk.setNow(4004)
applyChunk.ghostFrameTick(mmC.inner)
assert(badType.fills[0].a == 128, "A14: 收斂後 pyramid 依滑條壓暗")
assert(poly14.fills[0].a == 0, "A14: 收斂後 polygon 歸零（被 pyramid 蓋住）")

-- A15: 快照「前」拋錯（getLayerCount 缺失類）：snap 不存在、retryAt 無處寫——
--      節流改走 inner._minidoracatGhostRetryAt；同窗只嘗試一次、跨窗重試、
--      修好後自癒建快照並清 inner 欄位（codex review 抓出的節流繞過）
local probeCount = 0
local badSt = { getLayerCount = function() probeCount = probeCount + 1; error("injected style failure") end }
rec = {}
local mmE = mkMM(rec)
mmE.inner.mapAPI = { getStyleAPI = function() return badSt end }
applyChunk.setGhost(true)
applyChunk.setNow(5005)
applyChunk.ghostFrameTick(mmE.inner)
applyChunk.ghostFrameTick(mmE.inner)
assert(probeCount == 1, "A15: 同節流窗內只得嘗試一次（實得 " .. probeCount .. "）")
assert(mmE.inner._minidoracatGhostRetryAt == 6005, "A15: 無快照拋錯須寫 inner 節流欄位")
applyChunk.setNow(6006)
applyChunk.ghostFrameTick(mmE.inner)
assert(probeCount == 2, "A15: 跨節流窗須重試")
local pyr15 = mkLayer(1, 255, "Pyramid", "p15")
mmE.inner.mapAPI = mkMapAPI(mkStyle({ [0] = pyr15 }))
applyChunk.setNow(7007)
applyChunk.ghostFrameTick(mmE.inner)
assert(pyr15.fills[0].a == 128 and mmE.inner._minidoracatGhostSnap ~= nil, "A15: 修復後自癒補壓")
assert(mmE.inner._minidoracatGhostRetryAt == nil, "A15: 建到快照須清 inner 節流欄位")

-- A16: 別的 MOD 的獨立 inner（沒有 parent；例：Navigator 導航螢幕）穿透開著 tick 也不壓暗、不建快照、
--      不碰底紙與未探索遮罩；同一個 inner 成為某個 outer 的 inner 後照常壓暗
local pyr16 = mkLayer(1, 255, "Pyramid", "p16")
local lone16 = mkPart("lone", {}, true)
lone16.mapAPI = mkMapAPI(mkStyle({ [0] = pyr16 }))
applyChunk.ghostFrameTick(lone16)
assert(pyr16.fills[0].a == 255 and lone16._minidoracatGhostSnap == nil, "A16: 獨立 inner 不得被壓暗或建快照")
assert(next(lone16.mapAPI.calls) == nil, "A16: 獨立 inner 的底紙與未探索遮罩不得被改")
lone16.parent = { inner = lone16 }
applyChunk.ghostFrameTick(lone16)
assert(pyr16.fills[0].a == 128 and lone16._minidoracatGhostSnap ~= nil, "A16: 自己的小地圖照常壓暗")

-- R1: 穿透中邊緣熱區不開始縮放（_Resize.lua 的滑鼠 hook 包在 gate 外層，得自己放行）；關掉穿透照常回邊
local resizePath = ghostPath:gsub("_Ghost%.lua$", "_Resize.lua")
local edgeBody = assert(readSource(resizePath):match(
    "%-%- test:resize%-edge:start\n(.-)\n%-%- test:resize%-edge:end"), "找不到 resize-edge 測試區段")
local edgeOpts = {}
local hitEdge = assert(compile("local RESIZE_EDGE, getBoolOption = ...\n" .. edgeBody .. "\nreturn hitResizeEdge",
    "resize-edge"))(8, function(id) return edgeOpts[id] == true end)
local outerR = { width = 200, height = 200 }
assert(hitEdge(outerR, 2, 100).l == true, "R1: 平常左邊緣要回邊")
edgeOpts.GhostMode = true
assert(hitEdge(outerR, 2, 100) == nil, "R1: 穿透中邊緣不得開始縮放")

print("test_ghost_gate: OK（gate G1-G7＋清理 A1-A3＋壓暗分層 A4-A8＋收斂自癒 A9-A15＋獨立 inner A16＋邊緣放行 R1）")
