# kindle_ui

Sets up KOReader on a jailbroken Kindle in one go: the look (Simple UI home
screen, fonts, icons, screensavers, plugins, reader defaults) and the hookup to
a self-hosted library, so books and manga are requested from the Kindle and
downloaded by the home server, then saved straight to the Kindle.

| On the Kindle | Talks to | Does |
|---|---|---|
| **Shelfmark** tab | Shelfmark | Search a book; when the server has it, the Kindle saves it to `.books` and offers to open it |
| **Suwayomi** tab (`kindle/plugins/manga.koplugin`) | Suwayomi-Server (+ Byparr) | Search manga across sources; when the server has the chapters, the Kindle saves them and offers to open the first |

Manga chapters are filed by series (`.books/Manga/<Series>/`); at the end of
one, **Delete & read next** gets the next chapter from Suwayomi and opens it.
The home screen's last page has **Clean up** (deletes finished books and
chapters from the Kindle; the servers keep their copies).

Older versions of this setup also used Grimmory (a **Catalog** tab and
progress sync). Running the installer removes those from the Kindle; any
other OPDS catalog or sync server you set up yourself stays.

## Requirements

- Kindle: jailbroken, KOReader installed and started once.
- PC: Windows PowerShell (`install.ps1`, bundled Lua), or bash with Lua 5.1+ or LuaJIT
  (`install.sh`, macOS/Linux/Git Bash).
- Server: Shelfmark, Suwayomi-Server with Byparr. An Unraid
  template for Suwayomi is in `server/unraid/`.

## Install

1. Close KOReader and connect the Kindle over USB.
2. Run `.\install.ps1` (or `./install.sh`). The first run copies files.
3. Eject, start KOReader once (let Simple UI finish), close it, reconnect.
4. Run the installer again. It asks for the **server addresses** (remembered
   in `servers.local`) and this Kindle's **logins** (Shelfmark, Suwayomi).
   Enter keeps what's already there.

**Kindles that connect over MTP** (2024 Paperwhite, Colorsoft and basic
Kindle; the Scribe) don't show up as a drive. `.\install.ps1` finds them
through Windows itself; on Linux, `./install.sh` finds them through `gio`
(GVfs, which file managers like GNOME Files use). The installer reads
what it needs from the Kindle, installs into a local copy, and sends what
changed as one archive (MTP is unreliable with thousands of small files).
KOReader unpacks it the next time it starts, so start KOReader after each
run. These Kindles stay usable while connected; close KOReader on the
Kindle before running the installer. If it isn't found, pass
its storage location: `./install.sh --drive 'mtp://…/Internal%20Storage'`
(`gio mount -li` lists the device). On a Mac, install libmtp
(`brew install libmtp`), quit Android File Transfer and OpenMTP, and run
`./install-mac-mtp.sh` instead of `./install.sh` (same options, same two runs).

Options: `-DryRun`, `-Drive G:`, `-Scale 0.9` (home screen size, 0.5 to 1.0;
0.85 by default, less on screens smaller than 6"), `-NoAutostart`,
`-SkipLogins` (no questions; uses `servers.local` and the Kindle's logins).
For FS Me instead of Inclusive Sans, put your eight licensed `FS Me-*.otf`
files in `kindle/fonts/fs_me/` and add `-UseFsMe` (PowerShell) or `--fs-me`
(bash) on both installer runs. That folder is git-ignored; the font files stay
local and are copied to the Kindle only when the option is used.
Settings files are backed up to `Backups/` before every change.

### Or install from the Kindle itself (no computer)

On a Kindle with the newer jailbreak (it has KPM: `;kpm` commands work in
the home screen search bar), with KOReader installed and Wi-Fi on:

1. Type each line into the home screen search bar and press Enter:
   `;kpm add-repo https://sam-rubinstein.github.io/kindle-koreader-ui-setup/kpm/manifest.json`,
   then `;kpm update`, then `;kpm install kindle_ui`.
2. Tap **kindle_ui** in the library. It downloads the newest version and sets
   everything up on its own: KOReader opens and closes once, then opens with
   the new home screen. Progress shows at the top of the screen.

Tap **kindle_ui** again any time to update. Nothing is asked: server
addresses and logins already on the Kindle are kept. On a new Kindle, enter
them in KOReader's menu: Search > Shelfmark > Server, and
Search > Suwayomi (manga) > Server. A log is kept in
`kindle_ui/install.log`; settings backups in `kindle_ui/app/Backups/`.

## Layout

- `install.ps1`, `install.sh`: the installers (same steps).
  `install-mac-mtp.sh` runs `install.sh` for MTP Kindles on a Mac.
  `tools/mtp_*.sh`: how `install.sh` reaches MTP Kindles.
- `recipes/`: settings merged into the Kindle's files by `tools/apply_settings.lua`.
- `kindle/plugins/`: bundled KOReader plugins, including Shelfmark and manga.
- `kindle/patches/`: KOReader user patches (MTP update unpacker, Simple UI
  actions, manga filing and next chapter, clean up, frontlight and warm light
  Min buttons, top swipe always opens quick settings…). The warm light row shows on Kindles that have
  one; the installer prints `Warm light: yes` for them.
  Swipe down from either top corner to open Quick Actions. Side swipes that
  start below the top menu area keep their assigned light controls.
- `kindle/fonts/`, `kindle/icons/`, `kindle/screensavers/`: UI assets.
- `kindle/autostart/`: optional KOReader start on boot.
- `kpm/kindle_ui/`: the KPM package for installing from the Kindle;
  `tools/on_kindle.sh` is what it runs. `tools/build_kpm_repo.sh` and
  `tools/make_release.sh` build the KPM repository (GitHub Pages) and the
  release zip (pushing a `v*` tag publishes it).
- `server/unraid/`: Suwayomi server template.
- `tools/`: settings helper, SSH helper, and bundled Windows Lua.
- `tests/`: installer tests on a fake Kindle folder. Run `tests/run.sh`.

## Not in the repo

`servers.local` (server addresses), `Backups/` (contain logins), and
`tools/kssh.local` (Kindle IP for `tools/kssh.sh`) are git-ignored. No
addresses or logins are stored in tracked files.

Third-party plugins, fonts and images keep their own licenses. The default UI
font is Inclusive Sans (SIL OFL); FS Me is available from local font files.
