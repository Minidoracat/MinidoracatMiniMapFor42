-- MinidoracatMiniMapPumps.lua
-- 加油機圖層：把離線烘焙的加油機資料（原版 MinidoracatMiniMapPumpData，加上地圖包用
-- registerMapResources 的 spec.pumps 註冊的地圖；合併與地圖優先序過濾在
-- shared/MinidoracatMiniMapResources.lua 的 pumpEntries）轉成主 MOD zone renderer 的 schema，
-- 以內部 provider 註冊（internal＝不受 ZoneLayer 總閘；跟內建 POI 同受 POI 顯示距離閘與 'poi' 功能閘）。
-- 寫法照停車場圖層（MinidoracatMiniMapParking.lua）。
--
-- 一筆資料＝一處加油機：r＝每一台（rects，細節檔逐台畫）、b＝整處範圍（lodRect，中距檔一處一框；
-- 拉遠只剩圖標）。每處一個方牌圖標，釘在 b 的中心；停留提示帶台數。
-- 不帶 bx/by/bw/bh：去過／已清空只認建築（_ClearedUI.lua 的 UI.box 靠 bw 判斷）。
-- 圖標大小、透明度跟資源點同一組設定（renderer 對 internal provider 一律用 PoiIconSize／PoiIconAlpha）。
--
-- 快取契約同 POI：providerFn 只回快取參照；OnGameStart 首建，之後 OnTick 每 15 tick 比對
-- （加油機有沒有任一張地圖開、PoiColorIcons、合併清單的表參照）變了才整表重建；哪張地圖畫由 _Zones 依「顯示在」判。
-- 表只比參照，不用 tostring(表)：理由同停車場圖層。
-- provider 在檔案載入時註冊（停車場是 OnGameStart）：圖標去重疊是同一螢幕格先註冊先贏，檔案照名稱載入
-- （Parking、POI、Pumps），所以順序是資源點、加油機、停車場——全圖只有幾十處加油機，不讓停車場的 P 蓋掉。

local OWN_PROVIDER_ID = "MinidoracatMiniMapFor42.Pumps"
local PUMP_COLOR = { r = 0.56, g = 0.26, b = 0.74 } -- 加油站資源點紫
local PUMP_FILL_ALPHA = 0.30
local PUMP_HALO_ALPHA = 0.55

if not (MinidoracatMiniMapAPI and MinidoracatMiniMapAPI.registerZoneProvider and MinidoracatMiniMapCore) then
    print("[MinidoracatMiniMapPumps] no registerZoneProvider, gas pump layer disabled")
    return
end

local Core = MinidoracatMiniMapCore
local zones = {}     -- 轉好的 zone 陣列（provider 每幀回傳此參照）
local lastOn, lastColor, lastData, primed = nil, nil, nil, false

local function validRect(c)
    return type(c) == "table" and type(c.x) == "number" and type(c.y) == "number"
        and type(c.w) == "number" and type(c.h) == "number" and c.w > 0 and c.h > 0
end

local function toRect(c)
    return { x1 = c.x, y1 = c.y, x2 = c.x + c.w, y2 = c.y + c.h }
end

local function currentEntries()
    local Res = MinidoracatMiniMapResources
    return Res and Res.pumpEntries and Res.pumpEntries() or nil
end

local function build(data)
    local built, icon = {}, nil
    local on = Core.layerOn("pumps")
    if on and type(data) == "table" then
        local tex, isColor
        if Core.poiIconTexture then tex, isColor = Core.poiIconTexture("pump", Core.getBoolOption("PoiColorIcons", false)) end
        -- 彩色圖標染白（全彩不變色）；單色圖標染加油站紫（同 POI）
        icon = tex and { tex = tex,
            r = isColor and 1 or PUMP_COLOR.r, g = isColor and 1 or PUMP_COLOR.g,
            b = isColor and 1 or PUMP_COLOR.b } or nil
        for i = 1, data.count or 0 do
            local e = data[i]
            local n, r, b = e.n, e.r, e.b
            if type(n) == "number" and n >= 1 and type(r) == "table" and validRect(b) then
                local rects = {}
                for k = 1, n do
                    if validRect(r[k]) then rects[#rects + 1] = toRect(r[k]) end
                end
                if rects[1] then
                    local box = toRect(b)
                    built[#built + 1] = {
                        id = "pump:" .. i,
                        rects = rects,
                        lodRect = box,
                        fill = PUMP_COLOR,
                        fillAlpha = PUMP_FILL_ALPHA,
                        haloAlpha = PUMP_HALO_ALPHA,
                        tip = getText("UI_MinidoracatMiniMap_PumpCount", tostring(n)),
                        category = "pump",
                        icon = icon,
                        iconOnce = true,
                        iconRect = box,
                    }
                end
            end
        end
    end
    built.hasFill = on
    built.hasLine = false
    built.hasIcon = icon ~= nil
    zones = built
end

local function rebuildIfChanged()
    local data = currentEntries()
    local on = Core.layerOn("pumps") == true
    local color = Core.getBoolOption("PoiColorIcons", false) == true
    if primed and on == lastOn and color == lastColor and data == lastData then return end
    primed, lastOn, lastColor, lastData = true, on, color, data
    build(data)
end

MinidoracatMiniMapAPI.registerZoneProvider(OWN_PROVIDER_ID, function() return zones end, nil, "pumps")

Events.OnGameStart.Add(rebuildIfChanged)

local sigTick = 0
Events.OnTick.Add(function()
    sigTick = sigTick + 1
    if sigTick < 15 then return end
    sigTick = 0
    rebuildIfChanged()
end)
