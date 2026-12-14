# uv run --with pillow scripts/make_clean_icons.py
# 工具列和設定分類用同一張眼睛；斜線兩側留透明縫，縮到 16 px 仍能辨識。
from pathlib import Path

from PIL import Image, ImageDraw

OUT = (Path(__file__).resolve().parents[1] / "MOD/MinidoracatMiniMapFor42/Contents/mods/"
       "MinidoracatMiniMapFor42/42/media/ui")
SS = 8
alpha = Image.new("L", (32 * SS, 32 * SS))
draw = ImageDraw.Draw(alpha)


def save(name):
    image = Image.new("RGBA", (32, 32), "white")
    image.putalpha(alpha.resize(image.size, Image.LANCZOS))
    image.save(OUT / name, optimize=True)


for a, b, fill in [(15.7, 10.5, 255), (12, 7.3, 0)]:
    rim = [(round((16 + a * i / 32) * SS), round((16 - b * (1 - (i / 32) ** 2)) * SS))
           for i in range(-32, 33)]
    draw.polygon(rim + [(x, 32 * SS - y) for x, y in reversed(rim)], fill=fill)
draw.ellipse((11 * SS, 11 * SS, 21 * SS, 21 * SS), fill=255)
save("minimap_clean.png")
for width, fill in [(8, 0), (3.5, 255)]:
    draw.line([(3 * SS, 3 * SS), (29 * SS, 29 * SS)], fill=fill, width=int(width * SS))
save("minimap_clean_on.png")
