-- MinidoracatMiniMap_SymbolSize.lua
-- 本檔範圍：新放的地圖標記與備註用玩家設定的大小（選項 NewSymbolScale／NewNoteScale，百分比）；已放好的不動。
-- 原版工具沒有大小參數，新增與跟著滑鼠的預覽都直接讀 ISMap.SCALE（ISWorldMapSymbols.lua:146、185、216、237、241、
-- 276、1518），所以只在那幾個函式執行期間換值。這個常數其他 MOD 與開發用地圖編輯器也讀，不能常駐修改。
-- 紙本地圖物品用同一批工具類別與同一條大小公式（ISMap.lua:46），一起套用。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) then return end

local OPTION = { symbol = "NewSymbolScale", note = "NewNoteScale" }
local base -- 換值期間的原版值；巢狀時才不會拿換過的值再乘一次

function Core.newMarkScale(kind)
    return (base or ISMap.SCALE) * (Core.getSliderValue(OPTION[kind], 100, 30, 200) / 100)
end

local function wrap(class, method, kind)
    local original = class and class[method]
    if not original then return end
    class[method] = function(self, ...)
        local outer, outerBase, scale = ISMap.SCALE, base, Core.newMarkScale(kind)
        if scale == outer then return original(self, ...) end
        base = outerBase or outer
        ISMap.SCALE = scale
        local ok, result = pcall(original, self, ...)
        ISMap.SCALE, base = outer, outerBase
        if not ok then error(result, 0) end
        return result
    end
end

-- 進遊戲才包，不靠其他 MOD 的載入順序；回主選單再進遊戲會再觸發一次
local hooked
Events.OnGameStart.Add(function()
    if hooked then return end
    hooked = true
    wrap(ISWorldMapSymbolTool_AddSymbol, "addSymbol", "symbol")
    wrap(ISWorldMapSymbolTool_AddSymbol, "render", "symbol")
    wrap(ISWorldMapSymbolTool_AddNote, "addNote", "note")
    wrap(ISWorldMapSymbolTool_AddNote, "render", "note")
    wrap(ISWorldMapSymbolTool_AddNote, "onNoteAdded", "note")
end)
