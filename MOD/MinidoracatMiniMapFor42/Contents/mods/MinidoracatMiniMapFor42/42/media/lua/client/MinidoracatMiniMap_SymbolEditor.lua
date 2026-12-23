-- 工具只接管開窗的那張小地圖。標記是 MapItem 的共用資料，視野、選項與輸入不是。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) then return end

local Editor = {}
Editor.__index = Editor
local prefix = "UI_MinidoracatMiniMap_Symbol"

local function unavailable(e)
    local c, mm = e.character, e.mm
    if not c or c ~= getSpecificPlayer(e.playerNum) or c:isDead()
        or getPlayerMiniMap(e.playerNum) ~= mm or mm.inner ~= e.inner or not mm:isReallyVisible()
        or not ISWorldMap.IsAllowed() or (Core.isGhost and Core.isGhost())
        or (ISPostDeathUI and ISPostDeathUI.instance and #ISPostDeathUI.instance > 0)
        or (Core.featureAllowed and not Core.featureAllowed(e.playerNum, "minimap", "mini")) then
        return prefix .. "Unavailable"
    end
    local wm = ISWorldMap_instance
    if (wm and (wm:isVisible() or (wm.symbolsUI and wm.symbolsUI.currentTool)))
        or e.symbolsAPI:isUserEditing() then return prefix .. "Busy" end
    if ISWorldMap.NeedsLight() and not getCore():getDebug() and not isAdmin() and c:tooDarkToRead() then
        local v = c:getVehicle()
        if not v or not (v:hasLiveBattery() or v:getBatteryCharge() > 0 or c:getTorchStrength() > 0) then
            return "ContextMenu_TooDark"
        end
    end
end

function Editor:valid()
    return self == Core.symbolEditor and not unavailable(self)
end

function Editor:notice(message)
    self.panel:notice(message)
end

function Editor:canUse(tool, color)
    return self.panel:canUse(tool, color)
end

function Editor:focus()
    if not self.joypad or self ~= Core.symbolEditor then return end
    if self.modal then setJoypadFocus(self.playerNum, self.modal)
    elseif self.tool then setJoypadFocus(self.playerNum, self.inner)
    else self.panel:focus() end
end

function Editor:release()
    if self.downX then self.inner:setCapture(false) end
    self.downX, self.pan = nil, nil
end

function Editor:idle(message)
    self:release()
    self.tool, self.icon, self.target, self.ink, self.preview = nil, nil, nil, nil, nil
    self.closing = nil
    self.panel:refresh()
    self:notice(message)
    self:focus()
end

function Editor:saved(isText)
    local hidden = not self.showSymbols or (isText and self.compact)
    self:idle(getText(prefix .. (hidden and (isText and "Hidden" or "IconHidden") or "Saved")))
end

function Editor:select(tool, ...)
    local icon = ...
    if self.modal or not self:valid() then return false end
    local ok, reason = self:canUse(tool, self.color)
    if not ok then self:idle(reason); return false end
    self:release()
    self.tool, self.icon, self.target, self.ink, self.preview = tool, icon, nil, self.color, nil
    if tool == "icon" then
        local def = MapSymbolDefinitions.getInstance():getSymbolById(icon)
        if not def then self:idle(getText(prefix .. "Unavailable")); return false end
        self.preview = getTexture(def:getTexturePath())
    end
    self.panel:refresh()
    local hint = (tool == "icon" or tool == "note") and "IGUI_Map_PlaceSymbol" or prefix .. "Select"
    self:notice(tool ~= "share" and getText(hint) or nil)
    self:focus()
    return true
end

local function inside(inner, x, y)
    return x >= 0 and y >= 0 and x < inner.width and y < inner.height
end

function Editor:point(x, y)
    if self.modal or not self.tool or not inside(self.inner, x, y) or not self:valid() then return end
    local ok, reason = self:canUse(self.tool, self.ink)
    if not ok then self:idle(reason); return end
    local index
    if self.target then
        local symbol
        symbol, index = Core.resolveSymbol(self, false)
        if not symbol then self:idle(getText(prefix .. "Changed")); return end
    elseif self.tool ~= "icon" and self.tool ~= "note" then
        -- hitTest 使用上一幀的排版，且由引擎略過 <10 px、地名及隱藏作者。
        if not self.painted then return end
        index = self.symbolsAPI:hitTest(x, y)
        if index < 0 then self:notice(getText(prefix .. "Select")); return end
        self.target = Core.symbolTarget(self, index)
        if not self.target then return end
        if self.tool == "move" then self:notice(getText(prefix .. "Place")); return end
    end
    Core.symbolAction(self, index, self.mapAPI:uiToWorldX(x, y), self.mapAPI:uiToWorldY(x, y))
end

function Editor:cancel()
    if self.modal and not Core.cancelSymbolModal(self, false) then return end
    if self.tool then self:idle(nil) else self:close() end
end

-- 不串接原版 onMouseUp：它會開世界地圖；resize、導航及自由查看在這一筆手勢也不得插手。
function Editor:down(x, y)
    if self.modal or not inside(self.inner, x, y) then return true end
    local map = self.mapAPI
    self.downX, self.downY, self.pan = x, y, false
    self.cx, self.cy, self.zoom = map:getCenterWorldX(), map:getCenterWorldY(), map:getZoomF()
    self.wx, self.wy = map:uiToWorldX(x, y), map:uiToWorldY(x, y)
    self.inner:setCapture(true)
    return true
end

function Editor:move(x, y)
    if not self.downX then return false end
    if not self.pan and math.abs(x - self.downX) <= 4 and math.abs(y - self.downY) <= 4 then return true end
    self.pan = true
    local map = self.mapAPI
    local wx = map:uiToWorldX(x, y, self.zoom, self.cx, self.cy)
    local wy = map:uiToWorldY(x, y, self.zoom, self.cx, self.cy)
    map:centerOn(self.cx + self.wx - wx, self.cy + self.wy - wy)
    return true
end

function Editor:up(x, y)
    if self.downX then
        self:move(x, y)
        local click = not self.pan and inside(self.inner, x, y)
        self:release()
        if click then self:point(x, y) end
    end
    return true
end

local function crosshair(ui, x, y)
    ui:drawRectBorder(x - 6, y - 6, 13, 13, 1, 0, 0, 0)
    ui:drawRectBorder(x - 5, y - 5, 11, 11, 1, 1, 0.83, 0.4)
    ui:drawRect(x - 1, y - 1, 3, 3, 1, 1, 0.83, 0.4)
end

function Editor:render()
    self.painted = true
    if not self.tool or self.pan then return end
    local ui, map, modal = self.inner, self.mapAPI, self.modal
    local x, y
    if modal then
        if not modal.wx then return end
        x, y = map:worldToUIX(modal.wx, modal.wy), map:worldToUIY(modal.wx, modal.wy)
    elseif self.joypad then x, y = ui.width / 2, ui.height / 2
    elseif ui:isMouseOver() then x, y = ui:getMouseX(), ui:getMouseY()
    else return end
    ui:setStencilRect(0, 0, ui.width, ui.height)
    if self.preview then
        local c = self.ink
        ui.javaObject:DrawSymbol(self.preview, x, y, 20, 20, 0, Core.newMarkScale("symbol") * map:getWorldScale(),
            false, false, c:getR(), c:getG(), c:getB(), 0.85)
    elseif modal and self.tool == "note" and modal.entry then
        local layer, c = self.symbolsAPI:getDefaultLayerID(), modal.currentColor
        local scale = self.symbolsAPI:getDisplayScale(layer, modal.scale, true)
        ui.javaObject:DrawTextSdfRotated(layer, modal.entry:getText(), x, y, 0.5, 0.5, modal.rotation,
            scale, false, true, c:getR(), c:getG(), c:getB(), 0.8)
    elseif self.target and (self.tool == "move" or self.tool == "rotate" or self.tool == "edit") then
        local sym = Core.resolveSymbol(self, true)
        if not sym then ui:clearStencilRect(); return end
        local c = modal and modal.currentColor
        local r, g, b = sym:getRed(), sym:getGreen(), sym:getBlue()
        if c then r, g, b = c:getR(), c:getG(), c:getB() end
        local scale = (modal and modal.scale) or sym:getScale()
        local angle = (modal and modal.rotation) or sym:getRotation()
        local perspective = sym:isMatchPerspective()
        if modal and self.tool == "edit" then perspective = modal:isMatchPerspective() end
        if sym:isTexture() then
            local def = MapSymbolDefinitions.getInstance():getSymbolById(sym:getSymbolID())
            if def then
                if sym:isApplyZoom() then scale = scale * map:getWorldScale() end
                ui.javaObject:DrawSymbol(getTexture(def:getTexturePath()), x, y, def:getWidth(), def:getHeight(),
                    angle, scale, perspective, false, r, g, b, 0.8)
            end
        else
            local label = modal and modal.entry and modal.entry:getText() or sym:getTranslatedText()
            local layer, zoom = sym:getLayerID(), sym:isApplyZoom()
            scale = self.symbolsAPI:getDisplayScale(layer, scale, zoom)
            ui.javaObject:DrawTextSdfRotated(layer, label, x, y, sym:getAnchorX(), sym:getAnchorY(),
                angle, scale, perspective, zoom, r, g, b, 0.8)
        end
    end
    crosshair(ui, x, y)
    ui:clearStencilRect()
end

function Editor:panJoypad()
    local id, ui, map = self.joypad.id, self.inner, self.mapAPI
    local x, y = getJoypadMovementAxisX(id), getJoypadMovementAxisY(id)
    local now = getTimestampMs()
    local delta = math.min(50, now - (self.lastPan or now)) * 0.35
    self.lastPan = now
    local u, v = ui.width / 2, ui.height / 2
    if math.abs(x) > 0.3 or math.abs(y) > 0.3 then
        local px, py = u + x * delta, v + y * delta
        map:centerOn(map:uiToWorldX(px, py), map:uiToWorldY(px, py))
    end
    local dir = isJoypadLTPressed(id) and 1 or isJoypadRTPressed(id) and -1 or 0
    if dir ~= 0 and dir ~= self.trigger then map:zoomAt(u, v, dir) end
    self.trigger = dir
end

-- 只換實例方法；還原時保留後載入的其他 MOD 所裝的 handler。
function Editor:hook(ui, name, fn)
    local raw = rawget(ui, name)
    self.restore[#self.restore + 1] = function() if ui[name] == fn then ui[name] = raw end end
    ui[name] = fn
end

local function consume() return true end

function Editor:attach()
    local mm, ui, panel = self.mm, self.inner, self.panel
    self:hook(mm, "onMouseDown", consume)
    self:hook(mm.titleBar, "onMouseDown", consume)
    self:hook(mm.bottomPanel, "onMouseDown", consume)
    self:hook(ui, "onMouseDown", function(_, x, y) return self:down(x, y) end)
    local function move() return self:move(ui:getMouseX(), ui:getMouseY()) end
    self:hook(ui, "onMouseMove", move)
    self:hook(ui, "onMouseMoveOutside", move)
    self:hook(ui, "onMouseUp", function(_, x, y) return self:up(x, y) end)
    self:hook(ui, "onMouseUpOutside", function() self:release(); return true end)
    self:hook(ui, "onRightMouseDown", function() self.right = true; self:release(); return true end)
    self:hook(ui, "onRightMouseUpOutside", function() self.right = nil; return true end)
    self:hook(ui, "onRightMouseUp", function()
        if self.right then self.right = nil; self:cancel() end
        return true
    end)
    local wheel = ui.onMouseWheel
    self:hook(ui, "onMouseWheel", function(_, del)
        if not self.downX and not self.modal then wheel(ui, del) end
        return true
    end)
    self:hook(ui, "prerenderHack", function()
        if self.joypad and ui.joyfocus and not self.modal then self:panJoypad() end
    end)
    local render = ui.render
    self:hook(ui, "render", function()
        if render then render(ui) end
        self:render()
    end)
    self:hook(ui, "onJoypadDown", function(_, button)
        if self.modal then return end
        if button == Joypad.AButton then self:point(ui.width / 2, ui.height / 2)
        elseif button == Joypad.BButton or button == Joypad.XButton then self:cancel() end
    end)
    local save = mm.saveSettings
    self:hook(mm, "saveSettings", function() self:close(true); save(mm) end)
    local remove = mm.removeFromUIManager
    self:hook(mm, "removeFromUIManager", function() self:close(true); remove(mm) end)
    panel:setWantKeyEvents(self.playerNum == 0)
    panel.isKeyConsumed = function(_, key)
        return key == Keyboard.KEY_ESCAPE or (key == Keyboard.KEY_Z and self.modal and self.modal.kind == "rotate") or false
    end
    panel.onKeyRelease = function(_, key)
        if key == Keyboard.KEY_ESCAPE then
            self:cancel()
        elseif key == Keyboard.KEY_Z and self.modal and self.modal.kind == "rotate" then self.modal:zero() end
    end
end

local function checkEditor()
    local e = Core.symbolEditor
    if not e then return end
    if not e:valid() or e.joypad ~= JoypadState.players[e.playerNum + 1] then e:close(true); return end
    if e.joypad and not e.modal then
        local focus = getJoypadFocus(e.playerNum)
        if focus ~= e.panel and focus ~= e.inner then e:close(true); return end
    end
    if e.downX and not isMouseButtonDown(0) then e:release() end
    if e.tool and not e.modal and (not e.checkedAt or getTimestampMs() - e.checkedAt >= 300) then
        e.checkedAt = getTimestampMs()
        local ok, reason = e:canUse(e.tool, e.ink)
        if not ok then e:idle(reason) end
    end
end

function Editor:close(...)
    local force = ...
    if self ~= Core.symbolEditor then return end
    self.closing = true
    local prior = self.joypad and getJoypadFocus(self.playerNum)
    local inDialog = self.modal and prior and isJoypadFocusOnElementOrDescendant(self.playerNum, self.modal)
    if self.modal and not Core.cancelSymbolModal(self, force == true) then return end
    self:release()
    Events.OnTickEvenPaused.Remove(checkEditor)
    Core.symbolEditor, self.mm._minidoracatEditing = nil, nil
    for i = #self.restore, 1, -1 do self.restore[i]() end
    self.mapAPI:setBoolean("Symbols", self.showSymbols)
    self.mapAPI:setBoolean("MiniMapSymbols", self.compact)
    self.mapAPI:setZoom(self.originalZoom)
    self.mapAPI:centerOn(self.originalX, self.originalY)
    self.panel:setVisible(false)
    self.panel:removeFromUIManager()
    if self.joypad then
        local focus = getJoypadFocus(self.playerNum)
        if focus == self.inner and prior and prior ~= self.inner and not inDialog then
            setJoypadFocus(self.playerNum, prior)
        elseif focus == self.panel or focus == self.inner or not focus or (inDialog and focus == prior) then
            setJoypadFocus(self.playerNum, not force and self.previousFocus or nil)
        end
    end
end

local function forceClose()
    if Core.symbolEditor then Core.symbolEditor:close(true) end
end

-- 主檔 Recreate 會在移除前讀 Symbols 當快照，不能等到 removeFromUIManager 才還原。
local recreate = ISMiniMap.Recreate
function ISMiniMap.Recreate(pn)
    if Core.symbolEditor and Core.symbolEditor.playerNum == pn then forceClose() end
    return recreate(pn)
end
local function leaveSession()
    forceClose()
    if Core.SymbolActions then Core.SymbolActions.pending = {} end
end
Events.OnDisconnect.Add(leaveSession)
Events.OnMainMenuEnter.Add(leaveSession)

function Core.toggleSymbolEditor(mm)
    local current, pn = Core.symbolEditor, mm.playerNum
    if current and current.mm == mm then current:close(); return end
    local ui, c = mm.inner, getSpecificPlayer(pn)
    if not c then return end
    local map = ui.mapAPI
    local e = setmetatable({ mm = mm, inner = ui, playerNum = pn, character = c, mapAPI = map,
        symbolsAPI = map:getSymbolsAPIv2(), styleAPI = map:getStyleAPI(), restore = {},
        joypad = JoypadState.players[pn + 1] }, Editor)
    local settings = Core.settingsWindow and Core.settingsWindow()
    local busy = current or (Core.searchOpen and Core.searchOpen(pn, true))
        or (settings and settings.win:isVisible()) or (mm.optionsUI and mm.optionsUI:isVisible())
    local reason = busy and (prefix .. "Busy") or unavailable(e)
    if reason then HaloTextHelper.addBadText(c, getText(reason)); return end
    if Core.cancelResize then Core.cancelResize() end
    ui.dragging, ui.rightMouseDown, mm.titleBar.dragging = false, false, false
    ui:setCapture(false)
    mm.titleBar:setCapture(false)
    e.showSymbols, e.compact = map:getBoolean("Symbols"), map:getBoolean("MiniMapSymbols")
    e.originalX, e.originalY, e.originalZoom = map:getCenterWorldX(), map:getCenterWorldY(), map:getZoomF()
    if e.joypad then e.previousFocus = mm end
    if e.styleAPI:indexOfLayer("text-note") < 0 then
        local layer = e.styleAPI:newTextLayer("text-note")
        layer:setFont(UIFont.Handwritten)
        layer:setLineHeight(40)
        layer:addFill(0, 0, 0, 0, 255)
    end
    e.panel = Core.newSymbolPanel(e)
    Core.symbolEditor, mm._minidoracatEditing = e, true
    map:setBoolean("Symbols", true)
    map:setBoolean("MiniMapSymbols", false)
    e.panel:addToUIManager()
    e:attach()
    e:idle(nil)
    Events.OnTickEvenPaused.Add(checkEditor)
    return e
end
