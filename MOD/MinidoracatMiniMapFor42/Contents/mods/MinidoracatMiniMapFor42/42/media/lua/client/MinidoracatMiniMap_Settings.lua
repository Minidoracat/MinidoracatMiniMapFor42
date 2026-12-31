-- MinidoracatMiniMap_Settings.lua
-- 本檔範圍：地圖顯示設定視窗——分類資料表、addon-conditional 選項、settingsApply 管線、
-- 篩選寫入、搜尋索引、重設、效果預覽、視窗（UI 框架 rev 17 元件）與生命週期，以及公開 API
-- registerSettingsSection（settingsApiVersion 6）。
-- 載入順序假設：PZ 依字母序載入同目錄 lua，'.'(0x2E) < '_'(0x5F) → 主檔必先載入並
-- 建好 MinidoracatMiniMapCore 命名空間；本檔載入期只讀取其「一次性賦值」的穩定引用
-- 並定義函式/掛事件，跨檔「函式呼叫」一律發生在事件/呼叫時。
-- 拆檔緣由：Kahlua 編譯器每個函式原型（含每檔主 chunk）locvar 上限 200
-- （LexState.new_localvar 固定陣列，超過＝整檔拒載）——新 helper 優先掛表，不再開頂層 local。
local Core = MinidoracatMiniMapCore
-- ready＝主檔完整走完（版本檢查通過）才為真：拆分前本節位於主檔版本檢查之後，
-- 版本不符時整節不存在——此閘門維持同義行為
if not (Core and Core.ready) then return end

-- 主檔共用成員（皆為主檔載入期一次性賦值的穩定引用；modOptions 無 PZAPI 時為 nil）。
-- 表引用共享同一實例：主檔 registerAnimalGroup/registerZoneAction 等對表的後續插入，
-- 本檔在呼叫時讀到的即最新內容
local modOptions = Core.modOptions
local getBoolOption = Core.getBoolOption
local getComboIndex = Core.getComboIndex
local getSliderValue = Core.getSliderValue
local sandboxGate = Core.sandboxGate
local sandboxDist = Core.sandboxDist
local livestockVisibilityMode = Core.livestockVisibilityMode
local unifiedCsvSet = Core.unifiedCsvSet
local ADOTS_ART = Core.ADOTS_ART
local ADOTS_SPECIES_UI = Core.ADOTS_SPECIES_UI
local ADOTS_VEHCAT_UI = Core.ADOTS_VEHCAT_UI
local ADOTS_COLOR_ITEMS = Core.ADOTS_COLOR_ITEMS
local registeredZoneActions = Core.registeredZoneActions
local registeredPacks = Core.registeredPacks
local registeredZoneProviders = Core.registeredZoneProviders
local hasExternalZoneProvider = Core.hasExternalZoneProvider
-- 管理員檢視政策 facade（shared/_Policy.lua，主檔載入期快照）。nil＝舊版共用檔
-- 或載入失敗：整組管理員檢視不存在（fail-closed），既有設定照常運作
local Policy = Core.policy

--------------------------------------------------------------------------------
-- 分類資料：每個分類是一張表，欄位依「標題（主開關）→ 效果預覽 →「顯示在」列 → 開關 → 篩選 →
-- 樣式 → 大小／透明度 → 名稱 → 顯示距離 → 額外 → 重設此分類」的順序畫出；
-- 重設與搜尋索引讀同一份欄位（maps／ticks／chips／combos／sliders／nameTicks／nameSliders／
-- distance），新增選項只改這裡。分類可帶 ticksFirst（開關放在「顯示在」列之前）、
-- blocks（分類內小標題＝翻譯鍵清單；各項與 chips 用 block＝N 歸段，扁平欄位不變，見 MapRows.blocks）。
--   maps：{ { label, cells＝Core.LAYER_MAPS 的一層, mpOnly? } }——每列一行標籤＋小地圖、世界地圖兩顆 chip
--   tick：{ id, label, default, engine?（直寫引擎選項，重設不動）, mpOnly?, gate?（沙盒閘）,
--           livestock?（牲畜模式 4 停用）, offMode?（Core 上的沙盒模式函式名，回 1＝伺服器關閉、停用）,
--           shAll?（兩個安全屋模式都 1 才停用）,
--           minimapOnly?（資源點房間資料版停用）, reason?（gate／offMode 關掉時列下寫的原因鍵，預設 ServerDisabled）,
--           rebuild?, tooltip?, spOnly?（多人不列）, note?（列下固定一段說明的翻譯鍵）,
--           get?／set?（值不在 ModOptions，自己讀寫） }
--   combo：{ id, label, default, items, mpOnly?, rebuild?, tooltip?, poiLock?（伺服器鎖定資源版本時停用、顯示 default） }
--   slider：{ id, label, default, min, max, step, fmt, zeroLabel?, capBy?（伺服器上限＝沙盒選項名）, tooltip? }
--   分類圖示：icon＝框架圖示鍵，或 iconTex＝本 MOD 的貼圖路徑（建導覽時 getTexture，原色不染）
--   master（標題列與導覽列的分類開關）：{ id, … } 單鍵，或 { label, members, tooltip? }＝成員 OR；
--           圖層分類的 members＝「顯示在」各格，開＝每格寫自己的 on、關＝全清（studioMasterSet）
-- 值即寫 ModOptions（同步 ESC 頁元件，ModOptions.lua:68-73）並走既有 modOptions:apply()。
--------------------------------------------------------------------------------
local LM = Core.LAYER_MAPS
-- 「顯示在」列的常數與函式（版面、回呼、分類段落在下方各段補上；主 chunk local 已近 Kahlua 上限，不另開 local）
local MapRows = { SHOW_ON = "UI_MinidoracatMiniMap_ShowOn", TIP = "UI_MinidoracatMiniMap_LayerSwitch_tooltip",
    CHIPS = { "UI_MinidoracatMiniMap_MapMini", "UI_MinidoracatMiniMap_MapWorld" } }
-- 安全屋三件套（範圍框／圖標／名稱）：畫哪些內容；畫在哪張地圖由「顯示在」決定
local SAFEHOUSE_TICKS = {
    { id = "Safehouses", label = "UI_MinidoracatMiniMap_Safehouses", default = true, offMode = "safehouseDisplayMode",
        reason = "UI_MinidoracatMiniMap_SafehouseHiddenBySandbox" },
    { id = "SafehouseIcons", label = "UI_MinidoracatMiniMap_SafehouseIcons", default = true, offMode = "safehouseDisplayMode",
        reason = "UI_MinidoracatMiniMap_SafehouseHiddenBySandbox" },
    { id = "SafehouseNames", label = "UI_MinidoracatMiniMap_SafehouseNames", default = true, offMode = "safehouseNameMode",
        reason = "UI_MinidoracatMiniMap_SafehouseNamesHiddenBySandbox" },
}
-- 顯示距離（格；0＝不限）：與伺服器沙盒距離經 displayDist 取較小者生效。capBy＝對應沙盒
-- 選項名——滑條上限縮到伺服器有效上限（sandboxDist 已併全域上限 AllInfoDistance）、數值寫成
-- 「值／上限」；上限只夾顯示值、不寫回存檔（UI.SliderRow cap 契約）
local DIST_HINT = "UI_MinidoracatMiniMap_DistNote"

local SEC_BASE = { id = "base", label = "UI_MinidoracatMiniMap_SecBase", icon = "layers",
    ticks = {
        -- 圖片化地圖總開關：經 settingsApply → modOptions:apply 觸發雙表面重建/卸載
        { id = "MapImagery", label = "UI_MinidoracatMiniMap_MapImagery", default = true },
        -- 單人專用、每個存檔分開記（主檔 Core.revealOn／revealSet），所以 ESC 選項頁沒有這一項
        { id = "RevealMap", label = "UI_MinidoracatMiniMap_RevealMap", default = false, spOnly = true,
            note = "UI_MinidoracatMiniMap_RevealMap_note", get = Core.revealOn, set = Core.revealSet },
        -- 地名開啟會連動強制 Symbols（applyToggleOptions 的耦合）：重建讓引擎勾選跟上
        { id = "PlaceNames", label = "UI_MinidoracatMiniMap_PlaceNames", default = true, rebuild = true },
        { id = "StreetNames", label = "UI_MinidoracatMiniMap_StreetNames", default = true },
        { id = "TextAnnotations", label = "UI_MinidoracatMiniMap_TextAnnotations", default = false },
        { id = "ChunkGrid", label = "UI_MinidoracatMiniMap_ChunkGrid", default = false },
        { id = "ChunkGridLabels", label = "UI_MinidoracatMiniMap_ChunkGridLabels", default = true },
        -- 原版引擎選項（Isometric/Symbols 由原版 saveSettings 跨場存 WorldMapSettings，
        -- ISMiniMap.lua:605-616）：不在 ESC、重設不動。其他玩家標記在 SEC_REMOTE
        { id = "Isometric", label = "IGUI_MapOption_Isometric", engine = true },
        { id = "Symbols", label = "IGUI_MapOption_Symbols", engine = true },
    },
    sliders = {
        { id = "MapTextScale", label = "UI_MinidoracatMiniMap_MapTextScale",
            default = 100, min = 50, max = 300, step = 10, fmt = "%d%%" },
    },
}
local SEC_PLACES = { id = "places", label = "UI_MinidoracatMiniMap_SecPlaces", icon = "markerFlag",
    -- 家／收藏點、導航路線、陣營分享的目標（旗標＋路線）畫在哪張地圖：只管顯示，不影響回家與分享功能。
    -- 自訂道路的兩格在下方 MapRows.ROADS（同一個選項只留一處）
    maps = {
        { label = "UI_MinidoracatMiniMap_RowPlaces", cells = LM.places },
        { label = "UI_MinidoracatMiniMap_RowNavRoute", cells = LM.navRoute },
        { label = "UI_MinidoracatMiniMap_RowShared", cells = LM.shared, mpOnly = true },
    },
    -- 自己與隊友圖標是引擎圖層：Players／RemotePlayers 只管小地圖，世界地圖的在原版世界地圖選項（齒輪）；
    -- PlayerFacing／PlayerCone／RemoteFacing 是本 MOD 畫的箭頭與扇形，兩張地圖共用勾選，跟著各自的
    -- Players（其他玩家另要 RemotePlayers）顯示；RemoteFacing 在伺服器沙盒 RemoteFacingDisplay＝1 時停用。
    -- FloorMarks＝別層標示（其他玩家的箭頭與殭屍點），伺服器沙盒 AllowFloorMarks 關掉（多人）時連同樣式下拉停用；
    -- 樣式下拉只管其他玩家、單機不列
    ticks = {
        { id = "Players", label = "UI_MinidoracatMiniMap_Players", default = true },
        { id = "PlayerFacing", label = "UI_MinidoracatMiniMap_PlayerFacing", default = true },
        { id = "PlayerCone", label = "UI_MinidoracatMiniMap_PlayerCone", default = true },
        { id = "RemotePlayers", label = "UI_MinidoracatMiniMap_RemotePlayers", default = true, mpOnly = true },
        { id = "RemoteFacing", label = "UI_MinidoracatMiniMap_RemoteFacing", default = true, mpOnly = true,
            offMode = "remoteFacingLevel" },
        { id = "FloorMarks", label = "UI_MinidoracatMiniMap_FloorMarks", default = true, offMode = "floorMarksMode" },
        { id = "KeepFinishedTrip", label = "UI_MinidoracatMiniMap_KeepFinishedTrip", default = false },
        { id = "GameContextMenu", label = "UI_MinidoracatMiniMap_GameContextMenu", default = true },
    },
    combos = {
        { id = "FloorMarkStyle", label = "UI_MinidoracatMiniMap_FloorMarkStyle", default = 1, mpOnly = true,
            offMode = "floorMarksMode",
            tooltip = "UI_MinidoracatMiniMap_FloorMarkStyle_tooltip",
            items = { "UI_MinidoracatMiniMap_FloorMarkStyle_BFH", "UI_MinidoracatMiniMap_FloorMarkStyle_BF6" } },
    },
    -- 標記大小（家／收藏、導航旗與行程站、搜尋落點、未分層 addon marker）：繪製端每幀讀值。
    -- 後兩條＝原版標記與備註新放上去時的大小（_SymbolSize.lua）
    sliders = {
        { id = "MarkerIconSize", label = "UI_MinidoracatMiniMap_MarkerIconSize",
            default = 16, min = 8, max = 48, step = 1, fmt = "%dpx" },
        { id = "NewSymbolScale", label = "UI_MinidoracatMiniMap_NewSymbolScale",
            default = 100, min = 30, max = 200, step = 5, fmt = "%d%%", tooltip = "UI_MinidoracatMiniMap_NewMarkScale_tooltip" },
        { id = "NewNoteScale", label = "UI_MinidoracatMiniMap_NewNoteScale",
            default = 100, min = 30, max = 200, step = 5, fmt = "%d%%", tooltip = "UI_MinidoracatMiniMap_NewMarkScale_tooltip" },
    },
}
-- 自訂道路（_RoadDraw.lua 每幀讀這些鍵；預覽是它的 Core.drawRoadsPreview）：分類開關＝「顯示在」兩格，
-- 只管畫不畫，導航照常使用。名稱開關也管作者名與「不用於導航」字樣；別人分享的路只有多人才列。
-- iconTex＝本 MOD 自己的貼圖（框架沒有道路圖示），建導覽時才 getTexture；tallPreview＝預覽兩倍高（左三種路面、
-- 右分享與停用各一條）。掛 MapRows：主 chunk local 已近上限
MapRows.ROADS = { id = "roads", label = "UI_MinidoracatMiniMap_RoadSecTitle", iconTex = "media/ui/minimap_road.png",
    tallPreview = true,
    master = { label = "UI_MinidoracatMiniMap_RoadSecTitle", members = LM.customRoads, tooltip = MapRows.TIP },
    maps = { { label = MapRows.SHOW_ON, cells = LM.customRoads } },
    ticks = {
        { id = "CustomRoadNames", label = "UI_MinidoracatMiniMap_RoadNames", default = true },
        { id = "CustomRoadReceived", label = "UI_MinidoracatMiniMap_RoadReceived", default = true, mpOnly = true },
        { id = "CustomRoadDisabled", label = "UI_MinidoracatMiniMap_RoadDisabled", default = true },
    },
    combos = {
        { id = "CustomRoadStyle", label = "UI_MinidoracatMiniMap_RoadStyle", default = 1,
            tooltip = "UI_MinidoracatMiniMap_RoadStyle_tooltip",
            items = { "UI_MinidoracatMiniMap_RoadStyle_Band", "UI_MinidoracatMiniMap_RoadStyle_Corridor",
                "UI_MinidoracatMiniMap_RoadStyle_Line" } },
    },
    sliders = {
        { id = "CustomRoadAlpha", label = "UI_MinidoracatMiniMap_RoadAlpha",
            default = 85, min = 30, max = 100, step = 5, fmt = "%d%%" },
        { id = "CustomRoadMinWidth", label = "UI_MinidoracatMiniMap_RoadMinWidth",
            default = 3, min = 1, max = 6, step = 1, fmt = "%dpx", tooltip = "UI_MinidoracatMiniMap_RoadMinWidth_tooltip" },
    },
}
-- 手繪（_Sketch.lua 每幀讀這些鍵）：分類開關＝「顯示在」兩格；別人分享的只有多人才列；不做預覽，只放說明列
-- （addNotes 的 SketchHow）。圖示借原版物品「筆」（同世界地圖按鈕列的筆鈕）。掛 MapRows：主 chunk local 已近上限
MapRows.SKETCH = { id = "sketch", label = "UI_MinidoracatMiniMap_SketchSecTitle", iconTex = "Item_Pen",
    master = { label = "UI_MinidoracatMiniMap_SketchSecTitle", members = LM.sketch, tooltip = MapRows.TIP },
    maps = { { label = MapRows.SHOW_ON, cells = LM.sketch } },
    ticks = {
        { id = "SketchReceived", label = "UI_MinidoracatMiniMap_SketchReceived", default = true, mpOnly = true },
    },
    sliders = {
        { id = "SketchHideZoom", label = "UI_MinidoracatMiniMap_SketchHideZoom",
            default = 3, min = 1, max = 6, fmt = "%d", step = 1, tooltip = "UI_MinidoracatMiniMap_SketchHideZoom_tooltip" },
    },
}
-- 其他玩家標記（多人）：主開關＝ModOptions RemoteSymbols（主檔 applyToggleOptions／
-- Core.syncRemoteSymbols 同步兩張地圖與原版兩個面板）；作者清單見下方 SEC_REMOTE.chips。
-- 「只看陣營與安全屋成員」由 _RemoteSymbols.lua 用本機可見旗標篩；rebuild＝作者 chip 跟著重畫。
-- 下拉是自己新放的標記預設分享給誰（_RemoteSymbols.lua 放好後 setSharing），畫在作者清單之後
local SEC_REMOTE = { id = "remote", label = "IGUI_MapOption_RemoteSymbols", icon = "users", mpOnly = true,
    master = { id = "RemoteSymbols", label = "IGUI_MapOption_RemoteSymbols", default = true,
        tooltip = "IGUI_MapOption_RemoteSymbols_tooltip" },
    ticks = {
        { id = "RemoteTrustedOnly", label = "UI_MinidoracatMiniMap_RemoteTrustedOnly", default = false, rebuild = true },
    },
    combos = {
        { id = "SymbolShareDefault", label = "UI_MinidoracatMiniMap_SymbolShareDefault", default = 1,
            tooltip = "UI_MinidoracatMiniMap_SymbolShareDefault_tooltip",
            items = { "UI_MinidoracatMiniMap_SymbolShareDefault_Private", "UI_MinidoracatMiniMap_SymbolShareDefault_Everyone",
                "UI_MinidoracatMiniMap_SymbolShareDefault_Team" } },
    },
}
local SEC_POI = { id = "poicat", label = "UI_MinidoracatMiniMap_SecPOI", icon = "pin",
    -- 分類開關＝「顯示在」兩格（只控內部 POI provider，與自訂區域無關）
    master = { label = "UI_MinidoracatMiniMap_SecPOI", members = LM.poi, tooltip = MapRows.TIP },
    maps = { { label = MapRows.SHOW_ON, cells = LM.poi } },
    -- 四段小標題（2026-12-12 設計稿 settings b）：標示方式／分類／去過與已清空／大小與距離；
    -- 各段的說明行在 MapRows.poiNotes（第 1 段「目前使用」與說明鈕、第 3 段已清空說明與分享狀態）
    blocks = { "UI_MinidoracatMiniMap_PoiBlockMethod", "UI_MinidoracatMiniMap_PoiBlockCats",
        "UI_MinidoracatMiniMap_PoiBlockVisited", "UI_MinidoracatMiniMap_PoiBlockSize" },
    -- rebuild＝換方式時「目前使用」與「整棟範圍」的可用狀態跟著重畫
    combos = {
        { id = "PoiSource", label = "UI_MinidoracatMiniMap_PoiSource", default = 1, rebuild = true, poiLock = true, block = 1,
            tooltip = "UI_MinidoracatMiniMap_PoiSource_tooltip",
            items = { "UI_MinidoracatMiniMap_PoiSource_Server", "UI_MinidoracatMiniMap_PoiSource_Minimap",
                "UI_MinidoracatMiniMap_PoiSource_Rooms" } },
    },
    ticks = {
        { id = "PoiBlocks", label = "UI_MinidoracatMiniMap_PoiBlocks", default = false, block = 1 },
        -- 區塊形狀：勾＝整棟一框，不勾＝逐房間矩形（圖標位置不變）；房間資料版一律整棟，變灰
        { id = "PoiWholeBuilding", label = "UI_MinidoracatMiniMap_PoiWholeBuilding", default = true, minimapOnly = true,
            block = 1 },
        -- 彩色資源點圖標：類別 chip 的小圖跟著換（重建）
        { id = "PoiColorIcons", label = "UI_MinidoracatMiniMap_PoiColorIcons", default = false, rebuild = true, block = 1 },
        -- 去過／已清空（_Cleared.lua，2026-11-08 設計稿 cleared）：標示去過、只顯示去過的、自動標已清空；
        -- 分享給隊友只在多人列，伺服器沙盒 AllowClearedShare 關時停用（列下寫 reason）
        { id = "PoiVisitMarks", label = "UI_MinidoracatMiniMap_PoiVisitMarks", default = true, block = 3,
            tooltip = "UI_MinidoracatMiniMap_PoiVisitMarks_tooltip" },
        { id = "PoiVisitedOnly", label = "UI_MinidoracatMiniMap_PoiVisitedOnly", default = false, block = 3,
            tooltip = "UI_MinidoracatMiniMap_PoiVisitedOnly_tooltip" },
        { id = "ClearedAuto", label = "UI_MinidoracatMiniMap_ClearedAuto", default = true, block = 3,
            tooltip = "UI_MinidoracatMiniMap_ClearedAuto_tooltip" },
        { id = "ClearedShare", label = "UI_MinidoracatMiniMap_ClearedShare", default = true, mpOnly = true, block = 3,
            gate = "AllowClearedShare", reason = "UI_MinidoracatMiniMap_ClearedShareOff",
            tooltip = "UI_MinidoracatMiniMap_ClearedShare_tooltip" },
    },
    sliders = {
        { id = "PoiIconSize", label = "UI_MinidoracatMiniMap_PoiIconSize", block = 4,
            default = 18, min = 8, max = 48, step = 1, fmt = "%dpx" },
        { id = "PoiIconAlpha", label = "UI_MinidoracatMiniMap_IconAlpha", block = 4,
            default = 100, min = 10, max = 100, step = 5, fmt = "%d%%" },
        { id = "ClearedAutoPct", label = "UI_MinidoracatMiniMap_ClearedAutoPct", block = 3,
            default = 90, min = 50, max = 100, step = 5, fmt = "%d%%", tooltip = "UI_MinidoracatMiniMap_ClearedAutoPct_tooltip" },
    },
    distance = {
        { id = "ClientPoiDisplayDistance", label = "UI_MinidoracatMiniMap_DistPoi", block = 4,
            default = 0, min = 0, max = 2000, step = 1, fmt = "%d",
            zeroLabel = "UI_MinidoracatMiniMap_DistUnlimited", capBy = "PoiDisplayDistance" },
    },
}
-- 房子上色（_Tint.lua）：分類開關＝「顯示在」兩格，只管畫不畫，去過哪些照記。預覽列出每種顏色的意思（和世界地圖
-- 圖例同一套色塊與名稱）；怎樣算翻過、自動標記的設定在資源點分類，說明列（addNotes）寫明去哪裡改
MapRows.TINT = { id = "tint", label = "UI_MinidoracatMiniMap_SecTint", icon = "clipboardCheck", tallPreview = true,
    master = { label = "UI_MinidoracatMiniMap_SecTint", members = LM.tint, tooltip = MapRows.TIP },
    maps = { { label = MapRows.SHOW_ON, cells = LM.tint } },
    combos = {
        { id = "TintClearedColor", label = "UI_MinidoracatMiniMap_TintClearedColor", default = 1,
            tooltip = "UI_MinidoracatMiniMap_TintClearedColor_tooltip",
            items = { "UI_MinidoracatMiniMap_TintClearedColor_Green", "UI_MinidoracatMiniMap_TintClearedColor_Teal" } },
    },
}
-- 停車場：分類開關＝「顯示在」兩格（MinidoracatMiniMapParking.lua 的內部 provider 讀它）；圖標大小、
-- 透明度與顯示距離跟資源點同一組設定，不另開。addNotes 補一段停車場怎麼判定的說明
local SEC_PARKING = { id = "parking", label = "UI_MinidoracatMiniMap_Parking", icon = "carSedan",
    master = { label = "UI_MinidoracatMiniMap_Parking", members = LM.parking, tooltip = MapRows.TIP },
    maps = { { label = MapRows.SHOW_ON, cells = LM.parking } },
}
-- 加油機：同停車場（MinidoracatMiniMapPumps.lua 的內部 provider 讀「顯示在」兩格）。框架沒有加油機圖示，
-- 分類圖示用本 MOD 的彩色方牌；掛在 MapRows 不開新的 chunk local（同 ROADS）
MapRows.PUMPS = { id = "pumps", label = "UI_MinidoracatMiniMap_Pumps", iconTex = "media/ui/poi_icons/color/poi_pump.png",
    master = { label = "UI_MinidoracatMiniMap_Pumps", members = LM.pumps, tooltip = MapRows.TIP },
    maps = { { label = MapRows.SHOW_ON, cells = LM.pumps } },
}
local SEC_ZOMBIE = { id = "zombie", label = "UI_MinidoracatMiniMap_SecZombie", icon = "skull",
    gate = "AllowZombieDots",
    -- 「顯示在」兩格：世界地圖（M）與小地圖獨立；風格/顏色/篩選共用小地圖設定
    master = { label = "UI_MinidoracatMiniMap_SecZombie", members = LM.zombie, tooltip = MapRows.TIP },
    maps = { { label = MapRows.SHOW_ON, cells = LM.zombie } },
    ticks = {
        -- 熱度有自己的沙盒選項，不跟殭屍點的分類閘（free：分類被鎖時照自己的閘）
        { id = "ZombieIntensity", label = "UI_MinidoracatMiniMap_ZombieIntensity", default = false,
            gate = "AllowZombieIntensity", free = true },
        -- NPC 換色總開關；每個 NPC MOD 的顏色下拉由下方 OnGameBoot 依 registerNpcTag 插在 ZombieDotColor 後面，
        -- 說明行（已認得哪些 MOD）在 addNotes
        { id = "NpcDotTint", label = "UI_MinidoracatMiniMap_NpcDotTint", default = true, gate = "AllowNpcDotColor" },
    },
    combos = {
        { id = "ZombieDotColor", label = "UI_MinidoracatMiniMap_ZombieDotColor", default = 1,
            items = { "UI_MinidoracatMiniMap_ZDotColor_Orange", "UI_MinidoracatMiniMap_ZDotColor_Yellow",
                "UI_MinidoracatMiniMap_ZDotColor_Purple", "UI_MinidoracatMiniMap_ZDotColor_White",
                "UI_MinidoracatMiniMap_ZDotColor_Red" } },
        { id = "ZombieDotMax", label = "UI_MinidoracatMiniMap_ZombieDotMax", default = 2,
            items = { "UI_MinidoracatMiniMap_ZDotMax_100", "UI_MinidoracatMiniMap_ZDotMax_200",
                "UI_MinidoracatMiniMap_ZDotMax_400", "UI_MinidoracatMiniMap_ZDotMax_800" } },
    },
    sliders = {
        { id = "ZombieDotSize", label = "UI_MinidoracatMiniMap_ZombieDotSize",
            default = 3, min = 1, max = 16, step = 1, fmt = "%dpx" },
        { id = "ZombieDotAlpha", label = "UI_MinidoracatMiniMap_IconAlpha",
            default = 100, min = 10, max = 100, step = 5, fmt = "%d%%" },
    },
    distance = {
        { id = "ClientZombieDotDistance", label = "UI_MinidoracatMiniMap_DistZombie",
            default = 0, min = 0, max = 2000, step = 1, fmt = "%d",
            zeroLabel = "UI_MinidoracatMiniMap_DistUnlimited", capBy = "ZombieDotDistance" },
    },
}
local SEC_ANIMALS = { id = "animals", label = "UI_MinidoracatMiniMap_SecAnimals", icon = "pawprint",
    gate = "AllowAnimalDots",
    -- 野生、畜養各一列「顯示在」；分類開關＝四格 OR（開＝兩種都回到只開小地圖）
    master = { label = "UI_MinidoracatMiniMap_SecAnimals", tooltip = MapRows.TIP,
        members = { LM.wild[1], LM.wild[2], LM.livestock[1], LM.livestock[2] } },
    maps = {
        { label = "UI_MinidoracatMiniMap_RowWild", cells = LM.wild },
        { label = "UI_MinidoracatMiniMap_RowLivestock", cells = LM.livestock },
    },
    combos = {
        -- 動物圖標風格切換＝物種 chip 小圖跟著換（符號↔彩圖），重建讓玩家立刻看到
        { id = "AnimalIconStyle", label = "UI_MinidoracatMiniMap_AnimalIconStyle", default = 1, rebuild = true,
            items = { "UI_MinidoracatMiniMap_AIconStyle_Symbol", "UI_MinidoracatMiniMap_AIconStyle_Item" } },
        -- 野生色＝野生物種 chip 的染色：跟著重建
        { id = "AnimalWildColor", label = "UI_MinidoracatMiniMap_AnimalWildColor", default = 2, rebuild = true,
            items = ADOTS_COLOR_ITEMS },
        -- 牲畜色＝物種 chip 符號小圖的染色：跟著重建
        { id = "AnimalLivestockColor", label = "UI_MinidoracatMiniMap_AnimalLivestockColor", default = 1, rebuild = true,
            items = ADOTS_COLOR_ITEMS },
    },
    sliders = {
        { id = "AnimalIconSize", label = "UI_MinidoracatMiniMap_AnimalIconSize",
            default = 16, min = 8, max = 48, step = 1, fmt = "%dpx" },
        { id = "AnimalIconAlpha", label = "UI_MinidoracatMiniMap_IconAlpha",
            default = 100, min = 10, max = 100, step = 5, fmt = "%d%%" },
    },
    nameTicks = {
        { id = "AnimalNames", label = "UI_MinidoracatMiniMap_AnimalNames", default = false },
    },
    -- 動物名稱顯示距離（純客戶端，無沙盒 cap）
    nameSliders = {
        { id = "AnimalNameDistance", label = "UI_MinidoracatMiniMap_AnimalNameDistance",
            default = 0, min = 0, max = 2000, step = 1, fmt = "%d",
            zeroLabel = "UI_MinidoracatMiniMap_DistUnlimited" },
    },
    distance = {
        { id = "ClientAnimalIconDistance", label = "UI_MinidoracatMiniMap_DistAnimal",
            default = 0, min = 0, max = 2000, step = 1, fmt = "%d",
            zeroLabel = "UI_MinidoracatMiniMap_DistUnlimited", capBy = "AnimalIconDistance" },
    },
}
local SEC_VEHICLES = { id = "vehicles", label = "UI_MinidoracatMiniMap_SecVehicles", icon = "steeringwheel",
    gate = "AllowVehicleDots",
    master = { label = "UI_MinidoracatMiniMap_SecVehicles", members = LM.vehicles, tooltip = MapRows.TIP },
    maps = { { label = MapRows.SHOW_ON, cells = LM.vehicles } },
    combos = {
        { id = "VehicleIconColor", label = "UI_MinidoracatMiniMap_VehicleIconColor", default = 4,
            items = ADOTS_COLOR_ITEMS },
    },
    sliders = {
        { id = "VehicleIconSize", label = "UI_MinidoracatMiniMap_VehicleIconSize",
            default = 16, min = 8, max = 48, step = 1, fmt = "%dpx" },
        { id = "VehicleIconAlpha", label = "UI_MinidoracatMiniMap_IconAlpha",
            default = 100, min = 10, max = 100, step = 5, fmt = "%d%%" },
    },
    distance = {
        { id = "ClientVehicleIconDistance", label = "UI_MinidoracatMiniMap_DistVehicle",
            default = 0, min = 0, max = 2000, step = 1, fmt = "%d",
            zeroLabel = "UI_MinidoracatMiniMap_DistUnlimited", capBy = "VehicleIconDistance" },
    },
}
local SEC_SAFEHOUSE = { id = "safehouse", label = "UI_MinidoracatMiniMap_SecSafehouse", icon = "house",
    -- 分類開關＝「顯示在」兩格；三顆開關照舊管畫哪些內容
    master = { label = "UI_MinidoracatMiniMap_SecSafehouse", members = LM.safehouse, tooltip = MapRows.TIP },
    maps = { { label = MapRows.SHOW_ON, cells = LM.safehouse } },
    ticks = SAFEHOUSE_TICKS,
    sliders = {
        { id = "SafehouseIconSize", label = "UI_MinidoracatMiniMap_SafehouseIconSize",
            default = 16, min = 8, max = 48, step = 1, fmt = "%dpx" },
    },
    -- 範圍框／圖標共用 SafehouseDisplayDistance，名稱獨立 SafehouseNameDistance
    distance = {
        { id = "ClientSafehouseDisplayDistance", label = "UI_MinidoracatMiniMap_DistSafehouse",
            default = 0, min = 0, max = 2000, step = 1, fmt = "%d",
            zeroLabel = "UI_MinidoracatMiniMap_DistUnlimited", capBy = "SafehouseDisplayDistance" },
        { id = "ClientSafehouseNameDistance", label = "UI_MinidoracatMiniMap_DistSafehouseName",
            default = 0, min = 0, max = 2000, step = 1, fmt = "%d",
            zeroLabel = "UI_MinidoracatMiniMap_DistUnlimited", capBy = "SafehouseNameDistance" },
    },
}
local SEC_WINDOW = { id = "window", label = "UI_MinidoracatMiniMap_SecWindow", icon = "sliders",
    ticks = {
        { id = "LockPosition", label = "UI_MinidoracatMiniMap_LockPosition", default = false },
        { id = "FreeLook", label = "UI_MinidoracatMiniMap_FreeLook", default = true },
        { id = "ClickOpenWorldMap", label = "UI_MinidoracatMiniMap_ClickOpenWorldMap", default = false },
        { id = "ShowPlayerCoords", label = "UI_MinidoracatMiniMap_ShowPlayerCoords", default = true },
        { id = "GhostMode", label = "UI_MinidoracatMiniMap_GhostMode", default = false },
        -- 勾選經 settingsApply → modOptions:apply()，浮動圖標顯示更新掛在該處
        { id = "FloatIcon", label = "UI_MinidoracatMiniMap_FloatIcon", default = true },
    },
    combos = {
        { id = "MapSize", label = "UI_MinidoracatMiniMap_Size", default = 2,
            items = { "UI_MinidoracatMiniMap_Size_Small", "UI_MinidoracatMiniMap_Size_Medium",
                "UI_MinidoracatMiniMap_Size_Large", "UI_MinidoracatMiniMap_Size_Huge",
                "UI_MinidoracatMiniMap_Size_Mini" } },
        { id = "AdornMode", label = "UI_MinidoracatMiniMap_AdornMode", default = 2,
            items = { "UI_MinidoracatMiniMap_AdornMode_Hover", "UI_MinidoracatMiniMap_AdornMode_Always" } },
        { id = "Opacity", label = "UI_MinidoracatMiniMap_Opacity", default = 1,
            items = { "UI_MinidoracatMiniMap_Opacity_Full", "UI_MinidoracatMiniMap_Opacity_Half",
                "UI_MinidoracatMiniMap_Opacity_Faint" } },
    },
    sliders = {
        { id = "GhostAlpha", label = "UI_MinidoracatMiniMap_GhostAlpha",
            default = 40, min = 10, max = 90, step = 5, fmt = "%d%%" },
    },
}
local SEC_PERF = { id = "perf", label = "UI_MinidoracatMiniMap_SecPerf", icon = "chart", noReset = true }
-- 自訂區域（有外部 zone provider 才 present）與 MOD 地圖（有註冊地圖包才 present）：
-- 擴充功能組的內建分類，OnGameBoot 補上 provider 開關、選項與 present 旗標
local SEC_ZONES = { id = "zones", label = "UI_MinidoracatMiniMap_SecZones", icon = "zone",
    group = "addon", order = 1, seq = 0,
    master = { label = "UI_MinidoracatMiniMap_SecZones", members = LM.zones, tooltip = MapRows.TIP },
    maps = { { label = MapRows.SHOW_ON, cells = LM.zones } },
    ticks = {}, -- per-provider 母開關（provider 註冊時給 optionKey 才有）
    sliders = {
        { id = "ZoneIconSize", label = "UI_MinidoracatMiniMap_ZoneIconSize",
            default = 18, min = 8, max = 48, step = 1, fmt = "%dpx" },
    },
    nameTicks = {
        { id = "ZoneNames", label = "UI_MinidoracatMiniMap_ZoneNames", default = true },
        { id = "ZoneNamesFar", label = "UI_MinidoracatMiniMap_ZoneNamesFar", default = true },
    },
    distance = {},
}
-- 「MOD 地圖」分類（設計稿 minimap-mapbounds-1102）：圖像開關在最上面（ticksFirst），下面是框線「顯示在」列、
-- 顏色、透明度
local SEC_MAPPACK = { id = "mappack", label = "UI_MinidoracatMiniMap_SecMapPack", icon = "globe",
    group = "addon", order = 2, seq = 0, ticks = {}, combos = {}, ticksFirst = true }
-- 「管理員檢視」分類：三把鑰匙的第三把（玩家自己的本機旗標）唯一的操作面。
-- 分類本身也是三選一才存在——Policy 缺席、玩家沒有 CanSeeAll、或伺服器沒開
-- 戰術政策時整個分類不出現：不合格的玩家連「有這個東西」都不該看到。
-- 三個條件全是 live 值（政策可即時改、權限可被升降、分割畫面每個 slot 各自判定），
-- 每次重建與每幀 live 檢查都現判。
local SEC_ADMIN = { id = "admin", label = "UI_MinidoracatMiniMap_SecAdmin", icon = "shieldCheck" }
-- 自訂道路排在其他玩家標記之後：單機緊接「玩家與導航」，多人時其他玩家標記仍緊接玩家
local LAYER_SECTIONS = { SEC_BASE, SEC_PLACES, SEC_REMOTE, MapRows.ROADS, MapRows.SKETCH, SEC_POI, MapRows.TINT,
    SEC_PARKING, MapRows.PUMPS, SEC_ZOMBIE, SEC_ANIMALS, SEC_VEHICLES, SEC_SAFEHOUSE }
local WINDOW_SECTIONS = { SEC_WINDOW, SEC_PERF }
if Core.cleanSection then table.insert(WINDOW_SECTIONS, 2, Core.cleanSection) end
-- 分類 id → 清爽遮罩欄位；有圖層的 addon 分類另看 markers。
MapRows.CLEAN_KEYS = { places = "pins", poicat = "poi", tint = "tint", parking = "parking", pumps = "pumps",
    sketch = "sketch", zones = "zones", zombie = "zombie", animals = "scan", vehicles = "scan" }

local function adminSectionEligible(pn)
    if not Policy then return false end
    if Policy.hasCanSeeAll(pn) ~= true then return false end
    return Policy.readBool("AllowAdminTacticalView", false) == true
end

local settingsUI -- 單例；獨立頂層視窗，不隨小地圖 Recreate 消失（apply 自行重抓 mm）
-- Addon client 設定區：addon 註冊純資料＋get/set callbacks；值仍由 addon 自己保存。
local addonSettingsById = {}
local addonSectionOrder = {} -- 註冊順序；同 owner 再註冊不重排（seq）

-- 地圖包 addon 專屬選項（有註冊才出現）：OnGameBoot＝所有 MOD lua 載入完
-- （地圖包 require=本 MOD，其註冊呼叫已執行）、且早於 MainOptions 建立——
-- 實際順序 OnGameBoot → OnMainMenuEnter → MainOptions:create →
-- addModOptionsPanel 內 PZAPI.ModOptions:load()（MainOptions.lua:409/2822-2823），
-- 晚追加的選項一樣載得到 ini 存檔值。設定視窗 lazy 建立於遊戲內，同樣晚於此。
Events.OnGameBoot.Add(function()
    if #registeredPacks == 0 or not modOptions then return end
    -- ESC 選項頁：接在主檔「進階」之後，自成「MOD 地圖」一組
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SecMapPack")
    modOptions:addTickBox("MapPackLayers", "UI_MinidoracatMiniMap_MapPackLayers", true,
        "UI_MinidoracatMiniMap_MapPackLayers_tooltip")
    -- 框線兩格＝Core.LAYER_MAPS.mapBounds（兩格預設開，2026-11-02 使用者裁定）
    modOptions:addTickBox("MapBounds", "UI_MinidoracatMiniMap_MapBounds", true,
        "UI_MinidoracatMiniMap_MapBounds_tooltip")
    modOptions:addTickBox("WMMapBounds", "UI_MinidoracatMiniMap_WMMapBounds", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    -- 順序須同主檔 MAPB_COLORS；預設第 5 項白
    local MAPB_COLOR_ITEMS = { "UI_MinidoracatMiniMap_MBColor_Green",
        "UI_MinidoracatMiniMap_MBColor_Cyan", "UI_MinidoracatMiniMap_MBColor_Yellow",
        "UI_MinidoracatMiniMap_MBColor_Purple", "UI_MinidoracatMiniMap_MBColor_White" }
    -- 框線透明度：不透明＋小地圖 Opacity 的後兩檔（第一檔原本借「原版」，框線沒有原版可言）；順序須同 MAPB_ALPHAS
    local MAPB_ALPHA_ITEMS = { "UI_MinidoracatMiniMap_MBAlpha_Full",
        "UI_MinidoracatMiniMap_Opacity_Half", "UI_MinidoracatMiniMap_Opacity_Faint" }
    local mbColor = modOptions:addComboBox("MapBoundsColor", "UI_MinidoracatMiniMap_MapBoundsColor")
    for i = 1, #MAPB_COLOR_ITEMS do mbColor:addItem(MAPB_COLOR_ITEMS[i], i == 5) end
    local mbAlpha = modOptions:addComboBox("MapBoundsAlpha", "UI_MinidoracatMiniMap_MapBoundsAlpha")
    for i = 1, #MAPB_ALPHA_ITEMS do mbAlpha:addItem(MAPB_ALPHA_ITEMS[i], i == 1) end
    -- 設定視窗「MOD 地圖」分類（items 與 ESC 頁 addItem 共用同一份表）
    local t, c = SEC_MAPPACK.ticks, SEC_MAPPACK.combos
    SEC_MAPPACK.maps = { { label = "UI_MinidoracatMiniMap_MapBoundsRow", cells = LM.mapBounds } }
    t[#t + 1] = { id = "MapPackLayers", label = "UI_MinidoracatMiniMap_MapPackLayers", default = true }
    c[#c + 1] = { id = "MapBoundsColor", label = "UI_MinidoracatMiniMap_MapBoundsColor", default = 5,
        items = MAPB_COLOR_ITEMS }
    c[#c + 1] = { id = "MapBoundsAlpha", label = "UI_MinidoracatMiniMap_MapBoundsAlpha", default = 1,
        items = MAPB_ALPHA_ITEMS }
    SEC_MAPPACK.present = true
end)

-- 自訂區域的「顯示在」兩格（Core.LAYER_MAPS.zones；有「外部」zone provider 註冊才出現；內建 POI、停車場不算——
-- 它們各有自己的圖層）
Events.OnGameBoot.Add(function()
    if not hasExternalZoneProvider() or not modOptions then return end
    -- ESC 選項頁：接在最後，自成「自訂區域」一組（PZAPI 無中插 API）
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_SecZones")
    modOptions:addTickBox("ZoneLayer", "UI_MinidoracatMiniMap_ZoneLayer", true,
        "UI_MinidoracatMiniMap_ZoneLayer_tooltip")
    modOptions:addTickBox("WMZoneLayer", "UI_MinidoracatMiniMap_WMZoneLayer", true,
        "UI_MinidoracatMiniMap_WMCell_tooltip")
    -- per-provider 母開關（provider 註冊時給了 optionLabelKey 才有）：渲染時
    -- drawZoneFill/Lines/Icons 依 optionKey 讀值，關＝整個 provider 跳過（與「顯示在」
    -- 那張地圖的格 AND）。家族 Zones addon 自 0.5.0 起不傳（與總開關重複）；機制留給第三方
    -- addon——勿依 provider 數動態隱藏（雙向幽靈，見主檔 registerZoneProvider 契約註解）
    for i = 1, #registeredZoneProviders do
        local p = registeredZoneProviders[i]
        if p.optionKey then
            modOptions:addTickBox(p.optionKey, p.optionLabelKey, true)
            SEC_ZONES.ticks[#SEC_ZONES.ticks + 1] = { id = p.optionKey, label = p.optionLabelKey, default = true }
        end
    end
    -- 名稱遠距開關＋類別篩選 CSV（設定視窗類別 chip 自動寫入；空/'-'＝全開）
    modOptions:addTickBox("ZoneNames", "UI_MinidoracatMiniMap_ZoneNames", true,
        "UI_MinidoracatMiniMap_ZoneNames_tooltip")
    modOptions:addTickBox("ZoneNamesFar", "UI_MinidoracatMiniMap_ZoneNamesFar", true,
        "UI_MinidoracatMiniMap_ZoneNamesFar_tooltip")
    -- 外部自訂區域圖標大小（px，預設 18＝舊版借用 PoiIconSize 時的預設）：_Zones.lua 圖標
    -- pass 對外部 provider 讀此值、內建 POI 仍讀 PoiIconSize
    modOptions:addSlider("ZoneIconSize", "UI_MinidoracatMiniMap_ZoneIconSize", 8, 48, 1, 18)
    -- 自訂區域顯示距離（僅裁外部 provider；渲染端消費見主檔 distGateParams）
    modOptions:addSlider("ClientZoneDisplayDistance", "UI_MinidoracatMiniMap_DistZone", 0, 2000, 1, 0)
    modOptions:addTextEntry("ZoneCategoryFilter", "UI_MinidoracatMiniMap_ZoneCategoryFilter", "",
        "UI_MinidoracatMiniMap_ZoneCategoryFilter_tooltip")
    SEC_ZONES.distance[1] = { id = "ClientZoneDisplayDistance", label = "UI_MinidoracatMiniMap_DistZone",
        default = 0, min = 0, max = 2000, step = 1, fmt = "%d",
        zeroLabel = "UI_MinidoracatMiniMap_DistUnlimited", capBy = "ZoneDisplayDistance" }
    SEC_ZONES.present = true
end)

-- 殭屍點裡的 NPC：每個已登記的 NPC MOD 一個顏色下拉 NpcDotColor_<tag>（_Dots.lua registerNpcTag；這之後才登記的
-- 沒有選項、用預設色）。ESC 頁接在最後自成一組（列名＝MOD 名稱）；設定視窗插在殭屍分類 ZombieDotColor 後面，
-- 列名「<MOD 名稱> 點顏色」在這裡組好（遊戲內不能換語言，OnGameBoot 時翻譯已載入）
Events.OnGameBoot.Add(function()
    local tags = Core.npcTags
    if not tags or #tags == 0 or not modOptions then return end
    modOptions:addSeparator()
    modOptions:addTitle("UI_MinidoracatMiniMap_NpcDotColors")
    for i = 1, #tags do
        local t = tags[i]
        local combo = modOptions:addComboBox(t.opt, t.label)
        for j = 1, #ADOTS_COLOR_ITEMS do combo:addItem(ADOTS_COLOR_ITEMS[j], j == t.color) end
        table.insert(SEC_ZOMBIE.combos, 1 + i, { id = t.opt, default = t.color, items = ADOTS_COLOR_ITEMS,
            gate = "AllowNpcDotColor", label = getText("UI_MinidoracatMiniMap_NpcDotColorOf", getText(t.label)) })
    end
end)

-- 設定備份與補回（UI 框架 rev 23，ModOptionsBackup）：主選單沒有 MOD 建選項時按套用，原版把整個 ModOptions.ini
-- 清空（MainOptions.lua:409-411 不 load、:3766 照樣 save），進遊戲小地圖設定全回預設。地圖包、區域與 NPC 顏色選項在上面
-- 三個 OnGameBoot 才加，所以排在它們之後；仍早於 OnMainMenuEnter 裡 MainOptions:create 的 load，補回的值由那次 load 套上。
-- 框架沒有這個能力時不做（照原版存讀）。
Events.OnGameBoot.Add(function()
    if not modOptions then return end
    local UI = MinidoracatUI and MinidoracatUI.v1
    if not (UI and UI.API_MAJOR == 1 and type(UI.API_REVISION) == "number" and UI.API_REVISION >= 23
        and UI.CAPABILITIES and UI.CAPABILITIES.modOptionsBackup and UI.ModOptionsBackup) then
        return
    end
    local restored = UI.ModOptionsBackup.protect(modOptions)
    if type(restored) == "number" and restored > 0 then
        print("[MinidoracatMiniMap] restored " .. restored .. " map settings from the backup (ModOptions.ini was wiped)")
    end
end)

-- 視窗自己觸發的 apply 期間為真：Core.settingsAfterApply 據此分辨 ESC 頁「套用」
-- （要重建 inspector 同步現值）與視窗內改值（只刷新導覽開關）
local applyingFromWindow = false

local function studioApply()
    if not modOptions then return end
    applyingFromWindow = true
    -- 先 apply 再 save（同原版 MainOptions.lua:3787-3793 順序）：
    -- MapSize 的 apply() 會連帶清空 CustomSize，清除結果必須跟著落地
    local ok, err = pcall(function() if modOptions.apply then modOptions:apply() end end)
    applyingFromWindow = false
    PZAPI.ModOptions:save()
    if not ok then print("[MinidoracatMiniMap] settings apply failed: " .. tostring(err)) end
end

local function settingsApply(entry, value)
    if entry.set then return entry.set(value) end
    if not modOptions then return end
    local opt = modOptions:getOption(entry.id)
    if not opt then return end
    opt:setValue(value)
    studioApply()
end

-- 篩選寫入：單鍵切換／全選全不選；序列化依定義序（ini diff 穩定）。
-- 不呼叫 apply()——取樣端下輪（≤0.5s）經 cache key 察覺變更。
-- CSV 讀取端（unifiedCsvSet/adotsDisabledGroups）在主檔：取樣端每輪要用
local function unifiedSetFilter(optId, uiDefs, key, enabled)
    if not modOptions then return end
    local opt = modOptions:getOption(optId)
    if not opt then return end
    local dis = unifiedCsvSet(opt:getValue())
    if enabled then dis[key] = nil else dis[key] = true end
    local parts = {}
    for i = 1, #uiDefs do
        if dis[uiDefs[i].key] then parts[#parts + 1] = uiDefs[i].key end
    end
    -- 空集合寫 "-"（見主檔 unifiedCsvSet 註解的 PZAPI 空字串髒化問題）
    opt:setValue(#parts > 0 and table.concat(parts, ",") or "-")
    PZAPI.ModOptions:save()
end
local function unifiedSetAllFilter(optId, uiDefs, enabled)
    if not modOptions then return end
    local opt = modOptions:getOption(optId)
    if not opt then return end
    if enabled then
        opt:setValue("-") -- 空集合 sentinel（見主檔 unifiedCsvSet 註解）
    else
        local parts = {}
        for i = 1, #uiDefs do parts[#parts + 1] = uiDefs[i].key end
        opt:setValue(table.concat(parts, ","))
    end
    PZAPI.ModOptions:save()
end

-- 引擎選項直讀直寫（等軸測/符號）：無小地圖時讀 false、寫 no-op。
-- pn＝視窗擁有者（分割畫面 P2+ 開的視窗不能讀寫到 P1 的小地圖）
local function unifiedEngineGet(name, pn)
    pn = pn or 0
    local mm = getSpecificPlayer(pn) and getPlayerMiniMap(pn)
    local api = mm and mm.inner and mm.inner.mapAPI
    return api ~= nil and api:getBoolean(name) or false
end
local function unifiedEngineSet(name, v, pn)
    pn = pn or 0
    local mm = getSpecificPlayer(pn) and getPlayerMiniMap(pn)
    local api = mm and mm.inner and mm.inner.mapAPI
    if api then api:setBoolean(name, v) end
end

-- 篩選 chip 的資料源：items()→{ key, label }；raw＝label 不翻譯（伺服器 zones.json 類別）；
-- get/set 單項、setAll 全選全不選、reset 回預設；icon(it)→Texture|nil, 染色 {r,g,b}|nil（chip 左側
-- 小圖，與地圖同一套貼圖與染色選擇；nil 染色＝原色）。opt＝搜尋與「跳到控制項」的鍵前綴
local function csvChips(opt, items, icon, raw)
    local chips = { opt = opt, items = items, icon = icon, raw = raw }
    function chips.get(it)
        local o = modOptions and modOptions:getOption(opt)
        return not unifiedCsvSet(o and o:getValue() or "")[it.key]
    end
    function chips.set(it, on) unifiedSetFilter(opt, items(), it.key, on) end
    function chips.setAll(list, on) unifiedSetAllFilter(opt, list, on) end
    function chips.reset()
        local o = modOptions and modOptions:getOption(opt)
        if not o then return false end
        o:setValue("-")
        return true
    end
    return chips
end
-- 物種 chip 同時管野生與牲畜；照該物種在地圖上通常的身分染色（預覽的野鹿是野生色，chip 也要一樣）
local WILD_SPECIES = { deer = true, rabbit = true, raccoon = true, rodent = true }
SEC_ANIMALS.chips = csvChips("AnimalSpeciesFilter", function() return ADOTS_SPECIES_UI end, function(def)
    -- 物種小圖與地圖同源（Core.adotsStyleTexture）：物品風格＝彩圖原色；符號風格＝白 glyph 染色
    if not Core.adotsStyleTexture then return nil end
    local tex, asItem = Core.adotsStyleTexture(ADOTS_ART and ADOTS_ART[def.groups[1]],
        getComboIndex("AnimalIconStyle", 1) == 2)
    if asItem or not Core.adotsColor then return tex end
    local c = WILD_SPECIES[def.key] and Core.adotsColor("AnimalWildColor", 2)
        or Core.adotsColor("AnimalLivestockColor", 1)
    return tex, { r = c[1], g = c[2], b = c[3] }
end)
SEC_VEHICLES.chips = csvChips("VehicleCategoryFilter", function() return ADOTS_VEHCAT_UI end)
-- 自訂區域類別是 zones.json 選配欄位——伺服器定義什麼列什麼；MP 區域非同步到貨，資料到了
-- 視窗自動重建（unifiedZoneRefsDirty）。已知取捨：CSV 依「當前可見類別」序列化，已停用但
-- 暫不在清單的類別會被序列化丟出——影響僅「該類別回歸時恢復顯示」
SEC_ZONES.chips = csvChips("ZoneCategoryFilter", function()
    local cats = Core.zoneExternalCategories and Core.zoneExternalCategories() or {}
    local defs = {}
    for i = 1, #cats do defs[i] = { key = cats[i], label = cats[i] } end
    return defs
end, nil, true)
SEC_ZONES.chips.empty = "UI_MinidoracatMiniMap_ZoneNoCats"
-- 資源點 20 類：每類獨立 Cat_<key> 布林選項；POI provider 下一 tick 由簽章偵測到變動重建
-- 第 2 段四組（2026-12-12 定案）：ORDER 裡沒被任何組列到的類別落在最後一組（MapRows.chipGroups）
SEC_POI.chips = { opt = "Cat", block = 2,
    groups = {
        { label = "UI_MinidoracatMiniMap_PoiGroupSupply", keys = { "grocery", "retail", "food", "farm", "gas" } },
        { label = "UI_MinidoracatMiniMap_PoiGroupMedArms",
            keys = { "medical", "pharmacy", "police", "gunstore", "military", "fire" } },
        { label = "UI_MinidoracatMiniMap_PoiGroupTools", keys = { "tools", "outdoor", "industry", "storage", "electronics" } },
        { label = "UI_MinidoracatMiniMap_PoiGroupOther", keys = { "books", "school", "church", "prison" } },
    },
    items = function()
        local order = MinidoracatMiniMapPOICategories and MinidoracatMiniMapPOICategories.ORDER
        local cats = MinidoracatMiniMapPOICategories and MinidoracatMiniMapPOICategories.CATEGORIES
        local out = {}
        if type(order) ~= "table" or type(cats) ~= "table" then return out end
        for i = 1, #order do
            local def = cats[order[i]]
            if def then out[#out + 1] = { key = order[i], label = def.nameKey } end
        end
        return out
    end,
    get = function(it) return getBoolOption("Cat_" .. it.key, true) end,
    set = function(it, on) settingsApply({ id = "Cat_" .. it.key }, on) end,
    setAll = function(list, on)
        if not modOptions then return end
        for i = 1, #list do
            local o = modOptions:getOption("Cat_" .. list[i].key)
            if o then o:setValue(on) end
        end
        studioApply()
    end,
    reset = function()
        local order = MinidoracatMiniMapPOICategories and MinidoracatMiniMapPOICategories.ORDER
        if not (modOptions and type(order) == "table") then return false end
        for i = 1, #order do
            local o = modOptions:getOption("Cat_" .. order[i])
            if o then o:setValue(true) end
        end
        return true
    end,
    -- 列首類別小圖＝面板即圖例：與地圖同一套貼圖與染色（彩色模式全彩原色；單色或彩圖缺檔時染類別色）
    icon = function(it)
        if not Core.poiIconTexture then return nil end
        local tex, isColor = Core.poiIconTexture(it.key, getBoolOption("PoiColorIcons", false))
        if isColor then return tex end
        local cats = MinidoracatMiniMapPOICategories and MinidoracatMiniMapPOICategories.CATEGORIES
        local def = type(cats) == "table" and cats[it.key]
        return tex, def and def.color or { r = 0.7, g = 0.7, b = 0.7 }
    end,
}
-- 作者清單＝原版逐作者隱藏（WorldMapSymbolsV2.setAuthorHidden → 伺服器 hidden_authors.ini，
-- 登入時送回：HiddenAuthors.java:64-99、GameServer.java:2877-2895），本 MOD 不另存；
-- 資料源、可見規則與切換規則在 _RemoteSymbols.lua（缺檔＝清單空白、只剩主開關，以下 Core 函式不會被叫到）。
-- chip 亮＝畫得出來：開著「只看陣營與安全屋」時圈外作者一律顯示關。
-- 20 位以內照舊列出；超過就換成摘要＋「管理作者...」開清單視窗（_RemoteList.lua）；作者不進設定視窗的
-- 總搜尋，找人到清單視窗裡搜（使用者裁定 2026-10-08）
SEC_REMOTE.chips = { opt = "RemoteAuthor", raw = true, empty = "UI_MinidoracatMiniMap_RemoteNoAuthors",
    limit = 20, noSearch = true, more = "UI_MinidoracatMiniMap_RemoteManage",
    items = function(pn) return Core.remoteSymbolAuthors and Core.remoteSymbolAuthors(pn or 0) or {} end,
    get = function(it) return Core.remoteAuthorShown(it) end,
    set = function(it, on, pn) Core.remoteAuthorSet(it.key, on, pn) end,
    setAll = function(list, on) Core.remoteAuthorSetMany(list, on) end,
    summary = function(items)
        local hidden = 0
        for i = 1, #items do
            if Core.remoteSymbolHidden(items[i].key) then hidden = hidden + 1 end
        end
        return getText("UI_MinidoracatMiniMap_RemoteSummary", tostring(#items), tostring(hidden))
    end,
    open = function(win)
        if Core.openRemoteAuthors then Core.openRemoteAuthors(win._playerNum or 0, win) end
    end,
    -- 隱藏名單是伺服器上的原版資料：「重設此分類」只還原兩個開關，不把藏掉的作者放回來
    reset = function() return false end,
}

-- test:addon-settings-callbacks:start
local function addonRead(fn, default, pn)
    if type(fn) ~= "function" then return default end
    local ok, value = pcall(fn, pn)
    if not ok then return default end
    return value
end

local function addonActionEnabled(entry, pn)
    if entry.enabled == nil then return true end
    local ok, value = pcall(entry.enabled, pn)
    return ok and value ~= false
end

local function addonErrorText(err)
    local kind = type(err)
    if kind == "string" then return err end
    if kind == "number" or kind == "boolean" or kind == "nil" then
        return tostring(err)
    end
    return "<non-scalar addon error>"
end

-- addon setter 一律隔離：第三方 set 拋錯只留診斷，不得炸掉設定窗的事件迴圈。
local function addonWrite(entry, value)
    if type(entry.set) ~= "function" then return end
    local ok, err = pcall(entry.set, value)
    if not ok then print("[MinidoracatMiniMap] addon setting failed: " .. addonErrorText(err)) end
end

local function addonSliderText(entry, v)
    local ok, s = pcall(string.format, entry.fmt, v)
    if ok and type(s) == "string" then return s end
    return tostring(v)
end
-- test:addon-settings-callbacks:end

--------------------------------------------------------------------------------
-- 狀態判定（inspector、導覽開關、搜尋結果共用同一份）
--------------------------------------------------------------------------------
-- 控制項為何不能操作（翻譯鍵；nil＝可操作）：inspector、導覽開關、搜尋結果與世界地圖面板共用這一份。
-- 順序：分類閘（sec 選用）→ 資源點房間資料版 → 伺服器鎖定資源版本 → 項目自己的沙盒閘 → 牲畜可見性模式 4 →
-- 沙盒模式 1（offMode：安全屋範圍／名稱、其他玩家朝向、別層標示）→ shAll（範圍與名稱兩個模式都 1，
-- 「顯示在」格：伺服器把安全屋整層關了）
function MapRows.disabledKey(entry, pn, sec)
    local off = "UI_MinidoracatMiniMap_ServerDisabled"
    if sec and sec.gate and not entry.free and sandboxGate(sec.gate, true, pn) == false then return off end
    if entry.minimapOnly and Core.poiSource and Core.poiSource() == "rooms" then
        return "UI_MinidoracatMiniMap_PoiWholeBuildingRooms"
    end
    if entry.poiLock and Core.poiSource then
        local _, locked = Core.poiSource()
        if locked then return "UI_MinidoracatMiniMap_PoiSourceLocked" end
    end
    if entry.gate and sandboxGate(entry.gate, true, pn) == false then return entry.reason or off end
    if entry.livestock and livestockVisibilityMode(pn) == 4 then return "UI_MinidoracatMiniMap_LivestockHiddenBySandbox" end
    local modeFn = entry.offMode and Core[entry.offMode]
    if modeFn and modeFn(pn) == 1 then return entry.reason or off end
    if entry.shAll and Core.safehouseDisplayMode and Core.safehouseDisplayMode(pn) == 1
        and Core.safehouseNameMode and Core.safehouseNameMode(pn) == 1 then
        return "UI_MinidoracatMiniMap_SafehouseHiddenBySandbox"
    end
    return nil
end
local function entryEnabled(entry, pn, sec)
    return MapRows.disabledKey(entry, pn, sec) == nil
end
local function sectionEnabled(sec, pn)
    return not sec.gate or sandboxGate(sec.gate, true, pn) ~= false
end
-- 主開關值：單鍵讀該 option；有 members 者＝成員 OR
local function studioMasterValue(entry)
    if entry.members then
        for i = 1, #entry.members do
            local member = entry.members[i]
            if getBoolOption(member.id, member.default == true) then return true end
        end
        return false
    end
    return getBoolOption(entry.id, entry.default == true)
end
-- 主開關寫入：members 全部寫完後 apply 一次。關＝全清；開＝每個成員寫自己的 on（缺＝開）——
-- 「顯示在」格靠它回到預設的地圖（例：殭屍只開小地圖）
local function studioMasterSet(entry, value)
    if not entry.members then return settingsApply(entry, value) end
    if not modOptions then return end
    for i = 1, #entry.members do
        local member = entry.members[i]
        local option = modOptions:getOption(member.id)
        if option then option:setValue(value == true and member.on ~= false) end
    end
    studioApply()
end

--------------------------------------------------------------------------------
-- 重設此分類：本分類的 ModOptions 寫回預設後 apply＋save；原版引擎選項不動（另做快照還原）
--------------------------------------------------------------------------------
local function studioResetId(id, value)
    if not modOptions then return false end
    local option = modOptions:getOption(id)
    if not option then return false end
    option:setValue(value)
    return true
end

local function studioResetList(list)
    local changed = false
    if not list then return false end
    for i = 1, #list do
        local entry = list[i]
        if entry.set then
            if entry.get() ~= entry.default then entry.set(entry.default) end
        elseif not entry.engine and entry.id and entry.default ~= nil then
            if studioResetId(entry.id, entry.default) then changed = true end
        end
    end
    return changed
end

local function studioSnapshotEngineStates()
    local states = {}
    for pn = 0, 3 do
        local playerObj = getSpecificPlayer(pn)
        if playerObj and getPlayerMiniMap(pn) then
            states[#states + 1] = { pn = pn,
                isometric = unifiedEngineGet("Isometric", pn),
                symbols = unifiedEngineGet("Symbols", pn) }
        end
    end
    return states
end

local function studioRestoreEngineStates(states)
    for i = 1, #states do
        local state = states[i]
        unifiedEngineSet("Isometric", state.isometric, state.pn)
        unifiedEngineSet("Symbols", state.symbols, state.pn)
    end
end

-- 回 true＝寫了 ModOptions（呼叫端已 apply＋save）
local function studioResetSection(sec, pn)
    if not sec or sec.noReset then return false end
    local changed = false
    if sec.addon then
        local spec = sec.addon
        for i = 1, #spec.ticks do
            local entry = spec.ticks[i]
            -- default nil＝addon 沒宣告預設：不知道該還原成什麼，就不動（v5）
            if entry.default ~= nil then addonWrite(entry, entry.default) end
        end
        for i = 1, #spec.combos do addonWrite(spec.combos[i], spec.combos[i].default or 1) end
        for i = 1, #spec.sliders do addonWrite(spec.sliders[i], spec.sliders[i].default) end
        -- 圖層值由本 MOD 存 MarkerLayers（_Markers 自行 setValue＋apply＋save）
        if #spec.layers > 0 and Core.resetMarkerLayers then Core.resetMarkerLayers(sec.owner) end
        return false
    end
    if sec.id == "admin" then
        -- 只清本機旗標（依 facade 契約連帶清隱私）。刻意不碰沙盒、也不進 apply 路徑：
        -- 這兩個值不在 ModOptions，「重設此分類」更不該把全服政策一起改掉
        if Policy then Policy.setLocalTactical(pn, false) end
        return false
    end
    local master = sec.master
    if master then
        if master.members then changed = studioResetList(master.members)
        elseif studioResetId(master.id, master.default) then changed = true end
    end
    -- 「顯示在」各格回預設（有分類開關的分類上面已重設過同一批，再寫一次同值無妨）
    local maps = sec.maps
    if maps then
        for i = 1, #maps do
            if studioResetList(maps[i].cells) then changed = true end
        end
    end
    local lists = { sec.ticks, sec.combos, sec.sliders, sec.nameTicks, sec.nameSliders, sec.distance }
    for i = 1, 6 do
        if studioResetList(lists[i]) then changed = true end
    end
    if sec.chips and sec.chips.reset() then changed = true end
    -- 小地圖視窗：拖曳縮放寫入的自訂尺寸一併清掉（同「恢復預設尺寸」）
    if sec.id == "window" and studioResetId("CustomSize", "") then changed = true end
    if changed and modOptions then
        -- apply() 目前只重建／套用 P0，但 reset 可由任一 split-screen 玩家觸發。
        -- 快照所有現存 local mini-map，避免 P2 操作後 P0 的原生 flags 被連帶改寫。
        local engineStates = studioSnapshotEngineStates()
        studioApply()
        studioRestoreEngineStates(engineStates)
    end
    return changed
end

--------------------------------------------------------------------------------
-- 分類組成：四組（地圖圖層／視窗與操作（含清爽模式）／擴充功能／管理員），群組內建分類順序固定；
-- 擴充與管理員組依 (order, seq) 排，visible(pn) 明確回 false 才藏（拋錯＝顯示、log 一次）
--------------------------------------------------------------------------------
-- test:settings-studio-groups:start
local function addonVisible(sec, pn)
    local fn = sec.addon.visible
    if not fn then return true end
    local ok, v = pcall(fn, pn)
    if not ok then
        if not sec.visibleErrLogged then
            sec.visibleErrLogged = true
            print("[MinidoracatMiniMap] settings section visible() error ("
                .. tostring(sec.id) .. "): " .. tostring(v))
        end
        return true
    end
    return v ~= false
end

-- 插入排序（份數極少）：依 (order, seq)
local function sortSections(list)
    for i = 2, #list do
        local s = list[i]
        local j = i - 1
        while j >= 1 and (list[j].order > s.order or (list[j].order == s.order and list[j].seq > s.seq)) do
            list[j + 1] = list[j]
            j = j - 1
        end
        list[j + 1] = s
    end
end

-- 回 groups（{ title, items }，空組略過）與攤平的分類清單（導覽順序）
local function studioSections(pn)
    local addons, admins = {}, {}
    if SEC_ZONES.present then addons[#addons + 1] = SEC_ZONES end
    if SEC_MAPPACK.present then addons[#addons + 1] = SEC_MAPPACK end
    for i = 1, #addonSectionOrder do
        local sec = addonSectionOrder[i]
        if addonVisible(sec, pn) then
            if sec.group == "admin" then admins[#admins + 1] = sec else addons[#addons + 1] = sec end
        end
    end
    sortSections(addons)
    sortSections(admins)
    if adminSectionEligible(pn) then table.insert(admins, 1, SEC_ADMIN) end
    -- mpOnly 分類（其他玩家標記）單機不列：單機沒有別人的標記
    local layers = {}
    for i = 1, #LAYER_SECTIONS do
        local sec = LAYER_SECTIONS[i]
        if not (sec.mpOnly and not isClient()) then layers[#layers + 1] = sec end
    end
    local groups, flat = {}, {}
    local all = {
        { title = "UI_MinidoracatMiniMap_GroupLayers", items = layers },
        { title = "UI_MinidoracatMiniMap_GroupWindow", items = WINDOW_SECTIONS },
        { title = "UI_MinidoracatMiniMap_GroupAddons", items = addons },
        { title = "UI_MinidoracatMiniMap_GroupAdmin", items = admins },
    }
    for g = 1, #all do
        if #all[g].items > 0 then
            groups[#groups + 1] = all[g]
            for i = 1, #all[g].items do flat[#flat + 1] = all[g].items[i] end
        end
    end
    return groups, flat
end
-- test:settings-studio-groups:end

--------------------------------------------------------------------------------
-- 搜尋：在已翻譯的標籤上做 trim＋lower 的純文字子字串比對；索引項依分類順序
--------------------------------------------------------------------------------
-- test:settings-studio-query:start
local function studioNormalizeQuery(text)
    return (tostring(text or ""):match("^%s*(.-)%s*$") or ""):lower()
end
local function studioQuery(index, text)
    local q = studioNormalizeQuery(text)
    if q == "" then return nil end
    local out = {}
    for i = 1, #index do
        if index[i].low:find(q, 1, true) then out[#out + 1] = index[i] end
    end
    return out
end
-- test:settings-studio-query:end

-- key＝inspector 控制項的 _findKey（跳到分類後捲到它）
local function studioIndexAdd(index, sec, labelKey, kind, mode, entry, key, raw)
    local label = raw and labelKey or (getTextOrNull(labelKey) or labelKey)
    index[#index + 1] = { sec = sec, label = label, low = label:lower(),
        kind = kind or "navigate", mode = mode, entry = entry, key = key }
end
local function studioIndexEntries(index, sec, list, kind, mode)
    if not list then return end
    for i = 1, #list do
        local e = list[i]
        if not (e.mpOnly and not isClient()) and not (e.spOnly and isClient()) then
            studioIndexAdd(index, sec, e.label, kind, kind == "boolean" and (e.engine and "engine" or mode) or nil,
                e, e.id)
        end
    end
end

local PERF_ITEMS -- 效能說明項目（定義在下方版面段）

local function studioBuildIndex(list)
    local index = {}
    for i = 1, #list do
        local sec = list[i]
        studioIndexAdd(index, sec, sec.label, "category")
        local spec = sec.addon
        if spec then
            studioIndexEntries(index, sec, spec.ticks, "boolean", "addon")
            studioIndexEntries(index, sec, spec.combos, "navigate")
            studioIndexEntries(index, sec, spec.sliders, "navigate")
            studioIndexEntries(index, sec, spec.actions, "navigate")
            for j = 1, #spec.layers do
                studioIndexAdd(index, sec, spec.layers[j].label, "navigate", nil, nil, "layer:" .. spec.layers[j].id)
            end
        elseif sec == SEC_ADMIN then
            -- 只收 navigate：搜尋結果列沒有版面承載「伺服器允許＋主開關已開」這層閘門，
            -- 直接給 checkbox 會做出點了沒反應的開關
            studioIndexAdd(index, sec, "UI_MinidoracatMiniMap_AdminTactical", "navigate")
            studioIndexAdd(index, sec, "UI_MinidoracatMiniMap_AdminPrivacy", "navigate")
        elseif sec == SEC_PERF then
            for j = 1, #PERF_ITEMS do studioIndexAdd(index, sec, PERF_ITEMS[j].name, "navigate") end
        else
            -- 有 members 的主開關，成員本來就各有一顆（「顯示在」格或 tick；同一 option 不給兩顆不同步的 checkbox）
            if sec.master and not sec.master.members then
                studioIndexAdd(index, sec, sec.master.label, "boolean", "mod", sec.master, sec.master.id)
            end
            -- 「顯示在」每格各一項，標籤寫明哪張地圖（搜「世界地圖」就列出全部世界地圖格；mpOnly 格自己帶旗標）
            local maps = sec.maps
            if maps then
                for j = 1, #maps do studioIndexEntries(index, sec, maps[j].cells, "boolean", "mod") end
            end
            studioIndexEntries(index, sec, sec.ticks, "boolean", "mod")
            if sec.chips and not sec.chips.noSearch then
                local items = sec.chips.items()
                for j = 1, #items do
                    studioIndexAdd(index, sec, items[j].label, "navigate", nil, nil,
                        sec.chips.opt .. ":" .. items[j].key, sec.chips.raw)
                end
            end
            studioIndexEntries(index, sec, sec.combos, "navigate")
            studioIndexEntries(index, sec, sec.sliders, "navigate")
            studioIndexEntries(index, sec, sec.nameTicks, "boolean", "mod")
            studioIndexEntries(index, sec, sec.nameSliders, "navigate")
            studioIndexEntries(index, sec, sec.distance, "navigate")
            if sec == SEC_WINDOW then
                studioIndexAdd(index, sec, "UI_MinidoracatMiniMap_ResetSize", "navigate", nil, nil, "ResetSize")
            elseif sec == Core.cleanSection then
                -- 本座位暫時開關不是設定值：只給跳轉，不給搜尋結果列一顆勾選
                studioIndexAdd(index, sec, "UI_MinidoracatMiniMap_CleanEnable", "navigate", nil, nil, "CleanEnable", false)
            elseif sec == SEC_ZONES then
                for j = 1, #registeredZoneActions do
                    studioIndexAdd(index, sec, registeredZoneActions[j].labelKey, "navigate", nil, nil, "zoneAction:" .. j)
                end
            end
        end
    end
    return index
end

local function studioBoolValue(hit, pn)
    if hit.mode == "engine" then return unifiedEngineGet(hit.entry.id, pn) end
    if hit.mode == "addon" then
        return addonRead(hit.entry.get, hit.entry.default == true) == true
    end
    if hit.entry.get then return hit.entry.get() end
    return getBoolOption(hit.entry.id, hit.entry.default == true)
end

--------------------------------------------------------------------------------
-- 效果預覽（UI.Preview 每幀呼叫 draw(self, x, y, w, h)；self＝預覽元件）：一律呼叫地圖
-- 本身的畫法（Core.drawZombieDot／adotsDrawIcon／drawZoneIcon／drawSafehouseAt／drawPlaceAt／
-- drawMarkerAt），每幀只讀現值；樣本在建窗時備好掛在元件上（self._pv），繪製路徑不配置
-- table／closure。ISUIElement 的 drawRect／drawTextureScaled／drawLine／drawText 都是元件
-- 相對座標（Java 端自加絕對位置），所以地圖 helper 直接以預覽元件當 inner 畫即可。
--------------------------------------------------------------------------------
local PV_ZOMBIE_PTS = { 0.10, 0.30, 0.16, 0.62, 0.22, 0.40, 0.44, 0.66, 0.50, 0.36,
    0.56, 0.58, 0.76, 0.28, 0.82, 0.62, 0.90, 0.44 }
local PV_ZONE_PLAIN = {} -- 預覽用 zone 表（不帶 basement，不觸發提示）
local PV_POI_KEYS = { "military", "medical", "grocery", "gas" }

-- 有登記 NPC MOD 且分色生效（Core.npcColor 不是 nil）時，第 3、5、7、9 顆依序畫成各 tag 的顏色（每個 tag 一顆）
local function previewZombie(self, x, y, w, h)
    local c = Core.zdotsColor()
    local nc = Core.npcColor and Core.npcColor(self._pn or 0)
    local size = getSliderValue("ZombieDotSize", 3, 1, 16)
    local af = getSliderValue("ZombieDotAlpha", 100, 10, 100) / 100
    for i = 1, #PV_ZOMBIE_PTS, 2 do
        -- 第 k 顆（k＝(i+1)/2）是 tag (k-1)/2：i＝5、9、13、17 → tag 1-4
        local dc = nc and (i - 1) % 4 == 0 and nc[(i - 1) / 4] or c
        Core.drawZombieDot(self, x + w * PV_ZOMBIE_PTS[i], y + h * PV_ZOMBIE_PTS[i + 1], size, dc, af)
    end
end

local function previewAnimals(self, x, y, w, h)
    local styleItem = getComboIndex("AnimalIconStyle", 1) == 2
    local size = getSliderValue("AnimalIconSize", 16, 8, 48)
    local af = getSliderValue("AnimalIconAlpha", 100, 10, 100) / 100
    local wildC = Core.adotsColor("AnimalWildColor", 2)
    local liveC = Core.adotsColor("AnimalLivestockColor", 1)
    local names = getBoolOption("AnimalNames", false)
    local tz = Core.mapTextZoom()
    local nameTh = getTextManager():getFontHeight(UIFont.Small) * tz
    local half = math.floor(size / 2)
    local samples = self._pv
    for i = 1, #samples do
        local a = samples[i]
        local ux = x + w * a.fx - half
        local uy = y + h * 0.36 - half
        local tex, asItem = Core.adotsStyleTexture(a.art, styleItem)
        if tex then
            Core.adotsDrawIcon(self, tex, asItem, ux, uy, size, a.wild and wildC or liveC, a.wild, wildC, af)
        end
        if names then Core.adotsDrawName(self, a.name, ux, uy, half, size, tz, nameTh, af) end
    end
end

local function previewVehicles(self, x, y, w, h)
    local tex = Core.adotsVehTexture()
    if not tex then return end
    local size = getSliderValue("VehicleIconSize", 16, 8, 48)
    local af = getSliderValue("VehicleIconAlpha", 100, 10, 100) / 100
    local c = Core.adotsColor("VehicleIconColor", 4)
    local half = math.floor(size / 2)
    for i = 1, 3 do
        Core.adotsDrawGlyph(self, tex, x + w * i / 4 - half, y + h / 2 - half, size, c[1], c[2], c[3], af)
    end
end

local function previewPoi(self, x, y, w, h)
    local s = getSliderValue("PoiIconSize", 18, 8, 48)
    local ia = getSliderValue("PoiIconAlpha", 100, 10, 100) / 100
    local icons = self._pv
    local n = #icons
    for i = 1, n do
        Core.drawZoneIcon(self, PV_ZONE_PLAIN, icons[i], x + w * i / (n + 1) - s / 2, y + h / 2 - s / 2, s, ia)
    end
end

local function previewSafehouse(self, x, y, w, h)
    local iconSize = getSliderValue("SafehouseIconSize", 16, 8, 48)
    local x1, y1, x2, y2 = x + w * 0.25, y + 4, x + w * 0.75, y + h - 4
    Core.drawSafehouseAt(self, x1, y1, x2, y1, x2, y2, x1, y2, 0.25, 0.95, 0.35,
        getBoolOption("Safehouses", true), getBoolOption("SafehouseIcons", true),
        getBoolOption("SafehouseNames", true) and self._pv or nil, iconSize, Core.mapTextZoom())
end

local function previewPlaces(self, x, y, w, h)
    local size = Core.markerIconSize()
    local cy = y + h * 0.38
    -- 自己的朝向箭頭與扇形樣本（朝右上）：和地圖同一組函式；家與收藏兩格都關時照畫
    if getBoolOption("PlayerCone", true) then
        local c = Core.FACING_COLORS.self
        Core.drawFacingConeUI(self, x + w * 0.5, cy, 0.7071, -0.7071, math.min(size * Core.FACING_CONE_LEN, h * 0.5),
            c[4], c[5], c[6], 0.85)
    end
    if getBoolOption("PlayerFacing", true) then
        Core.drawFacingArrow(self, x + w * 0.5, cy, 0.7071, -0.7071, size)
    end
    if not Core.layerOn("places") then return end -- 兩張地圖都不畫＝家與收藏樣本空白
    local p = self._pv
    local tz = Core.mapTextZoom()
    local lblH = getTextManager():getFontHeight(UIFont.Small) * tz
    Core.drawPlaceAt(self, true, x + w * 0.3, cy, size, p.home, p.homeW, tz, lblH, nil)
    Core.drawPlaceAt(self, false, x + w * 0.7, cy, size, p.pin, p.pinW, tz, lblH, nil)
end

local function previewZones(self, x, y, w, h)
    local p = self._pv
    local tz = Core.mapTextZoom()
    local cx, cy = x + w / 2, y + h / 2
    local s = getSliderValue("ZoneIconSize", 18, 8, 48)
    if p.zone then
        Core.drawZoneIcon(self, p.zone, p.zone.icon, cx - s / 2, cy - s / 2 - 8, s,
            getSliderValue("PoiIconAlpha", 100, 10, 100) / 100)
    elseif Core.drawClippedEdge then
        local x1, y1, x2, y2 = x + w * 0.25, y + 4, x + w * 0.75, y + h - 4
        Core.drawClippedEdge(self, x1, y1, x2, y1, 0.6, 0.8, 1, 0.9)
        Core.drawClippedEdge(self, x2, y1, x2, y2, 0.6, 0.8, 1, 0.9)
        Core.drawClippedEdge(self, x2, y2, x1, y2, 0.6, 0.8, 1, 0.9)
        Core.drawClippedEdge(self, x1, y2, x1, y1, 0.6, 0.8, 1, 0.9)
    end
    if getBoolOption("ZoneNames", true) then
        local tw = p.nameW * tz
        local th = getTextManager():getFontHeight(UIFont.Small) * tz
        Core.drawZoneName(self, p.name, cx - tw / 2, p.zone and (cy + s / 2 - 4) or (cy - th / 2), tw, th, tz)
    end
end

-- addon 圖層：用 addon 登記的範例標記，左半＝小地圖、右半＝世界地圖（各自的顯示與名稱開關）
local function previewLayer(self, x, y, w, h)
    local prefs = Core.markerLayer(self._owner, self._layerId)
    local m = self._pv
    if not (prefs and m and m.texture) then return end
    local row = self._sizeRow
    local size = row and row:getValue() or prefs.size
    local tz = Core.mapTextZoom()
    local names = prefs.names
    if prefs.show.mini then
        Core.drawMarkerAt(self, m, x + w * 0.25, y + h / 2, "mini", size,
            (not names or names.mini) and self._label or nil, tz)
    end
    if prefs.show.world then
        Core.drawMarkerAt(self, m, x + w * 0.68, y + h / 2, "world", size,
            (not names or names.world) and self._label or nil, tz)
    end
end

-- 建窗時備樣本（每次重建一次；不在繪製路徑）
local function previewSamples(sec, pv)
    local tm = getTextManager()
    if sec == SEC_ANIMALS then
        local samples = {}
        local want = { { key = "deer", wild = true, fx = 0.3 }, { key = "cow", wild = false, fx = 0.7 } }
        for i = 1, #want do
            local def
            for j = 1, #ADOTS_SPECIES_UI do
                if ADOTS_SPECIES_UI[j].key == want[i].key then def = ADOTS_SPECIES_UI[j] end
            end
            def = def or ADOTS_SPECIES_UI[i]
            if def then
                samples[#samples + 1] = { art = ADOTS_ART and ADOTS_ART[def.groups[1]], wild = want[i].wild,
                    fx = want[i].fx, name = getText(def.label) }
            end
        end
        pv._pv = samples
    elseif sec == SEC_POI then
        local icons = {}
        local cats = MinidoracatMiniMapPOICategories and MinidoracatMiniMapPOICategories.CATEGORIES
        local colorMode = getBoolOption("PoiColorIcons", false)
        for i = 1, #PV_POI_KEYS do
            local def = type(cats) == "table" and cats[PV_POI_KEYS[i]]
            local tex, isColor
            if def and Core.poiIconTexture then tex, isColor = Core.poiIconTexture(PV_POI_KEYS[i], colorMode) end
            if tex then
                local c = def.color or { r = 0.7, g = 0.7, b = 0.7 }
                icons[#icons + 1] = { tex = tex, r = isColor and 1 or c.r, g = isColor and 1 or c.g,
                    b = isColor and 1 or c.b }
            end
        end
        pv._pv = icons
    elseif sec == MapRows.TINT then
        local rows = {}
        for i = 1, #Core.CLEARED_STATES do
            local state = Core.CLEARED_STATES[i]
            if state[1] ~= 3 or isClient() then rows[#rows + 1] = { state[1], getText(state[2]) } end -- 3＝隊友的
        end
        pv._pv = rows
    elseif sec == SEC_SAFEHOUSE then
        pv._pv = getText("UI_MinidoracatMiniMap_SecSafehouse")
    elseif sec == SEC_PLACES then
        local home = getText("UI_MinidoracatMiniMap_PlaceHome")
        local pin = string.format("%d, %d", 10624, 9856) -- 未命名收藏點＝座標（同 _Places labelOf）
        pv._pv = { home = home, homeW = tm:MeasureStringX(UIFont.Small, home),
            pin = pin, pinW = tm:MeasureStringX(UIFont.Small, pin) }
    elseif sec == SEC_ZONES then
        -- 第一個帶圖標的外部 zone（provider 快取只讀不改）；沒有就畫框＋分類名
        local zone, name
        for i = 1, #registeredZoneProviders do
            local p = registeredZoneProviders[i]
            if not p.internal and not zone then
                local ok, zones = pcall(p.fn)
                if ok and type(zones) == "table" then
                    for j = 1, #zones do
                        local z = rawget(zones, j)
                        if type(z) == "table" and type(z.icon) == "table" and z.icon.tex then
                            zone = z
                            break
                        end
                    end
                end
            end
        end
        name = zone and type(zone.name) == "string" and zone.name ~= "" and zone.name
            or getText("UI_MinidoracatMiniMap_SecZones")
        pv._pv = { zone = zone, name = name, nameW = tm:MeasureStringX(UIFont.Small, name) }
    end
end

local PREVIEWS = {
    [SEC_ZOMBIE] = previewZombie, [SEC_ANIMALS] = previewAnimals, [SEC_VEHICLES] = previewVehicles,
    [SEC_POI] = previewPoi, [SEC_SAFEHOUSE] = previewSafehouse, [SEC_PLACES] = previewPlaces,
    [SEC_ZONES] = previewZones,
    -- 自訂道路：畫法在 _RoadDraw.lua（地圖同一套）；還沒載入就留空
    [MapRows.ROADS] = function(self, x, y, w, h)
        if Core.drawRoadsPreview then Core.drawRoadsPreview(self, x, y, w, h) end
    end,
    -- 房子上色：每種狀態一列，色塊＋名稱（色塊畫法在 _Tint.lua，跟著「翻完的顏色」換）
    [MapRows.TINT] = function(self, x, y, w, h)
        local rows, tz = self._pv, Core.mapTextZoom()
        local rowH = (h - 8) / #rows
        local sh = rowH - 8
        local dy = 4 + (rowH - getTextManager():getFontHeight(UIFont.Small) * tz) / 2
        for i = 1, #rows do
            local ry = y + (i - 1) * rowH
            Core.tintSwatch(self, rows[i][1], x + 10, ry + 8, sh * 1.6, sh, 0.85)
            Core.drawMapText(self, rows[i][2], x + 20 + sh * 1.6, ry + dy, 1, 1, 1, 0.95, UIFont.Small, tz)
        end
    end,
}

--------------------------------------------------------------------------------
-- 版面元件：框架元件（Checkbox／Dropdown／SliderRow／Button／Preview）＋一個純繪字的
-- TextBlock（標題、說明段落、分隔線、圖層區塊外框；不可聚焦）。ctx＝單次 inspector 建構
-- 的游標（x／y／w 為 ScrollPanel 內容座標），put() 同時記錄元件供下次重建移除。
-- ctx.font＝視窗字型（studioFont：大畫面用 Medium），所有內文元件與量字都用它
--------------------------------------------------------------------------------
local GAP = 6
local LAYER_SIZE = { min = 8, max = 48, step = 1, fmt = "%dpx" } -- addon 圖層大小（MarkerLayers 夾同範圍）
local ORANGE = { r = 0.95, g = 0.55, b = 0.25, a = 1 }
local TextBlock -- ISPanel 子類（第一次建窗時 derive：載入期不依賴原版 ISUI 已載入）

local function textBlockPrerender(self)
    local frame = self._frame
    if frame then
        local Skin = self._skin
        Skin.border(self, 0, 0, self.width, self.height, frame, Skin.shapeOf(self._theme, "control"), 1)
    end
    local rule = self._rule
    if rule then self:drawRect(0, 0, self.width, 1, (rule.a or 1) * 0.5, rule.r, rule.g, rule.b) end
    local lines, c = self._lines, self._color
    if lines then
        for i = 1, #lines do
            self:drawText(lines[i], 0, (i - 1) * self._lineH, c.r, c.g, c.b, c.a or 1, self._font)
        end
    end
    local right = self._right
    if right then
        local rc = self._rightColor
        self:drawText(right, self.width - self._rightW, 0, rc.r, rc.g, rc.b, rc.a or 1, self._font)
    end
    -- 框架圖示（鎖頭）：_icons＝UI.Icons，缺席時 _icon 不設
    local icon = self._icon
    if icon then self._icons.draw(self, icon, self._iconX, self._iconY, self._iconS, self._iconC, nil) end
end

local function newTextBlock(x, y, w, h)
    if not TextBlock then
        TextBlock = ISPanel:derive("MinidoracatMiniMapSettingsText")
        TextBlock.prerender = textBlockPrerender
    end
    local o = TextBlock:new(x, y, w, h)
    o.background = false
    o:initialise()
    return o
end

local function put(ctx, el)
    ctx.panel:addChild(el)
    local els = ctx.win._inspectorEls
    els[#els + 1] = el
    return el
end
local function advance(ctx, el)
    ctx.y = ctx.y + el.height + GAP
    return el
end

-- 說明段落（UI.Text.wrap 斷行：CJK 禁則與 UTF-16 安全由框架負責）
local function addNote(ctx, text, color, indent)
    indent = indent or 0
    local lines = ctx.UI.Text.wrap(text, ctx.w - indent, ctx.font)
    local tb = newTextBlock(ctx.x + indent, ctx.y, ctx.w - indent, math.max(1, #lines) * ctx.lineH)
    tb._lines, tb._font, tb._lineH = lines, ctx.font, ctx.lineH
    tb._color = color or ctx.colors.textMuted
    return advance(ctx, put(ctx, tb))
end

-- 一行文字（截字）；回 TextBlock，不推進游標
local function textLine(ctx, x, y, w, text, font, color)
    font = font or ctx.font
    local fh = getTextManager():getFontHeight(font)
    local tb = newTextBlock(x, y, w, fh)
    tb._lines, tb._font, tb._lineH = { ctx.UI.Text.fit(text, w, font) }, font, fh
    tb._color = color or ctx.colors.text
    return put(ctx, tb)
end

local function addDivider(ctx)
    local tb = newTextBlock(ctx.x, ctx.y + 2, ctx.w, 4)
    tb._rule = ctx.colors.border
    put(ctx, tb)
    ctx.y = ctx.y + 8
end

-- 部分停用：停用的列下面寫原因（MapRows.disabledKey）；同一原因一頁只寫一次，整頁被伺服器關掉時頁首鎖框已寫
function MapRows.reason(ctx, key)
    if key and not ctx.locked and not ctx.noted[key] then
        ctx.noted[key] = true
        addNote(ctx, getText(key), ORANGE)
    end
end

-- 鎖頭圖示掛到 TextBlock（框架沒有 UI.Icons 時不畫）
function MapRows.lockIcon(ctx, tb, x, y, size, color)
    tb._icons = ctx.UI.Icons
    if tb._icons then tb._icon, tb._iconX, tb._iconY, tb._iconS, tb._iconC = "lock", x, y, size, color end
end

-- 整個分類被伺服器沙盒關掉（設計稿 settings-locked）：橘框＋鎖頭＋原因，下一行說玩家的設定會保留
function MapRows.lockBox(ctx)
    local x0, w0, s = ctx.x, ctx.w, ctx.fontH
    local frame = newTextBlock(x0, ctx.y, w0, 10)
    frame._frame, frame._skin, frame._theme = ORANGE, ctx.UI.Skin, ctx.win.theme
    MapRows.lockIcon(ctx, frame, 8, 8, s, ORANGE)
    put(ctx, frame)
    ctx.x, ctx.w = x0 + 8, w0 - 16
    ctx.y = ctx.y + 8
    addNote(ctx, getText("UI_MinidoracatMiniMap_ServerDisabled"), ORANGE, s + 6)
    addNote(ctx, getText("UI_MinidoracatMiniMap_StudioLockedKeep"), ctx.colors.text, s + 6)
    ctx.x, ctx.w = x0, w0
    frame:setHeight(ctx.y - GAP + 8 - frame.y)
    ctx.y = frame.y + frame.height + GAP
end

-- 整頁鎖定：這一頁從 first 起已建的控制項全部停用（文字區塊除外）；之後才加的「重設此分類」照常可按
function MapRows.lockAll(ctx, first)
    local els = ctx.win._inspectorEls
    for i = first, #els do
        local el = els[i]
        if getmetatable(el) ~= TextBlock and el.setEnabled and not (el._entry and el._entry.free) then
            el:setEnabled(false)
        end
    end
end

local function tooltipFor(entry)
    if entry.tooltip then return getText(entry.tooltip) end
    return getTextOrNull(entry.label .. "_tooltip")
end

local function addCheckbox(ctx, label, checked, onChange, tooltip, indent)
    indent = indent or 0
    local box = ctx.UI.Checkbox.new{ x = ctx.x + indent, y = ctx.y, width = ctx.w - indent, label = label,
        checked = checked == true, target = ctx.win, onChange = onChange, tooltip = tooltip, font = ctx.font }
    return advance(ctx, put(ctx, box))
end

local function addButton(ctx, title, onClick, tooltip, width, x)
    local btn = ctx.UI.Button.new{ x = x or ctx.x, y = ctx.y, width = width, title = title,
        target = ctx.win, onClick = onClick, tooltip = tooltip, font = ctx.font }
    return put(ctx, btn)
end

-- 標籤欄＋下拉（UI.Dropdown；options id＝1 起的索引，與 ModOptions combobox 索引同義）
local function addDropdown(ctx, labelText, items, selected, onChange, tooltip)
    local h = ctx.fontH + 10
    textLine(ctx, ctx.x, ctx.y + math.floor((h - ctx.fontH) / 2), ctx.labelW, labelText)
    local options = {}
    for j = 1, #items do options[j] = { id = j, label = getText(items[j]) } end
    local dd = ctx.UI.Dropdown.new{ x = ctx.x + ctx.labelW + 8, y = ctx.y, width = ctx.w - ctx.labelW - 8,
        height = h, options = options, selected = selected, target = ctx.win, onChange = onChange,
        tooltip = tooltip, font = ctx.font }
    return advance(ctx, put(ctx, dd))
end

local function addSliderRow(ctx, labelText, entry, value, format, onChange, cap, tooltip)
    local row = ctx.UI.SliderRow.new{ x = ctx.x, y = ctx.y, width = ctx.w, label = labelText,
        labelWidth = ctx.labelW, min = entry.min, max = entry.max, step = entry.step, value = value,
        format = format, zeroLabel = entry.zeroLabel and getText(entry.zeroLabel) or nil, cap = cap,
        tooltip = tooltip, target = ctx.win, onChange = onChange, font = ctx.font }
    return advance(ctx, put(ctx, row))
end

-- 「顯示在」一列：左側標籤（放不下截字）＋靠右兩顆 chip（[1] 小地圖、[2] 世界地圖），active／tips 同序。
-- 回兩顆鈕，呼叫端掛欄位。chip 先 put 再移位：原版沒有父元件時會把位置夾在螢幕內（ISUIElement.lua:188-220）
function MapRows.add(ctx, label, active, onClick, tips)
    local h = ctx.fontH + 8
    local btns = {}
    local right = ctx.x + ctx.w
    for i = 2, 1, -1 do
        local btn = ctx.UI.Button.new{ x = ctx.x, y = ctx.y, height = h, title = getText(MapRows.CHIPS[i]),
            style = "chip", active = active[i] == true, target = ctx.win, onClick = onClick,
            tooltip = tips and tips[i] or nil, font = ctx.font }
        put(ctx, btn)
        right = right - btn.width
        btn:setX(right)
        right = right - 4
        btns[i] = btn
    end
    textLine(ctx, ctx.x, ctx.y + math.floor((h - ctx.fontH) / 2), math.max(1, right - ctx.x - 4), label)
    ctx.y = ctx.y + h + GAP
    return btns
end

--------------------------------------------------------------------------------
-- 控制項回呼（target＝視窗）。會改版面的變動（重建）一律延到下一幀的視窗 prerender，
-- 不在元件自己的事件處理中途拆掉它
--------------------------------------------------------------------------------
local function studioMarkDirty(win) win._dirty = true end
local function studioNavRefresh(win) if win._nav then win._nav:refresh() end end

-- 標題列主開關與導覽開關同值：改了其一，另一個跟著（inspector 有成員勾選時重建）
local function studioSyncMaster(win, entry)
    local box = win._headerBox
    if box and box._sec and box._sec.master then
        local master = box._sec.master
        local isMember = entry == master
        if master.members then
            for i = 1, #master.members do
                if master.members[i] == entry then isMember = true end
            end
        end
        if isMember then box:setChecked(studioMasterValue(master), true) end
    end
    studioNavRefresh(win)
end

local function onModTick(win, checked, box)
    local entry = box._entry
    if entry.engine then
        unifiedEngineSet(entry.id, checked, win._playerNum or 0)
    else
        settingsApply(entry, checked)
    end
    if entry.rebuild then studioMarkDirty(win) end
    studioSyncMaster(win, entry)
end

-- 內建「顯示在」chip：寫自己那格；標題列與導覽列的分類開關跟著（格是分類開關的成員）
function MapRows.onChip(win, btn)
    local on = not btn:isActive()
    settingsApply(btn._entry, on)
    btn:setActive(on)
    studioSyncMaster(win, btn._entry)
    MapRows.shownOnText(win)
end

local function onModCombo(win, id, dd)
    settingsApply(dd._entry, id)
    if dd._entry.rebuild then studioMarkDirty(win) end
end

-- 內建滑條：拖曳中只寫記憶體值（繪製端每幀讀值＝即時預覽），放開滑鼠才落盤（視窗 prerender
-- 見 _saveDirty；避免拖曳中高頻檔案 IO）。鍵盤／手把一步一寫，同樣在下一幀落盤
local function onModSlider(win, value, row)
    local opt = modOptions and modOptions:getOption(row._entry.id)
    if opt then opt:setValue(value) end -- 同步 ESC 頁元件（ModOptions.lua slider setValue）
    win._saveDirty = true
end

local function onMasterBox(win, checked, box)
    studioMasterSet(box._sec.master, checked)
    studioNavRefresh(win)
    if box._sec.master.members then studioMarkDirty(win) end
end

local function onChip(win, btn)
    local on = not btn:isActive()
    btn._chips.set(btn._chip, on, win._playerNum or 0)
    btn:setActive(on)
    MapRows.chipCount(win)
end
local function onChipsAll(win, btn)
    btn._chips.setAll(btn._items, btn._on)
    studioMarkDirty(win)
end
local function onChipsMore(win, btn)
    btn._chips.open(win)
end
-- 其他玩家標記「全部顯示」：清單作者全部放回、關掉「只看陣營與安全屋」、打開總開關，一次 apply
local function onRemoteShowAll(win)
    if Core.remoteShowAllAuthors then Core.remoteShowAllAuthors(win._playerNum or 0) end
    if modOptions then
        local only, master = modOptions:getOption("RemoteTrustedOnly"), modOptions:getOption("RemoteSymbols")
        if only then only:setValue(false) end
        if master then master:setValue(true) end
        studioApply()
    end
    studioMarkDirty(win)
    studioNavRefresh(win)
end

local function onResetSection(win, btn)
    studioResetSection(btn._sec, win._playerNum or 0)
    studioMarkDirty(win)
    studioNavRefresh(win)
end

-- 恢復預設尺寸：清掉拖曳縮放寫入的 CustomSize，apply 依「自訂尺寸變了」重建小地圖
local function onResetSize(win)
    settingsApply({ id = "CustomSize" }, "")
end

local function onAddonTick(win, checked, box) addonWrite(box._entry, checked == true) end
local function onAddonCombo(win, id, dd) addonWrite(dd._entry, id) end
local function onAddonSlider(win, value, row) addonWrite(row._entry, value) end
-- action 按鈕：把視窗擁有者 pn 交給 run/enabled；enabled 回 false 不跑；run 拋錯只留一則診斷
local function onAddonAction(win, btn)
    local entry = btn._entry
    if type(entry) ~= "table" or type(entry.run) ~= "function" then return end
    local pn = win._playerNum or 0
    if not addonActionEnabled(entry, pn) then return end
    local ok, err = pcall(entry.run, pn)
    if not ok then print("[MinidoracatMiniMap] addon action failed: " .. addonErrorText(err)) end
end

-- addon 圖層（v5）：值寫進本 MOD 的 MarkerLayers（Core.setMarkerLayer 自行 apply＋save；
-- 標成視窗自己的 apply，免得 settingsAfterApply 把它當 ESC 套用而整頁重建）
local function studioSetLayer(owner, id, field, value)
    if not Core.setMarkerLayer then return end
    applyingFromWindow = true
    pcall(Core.setMarkerLayer, owner, id, field, value)
    applyingFromWindow = false
end
-- 圖層區塊的勾選（名稱）與開關：開關的 field＝"show"（兩格合計：關＝兩格清、開＝回到 addon 給的預設），
-- 寫完重建讓「顯示在」chip 跟上
local function onLayerBox(win, checked, box)
    studioSetLayer(box._owner, box._layerId, box._field, checked)
    if box._field == "show" then studioMarkDirty(win) end
end
-- 圖層區塊的「顯示在」chip：寫 showMini／showWorld，區塊開關跟著兩格合計
function MapRows.onLayerChip(win, btn)
    local on = not btn:isActive()
    studioSetLayer(btn._owner, btn._layerId, btn._field, on)
    local prefs = Core.markerLayer and Core.markerLayer(btn._owner, btn._layerId)
    if not prefs then return end
    -- 讀回存下的值（setMarkerLayer 失敗時 chip 不會亮錯）；不寫成 a and b or c：b 為 false 會掉到 c
    local shown = prefs.show.world
    if btn._field == "showMini" then shown = prefs.show.mini end
    btn:setActive(shown)
    if btn._switch then btn._switch:setChecked(prefs.show.mini or prefs.show.world, true) end
end
-- 大小滑條拖曳中只記待寫值，放開滑鼠才 setMarkerLayer（每次寫都落盤）；預覽讀滑條現值
local function onLayerSize(win, value, row)
    row._pending = value
    win._layerPending = row
end
local function studioFlushLayer(win)
    local row = win._layerPending
    win._layerPending = nil
    if row and row._pending then
        studioSetLayer(row._owner, row._layerId, "size", row._pending)
        row._pending = nil
    end
end

local function onAdminTactical(win, checked)
    if Policy then Policy.setLocalTactical(win._playerNum or 0, checked == true) end
    studioMarkDirty(win) -- setter 回的是實際存下的值：重建讓勾選彈回真值
end
local function onAdminPrivacy(win, checked)
    if Policy then Policy.setLocalPrivacy(win._playerNum or 0, checked == true) end
    studioMarkDirty(win)
end

local function onZoneActionPick(win, id, dd) dd._action._selected = id end
local function onZoneAction(win, btn)
    local action = btn._action
    local opt = action.options and action.options[btn._dropdown and btn._dropdown:getSelected() or 1]
    action.onTrigger(opt and opt.value)
end

--------------------------------------------------------------------------------
-- inspector 各段
--------------------------------------------------------------------------------
-- 標題列：分類名＋主開關；整個分類被伺服器沙盒關掉（ctx.locked）時開關換成鎖頭，下面接頁首鎖框
local function addHeader(ctx, sec)
    local mh = getTextManager():getFontHeight(UIFont.Medium)
    local h = math.max(mh, 24)
    local master = sec.master
    ctx.locked = sec.gate ~= nil and not sectionEnabled(sec, ctx.pn)
    textLine(ctx, ctx.x, ctx.y + math.floor((h - mh) / 2), ctx.w - ((master or ctx.locked) and 48 or 0),
        getText(sec.label), UIFont.Medium, ctx.colors.accent)
    if ctx.locked then
        local tb = newTextBlock(ctx.x + ctx.w - 24, ctx.y + math.floor((h - 20) / 2), 20, 20)
        MapRows.lockIcon(ctx, tb, 0, 0, 20, ctx.colors.textMuted)
        put(ctx, tb)
    elseif master then
        local box = ctx.UI.Checkbox.new{ x = ctx.x + ctx.w - 40, y = ctx.y + math.floor((h - 20) / 2),
            width = 40, height = 20, label = "", checked = studioMasterValue(master), target = ctx.win,
            onChange = onMasterBox, tooltip = getText(master.tooltip or master.label), font = ctx.font }
        box._sec = sec
        box:setEnabled(master.members ~= nil or entryEnabled(master, ctx.pn, sec))
        put(ctx, box)
        ctx.win._headerBox = box
    end
    ctx.y = ctx.y + h + GAP
    if ctx.locked then MapRows.lockBox(ctx) end
end

local function addPreview(ctx, sec, draw, h)
    local pv = ctx.UI.Preview.new{ x = ctx.x, y = ctx.y, width = ctx.w, height = h or ctx.previewH, draw = draw }
    pv._pn = ctx.pn -- 殭屍預覽的 NPC 分色要問這位玩家的伺服器閘門
    previewSamples(sec, pv)
    return advance(ctx, put(ctx, pv))
end

local function addTicks(ctx, sec, list)
    if not list then return end
    for i = 1, #list do
        local entry = list[i]
        if not (entry.mpOnly and not isClient()) and not (entry.spOnly and isClient()) then
            local checked
            if entry.engine then checked = unifiedEngineGet(entry.id, ctx.pn)
            elseif entry.get then checked = entry.get()
            else checked = getBoolOption(entry.id, entry.default) end
            local box = addCheckbox(ctx, getTextOrNull(entry.label) or entry.id, checked, onModTick,
                tooltipFor(entry))
            box._entry, box._findKey = entry, entry.id
            local why = MapRows.disabledKey(entry, ctx.pn, sec)
            box:setEnabled(why == nil)
            MapRows.reason(ctx, why)
            if entry.note then addNote(ctx, getText(entry.note), nil, nil) end
        end
    end
end

-- 篩選 chip 分組（chips.groups＝{ { label, keys } }）：照組列出；items 裡沒被任何組列到的落在最後一組，
-- 之後加的類別不會無聲消失。組裡重複列的鍵照列兩次（測試靠這個抓重複）
function MapRows.chipGroups(groups, items)
    local byKey, used, out = {}, {}, {}
    for i = 1, #items do byKey[items[i].key] = items[i] end
    for g = 1, #groups do
        local list = {}
        for k = 1, #groups[g].keys do
            local it = byKey[groups[g].keys[k]]
            if it then
                used[it] = true
                list[#list + 1] = it
            end
        end
        out[g] = { label = groups[g].label, items = list }
    end
    local last = out[#out].items
    for i = 1, #items do
        if not used[items[i]] then last[#last + 1] = items[i] end
    end
    return out
end

-- titled＝「全選／全不選」已在段落標題列（MapRows.blockTitle），不再畫在 chip 之後
local function addChips(ctx, chips, titled)
    local items = chips.items(ctx.pn)
    if #items == 0 then
        if chips.empty then addNote(ctx, getText(chips.empty)) end
        return
    end
    -- 超過上限（其他玩家標記：20 位）就不列按鈕，改成摘要＋開清單視窗的按鈕
    if chips.limit and #items > chips.limit then
        addNote(ctx, chips.summary(items), ctx.colors.text)
        local btn = addButton(ctx, getText(chips.more), onChipsMore, nil, ctx.w)
        btn._chips, btn._findKey = chips, chips.opt .. "s"
        advance(ctx, btn)
        return
    end
    local h = ctx.fontH + 8
    -- 框架 rev 17 buttonIconColor：chip 小圖照地圖染色；較早的 rev 17 build 沒有這個旗標＝原色
    local canTint = ctx.UI.CAPABILITIES.buttonIconColor == true
    local sets = chips.groups and MapRows.chipGroups(chips.groups, items) or { { items = items } }
    for s = 1, #sets do
        local set = sets[s].items
        if #set > 0 then
            if sets[s].label then
                advance(ctx, textLine(ctx, ctx.x, ctx.y, ctx.w, getText(sets[s].label), nil, ctx.colors.textMuted))
            end
            local x, y = ctx.x, ctx.y
            for i = 1, #set do
                local it = set[i]
                local tex, tint
                if chips.icon then tex, tint = chips.icon(it) end
                local btn = ctx.UI.Button.new{ x = x, y = y, height = h, title = chips.raw and it.label or getText(it.label),
                    icon = tex, iconColor = canTint and tint or nil, style = "chip", active = chips.get(it),
                    target = ctx.win, onClick = onChip, font = ctx.font }
                btn._chips, btn._chip, btn._findKey = chips, it, chips.opt .. ":" .. it.key
                put(ctx, btn)
                -- 換行要在 addChild 之後才移：沒有父元件時原版 setX/setY 會把元件夾在螢幕內
                -- （ISUIElement.lua:188-220，原版註解 :1768），清單一長，後面幾列就全疊在同一個位置
                if x > ctx.x and x + btn.width > ctx.x + ctx.w then
                    x, y = ctx.x, y + h + 4
                    btn:setX(x)
                    btn:setY(y)
                end
                x = x + btn.width + 4
            end
            ctx.y = y + h + GAP
        end
    end
    if titled then return end
    local half = math.floor((ctx.w - 4) / 2)
    local all = addButton(ctx, getText("UI_MinidoracatMiniMap_SelectAll"), onChipsAll, nil, half)
    all._chips, all._items, all._on = chips, items, true
    local none = addButton(ctx, getText("UI_MinidoracatMiniMap_SelectNone"), onChipsAll, nil, half, ctx.x + half + 4)
    none._chips, none._items, none._on = chips, items, false
    advance(ctx, all)
end

local function addCombos(ctx, list, sec)
    if not list then return end
    for i = 1, #list do
        local entry = list[i]
        if not (entry.mpOnly and not isClient()) then
            -- 停用時顯示 default（伺服器鎖定資源版本＝「依伺服器設定」）；玩家存的值不動，解除後照舊
            local why = MapRows.disabledKey(entry, ctx.pn, sec)
            local enabled = why == nil
            local selected = enabled and getComboIndex(entry.id, entry.default) or entry.default
            -- 列名可以是翻譯鍵，或已組好的文字（NPC 顏色列「<MOD 名稱> 點顏色」）
            local dd = addDropdown(ctx, getTextOrNull(entry.label) or entry.label, entry.items, selected, onModCombo,
                entry.tooltip and getText(entry.tooltip) or nil)
            dd._entry, dd._findKey = entry, entry.id
            dd:setEnabled(enabled)
            MapRows.reason(ctx, why)
        end
    end
end

local function entryFormat(entry)
    local f = entry._format
    if not f then
        f = function(v) return string.format(entry.fmt, v) end
        entry._format = f
    end
    return f
end

local function addSliders(ctx, list)
    if not list then return end
    local pn = ctx.pn
    for i = 1, #list do
        local entry = list[i]
        -- capBy＝伺服器沙盒距離選項：SliderRow 每幀問上限函式（含全域上限 AllInfoDistance）
        local cap, tip = nil, entry.tooltip and getText(entry.tooltip) or nil
        if entry.capBy and sandboxDist then
            cap = function() return sandboxDist(entry.capBy, pn) end
            tip = getText(DIST_HINT)
        end
        local row = addSliderRow(ctx, getText(entry.label), entry,
            getSliderValue(entry.id, entry.default, entry.min, entry.max), entryFormat(entry),
            onModSlider, cap, tip)
        row._entry, row._findKey = entry, entry.id
    end
end

-- 分段（sec.blocks）的單段清單：block＝b 的項（沒寫 block＝0，畫在所有小標題之前）
function MapRows.pick(list, b)
    local out = {}
    if list then
        for i = 1, #list do
            if (list[i].block or 0) == b then out[#out + 1] = list[i] end
        end
    end
    return out
end

-- 段落小標題：分隔線＋淡色標題。篩選段（chips）在標題列右側放「全選／全不選」，標題後面帶「已開 / 總數」
-- （chip 一按就改數字，不重建：MapRows.chipCount）
function MapRows.blockTitle(ctx, text, chips)
    addDivider(ctx)
    local right, h = ctx.x + ctx.w, ctx.fontH + 2
    local items = chips and chips.items(ctx.pn)
    if items and (#items == 0 or (chips.limit and #items > chips.limit)) then items = nil end
    if items then
        local tm = getTextManager()
        local ta, tn = getText("UI_MinidoracatMiniMap_SelectAll"), getText("UI_MinidoracatMiniMap_SelectNone")
        local wa, wn = tm:MeasureStringX(ctx.font, ta) + 24, tm:MeasureStringX(ctx.font, tn) + 24
        right = right - wn - 4 - wa
        local all = addButton(ctx, ta, onChipsAll, nil, wa, right)
        all._chips, all._items, all._on = chips, items, true
        local none = addButton(ctx, tn, onChipsAll, nil, wn, right + wa + 4)
        none._chips, none._items, none._on = chips, items, false
        h = all.height
    end
    local tb = textLine(ctx, ctx.x, ctx.y + math.floor((h - ctx.fontH) / 2), right - ctx.x - 8, text, nil,
        ctx.colors.textMuted)
    if items then
        tb._base, tb._chips, tb._items = text, chips, items
        ctx.win._chipCount = tb
        MapRows.chipCount(ctx.win)
    end
    ctx.y = ctx.y + h + GAP
end
function MapRows.chipCount(win)
    local tb = win._chipCount
    if not tb then return end
    local items, on = tb._items, 0
    for i = 1, #items do
        if tb._chips.get(items[i]) then on = on + 1 end
    end
    tb._lines[1] = tb._base .. " (" .. on .. " / " .. #items .. ")"
end

-- 分段的分類：沒寫 block 的項先畫，接著每段「小標題 → 下拉 → 說明 → 開關 → 篩選 → 滑條 → 距離」；
-- 沒有任何項的段不畫標題
function MapRows.blocks(ctx, sec)
    for b = 0, #sec.blocks do
        local combos, ticks = MapRows.pick(sec.combos, b), MapRows.pick(sec.ticks, b)
        local sliders, dist = MapRows.pick(sec.sliders, b), MapRows.pick(sec.distance, b)
        local chips = sec.chips and (sec.chips.block or 0) == b and sec.chips or nil
        if chips or #combos + #ticks + #sliders + #dist > 0 then
            if b > 0 then MapRows.blockTitle(ctx, getText(sec.blocks[b]), chips) end
            addCombos(ctx, combos, sec)
            if sec == SEC_POI then MapRows.poiNotes(ctx, b) end
            addTicks(ctx, sec, ticks)
            if chips then addChips(ctx, chips, true) end
            addSliders(ctx, sliders)
            addSliders(ctx, dist)
        end
    end
end

-- 分段分類頂端一行「目前顯示在：…」（「顯示在」第一列兩格的現值；chip 一按就改字，不重建）
function MapRows.shownOn(ctx, sec)
    local tb = advance(ctx, textLine(ctx, ctx.x, ctx.y, ctx.w, "", nil, ctx.colors.textMuted))
    tb._cells, tb._fitW = sec.maps[1].cells, ctx.w
    ctx.win._shownOn = tb
    MapRows.shownOnText(ctx.win)
end
function MapRows.shownOnText(win)
    local tb = win._shownOn
    if not tb then return end
    local c = tb._cells
    local mini, world = getBoolOption(c[1].id, c[1].default), getBoolOption(c[2].id, c[2].default)
    local text
    if mini and world then
        text = getText("UI_MinidoracatMiniMap_StudioShownOn", getText("UI_MinidoracatMiniMap_StudioShownBoth"))
    elseif mini or world then
        text = getText("UI_MinidoracatMiniMap_StudioShownOn", getText(MapRows.CHIPS[mini and 1 or 2]))
    else
        text = getText("UI_MinidoracatMiniMap_StudioShownNowhere")
    end
    tb._lines[1] = win._UI.Text.fit(text, tb._fitW, tb._font)
end

local function addResetButton(ctx, sec)
    ctx.y = ctx.y + 4
    local text = getText("UI_MinidoracatMiniMap_StudioResetCategory")
    local w = math.min(ctx.w, math.max(120, getTextManager():MeasureStringX(ctx.font, text) + 24))
    local btn = addButton(ctx, text, onResetSection,
        getText("UI_MinidoracatMiniMap_StudioResetCategory_tooltip"), w, ctx.x + ctx.w - w)
    btn._sec = sec
    advance(ctx, btn)
end

-- 清爽模式正暫藏這個分類（只看擁有者座位）：寫一行說明，不停用任何控制項
function MapRows.cleanNote(ctx, sec)
    local key = MapRows.CLEAN_KEYS[sec.id]
    if not key and sec.addon and #sec.addon.layers > 0 then key = "markers" end
    if not (key and Core.cleanOn and Core.cleanOn(ctx.pn)) then return end
    local mask = Core.cleanMaskFor(ctx.pn)
    if not mask then return end
    local hidden = mask[key] == true
    if key == "pins" then hidden = (mask.pins or 3) < 3 end -- 1＝釘與名稱、2＝只藏名稱、3＝照舊
    if hidden then addNote(ctx, getText("UI_MinidoracatMiniMap_CleanMasked"), ORANGE, nil) end
end

-- 本座位暫時開關：只呼叫 Core.toggleClean（不寫 ModOptions、不落盤）；下一幀重建讀回實際狀態（空清單不會開）
function MapRows.onClean(win, checked)
    local pn = win._playerNum or 0
    if (Core.cleanOn(pn) == true) ~= (checked == true) then Core.toggleClean(pn) end
    studioMarkDirty(win)
end

-- 清爽模式：標題 → 啟用（本座位、不落盤）→ 快捷鍵 →（空清單提示）→「清爽時暫藏這些項目」→ 收藏點 → 八個開關 → 說明 → 重設
function MapRows.buildClean(ctx, sec)
    addHeader(ctx, sec)
    local on, empty = Core.cleanOn(ctx.pn) == true, Core.cleanHasItems() ~= true
    local box = addCheckbox(ctx, getText("UI_MinidoracatMiniMap_CleanEnable"), on, MapRows.onClean, nil, nil)
    box._findKey = "CleanEnable"
    box:setEnabled(on or not empty)
    addNote(ctx, getText("UI_MinidoracatMiniMap_CleanKey", Core.cleanKeyText()), ctx.colors.text, nil)
    if empty then addNote(ctx, getText("UI_MinidoracatMiniMap_CleanEmpty"), ORANGE, nil) end
    MapRows.blockTitle(ctx, getText("UI_MinidoracatMiniMap_CleanHide"), nil)
    addCombos(ctx, sec.combos, sec)
    addTicks(ctx, sec, sec.ticks)
    addNote(ctx, getText("UI_MinidoracatMiniMap_CleanNote"), nil, nil)
    addResetButton(ctx, sec)
end

-- 註冊的 zone 動作列（registerZoneAction，如 Zones addon 的「生成區域範本」）：[下拉]+[按鈕]
local function addZoneActions(ctx)
    for ai = 1, #registeredZoneActions do
        local action = registeredZoneActions[ai]
        local title = getText(action.labelKey)
        local tip = action.tooltipKey and getText(action.tooltipKey) or nil
        local dd
        local btnW = ctx.w
        if action.options then
            btnW = math.max(80, math.min(getTextManager():MeasureStringX(ctx.font, title) + 24, ctx.w - 130))
            local options = {}
            for j = 1, #action.options do options[j] = { id = j, label = getText(action.options[j].labelKey) } end
            dd = ctx.UI.Dropdown.new{ x = ctx.x, y = ctx.y, width = ctx.w - btnW - 4, height = ctx.fontH + 10,
                options = options, selected = action._selected or 1, target = ctx.win, onChange = onZoneActionPick,
                font = ctx.font }
            dd._action = action
            put(ctx, dd)
        end
        local btn = addButton(ctx, title, onZoneAction, tip, btnW, ctx.x + ctx.w - btnW)
        btn._action, btn._dropdown, btn._findKey = action, dd, "zoneAction:" .. ai
        if dd then btn:setHeight(dd.height) end
        advance(ctx, btn)
    end
end

-- 資源點各段的說明行（MapRows.blocks 在下拉之後、開關之前呼叫）
function MapRows.poiNotes(ctx, b)
    if b == 1 then
        -- 一行「目前使用：<生效的標示方式>」（「依伺服器設定」解析出的、伺服器鎖定的都算）＋右側說明鈕；
        -- 按下才展開兩種方式的說明（同效能說明的排版：標題列＋縮排說明）與共同依據（兩種都依房名，
        -- 不是原版地圖色塊）。展開狀態只記在這個視窗；callback 寫成匿名函式（主 chunk local 已近上限）。
        -- 伺服器鎖定的原因已由 PoiSource 下拉列下寫過（MapRows.reason）
        local source = "minimap"
        if Core.poiSource then source = Core.poiSource() end
        local open = ctx.win._poiHelpOpen == true
        local label = getText(open and "UI_MinidoracatMiniMap_PoiSourceHelpHide" or "UI_MinidoracatMiniMap_PoiSourceHelpShow")
        local btnW = math.min(ctx.w, getTextManager():MeasureStringX(ctx.font, label) + 24)
        local btn = addButton(ctx, label, function(win)
            win._poiHelpOpen = not win._poiHelpOpen
            studioMarkDirty(win)
        end, nil, btnW, ctx.x + ctx.w - btnW)
        btn._findKey = "PoiSourceHelp"
        textLine(ctx, ctx.x, ctx.y + math.floor((btn.height - ctx.fontH) / 2), ctx.w - btnW - 8,
            getText("UI_MinidoracatMiniMap_PoiSourceCurrent", getText(source == "rooms"
                and "UI_MinidoracatMiniMap_PoiSource_Rooms" or "UI_MinidoracatMiniMap_PoiSource_Minimap")))
        advance(ctx, btn)
        if open then
            local methods = {
                { "UI_MinidoracatMiniMap_PoiSource_Minimap", "UI_MinidoracatMiniMap_PoiSourceNoteMinimap" },
                { "UI_MinidoracatMiniMap_PoiSource_Rooms", "UI_MinidoracatMiniMap_PoiSourceNoteRooms" },
            }
            for i = 1, 2 do
                advance(ctx, textLine(ctx, ctx.x, ctx.y, ctx.w, getText(methods[i][1])))
                addNote(ctx, getText(methods[i][2]), nil, 12)
            end
            addNote(ctx, getText("UI_MinidoracatMiniMap_PoiSourceBasis"))
        end
    elseif b == 3 then
        -- 去過／已清空怎麼記、在哪裡手動標；多人時伺服器關了分享要寫出來（勾選本身已停用，同一原因列下不再寫）；
        -- 分割畫面第 2～4 位在伺服器沒有身分（MinidoracatMiniMapGroups.principal），_ClearedShare.lua 不替他們同步
        -- （不能分享、也收不到）；伺服器那份只讀時（_ClearedShare.lua srvRO）這次登入不上傳
        addNote(ctx, getText("UI_MinidoracatMiniMap_ClearedHow"))
        local problem = isClient() and Core.clearedShareProblem and Core.clearedShareProblem(ctx.pn)
        if isClient() and sandboxGate("AllowClearedShare", true, ctx.pn) == false then
            MapRows.reason(ctx, "UI_MinidoracatMiniMap_ClearedShareOff")
        elseif isClient() and ctx.pn ~= 0 then
            addNote(ctx, getText("UI_MinidoracatMiniMap_ClearedWhy_identity"), ORANGE)
        elseif problem then
            addNote(ctx, getText(problem), ORANGE)
        end
    end
end

local function addNotes(ctx, sec)
    if sec == SEC_REMOTE then
        -- 全開放在作者清單上面：作者多時不用捲到清單底
        local text = getText("UI_MinidoracatMiniMap_RemoteShowAll")
        local w = math.min(ctx.w, math.max(120, getTextManager():MeasureStringX(ctx.font, text) + 24))
        advance(ctx, addButton(ctx, text, onRemoteShowAll, getText("UI_MinidoracatMiniMap_RemoteShowAll_tooltip"), w))
        addNote(ctx, getText("UI_MinidoracatMiniMap_RemoteAuthorsNote"))
    elseif sec == MapRows.TINT then
        addNote(ctx, getText("UI_MinidoracatMiniMap_TintHow"), nil, nil)
    elseif sec == SEC_PARKING then
        addNote(ctx, getText("UI_MinidoracatMiniMap_ParkingHow"))
    elseif sec == MapRows.PUMPS then
        addNote(ctx, getText("UI_MinidoracatMiniMap_PumpHow"), nil, nil)
    elseif sec == MapRows.ROADS then
        -- 這個分類只管顯示；翻設定找道路的人要在這裡看到怎麼建立（設計稿 minimap-roads-entry-1025 主張 2.3）
        addNote(ctx, getText("UI_MinidoracatMiniMap_RoadHow"))
    elseif sec == SEC_ZOMBIE then
        -- NPC 換色：列出已登記的 NPC MOD（含 OnGameBoot 後才登記、沒有顏色列的）；一個都沒有＝提示要相容包
        local tags = Core.npcTags
        if tags and #tags > 0 then
            local names = getText(tags[1].label)
            for i = 2, #tags do names = names .. ", " .. getText(tags[i].label) end
            addNote(ctx, getText("UI_MinidoracatMiniMap_NpcTagsFound", names))
        else
            addNote(ctx, getText("UI_MinidoracatMiniMap_NpcTagsNone"))
        end
    elseif sec == MapRows.SKETCH then
        -- 同道路：只管顯示的分類也要寫出怎麼畫
        addNote(ctx, getText("UI_MinidoracatMiniMap_SketchHow"))
    end
end

-- 內建分類的「顯示在」列（sec.maps）：每格各寫自己的 ModOptions 鍵，停用條件同 tick（沙盒閘、牲畜模式 4、
-- 安全屋整層關）。分類本身沒有沙盒閘、列的格有（MOD 地圖框線）時，被伺服器關掉要在列下面寫出來（分類有閘的
-- 在標題下已經寫了）。世界地圖選項面板收起了「地圖圖層」時，圖層列下面說明世界地圖那格暫時不起作用、去哪裡打開
function MapRows.build(ctx, sec)
    local rows = sec.maps
    if not rows then return end
    local layer = false
    for i = 1, #rows do
        local row = rows[i]
        if not (row.mpOnly and not isClient()) then
            local cells = row.cells
            local btns = MapRows.add(ctx, getText(row.label),
                { getBoolOption(cells[1].id, cells[1].default), getBoolOption(cells[2].id, cells[2].default) },
                MapRows.onChip, { getText(cells[1].label), getText(cells[2].label) })
            local why
            for j = 1, 2 do
                local btn = btns[j]
                btn._entry, btn._findKey = cells[j], cells[j].id
                local key = MapRows.disabledKey(cells[j], ctx.pn, sec)
                btn:setEnabled(key == nil)
                why = why or key
            end
            MapRows.reason(ctx, why)
            if i == 1 then MapRows.cleanNote(ctx, sec) end
            layer = layer or cells.layer == true
        end
    end
    if layer and not getBoolOption("WMLayers", true) then
        addNote(ctx, getText("UI_MinidoracatMiniMap_WMLayersOffNote"))
    end
end

-- 內建分類：標題 → 預覽 →「顯示在」→ 開關 → 篩選 → 樣式 → 大小／透明度 → 名稱 → 顯示距離 → 額外 → 重設；
-- 分段的分類（sec.blocks）：標題 →「目前顯示在」→ 預覽 →「顯示在」→ 各段（MapRows.blocks）→ 重設。
-- 整個分類被伺服器關掉：不畫預覽、控制項全部停用，重設照常可按
local function buildSection(ctx, sec)
    local first = #ctx.win._inspectorEls + 1
    addHeader(ctx, sec)
    if sec.blocks and sec.maps then MapRows.shownOn(ctx, sec) end
    if PREVIEWS[sec] and not ctx.locked then
        addPreview(ctx, sec, PREVIEWS[sec], sec.tallPreview and ctx.previewH * 2 or nil)
    end
    if sec.blocks then
        MapRows.build(ctx, sec)
        MapRows.blocks(ctx, sec)
    else
        if sec.ticksFirst then addTicks(ctx, sec, sec.ticks) end
        MapRows.build(ctx, sec)
        if not sec.ticksFirst then addTicks(ctx, sec, sec.ticks) end
        addNotes(ctx, sec)
        if sec.chips then addChips(ctx, sec.chips, nil) end
        addCombos(ctx, sec.combos, sec)
        addSliders(ctx, sec.sliders)
        addTicks(ctx, sec, sec.nameTicks)
        addSliders(ctx, sec.nameSliders)
        addSliders(ctx, sec.distance)
    end
    if sec == SEC_WINDOW then
        local text = getText("UI_MinidoracatMiniMap_ResetSize")
        local btn = addButton(ctx, text, onResetSize, getText("UI_MinidoracatMiniMap_ResetSize_tooltip"))
        btn._findKey = "ResetSize"
        advance(ctx, btn)
    elseif sec == SEC_ZONES then
        addZoneActions(ctx)
    end
    if ctx.locked then MapRows.lockAll(ctx, first) end
    addResetButton(ctx, sec)
end

-- addon 圖層區塊（v5）：外框內＝圖層名＋顯示開關（兩格合計）→ 預覽 →「顯示在」（小地圖 show.mini、
-- 世界地圖 show.world）→ 大小 8–48 px →（有名稱時）兩張地圖的名稱開關；值全走 Core.setMarkerLayer
local function addLayerBlock(ctx, sec, layer)
    local prefs = Core.markerLayer and Core.markerLayer(sec.owner, layer.id)
    if not prefs then return end
    local frame = newTextBlock(ctx.x, ctx.y, ctx.w, 10)
    frame._frame, frame._skin, frame._theme = ctx.colors.border, ctx.UI.Skin, ctx.win.theme
    put(ctx, frame)
    local x0, w0 = ctx.x, ctx.w
    ctx.x, ctx.w = ctx.x + 8, ctx.w - 16
    ctx.y = ctx.y + 8
    local function layerBox(box, field)
        box._owner, box._layerId, box._field = sec.owner, layer.id, field
        return box
    end
    local h = 24
    local label = getText(layer.label)
    textLine(ctx, ctx.x, ctx.y + math.floor((h - ctx.fontH) / 2), ctx.w - 48, label)
    local sw = ctx.UI.Checkbox.new{ x = ctx.x + ctx.w - 40, y = ctx.y + 2, width = 40, height = 20, label = "",
        checked = prefs.show.mini or prefs.show.world, target = ctx.win, onChange = onLayerBox, tooltip = label,
        font = ctx.font }
    sw._findKey = "layer:" .. layer.id
    put(ctx, layerBox(sw, "show"))
    ctx.y = ctx.y + h + GAP
    local pv
    if type(layer.sample) == "table" then
        pv = addPreview(ctx, sec, previewLayer)
        pv._pv, pv._owner, pv._layerId = layer.sample, sec.owner, layer.id
        local sl = layer.sample.label
        pv._label = type(sl) == "string" and sl ~= "" and (getTextOrNull(sl) or sl) or nil
    end
    local chips = MapRows.add(ctx, getText(MapRows.SHOW_ON), { prefs.show.mini, prefs.show.world },
        MapRows.onLayerChip)
    layerBox(chips[1], "showMini")._switch = sw
    layerBox(chips[2], "showWorld")._switch = sw
    if not getBoolOption("WMLayers", true) then -- 擴充圖層也算 MiniMap 圖層（世界地圖 wrap 一起收起）
        addNote(ctx, getText("UI_MinidoracatMiniMap_WMLayersOffNote"))
    end
    local row = addSliderRow(ctx, getText("UI_MinidoracatMiniMap_LayerSize"),
        LAYER_SIZE, prefs.size, entryFormat(LAYER_SIZE), onLayerSize)
    row._owner, row._layerId = sec.owner, layer.id
    if pv then pv._sizeRow = row end
    if prefs.names then
        layerBox(addCheckbox(ctx, getText(layer.namesMiniLabel or "UI_MinidoracatMiniMap_LayerNamesMini"),
            prefs.names.mini, onLayerBox), "namesMini")
        layerBox(addCheckbox(ctx, getText(layer.namesWorldLabel or "UI_MinidoracatMiniMap_LayerNamesWorld"),
            prefs.names.world, onLayerBox), "namesWorld")
    end
    frame:setHeight(ctx.y + 2 - frame.y)
    ctx.x, ctx.w = x0, w0
    ctx.y = ctx.y + 2 + GAP
end

-- test:addon-settings-builder:start
-- 圖層區塊在最前；v6 blocks：沒寫 block 的項先畫（開關 → 下拉 → 滑條 → 按鈕），接著每段有項才畫小標題與該段的項
local function buildAddon(ctx, sec)
    local spec = sec.addon
    addHeader(ctx, sec)
    MapRows.cleanNote(ctx, sec)
    for i = 1, #spec.layers do addLayerBlock(ctx, sec, spec.layers[i]) end
    local blocks = spec.blocks
    for b = 0, blocks and #blocks or 0 do
        local ticks, combos = MapRows.pick(spec.ticks, b), MapRows.pick(spec.combos, b)
        local sliders, actions = MapRows.pick(spec.sliders, b), MapRows.pick(spec.actions, b)
        if b > 0 and #ticks + #combos + #sliders + #actions > 0 then MapRows.blockTitle(ctx, getText(blocks[b]), nil) end
        for i = 1, #ticks do
            local entry = ticks[i]
            local box = addCheckbox(ctx, getText(entry.label), addonRead(entry.get, entry.default == true) == true,
                onAddonTick, entry.tooltip and getText(entry.tooltip) or nil)
            box._entry = entry
        end
        for i = 1, #combos do
            local entry = combos[i]
            local items = entry.items
            local default = entry.default or 1
            local selected = addonRead(entry.get, default)
            if type(selected) ~= "number" or selected ~= selected or selected < 1 or selected > #items then
                selected = default
            end
            local dd = addDropdown(ctx, getText(entry.label), items, selected - selected % 1, onAddonCombo,
                entry.tooltip and getText(entry.tooltip) or nil)
            dd._entry = entry
        end
        for i = 1, #sliders do
            local entry = sliders[i]
            local value = addonRead(entry.get, entry.default)
            if type(value) ~= "number" or value ~= value then value = entry.default end
            -- 量化（以 min 為基準）與夾值由框架 Slider 負責；值換格才回呼＝才寫 addon
            local row = addSliderRow(ctx, getText(entry.label), entry, value,
                function(v) return addonSliderText(entry, v) end, onAddonSlider,
                nil, entry.tooltip and getText(entry.tooltip) or nil)
            row._entry = entry
        end
        for i = 1, #actions do
            local entry = actions[i]
            local btn = addButton(ctx, getText(entry.label), onAddonAction, getText(entry.tooltip), ctx.w)
            btn._entry = entry
            btn:setEnabled(addonActionEnabled(entry, ctx.pn))
            advance(ctx, btn)
        end
    end
    -- 重設只還原 ticks／combos／sliders／圖層（studioResetSection）；只有 actions 的分類（例：地圖錶管理）不放這顆鈕
    if #spec.layers + #spec.ticks + #spec.combos + #spec.sliders > 0 then addResetButton(ctx, sec) end
end
-- test:addon-settings-builder:end

local function buildAdmin(ctx, sec)
    addHeader(ctx, sec)
    if not Policy then return end
    local pn = ctx.pn
    addNote(ctx, getText("UI_MinidoracatMiniMap_AdminNote"))
    local tacticalOn = Policy.localTactical(pn) == true
    local tactical = addCheckbox(ctx, getText("UI_MinidoracatMiniMap_AdminTactical"), tacticalOn,
        onAdminTactical, getText("UI_MinidoracatMiniMap_AdminTactical_tooltip"))
    tactical._findKey = "AdminTactical"
    -- 隱私層是戰術層的子開關：版面用縮排表達依賴，行為由 enable 釘住——伺服器
    -- 沒開第二把政策鑰匙、或戰術層還沒打開，都不可勾（勾了 setter 也會回 false）
    local privacyAllowed = Policy.readBool("AllowAdminPrivacyView", false) == true
    local privacy = addCheckbox(ctx, getText("UI_MinidoracatMiniMap_AdminPrivacy"),
        Policy.localPrivacy(pn) == true, onAdminPrivacy,
        getText("UI_MinidoracatMiniMap_AdminPrivacy_tooltip"), 20)
    privacy:setEnabled(privacyAllowed and tacticalOn)
    if not privacyAllowed then
        addNote(ctx, getText("UI_MinidoracatMiniMap_AdminPrivacyDisabled"), ORANGE, 20)
    end
    addResetButton(ctx, sec)
end

-- 效能說明：逐項「名稱（白）＋等級（彩色右對齊）」標題列＋縮排描述（懸掛式）。等級色沿
-- 家族 Okabe-Ito 色盲友善向（綠／黃／橘）。等級是機制推導＋整包實測錨點（2026-09-30 B42.21.0
-- GameProfiler A/B 各 3 輪：資源點／殭屍／動物／載具圖標全開＋0.38ms/幀 ≈ 60fps 幀預算 2.3%，
-- 文案取整約 0.4ms／約 2％）——無逐項 profiler 數據，不給逐項百分比（數字表述紀律）。
-- 資源點標「中」：拉到整張地圖入鏡時它是小地圖的主要成本。文案寫給一般玩家。
local PERF_LEVELS = {
    [0] = { key = "UI_MinidoracatMiniMap_PerfLv0", r = 0.40, g = 0.80, b = 0.40, a = 1 },
    [1] = { key = "UI_MinidoracatMiniMap_PerfLv1", r = 0.90, g = 0.85, b = 0.35, a = 1 },
    [2] = { key = "UI_MinidoracatMiniMap_PerfLv2", r = 0.95, g = 0.60, b = 0.25, a = 1 },
}
PERF_ITEMS = {
    { name = "UI_MinidoracatMiniMap_PerfItemMap", lvl = 0, desc = "UI_MinidoracatMiniMap_PerfDescMap" },
    { name = "UI_MinidoracatMiniMap_PerfItemPoi", lvl = 2, desc = "UI_MinidoracatMiniMap_PerfDescPoi" },
    { name = "UI_MinidoracatMiniMap_SecTint", lvl = 1, desc = "UI_MinidoracatMiniMap_PerfDescTint" },
    { name = "UI_MinidoracatMiniMap_PerfItemZone", lvl = 1, desc = "UI_MinidoracatMiniMap_PerfDescZone" },
    { name = "UI_MinidoracatMiniMap_PerfItemZombie", lvl = 2, desc = "UI_MinidoracatMiniMap_PerfDescZombie" },
    { name = "UI_MinidoracatMiniMap_PerfItemAnimal", lvl = 1, desc = "UI_MinidoracatMiniMap_PerfDescAnimal" },
    { name = "UI_MinidoracatMiniMap_PerfItemMisc", lvl = 1, desc = "UI_MinidoracatMiniMap_PerfDescMisc" },
    -- 42.21 起街名每幀逐字 Translator 重排（E2E：預設 zoom 19 約 0.2-0.5ms/幀，拉遠由主檔縮放閘門停畫）
    { name = "UI_MinidoracatMiniMap_PerfItemStreet", lvl = 1, desc = "UI_MinidoracatMiniMap_PerfDescStreet" },
    { name = "UI_MinidoracatMiniMap_PerfItemChunk", lvl = 1, desc = "UI_MinidoracatMiniMap_PerfDescChunk" },
}
local PERF_NOTES = { "UI_MinidoracatMiniMap_PerfNoteWorldmap", "UI_MinidoracatMiniMap_PerfGame",
    "UI_MinidoracatMiniMap_PerfDebug" }

local function buildPerf(ctx, sec)
    addHeader(ctx, sec)
    addNote(ctx, getText("UI_MinidoracatMiniMap_PerfIntro"))
    addNote(ctx, getText("UI_MinidoracatMiniMap_PerfZoom"))
    addDivider(ctx)
    local tm = getTextManager()
    for i = 1, #PERF_ITEMS do
        local item = PERF_ITEMS[i]
        local lv = PERF_LEVELS[item.lvl]
        local title = textLine(ctx, ctx.x, ctx.y, ctx.w, getText(item.name))
        title._right, title._rightColor = getText(lv.key), lv
        title._rightW = tm:MeasureStringX(ctx.font, title._right)
        title._findKey = item.name
        advance(ctx, title)
        addNote(ctx, getText(item.desc), nil, 12)
        if i < #PERF_ITEMS then addDivider(ctx) end
    end
    addDivider(ctx)
    -- 世界地圖、遊戲選項（螢幕外介面渲染／介面渲染幀率）、-debug：各一段，都不是本 MOD 的開關
    for i = 1, #PERF_NOTES do addNote(ctx, getText(PERF_NOTES[i])) end
    -- 收尾行動建議提亮（整區唯一的「該做什麼」）
    addNote(ctx, getText("UI_MinidoracatMiniMap_PerfAdvice"), ctx.colors.text)
end

--------------------------------------------------------------------------------
-- 搜尋結果：布林項直接給開關（受伺服器閘門與牲畜模式限制），其餘是跳到分類的按鈕
--------------------------------------------------------------------------------
local function studioSelect(win, id, findKey)
    win._selectedSec = id
    win._page = "inspector"
    win._scrollToKey = findKey
    if win._query ~= "" then
        win._search:setText("")
        win._query = ""
    end
    studioMarkDirty(win)
end

local function onSearchTick(win, checked, box)
    local hit = box._hit
    local pn = win._playerNum or 0
    if hit.mode == "engine" then
        unifiedEngineSet(hit.entry.id, checked, pn)
    elseif hit.mode == "addon" then
        addonWrite(hit.entry, checked == true)
    else
        if hit.entry == hit.sec.master then studioMasterSet(hit.entry, checked)
        else settingsApply(hit.entry, checked) end
        if hit.entry.rebuild then studioMarkDirty(win) end
    end
    studioNavRefresh(win)
end
local function onSearchNavigate(win, btn)
    studioSelect(win, btn._hit.sec.id, btn._hit.key)
end
local function onBack(win)
    win._page = "nav"
    if win._query ~= "" then
        win._search:setText("")
        win._query = ""
    end
    studioMarkDirty(win)
end

local function buildResults(ctx, hits)
    if #hits == 0 then
        addNote(ctx, getText("UI_MinidoracatMiniMap_StudioNoResults"))
        return
    end
    for i = 1, #hits do
        local hit = hits[i]
        local text = getText(hit.sec.label) .. " / " .. hit.label
        if hit.kind == "boolean" then
            -- 分類閘也算：被伺服器關掉的分類裡沒帶自己閘的開關同樣停用（addon 項目一律可用）
            local why = hit.mode ~= "addon" and MapRows.disabledKey(hit.entry, ctx.pn, hit.sec) or nil
            if why then text = text .. " - " .. getText(why) end
            local box = addCheckbox(ctx, text, studioBoolValue(hit, ctx.pn), onSearchTick)
            box._hit = hit
            box:setEnabled(why == nil)
        else
            local btn = addButton(ctx, text, onSearchNavigate, nil, ctx.w)
            btn._hit = hit
            advance(ctx, btn)
        end
    end
end

--------------------------------------------------------------------------------
-- 版面量測與 pane：導覽寬＝最長分類名＋圖示＋開關；inspector 車道寬＝各語系標籤與選項實測
--（至少字高×21，不設上限）；放不下兩欄就單頁
--（導覽或 inspector 二選一，inspector 帶「返回分類」）
-- 字型：viewport 夠高（≥900）且 Small 字不大（≤18px，玩家沒把遊戲字級調大）＝Medium，否則 Small
--------------------------------------------------------------------------------
-- test:settings-studio-layout:start
local function studioPaneLayout(viewportW, inspectorW, navW)
    local available = math.max(1, math.floor(viewportW or 0) - 8)
    if navW + inspectorW + 24 <= available then
        return { mode = "wide", navW = navW, inspectorW = inspectorW, windowW = navW + inspectorW + 24 }
    end
    local w = math.min(available, math.max(navW, inspectorW) + 16)
    return { mode = "narrow", navW = w - 16, inspectorW = w - 16, windowW = w }
end
-- test:settings-studio-layout:end

local function studioFont(pn)
    if getPlayerScreenHeight(pn) >= 900 and getTextManager():getFontHeight(UIFont.Small) <= 18 then
        return UIFont.Medium
    end
    return UIFont.Small
end

local function studioMeasure(list, fontH, font)
    local tm = getTextManager()
    local function tw(key) return tm:MeasureStringX(font, getTextOrNull(key) or key) end
    local navW = fontH * 11
    local tickW, labelW, optW = 0, 0, 0
    local function ticks(l)
        if not l then return end
        for i = 1, #l do tickW = math.max(tickW, tw(l[i].label)) end
    end
    local function labels(l)
        if not l then return end
        for i = 1, #l do
            labelW = math.max(labelW, tw(l[i].label))
            local items = l[i].items
            if items then
                for j = 1, #items do optW = math.max(optW, tw(items[j])) end
            end
        end
    end
    -- 「顯示在」列：標籤＋兩顆 chip（框架 chip 寬＝字寬＋20，間隔 4；標籤與 chip 之間留 8）
    local chipsW = tw(MapRows.CHIPS[1]) + tw(MapRows.CHIPS[2]) + 44
    local rowW = 0
    for i = 1, #list do
        local sec = list[i]
        navW = math.max(navW, tw(sec.label) + 30 + (sec.master and 48 or 0) + 16)
        local spec = sec.addon or sec
        ticks(spec.ticks)
        ticks(spec.nameTicks)
        labels(spec.combos)
        labels(spec.sliders)
        labels(spec.nameSliders)
        labels(spec.distance)
        if sec.maps then
            for j = 1, #sec.maps do rowW = math.max(rowW, tw(sec.maps[j].label) + 8 + chipsW) end
        elseif sec.addon and #sec.addon.layers > 0 then
            rowW = math.max(rowW, tw(MapRows.SHOW_ON) + 8 + chipsW + 16) -- 圖層區塊外框內縮兩側各 8
        end
    end
    -- 標籤欄放得下最長標籤（lane 為它保留 180 給滑桿）；下拉框放得下最寬選項：
    -- 下拉框寬＝lane－標籤欄－8，文字可用寬再扣框邊與箭頭 33，另留 4 餘量。
    -- 標籤欄若照 lane 比例夾，lane 為長標籤加寬也救不回截字（2026-10-09 八語 E2E，EN 也截）。
    -- lane 不設上限：多人常載的 CatLang 翻譯包拉丁字型比原版寬，舊上限字高×30 把 FR 要的 743 夾成 600，
    -- 選項截成「…」（2026-11-02）；視窗放不下兩欄由 studioPaneLayout 改單頁
    local laneW = math.max(fontH * 21, tickW + 44 + 8, labelW + 180, labelW + 8 + optW + 33 + 4, rowW)
    return navW + 12, laneW, labelW
end

--------------------------------------------------------------------------------
-- 視窗：UI.Window（只有關閉鈕）＋搜尋 TextField＋左側 NavList（ScrollPanel）＋右側
-- inspector（ScrollPanel）。開窗＝重建（同步 ESC 頁改過的值）；開著時只在搜尋字、分類
-- 成員、沙盒／政策、zone 資料變動或控制項要求時，於下一幀 prerender 重建。
--------------------------------------------------------------------------------
local function studioNavGroups(win, groups)
    local out = {}
    for g = 1, #groups do
        local items = {}
        for i = 1, #groups[g].items do
            local sec = groups[g].items[i]
            local item = { id = sec.id, label = getText(sec.label), icon = sec.iconTex and getTexture(sec.iconTex) or sec.icon }
            local master = sec.master
            -- 伺服器沙盒關掉整個分類：列尾畫鎖頭（框架 navListLock；舊框架忽略 lock、照下面的 enabled 停用開關）
            if not sectionEnabled(sec, win._playerNum or 0) then item.lock = true end
            if master then
                item.switch = {
                    get = function() return studioMasterValue(master) end,
                    set = function(v)
                        studioMasterSet(master, v)
                        if win._selectedSec == sec.id then studioMarkDirty(win) end
                    end,
                    enabled = function()
                        local pn = win._playerNum or 0
                        return sectionEnabled(sec, pn) and (master.members ~= nil or entryEnabled(master, pn, sec))
                    end,
                }
            end
            items[i] = item
        end
        out[g] = { title = getText(groups[g].title), items = items }
    end
    return out
end

local function studioFindEl(win, key)
    local els = win._inspectorEls
    for i = 1, #els do
        if els[i]._findKey == key then return els[i] end
    end
    return nil
end

local function studioFillInspector(win, sec, hits, showBack)
    local UI, panel = win._UI, win._inspector
    if win._shownKey then win._scrollBy[win._shownKey] = panel:getYScroll() end
    local els = win._inspectorEls
    for i = 1, #els do panel:removeChild(els[i]) end
    win._inspectorEls = {}
    win._headerBox, win._shownOn, win._chipCount = nil, nil, nil
    local font = win._font or UIFont.Small
    local fontH = getTextManager():getFontHeight(font)
    -- 效果預覽照地圖畫（地圖文字倍率），高度不跟視窗字型走
    local mapH = getTextManager():getFontHeight(UIFont.Small)
    local ctx = { win = win, UI = UI, panel = panel, pn = win._playerNum or 0,
        x = 8, y = 8, w = math.max(1, panel:contentWidth() - 16), labelW = win._labelW,
        font = font, fontH = fontH, lineH = fontH + 2, previewH = math.max(64, mapH * 2 + 40),
        colors = win.theme.colors, noted = {} }
    if showBack then
        advance(ctx, addButton(ctx, getText("UI_MinidoracatMiniMap_StudioBack"), onBack))
    end
    local key
    if hits then
        key = "__search"
        buildResults(ctx, hits)
    else
        key = sec.id
        if sec.addon then buildAddon(ctx, sec)
        elseif sec == SEC_ADMIN then buildAdmin(ctx, sec)
        elseif sec == SEC_PERF then buildPerf(ctx, sec)
        elseif sec == Core.cleanSection then MapRows.buildClean(ctx, sec)
        else buildSection(ctx, sec) end
    end
    -- 內容高先自己設好（ScrollPanel 下一幀 prerender 才量），捲動位置才夾得對
    panel:setScrollHeight(math.max(ctx.y + 4, panel.height))
    local target = win._scrollToKey and studioFindEl(win, win._scrollToKey)
    win._scrollToKey = nil
    if target then
        panel:setYScroll(0)
        panel:scrollTo(target)
    else
        panel:setYScroll(win._scrollBy[key] or 0)
    end
    win._shownKey = key
end

local function studioRebuild(win)
    win._dirty = nil
    local UI = win._UI
    local pn = win._playerNum or 0
    studioFlushLayer(win)
    UI.Dropdown.close(win)
    local groups, list = studioSections(pn)
    -- 簽章含各分類的鎖定狀態（"!"）：伺服器開關分類時導覽列重建，列尾的鎖頭才跟著換
    local ids = {}
    for i = 1, #list do ids[i] = list[i].id .. (sectionEnabled(list[i], pn) and "" or "!") end
    local sig = table.concat(ids, ",")
    if sig ~= win._sig then
        win._sig = sig
        win._index = studioBuildIndex(list)
        win._nav:setGroups(studioNavGroups(win, groups))
    end
    local sec = list[1]
    for i = 1, #list do
        if list[i].id == win._selectedSec then sec = list[i] end
    end
    win._selectedSec = sec.id
    win._nav:refresh()
    -- 版面
    local font = win._font or UIFont.Small
    local fontH = getTextManager():getFontHeight(font)
    local navW, laneW, labelW = studioMeasure(list, fontH, font)
    local viewportW, viewportH = getPlayerScreenWidth(pn), getPlayerScreenHeight(pn)
    local sx, sy = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
    local pane = studioPaneLayout(viewportW, laneW + 28, navW)
    -- 單頁被 viewport 縮窄時，標籤欄照實際車道讓出 180 給滑桿與下拉框
    win._labelW = math.min(labelW, pane.inspectorW - 28 - 180)
    local titleH = win:titleBarHeight()
    local searchH = fontH + 10
    local bodyY = titleH + 8 + searchH + 8
    -- 垂直位置（從小地圖開）：小地圖中心在 viewport 下半＝視窗底與小地圖外框底齊平（原版快捷列
    -- 在它下面）；在上半＝視窗頂與小地圖頂齊平往下長（右上角的小地圖不會把視窗擠成 8 列）。
    -- 兩種都不低於看得見的原版快捷列頂、不出 viewport；世界地圖開＝viewport 底（留 8px）。
    -- 放不下才縮內容區（兩欄各自捲動），但至少留 8 列高（viewport 本身更矮時以 viewport 為準）
    local floorY, gap, topY = sy + viewportH, 8, sy
    win._topY = nil
    local mini = win._fromMini and getPlayerMiniMap(pn)
    if mini then
        local hotbar = getPlayerHotbar and getPlayerHotbar(pn)
        if hotbar and hotbar:isVisible() then floorY = math.min(floorY, hotbar:getY()) end
        -- 按鈕列「滑鼠懸停時」模式收合時外框不含按鈕列：補回它的高（原版收合也替它留位，
        -- ISMiniMap.lua:539-540），重建時視窗才不會跟著上下跳
        local top = mini:getAbsoluteY()
        local bottom = top + mini:getHeight()
        local bp = mini.bottomPanel
        if bp and not bp:isVisible() then bottom = bottom + bp:getHeight() + 1 end
        if top + bottom < 2 * sy + viewportH then
            topY = math.max(sy, top)
            win._topY = topY
        else
            floorY, gap = math.min(floorY, bottom), 0
        end
    end
    win._floorY = floorY
    local bodyH = math.max(80, math.min(math.max(540, (fontH + 8) * 24), floorY - gap - topY - bodyY - 8),
        math.min((fontH + 8) * 8, viewportH - bodyY - 16))
    win._pane = pane.mode
    win:setWidth(pane.windowW)
    win:setHeight(bodyY + bodyH + 8)
    win._search:setX(8)
    win._search:setY(titleH + 8)
    win._search:setWidth(math.max(1, pane.windowW - 16))
    local hits = studioQuery(win._index, win._query)
    local showInspector = pane.mode == "wide" or hits ~= nil or win._page == "inspector"
    local showNav = pane.mode == "wide" or not showInspector
    -- 單頁的分類清單不標選取：點目前分類也要觸發 onSelect（NavList 只在選取改變時回呼）；
    -- 搜尋結果不屬於任何分類，也不標選取（清掉搜尋字後回到原分類）
    win._nav:setSelected((showInspector and not hits) and sec.id or nil, true)
    local navScroll, inspector = win._navScroll, win._inspector
    navScroll:setVisible(showNav)
    inspector:setVisible(showInspector)
    if showNav then
        navScroll:setX(8)
        navScroll:setY(bodyY)
        navScroll:setWidth(pane.navW)
        navScroll:setHeight(bodyH)
        win._nav:setWidth(navScroll:contentWidth())
    end
    if showInspector then
        inspector:setX(showNav and (pane.navW + 16) or 8)
        inspector:setY(bodyY)
        inspector:setWidth(pane.inspectorW)
        inspector:setHeight(bodyH)
        studioFillInspector(win, sec, hits, pane.mode == "narrow")
    end
    -- 開著時重建後夾回：不低於視窗底下限、不出該玩家 viewport
    if win:isVisible() then
        local x, y = win:getX(), win:getY()
        if x + win.width > sx + viewportW then x = sx + viewportW - win.width end
        if x < sx then x = sx end
        if y + win.height > floorY then y = floorY - win.height end
        if y < sy then y = sy end
        win:setX(x)
        win:setY(y)
    end
end

-- 自訂區域資料到貨時的視窗自動刷新：zone 快取是原子替換（C2 契約：provider 恆回快取參照、
-- 更新即換新表），參照變＝資料變：逐外部 provider 比參照，變了才重建。每幀成本＝外部
-- provider 數次 pcall（fn 只回參照，純 Lua）＋等值比較；provider 拋錯記為 false
local function unifiedZoneRefsDirty(win)
    local refs = win._zoneRefs
    local dirty = false
    for i = 1, #registeredZoneProviders do
        local p = registeredZoneProviders[i]
        if not p.internal then
            local ok, zones = pcall(p.fn)
            local ref = (ok and zones) or false
            local key = p.owner or ("#" .. i)
            if refs[key] ~= ref then
                refs[key] = ref
                dirty = true
            end
        end
    end
    return dirty
end

-- 沙盒閘、牲畜模式、政策 revision 與管理員資格的 live signature（距離上限由 SliderRow 自己每幀問）
-- test:settings-studio-live:start
local function studioLiveSettingsDirty(win)
    local pn = win._playerNum or 0
    local zombie = sandboxGate("AllowZombieDots", true, pn) ~= false
    local animals = sandboxGate("AllowAnimalDots", true, pn) ~= false
    local vehicles = sandboxGate("AllowVehicleDots", true, pn) ~= false
    local livestock = livestockVisibilityMode(pn)
    local dirty = win._liveZombie ~= zombie or win._liveAnimals ~= animals
        or win._liveVehicles ~= vehicles or win._liveLivestock ~= livestock
    win._liveZombie, win._liveAnimals = zombie, animals
    win._liveVehicles, win._liveLivestock = vehicles, livestock
    -- policy revision＝沙盒值或本機旗標的變動計數；role eligibility 另需逐幀
    -- 輪詢——管理員被升／降權不經任何寫入路徑，revision 不會動，只能直接比資格
    local rev = Policy and Policy.getRevision() or 0
    local admin = adminSectionEligible(pn)
    if win._liveRev ~= rev or win._liveAdmin ~= admin then dirty = true end
    win._liveRev, win._liveAdmin = rev, admin
    return dirty
end
-- test:settings-studio-live:end

local function studioSave(win)
    win._saveDirty = nil
    if PZAPI and PZAPI.ModOptions then PZAPI.ModOptions:save() end
end

local function studioPrerender(self)
    -- 字型模式依擁有者 viewport 與遊戲字級決定：變了（換解析度、分割畫面加人）＝關掉、
    -- 以新字型重開（框架元件的字型在建構時定）
    local pn = self._playerNum or 0
    if studioFont(pn) ~= self._font then
        local outer = self._fromMini and getPlayerMiniMap(pn) or self._outer
        self:close()
        Core.toggleSettingsWindow(outer)
        return
    end
    if unifiedZoneRefsDirty(self) then
        self._sig = nil -- 區域類別也在搜尋索引裡
        self._dirty = true
    end
    if studioLiveSettingsDirty(self) then self._dirty = true end
    -- 停在「其他玩家標記」分類時每 30 幀比一次作者清單簽章（新分享、陣營進出、世界地圖右鍵隱藏），
    -- 變了就重畫 chip；第一次只記下來（剛重建過）
    if self._selectedSec == SEC_REMOTE.id and Core.remoteListSig then
        self._remoteTick = (self._remoteTick or 0) + 1
        if self._remoteTick >= 30 then
            self._remoteTick = 0
            local sig = Core.remoteListSig(pn)
            if self._remoteSig ~= nil and sig ~= self._remoteSig then self._dirty = true end
            self._remoteSig = sig
        end
    end
    local mouseDown = isMouseButtonDown and isMouseButtonDown(0)
    if not mouseDown then
        if self._saveDirty then studioSave(self) end
        if self._layerPending then studioFlushLayer(self) end
    end
    if self._dirty then
        local ok, err = pcall(studioRebuild, self)
        if ok then
            self._rebuildErrLogged = nil
        else
            self._dirty = true -- 下一幀重試
            if not self._rebuildErrLogged then
                self._rebuildErrLogged = true
                print("[MinidoracatMiniMap] settings rebuild failed, retrying: " .. tostring(err))
            end
        end
    end
    self._UI.Window.prerender(self)
end

-- 顯示／隱藏：框架 Window 顯示時固定為 player 0 接手把（Window.lua onShown）；分割畫面的
-- 擁有者可能是別人，這裡改成擁有者本人在用手把才接手（原版先例 ISMiniMap.lua:595-597），
-- 隱藏時還原原焦點（手把 B＝Focus 關窗，原焦點＝小地圖外框，ISMiniMap.lua:173-177 同義）
local function studioSetVisible(self, visible)
    local was = self.javaObject ~= nil and self:getIsVisible()
    ISPanel.setVisible(self, visible)
    if was == (visible == true) then return end
    local Focus = self._UI.Focus
    if not Focus then return end
    if visible then
        Focus.onFocus(self)
        local pn = self._playerNum or 0
        if JoypadState and JoypadState.players[pn + 1] then Focus.takeJoypad(self, pn) end
    else
        Focus.releaseJoypad(self)
        Focus.clear(self)
    end
end

local function studioOnClose(win)
    if win._saveDirty then studioSave(win) end
    studioFlushLayer(win)
    win._UI.Dropdown.close(win)
    -- 手把玩家關窗：原焦點已不在畫面上時（Focus 還給角色＝nil），回到自己的小地圖
    local pn = win._playerNum or 0
    if JoypadState and JoypadState.players[pn + 1] and getJoypadFocus and getJoypadFocus(pn) == nil then
        local mm = getPlayerMiniMap(pn)
        if mm and mm:isReallyVisible() then setJoypadFocus(pn, mm) end
    end
end

local function onSearchChange(field, text)
    local win = field._win
    local q = studioNormalizeQuery(text)
    if q ~= win._query then
        win._query = q
        studioMarkDirty(win)
    end
end

local function onNavSelect(win, id)
    studioSelect(win, id)
end

-- opaque（框架 rev 18）：本體與彈出清單不透明，後面的角色與視窗的字不透出來（預設 surface 是 0.8 的黑）；
-- rev 17 框架不認這個欄位，照舊半透明
local function studioCreate(UI, font)
    local win = UI.Window.new{ x = 0, y = 0, width = 600, height = 400, icon = "sliders", font = font,
        title = getText("UI_MinidoracatMiniMap_StudioTitle"), onClose = studioOnClose, opaque = true }
    win._font = font
    win._UI = UI
    win.setVisible = studioSetVisible
    win.prerender = studioPrerender
    win._inspectorEls, win._scrollBy, win._zoneRefs = {}, {}, {}
    win._selectedSec, win._page, win._query, win._playerNum = SEC_BASE.id, "nav", "", 0
    win:setVisible(false)
    win:addToUIManager()
    local search = UI.TextField.new{ x = 8, y = win:titleBarHeight() + 8, width = 300, font = font,
        placeholder = getText("UI_MinidoracatMiniMap_StudioSearchHint"), clearButton = true,
        onChange = onSearchChange }
    search._win = win
    win._search = search
    win:addChild(search)
    win._navScroll = UI.ScrollPanel.new{ width = 200, height = 200, font = font }
    win:addChild(win._navScroll)
    win._nav = UI.NavList.new{ width = 180, groups = {}, target = win, onSelect = onNavSelect, font = font }
    win._navScroll:addChild(win._nav)
    win._inspector = UI.ScrollPanel.new{ width = 300, height = 200 }
    win:addChild(win._inspector)
    unifiedZoneRefsDirty(win) -- 播種參照快照（避免首幀誤判 dirty 多重建一次）
    studioLiveSettingsDirty(win)
    return win
end

-- 框架探測：設定視窗需要 rev 17 的全部元件；缺任一就不開新視窗（地圖本身照常 fail-soft）
-- test:settings-studio-framework:start
local function studioFramework()
    local UI = MinidoracatUI and MinidoracatUI.v1
    if not (UI and UI.API_MAJOR == 1 and type(UI.API_REVISION) == "number" and UI.API_REVISION >= 17) then
        return nil
    end
    local c = UI.CAPABILITIES
    if c and c.window and c.controls and c.dropdown and c.scrollPanel and c.textWrap
            and c.navList and c.sliderRow and c.preview and c.controlTooltips then
        return UI
    end
    return nil
end

-- 每按一次提示一次：框架有 Toast 用 Toast，否則玩家頭上的提示字。Toast 預設單行截字、停 3 秒，
-- 整句（含最後的 ESC 路徑）要換行顯示並停久一點：maxLines 是 rev 5 起的欄位，更舊的框架忽略
local function studioNeedFramework(pn)
    local text = getText("UI_MinidoracatMiniMap_NeedFramework")
    local UI = MinidoracatUI and MinidoracatUI.v1
    if UI and UI.CAPABILITIES and UI.CAPABILITIES.toast and UI.Toast
            and pcall(UI.Toast.show, { title = getText("UI_MinidoracatMiniMap_Options"), message = text,
                maxLines = 4, holdMs = 8000 }) then
        return
    end
    local player = getSpecificPlayer(pn)
    if player and HaloTextHelper then HaloTextHelper.addBadText(player, text) end
end
-- test:settings-studio-framework:end

local function toggleSettingsWindow(outer)
    local pn = outer and outer.playerNum or 0
    local UI = studioFramework()
    if not UI then
        studioNeedFramework(pn)
        return
    end
    local win = settingsUI
    local wasVisible = win ~= nil and win:isVisible()
    if wasVisible then
        -- 同一位玩家再按＝關閉，但視窗被世界地圖蓋住時看不見：改走下方重建重定位＋置頂，一按就出現
        -- （Core.isBehindWorldMap 在 _Search.lua）。不同玩家按（分割畫面：世界地圖單例／各自小地圖
        -- 都會轉呼此處）＝改掛新擁有者重建重定位，而不是把前一位的視窗關掉——
        -- 否則 P2 第一按只會關 P1 的窗，或直接沿用 P1 身分讀寫引擎選項
        if win._playerNum == pn and not (Core.isBehindWorldMap and Core.isBehindWorldMap(win, pn)) then
            win:close()
            return
        end
        if win._playerNum ~= pn and UI.Focus then UI.Focus.releaseJoypad(win) end
    end
    -- 字型模式依新擁有者決定；和現有視窗不同＝換一個（沿用目前分類）
    local font = studioFont(pn)
    if win and win._font ~= font then
        local selected = win._selectedSec
        if win:isVisible() then win:close() end
        win._UI.Dropdown.close(win)
        win:removeFromUIManager()
        win, wasVisible = nil, false
        settingsUI = studioCreate(UI, font)
        settingsUI._selectedSec = selected
    end
    if not win then
        if not settingsUI then settingsUI = studioCreate(UI, font) end
        win = settingsUI
    end
    win._playerNum = pn -- 視窗擁有者（分割畫面各自讀寫自己的小地圖）
    win._outer = outer
    win._fromMini = outer ~= nil and outer.inner ~= nil -- 小地圖外框（ISMiniMapOuter）才有 inner；世界地圖沒有
    win._sig = nil      -- 分類成員依擁有者判定（管理員資格、addon visible(pn)）
    studioLiveSettingsDirty(win)
    studioRebuild(win) -- 開窗即重建＝同步現值（可能在 ESC 選項頁被改過）
    -- 靠小地圖（或世界地圖）左側：小地圖＝依上下半對齊外框頂或底（見 studioRebuild），世界地圖＝頂與地圖頂齊平；夾進該玩家 viewport
    local sx, sy = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
    local sw = getPlayerScreenWidth(pn)
    local x = (outer and outer.getAbsoluteX and outer:getAbsoluteX() or sx) - win.width - 8
    local y = outer and outer.getAbsoluteY and outer:getAbsoluteY() or sy
    if win._fromMini then y = win._topY or (win._floorY - win.height) end
    if x < sx then x = sx end
    if x + win.width > sx + sw then x = sx + sw - win.width end
    if y + win.height > win._floorY then y = win._floorY - win.height end
    if y < sy then y = sy end
    win:setX(x)
    win:setY(y)
    win:setVisible(true)
    if wasVisible and UI.Focus and JoypadState and JoypadState.players[pn + 1] then
        UI.Focus.takeJoypad(win, pn) -- 已開著時換擁有者：setVisible 不會再觸發接手
    end
    win:bringToTop()
end
-- 主檔開窗入口（小地圖齒輪 onButton4 wrap／世界地圖爪印鈕）呼叫時查表＋nil 防呆
Core.toggleSettingsWindow = toggleSettingsWindow
-- 世界地圖 MiniMap 面板（_WorldPanel.lua）判「顯示在」格能不能操作：同設定視窗的伺服器閘門、牲畜與安全屋模式
Core.settingsEntryEnabled = entryEnabled
-- 同一份判定的原因翻譯鍵（nil＝可操作）；第 3 參 sec 選用（傳了才算分類閘）
Core.settingsEntryDisabledKey = MapRows.disabledKey
-- 外部改動引擎選項後的視窗刷新（小地圖視角鈕等）：視窗開著且屬同玩家才重建——
-- 關著/他人視窗不動（開窗本就重建、他人視窗讀的是他自己的小地圖）
Core.refreshSettingsWindow = function(pn)
    if settingsUI and settingsUI:isVisible() and settingsUI._playerNum == (pn or 0) then
        studioRebuild(settingsUI)
    end
end
-- 主檔 modOptions:apply() 尾端呼叫：視窗自己觸發的 apply 只刷新導覽開關；ESC 頁「套用」
-- 改了值＝下一幀重建 inspector（控制項重讀現值）
Core.settingsAfterApply = function()
    local win = settingsUI
    if not (win and win:isVisible()) then return end
    studioNavRefresh(win)
    if not applyingFromWindow then studioMarkDirty(win) end
end
-- 測試與 E2E 的觀測面（不是公開 API）：視窗、導覽、inspector、搜尋欄、目前分類、
-- 目前顯示的控制項清單與分類 id 清單；selectSection(id[, findKey]) 立即切分類並重建
Core.settingsWindow = function()
    local win = settingsUI
    if not win then return nil end
    local ids = {}
    local _, list = studioSections(win._playerNum or 0)
    for i = 1, #list do ids[i] = list[i].id end
    return {
        win = win, nav = win._nav, navScroll = win._navScroll, inspector = win._inspector,
        search = win._search, selected = win._selectedSec, controls = win._inspectorEls,
        sections = ids, pane = win._pane,
        find = function(key) return studioFindEl(win, key) end,
        selectSection = function(id, findKey)
            studioSelect(win, id, findKey)
            studioRebuild(win)
        end,
        rebuild = function() studioRebuild(win) end,
    }
end

-- 公開 addon client-settings API（版本見 settingsApiVersion）。ownerModId 是唯一身分：同 owner 重註冊
-- 視為熱重載更新，不同 addon 即使自選同名 label 也不互相覆蓋。外部 spec
-- 在註冊期完整驗證並複製；壞值 fail closed，不得把整個 MiniMap 設定窗炸掉。
-- 導覽列只顯示分類名稱與圖標，不讀取、保存或計算摘要／數量 callback。
-- test:addon-settings-registry:start
local function normalizeAddonSettings(ownerModId, spec)
    if type(ownerModId) ~= "string" or ownerModId == ""
            or type(spec) ~= "table" or type(spec.label) ~= "string"
            or spec.label == "" then return nil end
    -- API v1 相容：舊呼叫端可繼續傳 spec.lane，但地圖顯示設定不讀、不正規化、
    -- 不複製也不保存它。v2 另複製 actions（最多 16）；v3 另收選用 visible(pn)
    -- （見 addonSectionSync）；v4 另複製 sliders（最多 32）；v5 另收 icon／group／order
    -- （側欄圖標與分組排序）與 layers（marker 圖層，值由本 MOD 存 MarkerLayers）。
    if spec.visible ~= nil and type(spec.visible) ~= "function" then return nil end
    local icon, group, order = spec.icon, spec.group, spec.order
    if icon == nil then icon = "plug" elseif type(icon) ~= "string" or icon == "" then return nil end
    if group == nil then group = "addon" elseif type(group) ~= "string" then return nil end
    if group ~= "admin" then group = "addon" end
    if order == nil then order = 100
    elseif type(order) ~= "number" or order ~= order or order == math.huge
            or order == -math.huge then return nil end
    -- v6 blocks：分類內小標題（翻譯鍵，1～8 個）；ticks／combos／sliders／actions 各項選用 block＝1..#blocks 的
    -- 整數（沒寫＝畫在所有小標題之前）。沒帶 blocks 時任何 block 都拒收；沒帶的 spec 正規化結果同 v5
    local blocks, blockN = spec.blocks, 0
    if blocks ~= nil then
        if type(blocks) ~= "table" then return nil end
        blockN = #blocks
        if blockN < 1 or blockN > 8 then return nil end
        for i = 1, blockN do
            if type(blocks[i]) ~= "string" or blocks[i] == "" then return nil end
        end
    end
    local function badBlock(b)
        return b ~= nil and (type(b) ~= "number" or math.floor(b) ~= b or b < 1 or b > blockN)
    end
    local out = { label = spec.label, ticks = {}, combos = {}, sliders = {}, actions = {},
        layers = {}, visible = spec.visible, icon = icon, group = group, order = order }
    if blocks then
        out.blocks = {}
        for i = 1, blockN do out.blocks[i] = blocks[i] end
    end
    local ticks = spec.ticks
    if ticks ~= nil and type(ticks) ~= "table" then return nil end
    local tickN = ticks and #ticks or 0
    if tickN > 32 then return nil end
    for i = 1, tickN do
        local e = ticks[i]
        if type(e) ~= "table" or type(e.label) ~= "string" or e.label == ""
                or type(e.get) ~= "function" or type(e.set) ~= "function"
                or (e.tooltip ~= nil and type(e.tooltip) ~= "string")
                or (e.default ~= nil and type(e.default) ~= "boolean") or badBlock(e.block) then return nil end
        -- default 缺＝nil（v5）：「重設此分類」略過，不再把未宣告預設的勾選寫成 false
        out.ticks[i] = { label = e.label, tooltip = e.tooltip,
            default = e.default, get = e.get, set = e.set, block = e.block }
    end
    local combos = spec.combos
    if combos ~= nil and type(combos) ~= "table" then return nil end
    local comboN = combos and #combos or 0
    if comboN > 32 then return nil end
    for i = 1, comboN do
        local e = combos[i]
        if type(e) ~= "table" then return nil end
        local items = e.items
        local itemN = type(items) == "table" and #items or 0
        if type(e.label) ~= "string" or e.label == ""
                or type(e.get) ~= "function" or type(e.set) ~= "function"
                or (e.tooltip ~= nil and type(e.tooltip) ~= "string")
                or (e.default ~= nil and type(e.default) ~= "number")
                or itemN < 1 or itemN > 20 or badBlock(e.block) then return nil end
        for j = 1, itemN do
            if type(items[j]) ~= "string" or items[j] == "" then return nil end
        end
        local default = e.default or 1
        if default % 1 ~= 0 or default < 1 or default > itemN then return nil end
        local copyItems = {}
        for j = 1, itemN do copyItems[j] = items[j] end
        out.combos[i] = { label = e.label, tooltip = e.tooltip,
            default = default, get = e.get, set = e.set, items = copyItems, block = e.block }
    end
    local sliders = spec.sliders
    if sliders ~= nil and type(sliders) ~= "table" then return nil end
    local sliderN = sliders and #sliders or 0
    if sliderN > 32 then return nil end
    for i = 1, sliderN do
        local e = sliders[i]
        if type(e) ~= "table" then return nil end
        local lo, hi, step = e.min, e.max, e.step
        -- 有限數：NaN（自身不等）與 ±inf 都拒收
        if type(e.label) ~= "string" or e.label == ""
                or type(e.get) ~= "function" or type(e.set) ~= "function"
                or (e.tooltip ~= nil and type(e.tooltip) ~= "string")
                or (e.fmt ~= nil and type(e.fmt) ~= "string")
                or type(lo) ~= "number" or lo ~= lo or lo == math.huge or lo == -math.huge
                or type(hi) ~= "number" or hi ~= hi or hi == math.huge
                or type(step) ~= "number" or step ~= step
                or lo >= hi or step <= 0 or step > hi - lo or badBlock(e.block) then return nil end
        local default = e.default
        if default == nil then default = lo end
        if type(default) ~= "number" or default < lo or default > hi then return nil end
        if default < hi then -- 對齊格點（同 addonSliderSnap；max 不在格點上時仍可為 default）
            default = lo + math.floor((default - lo) / step + 0.5) * step
            if default > hi then default = hi end
        end
        -- 數值格式：預設整數範圍用 "%d"、否則兩位小數；在真 runtime 試格式化兩端，
        -- 拋錯或結果超過 24 字（數值標放不下）整個 spec 拒收
        local fmt = e.fmt
        if fmt == nil then fmt = (lo % 1 == 0 and step % 1 == 0) and "%d" or "%.2f" end
        local okLo, sLo = pcall(string.format, fmt, lo)
        local okHi, sHi = pcall(string.format, fmt, hi)
        if not okLo or not okHi or type(sLo) ~= "string" or type(sHi) ~= "string"
                or #sLo > 24 or #sHi > 24 then return nil end
        out.sliders[i] = { label = e.label, tooltip = e.tooltip, min = lo, max = hi,
            step = step, default = default, fmt = fmt, get = e.get, set = e.set, block = e.block }
    end
    local actions = spec.actions
    if actions ~= nil and type(actions) ~= "table" then return nil end
    local actionN = actions and #actions or 0
    if actionN > 16 then return nil end
    for i = 1, actionN do
        local e = actions[i]
        if type(e) ~= "table" or type(e.label) ~= "string" or e.label == ""
                or type(e.tooltip) ~= "string" or e.tooltip == ""
                or type(e.run) ~= "function"
                or (e.enabled ~= nil and type(e.enabled) ~= "function") or badBlock(e.block) then return nil end
        out.actions[i] = { label = e.label, tooltip = e.tooltip,
            run = e.run, enabled = e.enabled, block = e.block }
    end
    -- v5 layers：最多 8 層、id 在 spec 內唯一；壞值整個 spec 拒收。owner 不得含 MarkerLayers
    -- 序列化的分隔字元（; = ,），否則存值會被讀錯成別層
    local layers = spec.layers
    if layers ~= nil and type(layers) ~= "table" then return nil end
    local layerN = layers and #layers or 0
    if layerN > 8 or (layerN > 0 and ownerModId:find("[;=,]")) then return nil end
    local seen = {}
    for i = 1, layerN do
        local e = layers[i]
        if type(e) ~= "table" or type(e.id) ~= "string" or not e.id:match("^[%w_%-]+$")
                or seen[e.id] or type(e.label) ~= "string" or e.label == ""
                or (e.show ~= nil and type(e.show) ~= "table")
                or (e.names ~= nil and type(e.names) ~= "table")
                or (e.sample ~= nil and type(e.sample) ~= "table") then return nil end
        local size = e.size
        if size == nil then size = 16 end
        if type(size) ~= "number" or size % 1 ~= 0 or size < 8 or size > 48 then return nil end
        local labels = { e.namesMiniLabel, e.namesWorldLabel }
        for j = 1, 2 do
            if labels[j] ~= nil and (type(labels[j]) ~= "string" or labels[j] == "") then return nil end
        end
        -- show／names 的 mini、world：缺＝true，非布林拒收
        local flags = { true, true, true, true }
        local src = { e.show and e.show.mini, e.show and e.show.world,
            e.names and e.names.mini, e.names and e.names.world }
        for j = 1, 4 do
            if src[j] ~= nil then
                if type(src[j]) ~= "boolean" then return nil end
                flags[j] = src[j]
            end
        end
        seen[e.id] = true
        out.layers[i] = { id = e.id, label = e.label, size = size,
            show = { mini = flags[1], world = flags[2] },
            names = e.names and { mini = flags[3], world = flags[4] } or nil,
            namesMiniLabel = e.namesMiniLabel, namesWorldLabel = e.namesWorldLabel,
            sample = e.sample }
    end
    return out
end

-- v6：blocks（分類內小標題）＋各項 block；v5：icon／group／order／layers、tick default 缺＝nil；
-- v4：sliders；v3：spec.visible(pn)；v2：actions
MinidoracatMiniMapAPI.settingsApiVersion = 6
function MinidoracatMiniMapAPI.registerSettingsSection(ownerModId, spec)
    local normalized = normalizeAddonSettings(ownerModId, spec)
    if not normalized then
        print("[MinidoracatMiniMap] registerSettingsSection bad arguments: "
            .. tostring(ownerModId))
        return false
    end
    local sec = addonSettingsById[ownerModId]
    if sec then
        sec.label = normalized.label
        sec.addon = normalized
        sec.visibleErrLogged = nil -- 新 visible 的錯誤值得記一次新 log
    else
        -- seq＝註冊序（同 order 時的排序鍵，再註冊沿用）
        sec = { id = "addon_" .. ownerModId, label = normalized.label, addon = normalized,
            owner = ownerModId, seq = #addonSectionOrder + 1 }
        addonSettingsById[ownerModId] = sec
        addonSectionOrder[#addonSectionOrder + 1] = sec
    end
    sec.icon, sec.group, sec.order = normalized.icon, normalized.group, normalized.order
    -- marker 圖層預設值交給 _Markers（載入序在本檔之前；缺＝圖層照 v2 畫）
    if Core and Core.registerMarkerLayers then Core.registerMarkerLayers(ownerModId, normalized.layers) end
    if settingsUI then
        settingsUI._sig = nil -- 成員或標籤變了：導覽與搜尋索引一起重建
        if settingsUI:isVisible() then studioMarkDirty(settingsUI) end
    end
    return true
end
-- test:addon-settings-registry:end

Events.OnGameStart.Add(function()
    if settingsUI then
        settingsUI._UI.Dropdown.close(settingsUI)
        settingsUI:setVisible(false)
        settingsUI:removeFromUIManager()
        settingsUI = nil
    end
end)
