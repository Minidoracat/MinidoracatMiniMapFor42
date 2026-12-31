-- MinidoracatMiniMap.lua
-- Minidoracat MiniMap for B42 — 世界地圖 ImagePyramid 疊加層（client 端，單機/多人皆同）
--
-- 架構（manifest 驅動集合包 + 第三方 addon 相容，詳見專案 README.md）：
--   (1) 本 MOD 的 media/minimap/ 集中放各地圖的 pyramid zip（檔名＝地圖原名，
--       即 pzmap Studio 預設輸出名），MAPS manifest 宣告「哪顆 zip 對應哪個地圖 MOD」；
--       基底圖只在世界載入原版地圖時掛載，地圖 MOD 的圖僅該 MOD 啟用時掛載（沒裝該地圖，畫它的圖＝錯）。
--   (2) 相容路徑：第三方 MOD 在自己的 media/minimap/ 放約定同名 zip（LEGACY_CANONICAL）
--       即被自動掃描掛載，零 Lua——原「基底 + addon 同檔名匹配」設計原封保留。
--   引擎面：一個 Pyramid 樣式層只綁一個檔名、以「尾綴匹配」全部已掛載 zip
--   （WorldMapPyramidStyleLayer.java:48: endsWith(File.separator + fileName)），
--   故每個「檔名」建一層。多層並存是原生支援：原版即掛 forest.pyramid.zip
--   （WorldMap.java:145-148）並為其建獨立 pyramid 樣式層（ISMapDefinitions.lua:337-339）。
--   疊層順序：newPyramidLayer 把新層 append 到層列尾（WorldMapStyleV2.java:21-24），
--   繪製對層列「正序」迭代（WorldMapRenderer.renderCellFeatures，:933-938——
--   :920-926 的 renderVisibleCells 是層「內」的 cell 迴圈，勿混）——後建的層畫在上面，
--   故基底層先建（最底）、addon 層後建（最上）。每顆 zip 自帶 bounds 自動對位。
--   注意：同一層內的同名多 zip（多個第三方 addon）引擎是「反序」迭代
--   （WorldMapPyramidStyleLayer.java:46-51），先註冊者畫在上面。

local OWN_MOD_ID = "MinidoracatMiniMapFor42" -- 同 mod.info 的 id

-- 跨檔命名空間（單一全域）：主檔拆分為 MinidoracatMiniMap_*.lua 模組檔
-- （_Dots/_FloatIcon/_Ghost/_Migrate/_Nav/_NavRoute/_Resize/_Search/_Settings/_Zones 等）——Kahlua 編譯器每個函式原型（含每檔主 chunk）locvar 上限 200
-- （LexState.new_localvar 固定陣列，超過＝整檔拒載、MOD 全滅），單檔主 chunk 曾貼頂，
-- 拆檔＝每檔獨立額度。共用成員於檔尾一次匯出（含 ready 閘門）；PZ 依字母序載入
-- 同目錄檔案（'.' 0x2E < '_' 0x5F），本檔必先載、模組檔載入時命名空間已就緒。
local Core = {}
MinidoracatMiniMapCore = Core

-- 本 MOD 自帶圖檔 manifest：zip＝media/minimap/ 下檔名；mapMod 省略＝基底（不屬於任何 MOD），
-- 指定時＝該地圖 MOD 的 mod ID，啟用才掛載。mapDir＝這張圖畫的地圖資料夾，世界的地圖清單
-- 沒有它就不掛：獨立世界（例：Real USA）不載入原版，基底照掛會蓋住它同座標的地圖
-- （2026-11-08）；拿不到清單時照舊掛。支援新地圖：pzmap Studio 渲染出
-- <地圖名>.pyramid.zip（預設輸出名，免改名）丟進 media/minimap/，在此加一行即可。
-- sortable=false＝該條目完全不吃疊層優先序重排（見 orderByMapPriority）：基底是
-- 全世界底圖、語意上恆在最底，不能因為「剛好有地圖 MOD 把資料夾命名成 Muldraugh_KY」
-- 就被優先序搬到 MOD 地圖上面（zip basename 撞名，同 legacy 的隱含隔離破功，
-- code review 抓出）。PZ 不禁止這個資料夾名，靠「對不上目錄」隔離只是巧合
-- 第三方 addon 相容約定檔名（零 Lua）：地圖 MOD 自附 minimap 支援時使用
local LEGACY_CANONICAL = "minidoracat_minimap.pyramid.zip"
-- test:maps:start
local MAPS = {
    { zip = "Muldraugh_KY.pyramid.zip", mapDir = "Muldraugh, KY", sortable = false }, -- 基底全圖（B42 主世界）
}
-- test:maps:end

-- MOD 地圖包註冊 API（地圖包 addon 專用，如 MinidoracatMiniMapModMapsFor42）：
-- 地圖包在自己的 client lua 呼叫（mod.info require=本 MOD 保證本檔先載入）：
--   MinidoracatMiniMapAPI.registerMaps("<地圖包自身 mod ID>", {
--       { zip = "<地圖名>.pyramid.zip", mapMod = "<該地圖 MOD 的 mod ID>",
--         bounds = { x1, y1, x2, y2 }, nameKey = "UI_..." }, ...
--   })
-- zip 放地圖包自己的 media/minimap/；bounds＝渲染時 pyramid.txt 的世界 square
-- 座標（右/下排他，cell*256，MinidoracatMapRendering/src/pyramid.rs:179-186）；
-- nameKey 缺譯退 mapMod。同地圖多 mod ID 變體＝同 zip/bounds 多條目（掛載去重）。
-- 選配 mapDir＝該條目的地圖目錄名（media/maps/ 下資料夾）。它有兩個獨立作用，別混：
-- (1) 掛載閘門（passesMapDir，在蒐集前就判）：MP 伺服器 Map= 沒載入該目錄就不掛載
--     也不畫框。省略＝不設閘門、一律放行——伺服器只挑部分地圖時，未載入的那張仍會
--     被畫出（回報實例：未載入的 SecretZ 據點）。下面的 identity fallback 只補排序，
--     救不了這條，所以要避免「未載入卻被畫出」就得明寫，單地圖 mod 也一樣。
-- (2) 疊層優先序的 identity：省略時先試 zip basename，不符再用 getMapFoldersForMod
--     反查。一個 mod 內含多張地圖（如 SecretZ 12 據點）時反查會因歸屬含糊而放棄，
--     該條目就吃不到優先序——這種 mod **必須**指定。
-- zip 不可用 LEGACY_CANONICAL（minidoracat_minimap.pyramid.zip）：那是「零 Lua 自動
-- 掃描」lane 的保留名，同名兩份條目會互搶同一圖層並打亂固定位置，本 API 直接拒收該條目。
local registeredPacks = {} -- { { owner = <地圖包 mod ID>, entries = {...} }, ... }
MinidoracatMiniMapAPI = MinidoracatMiniMapAPI or {}
-- test:register-maps:start
function MinidoracatMiniMapAPI.registerMaps(ownerModId, entries)
    if type(ownerModId) ~= "string" or ownerModId == "" or type(entries) ~= "table" then
        print("[MinidoracatMiniMap] registerMaps: bad arguments (need ownerModId, entries)")
        return
    end
    -- 逐條驗證、壞條目跳過並 log：掛載/繪製端信任這裡的把關，
    -- 單一壞條目不能拖垮整包（外部地圖包作者的輸入＝信任邊界）
    local valid = {}
    for i, e in ipairs(entries) do
        local ok = type(e) == "table" and type(e.zip) == "string" and e.zip ~= ""
            and (e.mapMod == nil or type(e.mapMod) == "string")
            and (e.mapDir == nil or type(e.mapDir) == "string")
            and (e.nameKey == nil or type(e.nameKey) == "string")
            and (e.streetNames == nil or type(e.streetNames) == "table")
            and (e.streetRepairs == nil or type(e.streetRepairs) == "table")
            and (e.streetSupplement == nil or type(e.streetSupplement) == "table")
        if ok and e.bounds ~= nil then
            ok = type(e.bounds) == "table" and #e.bounds == 4
            if ok then
                for j = 1, 4 do
                    if type(e.bounds[j]) ~= "number" then
                        ok = false
                        break
                    end
                end
            end
        end
        if ok and e.zip == LEGACY_CANONICAL then
            -- 保留名：canonical 檔名專屬「零 Lua 自動掃描」那條 lane。兩條 lane 同時
            -- 產出同檔名條目時，registerMaps 那份較早被蒐集、會吃疊層優先序被搬走，
            -- 而 mountPyramidLayers 又以第一個同 layerId 為準去重，等於把固定在尾端的
            -- legacy 那份丟掉——canonical 層可能被壓到其他地圖層下面（codex review 以
            -- probe 重現）。用 canonical 名的 addon 本來就不必呼叫本 API，單點拒收
            print("[MinidoracatMiniMap] registerMaps: entry #" .. i .. " from " .. ownerModId
                .. " uses the reserved auto-scan filename " .. LEGACY_CANONICAL
                .. " -- skipped (rename the zip to the map folder name and register that)")
        elseif ok then
            table.insert(valid, e)
        else
            print("[MinidoracatMiniMap] registerMaps: skipping invalid entry #" .. i .. " (from " .. ownerModId .. ")")
        end
    end
    if #valid > 0 then -- 空包不註冊：地圖包選項不該因空資料出現
        table.insert(registeredPacks, { owner = ownerModId, entries = valid })
    end
end
-- test:register-maps:end

-- Zone 渲染 API（家族第四個 addon＝MinidoracatMiniMapZonesFor42 的資料層專用）：
-- 資料 addon 註冊 provider，本 MOD 每幀呼叫取回「已翻譯、已正規化」的 zone 陣列，
-- 在小地圖與世界地圖填半透明色＋畫框線＋標名稱。zoneApiVersion 供 addon 掛載前守衛
-- 版本（契約 C1）——舊主 MOD 無此欄位／無 registerZoneProvider，addon 應安靜降級。
-- provider 契約（C2）：providerFn 每幀被呼叫（世界＋小地圖），必須回傳「快取 table」、
-- 勿每幀重建/過濾/合併；本 MOD 對回傳只讀不改。zones 必須是**連續陣列**（1..n 無
-- nil 洞）——渲染端與候選快取都以 `#` 遍歷；移除元素用 table.remove（緊縮）。
-- `zones[i]=nil` 挖洞屬違約輸入：本 MOD 保證不拋錯（sentinel／nil guard），但 `#`
-- 對有洞的表未定義，洞後項目可能整段不掃（＝漏畫，且此語意快取前即如此）。
-- zone schema（provider 產、繪製端讀）：
--   { id=string, name=string|nil(已翻譯顯示名；nil＝不畫名稱),
--     rects={ { x1=, y1=, x2=, y2= }, ... }(世界 square 座標；硬性要求 x1<x2、y1<y2——
--       三個 pass 的視野預裁都假設此序，反向 rect 會被一致地過嚴裁掉而整個消失),
--     fill={ r=, g=, b= }(0-1), fillAlpha=number(0＝不填),
--     border={ r=, g=, b= }(0-1), borderAlpha=number(0 或缺 border＝不畫框；
--       ⚠ 不影響 name——兩者自 2026-08-13 解耦，純色塊＋名稱是合法組合),
--     haloAlpha=number|nil(選配；>0＝fill pass 在每 rect 填色下先畫外擴 2px
--       的黑色底襯 quad——無框線區塊的暗色描邊，每 rect 僅 1 次 drawPolygon
--       （stencil 裁切、零 Lua 裁線），遠低於 4 條框線的成本。檔位：帶 lodRect
--       的 zone 僅細節檔畫（中距/拉遠不畫，城市尺度熱點零新增）；無 lodRect
--       的 zone（恆顯的大範圍區域/地標）全檔位畫——描邊跟著填色走，0.14.1 起，
--       見 fill pass 檔位註解。POI 區塊模式用；無此欄位行為不變),
--     icon={ tex=<Texture>, r=, g=, b= }|nil(選配；每 rect 中心畫染色圖標),
--     iconOnce=true|nil(選配；true 時圖標只畫在 rects[1]——provider 應把主要
--       矩形排在首位；名稱本就恆只錨定 rects[1]、與此旗標無關。未設維持
--       每 rect 一圖標，既有 addon 行為不變),
--     iconRect={ x1=, y1=, x2=, y2= }|nil(選配；覆寫第一顆圖標的錨定矩形，
--       不影響 fill/line/名稱。POI 整棟外框模式用：框畫整棟、圖標仍釘在
--       最大房間。四欄不齊者忽略、回退 rects[1]),
--     distRects={ {x1=,y1=,x2=,y2=},.. }|nil(選配；覆寫顯示距離閘的量測對象，
--       預設量 rects。POI 整棟外框模式用：畫整棟框但距離仍由分類房間決定，
--       使該開關純屬外觀、不改變可見距離。不要求含於 lodRect——有給時距離
--       判定不用 lodRect 快排，逐矩形直判),
--   ⚠ 註冊時機：provider 應於 OnGameBoot 前註冊（檔案載入期，family addon 慣例）
--     ——ZoneLayer/ZoneNames/ZoneNamesFar/ZoneCategoryFilter/ClientZoneDisplayDistance 選項
--     與地圖顯示設定的「自訂區域」分類、「顯示距離」分類第 6 條滑條都在 OnGameBoot 依
--     「有無外部 provider」一次性建立。之後才註冊者仍會被渲染（fail-visible：
--     名稱總閘／遠距與玩家距離依預設值生效；沙盒 ZoneDisplayDistance 仍照裁），
--     但本場沒有對應 UI 可調。
--   zones「表本身」可帶選配聚合旗標 hasFill/hasLine/hasIcon（ZR-1）：false＝
--     provider 聲明該 pass 無任何可畫內容，renderer 整段跳過迴圈（內建 POI 預設
--     純圖標模式靠此免去 fill/lines 每幀空掃全部 zone）；nil＝未聲明，照舊逐
--     zone 判斷——外部 addon 不設即行為不變。旗標須與內容同步重建（錯設漏畫是
--     provider 的 bug）。
--     lodRect={ x1=, y1=, x2=, y2= }|nil(選配；**必須涵蓋該 zone 全部 rects**
--       （涵蓋框；0.16.0 起候選快取於所有檔位依它裁切，先前僅 LOD 檔位——
--       過小的 lodRect 會讓 zone 在細節檔整個消失）。有給＝參與縮放 LOD——
--       worldScale < ZONE_LOD_HIDE 時 fill 整區不畫、< ZONE_LOD_DETAIL 時
--       fill 只畫此聯集框（純填色，框線與名稱僅細節檔）、圖標於 < DETAIL 時
--       做同格去重疊（同一「圖標尺寸」螢幕格只畫第一顆，細節檔全畫）。
--       未設＝一律畫全部 rects、圖標不去重疊，既有 addon 行為不變),
--     category=string|nil }
-- 選配第三參 optionLabelKey：有給時本 MOD 於統一視窗動態追加一顆 per-provider 母開關，
-- 關＝渲染時整個跳過該 provider；與「顯示在」那張地圖的格（自訂區域：ZoneLayer／WMZoneLayer）
-- 是 AND 關係（皆開才畫）。
-- 單一外部 provider 時母開關與總開關作用範圍 100% 重疊——家族 Zones addon 自其
-- 0.5.0 起不再傳此參（兩顆相鄰等效開關令人困惑，實測回饋）；機制保留給第三方／
-- 未來多 addon。⚠ 主 MOD 端勿以「provider 數」動態隱藏已註冊的母開關——會產生
-- 雙向幽靈（玩家關過的 ini 值被靜默翻回顯示、日後第二個 addon 裝上時又復活——
-- codex review 裁決）；要不要母開關由 addon 端「傳或不傳」靜態決定。
-- 選配第四參 internal：本體內部 provider 傳 Core.LAYER_MAPS 的圖層名（"poi"／"parking"／"pumps"），
-- 不受自訂區域的開關連坐、由該圖層的「顯示在」格與自家開關控制；外部 addon 一律省略
-- （受自訂區域「顯示在」兩格）。internal 必須整表替換、不原地改表：_Zones.lua 的候選快取與
-- 衍生清單只在回傳表換了才重建。
-- ⚠ 傳 internal 者受 POI 顯示距離閘（沙盒 PoiDisplayDistance/AllInfoDistance＋
-- 玩家自訂距離）連坐；外部 provider 另受自訂區域顯示距離閘（沙盒
-- ZoneDisplayDistance/AllInfoDistance＋玩家 ClientZoneDisplayDistance，預設 0＝
-- 不裁）——任一距離閘啟用時 zone 依玩家距離被靜默裁掉（fill/框線/名稱/圖標
-- 一致顯隱），addon 勿依賴「恆全圖可見」。
local registeredZoneProviders = {} -- { { owner=, fn=, optionLabelKey=, optionKey=, internal=, layer= }, ... }
-- 自訂區域分類（「顯示在」兩格）的出現條件＝「有『外部』provider」：內建 POI 與停車場（internal）
-- 不吃那兩格（見 _Zones.lua providerShown），若把 internal 也計入，
-- 純本體安裝會出現一組對任何東西都無作用的死開關（codex review 抓出）。
-- test:has-external-provider:start
local function hasExternalZoneProvider()
    for i = 1, #registeredZoneProviders do
        if not registeredZoneProviders[i].internal then return true end
    end
    return false
end
-- test:has-external-provider:end
MinidoracatMiniMapAPI.zoneApiVersion = 1
function MinidoracatMiniMapAPI.registerZoneProvider(ownerModId, providerFn, optionLabelKey, internal)
    if type(ownerModId) ~= "string" or ownerModId == "" or type(providerFn) ~= "function" then
        print("[MinidoracatMiniMap] registerZoneProvider bad arguments (need ownerModId string, providerFn function)")
        return
    end
    -- layer＝這個 provider 吃哪一層的「顯示在」格（_Zones.lua providerShown）：外部一律自訂區域
    local layer = "zones"
    if internal then layer = type(internal) == "string" and Core.LAYER_MAPS[internal] and internal or nil end
    local entry = { owner = ownerModId, fn = providerFn, internal = internal and true or nil, layer = layer }
    if type(optionLabelKey) == "string" and optionLabelKey ~= "" then
        entry.optionLabelKey = optionLabelKey
        -- per-provider ModOptions key（ini 用；非字母數字換底線求穩定合法）
        entry.optionKey = "ZoneProv_" .. ownerModId:gsub("[^%w]", "_")
    end
    table.insert(registeredZoneProviders, entry)
end

-- Zone 動作 API（通用小 API，供 zone-layer addon 在設定視窗「自訂區域」分類追加一列動作）：
-- 主 MOD 於該分類末端渲染 [下拉]+[按鈕]（options 有給才有下拉）；按鈕點擊呼叫
-- onTrigger(選中的 value)。無註冊＝零列（dormant）。spec 契約：
--   { labelKey=string(按鈕文字鍵), tooltipKey=string|nil,
--     options={ { value=any, labelKey=string }, ... }|nil(nil＝純按鈕),
--     onTrigger=function(value)(value＝選中 option 的 value，無 options 時為 nil) }
-- test:zone-action:start
local registeredZoneActions = {} -- { { owner=, labelKey=, tooltipKey=, options=, onTrigger= }, ... }
function MinidoracatMiniMapAPI.registerZoneAction(ownerModId, spec)
    if type(ownerModId) ~= "string" or ownerModId == "" or type(spec) ~= "table"
        or type(spec.labelKey) ~= "string" or spec.labelKey == ""
        or type(spec.onTrigger) ~= "function" then
        print("[MinidoracatMiniMap] registerZoneAction bad arguments (need ownerModId, spec.labelKey, spec.onTrigger)")
        return
    end
    local options = nil
    if type(spec.options) == "table" then
        options = {}
        for i = 1, #spec.options do
            local o = spec.options[i]
            if type(o) == "table" and type(o.labelKey) == "string" and o.labelKey ~= "" then
                options[#options + 1] = { value = o.value, labelKey = o.labelKey }
            end
        end
        if #options == 0 then options = nil end -- 全部無效＝視同無 options（純按鈕）
    end
    table.insert(registeredZoneActions, {
        owner = ownerModId,
        labelKey = spec.labelKey,
        tooltipKey = (type(spec.tooltipKey) == "string" and spec.tooltipKey ~= "") and spec.tooltipKey or nil,
        options = options,
        onTrigger = spec.onTrigger,
    })
end
-- test:zone-action:end

-- MOD 地圖框線繪製資料（collectPyramids 於地圖初始化時重建；drawMapBounds 每幀讀）
local mapOverlays = {}

local function log(msg)
    print("[MinidoracatMiniMap] " .. tostring(msg))
end

-- 前置宣告（定義在下方 ModOptions 一節）：collectPyramids 的地圖包段要讀
-- MapPackLayers 選項——Lua 區域名稱僅宣告後可見，不前置宣告會誤綁全域（nil）
local getBoolOption
-- （浮動開關圖標已拆至 MinidoracatMiniMap_FloatIcon.lua；modOptions:apply 改經
--  Core.updateFloatIconVisibility 呼叫時查表＋nil 防呆——模組檔載入序在本檔之後）

-- 回傳 <modRoot>/media/minimap/<zip> 的存在路徑；找不到回 nil。
-- 必須用平台分隔符組路徑：Pyramid 樣式層以 endsWith(File.separator .. fileName)
-- 匹配 zip，Windows 上用 "/" 串檔名會導致圖層永遠匹配不到。
-- B42 的 media 一律在版本目錄（42/）或 common/ 之下，不在 MOD 根目錄
-- （ChooseGameInfo.Mod 建構子；getVersionDir/getCommonDir 皆回傳絕對路徑）。
-- 版本目錄優先（與遊戲的 version-覆蓋-common 語意一致），每個 MOD 只取一顆。
local function findZip(modInfo, sep, zip)
    for _, root in ipairs({ modInfo:getVersionDir(), modInfo:getCommonDir() }) do
        if root then
            local path = root .. sep .. "media" .. sep .. "minimap" .. sep .. zip
            if fileExists(path) then
                return path
            end
        end
    end
    return nil
end

-- 排序 identity 的權威解析（zip 名對不上時的補救）：問引擎「這個地圖 MOD 提供哪些
-- 地圖資料夾」，取其中已載入的那個。zip 檔名是給人看的別名，未必等於地圖資料夾名
-- ——實測地圖包 91 筆有 3 筆不等（Atlanta - Safe Zone 的目錄帶社群後綴、EchoCreek
-- 目錄夾中文、Kardinal Raven Creek 的目錄其實叫 Raven Creek B42），其中 Atlanta 與
-- EdsAutoSalvageB42 真的共用 3 格 cell，光靠 zip 名會讓它排不進優先序、繼續被壓在下面
-- （codex review 抓出的正式資料反例）。
-- getMapFoldersForMod(modID)：掃該 mod 的 commonDir＋versionDir 下 media/maps/*/map.info
-- 回資料夾名 ArrayList，找不到回 nil、例外自行 catch（LuaManager.java:5390-5445；
-- 用例 ServerSettingsScreen.lua:1127/1168/2303）——與 MapGroups 建 realDirectories 的
-- 掃描範圍一致（MapGroups.java:116／:130），故不必自己組路徑。
-- 只在「該 mod 總共只提供一張地圖」時才反推：mod ID → 資料夾是多對一，
-- getMapFoldersForMod 給的是資料夾清單、沒有 zip→資料夾的關聯（LuaManager.java:5394）。
-- 拿「當下只有一個已載入」當識別會出錯：mod 提供 A、B 而 registry 的 B.pyramid.zip
-- 省略 mapDir、MP 只載入 A 時，會把 B 的影像標成 A 的 identity、吃 A 的優先序
-- （codex review 抓出）。多張一律回 nil，該由 registry 明寫 mapDir。
-- 同名資料夾在 common 與版本目錄各回一次（Java 兩段各自 add），比的是名稱、不算多張
-- test:resolve-mapdir:start
local function resolveMapDirByMod(modID, loadedDirs)
    local folders = getMapFoldersForMod(modID)
    if folders == nil then return nil end
    local only
    for i = 1, folders:size() do
        local dir = folders:get(i - 1)
        if only == nil then
            only = dir
        elseif only ~= dir then
            return nil -- 一 mod 多地圖：無法從 mod ID 反推這顆 zip 是哪張
        end
    end
    -- 該地圖沒在載入清單裡＝這顆 zip 不該吃優先序（MP Map= 沒挑到它）
    if only == nil or loadedDirs[only] == nil then return nil end
    return only
end
-- test:resolve-mapdir:end

-- 一 mod 多地圖（SecretZ 類）的逐圖閘門：MP 伺服器可在 Map= 只挑部分地圖目錄
-- 載入，mod ID 閘門看不出這層差異（回報實例：未載入的 SecretZ 據點仍被畫出）。
-- 來源是 getLotDirectories()（IsoMetaGrid.java:1999-2033，42.21；資源點模組也讀它）＝引擎實際
-- 載入的地圖目錄：MP 客戶端每次呼叫都先把 Core.gameMap 換回伺服器的完整 Map= 清單（連線初期
-- 只存第一項，ConnectToServerState.java:195-200）；有分號就照順序拆，沒有分號就循 map.info 的
-- lots= 展開（伺服器只寫 Map=某地圖MOD 時，原版就是這樣帶進來的）。2026-11-08 前直接拆
-- getWorld():getMap()，這兩種情形都會漏目錄；基底影像也吃 mapDir 閘門之後，漏掉原版＝整張不畫。
-- getMap() 是 DEFAULT／空字串＝世界還沒 init：不呼叫（DEFAULT 會讓引擎跑 MapGroups、改寫
-- 世界設定，IsoMetaGrid.java:2008-2016），直接 fail-open。
-- 回傳 dir → 優先序 index（1＝最高，同名 cell 覆蓋其後所有目錄——見 orderByMapPriority）；
-- nil＝拿不到（fail-open）。值刻意用 index 而非 true：疊層順序要靠它（0.14.3 前只存集合）
-- test:mapdir-gate:start
local function getLoadedMapDirs()
    local okCall, dirs, count = pcall(function()
        local world = getWorld()
        local mapStr = world and world:getMap() or nil
        if type(mapStr) ~= "string" or mapStr == "" or mapStr == "DEFAULT" then return nil, 0 end
        local list = getLotDirectories()
        local out, n = {}, 0
        for i = 0, list:size() - 1 do
            local dir = list:get(i)
            -- 首見才記：重複目錄不該改寫已定的優先序（引擎同樣去重，IsoMetaGrid.java:2024）
            if type(dir) == "string" and dir ~= "" and out[dir] == nil then
                n = n + 1
                out[dir] = n
            end
        end
        return out, n
    end)
    if not okCall then
        -- 只有「真的拋例外」才留痕：引擎綁定失效是靜默症狀最貴的一種——fail-open 會讓
        -- mapDir 閘門放寬＋疊層不重排（＝疊層錯序 bug 復活），沒有這行就查不出來。
        -- DEFAULT／空串維持靜默：那是世界未 init 的正常路徑，本函式在每次開圖／樣式重建
        -- 都跑，無條件 log 會刷屏。一次 apply 會呼叫兩次（rebuildMapOverlays 與
        -- collectPyramids 各一），例外時就是兩行——例外屬綁定失效等罕見狀況，重複兩行比
        -- 為了去重而把 loadedDirs 穿過兩層簽名划算
        log("getLoadedMapDirs: reading the loaded map directories raised, falling back to mod ID gate only "
            .. "(no priority reorder): " .. tostring(dirs))
        return nil
    end
    -- 空表偵測用計數器：PZ Kahlua 無 next（BaseLib.java 僅註冊 18 個全域、TableLib
    -- 只有 pairs/ipairs），0.10.0 曾用 next 導致實機掛載鏈全炸（離線測試跑標準 Lua 沒抓到）
    if count > 0 then return dirs end
    return nil -- 拿不到或拆完是空集＝fail-open：mapDir 閘門放寬，且 orderByMapPriority 不重排
end

-- 條目沒指定 mapDir、或載入清單拿不到＝通過；指定了就要求該目錄真的載入。
-- 空字串視同未指定（codex review：validator 放行 ""，但 "" 永遠匹配不到——
-- 單點中和、不整條目拒收，壞欄位只降級回 mod ID 閘門）
local function passesMapDir(entry, loadedDirs)
    return entry.mapDir == nil or entry.mapDir == ""
        or loadedDirs == nil or loadedDirs[entry.mapDir] ~= nil
end
-- test:mapdir-gate:end

-- 純決策（離線測試 scripts/test_mapdir_gate.lua）：待掛載清單依「引擎地圖優先序」
-- 重排。同一 cell 被多個地圖 MOD 提供時引擎只載入優先序最前那份（CreateStep1 對
-- MapFiles 反序 putAll，IsoMetaGrid.java:1424-1428；原版註解 "Add data from highest
-- priority (mods) to lowest priority (vanilla)"，ISMapDefinitions.lua:25-28）——影像層
-- 必須跟隨同一個勝出者，否則會拿「輸的那張」蓋掉玩家實際所在的地圖。
-- 回報實例：Grapeseed 北緣 3 cell 與 Greenleaf 重疊（兩者 pyramid 該帶皆不透明），
-- 舊的 registry 字母序讓 Greenleaf 的空草地蓋掉 Grapeseed 城區（2026-08-17 地圖包留言）。
-- 層間繪製正序、後建在上（WorldMapRenderer.renderCellFeatures，:933-938）⇒ 依 pri 遞減
-- 建層＝優先序最高者最後建、畫最上。
-- 注意這只讓影像與世界一致，重疊 cell 本身仍是引擎層級的硬衝突
-- （MapGroups.checkMapConflicts，MapGroups.java:476-514），兩張圖不可能同時完整顯示。
-- 只重排「對得上已載入目錄」的條目（identity 由 collectPyramids 先補齊：registry 的
-- mapDir → zip basename → resolveMapDirByMod）並就地填回其原位置；identity 對不上的
-- 條目維持原槽。
-- 但「對不上」不是位置保證：sortable == false 才是。基底全圖與 legacy 約定名 addon
-- 都必須固定位置（前者恆在最底、後者恆在最上），而它們的 zip basename
-- （Muldraugh_KY／minidoracat_minimap）若剛好撞到某個合法地圖目錄名，就會被解析成功
-- 並被優先序搬走——PZ 不禁止這兩個資料夾名，故一律用顯式旗標釘住（codex review
-- 第三輪抓出 legacy、code review 抓出基底）。
-- 已知邊界（刻意不處理）：本函式只管「層間」順序。同一個 zip 檔名的多個條目會被
-- mountPyramidLayers 去重成一層，該層以尾綴匹配畫出所有同名 zip、且是層「內」反序
-- （先 addImagePyramid 者在上）——若同名條目來自不同路徑，本函式排出的層間順序反而
-- 會讓低優先者先掛而畫在上面（codex review 第五輪以 probe 指出）。不修的理由：
-- (1) 唯一真實存在的同名多路徑情境是 legacy 那條 lane（多個 addon 共用 canonical
-- 檔名、各自 bounds 對位，是刻意設計），而它已 sortable=false、順序等同本次修改前；
-- (2) 兩個地圖包 addon 提供同名 zip 時，兩份影像可能都合法且不重疊，「誰該在上」本來
-- 就沒有定義，去重會直接弄丟一張圖；(3) 真要支援得按檔名分組反轉該組註冊序，不是
-- 丟資料。等實際生態出現再做
-- test:map-priority:start
local function orderByMapPriority(entries, loadedDirs)
    if loadedDirs == nil then return entries end
    local slots, known = {}, {}
    for i = 1, #entries do
        local e = entries[i]
        local dir = e.mapDir
        if dir == nil or dir == "" then
            dir = e.zip:gsub("%.pyramid%.zip$", "")
        end
        local pri = e.sortable ~= false and loadedDirs[dir] or nil
        if pri then
            slots[#slots + 1] = i
            -- 插入排序（家規：Kahlua 禁用 table.sort，見 verify_mod.py）：pri 遞減，
            -- 嚴格 < 才位移＝相等保留原序（穩定）。n＝已啟用地圖數（實測上限約百筆）；
            -- 只在掛載流程跑（開世界地圖／小地圖 init／樣式重掛），不在每幀路徑上
            local pos = #known + 1
            while pos > 1 and known[pos - 1].pri < pri do
                known[pos] = known[pos - 1]
                pos = pos - 1
            end
            known[pos] = { entry = e, pri = pri }
        end
    end
    for k = 1, #slots do
        entries[slots[k]] = known[k].entry
    end
    return entries
end
-- test:map-priority:end

-- 重建框線資料（世界地圖/小地圖各 init 一次呼叫，冪等）：來源＝已註冊地圖包；
-- 有 bounds 且對應地圖 MOD 啟用者才畫框。框線是 Lua 自繪定位輔助——不依賴 zip
-- 是否渲染、不受「顯示 MOD 地圖圖像」與「圖片化地圖」開關影響，故自
-- collectPyramids 拆出、置於圖片化閘門之前（codex review：閘門原在前會讓
-- 關閉圖片化啟動時框線資料永遠空白）
-- test:rebuild-overlays:start
local function rebuildMapOverlays()
    local mods = getActivatedMods()
    local active = {}
    for i = 1, mods:size() do active[mods:get(i - 1)] = true end
    local loadedDirs = getLoadedMapDirs()
    for i = #mapOverlays, 1, -1 do mapOverlays[i] = nil end
    for _, pack in ipairs(registeredPacks) do
        for _, entry in ipairs(pack.entries) do
            if entry.bounds and entry.mapMod and active[entry.mapMod]
                and passesMapDir(entry, loadedDirs) then
                table.insert(mapOverlays, entry)
            end
        end
    end
end
-- test:rebuild-overlays:end

-- 回傳待掛載清單 { { path=絕對路徑, zip=檔名, mapMod=地圖 mod ID 或 nil,
-- mapDir=地圖目錄名或 nil, sortable=false 才不吃優先序重排 }, ... }：
-- 蒐集序＝MAPS 再地圖包再 legacy addon，
-- 補齊排序 identity 後由 orderByMapPriority 依引擎地圖優先序重排
-- （applyMiniMapPyramids 依序建層、後建在上）
-- test:collect-pyramids:start
local function collectPyramids()
    local list = {}
    local sep = getFileSeparator()
    local mods = getActivatedMods()
    local active = {}
    for i = 1, mods:size() do
        active[mods:get(i - 1)] = true
    end
    local loadedDirs = getLoadedMapDirs()

    -- (1) 本 MOD manifest：基底 + 已啟用地圖 MOD 的圖檔。缺檔一律有 log——
    -- zip 是 gitignored 產物，「漏渲染／漏打包」是最可能的事故，不能靜默
    local own = getModInfoByID(OWN_MOD_ID)
    if own then
        for _, entry in ipairs(MAPS) do
            if (not entry.mapMod or active[entry.mapMod]) and passesMapDir(entry, loadedDirs) then
                local path = findZip(own, sep, entry.zip)
                if path then
                    table.insert(list, { path = path, zip = entry.zip, mapMod = entry.mapMod,
                        mapDir = entry.mapDir, sortable = entry.sortable })
                elseif not entry.mapMod then
                    log("base map zip missing: " .. entry.zip .. " (not rendered yet? expected under 42/media/minimap/, see scripts/build_pyramids.ps1)")
                else
                    log("map mod " .. entry.mapMod .. " is enabled but the pack is missing " .. entry.zip .. " (not rendered or not packaged?)")
                end
            end
        end
    else
        log("getModInfoByID(\"" .. OWN_MOD_ID .. "\") returned nil -- OWN_MOD_ID mismatch with mod.info id? all manifest layers disabled")
    end

    -- (1b) 已註冊地圖包：zip 在地圖包自己的 media/minimap/。
    -- 「顯示 MOD 地圖圖像」（MapPackLayers，地圖包裝了才有的選項）關閉時整段跳過
    -- ——生效時機＝地圖重建（齒輪/選項頁改動會觸發小地圖 Recreate）
    if getBoolOption("MapPackLayers", true) then
        for _, pack in ipairs(registeredPacks) do
            local ownerInfo = getModInfoByID(pack.owner)
            if ownerInfo then
                for _, entry in ipairs(pack.entries) do
                    if (not entry.mapMod or active[entry.mapMod]) and passesMapDir(entry, loadedDirs) then
                        local path = findZip(ownerInfo, sep, entry.zip)
                        if path then
                            table.insert(list, { path = path, zip = entry.zip,
                                mapMod = entry.mapMod, mapDir = entry.mapDir })
                        else
                            log("map pack " .. pack.owner .. " missing " .. entry.zip .. " (not rendered or not packaged?)")
                        end
                    end
                end
            else
                log("invalid map pack mod ID: " .. tostring(pack.owner) .. " (registerMaps first argument must be the pack own mod ID)")
            end
        end
    end

    -- (2) 相容路徑：掃描其他啟用 MOD 的約定同名 zip（第三方 addon，零 Lua）。
    -- 排除本 MOD 自己：本 MOD 走 manifest；開發機殘留的舊約定檔名 zip 不該被雙掛
    for i = 1, mods:size() do
        local modID = mods:get(i - 1)
        if modID ~= OWN_MOD_ID then
            local modInfo = getModInfoByID(modID)
            if modInfo then
                local path = findZip(modInfo, sep, LEGACY_CANONICAL)
                if path then
                    -- sortable = false＝完全不吃優先序重排（顯式，不靠「沒有 mapMod」
                    -- 或檔名巧合）：legacy 全體共用同一檔名，去重後只有一層，它們的
                    -- 上下由 addImagePyramid 呼叫序決定，而層「內」同名多 zip 是反序
                    -- 迭代（WorldMapPyramidStyleLayer.java:46-51）＝先註冊者畫在上，
                    -- 與層「間」的後建在上相反。把層間規則（低優先先掛）套進來會讓
                    -- 低優先者反而蓋住高優先者（codex review 抓出）。要支援得改成按
                    -- 檔名分組反轉註冊序，收益不值這風險
                    table.insert(list, { path = path, zip = LEGACY_CANONICAL, sortable = false })
                end
            end
        end
    end
    -- 補齊排序 identity：zip 名對不上已載入目錄時，用 getMapFoldersForMod 反查。
    -- 只對「有 mod ID 可問」的條目做——基底與 legacy 都沒有 mapMod，不需要 identity
    -- （它們的位置由 sortable=false 釘住，不是靠這裡跳過）。只跑對不上的少數條目
    -- （正式資料 3 筆）、每筆一次 Java 目錄掃描；與排序同頻（每次地圖初始化／樣式
    -- 重掛），成本可忽略
    if loadedDirs ~= nil then
        for _, e in ipairs(list) do
            if (e.mapDir == nil or e.mapDir == "") and e.mapMod ~= nil
                and loadedDirs[e.zip:gsub("%.pyramid%.zip$", "")] == nil then
                e.mapDir = resolveMapDirByMod(e.mapMod, loadedDirs)
                if e.mapDir == nil then
                    -- 真資料缺口：有 mod ID，卻既對不上 zip 名、也反查不到唯一目錄
                    -- ⇒ 該層不吃優先序，重疊時可能顯示錯的地圖，registry 該補 mapDir。
                    -- 只有這種條目會 log（正式資料應為 0 筆）：基底與無 mapMod 的
                    -- 條目不進這裡，不會每次開圖刷屏
                    log("cannot resolve map directory for " .. e.zip .. " (mod " .. e.mapMod
                        .. ") -- layer stays unsorted; add an explicit mapDir in the registry")
                end
            end
        end
    end
    return orderByMapPriority(list, loadedDirs), loadedDirs
end
-- test:collect-pyramids:end

-- 已掛載樣式層 id 集（世界地圖/小地圖同名共用）：關閉圖片化時逐 id 卸載。
-- 刻意不走 Reapply Style（initDefaultStyleV3 內含 styleAPI:clear()，會把「其他
-- MOD」掛的樣式圖層一併洗掉、對方未必有補掛 hook——codex review 抓出）
local mountedLayerIds = {}
local appliedWorldImagery -- 世界地圖側已套用狀態快照（nil＝尚未掛載過；apply 比對用）
local function removeMiniMapPyramidLayers(mapUI)
    local styleAPI = mapUI.mapAPI:getStyleAPI()
    Core.hideVectorLayers(styleAPI, false)
    for layerId in pairs(mountedLayerIds) do
        if styleAPI:indexOfLayer(layerId) ~= -1 then
            styleAPI:removeLayerById(layerId) -- 原版用例：initDefaultStyleV3 移除 "forest"
        end
    end
end

-- 純決策（離線測試 scripts/test_layer_tail.lua）：本 MOD 各圖層現值 index 陣列
-- （依註冊順序；-1＝缺層）是否「以原順序連續佔據樣式尾端」；否＝需拆掉重掛。
-- 引擎按 index 由下往上畫（WorldMapRenderer.renderCellFeatures 0→N、後建在上），
-- 圖層存在但被壓在向量層之下時，water/forest 多邊形會畫在影像上（如 AnruisiTown
-- 城南向量湖泊蓋過倉庫區影像＝玩家所見「一大片藍色遮蓋」，2026-08-03 地圖包
-- 許願串 #4——該狀態的成因尚待自癒證據行從 console.txt 佐證：原版重建路徑
-- 全是 initDefaultStyleV1 的 styleAPI:clear() 起手、全有全無，單靠原版走不到
-- 「壓下」，只有第三方加層或未定位路徑會）。穩態基準＝V3+overlayPaper 重建後
-- 本 MOD 補掛在最後，故「連續尾端」判定與正常流程一致、穩態零動作。
-- test:layer-tail:start
local function layersNeedRebuild(indices, layerCount)
    for i = 1, #indices do
        -- -1 哨兵不可進算式：layerCount == #indices - i 時期望值恰為 -1，
        -- 缺層會被誤判就位（實務上 apply 恆在原版鋪 ~10 層後，防禦性守衛）
        if indices[i] == -1 then
            return true
        end
        if indices[i] ~= layerCount - #indices + i - 1 then
            return true
        end
    end
    return false
end
-- test:layer-tail:end

-- 樣式層掛載/自癒執行段（離線整合測試 scripts/test_layer_tail.lua 以 fake
-- styleAPI 打樁）：去重→stale 清掃→尾端檢查→必要時拆掉按序重掛。
-- 本 MOD 圖層恆佔樣式最上層是產品契約：層是全縮放不透明底圖，語意上必須蓋過
-- 向量層；代價＝第三方 MOD 若晚於本 MOD append style layer，會在本 MOD 覆蓋
-- 範圍內被壓下（兩個都做尾端守恆的 MOD 會互搶，非每幀、拆掛廉價，可接受）。
-- 刻意用拆掛而非 moveLayer（原版用例 ISMapDefinitions.lua:347）：pyramid 層只持
-- fileName+fill、圖資在 WorldMap images 側（WorldMapPyramidStyleLayer.java:10-11）
-- 不隨層拆建卸載，重建趨近零成本；moveLayer 得逐層搬＋自算位移 index。
-- test:layer-mount:start
local function mountPyramidLayers(styleAPI, entries)
    -- 每個「檔名」一層（引擎一層只綁一個檔名）——先以 layerId 去重：registry 有
    -- 同 zip 的 alias 條目（Chinatown 互斥變體）、legacy 約定名多 addon 同檔名。
    -- 重複 id 不會拋錯（WorldMapStyle.java:40-44 的 addLayer 無唯一性檢查；
    -- V1/V2 簽名的 throws IllegalArgumentException 是裝飾性宣告、整包無 throw
    -- 點）——後果更陰險：同 id 幽靈層讓 indexOfLayer/removeLayerById 只認第一
    -- 筆，尾端檢查永不成立＝每次呼叫全拆全掛＋log 刷屏。去重是「無條件重掛」
    -- 設計的必要前提（舊碼靠 indexOfLayer 跳過取得隱式去重，本函式必須顯式化）
    local uniqEntries, layerIds, seen = {}, {}, {}
    for _, e in ipairs(entries) do
        local layerId = "minidoracat_" .. (e.zip:gsub("%.pyramid%.zip$", ""))
        if not seen[layerId] then
            seen[layerId] = true
            uniqEntries[#uniqEntries + 1] = e
            layerIds[#layerIds + 1] = layerId
            mountedLayerIds[layerId] = true -- 記錄本 MOD 圖層 id（卸載用；重複記錄無妨）
        end
    end

    -- stale 清掃：上次掛過、本次不在集內的本 MOD 層（MapPackLayers 關閉、MP
    -- mapDir 閘門收緊）從「這個」style 移除——修掉世界地圖不重建就殘留舊圖層
    -- 的既有缺口。只動 styleAPI、不動共用 registry：mountedLayerIds 由世界地圖
    -- 與小地圖兩個 style 共用，刪 key 會讓另一側 removeMiniMapPyramidLayers 漏卸
    for id in pairs(mountedLayerIds) do
        if not seen[id] and styleAPI:indexOfLayer(id) ~= -1 then
            styleAPI:removeLayerById(id)
        end
    end

    -- 尾端守恆檢查（快照必須在清掃後：清掃會位移 index）。
    -- log 只在真正動層時輸出——本函式被開圖/樣式重建冪等重跑，無條件 log 會刷屏
    local indices, existed = {}, 0
    for i = 1, #layerIds do
        indices[i] = styleAPI:indexOfLayer(layerIds[i])
        if indices[i] ~= -1 then existed = existed + 1 end
    end
    if not layersNeedRebuild(indices, styleAPI:getLayerCount()) then return false end

    if existed > 0 then
        -- 自癒證據行「先印再動手」（中途失敗仍留診斷）＋指認當前最上層（壓層
        -- 兇手或亂序訊號）：玩家回報「藍色遮蓋」類問題時，console.txt 有此行
        -- ＝命中圖層順序窗口，最上層 id 直接指出來源
        local top = styleAPI:getLayerByIndex(styleAPI:getLayerCount() - 1)
        log("layer self-heal: our layers no longer occupy the style tail contiguously (found " .. existed .. " / expected "
            .. #layerIds .. "; current top layer id=" .. tostring(top and top:getID()) .. "), remounting all")
    end
    for i = 1, #layerIds do
        if indices[i] ~= -1 then
            styleAPI:removeLayerById(layerIds[i]) -- 原版用例：initDefaultStyleV3 移除 "forest"
        end
    end
    local okBuild, buildErr = pcall(function()
        for i, e in ipairs(uniqEntries) do
            local layer = styleAPI:newPyramidLayer(layerIds[i])
            layer:setPyramidFileName(e.zip)
            layer:addFill(0.0, 255.0, 255.0, 255.0, 255.0)
            if indices[i] == -1 then
                log("mounted pyramid: " .. e.path)
            end
        end
    end)
    if not okBuild then
        -- 建層中途失敗：newPyramidLayer 先 append 才設 filename（WorldMapStyleV2
        -- .java:21-25），殘層 id 齊全會讓下次尾端檢查誤判穩態（codex review 抓出）
        -- ——best-effort 全拆保證下次看到缺層必重試，再 rethrow 給呼叫點 pcall
        -- 記 log。最壞狀態＝本次全層消失、下一個掛載觸發點自癒
        for i = 1, #layerIds do
            if styleAPI:indexOfLayer(layerIds[i]) ~= -1 then
                styleAPI:removeLayerById(layerIds[i])
            end
        end
        error(buildErr, 0)
    end
    local added = #layerIds - existed
    if added > 0 then
        log("layers ready (added " .. added .. " / " .. #layerIds .. " pyramid layers total)")
    end
    return true -- 有拆掛重建（呼叫端據此失效穿透壓暗快照——重建層以全 alpha 掛回）
end
-- test:layer-mount:end

-- 原版的向量圖形（樹林、水、道路、建築；型別字串見 _Ghost.lua KIND_MAP）整片被底圖蓋住時，引擎照樣每幀畫：
-- 收起來世界地圖拉遠時每次重畫 10.5→6.3 ms（2026-12-24 E2E）。minZoom 加 100＝引擎整層跳過，減回來就復原；
-- 層與資料都不動，地名、街名是別的型別、照畫。只收墊在我們底圖下面的：別的 MOD 疊在底圖上面的線照畫
-- test:vector-layers:start
function Core.hideVectorLayers(styleAPI, hide)
    for i = 0, styleAPI:getLayerCount() - 1 do
        local layer = styleAPI:getLayerByIndex(i)
        if hide and mountedLayerIds[layer:getID()] then return end
        local kind = layer:getTypeString()
        if kind == "Polygon" or kind == "Line" then
            local z = layer:getMinZoom()
            if (z >= 100) ~= hide then layer:setMinZoom(hide and z + 100 or z - 100) end
        end
    end
end
-- 能不能收：載入的每個地圖目錄都有底圖；沒有底圖的地圖要靠向量圖形才看得到，有一張就整組照畫（沒底圖、但也沒有
-- 向量地圖檔的目錄本來就沒東西可畫，不算）。目錄清單拿不到＝照畫。zip 壞了讀不出範圍，寬度回 1
--（ImagePyramid.java:55、WorldMapImages.java:81），不算有底圖
function Core.imageryCovers(mapAPI, entries, loadedDirs)
    if not loadedDirs then return false end
    local has = {}
    for i = 1, #entries do
        local e = entries[i]
        if mapAPI:getImagePyramidWidthInSquares(e.path) > 1 then
            has[e.mapDir or ""] = true
            has[(e.zip:gsub("%.pyramid%.zip$", ""))] = true
        end
    end
    for dir in pairs(loadedDirs) do
        local base = "media/maps/" .. dir
        if not has[dir] and (fileExists(base .. "/worldmap.xml") or fileExists(base .. "/worldmap-forest.xml")) then
            return false
        end
    end
    return true
end
-- test:vector-layers:end

local function applyMiniMapPyramids(mapUI)
    -- 框線資料重建先於圖片化閘門：框線是 Lua 自繪、與圖片化無關（codex review）
    rebuildMapOverlays()
    -- 圖片化地圖總開關（預設開）：本函式是所有掛載路徑（世界地圖 init/樣式重建
    -- 補掛/開圖保險、小地圖 InitPlayer）的唯一入口——單點閘門。關閉時本函式
    -- 不掛載；世界地圖側的即時卸載由 modOptions:apply 呼叫 removeMiniMapPyramidLayers、
    -- 小地圖側由 Recreate 重建
    local imageryOn = getBoolOption("MapImagery", true) == true
    if ISWorldMap_instance and mapUI == ISWorldMap_instance then
        appliedWorldImagery = imageryOn -- 世界地圖側基準（instance 於 init 前已賦值，見下方 wrap 註解）
    end
    local mapAPI = mapUI.mapAPI
    local styleAPI = mapAPI:getStyleAPI()
    -- 房子的上色層（_Tint.lua）疊在底圖上面：先拿掉，底圖才佔得到最上層；下一幀 Core.tintUpdate 會重新疊上來
    if Core.tintClear then Core.tintClear(mapUI) end
    Core.hideVectorLayers(styleAPI, false)
    if not imageryOn then return end

    local entries, loadedDirs = collectPyramids()
    if #entries == 0 then
        log("no pyramid zip found, no layers added")
        return
    end

    -- 掛載 zip（Java 側 WorldMap.addImagePyramid 自帶去重，重開地圖重複呼叫安全）
    for _, e in ipairs(entries) do
        mapAPI:addImagePyramid(e.path)
    end

    -- 樣式層：疊在原版樣式之上，不清空原版（刻意不學 showTerrainImage 的
    -- styleAPI:clear()）。掛載/自癒細節見 mountPyramidLayers
    local rebuilt = mountPyramidLayers(styleAPI, entries)
    -- 穿透壓暗快照失效（防禦性前置條件，_Ghost.lua alphaUsed sentinel 契約）：拆掛
    -- 重建的層以全 alpha 掛回，dim 的同值冪等檢查（alphaUsed==滑條值）會誤判「已壓
    -- 過」而跳過重壓。**目前無活路徑**（三 lane review 呼叫點窮舉）：世界地圖單例
    -- 從不被 dim＝永無快照；InitPlayer 的 inner 在 applyGhost（其後才跑）前必無快照；
    -- Recreate＝整個 inner 換新、快照隨舊件消失。留著防未來新增「對既有 inner 原地
    -- 重掛」的路徑時穿透靜默回歸（成本＝兩行）。快照鍵＝layer:getID()，重建層同
    -- id、還原寫回重建前原值（255）＝no-op
    if rebuilt and mapUI._minidoracatGhostSnap then
        mapUI._minidoracatGhostSnap.alphaUsed = nil
    end

    mapAPI:setBoolean("ImagePyramid", true)
    Core.hideVectorLayers(styleAPI, Core.imageryCovers(mapAPI, entries, loadedDirs))
end

-- 純決策（離線測試矩陣覆蓋，見 scripts/test_key_migration.lua）：比對快照與現值
-- → 動作計畫。snap.worldImagery＝世界地圖側已套用狀態（nil＝尚未掛載過，不動）；
-- snap.hasMiniMap＝有小地圖實例才處理小地圖側（無小地圖仍要能切世界地圖——
-- AllowMiniMap 關閉情境，codex review 抓出）
-- test:apply-plan:start
local function computeApplyPlan(snap, cur)
    local plan = { reapplyWorldMap = false, clearCustomSize = false, recreate = false, live = false }
    if snap.worldImagery ~= nil and snap.worldImagery ~= cur.imagery then
        plan.reapplyWorldMap = true
    end
    if snap.hasMiniMap then
        local sizeChanged = snap.sizeIndex ~= cur.sizeIndex
        -- 尺寸下拉改動一律先清自訂尺寸——與其他開關同時改動也不可漏清
        -- （舊 elseif 鏈在 imagery+尺寸同改時漏清，codex review 抓出）
        plan.clearCustomSize = sizeChanged and cur.customSize ~= ""
        if (snap.imagery == true) ~= cur.imagery
            or (snap.packLayers == true) ~= cur.packLayers
            or sizeChanged
            or (snap.customSize or "") ~= cur.customSize then
            plan.recreate = true
        else
            plan.live = true
        end
    end
    return plan
end
-- test:apply-plan:end

--------------------------------------------------------------------------------
-- MOD 選項（PZAPI.ModOptions，B42 官方 API）
-- 主選單「選項 → 模組」頁；值由引擎存讀 ModOptions.ini
-- （MainOptions.lua:2823 load、3793 save，皆引擎自動，本 MOD 不碰檔案）。
--------------------------------------------------------------------------------

-- 尺寸倍率表：索引對應下拉選單項目順序（小=原版、中 1.5x、大 2x、特大 2.5x、迷你）。
-- 迷你的倍率 0＝縮放後為 0，由 Core.minimapSizeFor 夾到下限（按鈕列 4 格的寬度），得到正方形；
-- 排最後：MapSize 存的是索引，插在前面會讓舊設定跑掉
local SIZE_SCALES = { 1.0, 1.5, 2.0, 2.5, 0 }
local DEFAULT_SIZE_INDEX = 2 -- 預設「中」

local modOptions -- PZAPI Options 實例；PZAPI 不存在（版本過舊）時為 nil，一切走原版行為

-- 讀目前尺寸索引（防呆：選項不存在或存檔值超界時回預設）
local function getSizeIndex()
    if not modOptions then return DEFAULT_SIZE_INDEX end
    local opt = modOptions:getOption("MapSize")
    local idx = opt and opt:getValue()
    return SIZE_SCALES[idx] and idx or DEFAULT_SIZE_INDEX
end

getBoolOption = function(id, default) -- 本體（前置宣告見檔案上方）
    if not modOptions then return default end
    local opt = modOptions:getOption(id)
    if opt == nil then return default end
    return opt:getValue()
end

-- 政策 facade（全域 MinidoracatMiniMapPolicy，shared/ 於檔尾發布）：Java
-- SandboxOptions 為真相源（含 250ms 快取），並負責「管理員個人旁路」的白名單
-- 裁決。shared 目錄先於 client 載入（LuaManager.java:1243-1246
-- LoadDirBase("shared")→LoadDirBase("client")），故載入期取到的即完整表。
-- 缺席（舊版共用檔／載入失敗）＝下方全部讀取退回既有 SandboxVars 直讀，
-- 管理員旁路整組不存在＝fail closed。
local Policy = MinidoracatMiniMapPolicy

-- 沙盒管理閘門（media/sandbox-options.txt 定義）：客戶端每幀讀值——
-- 管理員沙盒面板改動同步後即時生效；缺表/缺鍵時回呼叫端提供的 default。
-- pn＝這次要判定的顯示對象（分割畫面各自判定，不得借 player 0 的權限）：
-- 戰術白名單鍵在該玩家的管理員戰術檢視生效時由 Policy 回 true。白名單外
-- （AllowNavShare／Export*／全部 AutoDrive gameplay）永不旁路，傳不傳 pn
-- 結果都一樣——那些呼叫點刻意「不傳 pn」以在程式碼上表明不旁路。
local function sandboxGate(name, default, pn)
    if Policy then return Policy.gate(name, default, pn) end
    local sb = SandboxVars and SandboxVars.MinidoracatMiniMap
    local v = sb and sb[name]
    if v == nil then return default end
    return v
end

-- 距離沙盒值 0 或缺值＝不限制；僅正數啟用距離閘門。AllInfoDistance＝全域距離
-- 上限（最優先）：與個別距離取較小的正值——個別值只能更嚴、不能放寬全域上限；
-- 只設全域時全部距離項目（殭屍/動物/載具/安全屋/POI/自訂區域）一體生效。
-- 戰術檢視生效時 Policy 對白名單距離鍵回 nil（不限制）＝旁路伺服器上限；
-- 玩家自訂滑條仍在 displayDist 收緊（旁路只解伺服器閘，不解自己的偏好）
-- test:sandbox-distance:start
local function sandboxDist(name, pn)
    if Policy then return Policy.sandboxDistance(name, pn) end
    local v = sandboxGate(name, 0)
    if type(v) ~= "number" or v <= 0 then v = nil end
    local g = sandboxGate("AllInfoDistance", 0)
    if type(g) == "number" and g > 0 and (not v or g < v) then return g end
    return v
end
-- test:sandbox-distance:end

-- 牲畜可見性：1=全部、2=隱藏其他安全屋內、3=僅我方安全屋內、4=全部隱藏。
-- 單機沒有可用的玩家間安全屋歸屬語意，前 3 檔等同全部顯示；第 4 檔仍有效。
-- 隱私檢視生效時 Policy 回 1（取最寬模式）；單機收斂亦由 Policy 內處理
-- test:livestock-effective-mode:start
local function livestockVisibilityMode(pn)
    if Policy then return Policy.livestockMode(pn) end
    local mode = sandboxGate("LivestockVisibility", 2)
    if type(mode) ~= "number" or mode < 1 or mode > 4 then mode = 2 end
    if not isClient() and mode ~= 4 then return 1 end
    return mode
end
-- test:livestock-effective-mode:end

-- combobox 值＝選中項索引（同 AdornMode 用法）；超界或無選項回預設
local function getComboIndex(id, default)
    if not modOptions then return default end
    local opt = modOptions:getOption(id)
    local v = opt and opt:getValue()
    if type(v) ~= "number" then return default end
    return v
end

-- slider 值（number）；無 PZAPI/選項回預設。夾 min/max：PZAPI load 對 slider
-- 接受任何 number（ModOptions.lua:310-311 不驗證值域），手改 ini 超界要防
local function getSliderValue(id, default, min, max)
    if not modOptions then return default end
    local opt = modOptions:getOption(id)
    local v = opt and opt:getValue()
    if type(v) ~= "number" then return default end
    if min and v < min then return min end
    if max and v > max then return max end
    return v
end

-- 地圖加繪的文字大小與標記大小（玩家滑條，每幀讀值＝拖動即時生效）。
-- 文字：本 MOD 畫在小地圖／世界地圖上的所有文字（名稱、座標列、距離、提示、圖例）共用
-- 一個倍率；街名／地名／玩家名是引擎自己畫的，Lua 改不了大小。倍率 1 維持原本 drawText
-- （像素不變），其餘走 drawTextZoomed（ISUIElement.lua:1260 → UIElement.java:178，以左上角縮放）
-- test:map-text:start
Core.mapTextZoom = function()
    return getSliderValue("MapTextScale", 100, 50, 300) / 100
end
Core.drawMapText = function(el, text, x, y, r, g, b, a, font, zoom)
    if zoom == 1 then
        el:drawText(text, x, y, r, g, b, a, font)
    else
        el:drawTextZoomed(text, x, y, zoom, r, g, b, a, font)
    end
end
-- 標記大小（px，預設 16＝原尺寸）：家／收藏、導航旗與行程站、搜尋落點、addon marker 共用
Core.markerIconSize = function()
    return getSliderValue("MarkerIconSize", 16, 8, 48)
end
-- test:map-text:end

-- 地圖圖層的「顯示在」兩格：[1]＝小地圖、[2]＝世界地圖（2026-10-18 使用者裁定）。設定視窗的「顯示在」列、
-- 分類開關、搜尋、ESC 頁註冊、一次性遷移與各圖層繪製端都讀這一張。每格：id＝ModOptions 鍵、
-- label＝ESC 頁與設定搜尋的標籤、default＝新安裝的值、on＝分類開關打開時寫入的值（關＝兩格都清），
-- gate／livestock／mpOnly／shAll 同設定視窗 tick 的停用條件。layer＝屬於「地圖圖層」：世界地圖選項面板的
-- 「地圖圖層」（WMLayers）取消時這一層在世界地圖不畫；玩家與導航三項不算（不是圖層）
-- test:layer-maps:start
Core.LAYER_MAPS = {
    poi = { layer = true,
        { id = "PoiIcons", label = "UI_MinidoracatMiniMap_PoiIcons", default = true, on = true },
        { id = "WMPoiIcons", label = "UI_MinidoracatMiniMap_WMPoiIcons", default = true, on = true } },
    tint = { layer = true,
        { id = "TintOnMini", label = "UI_MinidoracatMiniMap_TintOnMini", default = true, on = true },
        { id = "TintOnWorld", label = "UI_MinidoracatMiniMap_TintOnWorld", default = true, on = true } },
    parking = { layer = true,
        { id = "ParkingLayer", label = "UI_MinidoracatMiniMap_ParkingLayer", default = true, on = true },
        { id = "WMParkingLayer", label = "UI_MinidoracatMiniMap_WMParkingLayer", default = true, on = true } },
    pumps = { layer = true,
        { id = "PumpLayer", label = "UI_MinidoracatMiniMap_PumpLayer", default = true, on = true },
        { id = "WMPumpLayer", label = "UI_MinidoracatMiniMap_WMPumpLayer", default = true, on = true } },
    zones = { layer = true,
        { id = "ZoneLayer", label = "UI_MinidoracatMiniMap_ZoneLayer", default = true, on = true },
        { id = "WMZoneLayer", label = "UI_MinidoracatMiniMap_WMZoneLayer", default = true, on = true } },
    zombie = { layer = true,
        { id = "ZombieDots", label = "UI_MinidoracatMiniMap_ZombieDots", default = false, on = true,
            gate = "AllowZombieDots" },
        { id = "WMZombieDots", label = "UI_MinidoracatMiniMap_WMZombieDots", default = false, on = false,
            gate = "AllowZombieDots" } },
    wild = { layer = true,
        { id = "AnimalWild", label = "UI_MinidoracatMiniMap_AnimalWild", default = false, on = true,
            gate = "AllowAnimalDots" },
        { id = "WMAnimalWild", label = "UI_MinidoracatMiniMap_WMAnimalWild", default = false, on = false,
            gate = "AllowAnimalDots" } },
    livestock = { layer = true,
        { id = "AnimalLivestock", label = "UI_MinidoracatMiniMap_AnimalLivestock", default = false, on = true,
            gate = "AllowAnimalDots", livestock = true },
        { id = "WMAnimalLivestock", label = "UI_MinidoracatMiniMap_WMAnimalLivestock", default = false, on = false,
            gate = "AllowAnimalDots", livestock = true } },
    vehicles = { layer = true,
        { id = "VehicleDots", label = "UI_MinidoracatMiniMap_VehicleDots", default = false, on = true,
            gate = "AllowVehicleDots" },
        { id = "WMVehicleDots", label = "UI_MinidoracatMiniMap_WMVehicleDots", default = false, on = false,
            gate = "AllowVehicleDots" } },
    safehouse = { layer = true,
        { id = "SafehouseOnMini", label = "UI_MinidoracatMiniMap_SafehouseOnMini", default = true, on = true,
            shAll = true },
        { id = "SafehouseOnWorld", label = "UI_MinidoracatMiniMap_SafehouseOnWorld", default = true, on = true,
            shAll = true } },
    places = {
        { id = "Places", label = "UI_MinidoracatMiniMap_Places", default = true, on = true },
        { id = "WMPlaces", label = "UI_MinidoracatMiniMap_WMPlaces", default = true, on = true } },
    navRoute = {
        { id = "NavRoute", label = "UI_MinidoracatMiniMap_NavRoute", default = true, on = true },
        { id = "WMNavRoute", label = "UI_MinidoracatMiniMap_WMNavRoute", default = true, on = true } },
    -- 自訂道路（_RoadDraw.lua）：同導航路線，不算地圖圖層（世界地圖「地圖圖層」總開關不管它）
    customRoads = {
        { id = "CustomRoads", label = "UI_MinidoracatMiniMap_RoadLayerMini", default = true, on = true },
        { id = "WMCustomRoads", label = "UI_MinidoracatMiniMap_RoadLayerWorld", default = true, on = true } },
    -- 手繪線（_Sketch.lua）：同自訂道路，不算地圖圖層
    sketch = {
        { id = "Sketch", label = "UI_MinidoracatMiniMap_SketchLayerMini", default = true, on = true },
        { id = "WMSketch", label = "UI_MinidoracatMiniMap_SketchLayerWorld", default = true, on = true } },
    shared = {
        { id = "SharedTargets", label = "UI_MinidoracatMiniMap_SharedTargets", default = true, on = true,
            mpOnly = true },
        { id = "WMSharedTargets", label = "UI_MinidoracatMiniMap_WMSharedTargets", default = true, on = true,
            mpOnly = true } },
    -- MOD 地圖框線（drawMapBounds）：選項只在有地圖包時註冊（_Settings.lua「MOD 地圖」分類）；不算地圖圖層，
    -- 兩格預設都開（2026-11-02 設計稿 minimap-mapbounds-1102 使用者裁定：伺服器以預設顯示為重）
    mapBounds = {
        { id = "MapBounds", label = "UI_MinidoracatMiniMap_MapBounds", default = true, on = true,
            gate = "AllowMapBounds" },
        { id = "WMMapBounds", label = "UI_MinidoracatMiniMap_WMMapBounds", default = true, on = true,
            gate = "AllowMapBounds" } },
}
-- 這一層畫不畫：surface＝"mini"／"world"（同功能閘門與 marker 的表面名）；nil＝任一張地圖有開
-- （資料要不要建、路線要不要算；不看 WMLayers——那只收起世界地圖上的繪製）。每幀被呼叫：兩次選項查找
function Core.layerOn(name, surface)
    local cells = Core.LAYER_MAPS[name]
    if surface == "world" then
        if cells.layer and not getBoolOption("WMLayers", true) then return false end
        return getBoolOption(cells[2].id, cells[2].default) == true
    end
    local mini = getBoolOption(cells[1].id, cells[1].default) == true
    if surface == "mini" or mini then return mini end
    return getBoolOption(cells[2].id, cells[2].default) == true
end
-- test:layer-maps:end

-- 顯示距離合成（取樣/繪製端一律經此取距離）：伺服器個別值（sandboxDist 內已
-- 併全域上限 AllInfoDistance，並套管理員戰術旁路）與玩家自訂值（Client<沙盒
-- 選項名>，ESC 頁與設定視窗各圖層分類的「顯示距離」同一滑條）取較小正值——玩家只能
-- 收緊、不能放寬伺服器閘；0/缺值＝該層不限制。
-- pn＝顯示對象（分割畫面各自判定）；管理員旁路把 server 端拿掉後，玩家自己
-- 的 Client* 滑條照舊生效（旁路不解自己的偏好）
-- test:display-distance:start
local CLIENT_DIST_MAX = 2000 -- 客戶端滑條值域上限（ESC 頁/統一視窗/夾限同值）
local function displayDist(name, pn)
    local server = sandboxDist(name, pn)
    local mine = getSliderValue("Client" .. name, 0, 0, CLIENT_DIST_MAX)
    if mine > 0 and (not server or mine < server) then return mine end
    return server
end
-- test:display-distance:end

-- 按鈕列（titleBar＋bottomPanel adornments）是否「永遠顯示」（combobox 索引 1=滑鼠
-- 懸停時（原版）、2=永遠顯示）。預設永遠顯示；無 PZAPI（選項不存在）時維持原版行為。
local function isAdornAlways()
    if not modOptions then return false end
    local opt = modOptions:getOption("AdornMode")
    local v = opt and opt:getValue()
    if v ~= 1 and v ~= 2 then return true end -- 存檔值超界：回預設「永遠顯示」
    return v == 2
end


-- 「顯示整張地圖（單人）」：玩家自己打開時才關原版 HideUnvisited。只改畫面，known／visited 一格都不寫，
-- 關掉就恢復。值跟著存檔走（ModData → 該存檔的 global_mod_data.bin，GlobalModData.java:258-276），
-- 不放 ModOptions（全部存檔共用一份）。多人與自己開房的主機 isClient() 都是真：不讀值也不動地圖
-- test:reveal-map:start
function Core.revealOn()
    local saved = not isClient() and ModData.get("MinidoracatMiniMap")
    return saved and saved.revealMap == true or false
end
-- 打開時引擎把「迷霧」換成 nil（UIWorldMap.java:182-186），繪圖執行緒可能還在畫舊畫面、剛檢查完就去讀它：例外會跳過
-- GL 狀態還原，同 Core.heatViewUnsafe 那種閃退。所以地圖視窗先停畫 3 個遊戲格（setDefaultDraw 只管頂層要不要畫，
-- 開關狀態不變，UIManager.java:310-321），舊畫面都畫完（SpriteRenderer.pushFrameDown）才切換；剛關掉的也要等。
-- 關掉開關是 nil 換成有，沒有這個問題，立刻套用
function Core.revealSet(on)
    if isClient() then return end
    ModData.getOrCreate("MinidoracatMiniMap").revealMap = on
    local inners, windows, world, left = {}, {}, ISWorldMap_instance, 3
    for pn = 0, 3 do -- 分割畫面每個座位各有一張小地圖
        local mm = getPlayerMiniMap(pn)
        if mm and mm.inner and mm.inner.mapAPI then
            inners[#inners + 1] = mm.inner
            windows[#windows + 1] = mm.javaObject
        end
    end
    if world then windows[#windows + 1] = world.javaObject end
    local function apply()
        local hide = not Core.revealOn() -- 等的時候可能又被關掉
        for i = 1, #inners do inners[i].mapAPI:setBoolean("HideUnvisited", hide) end
        if world then world:setHideUnvisitedAreas(hide) end
    end
    if not on then return apply() end
    if Core.revealStep then Events.OnTickEvenPaused.Remove(Core.revealStep) end -- 前一輪還在等：重新數
    for i = 1, #windows do windows[i]:setDefaultDraw(false) end
    local function step()
        left = left - 1
        if left > 0 then return end
        Events.OnTickEvenPaused.Remove(step)
        Core.revealStep = nil
        apply()
        for i = 1, #windows do windows[i]:setDefaultDraw(true) end
    end
    Core.revealStep = step
    Events.OnTickEvenPaused.Add(step)
end
-- 打開後沒去過的格子也要跑：引擎每次重畫先把畫面內每格的向量圖形全抄一遍，才發現沒有圖層要畫它們
-- （WorldMapRenderer.java:1003-1049；世界地圖拉到最遠約 12.6 萬個，多 1.6 ms）。向量圖層都被底圖蓋住而收起來時
-- （Core.hideVectorLayers），把世界地圖的向量資料拿掉；其他情形照原本的檔案清單放回去。世界地圖每次重畫跑一次。
-- 小地圖不載樹林、範圍小，差不到 0.15 ms，不處理；除錯模式的圖形查詢工具要讀這份資料，也不處理
function Core.trimWorldMap(map)
    local trim, drop = map._minidoracatTrim, Core.revealOn() and not getDebug()
    if not (trim or drop) then return end
    local api = map.mapAPI
    if drop then
        trim = trim or {}
        map._minidoracatTrim = trim
        -- 別的 MOD 可能晚點才加或改自己的圖層：層數變了就重看，沒變也每重畫 60 次重看一次（1～3 秒）
        local style = api:getStyleAPI()
        local count = style:getLayerCount()
        if trim.count ~= count or trim.age >= 60 then
            trim.count, trim.age, trim.vector = count, 0, false
            for i = 0, count - 1 do
                local layer = style:getLayerByIndex(i)
                local kind = layer:getTypeString()
                if (kind == "Polygon" or kind == "Line") and layer:getMinZoom() < 100 then
                    trim.vector = true
                    break
                end
            end
        end
        trim.age = trim.age + 1
        drop = not trim.vector
    else
        map._minidoracatTrim = nil
    end
    if not drop then
        if trim.wait then api:setBoolean("Features", true) end
        if trim.files then
            -- 檔案引擎留在記憶體，不會重讀；放回第一份時視角會被重設（UIWorldMapV1.java:78-92）
            local x, y, zoom = api:getCenterWorldX(), api:getCenterWorldY(), api:getZoomF()
            for i = 1, #trim.files do api:addData(trim.files[i]) end
            api:setZoom(zoom)
            api:centerOn(x, y)
        end
        trim.wait, trim.files = nil, nil
    elseif trim.files then
        return
    elseif api:getBoolean("Features") then
        -- 先請引擎改成一格一格貼底圖（不讀向量資料）。繪圖執行緒手上最多還有三張舊畫面在讀這份清單，
        -- 等它們畫完才拿掉（SpriteRenderer.pushFrameDown）；等的時候被別人開回去就重新等
        trim.wait = 0
        api:setBoolean("Features", false)
    elseif trim.wait then
        trim.wait = trim.wait + 1
        if trim.wait < 4 then return end
        trim.wait, trim.files = nil, {}
        for i = 0, api:getDataCount() - 1 do trim.files[i + 1] = api:getDataFileByIndex(i) end
        api:clearData()
        api:setBoolean("Features", true)
    end
end
-- test:reveal-map:end

-- 把圖層開關套到指定小地圖 mapAPI（引擎選項名出自 WorldMapRenderer.java）
-- test:map-toggles:start
local function applyToggleOptions(mapAPI)
    mapAPI:setBoolean("Players", getBoolOption("Players", true))
    if isClient() then
        -- 隊友圖標與名字一起控（僅多人有效；單機照原版不動這兩個選項）
        local showRemote = getBoolOption("RemotePlayers", true)
        mapAPI:setBoolean("RemotePlayers", showRemote)
        mapAPI:setBoolean("PlayerNames", showRemote)
        -- 其他玩家標記：原版每場從 true 開始（WorldMapRenderer.java:152）、兩個原版面板都不存
        -- （ISMiniMap.lua:605-616、ISWorldMap.lua:1385-1404），這裡套回 ModOptions 存的值
        mapAPI:setBoolean("RemoteSymbols", getBoolOption("RemoteSymbols", true))
    end
    mapAPI:setBoolean("ZombieIntensity", getBoolOption("ZombieIntensity", false))
    -- 預設 true 跟隨引擎預設（WorldMapRenderer.java:122）——預設關會讓已開「符號」
    -- 的玩家裝 MOD 後地名消失。實際顯示還需齒輪面板的「符號(Symbols)」開啟
    -- （符號繪製整體被 Symbols 閘住，WorldMapRenderer.java:2151）。
    local placeNames = getBoolOption("PlaceNames", true)
    mapAPI:setBoolean("PlaceNames", placeNames)
    -- 地名開啟時連帶強制開 Symbols：原版會把 Symbols 關閉狀態存進 WorldMapSettings
    -- 跨場持久（ISMiniMap.lua:605-633 saveSettings/restoreSettings），不耦合就會出現
    -- 「開了地名卻永遠沒地名」死狀態；反向（地名關）不動 Symbols
    if placeNames then mapAPI:setBoolean("Symbols", true) end
    -- 實驗性文字註記：關閉 MiniMapSymbols 模式讓文字符號可畫（地名仍需
    -- PlaceNames＋Symbols 開啟）；代價是符號不再夾限縮放、玩家自畫標記
    -- 以完整尺寸顯示（WorldMapBaseSymbol.java:190/201），近 zoom 下可能偏大。
    -- 本函式只套用在角落小地圖的 mapAPI，不影響世界地圖。
    mapAPI:setBoolean("MiniMapSymbols", not getBoolOption("TextAnnotations", false))
    -- 街名（ShowStreetNames）不在這裡設：ISMiniMapInner:prerender 的縮放閘門每幀依選項決定
    -- 新建的小地圖補套「顯示整張地圖」；沒打開就不碰 HideUnvisited（原版建圖時已是 true）
    if Core.revealOn() then mapAPI:setBoolean("HideUnvisited", false) end
end
-- test:map-toggles:end

-- 其他玩家標記寫到所有現存地圖（各玩家小地圖＋世界地圖單例）。三個入口（設定視窗／ESC 頁、
-- 小地圖齒輪、世界地圖選項）改值後都呼叫它，兩張地圖才會一致
-- test:remote-symbols-sync:start
function Core.syncRemoteSymbols(value)
    if not isClient() then return end
    for pn = 0, 3 do
        local mm = getPlayerMiniMap(pn)
        local api = mm and mm.inner and mm.inner.mapAPI
        if api then api:setBoolean("RemoteSymbols", value) end
    end
    local wm = ISWorldMap_instance
    if wm and wm.mapAPI then wm.mapAPI:setBoolean("RemoteSymbols", value) end
end
-- test:remote-symbols-sync:end

-- 外框底色不透明度：縮放 outer／bottomPanel／titleBar 的 backgroundColor.a
-- （原版值首次套用時快照在 _minidoracatBgA，切回「原版」可還原）。
-- 地圖本體是 GPU 直繪（UIElement 無整體 alpha API），只能調整外框視覺重量。
local CHROME_FACTORS = { 1.0, 0.5, 0.15 }
-- 卡片式外框厚度（px）：皮膚圓角（CORNER=6，_Skin.lua:23）需要地圖內容離
-- 外框角落 ≥ 圓角半徑，否則直角地圖貼圖蓋掉圓弧——8＝6 弧＋2 餘裕。
-- 注入點在 InitPlayer 的 ISMiniMapOuter.new 覆寫（createChildren 用它排
-- inner/bottomPanel/adorned 全布局，ISMiniMap.lua:407/419/479-496 連動）
local CHROME_BORDER = 8
local function applyChromeOpacity(mm)
    local f = CHROME_FACTORS[getComboIndex("Opacity", 1)] or 1.0
    -- 穿透模式：外框強制取最淡檔（「看得到摸不到＝變淡」單一心智模型），
    -- 退出時本函式重跑即還原玩家原檔位（_minidoracatBgA 快照）
    if getBoolOption("GhostMode", false) then f = math.min(f, CHROME_FACTORS[3]) end
    -- titleBar 不在此列：它的背景是 prerender 直繪材質、不吃 backgroundColor
    -- （ISMiniMap.lua:354-357），由下方 prerender wrap 以因子重畫
    local parts = { mm, mm.bottomPanel }
    for i = 1, #parts do
        local el = parts[i]
        if el and el.backgroundColor then
            el._minidoracatBgA = el._minidoracatBgA or el.backgroundColor.a
            el.backgroundColor.a = el._minidoracatBgA * f
        end
    end
end

-- 標題列皮膚化＋透明度：皮膚在（Core.Skin）＝圓上兩角淡填色（TITLEBAR_FILL
-- 疊在外框皮膚底上，同統一設定視窗標題列做法），alphaScale 帶入外框不透明度
-- 因子（Skin.fill 第 8 參，_Skin.lua:108）。皮膚缺席退回原版材質路徑：原版
-- prerender 是單行 alpha=1 材質直繪（ISMiniMap.lua:354-357，
-- drawTextureScaled(titlebarbkg,1,1,w-2,th-2,1,1,1,1)），已畫上去的無法事後
-- 調淡，只能在因子 <1 時以相同引數改 alpha 重畫（忠實複製，引數順序 a,r,g,b）。
-- 底圖之後兩條路徑都畫玩家座標（_Nav.lua Core.drawTitleCoords：放不下或錄製狀態佔寬就不畫，inner 退回膠囊）
if ISMiniMapTitleBar and ISMiniMapTitleBar.prerender then
    local originalTitleBarPrerender = ISMiniMapTitleBar.prerender
    function ISMiniMapTitleBar:prerender()
        local f = CHROME_FACTORS[getComboIndex("Opacity", 1)] or 1.0
        if getBoolOption("GhostMode", false) then f = math.min(f, CHROME_FACTORS[3]) end
        local Skin = Core.Skin
        local th = self:titleBarHeight()
        if Skin then
            Skin.fill(self, 0, 0, self.width, th, Skin.COLORS.TITLEBAR_FILL, true, f)
        elseif f >= 1.0 then
            originalTitleBarPrerender(self)
        else
            self:drawTextureScaled(self.titlebarbkg, 1, 1, self:getWidth() - 2, th - 2, f, 1, 1, 1)
        end
        -- 模組缺席 pcall(nil) 回 false；持久錯誤 log 一次
        local tcOk, tcErr = pcall(Core.drawTitleCoords, self)
        if not tcOk and Core.drawTitleCoords and not self._minidoracatTitleCoordsErrLogged then
            self._minidoracatTitleCoordsErrLogged = true
            log("title bar coords draw failed: " .. tostring(tcErr))
        end
    end
end

--------------------------------------------------------------------------------
-- 邊緣拖曳縮放：常數與自訂尺寸解析（滑鼠互動 hook 在檔案下方「邊緣拖曳縮放」一節；
-- 這裡先定義是因為 modOptions:apply() 與 InitPlayer hook 都要用）
--------------------------------------------------------------------------------

Core.RESIZE_MIN = 180        -- 基準尺寸下限（px）；InitPlayer 每次依字級重設成按鈕列 4 格的寬度（Core.toolbarMinWidth），_Resize.lua 每次讀 Core 欄位取即時值
local RESIZE_MAX_RATIO = 0.85 -- 尺寸上限 = 玩家螢幕短邊 85%（實測 70% 太緊）

-- 縮放 hook／外框調色／取消縮放本體在 MinidoracatMiniMap_Resize.lua（載入序在本檔之後），
-- 本檔呼叫點一律呼叫時查 Core.installResizeHooks／Core.chromeTintBorder＋nil 防呆。
-- 按鈕列擴充前置宣告（InitPlayer 要用；本體見按鈕列一節）。統一設定視窗已拆至
-- MinidoracatMiniMap_Settings.lua，開窗入口改經 Core.toggleSettingsWindow 呼叫時查表
local installMinidoracatButtons

-- 尺寸上限（getPlayerScreenWidth/Height 用例 ISMiniMap.lua:701-702）
local function resizeMax(playerNum)
    return math.floor(math.min(getPlayerScreenWidth(playerNum), getPlayerScreenHeight(playerNum)) * RESIZE_MAX_RATIO)
end

-- 讀自訂尺寸欄位原始字串（apply()/InitPlayer 判斷欄位是否變動用）
local function getCustomSizeRaw()
    if not modOptions then return "" end
    local opt = modOptions:getOption("CustomSize")
    return opt and tostring(opt:getValue() or "") or ""
end

-- 解析自訂尺寸「寬x高」（邊緣拖曳縮放自動寫入；清空欄位＝回到下拉尺寸）。
-- 回傳夾限後的 w, h；沒設或格式不對回 nil。
-- Kahlua 有 string.match（用例 ISChat.lua:563）。
local function getCustomSize(playerNum)
    local v = getCustomSizeRaw()
    local w, h = string.match(v, "^%s*(%d+)%s*[xX]%s*(%d+)%s*$")
    if not w then return nil end
    local maxWH = resizeMax(playerNum)
    w = math.max(Core.RESIZE_MIN, math.min(maxWH, tonumber(w)))
    h = math.max(Core.RESIZE_MIN, math.min(maxWH, tonumber(h)))
    return w, h
end

-- 圖標染色下拉的共用項目序（＝繪製端 ADOTS_PALETTE 索引，兩表順序必須一致）：
-- Okabe-Ito 色盲友善色系（紅綠色盲下八色仍可辨），綠/天藍沿用實測亮度
local ADOTS_COLOR_ITEMS = {
    "UI_MinidoracatMiniMap_IColor_White", "UI_MinidoracatMiniMap_IColor_Green",
    "UI_MinidoracatMiniMap_IColor_Orange", "UI_MinidoracatMiniMap_IColor_Sky",
    "UI_MinidoracatMiniMap_IColor_Yellow", "UI_MinidoracatMiniMap_IColor_Magenta",
    "UI_MinidoracatMiniMap_IColor_Blue", "UI_MinidoracatMiniMap_IColor_Vermilion",
}

if PZAPI and PZAPI.ModOptions then
    modOptions = PZAPI.ModOptions:create("MinidoracatMiniMap", "UI_MinidoracatMiniMap_Options")

    -- ESC 頁順序與標題照齒輪設定的分類（2026-10-07 設定重整）：鍵名不變，存好的值照樣讀得到。
    -- 分組＝addSeparator＋addTitle。文字欄集中到最後的「進階」。
    -- 地圖包／自訂區域的條件選項在 _Settings.lua 的 OnGameBoot 接在最後（PZAPI 不能中插）。
    -- 注意：combobox 的 tooltip 在 MainOptions.lua（2942-2965）沒有被顯示，故不設；slider 分支
    -- 也不渲染 tooltip（MainOptions.lua:3024-3031），所以「0＝不限」寫成頁首說明（addDescription
    -- 註冊時 getText；翻譯在 Lua 之前載入：GameWindow.java:988-993、ResetLua＝Core.java:3925／3949）。
    local combo
    modOptions:addDescription("UI_MinidoracatMiniMap_EscDistanceNote")

    -- 底圖與文字 ------------------------------------------------------------------
    modOptions:addTitle("UI_MinidoracatMiniMap_SecBase")
    -- 圖片化地圖總開關（預設開）：關閉＝不掛任何 pyramid 圖層，小地圖/世界地圖
    -- 回到原版向量樣式；圖標/資源點等其他功能不受影響。MOD 地圖無渲染圖者本就
    -- 顯示原版樣式（多數地圖 MOD 自帶向量 worldmap 資料），關閉後同理
    modOptions:addTickBox("MapImagery", "UI_MinidoracatMiniMap_MapImagery", true,
        "UI_MinidoracatMiniMap_MapImagery_tooltip")
    -- 世界地圖上的 MiniMap 地圖圖層總開關（預設開；世界地圖選項面板也有一顆「地圖圖層」）：取消＝世界地圖
    -- 不畫 Core.LAYER_MAPS 裡 layer 的那幾層，各層自己的「顯示在」格不動（Core.layerOn、ISWorldMap prerender 包裝）
    modOptions:addTickBox("WMLayers", "UI_MinidoracatMiniMap_WMLayersEsc", true,
        "UI_MinidoracatMiniMap_WMLayers_tooltip")
    modOptions:addTickBox("PlaceNames", "UI_MinidoracatMiniMap_PlaceNames", true,
        "UI_MinidoracatMiniMap_PlaceNames_tooltip")
    -- 街名：原版只有世界地圖載入街道資料（ISWorldMap.lua:1450→
    -- MapUtils.initDefaultStreetData），小地圖從未載入 streets.xml，
    -- ShowStreetNames 預設開也無字可畫——本 MOD 於小地圖建立時補載資料（見
    -- InitPlayer wrapper），此開關控制顯示（引擎選項 ShowStreetNames）。
    modOptions:addTickBox("StreetNames", "UI_MinidoracatMiniMap_StreetNames", true,
        "UI_MinidoracatMiniMap_StreetNames_tooltip")
    -- 實驗性：小地圖完整符號模式。原版小地圖固定 MiniMapSymbols=true
    -- （ISMiniMap.lua:733），該模式下文字符號一律不畫（WorldMapTextSymbol.java:168）
    -- ——「顯示地名」在角落小地圖因此看不到字，只有世界地圖（M）有效。
    modOptions:addTickBox("TextAnnotations", "UI_MinidoracatMiniMap_TextAnnotations", false,
        "UI_MinidoracatMiniMap_TextAnnotations_tooltip")
    -- chunk 格線（預設關）：8×8 格 chunk 的棋盤格底色／格線／所在 chunk 編號與範圍，
    -- 小地圖與世界地圖共用（_ChunkGrid.lua）；繪製端每幀讀值即時生效
    modOptions:addTickBox("ChunkGrid", "UI_MinidoracatMiniMap_ChunkGrid", false,
        "UI_MinidoracatMiniMap_ChunkGrid_tooltip")
    modOptions:addTickBox("ChunkGridLabels", "UI_MinidoracatMiniMap_ChunkGridLabels", true,
        "UI_MinidoracatMiniMap_ChunkGridLabels_tooltip")
    -- 地圖文字大小（%）：繪製端每幀讀值（Core.mapTextZoom）
    modOptions:addSlider("MapTextScale", "UI_MinidoracatMiniMap_MapTextScale", 50, 300, 10, 100)

    -- 玩家與導航 ------------------------------------------------------------------
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SecPlaces")
    modOptions:addTickBox("Players", "UI_MinidoracatMiniMap_Players", true,
        "UI_MinidoracatMiniMap_Players_tooltip")
    -- 朝向箭頭與視野扇形（_Nav.lua Core.drawPlayerFacing）：兩張地圖共用，跟著各自的自己圖標顯示；
    -- 其他玩家另要「顯示隊友圖標」與伺服器沙盒 RemoteFacingDisplay
    modOptions:addTickBox("PlayerFacing", "UI_MinidoracatMiniMap_PlayerFacing", true,
        "UI_MinidoracatMiniMap_PlayerFacing_tooltip")
    modOptions:addTickBox("PlayerCone", "UI_MinidoracatMiniMap_PlayerCone", true,
        "UI_MinidoracatMiniMap_PlayerCone_tooltip")
    modOptions:addTickBox("RemotePlayers", "UI_MinidoracatMiniMap_RemotePlayers", true,
        "UI_MinidoracatMiniMap_RemotePlayers_tooltip")
    modOptions:addTickBox("RemoteFacing", "UI_MinidoracatMiniMap_RemoteFacing", true,
        "UI_MinidoracatMiniMap_RemoteFacing_tooltip")
    -- 別層標示（_Nav.lua drawFacingBuf、_Dots.lua drawZombieDotsOn）：殭屍點別層變淡；其他玩家的箭頭照樣式
    -- 1＝BFH（別層小一號，樓上亮、樓下暗）、2＝BF6（箭頭裡加上下小三角）
    modOptions:addTickBox("FloorMarks", "UI_MinidoracatMiniMap_FloorMarks", true,
        "UI_MinidoracatMiniMap_FloorMarks_tooltip")
    combo = modOptions:addComboBox("FloorMarkStyle", "UI_MinidoracatMiniMap_FloorMarkStyle",
        "UI_MinidoracatMiniMap_FloorMarkStyle_tooltip")
    combo:addItem("UI_MinidoracatMiniMap_FloorMarkStyle_BFH", true) -- 預設 BFH
    combo:addItem("UI_MinidoracatMiniMap_FloorMarkStyle_BF6", false)
    -- 家與收藏點標記（兩格預設開，Core.LAYER_MAPS.places）：關＝那張地圖不畫，回家與收藏清單照常（_Places.lua drawPlaces）
    modOptions:addTickBox("Places", "UI_MinidoracatMiniMap_Places", true,
        "UI_MinidoracatMiniMap_Places_tooltip")
    modOptions:addTickBox("WMPlaces", "UI_MinidoracatMiniMap_WMPlaces", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    -- 陣營分享的目標（兩格預設開）：關＝那張地圖不畫分享旗與分享路線（_Nav.lua／_NavRoute.lua）
    modOptions:addTickBox("SharedTargets", "UI_MinidoracatMiniMap_SharedTargets", true,
        "UI_MinidoracatMiniMap_SharedTargets_tooltip")
    modOptions:addTickBox("WMSharedTargets", "UI_MinidoracatMiniMap_WMSharedTargets", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    -- 其他玩家標記（預設開，多人才有作用）：原版齒輪與世界地圖選項各有一顆、原版都不存。
    -- 本 MOD 存這裡，兩張地圖與兩個原版面板都跟它同步（applyToggleOptions、Core.syncRemoteSymbols）
    modOptions:addTickBox("RemoteSymbols", "IGUI_MapOption_RemoteSymbols", true,
        "IGUI_MapOption_RemoteSymbols_tooltip")
    -- 只看陣營與安全屋成員的標記（預設關，多人才有作用）：用本機可見旗標篩，不碰原版隱藏名單
    -- （_RemoteSymbols.lua；設定視窗、世界地圖選項面板也各有一顆）
    modOptions:addTickBox("RemoteTrustedOnly", "UI_MinidoracatMiniMap_RemoteTrustedOnly", false,
        "UI_MinidoracatMiniMap_RemoteTrustedOnly_tooltip")
    -- 新放的標記預設分享給誰（預設私人＝原版行為，多人才有作用）：1 私人、2 全部可見、3 陣營與安全屋。
    -- 世界地圖放好標記或文字後照這裡分享（_RemoteSymbols.lua），之後照樣能用原版「分享」個別改
    combo = modOptions:addComboBox("SymbolShareDefault", "UI_MinidoracatMiniMap_SymbolShareDefault",
        "UI_MinidoracatMiniMap_SymbolShareDefault_tooltip")
    combo:addItem("UI_MinidoracatMiniMap_SymbolShareDefault_Private", true)
    combo:addItem("UI_MinidoracatMiniMap_SymbolShareDefault_Everyone", false)
    combo:addItem("UI_MinidoracatMiniMap_SymbolShareDefault_Team", false)
    -- 導航路線（0.17.0，兩格預設開）：右鍵目標後沿道路畫路線（_NavRoute.lua 全套引擎）。純顯示功能
    -- 不設沙盒 gate；那張地圖的格關＝那裡不畫路線；兩格都關＝退回直線旗標、設目標不觸發建圖、行程預覽停算。
    -- 例外：開啟搜尋視窗（_Search.lua）仍會 kick 引擎——街名搜尋需要索引，
    -- 索引與 graph 同一條建置流水線（一次性背景成本，非每幀）
    modOptions:addTickBox("NavRoute", "UI_MinidoracatMiniMap_NavRoute", true,
        "UI_MinidoracatMiniMap_NavRoute_tooltip")
    modOptions:addTickBox("WMNavRoute", "UI_MinidoracatMiniMap_WMNavRoute", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    -- 走完的行程留在地圖上（預設關）：關＝最後一站到達後，站號標記從小地圖與世界地圖
    -- 消失（_Nav.lua drawTripTargets）；行程頁仍列出結果，下一次加點或設目標就開新行程
    modOptions:addTickBox("KeepFinishedTrip", "UI_MinidoracatMiniMap_KeepFinishedTrip", false,
        "UI_MinidoracatMiniMap_KeepFinishedTrip_tooltip")
    -- 遊戲世界與物品欄右鍵的「小地圖 ▸」（_Places.lua onFillWorld／onFillInventory）：關＝兩個選單都不加
    modOptions:addTickBox("GameContextMenu", "UI_MinidoracatMiniMap_GameContextMenu", true,
        "UI_MinidoracatMiniMap_GameContextMenu_tooltip")
    -- 標記大小（px）：家／收藏、導航旗與行程站、搜尋落點、未分層的 addon marker（Core.markerIconSize）
    modOptions:addSlider("MarkerIconSize", "UI_MinidoracatMiniMap_MarkerIconSize", 8, 48, 1, 16)
    -- 原版標記與備註新放上去時的大小（%，100＝原版大小）：已經放好的不動（_SymbolSize.lua）
    modOptions:addSlider("NewSymbolScale", "UI_MinidoracatMiniMap_NewSymbolScale", 30, 200, 5, 100,
        "UI_MinidoracatMiniMap_NewMarkScale_tooltip")
    modOptions:addSlider("NewNoteScale", "UI_MinidoracatMiniMap_NewNoteScale", 30, 200, 5, 100,
        "UI_MinidoracatMiniMap_NewMarkScale_tooltip")

    -- 自訂道路 --------------------------------------------------------------------
    -- 全部只管畫法與畫不畫（_RoadDraw.lua 每幀讀），導航照常使用。兩格＝Core.LAYER_MAPS.customRoads；
    -- 名稱也管作者名與「不用於導航」字樣；別人分享的路只在多人有作用（設定視窗單機不列）。
    -- 畫法 1＝路面色帶、2＝描邊路廊、3＝地圖線條；最細寬度＝拉遠時路帶在畫面上至少幾 px
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_RoadSecTitle")
    modOptions:addTickBox("CustomRoads", "UI_MinidoracatMiniMap_RoadLayerMini", true,
        "UI_MinidoracatMiniMap_RoadLayer_tooltip")
    modOptions:addTickBox("WMCustomRoads", "UI_MinidoracatMiniMap_RoadLayerWorld", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    modOptions:addTickBox("CustomRoadNames", "UI_MinidoracatMiniMap_RoadNames", true,
        "UI_MinidoracatMiniMap_RoadNames_tooltip")
    modOptions:addTickBox("CustomRoadReceived", "UI_MinidoracatMiniMap_RoadReceived", true,
        "UI_MinidoracatMiniMap_RoadReceived_tooltip")
    modOptions:addTickBox("CustomRoadDisabled", "UI_MinidoracatMiniMap_RoadDisabled", true,
        "UI_MinidoracatMiniMap_RoadDisabled_tooltip")
    combo = modOptions:addComboBox("CustomRoadStyle", "UI_MinidoracatMiniMap_RoadStyle",
        "UI_MinidoracatMiniMap_RoadStyle_tooltip")
    combo:addItem("UI_MinidoracatMiniMap_RoadStyle_Band", true) -- 預設路面色帶
    combo:addItem("UI_MinidoracatMiniMap_RoadStyle_Corridor", false)
    combo:addItem("UI_MinidoracatMiniMap_RoadStyle_Line", false)
    modOptions:addSlider("CustomRoadAlpha", "UI_MinidoracatMiniMap_RoadAlpha", 30, 100, 5, 85)
    modOptions:addSlider("CustomRoadMinWidth", "UI_MinidoracatMiniMap_RoadMinWidth", 1, 6, 1, 3,
        "UI_MinidoracatMiniMap_RoadMinWidth_tooltip")

    -- 手繪 ------------------------------------------------------------------------
    -- 只管畫不畫（_Sketch.lua 每幀讀）。兩格＝Core.LAYER_MAPS.sketch；別人分享的手繪只在多人有作用；
    -- 拉遠級數＝比畫的時候拉遠超過這麼多級就不畫（線寬跟著縮放，太遠會糊成一團）
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SketchSecTitle")
    modOptions:addTickBox("Sketch", "UI_MinidoracatMiniMap_SketchLayerMini", true,
        "UI_MinidoracatMiniMap_SketchLayer_tooltip")
    modOptions:addTickBox("WMSketch", "UI_MinidoracatMiniMap_SketchLayerWorld", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    modOptions:addTickBox("SketchReceived", "UI_MinidoracatMiniMap_SketchReceived", true,
        "UI_MinidoracatMiniMap_SketchReceived_tooltip")
    modOptions:addSlider("SketchHideZoom", "UI_MinidoracatMiniMap_SketchHideZoom", 1, 6, 1, 3,
        "UI_MinidoracatMiniMap_SketchHideZoom_tooltip")

    -- 資源點 ----------------------------------------------------------------------
    -- 內建 POI（原版地圖資源點，20 類）：圖標為主（預設開）、區塊選配（預設關）。
    -- 繪製與 provider 都在 MinidoracatMiniMapPOI.lua（讀本命名空間的 PoiIcons/PoiBlocks/Cat_*）。
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SecPOI")
    -- 資源版本（預設「依伺服器設定」＝沙盒 PoiSourceDefault，沙盒預設小地圖資源）：
    -- 1＝依伺服器、2＝小地圖資源（離線烘焙、原版地圖）、3＝房間資料（執行期 RoomDef、含地圖 MOD）。
    -- 解析與重建在 MinidoracatMiniMapPOI.lua（effectiveSource／簽章）；查詢在 shared/MinidoracatMiniMapResources.lua
    combo = modOptions:addComboBox("PoiSource", "UI_MinidoracatMiniMap_PoiSource", "UI_MinidoracatMiniMap_PoiSource_tooltip")
    combo:addItem("UI_MinidoracatMiniMap_PoiSource_Server", true)
    combo:addItem("UI_MinidoracatMiniMap_PoiSource_Minimap", false)
    combo:addItem("UI_MinidoracatMiniMap_PoiSource_Rooms", false)
    -- 資源點兩格（Core.LAYER_MAPS.poi）：任一格開就建圖標，區塊另看 PoiBlocks；關的那張地圖整層不畫
    modOptions:addTickBox("PoiIcons", "UI_MinidoracatMiniMap_PoiIcons", true,
        "UI_MinidoracatMiniMap_PoiIcons_tooltip")
    modOptions:addTickBox("WMPoiIcons", "UI_MinidoracatMiniMap_WMPoiIcons", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    modOptions:addTickBox("PoiBlocks", "UI_MinidoracatMiniMap_PoiBlocks", false,
        "UI_MinidoracatMiniMap_PoiBlocks_tooltip")
    -- 停車場圖層（兩格預設開；繪製與 provider 在 MinidoracatMiniMapParking.lua，跟 POI 同一道距離閘）
    modOptions:addTickBox("ParkingLayer", "UI_MinidoracatMiniMap_ParkingLayer", true,
        "UI_MinidoracatMiniMap_ParkingLayer_tooltip")
    modOptions:addTickBox("WMParkingLayer", "UI_MinidoracatMiniMap_WMParkingLayer", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    -- 加油機圖層（兩格預設開；繪製與 provider 在 MinidoracatMiniMapPumps.lua，跟 POI 同一道距離閘）
    modOptions:addTickBox("PumpLayer", "UI_MinidoracatMiniMap_PumpLayer", true,
        "UI_MinidoracatMiniMap_PumpLayer_tooltip")
    modOptions:addTickBox("WMPumpLayer", "UI_MinidoracatMiniMap_WMPumpLayer", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    -- 20 類別勾選（預設全開）：ORDER 定順序，逐鍵到 CATEGORIES 取 nameKey，缺鍵略過。
    local poiCats = MinidoracatMiniMapPOICategories and MinidoracatMiniMapPOICategories.CATEGORIES
    local poiOrder = MinidoracatMiniMapPOICategories and MinidoracatMiniMapPOICategories.ORDER
    if type(poiCats) == "table" and type(poiOrder) == "table" then
        for i = 1, #poiOrder do
            local key = poiOrder[i]
            local def = poiCats[key]
            if def then modOptions:addTickBox("Cat_" .. key, def.nameKey, true) end
        end
    end
    -- 區塊形狀（預設開＝整棟一框，0.14.2 起；關＝逐房間）。只作用於區塊模式的
    -- 填色/框線/名稱，圖標錨點不變（POI provider 於整棟模式帶 iconRect 釘住最大
    -- 房間）。⚠ 預設值四點同步：此處、POI.lua 讀取與簽章 fallback、統一視窗
    -- 初始值——不一致的風險在降級/晚註冊路徑（fallback 實際被讀到時）：讀取與
    -- 簽章分歧會漏掉必要重建或多做一次重建，統一視窗則顯示與實際不符
    modOptions:addTickBox("PoiWholeBuilding", "UI_MinidoracatMiniMap_PoiWholeBuilding", true,
        "UI_MinidoracatMiniMap_PoiWholeBuilding_tooltip")
    -- 圖標樣式（預設關＝單色類別色剪影；開＝彩色全彩圖標）。POI provider 依此選材質集。
    modOptions:addTickBox("PoiColorIcons", "UI_MinidoracatMiniMap_PoiColorIcons", false,
        "UI_MinidoracatMiniMap_PoiColorIcons_tooltip")
    -- 大小（內建 POI 圖標；外部自訂區域另有 ZoneIconSize）／透明度（所有 zone 圖標）
    modOptions:addSlider("PoiIconSize", "UI_MinidoracatMiniMap_PoiIconSize", 8, 48, 1, 18)
    modOptions:addSlider("PoiIconAlpha", "UI_MinidoracatMiniMap_PoiIconAlphaOpt", 10, 100, 5, 100)
    -- 玩家自訂顯示距離（格；0＝不限制）：與伺服器沙盒距離經 displayDist 取較小者
    -- 生效（只能收緊、不能放寬）。step=1：沙盒上限是任意整數（如 15），step>1 會讓
    -- 存值被 ISSliderPanel 先進位再夾限，UI/存值/實效三方漂移（codex review 抓出）。
    -- ESC 頁維持全值域，超出部分由合成層夾住。以下各分類的距離滑條同此
    modOptions:addSlider("ClientPoiDisplayDistance", "UI_MinidoracatMiniMap_DistPoi", 0, CLIENT_DIST_MAX, 1, 0)
    -- 去過／已清空（_Cleared.lua、_ClearedUI.lua；2026-11-08 設計稿 cleared）：只顯示去過的（重建圖標時篩）、
    -- 標示去過、自動標已清空與門檻、分享給隊友（伺服器沙盒 AllowClearedShare 關時伺服器不轉送）
    modOptions:addTickBox("PoiVisitedOnly", "UI_MinidoracatMiniMap_PoiVisitedOnly", false,
        "UI_MinidoracatMiniMap_PoiVisitedOnly_tooltip")
    modOptions:addTickBox("PoiVisitMarks", "UI_MinidoracatMiniMap_PoiVisitMarks", true,
        "UI_MinidoracatMiniMap_PoiVisitMarks_tooltip")
    modOptions:addTickBox("ClearedAuto", "UI_MinidoracatMiniMap_ClearedAuto", true,
        "UI_MinidoracatMiniMap_ClearedAuto_tooltip")
    modOptions:addSlider("ClearedAutoPct", "UI_MinidoracatMiniMap_ClearedAutoPct", 50, 100, 5, 90,
        "UI_MinidoracatMiniMap_ClearedAutoPct_tooltip")
    modOptions:addTickBox("ClearedShare", "UI_MinidoracatMiniMap_ClearedShare", true,
        "UI_MinidoracatMiniMap_ClearedShare_tooltip")
    modOptions:addDescription("UI_MinidoracatMiniMap_ClearedHow")

    -- 房子上色 --------------------------------------------------------------------
    -- 去過的每一棟（含一般房子）依狀態替整棟塗色（_Tint.lua；2026-12-24 設計稿 minimap-place-tint-1224）。
    -- 記不記錄不看這兩格：關掉再打開，之前去過的照樣上色
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SecTint")
    modOptions:addTickBox("TintOnMini", "UI_MinidoracatMiniMap_TintOnMini", true,
        "UI_MinidoracatMiniMap_TintOnMini_tooltip")
    modOptions:addTickBox("TintOnWorld", "UI_MinidoracatMiniMap_TintOnWorld", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    combo = modOptions:addComboBox("TintClearedColor", "UI_MinidoracatMiniMap_TintClearedColor",
        "UI_MinidoracatMiniMap_TintClearedColor_tooltip")
    combo:addItem("UI_MinidoracatMiniMap_TintClearedColor_Green", true)
    combo:addItem("UI_MinidoracatMiniMap_TintClearedColor_Teal", false)

    -- 殭屍 ------------------------------------------------------------------------
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SecZombie")
    -- 精準殭屍點位（預設關）；齒輪面板另以自訂 ISTickBox 注入同步開關
    -- （它原生只列引擎選項物件，這是純 Lua 自繪——見下方「齒輪面板」一節）
    modOptions:addTickBox("ZombieDots", "UI_MinidoracatMiniMap_ZombieDots", false,
        "UI_MinidoracatMiniMap_ZombieDots_tooltip")
    -- 世界地圖（M）獨立圖標開關（預設關）：風格/顏色/物種與類別篩選共用小地圖設定
    modOptions:addTickBox("WMZombieDots", "UI_MinidoracatMiniMap_WMZombieDots", false,
        "UI_MinidoracatMiniMap_WM_tooltip")
    modOptions:addTickBox("ZombieIntensity", "UI_MinidoracatMiniMap_ZombieIntensity", false,
        "UI_MinidoracatMiniMap_ZombieIntensity_tooltip")
    -- 殭屍點樣式：顏色與大小（繪製端每幀讀值，存檔即生效，無需重建）
    combo = modOptions:addComboBox("ZombieDotColor", "UI_MinidoracatMiniMap_ZombieDotColor")
    combo:addItem("UI_MinidoracatMiniMap_ZDotColor_Orange", true) -- 預設橘
    combo:addItem("UI_MinidoracatMiniMap_ZDotColor_Yellow", false)
    combo:addItem("UI_MinidoracatMiniMap_ZDotColor_Purple", false)
    combo:addItem("UI_MinidoracatMiniMap_ZDotColor_White", false)
    combo:addItem("UI_MinidoracatMiniMap_ZDotColor_Red", false)
    -- 殭屍點裡的 NPC 換色總開關（_Dots.lua npcColor；NPC 由 registerNpcTag 登記）。每個 NPC MOD 的
    -- 顏色下拉（NpcDotColor_<tag>）依登記在 _Settings.lua 的 OnGameBoot 接在頁尾（PZAPI 不能中插）
    modOptions:addTickBox("NpcDotTint", "UI_MinidoracatMiniMap_NpcDotTint", true,
        "UI_MinidoracatMiniMap_NpcDotTint_tooltip")
    -- 殭屍點上限（可視範圍內同時顯示的最大數量；取樣端每輪讀值即時生效）
    combo = modOptions:addComboBox("ZombieDotMax", "UI_MinidoracatMiniMap_ZombieDotMax")
    combo:addItem("UI_MinidoracatMiniMap_ZDotMax_100", false)
    combo:addItem("UI_MinidoracatMiniMap_ZDotMax_200", true) -- 預設 200
    combo:addItem("UI_MinidoracatMiniMap_ZDotMax_400", false)
    combo:addItem("UI_MinidoracatMiniMap_ZDotMax_800", false)
    -- 大小/透明度＝滑條（0.9.0，原三檔 combobox）：舊存值由 migrateSliderOptions
    -- 一次性換算（PZAPI addSlider＝ModOptions.lua:206；ESC 頁自帶數值標）
    modOptions:addSlider("ZombieDotSize", "UI_MinidoracatMiniMap_ZombieDotSize", 1, 16, 1, 3)
    modOptions:addSlider("ZombieDotAlpha", "UI_MinidoracatMiniMap_ZombieDotAlphaOpt", 10, 100, 5, 100)
    modOptions:addSlider("ClientZombieDotDistance", "UI_MinidoracatMiniMap_DistZombie", 0, CLIENT_DIST_MAX, 1, 0)

    -- 動物 ------------------------------------------------------------------------
    -- 圖標染色下拉（玩家偏好/色盲需求；繪製端每幀讀值即時生效）
    local function addColorCombo(id, labelKey, defaultIdx)
        local c = modOptions:addComboBox(id, labelKey)
        for i = 1, #ADOTS_COLOR_ITEMS do c:addItem(ADOTS_COLOR_ITEMS[i], i == defaultIdx) end
    end
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SecAnimals")
    -- 動物圖標（預設關）：野生/畜養獨立開關＋風格/尺寸（繪製端每幀讀值，存檔即生效）
    modOptions:addTickBox("AnimalWild", "UI_MinidoracatMiniMap_AnimalWild", false,
        "UI_MinidoracatMiniMap_AnimalWild_tooltip")
    modOptions:addTickBox("AnimalLivestock", "UI_MinidoracatMiniMap_AnimalLivestock", false,
        "UI_MinidoracatMiniMap_AnimalLivestock_tooltip")
    modOptions:addTickBox("WMAnimalWild", "UI_MinidoracatMiniMap_WMAnimalWild", false,
        "UI_MinidoracatMiniMap_WM_tooltip")
    modOptions:addTickBox("WMAnimalLivestock", "UI_MinidoracatMiniMap_WMAnimalLivestock", false,
        "UI_MinidoracatMiniMap_WM_tooltip")
    combo = modOptions:addComboBox("AnimalIconStyle", "UI_MinidoracatMiniMap_AnimalIconStyle")
    combo:addItem("UI_MinidoracatMiniMap_AIconStyle_Symbol", true) -- 預設地圖符號
    combo:addItem("UI_MinidoracatMiniMap_AIconStyle_Item", false)
    addColorCombo("AnimalWildColor", "UI_MinidoracatMiniMap_AnimalWildColor", 2)      -- 預設綠
    addColorCombo("AnimalLivestockColor", "UI_MinidoracatMiniMap_AnimalLivestockColor", 1) -- 預設白
    -- 大小/透明度滑條（0.9.0 起動物與載具各自獨立；舊共用 combobox 值一次性換算）
    modOptions:addSlider("AnimalIconSize", "UI_MinidoracatMiniMap_AnimalIconSize", 8, 48, 1, 16)
    modOptions:addSlider("AnimalIconAlpha", "UI_MinidoracatMiniMap_AnimalIconAlphaOpt", 10, 100, 5, 100)
    -- 動物名稱（預設關）：圖標下方標「種類（公/母）」；距離 0＝不限（純客戶端偏好，
    -- 不設沙盒——名稱不比圖標多揭露位置資訊）
    modOptions:addTickBox("AnimalNames", "UI_MinidoracatMiniMap_AnimalNames", false,
        "UI_MinidoracatMiniMap_AnimalNames_tooltip")
    modOptions:addSlider("AnimalNameDistance", "UI_MinidoracatMiniMap_AnimalNameDistance", 0, CLIENT_DIST_MAX, 1, 0)
    modOptions:addSlider("ClientAnimalIconDistance", "UI_MinidoracatMiniMap_DistAnimal", 0, CLIENT_DIST_MAX, 1, 0)

    -- 載具 ------------------------------------------------------------------------
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SecVehicles")
    -- 載具圖標（預設關）：無內建車形地圖圖示，以方向盤符號顯示（見 ADOTS_VEH_SYM）
    modOptions:addTickBox("VehicleDots", "UI_MinidoracatMiniMap_VehicleDots", false,
        "UI_MinidoracatMiniMap_VehicleDots_tooltip")
    modOptions:addTickBox("WMVehicleDots", "UI_MinidoracatMiniMap_WMVehicleDots", false,
        "UI_MinidoracatMiniMap_WM_tooltip")
    addColorCombo("VehicleIconColor", "UI_MinidoracatMiniMap_VehicleIconColor", 4)    -- 預設天藍
    -- 載具大小/透明度滑條（0.9.0 前與動物共用 AnimalIconSize；遷移時以舊值播種）
    modOptions:addSlider("VehicleIconSize", "UI_MinidoracatMiniMap_VehicleIconSize", 8, 48, 1, 16)
    modOptions:addSlider("VehicleIconAlpha", "UI_MinidoracatMiniMap_VehicleIconAlphaOpt", 10, 100, 5, 100)
    modOptions:addSlider("ClientVehicleIconDistance", "UI_MinidoracatMiniMap_DistVehicle", 0, CLIENT_DIST_MAX, 1, 0)

    -- 安全屋 ----------------------------------------------------------------------
    -- 安全屋圖層（範圍框／圖標／名稱；本 MOD 純 Lua 自繪，_Safehouse.lua）：
    -- 繪製端每幀讀值即時生效。前兩顆＝畫在哪張地圖（Core.LAYER_MAPS.safehouse），後三顆＝畫哪些內容；
    -- 伺服器沙盒 SafehouseDisplay／SafehouseNameDisplay 為天花板，這幾顆只能再收緊
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SecSafehouse")
    modOptions:addTickBox("SafehouseOnMini", "UI_MinidoracatMiniMap_SafehouseOnMini", true)
    modOptions:addTickBox("SafehouseOnWorld", "UI_MinidoracatMiniMap_SafehouseOnWorld", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    modOptions:addTickBox("Safehouses", "UI_MinidoracatMiniMap_Safehouses", true,
        "UI_MinidoracatMiniMap_Safehouses_tooltip")
    modOptions:addTickBox("SafehouseIcons", "UI_MinidoracatMiniMap_SafehouseIcons", true,
        "UI_MinidoracatMiniMap_SafehouseIcons_tooltip")
    modOptions:addTickBox("SafehouseNames", "UI_MinidoracatMiniMap_SafehouseNames", true,
        "UI_MinidoracatMiniMap_SafehouseNames_tooltip")
    -- 安全屋圖標大小（px；原固定 16，_Safehouse.lua 每幀讀值）
    modOptions:addSlider("SafehouseIconSize", "UI_MinidoracatMiniMap_SafehouseIconSize", 8, 48, 1, 16)
    modOptions:addSlider("ClientSafehouseDisplayDistance", "UI_MinidoracatMiniMap_DistSafehouse", 0, CLIENT_DIST_MAX, 1, 0)
    modOptions:addSlider("ClientSafehouseNameDistance", "UI_MinidoracatMiniMap_DistSafehouseName", 0, CLIENT_DIST_MAX, 1, 0)

    -- 小地圖視窗 ------------------------------------------------------------------
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SecWindow")
    combo = modOptions:addComboBox("MapSize", "UI_MinidoracatMiniMap_Size")
    combo:addItem("UI_MinidoracatMiniMap_Size_Small", false)
    combo:addItem("UI_MinidoracatMiniMap_Size_Medium", true) -- 預設「中」
    combo:addItem("UI_MinidoracatMiniMap_Size_Large", false)
    combo:addItem("UI_MinidoracatMiniMap_Size_Huge", false)
    combo:addItem("UI_MinidoracatMiniMap_Size_Mini", false) -- 排最後（見 SIZE_SCALES）
    -- 按鈕列顯示模式（問題 A）：原版 hover 展開/收合會改變外框高度、把地圖核心
    -- 往上推（詳見下方 setAdornmentsVisible wrap 一節）。不做「永遠隱藏」——
    -- 齒輪與縮放按鈕會不可達。
    combo = modOptions:addComboBox("AdornMode", "UI_MinidoracatMiniMap_AdornMode")
    combo:addItem("UI_MinidoracatMiniMap_AdornMode_Hover", false)
    combo:addItem("UI_MinidoracatMiniMap_AdornMode_Always", true) -- 預設「永遠顯示」
    -- 外框底色不透明度：只影響外框/按鈕列的黑底與其上的視覺重量。
    -- 地圖本體無「整體 element alpha」，但 style layer fill alpha＋背景 quad 可調
    -- ——該機制已由 _Ghost.lua 的 dimMapBody 完整實作並實機驗證（穿透模式限定）；
    -- 此處若要做「非穿透常駐半透明檔位」可複用同一套，目前未出貨
    combo = modOptions:addComboBox("Opacity", "UI_MinidoracatMiniMap_Opacity")
    combo:addItem("UI_MinidoracatMiniMap_Opacity_Full", true) -- 預設原版
    combo:addItem("UI_MinidoracatMiniMap_Opacity_Half", false)
    combo:addItem("UI_MinidoracatMiniMap_Opacity_Faint", false)
    -- 鎖定位置：擋標題列拖曳與邊緣縮放（hitResizeEdge 與 titleBar wrap 各自讀值）
    modOptions:addTickBox("LockPosition", "UI_MinidoracatMiniMap_LockPosition", false,
        "UI_MinidoracatMiniMap_LockPosition_tooltip")
    -- 拖曳自由查看：拖動後停留該處、點擊回到玩家（原版是放開就回中，
    -- ISMiniMap.lua:214-225 prerenderHack 每幀回中）
    modOptions:addTickBox("FreeLook", "UI_MinidoracatMiniMap_FreeLook", true,
        "UI_MinidoracatMiniMap_FreeLook_tooltip")
    -- 點擊小地圖開啟世界地圖（原版行為＝onMouseUp 無拖曳即 ToggleWorldMap，
    -- ISMiniMap.lua:239-245）。預設關：把點擊留給未來的小地圖互動；
    -- M 鍵與按鈕列的 M 鈕不受影響。
    modOptions:addTickBox("ClickOpenWorldMap", "UI_MinidoracatMiniMap_ClickOpenWorldMap", false,
        "UI_MinidoracatMiniMap_ClickOpenWorldMap_tooltip")
    -- 玩家座標列（預設開）：小地圖底部置中顯示 x, y, z；繪製端每幀讀值即時生效。
    -- 複製功能（XY 鈕/右鍵選單）不受此開關影響
    modOptions:addTickBox("ShowPlayerCoords", "UI_MinidoracatMiniMap_ShowPlayerCoords", true,
        "UI_MinidoracatMiniMap_ShowPlayerCoords_tooltip")
    -- 穿透模式（預設關）：點擊/滾輪/右鍵穿透到遊戲世界＋外框強制變淡＋琥珀邊框。
    -- 事件 gate 與套用本體在 MinidoracatMiniMap_Ghost.lua；熱鍵 ' 與 FloatIcon
    -- 右鍵亦可切換（三處設定面＋熱鍵讀寫同一選項值）
    modOptions:addTickBox("GhostMode", "UI_MinidoracatMiniMap_GhostMode", false,
        "UI_MinidoracatMiniMap_GhostMode_tooltip")
    -- 穿透模式地圖不透明度（%）：_Ghost.lua dimMapBody 依值壓暗；改動經 apply 即時重壓
    modOptions:addSlider("GhostAlpha", "UI_MinidoracatMiniMap_GhostAlpha", 10, 90, 5, 40)
    -- 浮動開關圖標（預設開）：常駐畫面小圖標，點擊開關小地圖、拖曳移動（見檔尾一節）
    modOptions:addTickBox("FloatIcon", "UI_MinidoracatMiniMap_FloatIcon", true,
        "UI_MinidoracatMiniMap_FloatIcon_tooltip")

    -- 進階（文字欄） --------------------------------------------------------------
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SecAdvanced")
    -- 篩選停用清單（統一視窗的物種/載具類別勾選自動寫入；CSV、空＝全開）。
    -- PZAPI 無多選元件，做成可見進階欄位——一般玩家用視窗操作
    modOptions:addTextEntry("AnimalSpeciesFilter", "UI_MinidoracatMiniMap_AnimalSpeciesFilter", "",
        "UI_MinidoracatMiniMap_AnimalSpeciesFilter_tooltip")
    modOptions:addTextEntry("VehicleCategoryFilter", "UI_MinidoracatMiniMap_VehicleCategoryFilter", "",
        "UI_MinidoracatMiniMap_VehicleCategoryFilter_tooltip")
    -- 自訂尺寸（textentry，PZAPI/ModOptions.lua:40）：拖曳小地圖邊緣縮放時自動寫入。
    -- 不存 WorldMapSettings：它非泛用 key-value——setDouble 只認建構時註冊的
    -- ConfigOption，未知鍵靜默 no-op（WorldMapSettings.java:73-77、32-42），
    -- 故改用 ModOptions；做成可見欄位讓玩家能手動清空還原。
    modOptions:addTextEntry("CustomSize", "UI_MinidoracatMiniMap_CustomSize", "",
        "UI_MinidoracatMiniMap_CustomSize_tooltip")
    -- 擴充圖層（marker API v3）：只存玩家改過的層，格式與讀寫在 _Markers.lua
    -- （Core.markerLayer／setMarkerLayer／resetMarkerLayers）；齒輪設定的擴充分類自動寫入
    modOptions:addTextEntry("MarkerLayers", "UI_MinidoracatMiniMap_MarkerLayers", "",
        "UI_MinidoracatMiniMap_MarkerLayers_tooltip")
    -- 新收藏的預設樣式：收藏編輯視窗的同名開關自動寫入，格式與讀寫在 _Places.lua
    modOptions:addTextEntry("PlaceStyle", "UI_MinidoracatMiniMap_PlaceStyle", "",
        "UI_MinidoracatMiniMap_PlaceStyle_tooltip")

    -- 按「接受/套用」時由 MainOptions:apply 呼叫（3789）。該函式先跑 gameOptions:apply()
    -- （3787）把 UI 值寫回 option，所以此處 getValue() 已是新值。
    -- 無小地圖（主選單、沙盒連世界地圖都關、小地圖沒建成）時只存值不動作。
    function modOptions:apply()
        -- 先還原臨時圖層，否則離開編輯會把玩家剛套用的設定蓋掉。
        if Core.symbolEditor then Core.symbolEditor:close(true) end
        if Core.cleanApply then Core.cleanApply() end
        -- 浮動圖標不依附小地圖視窗，先於下方小地圖防呆處理（內含無玩家檢查）；
        -- 實作在 MinidoracatMiniMap_FloatIcon.lua，nil 防呆＝模組缺失/版本檢查未過時略過
        if Core.updateFloatIconVisibility then Core.updateFloatIconVisibility() end
        if not getSpecificPlayer(0) then return end
        local cur = {
            imagery = getBoolOption("MapImagery", true) == true,
            packLayers = getBoolOption("MapPackLayers", true) == true,
            sizeIndex = getSizeIndex(),
            customSize = getCustomSizeRaw(),
        }
        -- ponytail: 只處理 player 0，分割畫面其餘玩家沿用原版（原版 saveSettings 也只存 player 0）
        local mm = getPlayerMiniMap(0)
        local plan = computeApplyPlan({
            worldImagery = appliedWorldImagery,
            hasMiniMap = mm ~= nil,
            imagery = mm and mm._minidoracatImagery,
            packLayers = mm and mm._minidoracatPackLayers,
            sizeIndex = mm and mm._minidoracatSizeIndex,
            customSize = mm and mm._minidoracatCustomSize,
        }, cur)
        -- 世界地圖側（不依賴小地圖存在——AllowMiniMap 關閉時亦可切換）：
        -- 開＝補掛、關＝逐 id 卸載（不走 Reapply Style，見 removeMiniMapPyramidLayers 註解）
        if plan.reapplyWorldMap and ISWorldMap_instance then
            if cur.imagery then
                pcall(applyMiniMapPyramids, ISWorldMap_instance)
            else
                pcall(removeMiniMapPyramidLayers, ISWorldMap_instance)
            end
            appliedWorldImagery = cur.imagery
        end
        -- 其他玩家標記：兩張地圖都跟 ModOptions（重建的小地圖另由 applyToggleOptions 套）；
        -- 「只看陣營與安全屋」改了就立刻重套，不等下一次 OnTick 檢查
        Core.syncRemoteSymbols(getBoolOption("RemoteSymbols", true))
        if Core.remoteScopeApply then Core.remoteScopeApply() end
        if plan.clearCustomSize then
            -- 下拉改動＝快速重置：清掉自訂尺寸（之後引擎照常存 ModOptions.ini，
            -- MainOptions.lua:3793）
            local customOpt = self:getOption("CustomSize")
            if customOpt then customOpt:setValue("") end
        end
        if plan.recreate then
            ISMiniMap.Recreate(0) -- 掛載/建層/尺寸相關改動：重建一次套用全部
        elseif plan.live and mm.inner and mm.inner.mapAPI then
            applyToggleOptions(mm.inner.mapAPI) -- 純開關直接寫 mapAPI，即時生效
            applyChromeOpacity(mm) -- 外框不透明度亦即時生效
        end
        -- ZombieDots 免處理：繪製端每幀讀選項值，存檔即生效
        -- 穿透模式：ESC 勾選改動即時生效（事件 gate 每次讀值；此處套非事件面）。
        -- 不帶參數＝套所有現存小地圖：事件 gate 是 class 層全玩家生效，
        -- 非事件面也要全玩家收斂（分割畫面 P2+ 才不會旗標/視覺半套）
        if Core.applyGhost then pcall(Core.applyGhost) end
        -- 地圖顯示設定視窗開著時跟上新值（ESC 頁「套用」也走這裡；_Settings.lua）
        if Core.settingsAfterApply then pcall(Core.settingsAfterApply) end
    end
end

if not (ISWorldMap and ISWorldMap.initDataAndStyle) then
    log("ISWorldMap.initDataAndStyle not found, mod disabled (game version mismatch?)")
    return
end

-- 街道資料補載（世界地圖與小地圖共用）：原版小地圖從不載 streets.xml（只有世界
-- 地圖載，ISWorldMap.lua:1450），ShowStreetNames 開著也無字可畫；世界地圖那條
-- 只在 MainScreen.instance.inGame 為真的 init 分支跑一次（ISWorldMap.lua:1447-1451）
-- ——MP 回報世界地圖側容器為空（2026-09-05），機制未實證，本函式的 log 即診斷。
-- 走同一原版載入鏈（ISMapDefinitions.lua:41-49）；翻譯 MOD 的 default／directory
-- wrapper 一併生效，含 LangFor42 的純文字顯示窗口。
-- 只有**明確 count==0** 才補載：initDefaultStreetData 開頭的 clearStreetData
-- （ISMapDefinitions.lua:44）會走 combinedStreets.clear()——WorldMapStreets.clear
-- 不清 StreetLookup 空間索引且 42.20.3 起 ObjectPool 上限 1024 < 官方 1098 條
-- （WorldMap.java:241-248、WorldMapStreets.java:433-437；LangFor42 AGENTS.md 實證
-- 「英文街名幽靈殘留」）。探測拋錯＝狀態未知，fail-closed：補載內同樣要呼叫
-- getStreetsAPI，探測失敗補載必也失敗，fail-open 只剩「對已載入實例重 clear」
-- 的風險（codex review）。Recreate／重開圖每次重跑本段，count>0 即跳過。
-- API 出處：getStreetsAPI UIWorldMapV3.java:111；getStreetDataCount
-- WorldMapStreetsV1.java:31-37；getLotDirectories LuaManager.java:8415；
-- getActivatedMods LuaManager.java:7386；addStreetData WorldMapStreetsV1.java:27-29
-- → WorldMap.java:193-220（以檔案去重，冪等）；fileExists LuaManager.java:5463
--
-- 已知「純資料載體」漢化：第三方漢化 wrap initDirectoryStreetData 攔掉官方
-- Muldraugh 英文街道、把中文檔放在自帶的 media/maps/<dir>/ 靠目錄迴圈載入——
-- 單機引擎會把有 map.info 的目錄納入清單所以成立；MP 客戶端清單＝伺服器 Map=
-- （通常只有 Muldraugh, KY），該目錄從不進迴圈 ⇒ 兩邊都不載＝0 條，街名／hover／
-- 導航整組失效（2026-09-05 玩家實證，B42Trans_CN ISMapDefinitions_CN.lua 14 行
-- 逐字核對）。本表只在「該 MOD 啟用＋補載後仍 0 條」時直接 addStreetData：介面
-- 語言在 langs 內載它自己的中文檔；其他語言（EN 等）載官方英文——中文檔在無 CJK
-- 字形的地圖字型下逐字畫成 `?`（WorldMapStreet.java:719-721，2026-09-05 EN 實測
-- 整張 `???`），同 LangFor42 MapStreets_Flx 的語言閘規則。未啟用者不進判斷、
-- 有資料者早已 return，對其他人零行為差異。它日後修好（count>0）本表自然失效。
-- LangFor42 不在表內：它保留官方來源，只在 directory 顯示窗口翻譯文字。
-- 沒有 langs 的列＝地圖 MOD 自己的街道檔不叫 streets.xml、原版目錄迴圈讀不到：Real USA 只在
-- 世界地圖 init 後自己 addStreetData（RUSA_WorldMap.lua:105-108），小地圖與導航的隱藏容器都是 0 條。
-- 照樣只在補載後仍 0 條時載（玩原版地圖時有官方街、不介入），不分語言、不退官方英文、
-- 不走翻譯載體的顯示窗口（_StreetData activeCarrierFile 只認有 langs 的列）。
-- Translator.getLanguage():name() 用例 MainOptions.lua:1828（實證值 CH／CN／EN／JP）
local VANILLA_STREETS = "media/maps/Muldraugh, KY/streets.xml"
local CARRIER_STREETS = {
    { mod = "B42Trans_CN", file = "media/maps/Riverside, KY/streets.xml", langs = { CH = true, CN = true } },
    { mod = "RealUSA", file = "media/maps/Real USA Country/rusa_streets.xml" },
}
-- test:street-backfill:start（scripts/test_street_backfill.lua 抽本區段）
local function ensureStreetData(mapUI)
    if not (MapUtils and MapUtils.initDefaultStreetData) then return end
    local function streetCount()
        return mapUI.mapAPI:getStreetsAPI():getStreetDataCount()
    end
    local okBefore, before = pcall(streetCount)
    if okBefore and before > 0 then return end
    local loadOk, loadErr = nil, nil -- nil＝fail-closed 未嘗試（log 印 skipped）
    if okBefore then loadOk, loadErr = pcall(MapUtils.initDefaultStreetData, mapUI) end
    local okAfter, after = pcall(streetCount)
    -- 已知載體兜底：正規補載跑完仍 0 條才試（見 CARRIER_STREETS 註解）
    local carrier = nil
    if loadOk and okAfter and after == 0 then
        local okMods, mods = pcall(getActivatedMods)
        local active = {}
        if okMods and mods then
            for i = 1, mods:size() do active[mods:get(i - 1)] = true end
        end
        local okLang, lang = pcall(function() return Translator.getLanguage():name() end)
        for _, c in ipairs(CARRIER_STREETS) do
            if active[c.mod] then
                local file = (not c.langs or (okLang and c.langs[lang])) and c.file or VANILLA_STREETS
                if fileExists(file) then
                    -- 載體自己的檔走 _StreetData 的顯示窗口（舊版官方街先換成現行幾何再建顯示副本）；
                    -- 有地圖要藏原版道路時，退回的官方英文檔也要走
                    local core = c.langs and MinidoracatMiniMapCore
                    local loadCarrier = core and (file == c.file
                        or core.hiddenRoads and core.hiddenRoads()) and core.addCarrierStreetData
                    if loadCarrier then
                        pcall(loadCarrier, mapUI, file)
                    else
                        pcall(function() mapUI.mapAPI:getStreetsAPI():addStreetData(file) end)
                    end
                    carrier = c.mod .. "/" .. (file == c.file and "own" or "vanilla")
                end
            end
        end
        okAfter, after = pcall(streetCount)
    end
    -- 留痕（每實例一次，旗標掛在 mapUI 上：實例隨世界／Recreate 重建，不需事件
    -- 重置——OnGameStart 晚於 OnCreatePlayer→InitPlayer，用它重置會壓掉新世界
    -- 首次補載的 log，codex review）：探測拋錯／載入拋錯／載入後仍空，三者都是
    -- 「街名、hover 高亮、導航路線整組失效」且原版零提示。載入拋錯不看 count
    -- （多目錄載到一半炸掉 count 已 >0，仍是部分路網）。lot dirs 數：0＝引擎地圖
    -- 清單本身為空，>0＝清單裡沒有 streets.xml（MOD 地圖常態）。載體兜底命中
    -- 也留一行：支援時一眼看出是第三方載入層在 MP 失效
    if mapUI._minidoracatStreetWarned then return end
    if loadOk and okAfter and after > 0 then
        if carrier then
            mapUI._minidoracatStreetWarned = true
            log("street data loaded via carrier fallback (" .. carrier
                .. "): its own loader yielded 0 streets on this map instance (MP lot dirs?)")
        end
        return
    end
    mapUI._minidoracatStreetWarned = true
    local okDirs, dirs = pcall(getLotDirectories)
    log("street data load problem (lot dirs=" .. tostring(okDirs and dirs and dirs:size() or "?")
        .. ", probe=" .. (okBefore and "ok" or ("error: " .. tostring(before)))
        .. ", load=" .. (loadOk == nil and "skipped" or loadOk and "ok" or ("error: " .. tostring(loadErr)))
        .. ", count=" .. tostring(okAfter and after or "?")
        .. (carrier and (", carrier=" .. carrier) or "")
        .. "): street names, hover highlight and route navigation may be unavailable")
end
-- test:street-backfill:end

-- 導航引擎的隱藏街道容器（_NavRoute.lua navKickAvailable 在小地圖與世界地圖都還不存在時用）：
-- 沙盒 AllowMiniMap 關（B42 Apocalypse／Six Months Later／Extinction 與伺服器預設）時原版不建小地圖，
-- 本 MOD 進遊戲照 StartVisible 補建（_Resize.lua Core.autoCreateMiniMap；沒建成就沒有）；世界地圖第一次按 M 才建（ISWorldMap.lua:1500-1506）。兩者都不存在時
-- 引擎沒有街道可抽、停在 idle，存檔帶回的導航目標按自駕就一直等（2026-10-30 AutoDrive「準備路線」逾時回報）。
-- 載入鏈同世界地圖（ensureStreetData：原版 initDefaultStreetData＋_StreetData 目錄顯示窗口＋已知載體兜底）；
-- 不加進 UIManager、不顯示。原始街道資料引擎依檔名共用（WorldMapStreets.getOrCreateData），這份只多一組合併副本。
-- 世界地圖不准開（沙盒 AllowWorldMap 關）時不建：維持「沒有地圖就沒有路網」。每個世界一份，進新世界時丟掉舊的；
-- 它從未顯示、之後也不再用，可以清（解除原始資料上的 listener，WorldMap.java:241-248，同 _StreetData scratch 規則）。
Core.navStreetsHolder = function()
    local holder = Core.navStreetsHidden
    if holder ~= nil then return holder or nil end
    if not (UIWorldMap and ISWorldMap.IsAllowed and ISWorldMap.IsAllowed()) then return nil end
    holder = {}
    local ok, err = pcall(function()
        holder.javaObject = UIWorldMap.new(holder)
        holder.mapAPI = holder.javaObject:getAPIv3()
    end)
    if not (ok and holder.mapAPI) then
        Core.navStreetsHidden = false
        log("hidden street container unavailable: " .. tostring(err))
        return nil
    end
    pcall(ensureStreetData, holder)
    Core.navStreetsHidden = holder
    return holder
end
Events.OnGameStart.Add(function()
    local holder = Core.navStreetsHidden
    Core.navStreetsHidden = nil
    if holder then pcall(function() holder.mapAPI:getStreetsAPI():clearStreetData() end) end
end)

-- 掛在 ISWorldMap:initDataAndStyle 之後：該函式建立世界地圖資料與預設樣式
-- （內部呼叫 MapUtils.initDefaultStyleV3），是加自訂圖層的正確時機。
-- 註：初建其實也會經內部 overlayPaper 觸發下方 wrap 補掛（instance 於
-- ISWorldMap.lua:1506 先賦值、:1514 才 init）——此處是刻意冗餘的顯式主掛載點，
-- 不依賴「initDataAndStyle 內部一定呼叫 overlayPaper」這個原版細節。
-- test:worldmap-init:start
local originalInitDataAndStyle = ISWorldMap.initDataAndStyle
function ISWorldMap:initDataAndStyle()
    originalInitDataAndStyle(self)
    local ok, err = pcall(applyMiniMapPyramids, self)
    if not ok then
        log("init failed: " .. tostring(err))
    end
    -- 其他玩家標記：世界地圖每場第一次開時套回 ModOptions 存的值（原版從 true 開始）
    if isClient() then self.mapAPI:setBoolean("RemoteSymbols", getBoolOption("RemoteSymbols", true)) end
    -- 「顯示整張地圖」：ShowWorldMap 緊接著用這個欄位設 HideUnvisited（ISWorldMap.lua:1514-1515）
    if Core.revealOn() then self.hideUnvisitedAreas = false end
end
-- test:worldmap-init:end

-- 樣式重建黏著（實測回饋：世界地圖沒有 MOD 地圖圖案）：原版會在遊戲中途重跑
-- initDefaultStyleV3＋overlayPaper 把本 MOD 圖層洗掉——觸發點：prerender 的
-- 色盲圖案不同步偵測（ISWorldMap.lua:367-370，切過無障礙選項/地圖面板勾選即中）、
-- debug 右鍵「Reapply Style」（:933-937）、TerrainImage 關閉（:1067-1068）。
-- 世界地圖是單例、initDataAndStyle 只跑一次，洗掉後不重啟不會復原。
-- 修法＝wrap overlayPaper（洗圖層路徑都是 V3+overlayPaper 成對，掛 paper 之後
-- 補圖層順序才正確）＋identity 只補世界地圖單例——LootMaps 紙本地圖物品
-- 也走 V3/overlayPaper，但傳入自己的 mapUI、不匹配 ISWorldMap_instance，
-- 不受污染（先前不 hook V3 的顧慮就是它）。addImagePyramid 去重＋
-- indexOfLayer 防重複，重複補掛安全。
-- 已知盲點：showTerrainImage（TerrainImage 開，:1073-1080）走 styleAPI:clear()
-- 且不配 overlayPaper，本 wrap 攔不到——TERRAIN_IMAGE=getDebug()（:10）
-- debug-only，正常遊玩不觸發，不處理
if MapUtils and MapUtils.overlayPaper then
    local originalOverlayPaper = MapUtils.overlayPaper
    function MapUtils.overlayPaper(mapUI)
        originalOverlayPaper(mapUI)
        if ISWorldMap_instance and mapUI == ISWorldMap_instance then
            local ok, err = pcall(applyMiniMapPyramids, mapUI)
            if not ok then
                log("remount after world map style rebuild failed: " .. tostring(err))
            end
        end
    end
end

-- 開圖保險：每次 ShowWorldMap 後補掛一次（冪等：addImagePyramid 去重＋
-- indexOfLayer 防重複）。實測仍出現過「開圖當下圖層已缺失、按 debug
-- Reapply Style 才回來」——上方 overlayPaper wrap 攔得住所有打到單例的
-- overlayPaper 呼叫；實測仍缺圖代表另有成因（不走 overlayPaper 的洗層路徑，
-- 或 applyMiniMapPyramids 某次間歇失敗、如 collectPyramids 暫時回空），
-- 尚未定位，開圖補掛把可見缺圖窗口歸零。成本＝每次開圖一次、非每幀。
-- 原版定義 4 參數（ISWorldMap.lua:1500），但 :1626 只傳 playerNum；Kahlua 少傳的
-- 參數不保證是 nil，其餘用 ... 原樣轉
if ISWorldMap and ISWorldMap.ShowWorldMap then
    local originalShowWorldMap = ISWorldMap.ShowWorldMap
    function ISWorldMap.ShowWorldMap(playerNum, ...)
        originalShowWorldMap(playerNum, ...)
        if ISWorldMap_instance then
            -- 街道資料保險掛這裡而非 initDataAndStyle wrap：原版在同一函式已載
            -- 一次，緊接著補＝必 no-op；真正需要救的是「單例已存在、之後再開圖」
            -- （grok review）。count>0 即跳過＝每次開圖一次 bridge 探測
            pcall(ensureStreetData, ISWorldMap_instance)
            local ok, err = pcall(applyMiniMapPyramids, ISWorldMap_instance)
            if not ok then
                log("remount on map open failed: " .. tostring(err))
            end
        end
    end
end

-- 首建尺寸決策（純函式，離線測試 scripts/test_minimap_size.lua）：自訂尺寸 >
-- 倍率縮放 > 原版尺寸，一律夾 minWH 下限。下限夾是 8 鈕回歸防護：原版「小」檔
-- inner 寬 6*bw+72，8 鈕最低需 8*bw+14（2px 間距）——2x/3x/4x 字型資產
-- bw=32/39/44 時原版寬各差 6/20/30px，X 鈕溢出右緣（7 鈕時代 bw=44 尚餘 16px，
-- 屬視角鈕新增後的回歸，codex review 以算術抓出）。Core 匿名閉包＝零主 chunk
-- locvar（Kahlua 200 上限對策）
-- test:minimap-size:start
Core.minimapSizeFor = function(width, height, customW, customH, scale, minWH)
    local w = customW or math.floor(width * scale + 0.5)
    local h = customH or math.floor(height * scale + 0.5)
    if w < minWH then w = minWH end
    if h < minWH then h = minWH end
    return w, h
end
-- n 顆按鈕排成一列的最小外框寬：n 鈕＋(n-1)×2px 間距＋卡片外框 ×2＋4。
-- 4＝拖曳與迷你的下限（世界地圖、設定、更多、關閉）；10＝四個倍率檔沿用的下限
Core.toolbarMinWidth = function(n, bw)
    return n * bw + (n - 1) * 2 + CHROME_BORDER * 2 + 4
end
-- 新增按鈕不撐大原有視窗，放不下走「更多」。自訂尺寸與迷你（倍率 0）用 4 格。
Core.minimapMinFor = function(customW, scale, bw)
    return Core.toolbarMinWidth((customW or scale == 0) and 4 or 10, bw)
end
-- test:minimap-size:end

-- 角落小地圖：ISMiniMap.InitPlayer 於玩家生成時建立（initDefaultStyleV1 後預設
-- ImagePyramid=false，applyMiniMapPyramids 會蓋回 true）。注意小地圖本身受沙盒
-- 選項 SandboxVars.Map.AllowMiniMap 控制（ISMiniMap.IsAllowed），沒開時原版不建，由 _Resize.lua Core.autoCreateMiniMap 補建。
if ISMiniMap and ISMiniMap.InitPlayer then
    local originalInitPlayer = ISMiniMap.InitPlayer
    function ISMiniMap.InitPlayer(playerNum)
        -- 尺寸覆寫選型：InitPlayer 內部用區域變數算好 width/height 直接傳進
        -- ISMiniMapOuter:new，之後 createChildren/instantiate 都以 self.width 排版
        -- （inner、titleBar、bottomPanel、按鈕置中）。建好後再 setWidth 追不回這些
        -- 子元件版面，還得手動同步 javaObject，故採「呼叫期間暫時覆寫
        -- ISMiniMapOuter.new 改寫寬高」——原版自己用新尺寸排版，零版面補丁。
        -- 一律走覆寫（不再對 scale=1 無自訂尺寸開原版直通道）：原版寬足夠時
        -- w==width、位移 0＝逐位同原版；不足（高字級「小」檔放不下全部按鈕）才抬到
        -- 全部按鈕都顯示的寬度，見 Core.minimapSizeFor 註解
        local sizeIndex = getSizeIndex()
        local scale = SIZE_SCALES[sizeIndex]
        -- 下限每次依字級重設（鈕寬同原版 BUTTON_HGT 公式 getFontHeight(Small)+6；字級在 InitPlayer 時
        -- 已就緒），必須在 getCustomSize 夾限之前：按鈕列最少留 4 格，放不下的按鈕收進「更多」選單
        local bw = getTextManager():getFontHeight(UIFont.Small) + 6
        Core.RESIZE_MIN = Core.toolbarMinWidth(4, bw)
        -- 自訂尺寸（邊緣拖曳縮放寫入）存在時優先於下拉倍率
        local customW, customH = getCustomSize(playerNum)
        local minWH = Core.minimapMinFor(customW, scale, bw)
        local minimap
        if ISMiniMapOuter then
            local originalNew = ISMiniMapOuter.new
            ISMiniMapOuter.new = function(self, x, y, width, height, pn)
                local w, h = Core.minimapSizeFor(width, height, customW, customH, scale, minWH)
                -- InitPlayer 以螢幕右下角定位（x = 右緣 - 10 - width），改尺寸後
                -- 平移 x/y 保持右下角錨點不變（prerender 的 setPosition 也會再校正）
                local o = originalNew(self, x + width - w, y + height - h, w, h, pn)
                -- 卡片式粗邊框：new 之後、createChildren（instantiate 觸發）之前改
                -- borderSize（原版 2，ISMiniMap.lua:677）——inner/bottomPanel/adorned
                -- 布局全以它排版（:407/:419/:479-496），零版面補丁（同本 wrap 哲學）
                o.borderSize = CHROME_BORDER
                return o
            end
            local ok, result = pcall(originalInitPlayer, playerNum)
            ISMiniMapOuter.new = originalNew -- 無論成敗都還原，不留全域污染
            if not ok then error(result, 0) end
            minimap = result
        else
            minimap = originalInitPlayer(playerNum)
        end
        if minimap then
            minimap._minidoracatSizeIndex = sizeIndex -- 給 modOptions:apply() 判斷是否需重建
            minimap._minidoracatCustomSize = getCustomSizeRaw() -- 同上：自訂尺寸欄位變動判斷
            minimap._minidoracatPackLayers = getBoolOption("MapPackLayers", true) -- 同上：地圖包圖層開關
            minimap._minidoracatImagery = getBoolOption("MapImagery", true) -- 同上：圖片化總開關
            -- 「永遠顯示」模式：建好即展開按鈕列，之後高度恆定（prerender 的自動
            -- 收合被下方 setAdornmentsVisible wrap 擋掉），地圖核心永不位移
            if isAdornAlways() and minimap.setAdornmentsVisible then
                minimap:setAdornmentsVisible(true)
            end
            -- 底邊熱區：bottomPanel 會消化 mouse down（ISPanel onMouseDown 回
            -- isWantMouseEvents()，ISUIElement 預設 true），事件不會落回 outer——
            -- 對實例補掛同套縮放處理，底邊/下角的拖曳才有效。
            if Core.installResizeHooks and minimap.bottomPanel then
                Core.installResizeHooks(minimap.bottomPanel, function(el) return el.parent end)
            end
            if minimap.inner and minimap.inner.mapAPI then
                local ok, err = pcall(applyMiniMapPyramids, minimap.inner)
                if not ok then
                    log("minimap init failed: " .. tostring(err))
                end
                pcall(applyToggleOptions, minimap.inner.mapAPI)
                -- 街道資料補載（共用實作與緣由見 ensureStreetData）。整段
                -- pcall：不得炸 InitPlayer 後續（導航目標 modData 載回在本段之後）
                pcall(ensureStreetData, minimap.inner)
            end
            pcall(applyChromeOpacity, minimap)
            -- 同角色的 UI 重建不重載或覆蓋行程；載入與遷移統一在 _Itinerary.lua。
            if Core.navLoadItinerary then Core.navLoadItinerary(playerNum) end
            -- 按鈕列擴充（C＝回中、=＝圖層、齒輪＝設定視窗；見設定視窗一節）
            if installMinidoracatButtons then pcall(installMinidoracatButtons, minimap) end
            -- 穿透模式非事件面（consume 旗標/外框變淡）重建後重套（狀態跨重啟持久）
            if Core.applyGhost then pcall(Core.applyGhost, minimap) end
        end
        return minimap
    end
end

-- 按鈕列顯示模式（問題 A）：原版 prerender 依滑鼠位置每幀自動展開/收合 adornments
-- （titleBar 上方＋bottomPanel 下方，ISMiniMap.lua:456-460），而 setAdornmentsVisible
-- 展開時上移 y、加高外框（ISMiniMap.lua:479-497），配合 setPosition 底部錨定
--（ISMiniMap.lua:557-561）＝滑鼠移上去地圖核心整個往上跳。
-- 「永遠顯示」（預設）把 visible 強制為 true：首幀展開一次後高度恆定、核心永不
-- 位移；已展開時傳 true 是 no-op（ISMiniMap.lua:481），無每幀重排成本。
-- 「滑鼠懸停時」＝原封不動走原版。
if ISMiniMapOuter and ISMiniMapOuter.setAdornmentsVisible then
    local originalSetAdornmentsVisible = ISMiniMapOuter.setAdornmentsVisible
    function ISMiniMapOuter:setAdornmentsVisible(visible)
        if getBoolOption("GhostMode", false) then
            -- 穿透：標題列＋按鈕列強制收合（Ghost > AdornMode「永遠顯示」）——
            -- invisible 的按鈕群不吃事件，也是穿透覆蓋面的一環
            visible = false
        elseif isAdornAlways() then
            visible = true
        end
        originalSetAdornmentsVisible(self, visible)
    end
end

-- 齒輪面板（小地圖右下設定鈕）：在原版可見選項（Isometric/Symbols/RemoteSymbols）
-- 之後追加圖層開關。勾選文字沿用原版 IGUI_MapOption_<Name> 翻譯鍵
-- （原版缺 ZombieIntensity 三語與 PlaceNames 中文，由本 MOD 的 IG_UI.json 補）。
if ISMiniMapOptionsPanel and ISMiniMapOptionsPanel.getVisibleOptions then
    local originalGetVisibleOptions = ISMiniMapOptionsPanel.getVisibleOptions
    function ISMiniMapOptionsPanel:getVisibleOptions()
        local result = originalGetVisibleOptions(self)
        if self.showAllOptions then return result end -- debug/admin 模式已列全量，不重複加
        local names = { "Players" }
        if isClient() then -- 隊友圖標僅多人顯示；名字（PlayerNames）不給獨立勾選框：
            -- 它無 ModOptions 項、隨 RemotePlayers 連動（applyToggleOptions 與
            -- 面板 onTickBox 皆同寫），獨立勾了也會被下次套用蓋回
            table.insert(names, "RemotePlayers")
        end
        table.insert(names, "ZombieIntensity")
        table.insert(names, "PlaceNames")
        for _, name in ipairs(names) do
            for i = 1, self.map.mapAPI:getOptionCount() do
                local option = self.map.mapAPI:getOptionByIndex(i - 1)
                if option:getName() == name then
                    table.insert(result, option)
                    break
                end
            end
        end
        return result
    end
end

-- 齒輪面板引擎選項勾選的兩件補課（原版 onTickBox 對一般項只寫單一引擎選項值
-- ——ColorblindPatterns 特例除外，ISMiniMap.lua:14-20；我們注入的殭屍點位等
-- tickbox 走自訂 handler 不經此處）：
-- 1. 耦合選項即時連動：勾「地名」連帶開「符號」、切「隊友圖標」同寫「隊友名字」
--    ——同 applyToggleOptions 的耦合，補面板的即時路徑。
-- 2. 「ESC 選項頁也有同名項」的引擎開關回寫 ModOptions——引擎值僅活在記憶體，
--    不回寫則之後任何 applyToggleOptions（改尺寸/顏色等設定套用、重建）都會拿
--    ModOptions 舊值把面板勾選蓋回去（玩家實測：面板關熱度後一調設定就被勾回）。
--    耦合先做、回寫在後：save() 寫檔失敗拋錯時不可綁架耦合。
-- 同步表＝getVisibleOptions 注入清單＋原版本來就列的 RemoteSymbols（ISMiniMap.lua:106-108）
-- ——新增注入項時兩處要一起改。
-- test:panel-sync:start
local PANEL_MODOPTION_SYNC = {
    Players = true, RemotePlayers = true, ZombieIntensity = true, PlaceNames = true, RemoteSymbols = true,
}
if ISMiniMapOptionsPanel and ISMiniMapOptionsPanel.onTickBox then
    local originalPanelOnTickBox = ISMiniMapOptionsPanel.onTickBox
    function ISMiniMapOptionsPanel:onTickBox(index, selected, option)
        originalPanelOnTickBox(self, index, selected, option)
        local name = option and option.getName and option:getName()
        if selected and name == "PlaceNames" then
            self.map.mapAPI:setBoolean("Symbols", true)
            self:synchUI() -- 讓「符號」勾選框立即反映（synchUI＝ISMiniMap.lua:128）
        elseif name == "RemotePlayers" then
            self.map.mapAPI:setBoolean("PlayerNames", selected) -- 名字隨圖標（同 applyToggleOptions）
            self:synchUI() -- debug/admin 全量面板列有 PlayerNames，讓其勾選框即時反映
        elseif name == "RemoteSymbols" then
            Core.syncRemoteSymbols(selected) -- 世界地圖（與分割畫面其他小地圖）跟著變
        end
        if modOptions and name and PANEL_MODOPTION_SYNC[name] then
            local opt = modOptions:getOption(name)
            if opt then
                opt:setValue(selected) -- 同步 ESC 選項頁元件（ModOptions.lua:68-73）
                PZAPI.ModOptions:save() -- 立即落地 ModOptions.ini（PZAPI/ModOptions.lua:259）
            end
        end
    end
end
-- test:panel-sync:end

--------------------------------------------------------------------------------
-- 齒輪面板脫離 stencil 裁切（問題：小地圖縮小時面板被切頭）
-- 原版把面板掛成 inner（UIWorldMap）子元件、錨 inner 底往上長
-- （ISMiniMap.lua:583/593-594），而 UIWorldMap.render 以 stencil 把自身連同子元件
-- 裁在元件矩形內（UIWorldMap.java:162-163 setStencilRect、255-257 repaintStencilRect）
-- ——面板比小地圖高時頂部被切掉、選項點不到。
-- 修法：首次建立後把面板搬到 UIManager 頂層（ISCollapsableWindow 本來的用法；
-- 頂層元件一樣收得到點外面事件——UIManager.java:674 對非命中 UI 派發
-- onMouseButtonDownOutside → UIElement.java:1360-1362），每幀跟隨小地圖位置並夾在
-- 螢幕內；原版兩個走 self.parent.parent 鏈找 outer 的方法（onMouseDownOutside＝
-- ISMiniMap.lua:155、onJoypadDown＝:173）改由 self.map.parent 取 outer，
-- 於實例上覆寫（不動 class，別的用法不受影響）。
--------------------------------------------------------------------------------
if ISMiniMapOuter and ISMiniMapOuter.onToggleOptionsPanel then
    -- 夾進該玩家 viewport（分割畫面各佔半邊；取法同原版 outer 定位 ISMiniMap.lua:517-520）
    local function positionOptionsPanel(ui)
        local inner = ui.map
        local outer = inner.parent
        local pn = (outer and outer.playerNum) or 0
        local sx, sy = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
        local sw, sh = getPlayerScreenWidth(pn), getPlayerScreenHeight(pn)
        local x = inner:getAbsoluteX()
        local y = inner:getAbsoluteY() + inner:getHeight() - ui.height
        if x + ui.width > sx + sw then x = sx + sw - ui.width end
        if x < sx then x = sx end
        if y + ui.height > sy + sh then y = sy + sh - ui.height end
        if y < sy then y = sy end
        ui:setX(x)
        ui:setY(y)
    end

    -- 收面板＋歸還手把焦點：setVisible(false) 不會清 joypad focus
    -- （ISUIElement.lua:657-666 無相關處理），焦點卡在隱藏面板會鎖死手把導航——
    -- outer 還在就交還 outer，不在就清空（同 ToggleMiniMap 關閉做法 ISMiniMap.lua:755）
    local function hideOptionsPanel(ui)
        ui:setVisible(false)
        if ui.joyfocus then
            local outer = ui.map and ui.map.parent
            if outer and outer:isReallyVisible() then
                setJoypadFocus(ui.joyfocus.player, outer)
            else
                setJoypadFocus(ui.joyfocus.player, nil)
            end
        end
    end

    local originalToggleOptionsPanel = ISMiniMapOuter.onToggleOptionsPanel
    function ISMiniMapOuter:onToggleOptionsPanel()
        local wasVisible = self.optionsUI ~= nil and self.optionsUI:isVisible()
        originalToggleOptionsPanel(self)
        local ui = self.optionsUI
        if not ui then return end
        -- 一次性旗標判斷是否已搬家：不能拿 ui.parent 當判準——removeChild 只清
        -- children 表與 Java child，不清 Lua parent（ISUIElement.lua:1480-1491），
        -- 用 parent 判會每次重進本分支（prerender 疊套、重複 addToUIManager）
        if not ui._minidoracatTopLevel then
            ui._minidoracatTopLevel = true
            self.inner:removeChild(ui)
            ui.parent = nil -- removeChild 不清（同上），自行歸位免其他路徑誤判
            ui:addToUIManager()
            function ui:onMouseDownOutside(x, y)
                if self:isMouseOver() then return end
                local outer = self.map and self.map.parent
                if outer and outer.bottomPanel and outer.bottomPanel:isMouseOver() then return end
                hideOptionsPanel(self)
            end
            function ui:onJoypadDown(button, joypadData)
                if button == Joypad.BButton then
                    hideOptionsPanel(self)
                    return
                end
                ISCollapsableWindowJoypad.onJoypadDown(self, button, joypadData)
            end
            -- 頂層元件不再自動跟 parent 動：每幀跟隨小地圖（拖曳/縮放）。
            -- 兩種要自動收合的情境：小地圖整個關掉（ToggleMiniMap＝
            -- removeFromUIManager，ISMiniMap.lua:757→isReallyVisible false）；
            -- 手把開背包時原版只是把 outer 挪出畫面（setPosition 設 hideInventoryX，
            -- ISMiniMap.lua:499-514），outer 仍 isReallyVisible，須另查該旗標，
            -- 否則面板會被 viewport 夾回畫面內單獨懸空。看 outer 不看 inner：世界地圖
            -- 蓋住時 inner 會被藏起來（Core.hideCoveredMap），那不算小地圖關掉
            local originalUIPrerender = ui.prerender
            function ui:prerender()
                local outer = self.map and self.map.parent
                if not (outer and outer:isReallyVisible()) or outer.hideInventoryX then
                    hideOptionsPanel(self)
                    return
                end
                positionOptionsPanel(self)
                originalUIPrerender(self)
            end
        end
        if ui:isVisible() then
            positionOptionsPanel(ui)
            -- 拉回最上層：小地圖開關（ToggleMiniMap 對同實例 remove/add，
            -- ISMiniMap.lua:757/760）會讓 outer 在 UIManager 排到面板之後，
            -- 面板一開就被小地圖視窗蓋住＝「按齒輪沒反應」。
            -- bringToTop＝ISUIElement.lua:1548→UIElement.java:936（UIManager.pushToTop，
            -- parent nil 的頂層元件適用）；用例 ISCollapsableWindow.lua:212
            ui:bringToTop()
        elseif wasVisible then
            -- 齒輪鈕「再點一下關閉」走原版路徑（只 setVisible(false)，
            -- ISMiniMap.lua:588-591）——補跑 focus 歸還（對已隱藏面板冪等）
            hideOptionsPanel(ui)
        end
    end
end

-- Recreate 包裝（原版對 outer 整個 removeFromUIManager 再新建，ISMiniMap.lua:778-781）：
-- 收掉搬到頂層的舊面板（不會跟著 outer 消失，須手動移除免殘留）、帶過原生兩項開關、維持疊放順序。
-- 位置與版面登記另由 _Resize.lua 的 layout-memory 段在外層包一次
-- test:recreate-zorder:start
if ISMiniMap and ISMiniMap.Recreate then
    local originalRecreate = ISMiniMap.Recreate
    function ISMiniMap.Recreate(playerNum)
        local mm = getPlayerMiniMap(playerNum)
        if mm and mm.optionsUI and mm.optionsUI._minidoracatTopLevel then
            local ui = mm.optionsUI
            ui:setVisible(false)
            -- 面板即將被移除且 outer 也要重建：焦點還在面板就直接清空，
            -- 不能留一個指向已移除 UI 的 joypad focus
            if ui.joyfocus then setJoypadFocus(ui.joyfocus.player, nil) end
            ui:removeFromUIManager()
            mm.optionsUI = nil
        end
        -- 原生兩項跨重建快照：原版 Recreate 砍舊建新（ISMiniMap.lua:778-781）且
        -- 不先 saveSettings（那要等玩家資料拆除，ISPlayerData.lua:59）——本場剛在
        -- 統一視窗改的等軸測/符號會被 restoreSettings 的舊檔值蓋掉。其他玩家標記不在這裡：
        -- 它存 ModOptions，新小地圖由 applyToggleOptions 套（快照舊值反而會蓋掉剛改的新值）
        local snap
        local api = mm and mm.inner and mm.inner.mapAPI
        if api then
            snap = {
                Isometric = api:getBoolean("Isometric"),
                Symbols = api:getBoolean("Symbols"),
            }
        end
        -- 疊放順序：新 outer 經 addToUIManager 進 UIManager.toAdd，下一次 update 附加到清單尾端＝最上層
        -- （UIManager.java:112-117/497-506），原本疊在小地圖上的視窗（世界地圖、從它開的設定視窗）
        -- 會被新小地圖蓋住。記下舊 outer 上方的頂層元件，重建後逐一 bringToTop：同一次 update 先附加
        -- 新 outer，再依清單順序把 toTop 元件搬到尾端（:546-560），相對順序不變、畫面不閃
        local above
        local oldJava = mm and mm.javaObject
        if oldJava then
            local uis = UIManager.getUI()
            for i = 0, uis:size() - 1 do
                local el = uis:get(i)
                if above then
                    above[#above + 1] = el
                elseif el == oldJava then
                    above = {}
                end
            end
        end
        local result = originalRecreate(playerNum)
        if snap then
            local nmm = getPlayerMiniMap(playerNum)
            local napi = nmm and nmm.inner and nmm.inner.mapAPI
            if napi then
                napi:setBoolean("Isometric", snap.Isometric)
                napi:setBoolean("Symbols", snap.Symbols)
            end
        end
        if above then
            for i = 1, #above do above[i]:bringToTop() end
        end
        return result
    end
end
-- test:recreate-zorder:end

--------------------------------------------------------------------------------
-- 按鈕列擴充（定位玩家／複製座標改用共用 icon；缺框架退回 C／XY）
-- 地圖顯示設定視窗整節（分類資料表、重建、toggleSettingsWindow 等）已拆至
-- MinidoracatMiniMap_Settings.lua（Kahlua 每原型 locvar 上限 200 對策）；主檔僅留按鈕列與開窗入口，呼叫時查
-- Core.toggleSettingsWindow＋nil 防呆（模組檔載入序在本檔之後）。
--------------------------------------------------------------------------------
-- test:minimap-toolbar-icons:start
local function toolbarIconButtonRender(self)
    ISButton.render(self)
    local Skin = Core.Skin
    local key = self._minidoracatIconKey
    local owner = self._minidoracatIconOwner
    local active = key == "locate" and owner and owner.inner
        and owner.inner._minidoracatFreelook and getBoolOption("FreeLook", true)
    -- 地圖符號編輯中：亮圖釘；圖釘收進「更多」時改亮「更多」
    if not active and owner and owner._minidoracatEditing then
        local shown = owner._minidoracatShown
        active = key == "pin" or (key == "more" and not (shown and shown._minidoracatSymbolBtn))
    end
    local color
    if Skin then
        if active then
            color = Skin.COLORS.ACCENT_AMBER
        elseif key == "locate" and not self.mouseOver then
            color = Skin.COLORS.TEXT_MUTED
        elseif key == "house" and not self.mouseOver and not self._minidoracatHasHome then
            color = Skin.COLORS.TEXT_MUTED -- 未設家：暗色；照樣可按，按下說明如何設定
        else
            color = self.mouseOver and Skin.COLORS.ACCENT_AMBER or Skin.COLORS.TEXT_PRIMARY
        end
    end
    local size = math.max(8, math.min(16, self.width - 6, self.height - 6))
    local x, y = math.floor((self.width - size) / 2), math.floor((self.height - size) / 2)
    if Skin and Skin.icon and Skin.icon(self, key, x, y, size, color) then return end
    if key == "more" then -- 框架沒有「更多」圖示：畫三個方點（框架日後加了這個 key，由上一行接手）
        local d = math.max(2, math.floor(size / 5))
        local dx = math.floor((self.width - d * 5) / 2)
        local dy = math.floor((self.height - d) / 2)
        for i = 0, 2 do
            self:drawRect(dx + i * d * 2, dy, d, d, 1, color and color.r or 0.8,
                color and color.g or 0.8, color and color.b or 0.8)
        end
        return
    end
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    self:drawTextCentre(self._minidoracatFallback, self.width / 2,
        math.floor((self.height - fontH) / 2),
        color and color.r or 0.8, color and color.g or 0.8,
        color and color.b or 0.8, 1, UIFont.Small)
end

local function installToolbarIcon(button, owner, key, fallback)
    button:setTitle("")
    button:setImage(nil)
    button._minidoracatIconKey = key
    button._minidoracatIconOwner = owner
    button._minidoracatFallback = fallback
    button.render = toolbarIconButtonRender
end
-- test:minimap-toolbar-icons:end

-- 按鈕列收納（純函式，離線測試 scripts/test_toolbar_plan.lua）：小地圖窄到放不下全部按鈕時，
-- 照 TOOLBAR_KEEP 的順序留下放得下的，其餘隱藏、改由「更多」選單執行。關閉鈕永遠在最右，
-- 「更多」在它左邊；畫面上的左右順序（TOOLBAR_ORDER）不變。
-- 地圖符號（圖釘）排在成對縮放之後、複製座標之前：10 格起才在列上，9 格以下收進「更多」第一項（MiniMap #1）
-- test:toolbar-plan:start
Core.TOOLBAR_KEEP = { "button1", "button4", "_minidoracatSearchBtn", "_minidoracatCenterBtn",
    "_minidoracatHomeBtn", "button3", "button2", "_minidoracatSymbolBtn", "_minidoracatCopyBtn",
    "_minidoracatPerspBtn", "_minidoracatCleanBtn" }
Core.TOOLBAR_ORDER = { "button1", "button2", "button3", "_minidoracatPerspBtn", "_minidoracatCenterBtn",
    "_minidoracatCopyBtn", "_minidoracatSearchBtn", "_minidoracatHomeBtn", "_minidoracatSymbolBtn",
    "_minidoracatCleanBtn", "button4", "_minidoracatMoreBtn", "button6" }
Core.TOOLBAR_MENU = { -- { 按鈕欄位, 選單項的翻譯鍵, 選後重開選單（連按用） }
    { "_minidoracatSymbolBtn", "IGUI_Map_MapSymbol" },
    { "button3", "UI_MinidoracatMiniMap_BtnZoomIn", true },
    { "button2", "UI_MinidoracatMiniMap_BtnZoomOut", true },
    { "_minidoracatCenterBtn", "UI_MinidoracatMiniMap_BtnCenter" },
    { "_minidoracatSearchBtn", "UI_MinidoracatMiniMap_MoreSearch" },
    { "_minidoracatHomeBtn", "UI_MinidoracatMiniMap_GoHome" },
    { "_minidoracatCopyBtn", "UI_MinidoracatMiniMap_MoreCopyCoords" },
    { "_minidoracatPerspBtn", "UI_MinidoracatMiniMap_MorePerspective" },
    { "_minidoracatCleanBtn", "UI_MinidoracatMiniMap_Clean" },
}
-- has[name] 為真＝那顆鈕存在（直接傳小地圖外框；視角鈕缺材質時不存在）。
-- 回傳 shown（鈕名→true，不含關閉與「更多」）、more（要不要顯示「更多」）
Core.toolbarPlan = function(innerW, bw, has)
    local keep, n = {}, 0
    for i = 1, #Core.TOOLBAR_KEEP do
        local name = Core.TOOLBAR_KEEP[i]
        if has[name] then n = n + 1; keep[n] = name end
    end
    local slots = math.floor((innerW + 2) / (bw + 2)) -- 間距最少 2px 時放得下幾顆
    local more = slots < n + 1 -- n 顆＋關閉鈕
    local show = more and slots - 2 or n -- 關閉與「更多」各佔一格
    local shown = {}
    for i = 1, show do shown[keep[i]] = true end
    -- 放大、縮小成對：只放得下「+」時兩顆都收，那一格空著（單一顆「+」放大後沒有對應的鈕縮回來；
    -- 使用者 2026-11-23 裁定）
    if shown.button3 and has.button2 and not shown.button2 then shown.button3 = nil end
    return shown, more
end
-- 「更多」選單要列的項目：存在、而且沒顯示在按鈕列上的
Core.toolbarMenuItems = function(has, shown)
    local out, n = {}, 0
    for i = 1, #Core.TOOLBAR_MENU do
        local def = Core.TOOLBAR_MENU[i]
        if has[def[1]] and not shown[def[1]] then n = n + 1; out[n] = def end
    end
    return out, n
end
-- 選單項＝執行被收起那顆鈕自己的動作（動作只有一份）。不用 forceClick：看不見的鈕會直接 return。
-- 放大／縮小的動作掛在 repeatWhilePressedFunc（ISMiniMap.lua:429、434），其餘在 onclick
Core.toolbarMenuRun = function(mm, b, again)
    local f = b.repeatWhilePressedFunc or b.onclick
    f(b.target, b)
    if again then Core.toolbarOpenMore(mm, again) end
end
-- 「更多」選單的位置（純算術）。ax, ay, ah＝「更多」鈕的絕對位置與高；mw, mh＝選單寬高；
-- mx, mmw＝小地圖外框的絕對 x 與寬；left..bottom＝玩家 viewport。選單比 viewport 高時
-- toolbarOpenMore 先改成可捲，這裡拿到的 mh 不會超過 viewport
Core.toolbarMenuPos = function(ax, ay, ah, mw, mh, mx, mmw, left, top, right, bottom)
    local x = math.max(left, math.min(ax, right - mw))
    local y = ay + ah
    if y + mh > bottom then
        -- 往下放不下（小地圖預設在右下角）：放到小地圖旁邊、底邊對齊按鈕列，不蓋住地圖
        -- （連按放大縮小要看得到地圖）；兩邊都放不下才往上開、蓋在地圖上
        y = math.max(top, y - mh)
        if mx - mw >= left then
            x = mx - mw
        elseif mx + mmw + mw <= right then
            x = mx + mmw
        else
            y = math.max(top, ay - mh)
        end
    end
    return x, y
end
-- 手把：圖釘、眼睛、「更多」登記進原版按鈕列（說明見 installMinidoracatButtons 呼叫處）。
-- 從右往左插：圖釘、眼睛依序在設定前，更多在關閉前＝和畫面順序一致
Core.toolbarJoypadInsert = function(mm)
    local row = mm.joypadButtonsY and mm.joypadButtonsY[1]
    if not row then return end
    local clean = mm._minidoracatCleanBtn
    for i = #row, 1, -1 do
        if row[i] == mm.button6 then table.insert(row, i, mm._minidoracatMoreBtn) end
        if row[i] == mm.button4 then
            if clean then table.insert(row, i, clean) end
            table.insert(row, i, mm._minidoracatSymbolBtn)
        end
    end
    local all = mm.allJoypadButtons
    if all then
        if clean then table.insert(all, clean) end
        table.insert(all, mm._minidoracatSymbolBtn)
        table.insert(all, mm._minidoracatMoreBtn)
    end
end
-- test:toolbar-plan:end

-- 地圖符號編輯中，會移動視野、搶手把焦點、開視窗或重建小地圖的按鈕（定位、搜尋、回家、齒輪）只提示不動作；
-- 沒在編輯這張小地圖就照舊。回真＝已擋下
Core.toolbarBlocked = function(mm)
    local e = Core.symbolEditor
    if not (e and e.mm == mm) then return false end
    e:notice(getText("UI_MinidoracatMiniMap_SymbolBusy"))
    return true
end

-- 開「更多」選單（原生選單：手把、關閉行為沿用原版）。at＝開啟後停在第幾項：放大／縮小選完
-- 原版一律關選單（先 closeAll 再 onSelect，ISContextMenu.lua:66-70、256-259），重開並停在同一項才能連按。
-- 選單是每位玩家共用的單例（ISContextMenu.get 會 clear）、origin 會殘留，所以 mm.prerender 判斷
-- 「開著的是不是本選單」看第一項的 onSelect
Core.toolbarOpenMore = function(mm, at)
    local anchor = mm._minidoracatMoreBtn
    if not (anchor and ISContextMenu and ISContextMenu.get) then return end
    local pn = mm.playerNum or 0
    local ax, ay = anchor:getAbsoluteX(), anchor:getAbsoluteY()
    local menu = ISContextMenu.get(pn, ax, ay + anchor.height)
    menu.origin = mm
    local items, n = Core.toolbarMenuItems(mm, mm._minidoracatShown or {})
    for i = 1, n do
        local def = items[i]
        local b = mm[def[1]]
        -- 收起的眼睛不會 prerender；開選單時才取目前動作與按鍵。
        if b == mm._minidoracatCleanBtn then b.tooltip = Core.cleanTooltip(pn) end
        local name = b == mm._minidoracatCleanBtn and b.tooltip or getText(def[2])
        -- numOptions 在 addOption 之前讀＝這一項的索引（ISContextMenu.lua:873-883）
        local option = menu:addOption(name, mm, Core.toolbarMenuRun, b, def[3] and menu.numOptions or nil)
        if b.tooltip and b.tooltip ~= name and ISToolTip then -- 按鈕的長說明搬到選項上（同 _Search.lua optionTip）
            local tip = ISToolTip:new()
            tip:initialise()
            tip:setVisible(false)
            tip.description = b.tooltip
            option.toolTip = tip
        end
    end
    local left, top = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
    local viewH = getPlayerScreenHeight(pn)
    -- 原版 calcHeight 以整個螢幕為界；分割畫面改用同一套可捲列尺寸（同 _Search.lua openNativeMenu）
    if menu.height > viewH then
        local chrome = menu.padTopBottom * 2 + menu.scrollIndicatorHgt * 2
        local rows = math.max(1, math.floor((viewH - chrome) / menu.itemHgt))
        menu.scrollAreaHeight = rows * menu.itemHgt
        menu:setHeight(menu.scrollAreaHeight + chrome)
    end
    local x, y = Core.toolbarMenuPos(ax, ay, anchor.height, menu.width, menu.height, mm:getAbsoluteX(), mm.width,
        left, top, left + getPlayerScreenWidth(pn), top + viewH)
    menu.requestX, menu.requestY = x, y
    menu:setSlideGoalX(x, x)
    menu:setSlideGoalY(y, y)
    if at then menu.mouseOver = at end
    if JoypadState and JoypadState.players and JoypadState.players[pn + 1] then
        menu.mouseOver = at or 1
        setJoypadFocus(pn, menu)
    end
    -- 可捲時連按縮放重開，捲到停留的那一項（ISContextMenu.lua:89）；滑鼠開啟時沒有停留項（-1／nil），不能捲
    if (menu.mouseOver or 0) > 0 then menu:ensureVisible() end
    mm._minidoracatMoreMenu = menu
end

-- 按鈕列重排：Core.toolbarPlan 決定顯示哪幾顆，顯示的以動態間距塞進 inner 寬度
-- （原版置中排版只按 5 顆算，ISMiniMap.lua:417）。寬度只在重建時變，建立時排一次就夠
local function relayoutBottomButtons(mm)
    local bw = mm.button4.width
    local shown, more = Core.toolbarPlan(mm.inner.width, bw, mm)
    mm._minidoracatShown = shown
    -- 自由查看的琥珀邊框：定位鈕被收起時改亮「更多」（inner prerender 讀這一欄）
    mm._minidoracatFreelookBtn = shown._minidoracatCenterBtn and mm._minidoracatCenterBtn
        or mm._minidoracatMoreBtn
    -- 逐鈕 append＋顯式計數：候選含可缺席鈕（perspBtn 材質降級＝nil），家規「# 不可信」count 慣例
    local btns, bn = {}, 0
    for i = 1, #Core.TOOLBAR_ORDER do
        local name = Core.TOOLBAR_ORDER[i]
        local b = mm[name]
        if b then
            local on = shown[name] == true or name == "button6"
                or (more and name == "_minidoracatMoreBtn")
            b:setVisible(on) -- 一定要是布林
            if on then bn = bn + 1; btns[bn] = b end
        end
    end
    local n = bn
    if n < 2 then return end
    local spacing = math.floor((mm.inner.width - n * bw) / (n - 1))
    if spacing > 10 then spacing = 10 end -- 上限＝UI_BORDER_SPACING（ISMiniMap.lua:8）
    if spacing < 2 then spacing = 2 end
    local x = math.floor((mm.inner.width - (n * bw + (n - 1) * spacing)) / 2)
    if x < 0 then x = 0 end
    for i = 1, n do
        btns[i]:setX(x)
        x = x + bw + spacing
    end
end

-- 寫入系統剪貼簿＋座標列 1.5 秒琥珀「已複製」回饋（回饋獨立於 ShowPlayerCoords
-- 開關，見 drawPlayerCoords）。失敗記 log：點擊觸發非每幀路徑不會洗版，剪貼簿被
-- 其他程序鎖定/平台異常時可診斷（同 drawAnimalDots 的可診斷慣例）。Clipboard＝
-- 引擎全域（zombie.core.Clipboard static，LuaManager Exposer 無條件曝露；vanilla
-- 非 debug 用例 ISVersionWaterMark.lua:72）
local function copyCoordsText(inner, text)
    if not (Clipboard and Clipboard.setClipboard) then
        log("copy coords failed: Clipboard global unavailable")
        return
    end
    local ok, err = pcall(Clipboard.setClipboard, text)
    if not ok then
        log("copy coords failed: " .. tostring(err))
    elseif inner then
        inner._minidoracatCopiedUntil = getTimestampMs() + 1500
    end
end

installMinidoracatButtons = function(mm)
    if not (mm and mm.bottomPanel and mm.button4 and ISButton) then return end
    local ref = mm.button4
    -- 定位玩家（缺框架退回「C」）：清自由查看旗標，下一幀 prerenderHack 恢復回中
    local cBtn = ISButton:new(0, ref.y, ref.width, ref.height, "C", mm, function(target)
        if Core.toolbarBlocked(target) then return end
        if target.inner then target.inner._minidoracatFreelook = nil end
    end)
    cBtn:initialise()
    -- 樣式由本函式尾端「按鈕列皮膚化」迴圈統一覆蓋（單一真相源）
    cBtn.tooltip = getText("UI_MinidoracatMiniMap_BtnCenter") -- ISButton 內建 tooltip（ISButton.lua:317-321）
    installToolbarIcon(cBtn, mm, "locate", "C")
    mm.bottomPanel:addChild(cBtn)
    mm._minidoracatCenterBtn = cBtn
    -- 複製座標（缺框架退回「XY」）：格式 x,y,z（原版 /teleportto x,y,0 相容；
    -- ISTeleportDebugUI 解析吃任意分隔符——但負號也被當分隔符，地下室負 z 貼回
    -- 原版傳送 UI 會解析失敗；此處保留真實 z 不謊報 0，限制註記於此）
    local copyBtn = ISButton:new(0, ref.y, ref.width, ref.height, "XY", mm, function(target)
        local playerObj = getSpecificPlayer(target.playerNum or 0)
        if not playerObj then return end
        copyCoordsText(target.inner, string.format("%d,%d,%d",
            math.floor(playerObj:getX()), math.floor(playerObj:getY()),
            math.floor(playerObj:getZ())))
    end)
    -- ISButton:new 把寬度撐到「標題字寬＋10」（ISButton.lua:493-495）：小字級時 XY 比一格寬、壓到右邊那顆
    copyBtn.width = ref.width
    copyBtn:initialise()
    copyBtn.tooltip = getText("UI_MinidoracatMiniMap_BtnCopyCoords")
    installToolbarIcon(copyBtn, mm, "copy", "XY")
    mm.bottomPanel:addChild(copyBtn)
    mm._minidoracatCopyBtn = copyBtn
    -- 視角切換（等軸測↔俯視）：同世界地圖 perspectiveBtn（ISWorldMap.lua:329-332、
    -- onChangePerspective :1042-1044、setIsometric＝mapAPI:setBoolean("Isometric")
    -- :1127-1130）；材質同原版（:1480-1481，48px，forceImageSize 縮進鈕面——
    -- ISButton.lua:187-190/221-222）。與設定視窗「底圖與文字」的等軸測勾選
    -- （_Settings SEC_BASE 的 engine=true 項）同一顆小地圖引擎布林＝同源：
    -- 按鈕圖每幀值變才換（原版 WM prerender 讀值同步先例 :394-397），視窗/ESC
    -- 改動不脫鉤；toggle 後同玩家的設定視窗開著即重建（Core.refreshSettingsWindow，
    -- 同 PlaceNames tick 重建先例），勾選框立即反映。持久化＝原版既有流程
    -- （saveSettings 存 MiniMap.Isometric，ISMiniMap.lua:605-616；ISPlayerData.lua:60
    -- 觸發；:606 閘門＝僅 player 0 寫入——P2+ 本場即時生效、跨場不保存，原版限制）。
    -- 材質缺失＝不建鈕（order 表 nil 自動過濾、n 動態）——降級安全
    local texIso = getTexture("media/textures/worldMap/ViewIsometric.png")
    local texOrtho = getTexture("media/textures/worldMap/ViewOrtho.png")
    if texIso and texOrtho then
        local perspBtn = ISButton:new(0, ref.y, ref.width, ref.height, "", mm, function(target)
            local api = target.inner and target.inner.mapAPI
            if not api then return end
            api:setBoolean("Isometric", not api:getBoolean("Isometric"))
            if Core.refreshSettingsWindow then
                pcall(Core.refreshSettingsWindow, target.playerNum or 0)
            end
        end)
        perspBtn:initialise()
        perspBtn.tooltip = getText("UI_MinidoracatMiniMap_BtnPerspective")
        perspBtn:forceImageSize(ref.width - 8, ref.height - 8)
        local originalPerspPrerender = perspBtn.prerender
        perspBtn.prerender = function(self)
            local api = mm.inner and mm.inner.mapAPI
            local iso = api and api:getBoolean("Isometric") or false
            if iso ~= self._minidoracatIso then -- 值變才 setImage（首幀 nil≠布林必設）
                self._minidoracatIso = iso
                self:setImage(iso and texIso or texOrtho)
            end
            originalPerspPrerender(self)
        end
        mm.bottomPanel:addChild(perspBtn)
        mm._minidoracatPerspBtn = perspBtn
    end
    -- 放大鏡地圖搜尋：座標／街名／設施類別（視窗本體在 _Search.lua；
    -- Core.toggleSearchWindow 於該檔載入期掛出，事件期呼叫必已就緒）。
    -- icon＝原版 media/ui/Search_Icon_On.png（原版搜尋欄同款，風格一致）；
    -- 材質缺時退回單字 label（翻譯鍵 fallback，同 perspBtn 的缺材質防線）
    local texSearch = getTexture("media/ui/Search_Icon_On.png")
    local searchBtn = ISButton:new(0, ref.y, ref.width, ref.height,
        texSearch and "" or getText("UI_MinidoracatMiniMap_BtnSearchLabel"), mm, function(target)
        if Core.toolbarBlocked(target) then return end
        if Core.toggleSearchWindow then
            Core.toggleSearchWindow(target.playerNum or 0)
        end
    end)
    searchBtn:initialise()
    searchBtn.tooltip = getText("UI_MinidoracatMiniMap_BtnSearch")
    if texSearch then
        searchBtn:setImage(texSearch)
        searchBtn:forceImageSize(ref.width - 8, ref.height - 8)
    end
    mm.bottomPanel:addChild(searchBtn)
    mm._minidoracatSearchBtn = searchBtn
    -- 回家（缺框架退回「H」）：取代目前行程成單站「家」並開始導航；未設家時仍可按，
    -- 由 Core.placesGoHome 說明設定方法（tooltip 只在滑鼠停留時出現，不能當唯一說明）
    local homeBtn = ISButton:new(0, ref.y, ref.width, ref.height, "H", mm, function(target)
        if Core.toolbarBlocked(target) then return end -- 行程滿時會跳確認窗搶手把焦點
        if Core.placesGoHome then Core.placesGoHome(target.playerNum or 0) end
    end)
    homeBtn:initialise()
    local homeTip, noHomeTip = getText("UI_MinidoracatMiniMap_BtnGoHome"), getText("UI_MinidoracatMiniMap_HomeNotSet")
    homeBtn.tooltip = homeTip
    installToolbarIcon(homeBtn, mm, "house", "H")
    homeBtn.prerender = function(self)
        local has = Core.placesHome and Core.placesHome(mm.playerNum or 0) ~= nil or false
        self._minidoracatHasHome = has
        self.tooltip = has and homeTip or noHomeTip
        ISButton.prerender(self)
    end
    mm.bottomPanel:addChild(homeBtn)
    mm._minidoracatHomeBtn = homeBtn
    -- 地圖符號（圖釘；缺框架退回「*」，不和搜尋的 S 撞字）：開關小地圖上的符號編輯器（_SymbolEditor.lua）。
    -- tooltip 沿用原版「地圖符號」（ISWorldMapSymbols.lua:1485）
    local symbolBtn = ISButton:new(0, ref.y, ref.width, ref.height, "", mm, function(target)
        if Core.toggleSymbolEditor then Core.toggleSymbolEditor(target) end
    end)
    symbolBtn:initialise()
    symbolBtn.tooltip = getText("IGUI_Map_MapSymbol")
    installToolbarIcon(symbolBtn, mm, "pin", "*")
    mm.bottomPanel:addChild(symbolBtn)
    mm._minidoracatSymbolBtn = symbolBtn
    if Core.installCleanButton then Core.installCleanButton(mm) end
    -- 「更多」：按鈕列放不下時才顯示（relayoutBottomButtons），按下開選單列出被收起的按鈕。
    -- 選單開著時再按一次＝收起：選單在按下那一刻已經自己收了（ISContextMenu.lua:283-292 onMouseDownOutside），
    -- 所以按下時記住它剛才開著，放開時就不再開。手把 forceClick 不經 onmousedown，照常開
    local moreBtn = ISButton:new(0, ref.y, ref.width, ref.height, "", mm, function(target)
        local skip = target._minidoracatMoreSkip
        target._minidoracatMoreSkip = nil
        if not skip then Core.toolbarOpenMore(target) end
    end, function(target)
        target._minidoracatMoreSkip = target._minidoracatMoreOpen
    end)
    moreBtn:initialise()
    moreBtn.tooltip = getText("UI_MinidoracatMiniMap_BtnMore")
    installToolbarIcon(moreBtn, mm, "more", "")
    mm.bottomPanel:addChild(moreBtn)
    mm._minidoracatMoreBtn = moreBtn
    -- 「=」圖層面板鈕已退役：引擎原生三項移入設定視窗「底圖與文字」分類。
    -- 原版面板機制（getVisibleOptions/onTickBox wrap 等）保留不拆——
    -- 面板已無入口，但第三方 MOD 若開啟它，注入與回寫仍正確
    mm.button4.tooltip = getText("UI_MinidoracatMiniMap_BtnSettings")
    -- 原版按鈕補 tooltip（M/-/+/X 原版無滑鼠提示；tooltip 欄位同上）
    if mm.button1 then mm.button1.tooltip = getText("UI_MinidoracatMiniMap_BtnWorldMap") end
    if mm.button2 then mm.button2.tooltip = getText("UI_MinidoracatMiniMap_BtnZoomOut") end
    if mm.button3 then mm.button3.tooltip = getText("UI_MinidoracatMiniMap_BtnZoomIn") end
    if mm.button6 then mm.button6.tooltip = getText("UI_MinidoracatMiniMap_BtnClose") end
    -- 按鈕列皮膚化：統一淡框淡底＋hover 亮階（fade 混色
    -- ISButton:prerender :117-133、守衛 shouldDrawBackground/shouldDrawBorder :91-100）。
    -- 鈕底半透明化後露出 outer 黑 0.8 底（ISMiniMap.lua:675）。
    -- 逐鈕呼叫、不經中間表：perspBtn 材質缺失時為 nil，表構造子中間 nil
    -- 會讓 # 截斷（家規「Kahlua # 不可信」，同 POIExport count/rn 慣例）
    local function skinBtn(b)
        if not b then return end
        b.borderColor = { r = 0.55, g = 0.55, b = 0.55, a = 0.35 }
        b.backgroundColor = { r = 1, g = 1, b = 1, a = 0.05 }
        b.backgroundColorMouseOver = { r = 1, g = 1, b = 1, a = 0.16 }
    end
    skinBtn(mm.button1)
    skinBtn(mm.button2)
    skinBtn(mm.button3)
    skinBtn(mm.button4)
    skinBtn(mm.button6)
    skinBtn(cBtn)
    skinBtn(copyBtn)
    skinBtn(mm._minidoracatPerspBtn)
    skinBtn(searchBtn)
    skinBtn(homeBtn)
    skinBtn(symbolBtn)
    skinBtn(mm._minidoracatCleanBtn)
    skinBtn(moreBtn)
    -- 手把：「更多」登記進原版按鈕列（ISMiniMap.lua:447 insertNewLineOfButtons；左右移看
    -- joypadButtonsY[1]、方向鍵找鄰居看 allJoypadButtons，兩者都跳過看不見的鈕，ISPanelJoypad.lua:371-381、
    -- 613）。窄寬度時放大／縮小被收起，不登記的話手把就沒有縮放入口。插在關閉鈕前＝和畫面順序一致
    Core.toolbarJoypadInsert(mm)
    relayoutBottomButtons(mm)
    -- 被收進「更多」的按鈕，手把可從選單執行；下面說的是全部按鈕都顯示時的現況
    -- ponytail: C/XY/視角/搜尋/家 五顆新鈕都未登記手把導航列（原版 insertNewLineOfButtons 於
    -- createChildren 一次性登記，事後補列會亂序）——手把用戶：顯示開關走 ESC 選項頁、
    -- 視角另有兩條可達路徑（原版小地圖選項面板 Isometric 勾選 ISMiniMap.lua:104、
    -- 世界地圖 perspectiveBtn），複製功能手把不可達（滑鼠限定）；搜尋亦滑鼠限定
    -- （放大鏡鈕＋兩處右鍵選單皆無手把路徑）——目前無替代入口，需要時再補登記；
    -- 回家的鍵盤／手把路徑是行程頁的「回家」鈕（; 開窗後有焦點鏈；開窗本身同搜尋限制）
    -- 外框皮膚化：替換實例 prerender——重演原版邏輯（ISMiniMap.lua:452-468，
    -- 42.20.3 原文：setPosition＋adornments hover 判斷＋inner:prerenderHack），
    -- 僅把直角 drawRectStatic/drawRectBorderStatic（:462-463）換成圓角皮膚。
    -- 升版檢查點：原版 prerender 三件套若有變，此處同步。
    -- 實例欄位會遮蔽下方 class 層 ISMiniMapOuter:prerender wrap（穿透琥珀
    -- ／hover 邊框調色，三 lane review 抓出）——調色抽成 chromeTintBorder
    -- 單一實作，繪製前呼叫；class wrap 續存兜底未走本函式的實例。
    -- backgroundColor.a 由 applyChromeOpacity 縮放（透明度/穿透鏈自動生效）；
    -- setAdornmentsVisible 走 self 動態查找＝「永遠顯示」wrap 照常攔截。
    -- Skin 缺席退回原版直角同款繪製
    mm.prerender = function(self)
        self:setPosition()
        -- 「更多」選單開著時滑鼠移到選單上不算離開：選單是頂層元件，蓋住的點 isMouseOver 為假
        local menu = self._minidoracatMoreMenu
        self._minidoracatMoreOpen = menu ~= nil and menu:isVisible() and menu.options[1] ~= nil
            and menu.options[1].onSelect == Core.toolbarMenuRun
        -- 編輯地圖符號時一直顯示底列：滑鼠移到圖外的編輯浮窗也不收
        if self.joyfocus or (not (self.inner.dragging and self.inner.dragMoved) and self:isMouseOver())
            or self.titleBar:isMouseOver() or self.titleBar.dragging or self._minidoracatMoreOpen
            or self._minidoracatEditing then
            self:setAdornmentsVisible(true)
        else
            self:setAdornmentsVisible(false)
        end
        local tint = Core.chromeTintBorder -- _Resize.lua；缺席＝不調色
        if tint then tint(self) end
        local Skin = Core.Skin
        if Skin then
            Skin.fill(self, 0, 0, self.width, self.height, self.backgroundColor)
            Skin.border(self, 0, 0, self.width, self.height, self.borderColor)
        else
            self:drawRectStatic(0, 0, self.width, self.height,
                self.backgroundColor.a, self.backgroundColor.r, self.backgroundColor.g, self.backgroundColor.b)
            self:drawRectBorderStatic(0, 0, self.width, self.height,
                self.borderColor.a, self.borderColor.r, self.borderColor.g, self.borderColor.b)
        end
        self.inner:prerenderHack()
        Core.hideCoveredMap(self.inner)
        -- 別人分享的標記：被蓋住、或附近沒有我看得到的，就壓掉這張小地圖引擎的 RemoteSymbols（_RemoteSymbols.lua 閘門；
        -- 原版每幀對每則分享標記查陣營與安全屋，畫面外的也算）。放在回中之後、小地圖本體畫之前：這一幀的視野與清單
        -- 就是本體要畫的
        if Core.remoteSymbolsGate then Core.remoteSymbolsGate(self.inner) end
    end

end

-- 齒輪改開設定視窗（本體拆至 MinidoracatMiniMap_Settings.lua，呼叫時查命名空間）；
-- 無 PZAPI（設定無處持久化）或模組缺失時維持原版行為（開圖層面板）
if ISMiniMapOuter and ISMiniMapOuter.onButton4 then
    local originalOnButton4 = ISMiniMapOuter.onButton4
    function ISMiniMapOuter:onButton4()
        if Core.toolbarBlocked(self) then return end
        if not (modOptions and Core.toggleSettingsWindow) then return originalOnButton4(self) end
        Core.toggleSettingsWindow(self)
    end
end


-- 小地圖可視範圍的世界座標外接框：視窗四角 uiToWorld（2 參數版用例
-- ISMiniMap.lua:234-235）取 min/max——等軸測下視窗是世界座標裡的旋轉四邊形，
-- 外接框是超集，夠用；±2 格邊距容住取樣間隔內的移動。殭屍/動物取樣與
-- POI 圖標預裁共用。
-- 版本假設（42.20.2 反編譯查證）：WorldMapRenderer.calcMatrices 不吃 center 參數，
-- world↔UI 是純仿射、互為反函數，超集性質才恆成立；且原版 2 參 uiToWorldY
-- （UIWorldMapV1.java:295）把 centerWorldY 誤傳進 centerWorldX 位——現因 center
-- 不參與矩陣、Y 路徑不用 centerWorldX 而無害，上游若改（如加透視）本函式
-- Y 範圍會靜默失效。uiToWorld 與 worldToUI 兩方向都經
-- UIWorldMapV1:218-223/298-309 取 getModelViewProjectionMatrix() 同一份快取矩陣
-- （非 WorldMapRenderer 自身 calcMatrices 現算的 overload），故等軸測開關的
-- 175ms slerp 轉場期間互逆性照樣成立，無轉場閃爍問題。
-- test:visible-aabb:start
local function visibleWorldAABB(inner)
    local mapAPI = inner.mapAPI
    local w, h = inner.width, inner.height
    local wx1, wy1 = mapAPI:uiToWorldX(0, 0), mapAPI:uiToWorldY(0, 0)
    local wx2, wy2 = mapAPI:uiToWorldX(w, 0), mapAPI:uiToWorldY(w, 0)
    local wx3, wy3 = mapAPI:uiToWorldX(w, h), mapAPI:uiToWorldY(w, h)
    local wx4, wy4 = mapAPI:uiToWorldX(0, h), mapAPI:uiToWorldY(0, h)
    return math.min(wx1, wx2, wx3, wx4) - 2, math.max(wx1, wx2, wx3, wx4) + 2,
        math.min(wy1, wy2, wy3, wy4) - 2, math.max(wy1, wy2, wy3, wy4) + 2
end
-- test:visible-aabb:end

-- 仿射投影快取：worldToUI 已由反編譯證明是純仿射（見 visibleWorldAABB 的版本
-- 假設——calcMatrices 為正交＋旋轉、無透視項），每 pass 只在視野中心採樣三點
-- 導出係數，其後所有矩形角用純 Lua 乘加取代逐點 2 次 Kahlua→Java 呼叫——
-- 區塊全開時視野內數百棟×8 次投影/棟是最大單一 CPU 成本。
-- 錨點取視野中心而非世界原點：引擎座標是 float32，錨距視野太遠會災難性消去。
-- 前移至此（原在 zone pass 區段）：殭屍/動物/載具繪製迴圈同用（ICON-1/2）。
-- test:derive-affine:start
local function deriveAffine(mapAPI, acx, acy)
    local p0x = mapAPI:worldToUIX(acx, acy)
    local p0y = mapAPI:worldToUIY(acx, acy)
    return p0x, p0y,
        mapAPI:worldToUIX(acx + 1, acy) - p0x,
        mapAPI:worldToUIY(acx + 1, acy) - p0y,
        mapAPI:worldToUIX(acx, acy + 1) - p0x,
        mapAPI:worldToUIY(acx, acy + 1) - p0y
end
-- test:derive-affine:end



-- 物種/載具類別篩選定義（統一視窗勾選 UI＋取樣端篩選共用；CSV 存「停用」鍵、
-- 空字串＝全開）。鼠類 UI 上合併 rat+mouse（圖標也共用 map_rodent）。
-- 取樣端（adotsDisabledGroups/sampleAnimalDots）與 registerAnimalGroup 都讀寫，
-- 定義留在主檔；統一視窗（MinidoracatMiniMap_Settings.lua）經命名空間引用同一表
local ADOTS_SPECIES_UI = {
    { key = "cow",     label = "UI_MinidoracatMiniMap_Sp_Cow",     groups = { "cow" } },
    { key = "sheep",   label = "UI_MinidoracatMiniMap_Sp_Sheep",   groups = { "sheep" } },
    { key = "pig",     label = "UI_MinidoracatMiniMap_Sp_Pig",     groups = { "pig" } },
    { key = "deer",    label = "UI_MinidoracatMiniMap_Sp_Deer",    groups = { "deer" } },
    { key = "chicken", label = "UI_MinidoracatMiniMap_Sp_Chicken", groups = { "chicken" } },
    { key = "turkey",  label = "UI_MinidoracatMiniMap_Sp_Turkey",  groups = { "turkey" } },
    { key = "rabbit",  label = "UI_MinidoracatMiniMap_Sp_Rabbit",  groups = { "rabbit" } },
    { key = "raccoon", label = "UI_MinidoracatMiniMap_Sp_Raccoon", groups = { "raccoon" } },
    { key = "rodent",  label = "UI_MinidoracatMiniMap_Sp_Rodent",  groups = { "rat", "mouse" } },
}
local ADOTS_VEHCAT_UI = {
    { key = "standard", label = "UI_MinidoracatMiniMap_VCat_Standard" },
    { key = "heavy",    label = "UI_MinidoracatMiniMap_VCat_Heavy" },
    { key = "sport",    label = "UI_MinidoracatMiniMap_VCat_Sport" },
    { key = "special",  label = "UI_MinidoracatMiniMap_VCat_Special" },
}

-- CSV 集合（停用鍵）：gmatch 用例 ISCharacterScreen.lua（Kahlua 支援）。
-- 空集合以 "-" sentinel 儲存：PZAPI 存讀管線會把空 textentry 讀成 nil 再存成
-- 字串 "nil"（load 用 luautils.split 丟尾端空欄，ModOptions.lua:304），
-- 空字串走一輪就變髒——讀取端把 "-"/"nil" 一律視為空
-- test:csv-set:start
local function unifiedCsvSet(raw)
    local set = {}
    for w in string.gmatch(tostring(raw or ""), "[^,]+") do
        if w ~= "-" and w ~= "nil" then set[w] = true end
    end
    return set
end
-- test:csv-set:end


-- 物種 → 圖標素材。活鹿無物品圖（不可入包的動物只有屍體圖），物品風格用鹿屍圖；
-- 未知物種（其他 MOD 動物）→ 腳印備援。（統一視窗畫物種小圖經命名空間引用）
local ADOTS_ART = {
    -- icon＝UI 框架 rev 4 art 圖示 key（Core.Skin.iconTexture；缺框架／舊 rev 退 sym 原版符號）
    chicken = { icon = "chicken", sym = "media/ui/LootableMaps/map_chicken.png", item = "Item_Chicken_HenBrown" },
    cow     = { icon = "cow",     sym = "media/ui/LootableMaps/map_cow.png",     item = "Item_CowBrown_Calf" },
    pig     = { icon = "pig",     sym = "media/ui/LootableMaps/map_pig.png",     item = "Item_PigWhite_Piglet" },
    sheep   = { icon = "sheep",   sym = "media/ui/LootableMaps/map_sheep.png",   item = "Item_SheepSuffolk_Lamb" },
    deer    = { icon = "deer",    sym = "media/ui/LootableMaps/map_deer.png",    item = "Item_DeerFemale_Dead" },
    rabbit  = { icon = "rabbit",  sym = "media/ui/LootableMaps/map_rabbit.png",  item = "Item_Rabbit" },
    raccoon = { icon = "raccoon", sym = "media/ui/LootableMaps/map_raccoon.png", item = "Item_Raccoon" },
    rat     = { icon = "rodent",  sym = "media/ui/LootableMaps/map_rodent.png",  item = "Item_Rat" },
    mouse   = { icon = "rodent",  sym = "media/ui/LootableMaps/map_rodent.png",  item = "Item_Mouse" },
    turkey  = { icon = "turkey",  sym = "media/ui/LootableMaps/map_turkey.png",  item = "Item_TurkeyHen" },
}
local ADOTS_FALLBACK_SYM = "media/ui/LootableMaps/map_pawprint.png"

-- 第三方相容包可為既有 IsoAnimal group 加入物種篩選項，並選擇提供自己的符號／彩圖。
-- 本 API 只登記 UI/篩選資料與素材路徑：不接收 callback、不讀第三方私有狀態，也不接管其標記。
-- 同一 group 僅能由一個定義擁有；完全相同的重複註冊視為冪等成功。
-- test:animal-group-registry:start
function MinidoracatMiniMapAPI.registerAnimalGroup(ownerModId, group, labelKey, symbolPath, itemPath)
    local valid = type(ownerModId) == "string" and string.find(ownerModId, "%S") ~= nil
        and type(group) == "string" and string.find(group, "%S") ~= nil
        and type(labelKey) == "string" and string.find(labelKey, "%S") ~= nil
        and (symbolPath == nil or (type(symbolPath) == "string" and string.find(symbolPath, "%S") ~= nil))
        and (itemPath == nil or (type(itemPath) == "string" and string.find(itemPath, "%S") ~= nil))
        and group ~= "-" and group ~= "nil"
        and string.find(group, ",", 1, true) == nil
    if not valid then
        print("[MinidoracatMiniMap] registerAnimalGroup: bad arguments"
            .. " (need ownerModId, group, labelKey; art paths optional but not empty; group must not contain commas or reserved values)")
        return false
    end

    local expectedSymbol = symbolPath or ADOTS_FALLBACK_SYM

    for i = 1, #ADOTS_SPECIES_UI do
        local def = ADOTS_SPECIES_UI[i]
        for j = 1, #def.groups do
            if def.groups[j] == group then
                local art = ADOTS_ART[group]
                if def.owner == ownerModId and def.key == group and def.label == labelKey
                    and art and art.sym == expectedSymbol and art.item == itemPath then
                    return true
                end
                print("[MinidoracatMiniMap] registerAnimalGroup: group '" .. group
                    .. "' is already used by another species definition (from " .. ownerModId .. ")")
                return false
            end
        end
    end

    table.insert(ADOTS_SPECIES_UI, {
        key = group,
        label = labelKey,
        groups = { group },
        owner = ownerModId,
    })
    ADOTS_ART[group] = { sym = expectedSymbol, item = itemPath }
    return true
end
-- test:animal-group-registry:end

-- 材質快取：只快取成功——miss 交給引擎 nullTextures 負快取（Texture.java:479-480，
-- 同為 O(1) hash）；引擎把載入例外視為可重試、材質包重載也會清引擎快取，
-- 本地快取 false 會把暫時失敗變成整場永久消失
local adotsTexCache = {} -- [名稱] = Texture
local function adotsTexture(name) -- 統一視窗物種小圖亦用（經命名空間引用）
    if not name then return nil end
    local t = adotsTexCache[name]
    if t == nil then
        t = getTexture(name)
        if t then adotsTexCache[name] = t end
    end
    return t
end



--------------------------------------------------------------------------------
-- 框線共用工具（安全屋／地圖包範圍／zone 框線同用）：明確線段裁切＋畫邊。
-- 安全屋圖層本體（範圍框／圖標／名稱）已拆至 MinidoracatMiniMap_Safehouse.lua
-- （2026-09-03，主 chunk locvar 上限對策），主檔雙地圖 prerender 經 Core.drawSafehouses 呼叫。
--------------------------------------------------------------------------------
-- test:clipped-edge:start
local SH_EDGE_A = 0.85

-- Liang-Barsky 線段裁切到 [0,w]×[0,h]：明確裁切、不依賴 stencil 行為
-- （UIWorldMap 的 stencil 在 Lua prerender 前已 clear/repaint，時序不可靠）。
-- clipEdge 是模組級閉包＋共用上值，每幀多次呼叫零配置（單執行緒 UI 安全）。
local clip_t0, clip_t1
local function clipEdge(p, q)
    if p == 0 then return q >= 0 end
    local t = q / p
    if p < 0 then
        if t > clip_t1 then return false end
        if t > clip_t0 then clip_t0 = t end
    else
        if t < clip_t0 then return false end
        if t < clip_t1 then clip_t1 = t end
    end
    return true
end
local function clipSegment(x1, y1, x2, y2, w, h)
    local dx, dy = x2 - x1, y2 - y1
    clip_t0, clip_t1 = 0, 1
    if not (clipEdge(-dx, x1) and clipEdge(dx, w - x1)
        and clipEdge(-dy, y1) and clipEdge(dy, h - y1)) then
        return nil
    end
    return x1 + clip_t0 * dx, y1 + clip_t0 * dy, x1 + clip_t1 * dx, y1 + clip_t1 * dy
end

-- 畫一條裁切後的邊：drawLine＝ISUIElement.lua:1235（收元件相對座標——
-- Java 端 DrawLine 自加 absolute offset，UIElement.java:489-492；nil 材質＝純色線，
-- 引擎自用例 AnimalPathfind.java:105）
-- a 省略＝沿用 SH_EDGE_A（安全屋/地圖框既有呼叫皆傳 7 參，行為不變）；
-- zone 框線傳入 borderAlpha 走此可選第 8 參
local function drawClippedEdge(inner, x1, y1, x2, y2, r, g, b, a)
    local cx1, cy1, cx2, cy2 = clipSegment(x1, y1, x2, y2, inner.width, inner.height)
    if cx1 then
        inner:drawLine(nil, cx1, cy1, cx2, cy2, 1, a or SH_EDGE_A, r, g, b)
    end
end
-- test:clipped-edge:end

--------------------------------------------------------------------------------
-- MOD 地圖範圍框線＋名稱：對 manifest 裡「已啟用的地圖 MOD」依 bounds 畫框線（預設白），名稱畫在
-- 範圍最上方那個頂點的上方（整個名稱在視窗內才畫——拉遠總覽定位用；2026-11-02 設計稿
-- minimap-mapbounds-1102 作答：放中心會被資源點與導航的標籤蓋住）。畫不畫看「顯示在」兩格
-- （Core.LAYER_MAPS.mapBounds）與伺服器沙盒 AllowMapBounds（不在旁路白名單，管理員也一樣）。
-- 畫法同安全屋：四角 worldToUIX/Y 投影＋逐邊裁切畫線（等軸測下矩形成菱形）；
-- 名稱底墊同導航 label（drawRect 深底＋drawText，ISUIElement.lua:1191/1293）。
-- 只依賴 inner.mapAPI/.width/.height 與 ISUIElement 繪製方法——
-- 角落小地圖（ISMiniMapInner）與世界地圖（ISWorldMap，mapAPI 同為 getAPIv3，
-- ISWorldMap.lua:268）共用本函式。
--------------------------------------------------------------------------------
-- test:map-bounds:start
-- 框線顏色表：索引對應 MapBoundsColor 下拉順序。預設＝第 5 位白（綠和自己的安全屋、青和同陣營的安全屋
-- 同色，2026-11-02 設計稿作答）；選項缺席時 getComboIndex 回這裡傳的 5
local MAPB_COLORS = {
    { 0.3, 0.95, 0.4 },  -- 綠
    { 0.35, 0.8, 1.0 },  -- 青
    { 1.0, 0.85, 0.25 }, -- 黃
    { 0.8, 0.45, 1.0 },  -- 紫
    { 1.0, 1.0, 1.0 },   -- 白（預設）
}
-- 框線透明度倍率表：索引對應 MapBoundsAlpha 下拉順序（不透明／半透明／幾乎透明；後兩檔同小地圖
-- Opacity 的 CHROME_FACTORS）；乘在既有 alpha 上（框線基準 SH_EDGE_A、名稱底墊 0.6、名稱文字 0.95）
local MAPB_ALPHAS = { 1.0, 0.5, 0.15 }

local function drawMapBounds(inner)
    if #mapOverlays == 0 then return end
    if not Core.layerOn("mapBounds", inner == ISWorldMap_instance and "world" or "mini") then return end
    if sandboxGate("AllowMapBounds", true) == false then return end
    local c = MAPB_COLORS[getComboIndex("MapBoundsColor", 5)] or MAPB_COLORS[5]
    local af = MAPB_ALPHAS[getComboIndex("MapBoundsAlpha", 1)] or 1.0
    local mapAPI = inner.mapAPI
    local tz = Core.mapTextZoom()
    -- 不在畫面裡的地圖整筆跳過（投影、裁線、名稱都省；伺服器常掛幾十張地圖，畫面裡通常只有一兩張）。
    -- 多留 8 px：名稱畫在最上面那個頂點上方，頂點剛出下緣時名稱還在畫面裡
    local fr = Core.zoneFrame(inner)
    local pad = 8 / fr.scale
    for i = 1, #mapOverlays do
        local ov = mapOverlays[i]
        local x1, y1, x2, y2 = ov.bounds[1], ov.bounds[2], ov.bounds[3], ov.bounds[4]
        if x2 >= fr.vMinX - pad and x1 <= fr.vMaxX + pad and y2 >= fr.vMinY - pad and y1 <= fr.vMaxY + pad then
            local ux1, uy1 = mapAPI:worldToUIX(x1, y1), mapAPI:worldToUIY(x1, y1)
            local ux2, uy2 = mapAPI:worldToUIX(x2, y1), mapAPI:worldToUIY(x2, y1)
            local ux3, uy3 = mapAPI:worldToUIX(x2, y2), mapAPI:worldToUIY(x2, y2)
            local ux4, uy4 = mapAPI:worldToUIX(x1, y2), mapAPI:worldToUIY(x1, y2)
            drawClippedEdge(inner, ux1, uy1, ux2, uy2, c[1], c[2], c[3], SH_EDGE_A * af)
            drawClippedEdge(inner, ux2, uy2, ux3, uy3, c[1], c[2], c[3], SH_EDGE_A * af)
            drawClippedEdge(inner, ux3, uy3, ux4, uy4, c[1], c[2], c[3], SH_EDGE_A * af)
            drawClippedEdge(inner, ux4, uy4, ux1, uy1, c[1], c[2], c[3], SH_EDGE_A * af)
            -- 名稱：缺譯退 mod ID（慣例同齒輪面板 getTextOrNull(label) or id）；
            -- nameKey 為 nil 時不可傳入 getTextOrNull（Java 端 startsWith 會 NPE，
            -- Translator.java:324）。
            -- 名稱/寬/高首繪 memo 在 overlay 表（perf 稽核 MISC-1）：session 內不變，
            -- 原每 overlay 每幀付翻譯查找＋逐字形量測＋字高共 4 次跨界，且與可見性
            -- 無關；collectMapOverlays 重建 overlay 表即自然失效。
            -- （稽核另提投影仿射化：範圍框很大、遠角經仿射誤差隨距離放大，
            -- 裁線後窗內線段可能可見偏移——與 zone pass「僅投影近處」前提不同，不採）
            local name = ov._name
            if name == nil then
                name = (ov.nameKey and getTextOrNull(ov.nameKey)) or ov.mapMod or false
                ov._name = name
                if name then
                    local tm = getTextManager()
                    ov._tw = tm:MeasureStringX(UIFont.Small, name) -- 用例 ISFactionUI.lua:238
                    ov._th = tm:getFontHeight(UIFont.Small) -- 字高隨 UI 字型倍率變動，不可硬編碼
                end
            end
            if name then
                local tw = ov._tw * tz
                local th = ov._th * tz
                -- 錨點＝畫面最上方的頂點（等軸測＝菱形的上角；俯視時上緣兩角同高，取兩角中點）
                local top = math.min(uy1, uy2, uy3, uy4)
                local sx, n = 0, 0
                if uy1 - top < 1 then sx, n = sx + ux1, n + 1 end
                if uy2 - top < 1 then sx, n = sx + ux2, n + 1 end
                if uy3 - top < 1 then sx, n = sx + ux3, n + 1 end
                if uy4 - top < 1 then sx, n = sx + ux4, n + 1 end
                local cx = sx / n - tw / 2
                local cy = top - th - 4
                if cx >= 2 and cy >= 2 and cx + tw <= inner.width - 2 and cy + th <= inner.height - 2 then
                    inner:drawRect(cx - 3, cy - 1, tw + 6, th + 2, 0.6 * af, 0, 0, 0)
                    Core.drawMapText(inner, name, cx, cy, 1, 1, 1, 0.95 * af, UIFont.Small, tz)
                end
            end
        end
    end
end
-- test:map-bounds:end

--------------------------------------------------------------------------------
-- Zone 圖層繪製（fill/lines/icons 三 pass＋ZC 候選快取）已拆至
-- MinidoracatMiniMap_Zones.lua（Kahlua 主 chunk locvar 上限對策，2026-09-03）。
-- 主檔只留呼叫入口（房子上色 _Tint.lua 的 tintUpdate 也走這裡）：模組檔載入序在本檔之後，呼叫時查 Core.*；
-- 模組缺席（載入失敗）時依 flagKey log-once 可診斷（同 _Dots 的 pcall(nil) 慣例），不炸 prerender。
-- Core 匿名閉包＝零主 chunk locvar。
--------------------------------------------------------------------------------
Core.drawZonePass = function(inner, pass, flagKey)
    local fn = Core[pass]
    if fn and Core.safeDrawZone then return Core.safeDrawZone(inner, fn, flagKey) end
    if not inner[flagKey] then
        inner[flagKey] = true
        log("map pass " .. tostring(pass) .. " unavailable (module missing)")
    end
end

-- 世界地圖（M）同步畫框線：wrap prerender（原版 prerender＝ISWorldMap.lua:363）。
-- 時序同小地圖側（ISMiniMapInner:prerender）：引擎地圖畫在底、Lua prerender 疊加
-- 於其上，子元件（按鈕列/圖例/符號面板）之後才畫、蓋在最上——框線不遮 UI 控件
--（掛 render 會畫在子元件之後、蓋住按鈕列）。
if ISWorldMap and ISWorldMap.prerender then
    local originalWorldMapPrerender = ISWorldMap.prerender
    function ISWorldMap:prerender()
        -- 幀號：zone 三 pass 同幀共用可視框等量（_Zones.lua zoneFrame）。原版 prerender 夾在
        -- fill 與 lines 之間，其後再遞增一次＝fill 與 lines/icons 各自看當下的視野，同改前
        self._minidoracatFrame = (self._minidoracatFrame or 0) + 1
        -- 功能閘門 share 被擋：每幀壓掉引擎隊友圖層；放行後還原玩家期望值（_FeatureGate.lua，
        -- 世界地圖期望值追蹤原版選項面板勾選；缺檔＝不壓）
        if Core.gateRemotePlayers then Core.gateRemotePlayers(self, self.playerNum or 0, true) end
        -- 世界地圖選項面板的「地圖圖層」（WMLayers）取消＝本 wrap 的圖層加繪整段不畫（資源點、停車場、
        -- 自訂區域、安全屋、殭屍／動物／載具圖標、擴充圖層）；各層自己的「顯示在」格不動。chunk 格線與
        -- MOD 地圖邊界屬底圖、家／收藏與導航在外層 _WorldMapNav，都不受它影響
        local layers = getBoolOption("WMLayers", true)
        -- 去過的房子整棟上色（_Tint.lua）：樣式層由引擎畫，這裡只決定要不要重排；「地圖圖層」關掉時由它自己收走
        Core.drawZonePass(self, "tintUpdate", "_minidoracatTintErrLogged")
        Core.drawZonePass(self, "trimWorldMap", "_minidoracatTrimErrLogged")
        -- Zone 填色置於 wrap 最前端＝最底層：Java 地圖本體早在 Lua prerender 前畫完
        -- （UIWorldMap.java:152→317），置頂即壓在 base map 之上、動物圖標與框線之下
        if layers then Core.drawZonePass(self, "drawZoneFill", "_minidoracatWMZoneFillErrLogged") end
        -- chunk 格線（_ChunkGrid.lua，預設關）：zone 填色之上、其餘加繪之下；錯誤 log-once
        local cgOk, cgErr = pcall(Core.drawChunkGrid, self)
        if not cgOk and not self._minidoracatWMChunkGridErrLogged then
            self._minidoracatWMChunkGridErrLogged = true
            log("world map chunk grid draw failed: " .. tostring(cgErr))
        end
        if layers then
            -- 安全屋圖層（_Safehouse.lua，同小地圖：格線之上、其餘加繪之下；在原版 prerender 之前畫，
            -- 註記編輯預覽才不被框線蓋住）；模組缺席 pcall(nil) 回 false，同走 log-once
            local shOk, shErr = pcall(Core.drawSafehouses, self)
            if not shOk and not self._minidoracatWMSafehouseErrLogged then
                self._minidoracatWMSafehouseErrLogged = true
                log("world map safehouse layer draw failed: " .. tostring(shErr))
            end
            -- 世界地圖圖標：「顯示在」的世界地圖格（WM* 鍵，Core.LAYER_MAPS），
            -- 風格/顏色/篩選與小地圖共用。客戶端只知道已載入區域的個體，
            -- 拉遠不會鋪滿全圖——圖標天然只出現在玩家周邊。
            -- 畫在 original prerender「之前」：引擎地圖本體在 Java 層早已畫完
            -- （UIWorldMap.java:152→317 才進 Lua prerender），而 original 內含
            -- 註記編輯預覽（ISWorldMapSymbols.lua:1459）——先畫圖標，預覽才不被反蓋。
            -- 持久繪製錯誤首次記 log（同小地圖動物繪製的 log-once 策略）。
            -- 點雲本體在 _Dots.lua（主 chunk locvar 上限拆檔），Core.* 動態查：
            -- 模組缺席（載入失敗）時 pcall(nil) 回 false，照走 log-once 可診斷
            local adOk, adErr = pcall(Core.drawAnimalDots, self, "WMAnimalWild", "WMAnimalLivestock", "WMVehicleDots", "world")
            if not adOk and not self._minidoracatWMADotsErrLogged then
                self._minidoracatWMADotsErrLogged = true
                log("world map animal icons draw failed: " .. tostring(adErr))
            end
            local zdOk, zdErr = pcall(Core.drawZombieDotsOn, self, "WMZombieDots", "world")
            if not zdOk and not self._minidoracatWMZDotsErrLogged then
                self._minidoracatWMZDotsErrLogged = true
                log("world map zombie dots draw failed: " .. tostring(zdErr))
            end
        end
        originalWorldMapPrerender(self)
        self._minidoracatFrame = self._minidoracatFrame + 1
        pcall(drawMapBounds, self)
        if not layers then return end
        Core.drawZonePass(self, "drawZoneLines", "_minidoracatWMZoneLineErrLogged") -- 與 MapBounds 同層
        Core.drawZonePass(self, "drawZoneIcons", "_minidoracatWMZoneIconErrLogged") -- POI 圖標，同層
        -- addon marker（_Markers.lua）：壓在 zone 圖標與本 wrap 開頭的載具／動物／殭屍點之上，
        -- 座標列／導航在外層 _WorldMapNav wrap（之後才畫、蓋在 marker 上）
        local mkOk, mkErr = pcall(Core.drawMarkers, self, "world")
        if not mkOk and not self._minidoracatWMMarkerErrLogged then
            self._minidoracatWMMarkerErrLogged = true
            log("world map markers draw failed: " .. tostring(mkErr))
        end
    end
end

-- 世界地圖按鈕列加三顆鈕：「MiniMap 圖層」切換、放大鏡搜尋、「爪印」＝開統一設定視窗（實測回饋：玩家在
-- 世界地圖上找不到圖標開關與搜尋——入口必須在人所在的表面）。原版按鈕鏈狀排列後 shrinkWrap
-- 右貼齊（ISWorldMap.lua:299-356），事後插入須重算：新鈕接在 forget(?) 之後、
-- 關閉鈕前，closeBtn 右移、面板重新縮包＋右貼齊
if ISWorldMap and ISWorldMap.createChildren then
    local originalWMCreateChildren = ISWorldMap.createChildren
    function ISWorldMap:createChildren()
        originalWMCreateChildren(self)
        -- pcall 邊界：這段是對原版排版的事後手術（依賴 closeBtn/buttonPanel 欄位與
        -- shrinkWrap 行為），例外若外洩會沿 createChildren→ISWorldMap:new 炸掉整張
        -- 世界地圖——失敗只該損失爪印鈕（小地圖齒輪仍是入口）
        local ok, err = pcall(function()
            if self._minidoracatWMBtn then return end -- 冪等：重跑不重複插鈕
            -- Core.toggleSettingsWindow＝Settings 模組檔提供；缺席（模組缺失）就不插鈕
            if not (modOptions and Core.toggleSettingsWindow and self.buttonPanel and self.closeBtn) then return end
            local btnSize = self.closeBtn.height
            -- 本 MOD 的兩顆鈕用自己的彩色卡通圖示（media/ui/minimap_wm_*.png，80×80，Codex 生成；2026-10-18 使用者要求
            -- 比原版圖示顯眼）：畫成按鈕的 5/6（48px 鈕＝40px），80→40 剛好 2:1 縮小不糊
            local iconPx = math.floor(btnSize * 5 / 6)
            -- 「MiniMap」鈕：開本 MOD 的世界地圖面板（_WorldPanel.lua：圖片化地圖、地圖圖層與各圖層的世界地圖那格）。
            -- 獨立成鈕、不往原版齒輪面板加勾選（2026-10-18 使用者裁定：debug 與多人管理員在那裡看到全部原版選項，已經很長）
            -- 分組（2026-12-12 稿 wmpanel/a）：本 MOD 的鈕和原版鈕之間多一段間距＋1px 豎線，組上方小字「MiniMap」
            local groupGap = 12
            local layersBtn = ISButton:new(self.closeBtn.x + groupGap, 0, btnSize, btnSize, "", self,
                function(target, button)
                    if Core.toggleWorldPanel then Core.toggleWorldPanel(target, button) end
                end)
            layersBtn:initialise()
            local texLayers = getTexture("media/ui/minimap_wm_layers.png")
            if texLayers then
                layersBtn:setImage(texLayers)
                layersBtn:forceImageSize(iconPx, iconPx)
            else
                layersBtn:setTitle("L") -- 缺圖：同原版 C／S／P 單字母鈕
            end
            layersBtn.tooltip = getText("UI_MinidoracatMiniMap_WMPanelBtn")
            self.buttonPanel:addChild(layersBtn)
            -- 放大鏡搜尋鈕（實測回饋：大地圖找不到搜尋入口——右鍵選單之外補按鈕）
            local searchBtn = ISButton:new(layersBtn:getRight() + 10, 0, btnSize, btnSize, "", self,
                function(target)
                    if Core.toggleSearchWindow then
                        Core.toggleSearchWindow(target.playerNum or 0)
                    end
                end)
            searchBtn:initialise()
            local texSearch = getTexture("media/ui/Search_Icon_On.png")
            if texSearch then
                searchBtn:setImage(texSearch)
                searchBtn:forceImageSize(math.floor(btnSize * 0.6), math.floor(btnSize * 0.6))
            else
                searchBtn:setTitle(getText("UI_MinidoracatMiniMap_BtnSearchLabel"))
            end
            searchBtn.tooltip = getText("UI_MinidoracatMiniMap_BtnSearch")
            self.buttonPanel:addChild(searchBtn)
            -- 道路鈕（2026-10-25 設計稿 minimap-roads-entry-1025 主張 1：自訂道路藏在搜尋視窗第 4 分頁、入口都沒寫道路）：
            -- 打開搜尋視窗的「道路」分頁；已經停在道路分頁時再按就關窗（同放大鏡）。圖示沿用設定視窗分類的 32×32 白色
            -- 道路圖示，照原尺寸畫（48px 鈕的 iconPx 是 40，放大會糊）
            local roadBtn = ISButton:new(searchBtn:getRight() + 10, 0, btnSize, btnSize, "", self,
                function(target)
                    if Core.toggleSearchWindow then
                        Core.toggleSearchWindow(target.playerNum or 0, "roads", true)
                    end
                end)
            roadBtn:initialise()
            local texRoad = getTexture("media/ui/minimap_road.png")
            if texRoad then
                roadBtn:setImage(texRoad)
                roadBtn:forceImageSize(math.min(32, iconPx), math.min(32, iconPx))
            else
                roadBtn:setTitle("R")
            end
            roadBtn.tooltip = getText("UI_MinidoracatMiniMap_WMRoadBtn")
            self.buttonPanel:addChild(roadBtn)
            -- 筆鈕（2026-11-08 設計稿 minimap-draw-1108）：開或關手繪工具（_SketchTool.lua）。借原版物品「筆」的圖示
            -- （原版也借物品圖示當按鈕，ISWorldMap.lua:343 的 Item_Flier），不用新美術
            local penBtn = ISButton:new(roadBtn:getRight() + 10, 0, btnSize, btnSize, "", self,
                function(target)
                    if Core.sketchToolStart then Core.sketchToolStart(target.playerNum or 0) end
                end)
            penBtn:initialise()
            local texPen = getTexture("Item_Pen")
            if texPen then
                penBtn:setImage(texPen)
                penBtn:forceImageSize(math.min(32, iconPx), math.min(32, iconPx))
            else
                penBtn:setTitle("P")
            end
            penBtn.tooltip = getText("UI_MinidoracatMiniMap_WMSketchBtn")
            self.buttonPanel:addChild(penBtn)
            local btn = ISButton:new(penBtn:getRight() + 10, 0, btnSize, btnSize, "", self,
                function(target) Core.toggleSettingsWindow(target) end)
            btn:initialise()
            local paw = getTexture("media/ui/minimap_wm_paw.png") -- 白貓肉球
            if paw then
                btn:setImage(paw) -- setImage/forceImageSize 用法同原版 optionBtn（:309-310）
                btn:forceImageSize(iconPx, iconPx)
            else
                btn:setTitle("i")
            end
            btn.tooltip = getText("UI_MinidoracatMiniMap_BtnSettings")
            self.buttonPanel:addChild(btn)
            self.closeBtn:setX(btn:getRight() + 10) -- 10＝UI_BORDER_SPACING（ISWorldMap.lua:8，原版按鈕間距 :314/:351 用它）
            self.buttonPanel:shrinkWrap(0, 0, nil)
            self.buttonPanel:setX(self.width - 10 - self.buttonPanel.width)
            self._minidoracatWMBtn = btn
            self._minidoracatWMSearchBtn = searchBtn
            self._minidoracatWMRoadBtn = roadBtn
            self._minidoracatWMPenBtn = penBtn
            self._minidoracatWMPanelBtn = layersBtn
            -- 豎線與組標籤畫在按鈕列這個實例的 prerender（不動類別；子元件之下、按鈕不蓋到）。位置每幀讀 layersBtn.x：
            -- 別的 MOD 之後再插鈕也跟著走。標籤畫在列的上方（負 y），列高不變；底部置中的座標膠囊讀
            -- _minidoracatLabelH 多讓這一段（_Nav.lua drawPlayerCoords）
            local panel = self.buttonPanel
            local groupLabel = getText("UI_MinidoracatMiniMap_HudWmGroup")
            local labelH = getTextManager():getFontHeight(UIFont.Small) + 2
            panel._minidoracatLabelH = labelH
            local sepX = math.floor((10 + groupGap) / 2) -- 10＝原版鈕間距 UI_BORDER_SPACING
            local basePrerender = panel.prerender
            panel.prerender = function(p)
                basePrerender(p)
                local lx = layersBtn.x
                p:drawRect(lx - sepX, 4, 1, p.height - 8, 0.7, 0.45, 0.45, 0.45)
                p:drawText(groupLabel, lx, -labelH, 0.7, 0.7, 0.7, 1, UIFont.Small)
            end
            -- 手把：原版按鈕列只有一列，手把在 joypadButtonsY[1] 裡左右移（ISWorldMap.lua:358
            -- insertNewListOfButtons；方向鍵找鄰居看 allJoypadButtons，ISPanelJoypad.lua:613）。
            -- 五顆插在關閉鈕前面＝和畫面上的順序一致
            local row = self.buttonPanel.joypadButtonsY and self.buttonPanel.joypadButtonsY[1]
            if row then
                for i = 1, #row do
                    if row[i] == self.closeBtn then
                        table.insert(row, i, btn)
                        table.insert(row, i, penBtn)
                        table.insert(row, i, roadBtn)
                        table.insert(row, i, searchBtn)
                        table.insert(row, i, layersBtn)
                        break
                    end
                end
                local all = self.buttonPanel.allJoypadButtons
                if all then
                    all[#all + 1] = layersBtn
                    all[#all + 1] = searchBtn
                    all[#all + 1] = roadBtn
                    all[#all + 1] = penBtn
                    all[#all + 1] = btn
                end
            end
        end)
        if not ok then
            log("world map paw button install failed: " .. tostring(err))
        end
    end
end

-- 世界地圖（M）選項面板的「其他玩家標記」：原版 onTickBox 只改這張地圖的記憶體值
-- （ISWorldMap.lua:14-20）。回寫 ModOptions 並同步小地圖，下次登入照存的值套用
-- test:remote-symbols-wm:start
if WorldMapOptions and WorldMapOptions.onTickBox then
    local originalWMOptTick = WorldMapOptions.onTickBox
    function WorldMapOptions:onTickBox(index, selected, option)
        originalWMOptTick(self, index, selected, option)
        if not (option and option.getName and option:getName() == "RemoteSymbols") then return end
        Core.syncRemoteSymbols(selected)
        local opt = modOptions and modOptions:getOption("RemoteSymbols")
        if opt then
            opt:setValue(selected)
            PZAPI.ModOptions:save()
        end
    end
end
-- test:remote-symbols-wm:end

--------------------------------------------------------------------------------
-- 導航顯示／選單／分享在 _Nav.lua；行程與非繪製到站更新在 _Itinerary.lua。
-- 本檔只接繪製與 UI 重建，不持有另一份導航目標。
--------------------------------------------------------------------------------

-- test:heat-void:start
-- 殭屍熱度（引擎 ZombieIntensity）只能畫在有地圖資料（lotheader）的格子上。引擎 renderZombieIntensity
-- 對 getCellData 回來的 metaCell 直接讀 info（WorldMapRenderer.java:1885）；B42 metaGrid 含程序生成區
-- （[-250,250] 格，IsoMetaGrid.java:1453-1456），zone 會替沒有 lotheader 的格子建 info＝nil 的 metaCell
-- （:126-131、:858）。畫到那格就 NPE，Drawer 接住例外卻跳過 GL 狀態還原（WorldMapRenderer.java:2259-2260
-- restoreVbos），下一筆 UI 繪製在顯示卡驅動裡存取違規，遊戲直接閃退（2026-10-28 Workshop 回報：
-- Railroader RV 把玩家傳到 (20050,2050)；E2E void-teleport-sp 重現）。
-- 回 true＝這一幀不能開熱度：拉遠到引擎改畫整張世界（1/worldScale > 100，:2350-2358），或視野外接框
-- （含引擎以 mult 格塊點陣化的外擴，:2366-2388）有任一格沒有 lotheader。
-- 連續 4 幀安全才回 false：Drawer.init 只快照視野（:805-820），熱度開關在 render thread 畫的當下才讀
-- （:2222），前幾幀排的 Drawer 可能還沒畫（SpriteRenderer 有 populating／ready／rendering 三格）。
-- 中間有一幀沒檢查（熱度關著）就重新數。lotheader 整場不變：逐格快取，外接框沒變就沿用上次結果。
function Core.heatViewUnsafe(inner)
    local unsafe = true
    if inner.mapAPI:getWorldScale() > 0.0105 then
        local minX, maxX, minY, maxY = visibleWorldAABB(inner)
        local cx1, cx2 = math.floor(minX / 256), math.floor(maxX / 256)
        local cy1, cy2 = math.floor(minY / 256), math.floor(maxY / 256)
        local m = 1
        while (cx2 - cx1 + 1) * (cy2 - cy1 + 1) > 80 * m * m do m = m + 1 end
        cx1, cx2, cy1, cy2 = cx1 - m, cx2 + m, cy1 - m, cy2 + m
        local r = inner._minidoracatHeatRange
        if r and r[1] == cx1 and r[2] == cx2 and r[3] == cy1 and r[4] == cy2 then
            unsafe = r[5]
        else
            local lots = Core.lotCells
            unsafe = false
            for cy = cy1, cy2 do
                for cx = cx1, cx2 do
                    local k = cy * 8192 + cx
                    local has = lots[k]
                    if has == nil then
                        has = IsoLot.getHeader(cx, cy) ~= nil -- IsoLot.java:194（LuaManager.java:2183 exposed）
                        lots[k] = has
                    end
                    if not has then unsafe = true; break end
                end
                if unsafe then break end
            end
            inner._minidoracatHeatRange = { cx1, cx2, cy1, cy2, unsafe }
        end
    end
    local frame = inner._minidoracatFrame or 0
    local safe = 0
    if not unsafe then
        safe = inner._minidoracatHeatAt == frame - 1 and (inner._minidoracatHeatSafe or 0) + 1 or 1
    end
    inner._minidoracatHeatAt = frame
    inner._minidoracatHeatSafe = safe
    return safe < 4
end
Core.lotCells = {}
-- test:heat-void:end

-- 世界地圖蓋住這張小地圖：同一位玩家的世界地圖開著（分割畫面以 playerNum 比，ISWorldMap.ShowWorldMap:1510 設）、
-- 在 UI 清單裡排在小地圖後面（後畫的在上層，UIManager.java:310-321），而且框住整張小地圖（原版全螢幕，
-- ISWorldMap.lua:1505-1506 INSET=0）。世界地圖開著時才用快捷鍵或圓盤選單打開的小地圖排在後面、畫在上層，不算；
-- 第三方 MOD 把世界地圖改成非全螢幕視窗也不算
-- test:minimap-covered:start
function Core.miniMapCovered(inner)
    local wm = ISWorldMap_instance
    if not (wm and wm:isVisible() and wm.playerNum == (inner.playerNum or 0)) then return false end
    local outer, ui = inner.parent, UIManager.getUI()
    local io = outer and outer.javaObject and ui:indexOf(outer.javaObject) or -1
    if io < 0 or ui:indexOf(wm.javaObject) <= io then return false end
    local x, y, wx, wy = inner:getAbsoluteX(), inner:getAbsoluteY(), wm:getX(), wm:getY()
    return wx <= x and wy <= y and wx + wm:getWidth() >= x + inner.width and wy + wm:getHeight() >= y + inner.height
end
-- 被蓋住時整張小地圖不畫（外框的 prerender 每幀呼叫，在地圖本體畫之前）：地圖本體是引擎畫的，只在 Lua 早退省不到。
-- 只藏 inner，外框照常跑，所以關掉世界地圖的同一幀就回來；只還原自己藏的。
-- 藏著的時候 ISMiniMapInner:prerender 不會跑：殭屍熱度要每幀確認安全（Core.heatViewUnsafe），所以先關掉，
-- 回來後由那裡重新確認過才打開；標題列座標看 _minidoracatNavBarH，清掉就不排字
function Core.hideCoveredMap(inner)
    local covered = Core.miniMapCovered(inner)
    if covered and inner:isVisible() then
        if inner.mapAPI:getBoolean("ZombieIntensity") then
            inner.mapAPI:setBoolean("ZombieIntensity", false)
            inner._minidoracatZISuppressed = true
        end
        inner._minidoracatHeatAt, inner._minidoracatNavBarH = nil, nil
        inner._minidoracatCovered = true
        inner:setVisible(false)
    elseif inner._minidoracatCovered and not covered then
        inner._minidoracatCovered = nil
        inner:setVisible(true)
    end
end
-- test:minimap-covered:end

if ISMiniMapInner and ISMiniMapInner.prerender then
    local originalInnerPrerender = ISMiniMapInner.prerender
    function ISMiniMapInner:prerender()
        if self._minidoracatClusters then Core.restoreRemoteClusters() end
        originalInnerPrerender(self)
        -- 幀號：zone 三 pass 同幀共用可視框等量（_Zones.lua zoneFrame）；本 wrap 內其餘加繪都不動視野
        self._minidoracatFrame = (self._minidoracatFrame or 0) + 1
        self._minidoracatNavBarH = nil -- 幀頭清掉、HUD 段才填值：無訊號早退時維持 nil，標題列就不畫座標（_Nav.lua titleCoordsX）
        local pn = self.playerNum or 0
        local fa = Core.featureAllowed -- 功能閘門（_FeatureGate.lua）；缺檔＝放行
        -- 沙盒禁用殭屍熱度時每幀壓回；重新允許時恢復（雙向即時）。
        -- 以實例旗標記住「是本閘門壓過」才恢復；恢復值讀 ModOptions——面板勾選
        -- 已回寫 ModOptions（見齒輪面板 onTickBox wrap），它即單一真相，
        -- 壓制期間玩家改勾選也會在重新允許時恢復成玩家要的值。
        -- 無 PZAPI（面板不回寫）時維持舊行為：恢復為開。功能閘門 zombie 被擋同樣壓回
        -- （熱度跟偵測一起閘）。視野碰到沒有地圖資料的格子也壓回（Core.heatViewUnsafe：
        -- 引擎畫到那種格子會讓遊戲閃退），熱度開著或被壓著時才檢查。
        local ziOn = self.mapAPI:getBoolean("ZombieIntensity")
        if sandboxGate("AllowZombieIntensity", true, pn) == false
            or (fa and not fa(pn, "zombie", "mini"))
            or ((ziOn or self._minidoracatZISuppressed) and Core.heatViewUnsafe(self)) then
            if ziOn then
                self._minidoracatZISuppressed = true
                self.mapAPI:setBoolean("ZombieIntensity", false)
            end
        elseif self._minidoracatZISuppressed then
            self._minidoracatZISuppressed = nil
            self.mapAPI:setBoolean("ZombieIntensity",
                modOptions == nil or getBoolOption("ZombieIntensity", false))
        end
        if fa then
            -- share 被擋：隊友圖標每幀壓回（同熱度做法）；恢復值讀 ModOptions（同 applyToggleOptions）
            Core.gateRemotePlayers(self, pn, false)
            -- minimap 被擋（開著時錶失效）：保留視窗、蓋掉底圖畫「無訊號」，不畫任何疊加層；
            -- 街名順手關掉省每幀排版（恢復後下方縮放閘門會依選項重設）
            local mmOk, mmReason = fa(pn, "minimap", "mini")
            if not mmOk then
                if self.mapAPI:getBoolean("ShowStreetNames") then
                    self.mapAPI:setBoolean("ShowStreetNames", false)
                end
                Core.drawNoSignal(self, mmReason)
                return
            end
        end
        -- 街名（ShowStreetNames 唯一寫入點；資料已於 InitPlayer wrapper 補載）：42.21 起每幀重排、
        -- 每字元兩次 Translator.getText（StreetRenderData.java:45-73、WorldMapStreet.java:729-730）。
        -- E2E 389x380：zoom 16-20 每幀 0.2-2.2 ms 且可讀；15 以下 1.6-4.3 ms、標籤擠成一團被圖標蓋住，
        -- 不畫，其餘依選項；值改變才 set，下一幀生效（本 prerender 在地圖本體之後跑，UIWorldMap.java:189/327）。
        local streetNames = self.mapAPI:getZoomF() >= 16 and getBoolOption("StreetNames", true)
        if self.mapAPI:getBoolean("ShowStreetNames") ~= streetNames then
            self.mapAPI:setBoolean("ShowStreetNames", streetNames)
        end
        -- 去過的房子整棟上色（_Tint.lua）：樣式層由引擎畫，這裡只決定要不要重排；先於區塊，有狀態的資源點不蓋類別色
        Core.drawZonePass(self, "tintUpdate", "_minidoracatTintErrLogged")
        -- Zone 填色＝mod 加繪最底層（base map 之上，安全屋/框線之下）
        Core.drawZonePass(self, "drawZoneFill", "_minidoracatZoneFillErrLogged")
        -- chunk 格線（_ChunkGrid.lua，預設關）：zone 填色之上、安全屋與其餘加繪之下；錯誤 log-once
        local cgOk, cgErr = pcall(Core.drawChunkGrid, self)
        if not cgOk and not self._minidoracatChunkGridErrLogged then
            self._minidoracatChunkGridErrLogged = true
            log("chunk grid draw failed: " .. tostring(cgErr))
        end
        -- 安全屋圖層（_Safehouse.lua）：pcall 防清單併發增刪（同殭屍取樣的防禦策略）；
        -- 模組缺席 pcall(nil) 回 false，同走 log-once 可診斷
        local shOk, shErr = pcall(Core.drawSafehouses, self)
        if not shOk and not self._minidoracatSafehouseErrLogged then
            self._minidoracatSafehouseErrLogged = true
            log("safehouse layer draw failed: " .. tostring(shErr))
        end
        pcall(drawMapBounds, self)
        Core.drawZonePass(self, "drawZoneLines", "_minidoracatZoneLineErrLogged") -- 與 MapBounds 同層
        Core.drawZonePass(self, "drawZoneIcons", "_minidoracatZoneIconErrLogged") -- POI 圖標，同層
        -- 動物圖標（畫在殭屍點位之下：殭屍小點蓋大圖標可辨）。持久錯誤首次記 log
        -- 免全靜默（API 漂移/第三方動物資料異常可診斷；既有三個 pcall 沿舊慣例不動）
        local adOk, adErr = pcall(Core.drawAnimalDots, self, "AnimalWild", "AnimalLivestock", "VehicleDots", "mini")
        if not adOk and not self._minidoracatADotsErrLogged then
            self._minidoracatADotsErrLogged = true
            log("animal icons draw failed: " .. tostring(adErr))
        end
        -- 自由查看「已離開跟隨」提示（導航軟體回中提示的同款模式）：拖離後地圖
        -- 底部浮出琥珀色膠囊＋定位圖示同步高亮——點地圖本就會回中（onMouseUp
        -- 清旗標），這裡只補視覺提醒，回中即消失（實測回饋：玩家不知道為何地圖不跟人）
        -- 底部目標資訊條（_Nav.lua Core.navBarH／drawNavBar）：條高在任何底部加繪之前算一次，
        -- 自由查看提示、座標膠囊、導航旗標與箭頭都讀這一欄讓位；標題列座標也靠它知道 inner 這一幀有走到這裡
        local barOk, barH = pcall(Core.navBarH, self, nil)
        self._minidoracatNavBarH = barOk and barH or 0
        self._minidoracatCleanRight = nil
        local flOn = self._minidoracatFreelook and getBoolOption("FreeLook", true)
        if flOn then
            local hint = getText("UI_MinidoracatMiniMap_FreelookHint")
            local tm = getTextManager()
            local tz = Core.mapTextZoom()
            local hw = tm:MeasureStringX(UIFont.Small, hint) * tz
            local fh = tm:getFontHeight(UIFont.Small) * tz
            -- 迷你尺寸放不下整句（會畫出小地圖外）：膠囊縮成一顆定位圖示、放左上角，缺框架退回「C」；
            -- 座標列留在底線不上移（_Nav.lua drawPlayerCoords 讀這一欄），不然兩個膠囊佔掉半張地圖
            local icon = hw + 16 > self.width
            self._minidoracatFreelookIcon = icon
            if icon then
                hint = nil
                hw = math.floor(fh)
            end
            local hx = icon and 12 or math.floor((self.width - hw) / 2)
            local hy = icon and 7 or self.height - fh - 10 - self._minidoracatNavBarH
            hy = hy - hy % 1 -- 純 Lua floor（值恆正）：縮放後字高可為小數，點陣字落在整數列才不糊
            self:drawRect(hx - 8, hy - 3, hw + 16, fh + 6, 0.72, 0, 0, 0)
            if hint then
                Core.drawMapText(self, hint, hx, hy, 1, 0.85, 0.4, 1, UIFont.Small, tz)
            elseif not (Core.Skin and Core.Skin.icon
                    and Core.Skin.icon(self, "locate", hx, hy, hw, Core.Skin.COLORS.ACCENT_AMBER)) then
                Core.drawMapText(self, "C", hx, hy, 1, 0.85, 0.4, 1, UIFont.Small, tz)
            end
        end
        -- 定位鈕被收進「更多」時，琥珀邊框改亮「更多」（relayoutBottomButtons 決定）
        local cBtn = self.parent and self.parent._minidoracatFreelookBtn
        if cBtn then -- 定位 icon 琥珀高亮＝次要提示；還原值同皮膚化基準（skinBtn
            -- 0.55 a0.35，見 installMinidoracatButtons）；琥珀時 a 拉滿保持醒目
            cBtn.borderColor.r = flOn and 1 or 0.55
            cBtn.borderColor.g = flOn and 0.85 or 0.55
            cBtn.borderColor.b = flOn and 0.4 or 0.55
            cBtn.borderColor.a = flOn and 1 or 0.35
        end
        if Core.drawZombieDotsOn then -- 繪製本體在 _Dots.lua（世界地圖用 WMZombieDots）
            Core.drawZombieDotsOn(self, "ZombieDots", "mini")
        end
        -- addon marker（_Markers.lua）壓在自有載具／動物／殭屍點之上（綁定車須蓋過同位置
        -- 方向盤點），座標列／導航之下（同世界地圖：點雲在主檔 wrap、座標／導航在外層 _WorldMapNav）
        local mkOk, mkErr = pcall(Core.drawMarkers, self, "mini")
        if not mkOk and not self._minidoracatMarkerErrLogged then
            self._minidoracatMarkerErrLogged = true
            log("markers draw failed: " .. tostring(mkErr))
        end
        if self._minidoracatClusters then
            local ok, err = pcall(Core.drawRemoteClusters, self)
            if not ok and not self._minidoracatClusterErrLogged then
                self._minidoracatClusterErrLogged = true
                log("remote cluster draw failed: " .. tostring(err))
            end
        end
        pcall(Core.drawPlayerCoords, self) -- 在導航目標之前畫（距離標籤蓋膠囊，見函式註解）
        pcall(Core.drawNavTargets, self)
        local hintOk, hintErr = pcall(Core.drawCleanHint, self, pn)
        if not hintOk and not self._minidoracatCleanErrLogged then
            self._minidoracatCleanErrLogged = true
            log("clean hint draw failed: " .. tostring(hintErr))
        end
        -- 自己的朝向箭頭：路線、家與收藏、載具圖標都可能落在玩家腳下，所以排在它們之後
        local pfOk, pfErr = pcall(Core.drawPlayerFacing, self)
        if not pfOk and not self._minidoracatFacingErrLogged then
            self._minidoracatFacingErrLogged = true
            log("player facing draw failed: " .. tostring(pfErr))
        end
        Core.drawZonePass(self, "drawIconTip", "_minidoracatIconTipErrLogged")
        -- 目標資訊條是不透明的外框區：蓋在全部地圖加繪之上，只在管理員檢視標記之下
        local nbOk, nbErr = pcall(Core.drawNavBar, self)
        if not nbOk and not self._minidoracatNavBarErrLogged then
            self._minidoracatNavBarErrLogged = true
            log("nav bar draw failed: " .. tostring(nbErr))
        end
        -- 管理員檢視標記畫在全部加繪之上（最後呼叫）：它是「你正在看旁路資料」
        -- 的提示，不得被點雲/圖標蓋掉；失敗 log-once 且下一幀重試
        local adminOk, adminErr = pcall(Core.drawAdminViewMarker, self)
        if not adminOk and not self._minidoracatAdminMarkErrLogged then
            self._minidoracatAdminMarkErrLogged = true
            log("admin view marker draw failed: " .. tostring(adminErr))
        end
    end
end

--------------------------------------------------------------------------------
-- 邊緣拖曳縮放、HUD 視覺微調（外框調色／括號／把手／outer prerender+render wrap）
-- 與自訂鍵位已拆至 MinidoracatMiniMap_Resize.lua（Kahlua 主 chunk locvar 上限對策，
-- 2026-09-03）。RESIZE_MIN 改為 Core.RESIZE_MIN（可變，InitPlayer 每次依字級重設為按鈕列 4 格寬）；debugWarn
-- 留本檔（_FloatIcon 載入期取別名）；本檔對縮放的三個入口皆呼叫時查 Core.*。
--------------------------------------------------------------------------------
-- ─── -debug 渲染管線狀態（正常遊玩零成本：非 debug 首行即返回） ───
-- PerformanceSettings.fboRenderChunk＝世界渲染走新 chunk-FBO 管線或舊版逐 tile 路徑。
-- 42.21 起只由可綁定的 ToggleOldRenderer 鍵（預設未綁）在 -debug 下切換
-- （IsoCell.checkToggleOldRendererKey）；42.20 的 HOME 寫死熱鍵與本 MOD 的 HOME 衝突
-- 警告條已隨之移除。fboRenderChunk 是 exposed class 的 public static 欄位，pcall 防移除。
-- 整組收單一 local table：主 chunk 貼 Kahlua 200 locvar 上限（實測炸過），省宣告
local debugWarn = {}
function debugWarn.readFbo() return PerformanceSettings.fboRenderChunk end

-- 目前渲染管線狀態（-debug 才回傳，非 debug nil）：浮動圖標 tooltip 顯示用
function debugWarn.renderMode()
    if not getDebug() then return nil end
    local okFbo, fbo = pcall(debugWarn.readFbo)
    if not okFbo then return nil end
    return getText("UI_MinidoracatMiniMap_RenderMode",
        getText(fbo and "UI_MinidoracatMiniMap_RenderMode_Fbo"
            or "UI_MinidoracatMiniMap_RenderMode_Legacy"))
end


-- 浮動開關圖標整節已拆至 MinidoracatMiniMap_FloatIcon.lua；
-- 一次性選項遷移（大小 combobox→滑條等）已拆至 MinidoracatMiniMap_Migrate.lua
-- （皆為 Kahlua locvar 上限對策；經檔尾匯出的命名空間取用主檔成員）。

-- 原版 bug 防呆：存檔缺 mods.txt（如測試時強關遊戲的頭幾秒）時
-- saveInfo.activeMods 為 nil，MainScreen.getMissingMods 沒 nil 防呆會讓
-- 「繼續遊戲」直接報錯（呼叫端 continueLatestSaveAux 1188 行本就預期 nil）。
if MainScreen and MainScreen.getMissingMods then
    local originalGetMissingMods = MainScreen.getMissingMods
    function MainScreen.getMissingMods(activeMods)
        if not activeMods then return {} end
        return originalGetMissingMods(activeMods)
    end
end

--------------------------------------------------------------------------------
-- 跨檔命名空間匯出（供 MinidoracatMiniMap_FloatIcon/_Migrate/_Settings.lua）：
-- 皆為本檔載入期一次性賦值的穩定引用，模組檔以 local 別名共享同一實例；
-- 跨檔函式呼叫一律發生在事件/呼叫時。版本檢查（ISWorldMap.initDataAndStyle
-- 缺失）早退時不會執行到這裡→ready 不設→模組檔整組停用，與拆分前
-- 「這些區段位於版本檢查之後」同義。
--------------------------------------------------------------------------------
Core.modOptions = modOptions -- 無 PZAPI（版本過舊）時為 nil，模組沿用原 nil 檢查
Core.getBoolOption = getBoolOption
Core.getComboIndex = getComboIndex
Core.getSliderValue = getSliderValue
Core.sandboxGate = sandboxGate
Core.sandboxDist = sandboxDist
Core.displayDist = displayDist
Core.livestockVisibilityMode = livestockVisibilityMode
Core.unifiedCsvSet = unifiedCsvSet
-- 管理員檢視（雙層政策的客戶端讀取面）：Policy 為 nil＝舊版共用檔／載入失敗，
-- 模組檔沿用「Core.policy 為 nil ⇒ 沒有管理員檢視」的 fail-closed 判斷
Core.policy = Policy
local zoneCatErrLogged = {} -- zoneExternalCategories 的 provider 失敗 log-once（依 owner）
-- 統一視窗「自訂區域」區塊用：收集外部 provider 當前 zone 的 distinct category
-- （排序穩定；無 category 的 zone 不列——類別是伺服器 zones.json 選配欄位）。
-- 視窗開啟時才呼叫，pcall 防外部 provider 拋錯（失敗依 owner log-once，
-- 不得靜默呈現成「沒有分類」——codex review）。
-- 可編碼過濾：類別是自由字串，含逗號或恰為 CSV sentinel（-/nil）者無法在
-- ZoneCategoryFilter 停用清單可逆表示——停用「a,b」會誤傷類別 a 與 b。判定
-- 用單鍵 round-trip（unifiedCsvSet(c)[c]），對 parser 語意零假設；不可編碼者
-- 不進清單＝永遠顯示、永不落 CSV（fail-visible）
-- test:zone-categories:start
Core.zoneExternalCategories = function()
    local seen, list = {}, {}
    for i = 1, #registeredZoneProviders do
        local p = registeredZoneProviders[i]
        if not p.internal then
            local ok, zones = pcall(p.fn)
            if not ok then
                if not zoneCatErrLogged[p.owner or "?"] then
                    zoneCatErrLogged[p.owner or "?"] = true
                    log("zone category scan failed (" .. tostring(p.owner) .. "): " .. tostring(zones))
                end
            elseif type(zones) == "table" then
                for zi = 1, #zones do
                    local z = zones[zi]
                    local c = z and z.category
                    if type(c) == "string" and c ~= "" and not seen[c]
                        and unifiedCsvSet(c)[c] == true then
                        seen[c] = true
                        -- 插入排序取代 table.sort（家規：Kahlua 禁用，見 verify_mod）；
                        -- 類別數極小（伺服器自訂、通常個位數），O(n²) 無妨
                        local pos = #list + 1
                        while pos > 1 and list[pos - 1] > c do
                            list[pos] = list[pos - 1]
                            pos = pos - 1
                        end
                        list[pos] = c
                    end
                end
            end
        end
    end
    return list
end
-- test:zone-categories:end
Core.ADOTS_COLOR_ITEMS = ADOTS_COLOR_ITEMS
Core.ADOTS_SPECIES_UI = ADOTS_SPECIES_UI
Core.ADOTS_VEHCAT_UI = ADOTS_VEHCAT_UI
Core.ADOTS_ART = ADOTS_ART
Core.adotsTexture = adotsTexture
Core.ADOTS_FALLBACK_SYM = ADOTS_FALLBACK_SYM -- _Dots.lua：未知物種腳印備援
Core.deriveAffine = deriveAffine -- _Dots.lua：仿射投影快取（zone/POI/點雲共用單一實作）
Core.registeredPacks = registeredPacks
Core.registeredZoneProviders = registeredZoneProviders
Core.hasExternalZoneProvider = hasExternalZoneProvider
Core.registeredZoneActions = registeredZoneActions
Core.debugWarn = debugWarn
Core.applyChromeOpacity = applyChromeOpacity -- _Ghost.lua 切換穿透時重套外框透明度
Core.resizeMax = resizeMax -- _Resize.lua：尺寸上限（玩家螢幕短邊 85%）
Core.clipSegment = clipSegment -- _NavRoute.lua：路線裁剪（共用零配置 Liang-Barsky 單一實作）
Core.drawClippedEdge = drawClippedEdge -- _Zones.lua／_Safehouse.lua：框線裁切畫線（共用 Liang-Barsky 單一實作）
Core.edgeAlpha = SH_EDGE_A -- _Safehouse.lua：地圖框線直畫（javaObject:DrawLine）用同一個 alpha
Core.getLoadedMapDirs = getLoadedMapDirs -- _NavRoute.lua：cell 勝出閘門的地圖優先序來源
Core.visibleWorldAABB = visibleWorldAABB -- _NavRoute.lua：路線繪製的世界視窗剔除（共用單一實作）
Core.copyCoordsText = copyCoordsText -- _WorldMapNav.lua：右鍵複製座標（共用剪貼簿＋琥珀回饋）
Core.carrierStreets = CARRIER_STREETS -- _StreetData.lua：已知翻譯載體的顯示窗口（兜底與目錄 loader 共用）
Core.ready = true -- 模組檔載入閘門：最後設定＝主檔完整走完才放行

-- MapAllKnown 只代表 known，不代表 visited；保留原版 HideUnvisited，讓原生 shader
-- 區分深霧／已知未到訪的薄霧／已到訪（唯一例外是玩家自己打開的 Core.revealSet，只限單人）。
-- SP 已在 WorldMapVisited.getInstance 載入時補 known。
-- MP 的 PlayerVisited 可晚到且整包覆寫，沒有 Lua 完成事件（RequestDataPacket.java:315-345）。
-- 不拿角落當完成哨兵：角落已知仍可能只收到局部探索。每 tick 輪轉 32 個 unit rows，
-- known-only OR 不改 visited；全知時不設 changed，也不重傳霧貼圖。
-- ponytail: 最壞需 ceil(世界高度 cells / 4) ticks 收斂；引擎提供接收事件後改為收完補一次。
-- test:map-known:start
do
    local nextKnownY
    local knownWarned = false

    local function repairMapKnown()
        -- 與 Policy 一樣讀 Java 權威值，不讓其他 MOD 改寫 SandboxVars 鏡像就揭露地圖。
        if not isClient() or getSandboxOptions():getOptionByName("Map.MapAllKnown"):getValue() ~= true then
            nextKnownY = nil
            return
        end
        local grid = getWorld():getMetaGrid()
        local minCX, minCY = grid:getMinX(), grid:getMinY()
        local maxCX, maxCY = grid:getMaxX(), grid:getMaxY()
        local visited = WorldMapVisited.getInstance()
        local minY, endY = minCY * 256, (maxCY + 1) * 256
        if not nextKnownY or nextKnownY < minY or nextKnownY >= endY then
            visited:setKnownInCells(minCX, minCY, maxCX, maxCY)
            nextKnownY = minY
            return
        end
        local minX, endX = minCX * 256, (maxCX + 1) * 256
        local bandEnd = math.min(nextKnownY + 1024, endY)
        -- isKnown(rect) 是 ANY-of：false 才證明整帶全未知，可一次修復、只上傳一次霧貼圖。
        -- true 不能當整帶已知，仍逐帶 OR；內縮 1 格抵銷 isKnown 自帶的 +/-1 halo。
        if not visited:isKnown(minX + 1, nextKnownY + 1, endX - 1, bandEnd - 1) then
            visited:setKnownInCells(minCX, minCY, maxCX, maxCY)
            nextKnownY = minY
        else
            visited:setKnownInSquares(minX, nextKnownY, endX, bandEnd)
            nextKnownY = bandEnd < endY and bandEnd or minY
        end
    end

    local function tickMapKnown()
        local ok, err = pcall(repairMapKnown)
        if not ok and not knownWarned then
            knownWarned = true
            log("map known repair failed: " .. tostring(err))
        end
    end

    local function stopMapKnown()
        Events.OnTickEvenPaused.Remove(tickMapKnown)
        nextKnownY = nil
        knownWarned = false
    end

    Events.OnGameStart.Add(function()
        stopMapKnown()
        if not isClient() then return end
        Events.OnTickEvenPaused.Add(tickMapKnown)
        tickMapKnown()
    end)
    Events.OnDisconnect.Add(stopMapKnown)
    Events.OnMainMenuEnter.Add(stopMapKnown)
end
-- test:map-known:end

log("loaded (hooks: ISWorldMap:initDataAndStyle + ISMiniMap.InitPlayer + button bar + gear panel + hotkey + mod options + zombie dots + edge zoom)")
