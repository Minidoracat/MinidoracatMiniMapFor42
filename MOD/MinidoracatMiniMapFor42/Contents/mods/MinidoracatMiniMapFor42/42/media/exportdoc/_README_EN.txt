Minidoracat MiniMap - export directory (format v1)

Paths are relative to the active server or single-player cache (Zomboid unless set with -cachedir):
42.22.2  Lua/MinidoracatMiniMap/
42.23    mod_storage/minidoracatminimapfor42/MinidoracatMiniMap/
_README_CH.txt, _README_EN.txt and _README_JP.txt are created only if missing. Your notes are preserved.

  poi_blocks.json           Resource points for the current world and enabled maps, written at startup.
  players_SAVENAME.json     Updated every N seconds (default 5) if player export is enabled in Sandbox.
  chunk_resets_SAVENAME.txt Written here by the external reset tool to notify the server of reset chunks.

SAVENAME comes from the server name or SP save folder. Special characters are replaced and the name is
limited to 48 code units. If only underscores remain, use players.json and chunk_resets.txt.
Check the original save name in the players file. A filename alone does not identify a world.
Zones writes its own file. Do not derive its location from the MiniMap directory:
42.22.2  Lua/MinidoracatMiniMapZones/zones.json
42.23    mod_storage/minidoracatminimapzonesfor42/MinidoracatMiniMapZones/zones.json

Before switching or rolling back, stop both the server and the tool. Back up both roots and reconcile
history and pending resets per file. Do not dual-write or simply delete the new files. Before a reset,
check the active paths, world, map set, successful export on this boot and timestamps. Matching versions
alone do not prove matching coordinates. An unreadable, invalid or wrong-world players file stops export
for this session. Back up and repair it before restarting.
Unconfirmed map priority produces an empty POI list. Stop resets, fix map loading and restart.
Restrict access to the .json.bak.txt copy too. If the primary is broken or missing, stop the server and
tool, then check the world, timestamp and offline settings before restoring it manually. Never use a
backup to decide who is online.

== Fields of poi_blocks.json ==

One entry per line, with leading separators. The root count covers only the root categories. Optional
maps entries are in map priority order; each has mapMod, mapDir, count and categories. Check each count.

  v            Format version, currently 1. Abort on anything else.
  modversion   Mod version installed when the file was written ("unknown" when
               unavailable). Before destructive operations, compare against the
               mod version actually installed on the server (modversion= in
               mod.info); a mismatch means the file is stale (a previous write
               failed and left the old file behind) - abort.
  count        Total number of entries across all categories. If the actual
               entry count differs, the file is incomplete - abort.
  categories   Category -> entry array. Category keys are internal identifiers
               (lowercase letters only, e.g. gas, grocery, industry... 20
               categories in total).

  Fields of each entry:
    b   [x, y, w, h]: whole-building bounding box. World square coordinates,
        x/y top-left corner, w/h size, covering tiles [x, x+w-1]. This is the
        chunk-deletion basis for whole-building resets; chunk conversion =
        floor(tile/8) (B42 chunk = 8x8 tiles, save file map/<cx>/<cy>.bin).
        The contract allows b to be absent (test-fixture scenario; official
        baked data always has b) - do not model b as a required field.
    r   [[x, y, w, h], ...]: rectangles of the dominant-category rooms, sorted
        by area descending (the first one anchors the map icon).
    u   Optional (main mod 42.20.3-0.17.0+): "u":1 = basement entry (B42
        basements; the dominant floor of the category rooms is below ground).
        Only basement entries carry this field; ground entries omit it (there
        is no "u":0). Additive extension: tools should just ignore unknown
        keys. Chunk files do not separate floors, so u never changes which
        chunks a reset touches.

== Fields of players_SAVENAME.json ==

The first line is metadata, then one line per player, then a final ]} terminator.

  v                 Format version, currently 1.
  modversion        Mod version installed when the file was written.
  save              Save name. Must equal the save folder you are about to touch.
  ts                Write time (real-time epoch milliseconds). Freshness comes from this.
  interval          Export period in effect at write time (seconds, 1-300).
  offlineAuthority  Always "observed-subset". Any other value means the semantics
                    changed - abort.
  offlineIncluded   Whether the sandbox asked for offline entries. false means there
                    are none in the file; it does NOT mean there are no offline
                    characters.
  offlineSince      Start of observed history in epoch ms. Earlier logouts are not covered.
                    It persists across restarts, but starts anew for a missing file, a previous
                    file with offline export disabled, or when export resumes after a gap.
  offlineTruncated  Whether the offline list ever had its oldest entries dropped due
                    to the entry cap (2000).
  online            Number of entries with online:true.
  count             Total number of entries in players.
  players           Array of entries:
                      name    Account username. Use this to kick.
                      idx     Split-screen slot (0-3).
                      steamId Steam64 as a 17-digit string. Empty when unavailable:
                              a non-Steam server, or that player's client has not
                              reported yet. See "About steamId" below for how far
                              you may trust it.
                      online  Whether the player is online at this moment.
                      x, y    World position in whole tiles. Save chunk = floor(x/8).
                      z       Floor; basements are negative.
                      seen    When this position was observed (epoch ms).

  The unique key is (name, idx), not name: one account can have several characters
  in different places via local split screen. De-duplicating by name alone silently
  discards a real player's position.

== The one thing that matters most: the two kinds of entries differ ==

  online:true entries are complete.
    They come from the engine's authoritative online list, covering every
    split-screen slot of every connection.
    You may conclude: "no online player is standing on this land right now".
    If any online player's name cannot be written losslessly, or a duplicate
    (name, idx) shows up, the mod skips the whole round and writes nothing, so the
    file goes stale and your freshness check stops you. It never quietly omits a
    player.

  online:false entries are only the subset this mod observed, and are never complete.
    At least four groups are missing: characters who logged out before the mod
    started recording, everyone (when the sandbox disables offline entries), entries
    dropped by the cap, and players who moved and logged out after the last
    observation.
    You may conclude: "someone listed IS standing on this land" (positive evidence).
    You may never conclude: "nothing is listed here, therefore no offline character
    is here".

  To prove that a piece of land holds no character at all, the only authoritative
  source is the save's players.db (networkPlayers table; the engine stores the
  current position when a player disconnects). That is SQLite and the game's Lua
  cannot read it - only an external tool while the server is stopped. The files in
  this folder are live information for a running server (who is where, who to kick),
  not a complete post-shutdown census.

== About steamId (client-reported, consistency-checked) ==

This field is not computed by the server. The player's client reports it and the
server keeps it only after a consistency check. The reason is that the engine gives
the server no way to obtain an exact Steam64: the server only sees the Java long
after conversion to a Lua float, and at Steam64 magnitude (~7.66e16) the float step
is 16, so the last digit or two are silently rounded away. Every engine function
that stringifies a SteamID is client-side only.

The server applies two checks: format (17 digits, not below the start of Steam's
individual-account range), and a comparison of the reported value against the
server's own float. Arbitrary values are rejected, but a single float corresponds to
roughly 15-16 adjacent Steam64 values, and most of those are real accounts too, so a
malicious client can still pick one of them and pass the check.

So: use it for human-readable cross-referencing, audit logs, or tracking players
across renames. Do NOT use it for authorization, bans, or ownership decisions. If you
need an authoritative value, read the networkPlayers table in the save's players.db
after the server has stopped - the steamid column there is written by the server.

== If you are writing an external tool, do these ==

  1. Parse the whole file strictly. On any parse error, treat the file as absent and
     abort destructive work - the outer object only closes at EOF, so a truncated
     file can never pass strict parsing. Do not stream it line by line.
  2. players length must equal count, and the number of online:true entries must
     equal online. De-duplicate by (name, idx); if a duplicate appears, abort the
     whole document instead of silently de-duplicating.
  3. Freshness, fail-closed: if now - ts exceeds a few times interval (3x is a good
     default), the export has stopped (sandbox off, mod removed, server down, or the
     mod refused to write), and online only reflects the server's last moment. Also
     abort when ts is in the future beyond a small clock skew (~60s), otherwise a
     future timestamp makes a stale file look fresh forever. interval outside 1-300
     means the file is untrustworthy.
  4. save must equal the save folder you are operating on, and offlineAuthority must
     be "observed-subset".
  5. The offline list cannot prove absence (see above). A very recent offlineSince,
     or offlineTruncated being true, means the offline history is even less
     complete - be more conservative with destructive work.
  6. Tolerate the file being absent (the feature is off by default, or the first
     period has not elapsed yet).

== Privacy ==

Enabling "Export player position file" writes player positions to disk. Turn it on
only when the server is actually paired with such a tool; ordinary servers do not
need it.
