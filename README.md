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

- **Guild-Shared KoS & Watch Lists**: Maintain separate **Kill on Sight** (enemy faction) and **Watch List** (any faction) rosters scoped per realm and guild.
- **Open-World Only Live Tracking**: Live detection, alerts, tooltips, Recent Sightings, and kill tracking operate strictly in the open world — automatically pausing in battlegrounds, arenas, dungeons, and raids while UI management and background guild sync continue to work. Detection uses safe nameplate, target, mouseover, party/raid target, and tooltip scanning (zero combat-log `CLEU` dependency) for full WoW Forever 16001 compatibility.
- **Full Two-Part Name Support**: Handles `Firstname Lastname` names cleanly across slash commands, tooltips, live detection, click-to-target macros, and guild sync.
- **Tooltip Tagging**: Hovering over listed players displays `Kill on Sight:` (red) or `Watched:` (dark yellow) along with the reason and class-colored guild member who added them.
- **KoS Detection Alerts & Rate Limiting**:
  - KoS detections display a non-blocking alert banner and optional sound (default ON), strictly limited to **once per 5 minutes per player** and **once per 1 minute overall**.
  - Watched players never trigger UI alert banners or Recent Sightings; an optional subtle watch sound can be enabled in Settings (default OFF).
- **Recent Sightings Window (Optional)**: Off by default. When enabled, shows nearby KoS players for 30 seconds with click-to-target buttons safe under combat lockdown.
- **Guild Kill Announcements**: When guild members directly kill a listed KoS target, kills are broadcast silently over addon channels, grouped for up to 5 guildmates, throttled to at most once every 5 seconds per victim, and printed cleanly to your chat frame.
- **Expandable KoS Kill History**: Click any Kill on Sight row to expand its recorded guild kill log (storing up to the latest 25 kills alongside the total guild kill count), showing timestamps, class-colored killers, and zone — persisted across sessions and synced across the guild.
- **Classic Native UI & Minimap Button**: Click the circular minimap button (left-click to toggle, right-click for Settings, drag to reposition) to search, add, edit, remove, and configure options.

## Slash Commands

| Command | Description |
| --- | --- |
| `/gkos` | Toggle the GuildKoS window |
| `/gkos help` | Print available commands in chat |
| `/gkos add` | Add your current **enemy faction** player target to Kill on Sight |
| `/gkos add <Firstname Lastname>` | Add a player by name to Kill on Sight (no faction check required) |
| `/gkos watch` | Add your current player target (**any faction**) to the Watch List |
| `/gkos watch <Firstname Lastname>` | Add a player by name to the Watch List |

## Permissions

- **Adding**: Any guild member can add entries to the Kill on Sight or Watch List.
- **Editing & Removing**: Only the **original guild member who added the entry** or a **Guild Master / Officer** can edit or remove it. Permissions are enforced in both the UI and incoming guild sync updates.

## Guild Sync

- All synchronization, kill broadcasts, and kill history sync run exclusively over hidden WoW guild addon messages (`C_ChatInfo.SendAddonMessage` with prefix `GKOS1` on the `"GUILD"` channel) — GuildKoS never posts to visible guild chat.
- Sync automatically runs shortly after entering the world (two-way catch-up: if a newly logged-in guildmate advertises newer timestamps or entries, behind guildmates automatically request and pull those updates too), uses jittered offers (`SR`/`SO`) to prevent guild-wide sync storms, throttles outbound messages, and retains deleted tombstones for 30 days so removed entries stay removed.
- You can manually trigger a refresh anytime via **Settings → Force Guild Sync**.
