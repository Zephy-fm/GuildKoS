# GuildKoS

A lightweight, standalone guild-shared **Kill on Sight (KoS)** and **Watch List** addon built for **World of Warcraft Forever** (`Interface: 16001`) with full support for two-part character names (`Firstname Lastname`) and zero external libraries.

## Installation

### Via CurseForge (Recommended)
Install **Guild Kill On Sight List (GuildKoS)** directly from CurseForge or the CurseForge app.

### Manual Installation
1. Download the latest release zip (or clone this repo into a folder named `GuildKoS`) and place it in your World of Warcraft Forever AddOns directory:
   ```
   <WoW Forever>/Interface/AddOns/GuildKoS
   ```
2. Verify that `GuildKoS.toc` sits directly inside `Interface/AddOns/GuildKoS/GuildKoS.toc`.
3. Restart the client (or run `/reload`) and enable **GuildKoS** on the AddOns list.

## Features

- **Guild-Shared KoS & Watch Lists**: Maintain separate **Kill on Sight** (enemy faction) and **Watch List** (any faction) rosters scoped per realm and guild, with Alliance/Horde faction banner icons (auto-detected and synced across the guild), quick search, and list sorting (**Newest**, **Name**, **Kills**).
- **Open-World Live Tracking & Everywhere Group Alerts**: Live detection, alerts, tooltips, Recent Sightings, and kill tracking operate strictly in the open world — automatically pausing in battlegrounds, arenas, dungeons, and raids while UI management and background guild sync continue to work. Detection uses safe nameplate, target, mouseover, party/raid target, and tooltip scanning (zero combat-log `CLEU` dependency) for full WoW Forever 16001 compatibility.
- **Party/Raid Watch List Notifications (Runs Everywhere)**: Automatically prints a quiet chat notice when a party or raid member is on your guild Watch List — active in open world, dungeons, raids, and battlegrounds (default ON, toggleable in Settings).
- **Full Two-Part Name Support**: Handles `Firstname Lastname` names cleanly across slash commands, tooltips, live detection, click-to-target macros, and guild sync.
- **Tooltip Tagging**: Hovering over listed players displays `Kill on Sight:` (red) or `Watched:` (dark yellow) along with the reason and class-colored guild member who added them.
- **KoS & Watch Detection Alerts, Sounds & Sanctuary Mute**:
  - **KoS alerts** display a red non-blocking alert banner and optional sound (default ON), strictly rate-limited to **once per 5 minutes per player** and **once per 1 minute overall**.
  - **Watch List detection alerts** (default OFF) can optionally display an amber alert banner and/or sound, with a sub-option to include same-faction Watch List players.
  - **Sanctuary / Neutral City Mute**: Independently mute KoS or Watch List alerts in sanctuaries and neutral hubs (Gadgetzan, Booty Bay, Everlook, Ratchet, Shattrath, Dalaran, etc.).
  - **Custom Sound & Channel Selectors**: Pick separate alert sounds and audio channels (`Master`, `SFX`, `Dialog`, `Ambience`) for KoS and Watch List alerts from curated built-in Blizzard sounds with inline preview buttons — plus automatic optional `LibSharedMedia-3.0` sound support when installed (zero required dependencies).
- **Recent Sightings Window (Optional)**: Off by default. Shows nearby KoS players (and optionally Watch List players, with an optional same-faction sub-toggle) with Alliance/Horde faction banner icons for 30 seconds with combat-safe click-to-target buttons, an **on-frame Lock Position toggle**, optional **auto-hide when empty** (combat-safe), and `/gkos reset` to restore its default position.
- **Guild Kill Announcements**: When guild members directly kill a listed KoS target, kills are broadcast silently over addon channels, grouped for up to 5 guildmates, throttled to at most once every 5 seconds per victim, and printed cleanly to your chat frame.
- **Expandable KoS Kill History**: Click any Kill on Sight row to expand its recorded guild kill log (storing up to the latest 25 kills alongside the total guild kill count), showing timestamps, class-colored killers, and zone — persisted across sessions and synced across the guild.
- **Recently Seen (Last 50 Open-World Enemies)**: Automatically tracks the last 50 enemy-faction players you encounter in the open world (stored locally per realm and faction), showing faction banner icons, level, guild, zone, relative time, live personal **W/L** stats, search, sorting, and one-click `+ KoS` / `+ Watch` promotion.
- **Kill Stats & Automatic KoS Carryover**: Persistent local open-world PvP W/L ledger per realm and faction tracking personal kills and multi-attacker deaths (up to 5 attackers per death, with accurate unique death totals) — with an expandable 4-column encounter drawer (`Result | Scale | Details | When`) featuring 3-tier scale badges (**Green** `1v1`, **Blue** party `2–5`, **Orange** `RAID` `5+`). Promoting any player with recorded Kill Stats wins to **Kill on Sight** automatically carries over their personal kill records (crediting you and any guildmate allies) into the shared guild KoS kill history and syncs them to the guild.
- **Resizable Fluid Stretch UI & Minimap Button**: Drag the bottom-right resize grip to resize the main window smoothly (with saved dimensions and responsive layout reflow). Click the circular minimap button (left-click to toggle, right-click for Settings, drag to reposition) to search, sort, add, edit, remove, and configure options.

## Slash Commands

| Command | Description |
| --- | --- |
| `/gkos` | Toggle the GuildKoS window |
| `/gkos help` | Print available commands in chat |
| `/gkos add` | Add your current **enemy faction** player target to Kill on Sight |
| `/gkos add <Firstname Lastname>` | Add a player by name to Kill on Sight (no faction check required) |
| `/gkos watch` | Add your current player target (**any faction**) to the Watch List |
| `/gkos watch <Firstname Lastname>` | Add a player by name to the Watch List |
| `/gkos reset` | Reset Recent Sightings window position to default |

## Permissions

- **Adding**: Any guild member can add entries to the Kill on Sight or Watch List.
- **Editing & Removing**: Only the **original guild member who added the entry** or a **Guild Master / Officer** can edit or remove it. Permissions are enforced in both the UI and incoming guild sync updates.

## Guild Sync

- All synchronization, kill broadcasts, and kill history sync run exclusively over hidden WoW guild addon messages (`C_ChatInfo.SendAddonMessage` with prefix `GKOS1` on the `"GUILD"` channel) — GuildKoS never posts to visible guild chat.
- Sync automatically runs shortly after entering the world (two-way catch-up: if a newly logged-in guildmate advertises newer timestamps or entries, behind guildmates automatically request and pull those updates too), uses jittered offers (`SR`/`SO`) to prevent guild-wide sync storms, throttles outbound messages, and retains deleted tombstones for 30 days so removed entries stay removed.
- You can manually trigger a refresh anytime via **Settings → Force Guild Sync**.
