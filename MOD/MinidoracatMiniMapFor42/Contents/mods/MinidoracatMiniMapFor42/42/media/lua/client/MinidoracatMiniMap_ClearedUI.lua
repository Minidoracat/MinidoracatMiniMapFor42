-- MinidoracatMiniMap_ClearedUI.lua — 建築「去過／已清空」的介面：角標、停留提示、地圖右鍵、世界右鍵、搜尋用的狀態字
-- 資料在 _Cleared.lua（Core.Cleared）。代碼：1 去過、2 已清空、3 隊友已清空、4 已刷新、5 翻過一部分（CL.state）；
-- 房子的顏色在 _Tint.lua。
-- 角標是預先產生的小貼圖（scripts/make_cleared_badges.py；白色形狀＋深色描邊，繪製時染色）：
-- 去過與翻過一部分＝白點、已清空＝白勾（隊友青勾）、已刷新＝綠三角，畫在圖標左上（右下是地下室角標）。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready and Core.Cleared) or Core.clearedTip then return end
local CL = Core.Cleared

local UI = {
    TEX = { "media/ui/minimap_badge_visited.png", "media/ui/minimap_badge_cleared.png",
        "media/ui/minimap_badge_cleared.png", "media/ui/minimap_badge_refreshed.png",
        "media/ui/minimap_badge_visited.png" },
    COLOR = { { 1, 1, 1 }, { 1, 1, 1 }, { 0.35, 0.9, 1 }, { 0.4, 0.95, 0.45 }, { 1, 1, 1 } },
    tex = {},
    NAME_MAX = 40,
}
CL.UI = UI
-- 五種狀態的代碼與名稱（世界地圖圖例、設定頁預覽），照玩家會遇到的先後排
Core.CLEARED_STATES = {
    { 1, "UI_MinidoracatMiniMap_ClearedLegendVisited" }, { 5, "UI_MinidoracatMiniMap_ClearedLegendPart" },
    { 2, "UI_MinidoracatMiniMap_ClearedLegendCleared" }, { 3, "UI_MinidoracatMiniMap_ClearedLegendTeam" },
    { 4, "UI_MinidoracatMiniMap_ClearedLegendRefreshed" },
}
-- 搜尋結果切成「顯示已清空」時，已清空那一列的圓點變灰（_Search.lua）
Core.CLEARED_DOT = { r = 0.5, g = 0.5, b = 0.5 }

-- 角標：size＝圖標邊長；角標約圖標的一半、夾在 [6, 12] px
Core.clearedBadge = function(el, code, ix, iy, size, a)
    local t = UI.tex[code]
    if t == nil then
        t = getTexture(UI.TEX[code]) or false
        UI.tex[code] = t
    end
    if not t then return end
    local bs = math.floor(size * 0.5)
    if bs < 6 then bs = 6 end
    if bs > 12 then bs = 12 end
    local c = UI.COLOR[code]
    el:drawTextureScaled(t, ix - 1, iy - 1, bs, bs, a, c[1], c[2], c[3])
end

-- zone 的建築外框（POI 建置時寫 bx/by/bw/bh）
function UI.box(z)
    if not z.bw then return nil end
    return { x = z.bx, y = z.by, w = z.bw, h = z.bh }
end

function UI.ago(h)
    local d = math.floor((CL.now() - h) / 24)
    if d < 1 then return getText("UI_MinidoracatMiniMap_ClearedToday") end
    if d < 2 then return getText("UI_MinidoracatMiniMap_ClearedYesterday") end
    return getText("UI_MinidoracatMiniMap_ClearedDaysAgo", string.format("%d", d))
end

function UI.progress(text, s, n)
    if s <= 0 then return text end
    if n > 0 then
        return getText("UI_MinidoracatMiniMap_ClearedTipProgress", text, string.format("%d", math.min(s, n)),
            string.format("%d", n))
    end
    return getText("UI_MinidoracatMiniMap_ClearedTipProgressN", text, string.format("%d", s))
end

-- 狀態那一段（不含名稱）：提示與搜尋共用，先後同 CL.state（文字和顏色講同一件事）。回 text 或 nil
function UI.stateText(own, team)
    local code = CL.state(own, team)
    if code == 2 then
        return UI.progress(getText("UI_MinidoracatMiniMap_ClearedStateCleared",
            getText(own.cs == "a" and "UI_MinidoracatMiniMap_ClearedByAuto" or "UI_MinidoracatMiniMap_ClearedByManual"),
            UI.ago(own.ch)), own.s, own.n)
    end
    if code == 3 then
        return getText("UI_MinidoracatMiniMap_ClearedStateTeam", team.a, UI.ago(team.m.ch))
    end
    local text
    if code == 4 then
        text = getText("UI_MinidoracatMiniMap_ClearedStateRefreshed", UI.ago(own.rh))
    elseif own and own.vh > 0 then
        text = UI.progress(getText("UI_MinidoracatMiniMap_ClearedStateVisited", UI.ago(own.vh)), own.s, own.n)
    end
    if team and team.m.s > 0 then
        local t = getText("UI_MinidoracatMiniMap_ClearedStateTeamProgress", team.a, string.format("%d", team.m.s),
            string.format("%d", team.m.n))
        text = text and getText("UI_MinidoracatMiniMap_ClearedJoin", text, t) or t
    end
    return text
end

-- (x, y) 那一格所在的建築（地面層的房間索引，IsoMetaGrid.java:258）；院子、空地、玩家自己蓋的回 nil。
-- 兩個參數的 getBuildingAt 用外框找，點草地也會中，不用
function UI.defAt(x, y)
    local def = getWorld():getMetaGrid():getBuildingAt(math.floor(x), math.floor(y), 0)
    if def and not def:isUserDefined() then return def end
    return nil
end
-- 標記是哪一棟：在外框裡找外框一樣的那棟（大的隔幾格看一格，最多約 900 格）；找不到回 nil
function UI.defOf(m)
    local step = math.max(1, math.floor(math.sqrt(m.w * m.h) / 20))
    for y = m.y, m.y + m.h - 1, step do
        for x = m.x, m.x + m.w - 1, step do
            local def = UI.defAt(x, y)
            if def and def:getX() == m.x and def:getY() == m.y and def:getW() == m.w and def:getH() == m.h then return def end
        end
    end
    return nil
end

-- 資源點建築的名稱（類別名，多類時用「/」接）；一般房子回 nil
function UI.defName(def)
    local cats = def and CL.isPoi(def) and MinidoracatMiniMapResourceAPI.buildingCategories(def)
    if not cats then return nil end
    local order = MinidoracatMiniMapPOICategories and MinidoracatMiniMapPOICategories.ORDER
    local name
    for i = 1, order and #order or 0 do
        if cats[order[i]] then
            name = name and (name .. " / " .. UI.catName(order[i])) or UI.catName(order[i])
        end
    end
    return name
end

-- 房子上色的停留提示（_Tint.lua）：m＝指標下那棟的標記，(x, y)＝指標的世界座標，fr＝Core.zoneFrame（太遠的隊友資料
-- 不說，CL.beyond）。指標在外框裡沒有房間的地方時用外框中心再找一次名稱
function UI.markText(pn, m, x, y, fr)
    local own, team = CL.lookup(pn, m, fr)
    local st = UI.stateText(own, team)
    if not st then return nil end
    local name = not m.home and (UI.defName(UI.defAt(x, y)) or UI.defName(UI.defAt(m.x + m.w / 2, m.y + m.h / 2)))
    return getText("UI_MinidoracatMiniMap_ClearedTip", name or getText("UI_MinidoracatMiniMap_ClearedHome"), st)
end

-- 停留提示（_Zones.lua drawZoneIcon，只在指標壓在內建資源點圖標上時）
Core.clearedTip = function(pn, z, base)
    local box = UI.box(z)
    if not (box and base) then return base end
    local own, team = CL.lookup(pn, box, nil)
    local st = UI.stateText(own, team)
    if not st then return base end
    return getText("UI_MinidoracatMiniMap_ClearedTip", base, st)
end

-- 搜尋（_Search.lua）：狀態字與代碼
Core.clearedSearchState = function(pn, box)
    local code, mine, own, team = CL.code(pn, box)
    if not code then return nil, nil, false end
    return UI.stateText(own, team), code, mine
end

-- 標為已清空直接做；忘記這裡／取消已清空會丟掉自己的紀錄，先經通用確認框（_Search.lua 的
-- Core.confirmPrompt，預設焦點在取消；不在就直接做），做完用 navMessage 回報
function UI.apply(payload)
    local op, pn, box = payload.op, payload.pn, payload.box
    if op == "set" then
        Core.clearedSet(pn, box, true)
        return
    end
    local forget = op == "forget"
    local function run()
        local ok
        if forget then ok = Core.clearedForget(pn, box) else ok = Core.clearedSet(pn, box, false) end
        if ok and Core.navMessage then
            Core.navMessage(pn, getText(forget and "UI_MinidoracatMiniMap_ClearedForgetDone"
                or "UI_MinidoracatMiniMap_ClearedUnsetDone"), true, nil)
        end
    end
    if Core.confirmPrompt then
        Core.confirmPrompt(pn, getText(forget and "UI_MinidoracatMiniMap_ClearedForgetAsk"
            or "UI_MinidoracatMiniMap_ClearedUnsetAsk"),
            forget and "UI_MinidoracatMiniMap_ClearedForget" or "UI_MinidoracatMiniMap_ClearedUnset", run)
    else
        run()
    end
end

-- 標為已清空／取消已清空／忘記這裡（只能取消自己標的）
Core.clearedMenuFill = function(menu, pn, box)
    local _, _, own = CL.code(pn, box)
    if own and own.ch > 0 then
        menu:addOption(getText("UI_MinidoracatMiniMap_ClearedUnset"), { op = "unset", pn = pn, box = box }, UI.apply)
    else
        menu:addOption(getText("UI_MinidoracatMiniMap_ClearedSet"), { op = "set", pn = pn, box = box }, UI.apply)
    end
    if own then
        menu:addOption(getText("UI_MinidoracatMiniMap_ClearedForget"), { op = "forget", pn = pn, box = box }, UI.apply)
    end
end

function UI.title(name)
    if #name > UI.NAME_MAX then name = name:sub(1, UI.NAME_MAX - 1) .. "..." end
    return getText("UI_MinidoracatMiniMap_ClearedMenuOf", name)
end

function UI.catName(key)
    local cats = MinidoracatMiniMapPOICategories and MinidoracatMiniMapPOICategories.CATEGORIES
    local def = cats and cats[key]
    return def and getText(def.nameKey) or key
end

-- 地圖右鍵（_Nav.lua Core.mapMenuFill）：游標下的內建資源點圖標（_Zones.lua 最後一幀命中的那顆）
-- 只認最近一次 prerender 畫的那顆：圖標 pass 那一幀沒跑（圖層關）時幀號已經往前走，舊的命中不算
Core.poiIconAt = function(inner)
    local z = inner and inner._minidoracatPoiHit
    if not z or inner._minidoracatPoiHitFrame ~= inner._minidoracatFrame then return nil end
    -- 快捷鍵可能在上次繪圖和右鍵之間切換，不能用上一張圖的命中。
    local mask = Core.cleanMask and Core.cleanMask(inner)
    if mask and mask.poi then return nil end
    if UI.box(z) then return z end
    return nil
end

-- 「資源點：名稱 ▸」：標記三項＋加入收藏...（在圖標位置）
Core.clearedMapMenu = function(context, pn, z)
    local box = UI.box(z)
    local name = z.tip or UI.catName(z.category)
    local sub = Core.mapSubMenu(context, nil, UI.title(name)) or context
    Core.clearedMenuFill(sub, pn, box)
    local r = z.iconRect or (z.rects and z.rects[1])
    if r and Core.placesPromptAdd then
        sub:addOption(getText("UI_MinidoracatMiniMap_PlaceAdd"), pn, Core.placesPromptAdd,
            math.floor((r.x1 + r.x2) / 2) + 0.5, math.floor((r.y1 + r.y2) / 2) + 0.5, name, "poi:" .. z.category)
    end
end

-- 選單上怎麼稱呼這棟：「資源點：名稱」或「這棟房子」
function UI.houseTitle(def)
    local name = UI.defName(def)
    return name and UI.title(name) or getText("UI_MinidoracatMiniMap_ClearedMenuHere")
end

-- 地圖右鍵、沒點在圖標上（_Nav.lua Core.mapMenuFill）：游標下那棟的外框與稱呼，只在這張地圖有替房子上色時回。
-- 點在外框裡沒有房間的地方（院子）改找蓋到這一點的標記是哪一棟。一律照那棟現在的分類，誤記的、隊友分享來的民宅才不會
-- 當資源點傳給伺服器；只有外框和圖標一樣時（地下酒吧上面的民宅）認標記：上了色的是從圖標標的那筆，選單要對著它做。
-- 查不到是哪一棟（只有地下室、地圖更新過）也當民宅，只留在自己的電腦。伺服器限制資源點顯示距離時，太遠又沒去過的
-- 資源點只叫「這棟房子」
Core.clearedBuildingAt = function(pn, inner, wx, wy)
    if not (Core.tintShown and Core.tintShown(inner)) then return nil, nil end
    local C, fr = CL.codec(), Core.zoneFrame(inner)
    local m = CL.at(pn, wx, wy, fr)
    local def = UI.defAt(wx, wy) or m and UI.defOf(m)
    local box = def and CL.defBox(def) or m and { x = m.x, y = m.y, w = m.w, h = m.h, home = true }
    if m and box.home and not m.home and C.key(m) == C.key(box) and CL.hasIcon(m) then box = m end
    if not box then return nil, nil end
    local _, mine = CL.code(pn, box)
    return box, UI.houseTitle((mine or not CL.beyond(fr, box)) and def or nil)
end

-- 世界右鍵（_Places.lua onFillWorld）：點到的那格在房子裡才列（玩家自己蓋的不記）
Core.clearedWorldMenu = function(pn, context, x, y, z)
    local cell = getCell()
    local sq = cell and cell:getGridSquare(math.floor(x), math.floor(y), z)
    local def = sq and sq:getBuildingDef()
    if def and not def:isUserDefined() then
        Core.clearedMenuFill(Core.mapSubMenu(context, nil, UI.houseTitle(def)) or context, pn, CL.defBox(def))
    end
end
