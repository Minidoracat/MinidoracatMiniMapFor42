[h1]Minidoracat MiniMap for B42 42.23.0-0.63.0[/h1]
[i]2026-12-14[/i]

[b]English summary[/b]
[list]
[*] Now requires Project Zomboid 42.23.0. Favorites, roads, sketches and visited/cleared marks saved before the update are still read back.
[*] Press the comma key or click the eye to hide clutter on the mini-map without losing sight of home or your route.
[*] Choose what to hide under Clean mode in Map Display Settings, or hide just the names of your favorites.
[*] Server exports stop instead of overwriting history when an existing player file cannot be verified, and reset notices only apply from the current data folder.
[/list]

[h3]• 相容性[/h3]
[list]
[*] [b]支援 Project Zomboid 42.23.0[/b]：這版起需要遊戲 42.23.0，還在 42.22.2 的玩家與伺服器請先更新遊戲。升級前存的收藏、道路、手繪、去過與已清空會照常讀回，不必手動搬。
[/list]

[h3]✨ 新增[/h3]
[list]
[*] [b]小地圖清爽模式[/b]：按逗號鍵或點眼睛，暫藏收藏點的圖釘與名稱、資源點、停車場和加油機。再按一次就恢復，家、導航與世界地圖不受影響。
[*] [b]自選暫藏項目[/b]：打開齒輪裡的「清爽模式」，也能只藏收藏名稱、留下圖釘。重進遊戲或重生會回到一般模式，保留你選的清單。
[*] [b]眼睛按鈕[/b]：滑鼠移上去會顯示快捷鍵。小地圖放不下整排按鈕時，從「⋯」切換清爽模式與視角。
[/list]

[h3]🔧 修正[/h3]
[list]
[*] 升級到 42.23 後，浮動圖標會從遊戲原本的設定檔找回舊位置，不再誤用同名的 MOD 私有檔。
[*] 42.23 的伺服器只會套用新資料夾裡的區塊重置通知，並在匯出檔旁補上管理說明，不覆蓋管理員的註記。
[*] 伺服器若已在 42.23 上跑過舊版小地圖，新資料夾裡留的是舊版說明（仍寫著 Zomboid/Lua/MinidoracatMiniMap），刪掉那三個 _README_*.txt，下次開服就會補上新版。
[*] 讀檔中斷時，不再用舊備份覆寫尚未讀完的道路或手繪線。開服時讀不到某位玩家的已清空標記，恢復讀取後會補套遺漏的重置通知。
[*] 如果既有玩家座標檔讀不到、損毀或屬於另一個世界，這次啟動會停止匯出，避免清掉原有紀錄。請先停用重置工具、備份並修復檔案，再重啟伺服器。
[*] 開服時無法確認地圖優先序，就不會把可能已被其他地圖覆蓋的原版座標提供給重置工具。
[*] 搜尋英文街名時，兩段鐵路改用 42.23 的官方新名稱 Louisville Railroad (Valley Station - Louisville) 與 Northern Railroad (Muldraugh - Valley Station)。
[/list]
