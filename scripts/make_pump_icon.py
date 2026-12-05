# 加油機圖層的方牌圖標 media/ui/poi_icons/poi_pump.png（單色）與 color/poi_pump.png（彩色），64×64 RGBA。
# 從同資料夾 Codex 生成的加油站圖標 poi_gas.png 取泵的輪廓（alpha），放進圓角方牌：
# - 單色：白色方牌、泵形挖空；執行時 MinidoracatMiniMapPumps.lua 染加油站紫（彩色模式染白＝原色）。
# - 彩色：深紫邊框、紫底、白色泵。設定視窗分類圖示也用這張（iconTex 不染色）。
# 方牌讓它和沒有底的加油站資源點圖標分得開，形狀比照停車場的 P 牌（2026-12-06 設計稿使用者選 A）。
# 先畫 4 倍大再縮小，邊緣反鋸齒。
# 用法：uv run --with pillow scripts/make_pump_icon.py
import os

from PIL import Image, ImageChops, ImageDraw

SIZE = 64
SS = 4  # 超取樣倍數
ICONS = os.path.join(os.path.dirname(__file__), "..", "MOD", "MinidoracatMiniMapFor42", "Contents", "mods",
                     "MinidoracatMiniMapFor42", "42", "media", "ui", "poi_icons")
OUTER, OUTER_R = (1, 1, 63, 63), 10   # 方牌外框與圓角
INNER, INNER_R = (4, 4, 60, 60), 8    # 彩色版紫底（外框與它之間是深紫邊）
GLYPH_H = 40                          # 泵形高度
DARK, PURPLE = (40, 18, 56), (143, 66, 189)


def rounded(box, r):
    m = Image.new("L", (SIZE * SS, SIZE * SS), 0)
    ImageDraw.Draw(m).rounded_rectangle([v * SS for v in box], radius=r * SS, fill=255)
    return m.resize((SIZE, SIZE), Image.LANCZOS)


def glyph():
    a = Image.open(os.path.join(ICONS, "poi_gas.png")).convert("RGBA").split()[3]
    a = a.crop(a.getbbox())
    w, h = a.size
    nw = round(w * GLYPH_H / h)
    a = a.resize((nw, GLYPH_H), Image.LANCZOS)
    m = Image.new("L", (SIZE, SIZE), 0)
    m.paste(a, ((SIZE - nw) // 2 + 1, (SIZE - GLYPH_H) // 2))
    return m


outer, pump = rounded(OUTER, OUTER_R), glyph()

mono = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 0))
mono.putalpha(ImageChops.subtract(outer, pump))

color = Image.new("RGBA", (SIZE, SIZE), DARK + (255,))
color = Image.composite(Image.new("RGBA", (SIZE, SIZE), PURPLE + (255,)), color, rounded(INNER, INNER_R))
color = Image.composite(Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 255)), color, pump)
color.putalpha(outer)

for img, rel in ((mono, "poi_pump.png"), (color, os.path.join("color", "poi_pump.png"))):
    path = os.path.normpath(os.path.join(ICONS, rel))
    img.save(path, optimize=True)
    print(path)
