# Sound Space Plus (pixwet's fork)
> "Rhyt-Rhythmia"
>
> - Edward "BTMC" Ling, 2024

> [!CAUTION]
> CAPO Games and rhythia.com are not affiliated nor supported by us! We do, however, support any modification of our logos/content in the client source because of our [license](LICENSE.txt)!

This is a fork of [Rhythia/sound-space-plus](https://github.com/Rhythia/sound-space-plus) with online map downloads,
better replays and a few more settings. See the [changelog](CHANGELOG.md) for everything that's different. The official
game's discord is [here](https://discord.gg/rhythia).

# Table of contents

- [What's new](#new)
- [Downloading the game](#dl)
    - [Windows](#dl-win)
    - [Linux](#dl-penguin)
- [Moving from Rhythia Plus](#import)
- [Troubleshooting](#tr)
- [User folder location](#usr)
- [Updating the game](#upd)
- [Development](#dev)
    - [Building without the Godot editor](#dev-build)
    - [Making a release](#dev-release)

# What's new <a id="new"/>

- **Online maps:** search rhythia.com and the community server from the game, listen to the music, and download maps
  straight into the game.
- **`.rhm` and `.phxm` maps** from Rhythia Plus can be added like any other map.
- **Replays:** a list of all your attempts on a map, the replay of your best one, seeking with the progress bar, and the
  cursor mode, sensitivity and device each one was played with.
- **Map sorting** by plays, last played, best result, length and more.
- **Settings:** a live preview, Tablet Mode for drawing tablets, Highlight Next Note, Show Pauses and Show Misses, and a
  button to import everything from Rhythia Plus.

The [changelog](CHANGELOG.md) has the full list, and the [settings manual](docs/SettingsManual.md) explains the settings.

# Downloading and playing the game <a id="dl"/>

There's no point in cloning this repository to play: download the game from the
[releases](https://github.com/pixwet/sound-space-plus/releases/latest).

### For Windows users: <a id="dl-win"/>

- Download `windows.zip` from the [latest release](https://github.com/pixwet/sound-space-plus/releases/latest).
- Extract it to a folder of its own and run `SoundSpacePlus.exe`.

### For Linux users: <a id="dl-penguin"/>

- Download `linux.zip` from the [latest release](https://github.com/pixwet/sound-space-plus/releases/latest).
- Extract it to a folder of its own, for example with `mkdir SSP && unzip linux.zip -d SSP/`, and run
  `SoundSpacePlus.x86_64`.
- If it doesn't start, make it executable:
```bash
cd ~/DIRECTORY_OF_YOUR_SSP_FOLDER
chmod +x SoundSpacePlus.x86_64
```

Android and macOS builds aren't made for this fork.

# Moving from Rhythia Plus <a id="import"/>

Open the settings and press **Import from Rhythia** at the top. The game finds the user folder of Rhythia Plus (or of
Rhythia) by itself, or asks you to pick it. You can bring over everything, or only maps and replays:

- **Maps** that are already installed aren't added twice, so importing again only adds new ones.
- **Replays** show up in the attempts list with their dates. Personal bests aren't brought over.
- **Settings:** sensitivity, approach rate, spawn distance, FOV, parallax, cursor, volume, colors, meshes and Highlight
  Next Note. Your settings from before are saved as the `before_import` profile, so you can go back with Select Profile.

# Troubleshooting <a id="tr"/>

- [WINDOWS ONLY] If the game closes by itself, install [vc_redist](https://aka.ms/vs/17/release/vc_redist.x64.exe) and
  open the game again.
- If a drawing tablet moves the cursor too fast in one direction and too slow in the other, turn on **Tablet Mode** in
  the Gameplay settings (or Absolute Mode).
- If something goes wrong, the log is in the `logs` folder of the [user folder](#usr). Attach `godot.log` when you
  report a problem in the [issues](https://github.com/pixwet/sound-space-plus/issues).

# User folder location <a id="usr"/>

- Windows: `%appdata%\SoundSpacePlus`
- Linux: `~/.local/share/SoundSpacePlus`

You can also open it from the settings with the Open User Folder button. Your maps, replays, personal bests and settings are
there, so updating or reinstalling the game doesn't touch them.

# Updating your game <a id="upd"/>

The game checks this repository for a new release when it starts, and you can check by hand with **Check for Updates**
in the settings. Updating replaces `SoundSpacePlus.pck` next to the game and restarts it. To turn this off, use
**Disable Auto-Updater** in Replays & Misc.

To update by hand, download the [latest release](https://github.com/pixwet/sound-space-plus/releases/latest) and
replace the files in your game folder.

# Development <a id="dev"/>

After cloning the repository download the Discord Game SDK and put the following files into addons/discord_game_sdk:
- `discord_game_sdk.dll`
- `discord_game_sdk.dylib`
- `discord_game_sdk.so` (__rename to `libdiscord_game_sdk.so`__)

Don't forget to fetch the big files that are missing using
```sh
git lfs fetch --all
git lfs pull
```

The game uses Godot 3.6.

## Building without the Godot editor <a id="dev-build"/>

`tools/build_pck.py` takes the `SoundSpacePlus.pck` of the official `jun21-2026` release and puts the scripts and text
scenes that changed since that release into it. The game's engine runs plain `.gd` and `.tscn` files, so no editor is
needed.

```sh
python tools/build_pck.py <official SoundSpacePlus.pck> <new SoundSpacePlus.pck>
```

Put the new `.pck` next to the `.exe` or `.x86_64` of the official release. Two things can't be updated this way:

- new assets that Godot has to import, like images, sounds and translations;
- `project.godot`, except for `application/config/version` and `application/networking/github_repo`, which the script
  copies into the `.pck`.

## Making a release <a id="dev-release"/>

The auto-updater asks GitHub for the latest release of `application/networking/github_repo` in `project.godot`. If that
release's tag isn't the game's `application/config/version`, it offers the update, downloads the release's `windows.zip`
or `linux.zip` and takes `SoundSpacePlus.pck` from the root of it.

`tools/release.py` does the whole release:

```sh
python tools/release.py --dry-run   # only builds the zips into build/release/<tag>
python tools/release.py             # builds and publishes
```

1. It picks the tag from today's date, like `dec16-2026`. A second release on the same day gets `dec16-2026-a`, then
   `-b`.
2. It sets `config/version` in `project.godot` to that tag and commits it as `Release <tag>`.
3. It builds the `.pck` on top of the official `jun21-2026` release, whose files it downloads once into `build/official`
   and checks against their SHA-256, and makes `windows.zip` and `linux.zip`.
4. It pushes the branch and the tag to the git remote of `application/networking/github_repo`, creates the GitHub release
   with the commits since the last release as its notes, and uploads both zips.

It needs a clean working tree, a git remote for the repository and a GitHub token that can write to it: the
`GITHUB_TOKEN` or `GH_TOKEN` environment variable, `gh auth token`, or the credentials git already uses for github.com.
If it stops halfway, run it again on the same day and it finishes that release.

To make the zips by hand, use `tools/make_release.py <official SoundSpacePlus.pck> <windows folder> <linux folder>
<output folder>` and make a release whose tag is exactly `config/version`. The tag and the version have to match, or
every copy of the game, the new one included, keeps offering the update.
