# Changelog

Changes in this fork ([pixwet/sound-space-plus](https://github.com/pixwet/sound-space-plus)) on top of the official
Rhythia release `jun21-2026`.

## dec16-2026

### Maps
- **Online maps page.** Search and download maps from rhythia.com and the community server, separately or together on the
  "All" tab. Filters for difficulty and star rating, and the music can be played before downloading. Downloaded maps open on
  the Play page. Community maps have no star rating, so it's estimated locally. The search, filters, page and scroll
  position stay as they were after playing a map.
- **`.rhm` and `.phxm` maps** (Rhythia Plus) can be dropped onto the window or picked when adding a map. They're converted
  to `.sspm`.
- **Sorting maps** like in osu!: by difficulty, name, mapper, length, notes, date added, times played, last played or best
  result, normal or reversed. Favorites stay on top. Play counts start from the replays already saved.
- The "online" checkbox is gone from the map list filters: maps that aren't installed are found on the online maps page.
- Fixed reading `.sspm` maps without a custom data block, like the ones from rhythia.com.

### Replays
- **Best replay button** and a **list of all attempts** for each map, with grade, accuracy, misses, combo, pauses, speed
  and modifiers. Built from the saved replays, so older attempts show up too.
- **Seeking** in replays: click or drag the progress bar at the bottom, or use Left / Right to jump 5 seconds.
- Replays now record **what they were played with**: the cursor mode (relative, absolute or tablet mode), the sensitivity
  and the devices used (mouse, pen, controller, touch, VR). Shown in the attempts list and while watching. Older versions of
  the game still play these replays.
- **Open in explorer** and **Delete** buttons for each attempt. Deleted replays go to the trash.
- Replays of passed maps end where the recording ends, instead of when the music is over.

### Gameplay and settings
- **Tablet Mode** (Gameplay, under Absolute Mode) for drawing tablets that move the cursor wrong without Absolute Mode.
- **Highlight Next Note** with a color of your choice (Notes).
- **Show Pauses** and **Show Misses** (UI) to hide those counters.
- **Live preview** on the settings page: moving notes, the cursor, the HUD and the background with the current settings.
  It loads in the background, so the settings open right away.
- **Import from Rhythia** button at the top of the settings: brings over maps, replays and settings from Rhythia Plus or
  Rhythia. Your current settings are saved as the `before_import` profile first.
- Quitting before the first note no longer shows or saves an F with 0%.

### Updates and building
- The auto-updater looks for releases in this repository.
- `tools/build_pck.py` builds the game's `.pck` without the Godot editor, and `tools/make_release.py` makes the
  `windows.zip` and `linux.zip` of a release.
