<!-- 指南網址：https://steamcommunity.com/sharedfiles/filedetails/?id=3817841972 -->
<!-- Steam guide source (English): the full reference for this mod; the Workshop description only summarizes. Format and sync: pz-family-docs/release.md「完整說明：Steam 指南」 -->
<!-- 標題：📖 MiniMap Mod Guide: Features, Navigation & Road Data -->
<!-- 摘要：Illustrated guide to the Minidoracat MiniMap mod: map imagery, resource points (with visited and cleared marks), parking lots, gas pumps, search and multi-target navigation, home and favorites, custom roads, world map sketches, mini-map controls, facing arrows and floors, icons and NPC dot colors, Map Display Settings and server sandbox options, and road data for mod maps. -->
=== 🚀 Quick start
[b]繁體中文版：[/b][url=https://steamcommunity.com/sharedfiles/filedetails/?id=3817841920]小地圖 MOD 完整說明[/url]

The mod on Steam Workshop:
https://steamcommunity.com/sharedfiles/filedetails/?id=3763913359
[list]
[*] [b]Requires[/b]: Build 42.23.0+ and [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3789836701]Minidoracat UI Library for B42[/url].
[*] [b]Multiplayer[/b]: the server must enable it.
[*] [b]Updates[/b]: keep series mods updated to the latest version; fully restart the game after updating.
[*] [b]Older UI Library[/b]: the gear's Map Display Settings window needs the updated UI Library; with an older one the gear only shows an update notice, and every setting is still in ESC → Options → MOD.
[*] [b]UI languages[/b]: Traditional/Simplified Chinese, English, Japanese, Korean, Russian, Spanish, Portuguese, Turkish, French, Polish, German (please report any translation issues).
[/list]
[olist]
[*] Press [b]/[/b] to toggle the mini-map (rebind: Options → Key Bindings → [MinidoracatMiniMap]). Or use the Minimap button in the family toolbar (right edge of the screen, left of the moodles): left-click toggles the mini-map, right-click ghost mode.
[*] Press [b]M[/b] for the world map.
[*] To mark a spot without opening the world map, click the pin next to Go home on the mini-map. If the pin isn't visible, choose the first item in More (three dots).
[*] Press [b];[/b] for the search / trip window: look up coordinates, street names or facilities; press Enter to navigate to the selected result, or add it to your trip.
[*] Press the comma key ([b],[/b]) or click the eye to hide mini-map markers temporarily. Press again to bring them back.
[*] Click the gear on the mini-map for Map Display Settings.
[/olist]
=== 🧰 Map imagery
{{img:04-worldmap-key-symbols.jpg}}
[list]
[*] [b]Full-color maps[/b]: buildings, vegetation and ground textures become full-color top-down images, used on both the world map and the corner mini-map, with tiered zoom levels.
[*] [b]Vanilla map[/b]: the "Image-based map" master toggle restores the vanilla vector map; icons and everything else keep working.
[*] [b]Mod maps[/b]: the optional MOD Maps pack adds rendered imagery and outlines for supported mod maps, even ones that ship no imagery of their own.
[*] [b]Pre-rendered[/b]: the images don't update live, so player building, demolition and tree cutting don't show.
[*] [b]Icons that update[/b]: zombie, animal and vehicle icons update from the data your client has already received.
[/list]
{{img:07-minimap-frame.jpg}}
=== 🧰 Built-in POIs
{{img:01-settings-poi.jpg}}
[list]
[*] [b]Count[/b]: 1695 vanilla POIs in 20 color-coded categories.
[*] [b]Styles[/b]: tinted silhouettes, full-color icons or translucent blocks.
[*] [b]Toggles[/b]: per category.
[*] [b]Basements[/b]: basement facilities show "↓" on the icon and "(basement)" in search and hover names; their use may differ from the building above.
[/list]
[h3]Two marking methods[/h3]
Both go by the room names inside buildings, which are also what decides the loot; neither follows the vanilla map's building colors. Locations come from the official map.
[table]
[tr][th]Method[/th][th]How it marks[/th][th]Maps covered[/th][th]Best for[/th][/tr]
[tr][td]By main use (default)[/td][td]Each building gets one main use, and small rooms tucked inside homes are left out, so only places worth a trip are marked[/td][td]The vanilla map and the map mods in a map pack; follows a map mod that replaces a vanilla town[/td][td]Each town's main facilities[/td][/tr]
[tr][td]By room[/td][td]Reads room names while you play; a building is marked if any one of its rooms is of that type and can be in several types, so more places are marked (a home bar in a house is marked as Food / Dining)[/td][td]Every map mod[/td][td]Map mods outside the map pack, or finding every room of a type[/td][/tr]
[/table]
[list]
[*] [b]By room blocks[/b]: always cover the whole building; hovering an icon lists every type the building belongs to.
[*] [b]Switch[/b]: "Marking method" at the top of the Resource points category.
[*] [b]Server default[/b]: the sandbox option "Default resource point marking" sets the method for players who never chose.
[*] [b]Server lock[/b]: "Players only use the default marking" locks everyone to it.
[/list]
[h3]Legend & hover names[/h3]
[list]
[*] [b]Legend[/b]: a POI legend sits under the vanilla legend in the top left of the world map (M), listing what each POI icon means for the categories you have on (S hides both).
[*] [b]Hover names[/b]: hover a POI icon on the mini-map or world map to see the facility name above it; basement facilities add "(basement)".
[*] [b]Custom zones[/b]: server custom zones show the zone name. With many zones, names that would overlap when zoomed out show only one; the others appear as you zoom in.
[*] [b]Gamepad[/b]: on the world map, aim with the crosshair in the middle of the screen.
[*] [b]Ghost mode[/b]: no hover names on the mini-map in ghost mode.
[/list]
=== 🧰 Visited & cleared resource points
{{img:15-poi-cleared.jpg}}
[list]
[*] [b]Visited[/b]: walk into a resource point building and its icon gets a small white dot at the top left; the hover text says "visited · <days ago>".
[*] [b]Searched[/b]: a container counts as searched once it shows up in your loot window; the hover text shows "searched N/total".
[*] [b]Cleared automatically[/b]: once you have searched enough of a building's containers (90% by default), it is marked as cleared: the icon fades and gets a white check. Big malls that aren't fully loaded can't be counted, so they only show how many you searched and are never marked automatically.
[*] [b]By hand[/b]: right-click the resource point icon on the map, right-click inside the building and open "Minimap", or press "Actions..." on a search result, then under "Resource point: <name>" choose "Mark as cleared", "Unmark cleared" or "Forget this place". "Unmark cleared" and "Forget this place" ask first and show a message when done.
[*] [b]Restocked[/b]: when a cleared place is restocked or reset, it turns into a green triangle, "Restocked", until you next walk in. Three cases are detected: you walk back in and find fewer looted containers or more items; the server regenerates that part of the map; or the server's reset tool leaves a list after a reset (marked as soon as the server starts).
[*] [b]Search[/b]: cleared places are hidden by default, with "N cleared places hidden" at the end of the list; "Actions..." can show them again or show only places you haven't visited.
[*] [b]Only show visited resource points[/b] (off by default): both maps draw only the resource points you have walked into; useful on servers where the map is not fully known.
[*] [b]Legend[/b]: the world map legend lists the states on screen (Visited, Cleared, Cleared by a teammate, Restocked).
[*] [b]Settings[/b]: the "Visited and cleared" section of the "Resource points" category in Map Display Settings (also on the ESC MOD page): "Mark visited resource points", "Mark as cleared automatically", "Auto-clear threshold" (50–100%) and "Share cleared places with teammates".
[*] [b]Saved[/b]: kept on your PC per account (same rules as favorites), up to 3000 buildings per account; when full, the oldest visited-only places go first.
[*] [b]Moving to another PC[/b]: quit the game, then back up and copy cleared, places, roads and sketch. Look in Zomboid/Lua/MinidoracatMiniMap/ on 42.22.2 and Zomboid/mod_storage/minidoracatminimapfor42/MinidoracatMiniMap/ on 42.23. After upgrading, the game still reads individual files missing from the new folder from the old one. Keep both folders and do not overwrite newer files.
[/list]
[h3]Sharing with your faction and safehouse (MP)[/h3]
[list]
[*] [b]What is shared[/b]: cleared places (marked by hand or automatically) go to your faction and safehouse members; search progress is shared only for buildings you have taken something from.
[*] [b]Not shared[/b]: places you only visited, or only searched without taking anything and haven't cleared. The loot window lists nearby containers by itself, so walking past counts as searching; a small building with one or two containers can reach the threshold just by walking past and be marked cleared, and that is shared.
[*] [b]What teammates see[/b]: places a teammate cleared get a cyan check, and the hover text names the teammate.
[*] [b]Kept on the server[/b]: in multiplayer the server also keeps each player's records. If you play one account on two PCs, the two records are kept apart and never overwrite each other; teammates see the latest state of each building.
[*] [b]Turn it off yourself[/b]: untick "Share cleared places with teammates".
[*] [b]Server[/b]: the sandbox option "Allow sharing cleared places" turns it off (on by default); nothing is passed on to others, while your own marks and reset detection keep working.
[*] [b]Split-screen[/b]: players 2-4 can't be verified by the server, so they neither share nor receive teammates' places; the settings say so.
[/list]
=== 🧰 Parking lots
[list]
[*] [b]On the maps[/b]: both maps mark parking lots with a blue area and a P icon: zoom in to see each row of stalls, zoom out to see only the P; one P per lot.
[*] [b]Hover[/b]: hover the P to see "Parking lot".
[*] [b]Count[/b]: 573 lots on the vanilla map; with [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3763914102]MOD Maps[/url], the map mods it covers get them too (map mods keep street-side parking, and a big lot may show several P icons).
[*] [b]Toggle[/b]: on by default; turn it off in the "Parking lot" settings category or on the ESC options page.
[*] [b]Size and distance[/b]: icon size, opacity and display distance follow the resource point settings, including the server's resource point display distance.
[/list]
[h3]How lots are found[/h3]
[list]
[*] From the map's vehicle spawn spots (where the game places parked cars).
[*] Areas with painted parking lines or room for 6 or more cars are marked as parking lots.
[*] Single spots and home driveways are not. On the vanilla map, street-side parking and spots on grass are left out too.
[*] This is automatic, so a few places may be wrong or missing.
[/list]
=== 🧰 Gas pumps
[list]
[*] [b]On the maps[/b]: both maps mark places with gas pumps with a purple sign, one sign per place; zoom in to see where each pump stands.
[*] [b]Hover[/b]: hover the sign to see "Gas pumps: N".
[*] [b]Count[/b]: 45 places and 141 pumps on the vanilla map; with [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3763914102]MOD Maps[/url], the map mods it covers get them too (MOD Maps needs its update with gas pump data).
[*] [b]Toggle[/b]: on by default; turn it off in the "Gas pumps" settings category (one switch for each map), on the ESC options page or in the world map's MiniMap panel.
[*] [b]Size and distance[/b]: icon size, opacity and display distance follow the resource point settings, including the server's resource point display distance.
[/list]
[h3]How pumps are found[/h3]
[list]
[*] From the gas pump tiles on the map (the ones you can refuel from), not from room names.
[*] Separate from the "Gas station" resource point: a shop whose rooms aren't a gas station but has pumps out front keeps its resource point, and the pumps are marked on their own.
[*] Touching squares count as one pump; pumps 20 squares or less apart are one place.
[*] This is automatic, so a few places may be wrong or missing.
[/list]
=== 🧰 Search & trip window
{{img:05-search-street.jpg}}
[list]
[*] [b]Open[/b]: the magnifier in the mini-map or world map button row, right-click the map → "Search, favorites, itinerary & roads...", or [b];[/b]. The window has four tabs: Search, Favorites, Itinerary and Roads (←/→ on the keyboard, X on a gamepad); the road button in the world map button row opens the Roads tab directly.
[*] [b]Type[/b]:
[list]
[*] coordinates (e.g. 12895,3499)
[*] a street name (original or translated)
[*] one of 20 facility categories
[*] "parking lot" for the nearest lots
[*] "gas pumps" for the nearest pumps and how many each place has
[*] a favorite's name (listed first)
[/list]
[*] [b]Filter by type[/b]: under the search box, show only "All", "Street", "Place", "Coord" or "Favorite", with how many results were found.
[*] [b]Order[/b]: favorites first, everything else by distance. Streets with the same name share one row that says how many segments it has; pick a segment under "Actions...".
[*] [b]Selected result[/b]: shows an extra line with its type, location and distance.
[*] [b]Results[/b]: a fixed button row at the bottom: "Set navigation target" ("Replace & go" while your trip still has stops to go), "Add to end of trip", "Show on world map" and "Actions..."; right-click results or trip stops for the same actions.
[*] [b]Enter and double-click[/b]: Enter in the search box navigates to the selected result (if your trip still has stops to go, it asks before replacing it); double-click shows it on the world map.
[*] [b]Gamepad[/b]: the D-pad picks a result; going past the end of the list moves to the buttons. X changes tab, B closes.
[*] [b]Longer languages[/b]: in English, German and similar languages the window gets a little wider so the bottom buttons fit on one row.
[*] [b]"MOD map: name" tag[/b]: a street result with this tag only marks a confirmed data source — not an error, and not an AutoDrive certification.
[*] [b]Dirkerdam[/b]: Update both MiniMap and MOD Maps. If the world doesn't load Dirkerdam Map Fix, search for numbered roads such as "Dirkerdam Rd 34". If it does, use the street names and roads from Map Fix. Both include Rd 01–33. MiniMap switches automatically when you change saves or servers. Near a median, check which side the route ends on.
[/list]
{{img:11-search-basement.jpg}}
=== 🧰 Multi-target navigation
{{img:08-nav-route-worldmap.jpg}}
[h3]Trips[/h3]
{{img:03-nav-menu.jpg}}
[list]
[*] [b]Up to 16 targets[/b]: add to the end, insert before a stop or "Go here first".
[*] [b]Trip page[/b]: the top says which stop you are heading to, how far it is and how many stops come after it. With a stop selected, the "Selected stop:" row under the list moves it up or down, skips the current stop or removes it; "Clear itinerary" is at the bottom, and you can preview the remaining route. Right-click the map → "Plan itinerary..." opens it (inside the "Itinerary" submenu while a trip exists).
[*] [b]Continuing[/b]: under "After arriving" on the trip page choose "Auto-continue" (default) or "Wait at each stop"; the difference is written under the buttons. You can also mark single targets as stopovers, and they wait for you to continue. Existing trips stay step-by-step.
[*] [b]Navigation bar[/b]: while navigating, a strip at the bottom of the mini-map shows the stop number, its name and the distance.
[*] [b]In a vehicle[/b]: the trip only continues once you've stopped.
[*] [b]Arriving[/b]: for a target on the road, stopping in the lane beside it counts as arrived (no need to cross to the other side of the centre line); for an off-road target, reaching the roadside tells you to walk the rest.
[*] [b]After the last stop[/b]: the numbered stop markers disappear from the maps (the trip page still lists the results); to keep them, turn on "Keep finished trip on map" in the "Players & navigation" category of Map Display Settings.
[*] [b]New trip[/b]: adding a stop or setting a navigation target after a trip has finished starts a new trip numbered from 1, no clearing needed.
[*] [b]No road to a stop[/b]: the trip pauses and tells you; on the trip page press "Draw custom road" to connect one, or choose "Use straight-line guidance" under "Actions…".
[/list]
{{img:09-nav-route-minimap.jpg}}
[h3]Routes[/h3]
[list]
[*] [b]Roads[/b]: routes follow roads and slightly prefer paved ones when there is a reasonable alternative; places reachable only by gravel or dirt roads are still reachable.
[*] [b]Off course[/b]: routes replan automatically when you go off course.
[*] [b]Custom roads[/b]: where there is no road data, draw a road or record one while driving, and navigation treats it like any other road (see "Custom roads").
[*] [b]Hands-free driving[/b]: [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3817845953]AutoDrive Guide[/url].
[/list]
[h3]Sharing with your faction (MP)[/h3]
{{img:10-nav-route-shared.jpg}}
[list]
[*] [b]What[/b]: your current target (only the current stop is shared).
[*] [b]How[/b]: right-click the map → "Itinerary", or "Actions…" on the trip page of the search window (the keyboard and controller way).
[*] [b]Server[/b]: servers can disable this.
[*] [b]Hide others' targets[/b]: turn off "Show faction-shared targets" in "Players & navigation" (received shares are kept).
[/list]
=== 🧰 Home & favorites
[list]
[*] [b]Set[/b]: right-click the map → "Favorites": "Set as home" or "Add to favorites…".
[*] [b]From the game world[/b]: right-click in the game world, or right-click an item somewhere else in the loot window, → "Minimap" → "Add to map favorites…". The name is filled in for you (vehicle name, item on the ground, container or furniture; upstairs or in a basement the floor is added, such as "(2F)") and can be edited; items you carry are not listed. To hide "Minimap" from the game's right-click menus, turn off "Show Minimap in game right-click menus" in the "Players & navigation" category of Map Display Settings.
[*] [b]Remove or rename[/b]: right-click a favorite's icon (or name) on the map → "Favorite: <name>": "Remove from favorites", "Rename…" or "Set as home"; removing asks first. When you right-click in the game world, favorites within 2 tiles show up under "Minimap" as "Map favorite: <name>" for renaming or removing.
[*] [b]Favorites[/b]: named, unlimited.
[*] [b]New home[/b]: setting a new home keeps the old one as a favorite.
[*] [b]Go home[/b]: replaces the trip with a single stop home and starts navigating (the mini-map's house button, right-click → "Favorites", or the trip page).
[*] [b]Favorites list[/b]: the window's Favorites tab lists home and every favorite; right-click the map → "Favorites" → "Manage favorites…" opens it. Right-click a favorite (or select it and press "Actions…") to rename, remove or set it as home.
[*] [b]Saved[/b]: kept on your PC per account (one set per server account in multiplayer, one per save in single player), so a new character still has them after death. See “Moving to another PC” under visited and cleared places.
[*] [b]Hide icons[/b]: turn off "Show home & favorites" in "Players & navigation"; Go Home, the Favorites tab and the right-click menu still work.
[/list]
=== 🧰 Custom roads
{{img:14-custom-roads.jpg}}
Where a mod map has no road data, on roads players built themselves, or on dirt roads the map doesn't include, navigation used to draw a straight line. Draw or record a road and navigation treats it like any other road.
[h3]Making a road[/h3]
[list]
[*] [b]Where[/b]: the road button at the bottom right of the world map, or the Roads tab of the search window ([b];[/b], or right-click the map → "Search, favorites, itinerary & roads..."): "Draw new road" or "Record road". With the world map open, drawing starts from where you are looking.
[*] [b]Drawing[/b]: on the world map, left-click adds a point, right-click undoes, Enter finishes; hold Shift to stop snapping.
[*] [b]Leaving midway[/b]: Esc exits and keeps the line; continue or discard it from the Roads tab.
[*] [b]Recording[/b]: drive (or walk) along the road you want to keep, then press "Stop recording" to check and trim it on the world map before saving.
[*] [b]Width and surface[/b]: measured while recording where possible; widths that couldn't be measured are marked as estimated. The save form has four sections you can change: name, surface (paved, gravel, dirt), width and ends.
[*] [b]Joining roads[/b]: place or drag an endpoint onto the road surface to snap it into place. Zooming out no longer increases the snap distance. Check "Ends" before saving. If an unconnected end is within 30 tiles of a road, you can see the distance and click "Connect" to bridge the gap.
[*] [b]Keeping just one entrance[/b]: right-click the other end and choose "Don't connect this end to roads" to keep it a dead end even near a main road. Choose "Connect this end to roads" to undo that choice.
[*] [b]Driving directions[/b]: when your destination is on a custom driveway, navigation looks for a connected entrance. If the route ends on the main road instead, check that the entrance is connected and the driveway isn't marked "Not used for navigation". Drawing a road doesn't remove walls or open gates.
[*] [b]Toolbar[/b]: while drawing or recording, the toolbar at the top is a single row, and the help under it only covers the keyboard or the gamepad, whichever you are using; it wraps when it doesn't fit. Discarding an unsaved road asks first.
[*] [b]Warnings[/b]: sharp turns and possible buildings in the way are only flagged; they don't block saving.
[*] [b]Editing the shape[/b]: drag a point to move it, click a small circle to add one, right-click a point for its menu.
[/list]
[h3]Navigation and managing roads[/h3]
[list]
[*] [b]Navigation[/b]: a saved road joins navigation within a few seconds and is compared with the existing roads, so the shorter way wins; to force a road, add a stop on it.
[*] [b]AutoDrive[/b]: with AutoDrive installed, it drives custom roads by their width and surface and still avoids obstacles.
[*] [b]Right-click menu[/b]: right-click a custom road on the map and the "Favorites" entry becomes "Road: <name>": edit shape, rename, share, don't use for navigation, or delete.
[*] [b]Limits[/b]: 6000 segments across all active custom roads and 300 points per road; roads past the limit show "Road network full" and aren't used for navigation.
[*] [b]Saved[/b]: kept on your PC per account (same rules as favorites) with a backup copy. See “Moving to another PC” under visited and cleared places.
[/list]
[h3]Sharing with your faction and safehouse (MP)[/h3]
[list]
[*] [b]How[/b]: "Share…" in the road's right-click menu or on the Roads tab, then tick faction or safehouse.
[*] [b]Receivers[/b]: get it when they come online and navigation uses it right away; they can't change it, but can set it to not be used for navigation or "Copy to My roads" and edit the copy.
[*] [b]Sync[/b]: the author's edits are synced and deleting a road withdraws it; leaving the faction or safehouse stops receiving it.
[*] [b]Limit[/b]: up to 30 shared roads per player.
[*] [b]Server[/b]: the sandbox option "Allow custom road sharing" turns it off (on by default).
[/list]
[h3]Style and display[/h3]
[list]
[*] [b]Style[/b]: "Road surface" by default (gray paved, light-brown gravel, brown dirt, with a yellow center line on paved roads when zoomed in), or "Outlined corridor" or "Map line".
[*] [b]Roads from others[/b]: outlined in blue with the author's name; roads not used for navigation are drawn fainter.
[*] [b]Settings[/b]: the "Custom roads" category in Map Display Settings: which maps, road names, roads shared by others, roads not used for navigation, style, opacity and minimum width when zoomed out.
[*] [b]Display only[/b]: turning the layer off only hides the roads; navigation still uses them.
[/list]
=== 🧰 World map sketches
{{img:16-sketch.jpg}}
Draw freehand lines, straight lines and notes on the world map with a pen; the mini-map shows them too.
[h3]Drawing[/h3]
[list]
[*] [b]Start[/b]: press the pen button in the button bar at the bottom right of the world map (its tooltip starts with "Sketch"); the sketch toolbar appears at the top of the map.
[*] [b]Vanilla symbol rules[/b]: you need a pen or pencil to draw and can only pick the colors of pens you carry (Black pen, Pencil, Red pen, Blue pen, Green pen); you need an eraser for "Eraser" and "Clear all".
[*] [b]Toolbar[/b]: one row with "Pen", "Line", "Eraser", the five pen colors, line width "Thin", "Medium", "Thick", then "Undo", "Redo", "Clear all", "Share" (MP) and "Exit"; pens you don't carry show a lock. The help underneath only covers the keyboard or the gamepad, whichever you are using. When the screen is too narrow the pens turn into color swatches (names in the tooltip), and then the toolbar wraps into two rows.
[*] [b]Clear all[/b]: afterwards a message reminds you that "Undo" brings everything back.
[*] [b]Eraser[/b]: erases only the part it touches. To take back the stroke you just drew, press "Undo"; no eraser needed.
[*] [b]Mouse and keyboard[/b]: left button draws; right-drag pans; right-click or Backspace undoes; Shift+Backspace redoes; hold Shift for a straight line; Esc exits.
[*] [b]Controller[/b]: A pen down/up, X sketch menu, B exit.
[*] [b]Width follows zoom[/b]: lines are hidden once you zoom out more than 3 levels from where they were drawn, so writing doesn't turn into a smudge; the number of levels is in the settings.
[*] [b]Limit[/b]: 5,000 strokes and 50,000 points per player; when reached, you are asked to erase some first.
[*] [b]Saved[/b]: kept on your PC per account (same rules as favorites), so a new character still has them after death. See “Moving to another PC” under visited and cleared places. Sketches are not vanilla map symbols, so the vanilla Sharing panel and paper maps are not affected.
[/list]
[h3]Sharing with your faction and safehouse (MP)[/h3]
[list]
[*] [b]How[/b]: switch the toolbar's "Share" from "private" to "faction & safehouse"; lines you draw from then on are shared.
[*] [b]Receivers[/b]: faction and safehouse members get them right away, offline members when they log in; when the author erases a line, it disappears for everyone.
[*] [b]Limit[/b]: up to 1,000 shared strokes and 10,000 points per player; the rest are visible only to you.
[*] [b]Don't want to see others'[/b]: untick "Show sketches shared with you"; their lines stay, they just aren't drawn.
[*] [b]Server[/b]: the sandbox option "Allow sketch sharing" turns it off (on by default); split-screen players 2-4 can't share sketches.
[/list]
[h3]Display settings[/h3]
[list]
[*] [b]"Sketches" category[/b]: Map Display Settings has "Show on" (mini-map / world map), "Show sketches shared with you" (MP) and "Hide after zooming out (levels)"; the world map's MiniMap panel has the world map toggle too.
[*] [b]Display only[/b]: turning it off only hides the lines; nothing is deleted.
[/list]
=== 🧰 Mini-map controls
[list]
[*] [b]Hotkey[/b]: / works even if the sandbox disables the mini-map.
[*] [b]Toggle button[/b]:
[list]
[*] The Minimap button lives in the family toolbar: collapse the toolbar (press [b].[/b] to open it) or hold any button to drag the whole strip.
[*] Hide the button with "Show mini-map toggle button".
[*] With an older Minidoracat UI Library it stays a draggable floating icon.
[/list]
[*] [b]Size[/b]: five presets (Mini, Small, Medium, Large, Extra Large), or drag an edge/corner to resize freely; it's remembered automatically. It can shrink until the button row holds just four buttons.
[*] [b]More menu[/b]: Toggle view and Clean mode move into More (three dots) first. At the narrowest size only World Map, Settings, More and Close remain. More also holds zoom in, zoom out, center on player, search, go home and copy coordinates. Zooming leaves the menu open so you can click again.
[*] [b]Ghost mode[/b] (hotkey [b]'[/b]): clicks and wheel pass through to the game; the map turns semi-transparent with an amber border, so you can make it big and keep it on screen without it getting in the way.
[*] [b]Free look[/b]: drag the map and it stays there; click once to snap back to the player.
[*] [b]Coordinates[/b]:
[list]
[*] The mini-map shows x, y, z in its title bar, or on the map when the title bar is hidden or too narrow; the world map shows them at the bottom.
[*] The copy icon in the mini-map's button row copies yours.
[*] Right-click the map → "Copy coordinates" copies the spot you point at.
[*] You can paste them straight into /teleportto.
[/list]
[*] [b]Teleport Here[/b] (MP server staff only): right-click the mini-map → "Teleport Here" is the first item, same as on the world map; only roles that can use /teleportto (admin, moderator, GM, observer) see it.
[/list]
[h3]Mark a spot on the mini-map[/h3]
[list]
[*] [b]Add a symbol or note[/b]: carry a pen or pencil and click the pin to the right of Go home. On narrow maps, choose the first item in More. Pick a symbol or Add Note, then click a spot. Saving takes you back to the tools so you won't stamp another copy. The game keeps running.
[*] [b]Change your own markings[/b]: choose edit, move, rotate or remove, then click the marking. To move it, click again at the new spot. Dragging just pans the map. Right-click or press Esc to cancel, then again to close the tools.
[*] [b]Both maps use the same markings[/b]. To keep seeing notes after you close the tools, turn on "Symbols" and "Text annotations on mini-map".
[*] [b]Sharing in multiplayer[/b]: new mini-map markings start private, regardless of your world map sharing setting. Choose "Sharing", click your marking, choose who can see it and click "Apply". In split-screen, only the main player can manage sharing.
[/list]
[h3]Clean mode[/h3]
{{img:18-clean-mode.jpg}}
[list]
[*] [b]Hide or restore markers[/b]: press the comma key ([b],[/b]) or click the eye on the mini-map. Look for “Clean” or a crossed-out eye in the top right. Press again to restore the normal view. Hover over the eye to see the current hotkey. If it says “in use”, rebind it under Options → Key Bindings → MinidoracatMiniMap.
[*] [b]Choose what to hide[/b]: click the gear → Map Display Settings → Clean mode. By default it hides favorite pins and names, resource points, parking lots and gas pumps. For favorites you can also pick “Hide names only” or “Show as usual”. Other options include sketches, custom zones, add-on markers, animals and vehicles, and zombie dots.
[*] [b]What stays[/b]: home, your facing arrow and navigation stay visible. Clean mode only affects the mini-map. It leaves the world map and your layer settings alone and never deletes favorites or sketches. An empty list turns clean mode off.
[*] [b]When you rejoin or respawn[/b], the mini-map returns to normal and remembers your list. In split-screen, each player toggles the mode separately. The hotkey controls player one.
[/list]
=== 🧰 Facing arrows & floors
{{img:12-player-facing.jpg}}
[h3]Your facing[/h3]
[list]
[*] [b]Arrow[/b]: your position is a red arrow pointing where your character faces; in a vehicle it points where the vehicle's front points. Both maps have it, drawn on top of every layer, so home and vehicle icons no longer cover it.
[*] [b]View cone[/b]: a faint red cone in front of the arrow shows at a glance which way you face; it only shows direction, not the game's real field of view.
[*] [b]Toggles[/b]: in the "Players & navigation" category, unticking "Show which way I face (arrow)" brings back the vanilla red dot, and unticking "View cone (me and other players)" removes the cones; the size follows "Marker size (home, favorites, nav, search)".
[/list]
[h3]Other players' facing (MP only)[/h3]
[list]
[*] [b]Colors[/b]: teammates in your faction or safehouse are cyan, other players white, each with an arrow and a cone, one size smaller than yours.
[*] [b]The server decides who[/b]: the sandbox option "Other players' facing": Off, Faction & safehouse (default), or Everyone on the map.
[*] [b]No extra intel[/b]: it follows the vanilla map's rules (server option MapRemotePlayerVisibility); at 1 (the vanilla default, other players hidden on the map) nothing is drawn, so set it to 2–4 first.
[*] [b]Far-away players[/b]: the game sends only their position, not their facing, so they keep the vanilla red dot.
[*] [b]Turn it off yourself[/b]: untick "Show which way other players face"; it's greyed out when the server sets the option to Off.
[/list]
[h3]Floor marks[/h3]
{{img:13-floor-marks.jpg}}
[list]
[*] [b]Other players[/b]: players not on your floor are drawn differently; pick the look in "Floor mark style":
[list]
[*] BFH (default): their arrow is one size smaller, in its normal color when they're above you and darker when they're below.
[*] BF6: same size, with a small black triangle inside the arrow, pointing up when they're above you and down when they're below (easier to see with a larger "Marker size").
[/list]
[*] [b]Zombie dots[/b]: dots on other floors fade, in both styles.
[*] [b]Which floor[/b]: basements are negative and stairs count as the floor below; in split screen each map uses its own player.
[*] [b]Servers can turn it off[/b]: the sandbox option "Allow floor marks" is on by default; which floor someone is on is intel too, so PVP servers can turn it off, and then both settings are greyed out in the settings window. Single player always allows it.
[*] [b]Turn it off yourself[/b]: untick "Mark other floors (players and zombies)".
[/list]
=== 🧰 Icons & display
[h3]Zombies, animals and vehicles[/h3]
[list]
[*] [b]Zombie dots[/b] (off by default): live positions in loaded areas; color, size, opacity and cap adjustable; vanilla heatmap toggle ("Show zombie heatmap").
[*] [b]Animal icons[/b] (off by default): wild/livestock toggles and species filters; MOD Compatibility adds dogs, horses and more.
[*] [b]Vehicle icons[/b] (off by default): standard / heavy / performance / emergency filters.
[*] [b]Styles[/b]: animal and vehicle icons both have two icon styles and a colorblind-friendly palette.
[*] [b]Mini-map or world map[/b]: every layer category has a "Show on" row with "Mini-map" and "World map" buttons to choose where it is drawn; the category switch turns both on or off. Zombies, animals and vehicles are off on the world map by default; style, colors and filters are shared with the mini-map.
[/list]
[h3]Street names, safehouses and chunk grid[/h3]
[list]
[*] [b]Street names[/b]: also on the corner mini-map (vanilla doesn't show them there; hidden when zoomed far out).
[*] [b]Safehouses[/b]: drawn on both the mini-map and the world map ("Show on" can keep just one); outline/icon/name toggles; yours in green, your faction's in cyan, others' in red.
[*] [b]Your own safehouses[/b]: always shown, however far away you are, regardless of the server's safehouse display distance; faction and other players' safehouses still follow it.
[*] [b]When zoomed out[/b]: other players' safehouses smaller than their icon on screen are drawn as an outline only, and ones down to a dot are skipped; yours are always shown in full.
[*] [b]Safehouse names[/b]: custom names add the owner's account in brackets (for safehouses managed by a safehouse mod, the real owner instead of the mod's service account; the "Own and faction" setting also judges factions by the real owner).
[*] [b]Safehouses split into pieces[/b]: when a safehouse mod builds one safehouse from several pieces (an L shape, say), it is drawn as one outline with a single name and icon.
[*] [b]Chunk grid[/b] (off by default, in "Base map & text"): alternating shading and grid lines mark each chunk (the 8x8-tile save unit); your chunk gets an amber frame with its number and coordinate range, and every cell is numbered when the mini-map is zoomed in. The text can be turned off separately and hides itself when zoomed out too far.
[/list]
[h3]Sizes and display distance[/h3]
[list]
[*] [b]Icon sizes[/b]: size sliders for resource points, zombies, animals, vehicles, safehouses and custom zones.
[*] [b]Marker size (home, favorites, nav, search)[/b]: home and favorites, the navigation flag and trip stops, search result pins, and other mods' markers that have no layer yet.
[*] [b]Map text size[/b] (50–300%): all text and legends this mod draws on the maps. Street names, place names and player names are drawn by the game and don't scale.
[*] [b]Find them all[/b]: search "size" in the settings window.
[*] [b]Display distance[/b]: the zombie, animal, vehicle, resource point and safehouse categories each have one, shown as "your value / server cap"; the lower applies, 0 = no limit.
[/list]
[h3]Remote Symbols (MP only)[/h3]
[list]
[*] [b]Hide[/b]: the "Remote Symbols" category hides every map symbol other players share with you, or only certain authors (the same list as "Hide Author's Symbols" in the vanilla Sharing panel, stored on the server).
[*] [b]Hide an author from the mini-map[/b]: click the pin, choose "Sharing" and click another player's marking. Check the name and click "Apply". This hides that player's markings on both of your maps without deleting them. Click "Undo" right away or reselect the author in "Remote Symbols" later.
[*] [b]Crowded markings[/b]: when at least 3 markings from the same other player fall within 24 pixels of the first, the mini-map shows one and a count. Zoom in until they separate or open the pin tools to see each one. Your own markings and the world map stay unchanged.
[*] [b]Right-click[/b]: right-click someone's symbol on the world map → "Hide X's map symbols".
[*] [b]Only faction and safehouse members' symbols[/b]: keeps only shares from your faction and safehouse.
[*] [b]Show all[/b]: brings everything back.
[*] [b]Many authors[/b]: with more than 20 authors, "Manage authors..." opens a searchable list.
[*] [b]Share new symbols[/b]: set "Share new symbols with" to "Everyone" or "Faction and safehouse", and symbols and notes you place on the world map afterwards are shared as soon as you place them (default "Private", same as vanilla).
[/list]
=== 🧰 NPC colors among zombie dots
{{img:17-npc-dots.jpg}}
[list]
[*] [b]What it does[/b]: with zombie dots on and an NPC mod such as Bandits or Project A-Life, NPCs are drawn in their own color on top of the zombie dots on both maps, one color per NPC mod (sky blue, green, magenta and white by default).
[*] [b]Needs the compatibility pack[/b]: to recognize NPCs, also enable [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3765182411]MOD Compatibility[/url] (the version with NPC support); with this mod alone, NPCs still show as ordinary zombie dots.
[*] [b]No extra range[/b]: display distance, cap, scan interval and other-floor fading are the same as zombie dots.
[*] [b]Settings[/b]: the "Zombies" category (also on the ESC MOD page): the master switch "Color NPCs separately" (on by default) and one color drop-down per NPC mod; the category lists which NPC mods are recognized.
[*] [b]Server[/b]: the sandbox option "Allow NPC dot colors" turns it off (on by default); NPCs then show as plain zombie dots. Admins with tactical view on are not limited. Changes apply live.
[/list]
=== ⚙️ Map Display Settings (gear)
{{img:02-settings-addons.jpg}}
[list]
[*] [b]Open[/b]: the gear on the mini-map, or the white cat paw button in the world map (M) button row.
[*] [b]MiniMap button on the world map[/b]: the MiniMap button (colorful stacked-map icon, after a divider and a small "MiniMap" label) in the world map button row opens this mod's small panel in three groups: "Both maps" (map imagery), "World map layers" ("Map layers" hides or brings back everything this mod draws on the world map at once, plus a toggle per layer) and "Not affected by Map layers" (home and favorites, navigation route, custom roads, sketches; in multiplayer also faction-shared targets and "Only faction and safehouse members' symbols"). Items the server has turned off say why under their row; "Full settings..." at the bottom opens Map Display Settings. The panel scrolls when it is too tall. Nothing is added to the vanilla gear options.
[*] [b]Features the server turned off[/b]: when the server sandbox turns off a whole category, its row in the left list shows a lock, the page header says your settings are kept and take effect again when the server turns it back on, and every option in it is disabled; when only some options are off, the reason is written under that row.
[*] [b]Saving[/b]: changes apply and save instantly; no need to press ESC.
[/list]
[h3]Categories[/h3]
[list]
[*] [b]Four groups[/b] in the side list:
[list]
[*] Map layers: Base map & text, Players & navigation, Remote Symbols (MP only), Custom roads, Sketches, Resource points, Parking lot, Gas pumps, Zombies, Animals, Vehicles, Safehouses
[*] Window & controls: Mini-map window, Clean mode, Performance notes
[*] Add-ons
[*] Admin: only when the server allows Tactical view and you have the permission
[/list]
[*] [b]Side list[/b]: each category has an icon; categories with a master switch toggle right in the list.
[*] [b]Search box[/b]: finds settings across categories.
[*] [b]Add-on categories[/b]: Custom zones (Zones), Mod maps (MOD Maps) and series mods such as Vehicle Manager, Economy and AutoDrive each get one category, in a fixed order; an add-on shows its category once it is updated.
[*] [b]MOD map outlines[/b] (needs the MOD Maps pack): the "Mod maps" category has two switches, "Show MOD map outlines on the mini-map" and "Show MOD map outlines on the world map", both on by default; the world map one is also in the world map's MiniMap panel. Outlines are white by default, with adjustable color and opacity; the map name sits just outside the top corner of the area. When the server turns off the sandbox option "Allow MOD map outlines", both switches are greyed out.
[*] [b]Add-on map markers[/b]: can come in layers, each with its own on/off, "Show on" (mini-map / world map), size and separate mini-map / world-map name toggles.
[*] [b]Performance notes[/b]: the cost of each layer and what to do about it.
[/list]
[h3]Previews, filters and reset[/h3]
[list]
[*] [b]Live previews[/b]: at the top of the zombie, animal, vehicle, resource point, safehouse, players & navigation, custom roads and custom zone categories; they show size, color, opacity, style and name changes the way the map draws them, even with nothing nearby.
[*] [b]Filter chips[/b]: resource point categories, animal species and vehicle categories are clickable chips, with icons colored as on the map.
[*] [b]Resource points category[/b]: four sections, "Marking method", "Categories", "Visited and cleared" and "Size & distance"; the top says which maps it is currently shown on; the 20 categories are grouped into Supplies, Medical & arms, Tools & materials and Other, with how many are on and "Select all" / "Select none".
[*] [b]Tooltips[/b]: every toggle has the same help text as the ESC page (hover it).
[*] [b]Reset this category[/b]: restores this mod's defaults only; vanilla map-engine options stay.
[*] [b]Reset to default size[/b]: in "Mini-map window", clears edge-drag resizing.
[/list]
[h3]Controls and layout[/h3]
[list]
[*] [b]Gamepad[/b]: open it from the mini-map gear, then the D-pad moves between search, categories and settings, A toggles, B closes back to the mini-map. On the world map, A opens the same menu as a right-click, for the spot under the crosshair in the middle of the screen.
[*] [b]Keyboard[/b]: Tab and arrow keys; arrows don't move your character while a setting has focus.
[*] [b]Position[/b]: opened from the mini-map it lines up with it (opening downward when the mini-map is in the top half) and stays clear of the hotbar, scrolling when space is short.
[*] [b]Large screens[/b] (900 px tall or more, game font not enlarged): bigger text.
[*] [b]Narrow screens[/b] (e.g. split screen): when two columns don't fit it shows one page at a time with "Back to categories".
[/list]
[h3]ESC → Options → MOD[/h3]
[list]
[*] The mini-map page follows the same categories with titles (Base map & text, Players & navigation, Custom roads, Resource points, Zombies, Animals, Vehicles, Safehouses, Mini-map window, Advanced).
[*] It holds every setting; both stay in sync.
[/list]
=== ⚙️ Server settings (sandbox)
{{img:06-admin-sandbox-pages.jpg}}
[list]
[*] [b]Pages[/b]: "Minidoracat Mini-map - General", "Zombies, Animals & Vehicles", "Resource Points & Custom Zones", "Safehouses" and "Export".
[*] [b]Options[/b]:
[list]
[*] disable zombie dots, heatmap, animal and vehicle icons
[*] cap display distances
[*] four livestock-visibility levels
[*] safehouse display scope
[*] faction sharing toggle
[*] sharing toggles for custom roads, cleared places and sketches ("General" page)
[*] NPC dot colors toggle ("Zombies, Animals & Vehicles" page)
[*] who can see other players' facing, and whether floor marks are allowed ("General" page)
[*] MOD map outlines toggle ("Resource Points & Custom Zones" page; needs the map pack)
[/list]
[*] [b]Live[/b]: changes apply live.
[*] [b]Display distance[/b]: players can only set their own display distance stricter than the server, not looser.
[*] [b]Data[/b]: this mod only draws data the client already receives; it gives no extra intel.
[*] [b]Custom server zones[/b]: [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3768276209]Zones[/url] (zones.json), with its own display distance.
[/list]
[h3]Scan intervals[/h3]
[list]
[*] [b]Where[/b]: "Zombie dot scan interval" and "Vehicle and animal icon scan interval" (seconds) on the "Minidoracat Mini-map - Zombies, Animals & Vehicles" page.
[*] [b]0 (default)[/b]: real time.
[*] [b]N[/b]: refresh only every N seconds, scanned around the player, so panning or zooming leaves no gaps.
[*] [b]Admins[/b]: admins in Tactical view always see real time.
[*] [b]Server load[/b]: scanning runs on each client, so server load is unchanged.
[/list]
[h3]Who can share in multiplayer[/h3]
Sharing custom roads, faction targets, cleared places and sketches identifies both author and receivers by their login name on the server; the server picks the receivers each time from the current faction and safehouse lists.
[list]
[*] [b]Split-screen[/b]: players 2-4 can't share and don't receive shares. Their names are filled in by the client and they share the main player's connection, so the server can't verify them.
[*] [b]No SteamID binding[/b]: this mod doesn't bind login names to SteamIDs, on Steam and no-Steam servers alike; a modified client that changes its name on respawn can send and receive shares as a player who is offline.
[*] [b]As trustworthy as vanilla[/b]: vanilla factions and safehouses also go by name only, and an impostor can pose as the faction leader to change the member list; sharing can only be as trustworthy as those lists.
[*] [b]Co-op servers started with "Host" in game[/b]: the login name is the Steam display name, different players may share a name, and shares go to everyone with that name.
[*] [b]Turning it off[/b]: servers can set AllowCoop=false to block split-screen joining; turn off any sharing you don't want with the sandbox options "Allow faction target sharing", "Allow custom road sharing", "Allow sharing cleared places" and "Allow sketch sharing".
[/list]
=== ⚙️ For map authors
[h3]Imagery[/h3]
No Lua needed: render [b]minidoracat_minimap.pyramid.zip[/b] into your mod's [b]media/minimap/[/b]; it mounts automatically.
[h3]Roads[/h3]
Usually no MiniMap-specific code is needed; just ship a correct native streets.xml:
[list]
[*] [b]Path[/b]: media/maps/<map folder>/streets.xml in your mod's active common or version folder (the real map folder the world loads, not the Workshop title).
[*] [b]Format[/b]: the current game version's street format; every polyline needs at least two valid points and a valid width.
[*] [b]Drawing[/b]: draw polylines along the road centre, with coordinates, width, bends and junctions matching the real road; don't cut across grass, buildings or the inside of bends.
[*] [b]Connections[/b]: check that junctions and map seams connect; missing segments or breaks cause detours or no route.
[*] [b]No substitutes[/b]: map images and worldmap.xml don't replace streets.xml.
[*] [b]Restart after edits[/b]: restart the game after changing road files; navigation doesn't hot-reload.
[/list]
MiniMap doesn't detect the real road surface to correct coordinates; it only has built-in fixes for a few vanilla roads.
=== ⚠️ Mod maps & road data
[b]Street names, street search and navigation only work on maps whose author provides road data; having map images doesn't mean navigation or AutoDrive works.[/b]
[list]
[*] [b]Source[/b]: street names on the map, street search, navigation and the AutoDrive road network all come from the native streets.xml the map author ships in the mod.
[*] [b]Without it[/b]: the image still shows, but that area has no street names, search or navigation — it's not a missing translation in the map pack.
[*] [b]Fill the gaps yourself[/b]: where there is no road data, draw or record a custom road and navigation will use it (see "Custom roads").
[*] [b]Huge maps[/b]: standalone large worlds like Real USA also support navigation (the road network builds in the background after you enter, so give it a moment). Some of their areas aren't connected to the main road network; routes there show a straight-line guide until you draw a custom road to connect them.
[*] [b]Accuracy[/b]: road coordinates, widths, bends and junctions must match the real surface; gaps, breaks or offsets can mean no route, detours or going off-road.
[*] [b]Overlapping maps[/b]: roads follow map priority (in MP, the server Map= order); streets in lower-priority areas can drop out, so neither original nor translated names are found.
[*] [b]Which maps have road data[/b]: which maps have author road data and which had roads added by the map pack: [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3817840392]MOD Maps supported map list[/url].
[/list]
=== ❓ FAQ
[h3]The mod won't load / a dependency is missing?[/h3]
[list]
[*] Subscribe to and enable [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3789836701]Minidoracat UI Library[/url], then restart the game.
[/list]
[h3]No mini-map in the bottom right?[/h3]
[list]
[*] B42's sandbox option "Allow Mini-Map" is off by default, so vanilla shows no mini-map. Press [b]/[/b] or click the Minimap button in the family toolbar (right edge of the screen) to open it; drag it where you want, and next time you load the game it opens there by itself (if you closed it before leaving, it stays closed). On servers that also turn off "Allow World Map" it won't open by itself; press [b]/[/b] when you want it.
[*] Nothing happens: the mod is probably not enabled in this save. The main menu's mod list doesn't change saves you already made: on LOAD, select the save → MORE... → Choose Mods..., then enable Minidoracat UI Library and this mod.
[*] [b]TwisTonFire - Minimap[/b] is enabled: it replaces the game's mini-map and conflicts with this mod, so this mod's mini-map can't open. You can only use one of the two; disable it to use this mini-map.
[/list]
[h3]The gear only says "The settings window needs a newer Minidoracat UI Framework"?[/h3]
[list]
[*] Your Minidoracat UI Library is outdated. Update it and restart.
[*] Until then every setting is in ESC → Options → MOD and the mini-map works as usual.
[/list]
[h3]No street names or navigation in a mod map area?[/h3]
[list]
[*] Usually the map's author didn't include road data, or a higher-priority map covers that area.
[*] You can draw a custom road or record one while driving, and navigation will use it (see "Custom roads").
[*] See "Mod maps & road data" and the MOD Maps supported map list.
[/list]
[h3]Can't see teammates' arrows in multiplayer?[/h3]
[list]
[*] With the vanilla server option MapRemotePlayerVisibility at 1 (the vanilla default, other players hidden on the map) nothing is drawn; set it to 2–4.
[*] The sandbox option "Other players' facing" must not be Off; by default only teammates in your faction or safehouse are drawn.
[*] They must be nearby: for far-away players the game sends only a position, so they keep the vanilla red dot.
[/list]
[h3]The mini-map turns into black-and-white blocks when zoomed in?[/h3]
[list]
[*] "Show zombie heatmap" is on: it's the vanilla engine's zombie population heatmap. Whiter blocks mean more zombies there; areas without zombies get a translucent black layer.
[*] When the mini-map is zoomed far out or shows areas outside the map, the heatmap is skipped to avoid a game crash, so it looks like it only appears when you zoom in.
[*] If you don't need it, untick "Show zombie heatmap" in the "Zombies" category of Map Display Settings.
[/list]
[h3]Will it lower my FPS?[/h3]
[list]
[*] [b]Barely at normal zoom[/b]: in September 2026 on B42.21.0 we ran an A/B test with the game's built-in GameProfiler (3 runs each). With the mini-map open and resource points plus zombie/animal/vehicle icons all on, each frame took only about 0.4 ms more on average than with no mod and no mini-map (about 2% of a frame at 60 fps), and FPS stayed at the same level as without the mod (test machine: Ryzen 9 9950X3D; the default settings turn on fewer icons, so the cost is lower).
[*] [b]Far zoom-out costs more[/b]: with a whole city or even the whole map on screen and resource points on, every redraw handles over a thousand resource points. The 2026-09-30 update cut the cost at maximum zoom-out to about 40% of what it was, but it's still heavier than normal zoom.
[*] [b]Higher FPS to begin with[/b]: the same few extra milliseconds look like a bigger drop.
[/list]
[h3]What if it lags?[/h3]
[list]
[*] Stay at normal zoom most of the time and zoom out only when you need to see far.
[*] "Map Display Settings → Performance notes" lists each layer's cost: turn on only the POI categories you need, and lower the zombie dot cap or turn the dots off first.
[*] Keep the game's "UI Offscreen Rendering" setting on (on by default); turned off, the UI redraws every frame, and so does the mini-map.
[*] Lower the game's "UI Rendering FPS" (default 60, e.g. to 30): the mini-map redraws fewer times per second, at the cost of less smooth UI updates.
[*] Don't launch with -debug for normal play: Lua runs slower in debug mode, and the mini-map measured about 15–30% more time.
[/list]
=== 💬 Reporting issues
[list]
[*] [b]General[/b]: [url=https://github.com/Minidoracat/MinidoracatMiniMapFor42/issues]GitHub Issues[/url]. Include
[list]
[*] game / mod versions
[*] SP or MP
[*] steps to reproduce
[*] relevant log excerpts (remove credentials and private server info before sharing)
[/list]
[*] [b]Road / route problems[/b] (off-road lines, missing roads, detours): [url=https://github.com/Minidoracat/MinidoracatAutoDriveFor42/issues/new?template=road-data.yml]road / route data report form[/url]. Attach
[list]
[*] [b]a screenshot with the route and coordinates + the coordinates as text[/b] (right-click the spot → "Copy coordinates")
[*] a short description of what's wrong
[*] optionally: start and end points, direction, map mod and its version
[*] [b]No Telemetry needed.[/b]
[/list]
[*] [b][url=https://discord.gg/Gur2V67]Discord[/url][/b]
[/list]
