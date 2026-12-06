[h1]Minidoracat MiniMap for B42 42.22.2-0.61.0[/h1]
[i]2026-12-06[/i]

[b]English summary[/b]
[list]
[*] New Gas pumps layer, on by default: both maps mark places with gas pumps with a purple sign; hover it to see how many pumps are there.
[*] Search "gas pumps" to list every place with pumps, nearest first.
[*] Stores with pumps out front but no gas station rooms, like the one in March Ridge, keep their store icon and now also get a gas pump sign.
[*] Fixed: the Fossoil gas station in Rosewood is no longer marked as a grocery store.
[*] Fixed: buildings and parking lots of a map mod that reach into vanilla cells are no longer shown twice.
[*] Map mods covered by MOD Maps get gas pumps with the MOD Maps update released alongside this one.
[/list]

[h3]✨ 新增[/h3]
[list]
[*] [b]加油機圖層[/b]（預設開）：小地圖與世界地圖用紫色方牌標出有加油機的地方，拉近畫出每一台，滑鼠停在上面顯示「加油機 · N 台」。原版地圖有 45 處、141 台（地圖北緣一處只是圖塊樣本區，不標）。
[list]
[*] 它看地上的加油機，和資源點的「加油站」分開判定。像三月嶺那家門口有加油機、房間卻是雜貨店的店，資源點照舊標超市，加油機圖層會另外標出加油機。
[*] 圖示大小、透明度與顯示距離跟資源點一樣。地圖顯示設定多一個「加油機」分類（兩張地圖各一顆開關），ESC 選項頁、世界地圖的 MiniMap 面板也有開關。
[*] 搜尋「加油機」會依距離列出每一處和台數。
[*] 地圖包收錄的地圖 MOD 要搭配同時發布的新版地圖包才有加油機。
[/list]
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]Rosewood 的 Fossoil 加油站不再標成超市[/b]（玩家回報）：資源點選「依主要用途」時，這座加油站因為後面有一間小倉庫被標成超市，現在標成加油站。同一棟裡同時有超市和加油站的房間時，改看哪一種房間比較大；大超市裡的小加油櫃台照舊標超市。原版地圖只有這一棟改變。
[*] [b]地圖 MOD 的建築不再和原版疊成兩份[/b]：地圖包收錄的地圖 MOD 有建築延伸到原版的格子時，同一棟會出現兩份資源點，框線與名稱底色比較深，搜尋與伺服器匯出也多一筆。現在只留地圖 MOD 那份，停車場也一樣。
[list]
[*] 例：SZ_The_Mall 商場周邊 23 棟與 21 區停車場、Dirkerdam 的 11 棟。
[/list]
[/list]
