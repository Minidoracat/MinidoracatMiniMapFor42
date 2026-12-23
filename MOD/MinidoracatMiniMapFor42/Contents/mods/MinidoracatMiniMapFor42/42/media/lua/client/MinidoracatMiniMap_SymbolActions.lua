-- MinidoracatMiniMap_SymbolActions.lua
-- 小地圖符號編輯的資料層與對話框：新增圖示／備註、編輯、移動、旋轉、刪除、分享。
-- 編輯器 e 的生命週期、工具選取、命中與預覽在 _SymbolEditor.lua；本檔只在呼叫當下查 Core。
-- 依據（原版 42.23）：ISWorldMapSymbols.lua AddSymbol 133-151、AddNote 181-293、EditAnnotation 344-501、
-- Move 557-584、Rotate 706-774、Remove 935-963；ISWorldMapSharing.lua applyChanges 429-459、close 461-472；
-- WorldMapSymbolsV2.java setSharing 445-472、canClientModify 510-512；WorldMapClient.java send* 198-285。
-- 規則：新標記一律私人；共享項目只送給伺服器、本機維持原樣等回送（不先說成功）；
-- V2 包裝物件可回收，必須同時比對物件和選取時的內容，不可只記索引。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) then return end

local S = {}
Core.SymbolActions = S
S.KEY = "UI_MinidoracatMiniMap_Symbol"
S.PENDING_MS = 10000
S.pending = {}

function S.text(suffix)
    return getText(S.KEY .. suffix)
end

function S.snapshot(s)
    local o = { ref = s, x = s:getWorldX(), y = s:getWorldY(), r = s:getRed(), g = s:getGreen(), b = s:getBlue(),
        a = s:getAlpha(), scale = s:getScale(), rot = s:getRotation(), mp = s:isMatchPerspective(),
        min = s:getMinZoom(), max = s:getMaxZoom(), text = s:isText(), author = s:getAuthor(), shared = s:isShared() }
    if o.text then
        o.t, o.u, o.layer = s:getTranslatedText(), s:getUntranslatedText(), s:getLayerID()
    else
        o.id = s:getSymbolID()
    end
    if o.shared then
        o.all, o.faction, o.safe = s:isVisibleToEveryone(), s:isVisibleToFaction(), s:isVisibleToSafehouse()
        o.players = {}
        for i = 0, s:getVisibleToPlayerCount() - 1 do o.players[i + 1] = s:getVisibleToPlayerByIndex(i) end
    end
    return o
end

function S.matches(s, o)
    if s ~= o.ref or s:isShared() ~= o.shared or s:getAuthor() ~= o.author or s:isText() ~= o.text
        or s:getWorldX() ~= o.x or s:getWorldY() ~= o.y or s:getRed() ~= o.r or s:getGreen() ~= o.g
        or s:getBlue() ~= o.b or s:getAlpha() ~= o.a or s:getScale() ~= o.scale or s:getRotation() ~= o.rot
        or s:isMatchPerspective() ~= o.mp or s:getMinZoom() ~= o.min or s:getMaxZoom() ~= o.max then return false end
    if o.text then
        if s:getTranslatedText() ~= o.t or s:getUntranslatedText() ~= o.u or s:getLayerID() ~= o.layer then return false end
    elseif s:getSymbolID() ~= o.id then return false end
    if o.shared then
        if s:isVisibleToEveryone() ~= o.all or s:isVisibleToFaction() ~= o.faction or s:isVisibleToSafehouse() ~= o.safe
            or s:getVisibleToPlayerCount() ~= #o.players then return false end
        for i = 1, #o.players do
            if s:getVisibleToPlayerByIndex(i - 1) ~= o.players[i] then return false end
        end
    end
    return true
end

-- 不准碰的理由（已翻譯），可以就回 nil。伺服器只接受作者本人（WorldMapServer.java:150-152）
function S.deny(e, s, tool)
    if tool == "share" and not isClient() then return S.text("Unavailable") end
    if (tool == "share" or s:isShared()) and e.playerNum ~= 0 then return S.text("Seat") end
    if isClient() and not s:canClientModify() then return S.text("Locked") end
    if not s:isVisible() then return S.text("Changed") end
end

function S.mark(t)
    local now, old = getTimestampMs(), {}
    for k, before in pairs(S.pending) do
        if now - before.at > S.PENDING_MS then old[#old + 1] = k end
    end
    for i = 1, #old do S.pending[old[i]] = nil end
    t.at = now
    S.pending[t.ref] = t
end

function Core.symbolTarget(e, index)
    local api = e.symbolsAPI
    if type(index) ~= "number" or index < 0 or index >= api:getSymbolCount() then return nil end
    local s = api:getSymbolByIndex(index)
    -- 他人的分享只開作者篩選，不建立可編輯的 target。V2 包裝物件會被回收，確認時只用窗上那個帳號。
    if e.tool == "share" and isClient() and e.playerNum == 0 and not s:canClientModify() then
        local author = s:getAuthor()
        if s:isVisible() and author and author ~= "" and not Core.remoteSymbolHidden(author) then
            S.openHide(e, author)
        else
            e:notice(S.text("Changed"))
        end
        return nil
    end
    local why = S.deny(e, s, e.tool)
    if why then
        e:notice(why)
        return nil
    end
    local before = S.pending[s]
    if before then
        local unchanged = S.matches(s, before)
        local waiting = getTimestampMs() - before.at < S.PENDING_MS
        if not unchanged or not waiting then S.pending[s] = nil end
        if unchanged then
            e:notice(S.text(waiting and "Pending" or "Failed"))
            return nil
        end
    end
    local t = S.snapshot(s)
    t.index, t.character, t.pn = index, e.character, e.playerNum
    return t
end

-- 預覽只看原索引。前方有增刪時，等玩家確認才重新定位，不能讓整份清單進每幀繪製。
function Core.resolveSymbol(e, preview)
    local t = e.target
    if not t or t.character ~= e.character or t.pn ~= e.playerNum then return nil end
    local api = e.symbolsAPI
    local n = api:getSymbolCount()
    if t.index >= n or api:getSymbolByIndex(t.index) ~= t.ref then
        if preview then return nil end
        local found
        for i = 0, n - 1 do
            if api:getSymbolByIndex(i) == t.ref then found = i; break end
        end
        if not found then return nil end
        t.index = found
    end
    if S.deny(e, t.ref, e.tool) or not S.matches(t.ref, t) then return nil end
    return t.ref, t.index
end

function S.recheck(e, tool, color, needSymbol)
    if not e:valid() then
        e:idle(S.text("Unavailable"))
        return nil
    end
    local ok, why = e:canUse(tool, color)
    if not ok then
        e:idle(why or S.text("NoInk"))
        return nil
    end
    if not needSymbol then return true end
    local s, i = Core.resolveSymbol(e, false)
    if not s then e:idle(S.text("Changed")); return nil end
    if tool == "edit" and (s:getRed() ~= color:getR() or s:getGreen() ~= color:getG() or s:getBlue() ~= color:getB())
        and not e:canUse("icon", color) then
        e:idle(S.text("NoInk"))
        return nil
    end
    return s, i
end

function S.restore(s, o)
    s:setPosition(o.x, o.y)
    s:setRGBA(o.r, o.g, o.b, o.a)
    s:setScale(o.scale)
    s:setRotation(o.rot)
    s:setMatchPerspective(o.mp)
    if o.t and s:getTranslatedText() ~= o.t then
        if o.u then s:setUntranslatedText(o.u) else s:setTranslatedText(o.t) end
    end
end

-- 私人：直接改。共享：改完序列化送出、立刻還原本機，等伺服器回送才算數（同原版 Move/Rotate）
function S.modify(e, s, change, sound)
    if not s:isShared() then
        change(s)
        e.character:playSoundLocal(sound)
        e:idle(S.text("Saved"))
        return
    end
    local old = e.target
    change(s)
    if S.matches(s, old) then e:idle(nil); return end
    e.symbolsAPI:sendModifySymbol(s)
    S.restore(s, old)
    S.mark(old)
    e:idle(S.text("Pending"))
end

--------------------------------------------------------------------------------
-- 對話框共用：一次只有一個 e.modal；回呼先確認自己仍是 e.modal，舊視窗的晚到點擊一律忽略
--------------------------------------------------------------------------------
-- 放在小地圖外側、離螢幕邊與四角至少 edge；世界落點另存 modal.wx/wy，不由視窗位置回推
function S.place(e, m)
    local pn, edge, gap = e.playerNum, 24, 8
    local L, T = getPlayerScreenLeft(pn), getPlayerScreenTop(pn)
    local w, h = m:getWidth(), m:getHeight()
    local x0, y0 = L + edge, T + edge
    local x1, y1 = L + getPlayerScreenWidth(pn) - edge - w, T + getPlayerScreenHeight(pn) - edge - h
    local function clamp(v, lo, hi)
        if hi < lo then return (lo + hi) / 2 end
        return math.max(lo, math.min(hi, v))
    end
    local mm = e.mm
    local ax, ay, aw, ah = mm:getAbsoluteX(), mm:getAbsoluteY(), mm:getWidth(), mm:getHeight()
    local cx, cy = clamp(ax + (aw - w) / 2, x0, x1), clamp(ay + (ah - h) / 2, y0, y1)
    local x, y
    if ax - gap - w >= x0 then x, y = ax - gap - w, cy
    elseif ax + aw + gap <= x1 then x, y = ax + aw + gap, cy
    elseif ay - gap - h >= y0 then x, y = cx, ay - gap - h
    elseif ay + ah + gap <= y1 then x, y = cx, ay + ah + gap
    else x, y = clamp((x0 + x1) / 2, x0, x1), clamp((y0 + y1) / 2, y0, y1) end
    m:setX(math.floor(x))
    m:setY(math.floor(y))
end

function S.show(e, m)
    S.place(e, m)
    m:addToUIManager()
    m:setAlwaysOnTop(true)
    e.modal = m
    e:focus()
end

-- 不觸發任何回呼地收掉（原版兩種對話框的 destroy 會把手把焦點交回 e.inner）
function S.drop(m)
    if m.kind == "note" or m.kind == "icon" then
        m:destroy()
    else
        m:setVisible(false)
        m:removeFromUIManager()
    end
end

-- 回呼入口：m 仍是目前對話框才接手；alreadyGone＝原版 onClick 已 destroy
function S.take(e, m, alreadyGone)
    if e.modal ~= m then return false end
    e.modal = nil
    if not alreadyGone then S.drop(m) end
    return true
end

-- 玩家在對話框內取消（取消鈕、手把 B、關窗、點窗外）
function S.dismiss(e, m)
    if m.kind == "discard" then
        if e.modal == m then S.keep(e, m) end
        return
    end
    if S.take(e, m, false) then e:idle(nil) end
end

function S.dirty(m)
    return string.trim(m.entry:getText()) ~= m.original
end

-- 備註視窗的 ESC 與標題列關閉：有未存文字先問
function S.close(e, m)
    if e.modal ~= m then return end
    if S.dirty(m) then S.askDiscard(e, m) else S.dismiss(e, m) end
end

-- 小視窗：一行說明＋（選用內容）＋取消／確認；預設焦點在取消，手把 B＝取消
function S.window(e, kind, text, okText, onOk, extraH, ...)
    local tm = getTextManager()
    local fh = tm:getFontHeight(UIFont.Small)
    local pad, bh = 12, math.max(25, fh + 8)
    local noText = (...) or getText("UI_Cancel")
    local ow, nw = tm:MeasureStringX(UIFont.Small, okText) + 24, tm:MeasureStringX(UIFont.Small, noText) + 24
    if e.joypad then nw = nw + 37 end -- B 圖示
    local W = math.max(260, tm:MeasureStringX(UIFont.Small, text) + pad * 2, ow + nw + pad * 3)
    W = math.min(W, getPlayerScreenWidth(e.playerNum) - 60)
    local top = pad + fh + pad
    local H = top + extraH + bh + pad
    local m = ISPanelJoypad:new(0, 0, W, H)
    m:initialise()
    m:instantiate()
    m.kind, m.text = kind, text
    m.prerender = function(self)
        local Skin = Core.Skin
        if Skin then
            Skin.fill(self, 0, 0, self.width, self.height, Skin.COLORS.BG_PANEL)
            Skin.border(self, 0, 0, self.width, self.height, Skin.COLORS.BORDER)
        else
            self:drawRect(0, 0, self.width, self.height, 0.92, 0.05, 0.05, 0.05)
            self:drawRectBorder(0, 0, self.width, self.height, 1, 0.4, 0.4, 0.4)
        end
        self:drawText(self.label and self.label(self) or self.text, pad, pad, 1, 1, 1, 1, UIFont.Small)
    end
    m.no = ISButton:new(pad, H - pad - bh, nw, bh, noText, m, function() S.dismiss(e, m) end)
    m.no:initialise()
    m:addChild(m.no)
    m.yes = ISButton:new(W - pad - ow, H - pad - bh, ow, bh, okText, m, function() onOk(e, m) end)
    m.yes:initialise()
    m:addChild(m.yes)
    if e.joypad then m:setISButtonForB(m.no) end
    m.onGainJoypadFocus = function(self, joypadData)
        ISPanelJoypad.onGainJoypadFocus(self, joypadData)
        self:restoreJoypadFocus(joypadData)
    end
    return m, top, pad
end

-- 按鈕列放最後一列、焦點預設在取消（破壞性動作要先移過去）
function S.buttonsRow(m)
    m:insertNewLineOfButtons(m.no, m.yes)
    m.joypadIndexY, m.joypadIndex = #m.joypadButtonsY, 1
    m.joypadButtons = m.joypadButtonsY[m.joypadIndexY]
end

function S.askDiscard(e, note)
    note:setVisible(false) -- 藏起來，避免確認期間還能按到原框的確定
    note.entry:unfocus()
    local d = S.window(e, "discard", S.text("Discard"), getText("UI_MinidoracatMiniMap_RoadDraftDiscard"), S.discard, 0)
    d.note = note
    S.buttonsRow(d)
    S.show(e, d)
end

-- 捨棄：收掉兩層後重入原入口（e:close 設過 e.closing；其餘走 e:cancel，此時已無 modal）
function S.discard(e, d)
    if e.modal ~= d then return end
    e.modal = nil
    S.drop(d)
    S.drop(d.note)
    if e.closing then e:close() else e:cancel() end
end

-- 不捨棄：回到原備註框繼續編輯
function S.keep(e, d)
    S.drop(d)
    local note = d.note
    e.modal = note
    e.closing = nil
    note:setVisible(true)
    e:focus()
    if not e.joypad then note.entry:focus() end
end

function Core.cancelSymbolModal(e, force)
    local m = e.modal
    if not m then return true end
    if m.kind == "discard" then
        if not force then
            S.keep(e, m)
            return false
        end
        S.drop(m)
        m = m.note
    elseif not force and m.kind == "note" and S.dirty(m) then
        S.askDiscard(e, m)
        return false
    end
    e.modal = nil
    S.drop(m)
    return true
end

--------------------------------------------------------------------------------
-- 各工具
--------------------------------------------------------------------------------
function S.addIcon(e, wx, wy)
    local c = e.color
    if not S.recheck(e, "icon", c, false) then return end
    if not MapSymbolDefinitions.getInstance():getSymbolById(e.icon) then
        e:idle(S.text("Unavailable"))
        return
    end
    local s = e.symbolsAPI:addTexture(e.icon, wx, wy)
    if not s then
        e:idle(S.text("Failed"))
        return
    end
    s:setRGBA(c:getR(), c:getG(), c:getB(), 1.0)
    s:setAnchor(0.5, 0.5)
    s:setScale(Core.newMarkScale("symbol"))
    e.character:playSoundLocal("MapAddSymbol")
    e:saved(false)
end

-- 原版 ISTextBoxMap：s＝要編輯的原件，nil＝在 wx, wy 新增
function S.openNote(e, s, wx, wy)
    local text = s and s:getTranslatedText() or ""
    local title = getText(s and "IGUI_Map_EditNote" or "IGUI_Map_AddNote")
    -- 原版兩個視窗傳 0 會在 mapUI 尚未設定時取滑鼠座標、提早建子元件。真正位置由 S.place 決定。
    local m = ISTextBoxMap:new(24, 24, 350, 180, title, text, { mapUI = e.inner }, S.noteDone, e.playerNum, e)
    m:initialise()
    m.kind, m.mode = "note", s and "edit" or "add"
    m.noEmpty, m.maxChars = true, 45
    m:instantiate()
    m.original = string.trim(text)
    m.wx, m.wy = s and s:getWorldX() or wx, s and s:getWorldY() or wy
    if s then
        m:selectColor(s:getRed(), s:getGreen(), s:getBlue())
        m:showMatchPerspectiveTickBox(s:isMatchPerspective())
    else
        m:selectColor(e.color:getR(), e.color:getG(), e.color:getB())
    end
    local scale = s and s:getScale() or Core.newMarkScale("note")
    if scale < 0 then scale = 1.0 end
    m:showScaleSlider(scale)
    m:showRotationSlider(s and s:getRotation() or 0.0)
    -- 文字框會吃掉這次 Esc 的放開事件（GameKeyboard.java:38），下一次 Esc 仍應生效。
    m.onOtherKey = function(self, key)
        if key == Keyboard.KEY_ESCAPE then S.close(e, self) end
    end
    m.close = function(self) S.close(e, self) end
    m.no.onclick = m.close
    S.show(e, m)
    if not e.joypad then m.entry:focus() end
end

function S.noteDone(_, button, e)
    local m = button.parent
    if not S.take(e, m, true) then return end
    if button.internal ~= "OK" then
        e:idle(nil)
        return
    end
    local text = string.trim(m.entry:getText())
    if text == "" then
        e:idle(S.text("Empty"))
        return
    end
    local c = m.currentColor
    if m.mode == "add" then
        if not S.recheck(e, "note", c, false) then return end
        local api = e.symbolsAPI
        local n = api:addTranslatedText(text, api:getDefaultTextLayerID(), m.wx, m.wy)
        if not n then
            e:idle(S.text("Failed"))
            return
        end
        n:setRGBA(c:getR(), c:getG(), c:getB(), 1.0)
        n:setAnchor(0.5, 0.5)
        n:setScale(m.scale)
        n:setRotation(m.rotation or 0.0)
        n:setMatchPerspective(false)
        n:setMinZoom(0.0)
        n:setMaxZoom(24.0)
        e.character:playSoundLocal("MapAddNote")
        e:saved(true)
        return
    end
    local s = S.recheck(e, "edit", c, true)
    if not s then return end
    S.modify(e, s, function(x)
        x:setRGBA(c:getR(), c:getG(), c:getB(), 1.0)
        x:setScale(m.scale or x:getScale())
        x:setRotation(m.rotation or x:getRotation())
        x:setMatchPerspective(m:isMatchPerspective())
        if text ~= m.original then x:setTranslatedText(text) end
    end, "MapAddNote")
end

-- 原版 ISMapSymbolDialog：顏色、大小、角度
function S.openIcon(e, s)
    local m = ISMapSymbolDialog:new(24, 24, 350, 180, getText("IGUI_Map_EditSymbol"), { mapUI = e.inner },
        S.iconDone, e.playerNum, e)
    m:initialise()
    m:instantiate()
    m.kind = "icon"
    m.wx, m.wy = s:getWorldX(), s:getWorldY()
    m:selectColor(s:getRed(), s:getGreen(), s:getBlue())
    m:showMatchPerspectiveTickBox(s:isMatchPerspective())
    local scale = s:getScale()
    if scale < 0 then scale = 1.0 end
    m:showScaleSlider(scale)
    m:showRotationSlider(s:getRotation())
    m.close = function(self) S.dismiss(e, self) end
    S.show(e, m)
end

function S.iconDone(_, button, e)
    local m = button.parent
    if not S.take(e, m, true) then return end
    if button.internal ~= "OK" then
        e:idle(nil)
        return
    end
    local c = m.currentColor
    local s = S.recheck(e, "edit", c, true)
    if not s then return end
    S.modify(e, s, function(x)
        x:setRGBA(c:getR(), c:getG(), c:getB(), 1.0)
        x:setScale(m.scale or x:getScale())
        x:setRotation(m.rotation or x:getRotation())
        x:setMatchPerspective(m:isMatchPerspective())
    end, "MapAddSymbol")
end

function S.move(e, wx, wy)
    local s = S.recheck(e, "move", e.ink or e.color, true)
    if not s then return end
    S.modify(e, s, function(x) x:setPosition(wx, wy) end, s:isText() and "MapAddNote" or "MapAddSymbol")
end

-- 旋轉：滑桿 0-360 度＋「0」歸零鈕；常駐窗的 Z 鍵呼叫 modal:zero()
function S.openRotate(e, s)
    local fh = getTextManager():getFontHeight(UIFont.Small)
    local m, top, pad = S.window(e, "rotate", getText("IGUI_Map_RotateElement"), getText("UI_Ok"), S.rotateDone,
        fh + 12)
    m.wx, m.wy = s:getWorldX(), s:getWorldY()
    m.scale, m.currentColor = s:getScale(), ColorInfo.new(s:getRed(), s:getGreen(), s:getBlue(), 1)
    m.label = function(self) return self.text .. "  " .. tostring(math.floor(self.rotation + 0.5)) end
    local zw = getTextManager():MeasureStringX(UIFont.Small, "0") + 24
    m.slider = ISSliderPanel:new(pad, top, m.width - pad * 3 - zw, fh, m, function(target, value)
        target.rotation = value
    end)
    m.slider:initialise()
    m.slider:instantiate()
    m.slider:setValues(0.0, 360.0, 1.0, 5.0)
    m:addChild(m.slider)
    m.zeroBtn = ISButton:new(m.width - pad - zw, top - 4, zw, fh + 8, "0", m, function(target) target:zero() end)
    m.zeroBtn:initialise()
    m:addChild(m.zeroBtn)
    m.setRotation = function(self, degrees)
        self.rotation = degrees
        self.slider:setCurrentValue(degrees, true)
    end
    m.zero = function(self) self:setRotation(0.0) end
    m:setRotation(s:getRotation())
    m:insertNewLineOfButtons(m.slider, m.zeroBtn)
    S.buttonsRow(m)
    m.joypadIndexY, m.joypadIndex = 1, 1
    m.joypadButtons = m.joypadButtonsY[1]
    S.show(e, m)
end

function S.rotateDone(e, m)
    if not S.take(e, m, false) then return end
    local s = S.recheck(e, "rotate", e.ink or e.color, true)
    if not s then return end
    S.modify(e, s, function(x) x:setRotation(m.rotation) end, s:isText() and "MapAddNote" or "MapAddSymbol")
end

function S.openHide(e, author)
    local label = author:gsub("%c", " ")
    local m = S.window(e, "hide", getText("UI_MinidoracatMiniMap_HideAuthor", label), S.text("Apply"), S.hideDone, 0)
    m.author, m.authorLabel = author, label
    S.buttonsRow(m)
    S.show(e, m)
end

function S.hideDone(e, m)
    if not S.take(e, m, false) or not S.recheck(e, "share", e.ink or e.color, false) then return end
    local author, hide = m.author, m.kind == "hide"
    if Core.remoteSymbolHidden(author) == hide then e:idle(nil); return end
    -- 復原只改這一位；設定頁的 remoteAuthorSet 可能連帶關閉信任篩選。
    Core.setRemoteSymbolHidden(author, hide)
    if Core.remoteSymbolHidden(author) ~= hide then e:idle(S.text("Failed")); return end
    if not hide then e:idle(nil); return end
    local result = S.window(e, "hidden", getText(S.KEY .. "AuthorHidden", m.authorLabel),
        getText("UI_MinidoracatMiniMap_RoadUndo"), S.hideDone, 0, getText("UI_Close"))
    result.author = author
    S.buttonsRow(result)
    S.show(e, result)
end

function S.openRemove(e, s)
    local m = S.window(e, "confirm", S.text(s:isShared() and "DeleteShared" or "Delete"),
        getText("IGUI_Map_RemoveElement"), S.removeDone, 0)
    S.buttonsRow(m)
    S.show(e, m)
end

-- 共享（含備註）一律走 sendRemoveSymbol 等回送；原版備註只刪本機是缺陷，不照抄
function S.removeDone(e, m)
    if not S.take(e, m, false) then return end
    local s, i = S.recheck(e, "remove", e.ink or e.color, true)
    if not s then return end
    if s:isShared() then
        e.symbolsAPI:sendRemoveSymbol(s)
        S.mark(e.target)
        e:idle(S.text("Pending"))
        return
    end
    e.symbolsAPI:removeSymbolByIndex(i)
    e.character:playSoundLocal("MapRemoveMarking")
    e:idle(nil)
end

-- 分享：原版 ISWorldMapSharing 關窗即套用；這裡關窗、B、點窗外都只取消，只有「套用」會送
function S.openShare(e, s)
    -- 原版名單未到時 populateList 直接回傳，不能把空清單當成同意移除已指名的玩家。
    if not ISWorldMapSharing_Scoreboard and s:getVisibleToPlayerCount() > 0 then
        scoreboardUpdate()
        e:idle(S.text("Unavailable"))
        return
    end
    local m = ISWorldMapSharing:new({ mapAPI = e.mapAPI, playerNum = e.playerNum })
    m:initialise()
    m:instantiate()
    m.kind = "share"
    local p = m.panelMain
    local tm = getTextManager()
    local bh = math.max(25, tm:getFontHeight(UIFont.Small) + 8)
    local y = p.height + 10
    local bw = math.max(80, tm:MeasureStringX(UIFont.Small, S.text("Apply")) + 24,
        tm:MeasureStringX(UIFont.Small, getText("UI_Cancel")) + 24)
    m.no = ISButton:new(0, y, bw, bh, getText("UI_Cancel"), m, function(target) S.dismiss(e, target) end)
    m.no:initialise()
    p:addChild(m.no)
    m.yes = ISButton:new(bw + 10, y, bw, bh, S.text("Apply"), m, function(target) S.shareDone(e, target) end)
    m.yes:initialise()
    p:addChild(m.yes)
    p:setWidth(math.max(p.width, bw * 2 + 10))
    p:setHeight(y + bh)
    local rows = p.setJoypadButtons
    p.setJoypadButtons = function(self)
        -- 原版只重設列，空間導航仍會找到已停用的舊控制項。先保存焦點再重建整份清單。
        local keep = self:getJoypadFocus()
        self:clearJoypadFocus(self.joyfocus)
        self:clearJoypadButtonsList()
        rows(self)
        self:insertNewLineOfButtons(m.no, m.yes)
        self.joypadButtons = self.joypadButtonsY[1]
        if keep and self.joyfocus then self:setJoypadFocus(keep, self.joyfocus) end
    end
    m.close = function(self) S.dismiss(e, self) end
    m.setCurrentPanel = function(self, panel)
        ISWorldMapSharing.setCurrentPanel(self, panel)
        S.place(e, self) -- 玩家清單頁較高，換頁後重新避開小地圖與螢幕邊
    end
    m:setCurrentSymbol(s)
    m:setWidth(p.width + 20)
    m:setHeight(p.height + 20)
    S.show(e, m)
end

-- 與原版 applyChanges 同形；nil＝私人
function S.sharingOf(m)
    local p = m.panelMain
    if p.radioBtns:isSelected(1) then return nil end
    if p.radioBtns:isSelected(2) then return { everyone = true } end
    local t = { everyone = false, faction = p.tickBox:isSelected(1), safehouse = p.tickBox:isSelected(2), players = {} }
    local list = m.panelPlayers.listbox
    for i = 1, list:size() do
        if list:isChecked(i) then t.players[#t.players + 1] = list.items[i].item.username end
    end
    return t
end

function S.sameSharing(s, t)
    if not t then return s:isPrivate() end
    if s:isPrivate() or s:isVisibleToEveryone() ~= t.everyone then return false end
    if t.everyone then return true end
    if s:isVisibleToFaction() ~= t.faction or s:isVisibleToSafehouse() ~= t.safehouse then return false end
    local n = s:getVisibleToPlayerCount()
    if n ~= #t.players then return false end
    local had = {}
    for i = 0, n - 1 do had[s:getVisibleToPlayerByIndex(i)] = true end
    for i = 1, #t.players do
        if not had[t.players[i]] then return false end
    end
    return true
end

function S.shareDone(e, m)
    if not S.take(e, m, false) then return end
    local s = S.recheck(e, "share", e.ink or e.color, true)
    if not s then return end
    local want = S.sharingOf(m)
    if S.sameSharing(s, want) then
        e:idle(nil)
        return
    end
    s:setSharing(want) -- 私人轉共享會先移除本機副本；回送時是新項目，不能沿用舊鎖。
    if e.target.shared then S.mark(e.target) end
    e:idle(S.text("Pending"))
end

-- index：V2 索引（0 起），新增時為 nil；wx, wy：確定的世界落點（move＝目的地）
function Core.symbolAction(e, index, wx, wy)
    local tool = e.tool
    if tool == "icon" then return S.addIcon(e, wx, wy) end
    if tool == "note" then
        if S.recheck(e, "note", e.color, false) then S.openNote(e, nil, wx, wy) end
        return
    end
    if tool == "move" then return S.move(e, wx, wy) end
    local s = Core.resolveSymbol(e, false)
    if not s then
        e:idle(S.text("Changed"))
        return
    end
    if tool == "edit" then
        if s:isText() then S.openNote(e, s, wx, wy) else S.openIcon(e, s) end
    elseif tool == "rotate" then
        S.openRotate(e, s)
    elseif tool == "remove" then
        S.openRemove(e, s)
    elseif tool == "share" then
        S.openShare(e, s)
    end
end
