-- 動物名稱的公母（_Dots.lua：animal-name-sex＋animal-sampling 兩段真程式）離線回歸。
-- PZ 全域換成假物件，譯文照原版 CH 與 Companion Dogs、CD: Cats 的寫法。核心不變量：
--   * 種類定義標了 female／male（成年）＝種類名稱已表示性別，只顯示種類名稱（「公牛」，不是「公牛（公）」）
--   * 幼體（沒標）、沒有定義的種類、自訂名照舊接性別
--   * 同 group 異性種類譯名相同（RU 原版浣熊公母同名）時照舊接，不把唯一的性別資訊拿掉
--   * 野生動物走同一條路；沒開名稱時不取名稱
-- 用法：lua scripts/test_animal_names.lua [_Dots.lua]
local path = arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_Dots.lua"
local file = assert(io.open(path, "rb"))
local source = file:read("*a"):gsub("\r\n", "\n")
file:close()
local compile = loadstring or load

local function section(name)
    local pat = "%-%- test:" .. name:gsub("%-", "%%-") .. ":start\n(.-)\n%-%- test:"
        .. name:gsub("%-", "%%-") .. ":end"
    return assert(source:match(pat), "找不到 " .. name .. " 測試區段")
end

local prelude = [=[
local TEXT = {
    IGUI_Animal_Female = "母", IGUI_Animal_Male = "公",
    UI_MinidoracatMiniMap_AnimalNameFmt = "%1（%2）",
    IGUI_AnimalType_cow = "母牛", IGUI_AnimalType_bull = "公牛", IGUI_AnimalType_cowcalf = "小牛",
    IGUI_AnimalType_catfemale = "貓（母）", IGUI_AnimalType_catmale = "貓（公）", IGUI_AnimalType_catpup = "小貓",
    IGUI_AnimalType_dogmale = "小卡犬（雄性）", IGUI_AnimalType_gsfemale = "德國牧羊犬（雌性）",
    IGUI_AnimalType_raccoonsow = "Енот", IGUI_AnimalType_raccoonboar = "Енот",
    IGUI_AnimalType_doe = "母鹿", IGUI_AnimalType_buck = "公鹿",
    IGUI_AnimalType_goat = "山羊",
    IGUI_AnimalType_hen = "Hen", IGUI_AnimalType_cockerel = "Rooster",
    IGUI_AnimalType_turkeyhen = "Hen", IGUI_AnimalType_gobblers = "Tom",
    IGUI_AnimalType_lonestag = "Lone Stag",
}
local typeLookups = 0 -- 只數種類名稱的查詢（判定的快取要讓第二輪起只剩每輪每種類一次）
local function getText(key, a1, a2)
    if key:find("IGUI_AnimalType_", 1, true) == 1 then typeLookups = typeLookups + 1 end
    local s = TEXT[key] or key
    if a1 ~= nil then s = s:gsub("%%1", function() return a1 end) end
    if a2 ~= nil then s = s:gsub("%%2", function() return a2 end) end
    return s
end
AnimalDefinitions = { animals = {
    cow = { group = "cow", female = true }, bull = { group = "cow", male = true }, cowcalf = { group = "cow" },
    catfemale = { group = "cat", female = true }, catmale = { group = "cat", male = true }, catpup = { group = "cat" },
    dogmale = { group = "dog", male = true }, gsfemale = { group = "dog", female = true }, dogpup = { group = "dog" },
    raccoonsow = { group = "raccoon", female = true }, raccoonboar = { group = "raccoon", male = true },
    doe = { group = "deer", female = true }, buck = { group = "deer", male = true },
    hen = { group = "chicken", female = true }, cockerel = { group = "chicken", male = true },
    turkeyhen = { group = "turkey", female = true }, gobblers = { group = "turkey", male = true },
    lonestag = { group = "lonestag", male = true },
} }
local now, animals = 1000, {}
local function getTimestampMs() return now end
local function displayDist() return nil end
local function livestockVisibilityMode() return 1 end
local player = { getX = function() return 0 end, getY = function() return 0 end, getUsername = function() return "A" end }
local function getSpecificPlayer() return player end
local function adotsDisabledGroups() return nil, "-" end
local ADOTS_SPECIES_UI, ADOTS_VEHCAT_UI = {}, {}
local function visibleWorldAABB() return -100, 100, -100, 100 end
local ADOTS_INTERVAL_MS, ADOTS_MAX, ADOTS_SCAN_MAX, SCAN_ALL = 500, 100, 500, 1e9
local function scanIntervalMs() return nil end
local scanListeners = {}
local function adotsSafehouseRects() return nil end
local function adotsLivestockVisible() return true end
local function adotsGroup(atype)
    local d = AnimalDefinitions.animals[atype]
    return d and d.group or "unknown"
end
local function adotsVehCategory() return "standard" end
local function log(err) error(err) end
local function javaList(values)
    return { size = function() return #values end, get = function(_, i) return values[i + 1] end }
end
local cell = {
    getAnimals = function() return javaList(animals) end,
    getVehicles = function() return { toArray = function() return {} end } end,
}
local function getCell() return cell end
]=]
local suffix = [=[
return {
    sample = function(inner, names)
        now = now + 1000 -- 每次都過節流窗
        return sampleAnimalDots(inner, true, true, false, names, nil, nil)
    end,
    setAnimals = function(v) animals = v end,
    typeLookups = function() return typeLookups end,
}
]=]
local chunk, err = compile(prelude .. section("animal-name-sex") .. "\n" .. section("animal-sampling") .. "\n" .. suffix)
assert(chunk, err)
local h = chunk()

local assertions, failures = 0, 0
local function checkEq(actual, expected, label)
    assertions = assertions + 1
    if actual ~= expected then
        failures = failures + 1
        print("FAIL " .. label .. " (expected=" .. tostring(expected) .. ", actual=" .. tostring(actual) .. ")")
    end
end

-- { 種類, 母?, 自訂名, 野生?, 預期名稱, 標籤 }
local CASES = {
    { "bull", false, nil, false, "公牛", "N1 原版成年公：只顯示種類名" },
    { "cow", true, nil, false, "母牛", "N2 原版成年母：只顯示種類名" },
    { "cowcalf", true, nil, false, "小牛（母）", "N3 幼體母：照舊接" },
    { "cowcalf", false, nil, false, "小牛（公）", "N4 幼體公：照舊接" },
    { "bull", false, "Bessie", false, "Bessie（公）", "N5 自訂名照舊接" },
    { "cow", true, "", false, "母牛", "N6 空自訂名＝沒有自訂名" },
    { "catmale", false, nil, false, "貓（公）", "N7 CD: Cats 成年公不重複" },
    { "catfemale", true, nil, false, "貓（母）", "N8 CD: Cats 成年母不重複" },
    { "catpup", false, nil, false, "小貓（公）", "N9 CD: Cats 幼體照舊接" },
    { "dogmale", false, nil, false, "小卡犬（雄性）", "N10 Companion Dogs 成年公不重複" },
    { "gsfemale", true, nil, false, "德國牧羊犬（雌性）", "N11 Companion Dogs 另一犬種成年母不重複" },
    { "raccoonsow", true, nil, true, "Енот（母）", "N12 異性同名（RU 浣熊）母照舊接" },
    { "raccoonboar", false, nil, true, "Енот（公）", "N13 異性同名（RU 浣熊）公照舊接" },
    { "goat", true, nil, false, "山羊（母）", "N14 沒有定義的種類照舊接" },
    { "buck", false, nil, true, "公鹿", "N15 野生成年公同一條路" },
    { "hen", true, nil, false, "Hen", "N18 不同 group 同名（EN hen／turkeyhen）母雞不接" },
    { "turkeyhen", true, nil, false, "Hen", "N19 不同 group 同名（EN hen／turkeyhen）母火雞不接" },
    { "lonestag", false, nil, false, "Lone Stag（公）", "N20 同 group 沒有異性種類照舊接" },
}
local list = {}
for i, c in ipairs(CASES) do
    local atype, female, custom, wild = c[1], c[2], c[3], c[4]
    list[i] = {
        getX = function() return i end,
        getY = function() return 0 end,
        isDead = function() return false end,
        isWild = function() return wild end,
        getAnimalType = function() return atype end,
        getCustomName = function() return custom end,
        isFemale = function() return female end,
    }
end
h.setAnimals(list)

local st = h.sample({ playerNum = 0 }, true)
checkEq(st.count, #CASES, "N0 每隻都取樣")
for i, c in ipairs(CASES) do checkEq(st.dots[i] and st.dots[i].name, c[5], c[6]) end

-- 第二輪：判定整局快取，名稱不變；種類名稱只剩每輪每種類查一次（不再查同 group 的異性種類）
local before = h.typeLookups()
st = h.sample({ playerNum = 0 }, true)
for i, c in ipairs(CASES) do checkEq(st.dots[i] and st.dots[i].name, c[5], c[6] .. "（第二輪）") end
local kinds, nKinds = {}, 0
for _, c in ipairs(CASES) do
    if not kinds[c[1]] then kinds[c[1]] = true; nKinds = nKinds + 1 end
end
checkEq(h.typeLookups() - before, nKinds, "N16 第二輪不重算判定")

-- 沒開名稱：不取名稱
st = h.sample({ playerNum = 0 }, false)
checkEq(st.dots[1] and st.dots[1].name, nil, "N17 沒開名稱時 name 為 nil")

if failures > 0 then
    print("animal names assertions " .. assertions .. ", failures " .. failures)
    os.exit(1)
end
print("animal names assertions " .. assertions .. ", failures " .. failures)
