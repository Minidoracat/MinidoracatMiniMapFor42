-- 座標膠囊（_Nav.lua drawPlayerCoords）：世界地圖按鈕列蓋得到時改畫在按鈕列上方，蓋不到與小地圖留在底線。
-- 2026-12-12 HUD 稿 C：玩家小地圖的標題列看得到且放得下時座標改畫在標題列（Core.drawTitleCoords），inner 不畫；
-- 底部目標資訊條（_minidoracatNavBarH）與世界地圖「MiniMap」組標籤（_minidoracatLabelH）讓位。
local path = arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_Nav.lua"
local fh = assert(io.open(path, "rb"))
local source = fh:read("*a"):gsub("\r\n", "\n")
fh:close()
local body = assert(source:match("%-%- test:player%-coords:start[^\n]*\n(.-)\n%-%- test:player%-coords:end"),
    "missing player-coords test block")
local prefix = [==[
local Core = {}
local zoom = 1
local UIFont = { Small = "Small" }
local function getTimestampMs() return 0 end
local function getBoolOption(_, default) return default end
local function getSpecificPlayer()
    return { getX = function() return 10759.5 end, getY = function() return 9770.5 end, getZ = function() return 0 end }
end
local function getTextManager()
    return { MeasureStringX = function() return 86 end, getFontHeight = function() return 16 end }
end
local function getText(key) return key end
local function mapTextZoom() return zoom end
local function drawMapText(inner, _, x, y) inner.textX, inner.textY = x, y end
]==]
local chunk, err = (loadstring or load)(prefix .. body
    .. "\nreturn { draw = drawPlayerCoords, setZoom = function(z) zoom = z end, core = Core }", "@player-coords")
assert(chunk, err)
local h = chunk()
local assertions, failures = 0, 0
local function check(value, label)
    assertions = assertions + 1
    if not value then failures = failures + 1; print("FAIL " .. label) end
end
-- 回膠囊底框 {x, y, w, h}
local function pill(w, hgt, row, copiedUntil, freelook, icon)
    local inner = { width = w, height = hgt, buttonPanel = row, _minidoracatCopiedUntil = copiedUntil,
        _minidoracatFreelook = freelook, _minidoracatFreelookIcon = icon,
        drawRect = function(self, x, y, rw, rh) self.rect = { x, y, rw, rh } end }
    h.draw(inner)
    return inner.rect
end
local function rowOf(w, hgt, rowW) return { x = w - 10 - rowW, y = hgt - 10 - 48, width = rowW, height = 48 } end
local function hits(r, row)
    return r[1] < row.x + row.width and row.x < r[1] + r[3] and r[2] < row.y + row.height and row.y < r[2] + r[4]
end

-- C1: 1920 寬、860 px 按鈕列：膠囊在按鈕列左邊，留在底線
local row = rowOf(1920, 1080, 860)
local r = pill(1920, 1080, row)
check(r[2] == 1080 - 16 - 10 - 3 and not hits(r, row), "C1 wide window keeps the pill on the bottom line")
-- C2: 1280、1366、1600 寬：膠囊不得落在按鈕列矩形內，改到按鈕列上方、仍置中
for _, w in ipairs({ 1280, 1366, 1600 }) do
    row = rowOf(w, 720, 860)
    r = pill(w, 720, row)
    check(not hits(r, row), "C2 pill clear of the button row at width " .. w)
    check(r[2] + r[4] <= row.y and r[1] + r[3] / 2 == w / 2, "C2 pill above the row and centred at width " .. w)
end
-- C3: 文字倍率放大後 1920 寬也會碰到（膠囊變寬）：一樣移上去
h.setZoom(3)
row = rowOf(1920, 1080, 871)
r = pill(1920, 1080, row)
check(not hits(r, row) and r[2] + r[4] <= row.y, "C3 wider pill moves above the row at 1920")
h.setZoom(1)
-- C4: 小地圖（沒有 buttonPanel）照舊在底線
r = pill(323, 323, nil)
check(r[2] == 323 - 16 - 10 - 3, "C4 minimap pill stays on the bottom line")
-- C5: 迷你尺寸的小地圖放不下（文字 86＋左右各 8 > 100）：不畫，免得膠囊畫出小地圖外
check(pill(100, 100, nil) == nil, "C5 pill is skipped when wider than a mini-sized minimap")
check(pill(102, 102, nil) ~= nil, "C5 pill is drawn when it just fits")
-- C6: 「已複製」是按了複製才有的回饋，放不下也照畫
check(pill(60, 60, nil, 1) ~= nil, "C6 copied feedback is always drawn")
-- C7: 自由查看的提示在底線時座標列讓到上面；提示縮成左上角圖示（迷你尺寸）時留在底線
check(pill(323, 323, nil, nil, true)[2] == 323 - 16 - 10 - 3 - 26, "C7 pill moves above the free-look hint")
check(pill(114, 114, nil, nil, true, true)[2] == 114 - 16 - 10 - 3, "C7 pill stays on the bottom line with the icon hint")

-- 玩家小地圖：outer(mm) 有 inner 與 titleBar；inner 先畫、標題列後畫（ISMiniMap.lua addChild 順序）。
-- 回 inner 的膠囊矩形與標題列畫的字 {txt, x, y, r}
local function frame(o)
    local mm = {}
    local inner = { width = o.w or 323, height = o.h or 323, parent = mm, _minidoracatNavBarH = o.bar,
        _minidoracatCopiedUntil = o.copied, _minidoracatFreelook = o.freelook,
        drawRect = function(self, x, y, rw, rh) self.rect = { x, y, rw, rh } end }
    local tb = { width = o.tbw or 323, height = 17, miniMap = mm, shown = o.tb ~= false,
        _minidoracatTitleStatus = o.status,
        isVisible = function(self) return self.shown end,
        drawText = function(self, txt, x, y, r) self.text = { txt, x, y, r } end }
    mm.inner, mm.titleBar = inner, tb
    h.draw(inner)
    h.core.drawTitleCoords(tb)
    return inner.rect, tb.text
end
-- T1: 標題列看得到、放得下：座標畫在標題列左側（垂直置中），inner 不畫膠囊
local rect, text = frame({ bar = 0 })
check(rect == nil and text and text[1] == "10759, 9770, 0" and text[2] == 6 and text[3] == 0,
    "T1 coords move into the visible title bar and the inner pill is skipped")
-- T2: 標題列收起（懸停時沒懸停、穿透）：退回膠囊，並讓出底部目標資訊條
rect, text = frame({ bar = 20, tb = false })
check(text == nil and rect and rect[2] == 323 - 16 - 10 - 20 - 3, "T2 hidden title bar falls back to the pill above the nav bar")
-- T3: 錄製狀態佔右側：剩下的寬放得下照畫，放不下退回膠囊（狀態優先、兩邊同一幀判斷一致）
rect, text = frame({ bar = 0, status = { text = "REC", shown = true, shownW = 80 } })
check(rect == nil and text and text[2] == 6, "T3 coords share the title bar with a short status")
rect, text = frame({ bar = 0, tbw = 200, status = { text = "REC", shown = true, shownW = 100 } })
check(text == nil and rect ~= nil, "T3 status leaves no room: coords fall back to the pill")
rect, text = frame({ bar = 0, tbw = 90, w = 90, h = 90 })
check(text == nil and rect == nil, "T3 narrow title bar and mini inner: neither draws plain coords")
-- T4: inner 這一幀沒走到加繪段（被世界地圖蓋住、無訊號：欄位是 nil）：標題列也不畫
rect, text = frame({ bar = nil })
check(text == nil, "T4 title bar skips coords when the inner did not reach its HUD pass")
-- T5: 「已複製」跟著畫在標題列，琥珀色
rect, text = frame({ bar = 0, copied = 1 })
check(rect == nil and text and text[1] == "UI_MinidoracatMiniMap_Copied" and text[4] == 1,
    "T5 copied feedback shows in the title bar in amber")
-- T6: 自由查看提示＋資訊條同時在：膠囊疊在兩者之上
rect = frame({ bar = 20, tb = false, freelook = true })
check(rect and rect[2] == 323 - 16 - 10 - 20 - 3 - 26, "T6 pill stacks above the free-look hint and the nav bar")
-- W1: 世界地圖按鈕列上方有本 MOD 組標籤：膠囊再讓出標籤高
row = rowOf(1280, 720, 860)
row._minidoracatLabelH = 18
r = pill(1280, 720, row)
check(r[2] + r[4] <= row.y - 18, "W1 pill clears the MiniMap group label above the button row")

print(string.format("player coords: %d assertions, %d failures", assertions, failures))
os.exit(failures == 0 and 0 or 1)
