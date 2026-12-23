-- 圖層尾端守恆（layersNeedRebuild）＋掛載/自癒執行段（mountPyramidLayers）
-- 離線回歸測試。仿 test_mapdir_gate.lua：抽主檔標記區段→補最小 stub→離線跑。
-- 用法：lua scripts/test_layer_tail.lua
local mainPath = arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap.lua"

local file = assert(io.open(mainPath, "rb"))
local source = file:read("*a"):gsub("\r\n", "\n")
file:close()

local tailBody = assert(source:match(
    "%-%- test:layer%-tail:start\n(.-)\n%-%- test:layer%-tail:end"),
    "找不到 layer-tail 測試區段")
local mountBody = assert(source:match(
    "%-%- test:layer%-mount:start\n(.-)\n%-%- test:layer%-mount:end"),
    "找不到 layer-mount 測試區段")

local compile = loadstring or load
local prelude = [=[
local mountedLayerIds = {}
local logs = {}
local function log(msg) logs[#logs + 1] = msg end
]=]
local suffix = [=[
return {
    layersNeedRebuild = layersNeedRebuild,
    mountPyramidLayers = mountPyramidLayers,
    mountedLayerIds = mountedLayerIds,
    logs = logs,
    clearLogs = function() for i = #logs, 1, -1 do logs[i] = nil end end,
}
]=]
local mod = assert(compile(
    prelude .. "\n" .. tailBody .. "\n" .. mountBody .. "\n" .. suffix, "layer-tail"))()

--------------------------------------------------------------------------------
-- 一、純決策 layersNeedRebuild
--------------------------------------------------------------------------------
local need = mod.layersNeedRebuild

-- 穩態：K 層以原順序連續佔據尾端（原版 10 層＋本 MOD 3 層）＝不動
assert(not need({ 10, 11, 12 }, 13), "穩態尾端不應重掛")
-- 單層穩態
assert(not need({ 12 }, 13), "單層尾端不應重掛")
-- 空集（呼叫端已擋 entries==0，防禦性語意＝不動）
assert(not need({}, 13), "空集不應重掛")

-- 全缺（初次掛載）：index 全 -1 ＝重掛（走建層路徑）
assert(need({ -1, -1, -1 }, 10), "初次掛載應建層")
-- 部分缺層
assert(need({ 10, -1, 12 }, 13), "缺層應重掛")
-- 被壓下：向量層 append 到本 MOD 之後（藍色遮蓋窗口本尊）
assert(need({ 10, 11, 12 }, 14), "被外來層壓下應重掛")
-- 亂序：層都在但順序被打散
assert(need({ 11, 10, 12 }, 13), "亂序應重掛")
-- 不連續：中間插入他層
assert(need({ 9, 11, 12 }, 13), "不連續應重掛")
-- 單層被壓下
assert(need({ 11 }, 13), "單層被壓下應重掛")
-- -1 哨兵撞值：layerCount 小到期望值恰為 -1 時，缺層不可被誤判就位
assert(need({ -1 }, 0), "空樣式缺層應重掛")
assert(need({ -1, 0, 1 }, 2), "首層缺失不應被哨兵算術吃掉")

--------------------------------------------------------------------------------
-- 二、掛載/自癒執行段 mountPyramidLayers（fake styleAPI 打樁）
--------------------------------------------------------------------------------
-- ids 陣列＝樣式層列（index 0 起算由 fake 換算）；failOnce 注入建層失敗
local function fakeStyle(ids, opts)
    opts = opts or {}
    local S = { ids = ids }
    function S:indexOfLayer(id)
        for i, v in ipairs(self.ids) do if v == id then return i - 1 end end
        return -1
    end
    function S:getLayerCount() return #self.ids end
    function S:getLayerByIndex(i)
        local id = self.ids[i + 1]
        return id and { getID = function() return id end } or nil
    end
    function S:removeLayerById(id)
        for i, v in ipairs(self.ids) do
            if v == id then table.remove(self.ids, i) return end
        end
    end
    function S:newPyramidLayer(id)
        for _, v in ipairs(self.ids) do
            assert(v ~= id, "重複 id 進到 newPyramidLayer：去重失效（" .. id .. "）")
        end
        self.ids[#self.ids + 1] = id
        local layer = {
            setPyramidFileName = function()
                if opts.failOnce then
                    opts.failOnce = false
                    error("injected setPyramidFileName failure")
                end
            end,
            addFill = function() end,
        }
        return layer
    end
    return S
end

local function entriesOf(zips)
    local t = {}
    for _, z in ipairs(zips) do t[#t + 1] = { zip = z, path = "fake/" .. z } end
    return t
end
local VANILLA = { "forest", "pyramid-forest", "text-place", "paper" }
local function vanillaStyle(extra)
    local ids = {}
    for _, v in ipairs(VANILLA) do ids[#ids + 1] = v end
    for _, v in ipairs(extra or {}) do ids[#ids + 1] = v end
    return fakeStyle(ids)
end
local function idsEqual(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
end

-- (1) 初次掛載＋同 zip alias 去重（Chinatown 兩條同 zip）：只建一層、不撞 id、順序＝註冊序；
--     回傳 true（有拆掛重建——呼叫端據此失效穿透壓暗快照）
local st = vanillaStyle()
local rebuilt = mod.mountPyramidLayers(st, entriesOf({ "A.pyramid.zip", "B.pyramid.zip", "B.pyramid.zip", "C.pyramid.zip" }))
assert(rebuilt == true, "初掛應回傳 rebuilt=true")
assert(idsEqual(st.ids, { "forest", "pyramid-forest", "text-place", "paper",
    "minidoracat_A", "minidoracat_B", "minidoracat_C" }), "初掛結果錯：" .. table.concat(st.ids, ","))

-- (2) 冪等：同 style 連跑兩次，第二次零動作（ids 逐位元不變、無新 log）
mod.clearLogs()
local before = { table.unpack(st.ids) }
rebuilt = mod.mountPyramidLayers(st, entriesOf({ "A.pyramid.zip", "B.pyramid.zip", "C.pyramid.zip" }))
assert(rebuilt == false, "冪等重跑應回傳 rebuilt=false（不得觸發穿透快照失效）")
assert(idsEqual(st.ids, before), "冪等重跑不應動層")
assert(#mod.logs == 0, "冪等重跑不應輸出 log")

-- (3) 被外來層壓下：自癒奪回尾端、外來層被擠下、自癒證據行指認兇手
st.ids[#st.ids + 1] = "foreign_overlay"
mod.clearLogs()
rebuilt = mod.mountPyramidLayers(st, entriesOf({ "A.pyramid.zip", "B.pyramid.zip", "C.pyramid.zip" }))
assert(rebuilt == true, "自癒重掛應回傳 rebuilt=true")
assert(idsEqual(st.ids, { "forest", "pyramid-forest", "text-place", "paper", "foreign_overlay",
    "minidoracat_A", "minidoracat_B", "minidoracat_C" }), "自癒後應奪回尾端：" .. table.concat(st.ids, ","))
assert(mod.logs[1] and mod.logs[1]:find("foreign_overlay", 1, true), "自癒證據行應指認最上層 id")

-- (4) stale 清掃：entries 縮集（如 MapPackLayers 關閉）→ 舊層從該 style 移除，
--     registry 保留（另一側 style 卸載仍需要）
rebuilt = mod.mountPyramidLayers(st, entriesOf({ "A.pyramid.zip", "C.pyramid.zip" }))
assert(rebuilt == false, "stale 清掃不拆掛本 MOD 層：rebuilt=false（清掃層已卸、無需重壓）")
assert(idsEqual(st.ids, { "forest", "pyramid-forest", "text-place", "paper", "foreign_overlay",
    "minidoracat_A", "minidoracat_C" }), "縮集應清掉 stale 層：" .. table.concat(st.ids, ","))
assert(mod.mountedLayerIds["minidoracat_B"], "共用 registry 不可刪 key")

-- (5) 建層中途失敗：best-effort 全拆＋rethrow（不留「假穩態」殘層），重跑即自癒
local failOpts = { failOnce = true }
local st2 = fakeStyle({ "forest", "paper" }, failOpts)
local ok = pcall(mod.mountPyramidLayers, st2, entriesOf({ "A.pyramid.zip", "B.pyramid.zip" }))
assert(not ok, "注入失敗應 rethrow")
assert(idsEqual(st2.ids, { "forest", "paper" }), "失敗後不應殘留本 MOD 層：" .. table.concat(st2.ids, ","))
mod.mountPyramidLayers(st2, entriesOf({ "A.pyramid.zip", "B.pyramid.zip" }))
assert(idsEqual(st2.ids, { "forest", "paper", "minidoracat_A", "minidoracat_B" }), "失敗後重跑應自癒")

--------------------------------------------------------------------------------
-- 三、原版向量圖形整片被底圖蓋住時收起（Core.hideVectorLayers／imageryCovers，2026-12-24）
--------------------------------------------------------------------------------
do
    local vectorBody = assert(source:match("%-%- test:vector%-layers:start\n(.-)\n%-%- test:vector%-layers:end"),
        "找不到 vector-layers 測試區段")
    local files, mounted = {}, {}
    local Core = {}
    assert(compile("local Core, fileExists, mountedLayerIds = ...\n" .. vectorBody, "vector-layers"))(Core,
        function(p) return files[p] == true end, mounted)

    local list = {}
    local function add(kind, z)
        local layer = { z = z, kind = kind, id = "layer" .. #list }
        function layer:getID() return self.id end
        function layer:getTypeString() return self.kind end
        function layer:getMinZoom() return self.z end
        function layer:setMinZoom(v) self.z = v end
        list[#list + 1] = layer
    end
    add("Polygon", 0); add("Line", 13.5); add("Text", 0); add("Texture", 0); add("Pyramid", 0); add("Polygon", 11)
    local api = { getLayerCount = function() return #list end, getLayerByIndex = function(_, i) return list[i + 1] end }
    local function zooms()
        local t = {}
        for i, l in ipairs(list) do t[i] = string.format("%g", l.z) end
        return table.concat(t, " ")
    end
    Core.hideVectorLayers(api, true)
    assert(zooms() == "100 113.5 0 0 0 111", "收起＝只有多邊形與線的最小縮放加 100（得 " .. zooms() .. "）")
    Core.hideVectorLayers(api, true)
    assert(zooms() == "100 113.5 0 0 0 111", "重複收起不得再加（得 " .. zooms() .. "）")
    Core.hideVectorLayers(api, false)
    assert(zooms() == "0 13.5 0 0 0 11", "復原＝原值（得 " .. zooms() .. "）")
    Core.hideVectorLayers(api, false)
    assert(zooms() == "0 13.5 0 0 0 11", "沒收起時復原不得動（得 " .. zooms() .. "）")
    -- 別的 MOD 疊在我們底圖上面的線（最後那個 Polygon）：畫得出來，不收；底圖在的時候也復原得回來
    mounted["layer4"] = true
    Core.hideVectorLayers(api, true)
    assert(zooms() == "100 113.5 0 0 0 11", "只收墊在底圖下面的（得 " .. zooms() .. "）")
    Core.hideVectorLayers(api, false)
    assert(zooms() == "0 13.5 0 0 0 11", "復原＝原值（得 " .. zooms() .. "）")

    -- 收不收：載入的地圖裡，有向量地圖檔的都要有底圖。讀不出範圍的 zip（壞檔）引擎回寬度 1
    local mapAPI = { getImagePyramidWidthInSquares = function(_, path) return path == "bad" and 1 or 4000 end }
    local base = { path = "a", zip = "Muldraugh_KY.pyramid.zip", mapDir = "Muldraugh, KY" }
    files["media/maps/Muldraugh, KY/worldmap.xml"] = true
    assert(Core.imageryCovers(mapAPI, { base }, { ["Muldraugh, KY"] = 1 }), "只有原版、有底圖：收")
    assert(Core.imageryCovers(mapAPI, { base }, { ["Muldraugh, KY"] = 1, ["Rosewood, KY"] = 2 }), "沒有向量地圖檔的原版城鎮目錄不算")
    files["media/maps/ModTown/worldmap.xml"] = true
    local loaded = { ["Muldraugh, KY"] = 1, ModTown = 2 }
    assert(not Core.imageryCovers(mapAPI, { base }, loaded), "有一張 MOD 地圖沒有底圖：全部照畫")
    assert(Core.imageryCovers(mapAPI, { base, { path = "b", zip = "ModTown.pyramid.zip" } }, loaded), "MOD 地圖的底圖以檔名認目錄")
    assert(Core.imageryCovers(mapAPI, { base, { path = "b", zip = "Other.pyramid.zip", mapDir = "ModTown" } }, loaded), "或以 mapDir 認目錄")
    assert(not Core.imageryCovers(mapAPI, { base, { path = "bad", zip = "ModTown.pyramid.zip" } }, loaded), "底圖檔壞掉：不算有底圖，照畫")
    files["media/maps/ModTown/worldmap.xml"] = nil
    files["media/maps/ModTown/worldmap-forest.xml"] = true
    assert(not Core.imageryCovers(mapAPI, { base }, loaded), "只有樹林檔的 MOD 地圖也算有向量圖形")
    assert(not Core.imageryCovers(mapAPI, { base }, nil), "載入清單拿不到：照畫")
end

print("test_layer_tail: OK")
