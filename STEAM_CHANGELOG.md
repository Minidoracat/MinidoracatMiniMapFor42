[h1]Minidoracat MiniMap for B42 42.22.2-0.61.1[/h1]
[i]2026-12-06[/i]

[b]English summary[/b]
[list]
[*] On servers where players share many map symbols, the mini-map no longer slows the game: it skips the per-symbol check when no shared symbol you can see is nearby, or while the world map covers it.
[*] Which shared symbols you see is unchanged; when another player drags a shared symbol, the mini-map catches up within about 2 seconds.
[*] Example: with 1,200 faction or safehouse symbols and 596 safehouses, the mini-map went from about 34 ms to 1.7 ms per frame (26 to about 240 FPS on the test PC).
[*] Parking, gas pump and safehouse layers and symbol sharing do less background work.
[/list]

[h3]⚡ 效能[/h3]
[list]
[*] [b]別人分享的地圖標記很多時，小地圖不再拖慢遊戲[/b]（多人伺服器）：小地圖附近沒有你看得到的分享標記、或被世界地圖蓋住時，不再每幀逐則檢查全服的標記。看得到哪些標記跟原版一樣；別人拖動已分享的標記時，小地圖最多晚約 2 秒跟上。
[list]
[*] 例：1,200 則分享給陣營或安全屋的標記、596 間安全屋、自己站在其中一間時，小地圖每幀從約 34 ms 降到約 1.7 ms，幀率從 26 回到約 240 FPS（測試機 Ryzen 9 9950X3D）。
[*] 小地圖附近真的有看得到的標記時、以及世界地圖本身，照原版每幀檢查。
[/list]
[*] [b]停車場、加油機、安全屋圖層與標記分享的背景工作變少[/b]：資料沒變時不再每隔幾個遊戲刻就重算一次，畫面不變。
[/list]
