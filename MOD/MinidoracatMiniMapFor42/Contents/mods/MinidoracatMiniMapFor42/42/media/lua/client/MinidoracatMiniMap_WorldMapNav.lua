-- MinidoracatMiniMap_WorldMapNav.lua
-- 本檔範圍：世界地圖（M）的導航與座標整合——(1) 底部置中玩家座標列（ShowPlayerCoords
-- 同一開關管小地圖與世界地圖）；(2) 右鍵選單（內容與小地圖共用 Core.mapMenuFill，_Nav.lua）；
-- (3) 導航旗標/邊緣箭頭同步畫在世界地圖上（世界地圖蓋住小地圖時小地圖整張
-- 不畫，主檔 Core.hideCoveredMap；世界地圖側自繪補位）。
-- 繪製與導航狀態全部共用主檔實作（Core.drawNavTargets/drawPlayerCoords/nav*），
-- 兩表面相容依據：ISWorldMap.lua:268 與 ISMiniMap.lua:192 同走 getAPIv3()，
-- 共用函式只依賴 mapAPI/width/height/playerNum 與 ISUIElement 繪製方法（主檔
-- zone/動物繪製共用同一組相容論證）。
-- 拆檔緣由：主檔 Kahlua 主 chunk locvar 貼 200 上限（同 _FloatIcon/_Ghost），
-- 新 wrap 的 upvalue 一律進本檔額度；載入序＝同目錄字母序，本檔最後載。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) then return end

--------------------------------------------------------------------------------
-- 右鍵選單回呼：與小地圖側同名方法（ISMiniMapInner:onMinidoracat*）鏡像，
-- 經 Core 閉包共用同一批導航狀態/持久化/分享路徑；self 只取 playerNum。
-- 複製回饋寫 self._minidoracatCopiedUntil＝座標列琥珀提示錨定世界地圖實例
--------------------------------------------------------------------------------
function ISWorldMap:onMinidoracatSetTarget(worldX, worldY)
    Core.navPromptTarget(self.playerNum or 0, worldX, worldY, nil, "replace")
end

function ISWorldMap:onMinidoracatClearTarget()
    Core.navPromptClear(self.playerNum or 0)
end

function ISWorldMap:onMinidoracatShareTarget()
    Core.navShareTarget(self.playerNum or 0)
end

-- z 固定 0＝地面層：地圖俯視點擊格無樓層資訊，同小地圖/原版 /teleportto x,y,0 慣例
function ISWorldMap:onMinidoracatCopyCoords(wx, wy)
    Core.copyCoordsText(self, string.format("%d,%d,0", wx, wy))
end

-- 搜尋視窗（本體 _Search.lua；引擎冷啟動由其 winRefresh 泵對 live 表面處理）。右鍵最後一項
-- 「搜尋、收藏、行程與道路...」：開視窗或切到搜尋頁，視窗開著也不關（按鈕列的放大鏡才是開／關）
function ISWorldMap:onMinidoracatSearch()
    if Core.toggleSearchWindow then
        Core.toggleSearchWindow(self.playerNum or 0, "search")
    end
end

function ISWorldMap:onMinidoracatAddStop(worldX, worldY)
    Core.navPromptTarget(self.playerNum or 0, worldX, worldY, nil, "append")
end
-- 先去這裡：插在第一個待前往站之前並明確開始導航（不啟自駕）。取代舊的
-- 「設為下一站」（op=next）——沒有別名，也沒有留舊語意入口
function ISWorldMap:onMinidoracatPriorityStop(worldX, worldY)
    Core.navPromptTarget(self.playerNum or 0, worldX, worldY, nil, "priority")
end
function ISWorldMap:onMinidoracatItinerary()
    Core.toggleSearchWindow(self.playerNum or 0, "itinerary")
end
function ISWorldMap:onMinidoracatPauseNav()
    Core.navPauseItinerary(self.playerNum or 0, "cancelled")
end

--------------------------------------------------------------------------------
-- 右鍵選單：原版 onRightMouseUp（ISWorldMap.lua:907-982）三段——
--   (a) symbolsUI 工具取消（:908-910，ISWorldMapSymbols.lua:1597-1611）→ 原樣透傳；
--   (b) 非 debug/admin：return false（:911-913）→ 自建 ISContextMenu.get(playerNum,…)
--       （同原版 :917 座標式；playerNum 而非硬編 0＝分割畫面歸屬正確）；
--   (c) debug/admin：ISContextMenu.get(0, …) 建除錯選單回 true（:914-981）→ 追加同一單例。
-- 前手建沒建選單看 getPlayerContextMenu(pn) 的可見性，不信回傳值：DebugMenu 系建了選單
-- 回 nil（DebugMenuCore.lua:244-250），只看 handled 會走自建、get 的 clear
-- （ISContextMenu.lua:1166-1170）把它洗掉。呼叫前手前先藏殘留選單（原版 get 同樣先
-- hideAndChildren 再重顯，:1168），事後可見＝這一下建的。追加以「已有本 MOD 第一項」冪等。
-- 開圖自癒：Cheat Menu Reborn 在 OnGameStart 整個覆寫且非 debug 不呼叫前手
-- （CMR_MapTeleport.lua:27-55）、DebugMenu 系載入期直接賦值（DebugMenuCore.lua:304）——
-- 後載即把本 wrap 踢掉；ShowWorldMap 是所有開圖路徑的匯合點（ISReadWorldMap.lua:25、
-- ISWorldMap.lua:1626），每次開圖不是我們的函式就把當下那個當前手重包。案例見 AGENTS 踩坑錄。
--------------------------------------------------------------------------------
-- test:wm-rightclick:start
local REHOOK_MAX = 8 -- ponytail: 兩個 MOD 都在開圖時重包會互踢成無限鏈，8 次後放手讓對方贏
local rehooks = 0
local navRightMouseUp -- 本 MOD 的 handler；重包時比對身分

local function installWMRightMouseUp()
    local prev = ISWorldMap.onRightMouseUp
    if not prev or prev == navRightMouseUp then return end
    if navRightMouseUp then
        if rehooks >= REHOOK_MAX then return end
        rehooks = rehooks + 1
        print("[MinidoracatMiniMap] worldmap right-click hook replaced by another mod; re-wrapping ("
            .. rehooks .. "/" .. REHOOK_MAX .. ")")
    end
    navRightMouseUp = function(self, x, y)
        local sym = self.symbolsUI
        if sym and (sym.currentTool ~= nil or sym.ignoreRightMouseUp) then
            return prev(self, x, y) -- 工具取消路徑，不動
        end
        local pn = self.playerNum or 0
        local own = getPlayerContextMenu(pn)
        if own and own:isVisible() then own:hideAndChildren() end
        local handled = prev(self, x, y)
        local playerObj = getSpecificPlayer(pn)
        if not playerObj then return handled end -- debug 主選單地圖：無玩家不加項
        local context
        if own and own:isVisible() then
            context = own -- 前手這一下建的（原版 debug／DebugMenu／CMR）
        elseif handled then
            context = getPlayerContextMenu(0) -- 原版 debug 硬編 0；分割畫面 pn≠0 由此接
        else
            context = ISContextMenu.get(pn, x + self:getAbsoluteX(), y + self:getAbsoluteY())
        end
        if not context then return handled end
        -- 鏈裡兩層都是我們：已加過（getOptionFromName＝ISContextMenu.lua:889）。冪等標記是本 MOD
        -- 第一項，它的字隨有無待前往站換（Core.mapMenuFill），兩種都查
        if context:getOptionFromName(getText("UI_MinidoracatMiniMap_SetTarget"))
            or context:getOptionFromName(getText("UI_MinidoracatMiniMap_SearchSetTarget")) then
            return true
        end
        -- 2 參 uiToWorld 用例 ISWorldMap.lua:939-940；選單內容與小地圖共用（_Nav.lua）
        Core.mapMenuFill(context, self, pn, self.mapAPI:uiToWorldX(x, y), self.mapAPI:uiToWorldY(x, y),
            playerObj)
        -- 游標下是別人分享的標記：最後一項「隱藏 X 的標記」（_RemoteSymbols.lua；缺檔＝不加）
        if Core.remoteSymbolHideOption then Core.remoteSymbolHideOption(context, self, x, y) end
        return true
    end
    ISWorldMap.onRightMouseUp = navRightMouseUp
end

if ISWorldMap and ISWorldMap.onRightMouseUp then
    installWMRightMouseUp()
    if ISWorldMap.ShowWorldMap then
        local originalNavShowWorldMap = ISWorldMap.ShowWorldMap
        -- 原版 ISWorldMap.lua:1626 只傳 playerNum；Kahlua 少傳不保證 nil，其餘 ... 原樣轉
        function ISWorldMap.ShowWorldMap(playerNum, ...)
            originalNavShowWorldMap(playerNum, ...)
            installWMRightMouseUp()
        end
    end
end

-- Extraction Mode's passive raid overlay inherits empty right-click callbacks.
-- B42 UIElement treats their nil result as consumed even with mouse events off.
-- Install after mod loading; preserve upstream handlers and explicit results.
local function installExtractionMapPassThrough()
    local overlay = type(ExtractionMode) == "table" and ExtractionMode.MapOverlay
    if type(overlay) ~= "table" then return end
    -- Kahlua rawget follows parent tables; pairs lists only this class's keys.
    local own = {}
    for key in pairs(overlay) do own[key] = true end
    for _, method in ipairs({ "onRightMouseDown", "onRightMouseUp" }) do
        local original = overlay[method]
        if type(original) == "function" and not own[method]
            and original == ISUIElement[method] then
            overlay[method] = function(self, x, y)
                local handled = original(self, x, y)
                if handled == nil and self:isWantMouseEvents() == false then
                    return false
                end
                return handled
            end
        end
    end
end
Events.OnGameStart.Add(installExtractionMapPassThrough)
-- test:wm-rightclick:end

--------------------------------------------------------------------------------
-- 世界地圖加繪：座標列先畫、導航後畫（導航距離標籤可壓座標膠囊之上，同小地圖
-- 呼叫序）。prerender＝畫在子元件（按鈕列/圖例/符號面板）之下、引擎地圖與主檔
-- zone/動物加繪之上（本檔最後載＝wrap 最外層，原鏈先跑完才輪到本檔）。
-- 本層只讀行程；抵達不依賴世界地圖是否顯示。繪製錯誤沿用 pcall＋log-once。
--------------------------------------------------------------------------------
-- test:wm-prerender:start
-- 手把在地圖上按 A 要開本 MOD 動作選單的前置條件（與原版 ISWorldMap:onJoypadDown :1344-1354 互補）：
-- symbolsUI.currentTool（含原版符號與本 MOD 手繪／道路工具）、mouseOverPrintMedia、mouseOverStashMap
-- 三者都不成立，且有本機玩家與 mapAPI
function Core.wmPadMenuReady(map, pn)
    if not (map and map.mapAPI) then return false end
    local sym = map.symbolsUI
    if sym and sym.currentTool ~= nil then return false end
    if map.mouseOverPrintMedia or map.mouseOverStashMap then return false end
    local slot = pn or map.playerNum or 0
    return getSpecificPlayer(slot) ~= nil
end

-- 準星下方 A 鍵提示：只在手把焦點在地圖上（self.joyfocus）且條件成立時畫
function Core.drawWorldMapPadHint(map)
    if not (map and map.joyfocus and Core.wmPadMenuReady(map, nil)) then return end
    local tm = getTextManager and getTextManager()
    if not tm then return end
    local font = UIFont.Small
    local label = getText("UI_MinidoracatMiniMap_WmHereActions")
    local fontH = tm:getFontHeight(font)
    local textW = tm:MeasureStringX(font, label)
    local tex = Joypad and Joypad.Texture and Joypad.Texture.AButton or nil
    local iconSz = tex and math.max(16, fontH) or 0
    local gap = tex and 5 or 0
    local padX, padY = 8, 3
    local boxW = padX * 2 + iconSz + gap + textW
    local boxH = math.max(iconSz, fontH) + padY * 2
    local bx = math.floor((map.width or 0) / 2 - boxW / 2)
    local by = math.floor((map.height or 0) / 2 + 18)
    map:drawRect(bx, by, boxW, boxH, 0.72, 0.06, 0.06, 0.06)
    map:drawRectBorder(bx, by, boxW, boxH, 0.55, 0.45, 0.45, 0.45)
    if tex then
        map:drawTextureScaled(tex, bx + padX, by + math.floor((boxH - iconSz) / 2),
            iconSz, iconSz, 1, 1, 1, 1)
    end
    map:drawText(label, bx + padX + iconSz + gap, by + math.floor((boxH - fontH) / 2),
        1, 1, 1, 1, font)
end

if ISWorldMap and ISWorldMap.prerender then
    -- UIWorldMap.render 先用上次 pick 畫高亮和 SdfBold 浮牌，才進 Lua prerender。
    -- 只在這段期間關掉缺中文字的浮牌；不碰原版選路、路面文字或 HighlightStreet。
    local labelMap, labelText
    local function restoreStreetLabel()
        if not labelMap then return end
        labelMap.mapAPI:setBoolean("LargeStreetLabel", true)
        local text = labelText
        labelMap, labelText = nil, nil
        return text
    end

    local lang = Translator.getLanguage():name()
    if lang == "CH" or lang == "CN" then
        Events.OnPreUIDraw.Add(function()
            local map = ISWorldMap_instance
            if not map or not map:isVisible() then return end
            local api = map.mapAPI
            if not api:getBoolean("LargeStreetLabel") then return end
            local street = api:getStreetsAPI():getMouseOverStreet()
            if not street then return end
            local text = street:getTranslatedText()
            if not text:find("[^ -~]") then return end
            labelMap, labelText = map, text
            api:setBoolean("LargeStreetLabel", false)
        end)
        Events.OnPostUIDraw.Add(restoreStreetLabel) -- UIManager 略過地圖時也要還原
        local saveSettings = ISWorldMap.saveSettings
        function ISWorldMap:saveSettings()
            if labelMap == self then restoreStreetLabel() end -- 同幀稍早關圖
            return saveSettings(self)
        end
    end

    local function drawStreetLabel(map, text)
        local api = map.mapAPI
        if not api:getBoolean("ShowStreetNames") then return end
        local streets = api:getStreetsAPI()
        local wx, wy = streets:getMouseOverStreetWorldX(), streets:getMouseOverStreetWorldY()
        local tm, font = getTextManager(), UIFont.Large
        local w, h = tm:MeasureStringX(font, text), tm:getFontHeight(font)
        local tip = math.floor(h / 3)
        local x = math.floor(api:worldToUIX(wx, wy) - w / 2 + 0.5)
        local y = math.floor(api:worldToUIY(wx, wy) - h * 1.5 + 0.5)
        x = math.max(tip, math.min(x, map.width - w - tip))
        y = math.max(0, math.min(y, map.height - h))
        local r, g, b = 50/255, 130/255, 246/255
        map:drawRect(x, y, w, h, 1, r, g, b)
        map:drawPolygon(nil, x,y, x,y+h, x-tip,y+h-tip, x-tip,y+tip, r,g,b,1)
        local right = x + w
        map:drawPolygon(nil, right,y, right+tip,y+tip, right+tip,y+h-tip, right,y+h, r,g,b,1)
        map:drawText(text, x, y, 1, 1, 1, 1, font)
    end

    local originalWMNavPrerender = ISWorldMap.prerender
    function ISWorldMap:prerender()
        if labelMap == self then
            local text = restoreStreetLabel()
            local ok, err = pcall(drawStreetLabel, self, text)
            if not ok and not self._minidoracatWMStreetErrLogged then
                self._minidoracatWMStreetErrLogged = true
                print("[MinidoracatMiniMap] worldmap street label draw failed: " .. tostring(err))
            end
        end
        originalWMNavPrerender(self)
        local ok, err = pcall(Core.drawPlayerCoords, self)
        if not ok and not self._minidoracatWMCoordsErrLogged then
            self._minidoracatWMCoordsErrLogged = true
            print("[MinidoracatMiniMap] worldmap coords draw failed: " .. tostring(err))
        end
        ok, err = pcall(Core.drawNavTargets, self)
        if not ok and not self._minidoracatWMNavErrLogged then
            self._minidoracatWMNavErrLogged = true
            print("[MinidoracatMiniMap] worldmap nav draw failed: " .. tostring(err))
        end
        -- 道路工具（_RoadTool.lua）：正在畫或編輯的線、點與吸附圈蓋在自訂道路與導航之上。
        -- 原版工具的 render 在本 wrap 之前（ISWorldMap.lua:366 prerenderMap），會被圖層蓋掉，所以畫在這裡
        if Core.roadToolDraw then
            ok, err = pcall(Core.roadToolDraw, self)
            if not ok and not self._minidoracatWMRoadToolErrLogged then
                self._minidoracatWMRoadToolErrLogged = true
                print("[MinidoracatMiniMap] worldmap road tool draw failed: " .. tostring(err))
            end
        end
        -- 手繪工具（_SketchTool.lua）：正在畫的那一筆與橡皮擦圈，理由同道路工具
        if Core.sketchToolDraw then
            ok, err = pcall(Core.sketchToolDraw, self)
            if not ok and not self._minidoracatWMSketchToolErrLogged then
                self._minidoracatWMSketchToolErrLogged = true
                print("[MinidoracatMiniMap] worldmap sketch tool draw failed: " .. tostring(err))
            end
        end
        -- 自己的朝向箭頭：世界地圖的自己圖標（原版選項 Players）開著才畫，同小地圖排在導航之後
        ok, err = pcall(Core.drawPlayerFacing, self)
        if not ok and not self._minidoracatWMFacingErrLogged then
            self._minidoracatWMFacingErrLogged = true
            print("[MinidoracatMiniMap] worldmap facing draw failed: " .. tostring(err))
        end
        Core.drawZonePass(self, "drawIconTip", "_minidoracatWMIconTipErrLogged")
        -- 手把準星下方 A 鍵提示：只在手把焦點在地圖上且原版 A 的三種情況都不成立時畫
        ok, err = pcall(Core.drawWorldMapPadHint, self)
        if not ok and not self._minidoracatWMPadHintErrLogged then
            self._minidoracatWMPadHintErrLogged = true
            print("[MinidoracatMiniMap] worldmap pad hint draw failed: " .. tostring(err))
        end
        -- 管理員檢視標記：本檔的 prerender wrap 是最外層，畫在全部世界地圖加繪
        -- 之上。缺函式／繪製錯誤都 log-once，避免旁路生效卻沒有安全提示。
        ok, err = pcall(Core.drawAdminViewMarker, self)
        if not ok and not self._minidoracatWMAdminMarkErrLogged then
            self._minidoracatWMAdminMarkErrLogged = true
            print("[MinidoracatMiniMap] worldmap admin marker draw failed: " .. tostring(err))
        end
    end
end
-- 工具要的鍵（道路工具的 Enter／Backspace）不讓遊戲再收到：原版 ISWorldMap:isKeyConsumed 只認 Esc、
-- C、S（ISWorldMap.lua:1196-1201），沒有問符號面板（ISWorldMapSymbols:isKeyConsumed 會問目前工具，:1685-1690）
if ISWorldMap and ISWorldMap.isKeyConsumed then
    local originalWMIsKeyConsumed = ISWorldMap.isKeyConsumed
    function ISWorldMap:isKeyConsumed(key)
        if originalWMIsKeyConsumed(self, key) then return true end
        local sym = self.symbolsUI
        return sym ~= nil and sym.currentTool ~= nil and sym:isKeyConsumed(key) == true
    end
end
-- 手把 X：手繪工具作用中時改開手繪選單（Core.sketchPadMenu）；其他情況照原版（原版 X 會關掉工具、
-- 把焦點移到符號面板，ISWorldMap.lua:1365-1375）。
-- 手把 A：原版只在 symbolsUI.currentTool／mouseOverPrintMedia／mouseOverStashMap 之一成立時有作用
-- （ISWorldMap.lua:1344-1354）；三者都不成立時改以準星（地圖中心）換算世界座標開本 MOD 動作選單
if ISWorldMap and ISWorldMap.onJoypadDown then
    local originalWMJoypadDown = ISWorldMap.onJoypadDown
    function ISWorldMap:onJoypadDown(button, joypadData)
        if Joypad and button == Joypad.XButton and Core.sketchPadMenu and Core.sketchToolOf and Core.sketchToolOf(self) then
            Core.sketchPadMenu(self, joypadData)
            return
        end
        if Joypad and button == Joypad.AButton and ISContextMenu and Core.mapMenuFill then
            local pn = self.playerNum or (joypadData and joypadData.player) or 0
            if Core.wmPadMenuReady(self, pn) then
                local playerObj = getSpecificPlayer(pn)
                local cx, cy = math.floor((self.width or 0) / 2), math.floor((self.height or 0) / 2)
                local menu = ISContextMenu.get(pn, cx + self:getAbsoluteX(), cy + self:getAbsoluteY())
                if menu then
                    local wx, wy = self.mapAPI:uiToWorldX(cx, cy), self.mapAPI:uiToWorldY(cx, cy)
                    -- 上一幀的圖標命中若是滑鼠游標算的（剛動過滑鼠），不是準星下的那顆，不給資源點子選單
                    if not self._minidoracatPoiHitCenter then self._minidoracatPoiHit = nil end
                    Core.mapMenuFill(menu, self, pn, wx, wy, playerObj)
                    if Core.remoteSymbolHideOption then
                        Core.remoteSymbolHideOption(menu, self, cx, cy)
                    end
                    menu.origin = self
                    menu.mouseOver = 1
                    if setJoypadFocus then setJoypadFocus(pn, menu) end
                end
                return
            end
        end
        return originalWMJoypadDown(self, button, joypadData)
    end
end
-- test:wm-prerender:end
