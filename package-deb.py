#!/usr/bin/env python3
"""Build a rootless .deb for SUMusicWidget (3-column edition).

Installs three things:
  1. Airaw Control widget  -> /var/jb/Library/Airaw/Widgets/Controls/SUMusicWidget.bundle/
  2. Settings panel bundle -> /var/jb/Library/PreferenceBundles/SUMusicWidgetPrefs.bundle/
  3. Settings entry        -> /var/jb/Library/PreferenceLoader/Preferences/SUMusicWidgetPrefs.plist
"""
import os, tarfile, time, gzip, shutil

ROOT = os.path.dirname(os.path.abspath(__file__))
STAGE = os.path.join(ROOT, ".debstage")
PKG = "com.sugiuta.sumusicwidget"
VER = "10.24"

def reset(p):
    if os.path.isdir(p): shutil.rmtree(p)
    os.makedirs(p, exist_ok=True)

def put(src, dst, mode):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copy2(src, dst)
    os.chmod(dst, mode)

# --- stage payload ---
reset(STAGE)
payload = os.path.join(STAGE, "payload")
os.makedirs(payload, exist_ok=True)
JB = os.path.join(payload, "var", "jb")

# 1. Widget bundle (exact upstream layout)
wdir = os.path.join(JB, "Library", "Airaw", "Widgets", "Controls", "SUMusicWidget.bundle")
put(os.path.join(ROOT, ".build/SUMusicWidget"),       os.path.join(wdir, "SUMusicWidget"), 0o755)
put(os.path.join(ROOT, "Resources/Info.plist"),       os.path.join(wdir, "Info.plist"), 0o644)
put(os.path.join(ROOT, "Resources/AirawInfo.plist"),  os.path.join(wdir, "AirawInfo.plist"), 0o644)
put(os.path.join(ROOT, "Resources/Config.plist"),     os.path.join(wdir, "Config.plist"), 0o644)
put(os.path.join(ROOT, "Resources/bmw.png"),          os.path.join(wdir, "bmw.png"), 0o644)

# 2. Settings panel bundle
pdir = os.path.join(JB, "Library", "PreferenceBundles", "SUMusicWidgetPrefs.bundle")
put(os.path.join(ROOT, ".build/SUMusicWidgetPrefs"),  os.path.join(pdir, "SUMusicWidgetPrefs"), 0o755)
put(os.path.join(ROOT, "Prefs/Resources/Info.plist"), os.path.join(pdir, "Info.plist"), 0o644)

# 3. Settings entry — REMOVED in v7.2.
# User requested: do NOT register SUMusicWidget in the iOS Settings app.
# Car-image configuration is provided only by the custom cell inside the
# Airaw widget-configuration page (Config.plist), so no PreferenceLoader
# entry is packaged. The prefs bundle binary is still shipped for
# compatibility but is never registered / loaded.

# NOTE: the modified Scriptable script (Assets/bmw-linker-airaw.scriptable) is
# delivered separately as a downloadable file. It is intentionally not bundled
# here so the user can import it directly into Scriptable's share sheet.

print("payload tree:")
for root, dirs, files in os.walk(payload):
    for f in files:
        print("  ", os.path.relpath(os.path.join(root, f), payload))

# --- data.tar.lzma (LZMA_ALONE, magic 0x5d — required by iOS dpkg-deb) ---
data_raw = os.path.join(STAGE, "data.tar")
with tarfile.open(data_raw, "w") as tf:
    for dirpath, dirs, fs in os.walk(payload):
        dirs.sort(); fs.sort()
        for d in dirs:
            full = os.path.join(dirpath, d)
            rel = os.path.relpath(full, payload)
            ti = tf.gettarinfo(full, arcname=os.path.join(".", rel))
            ti.uid = ti.gid = 0; ti.uname = ti.gname = "root"; ti.mtime = 0; ti.mode = 0o755
            tf.addfile(ti)
        for f in fs:
            full = os.path.join(dirpath, f)
            rel = os.path.relpath(full, payload)
            ti = tf.gettarinfo(full, arcname=os.path.join(".", rel))
            ti.uid = ti.gid = 0; ti.uname = ti.gname = "root"; ti.mtime = 0
            ti.mode = os.stat(full).st_mode & 0o777
            tf.addfile(ti, open(full, "rb"))

data_lzma = os.path.join(STAGE, "data.tar.lzma")
data_gz = os.path.join(STAGE, "data.tar.gz")
use_lzma = False
try:
    import lzma
    with open(data_raw, "rb") as fi, lzma.open(data_lzma, "wb",
            format=lzma.FORMAT_ALONE, preset=6) as fo:
        shutil.copyfileobj(fi, fo)
    use_lzma = True
except Exception as e:
    print("lzma unavailable:", e)
    with open(data_raw, "rb") as fi, gzip.open(data_gz, "wb") as fo:
        shutil.copyfileobj(fi, fo)

# --- control ---
widget_size = os.path.getsize(os.path.join(wdir, "SUMusicWidget")) // 1024
prefs_size = os.path.getsize(os.path.join(pdir, "SUMusicWidgetPrefs")) // 1024
control = f"""Package: {PKG}
Name: SUMusicWidget 3-Column Edition
Depends: mobilesubstrate
Version: {VER}
Architecture: iphoneos-arm64
Description: Airaw CarPlay widget v10.24 Qingmo Muye style, native-drawn line icons. v10.24 AUTO-PLAY ON CARPLAY CONNECT (NO TAP REQUIRED): axs_autoTryPlayOnIdle() fires 2s after widget creation and every 5s via the existing 1s timer; when MediaRemote has no track it launches com.yeelion.kwplayersimple and sends Play automatically (max 4 attempts per process). Once any NowPlaying track has appeared, auto-intervention stops permanently for that process so a manually paused session is never overridden. Master switch: write 0/false/NO to /var/jb/var/mobile/Library/SUMusicWidget/auto_play_on_connect.txt to disable (default ON). Pure C static functions, ZERO new ivar and ZERO new ObjC method. v10.23 STANDBY BOTTOM HINT TEXT: initial bigTitleLabel changed from "天道酬勤 开心就好" to "轻点一下，音乐马上就来" to guide the idle column-2 tap-to-launch-play action; top line remains "尊贵的宝马车主". ZERO new ivar, ObjC metadata unchanged. v10.22 DEFAULT AUDIO APP SET TO com.yeelion.kwplayersimple: idle column-2 tap now launches this bundle ID by default (override by writing a bundle ID to /var/jb/var/mobile/Library/SUMusicWidget/auto_play_app.txt); removed auto-detection guess. v10.21 AUTO-LAUNCH AUDIO APP ON IDLE COLUMN-2 TAP: tapping column 2 now checks MRMediaRemoteGetNowPlayingInfo first; if a track exists it keeps TogglePlayPause, otherwise it launches the configured audio app (bundle ID in /var/jb/var/mobile/Library/SUMusicWidget/auto_play_app.txt, or auto-detects the first installed of NetEase Cloud Music / QQ Music / Kugou / Kuwo / Apple Music / Ximalaya) via dlopen + SBSLaunchApplicationWithIdentifier, then sends MRMediaRemoteCommandPlay every 0.5s starting 1.2s after launch until NowPlayingApplicationIsPlaying becomes YES (max 6s, re-entrancy guarded); falls back to system Play if SpringBoard refuses launch. Pure C static functions, ZERO new ivar and ZERO new ObjC method (ObjC metadata unchanged). v10.20 STANDBY TEXT WHEN NO AUDIO APP IS ACTIVE: initial titleLabel (line 1 lyric slot) changed from "Airaw" to "尊贵的宝马车主" and initial bigTitleLabel (bottom-center meta) changed from "推开世界的门" to "天道酬勤 开心就好"; when MRMediaRemoteGetNowPlayingInfo returns NULL, axs_applyNowPlayingInfo: is not called and these placeholder texts remain on screen with a play triangle and empty cover circle. ZERO new ivar, ObjC core metadata unchanged. v10.19 PERSISTENT CAR IMAGE SELECTION (SURVIVES RE-BOARDING): the car image always reset to bundled bmw.png whenever Airaw recreated the widget on CarPlay connect. Fix: after any car-image switch (tap the car, column 1/3 vertical swipe, or axs_showPhoto), the selected image FILE NAME is written to /var/jb/var/mobile/Library/SUMusicWidget/selected_car.txt ("__default__" for the bundled green BMW). On startup, axs_reloadPhotosArray reads that file and restores photoIndex by matching the name against the built car-key array; missing file or deleted image falls back to the default. Storing by file name (not index) keeps the selection correct when Images/ is reordered or new files are added. ZERO new ivar (file-level static key array + plain text file), ObjC core metadata unchanged (__objc_ivar=0x160, __objc_const=0x2160, __objc_data=0x280, __objc_classlist=0x40). v10.18 MANUAL TWO-STATE RESTORED (DEFAULT LYRIC) + ALBUM-STATE LYRIC OVERLAP FIX: column 2 vertical swipe toggles LYRIC / ALBUM state again, defaulting to lyric state. All automatic lyric/album detection is permanently removed (axs_detectLyricMode used to mutate axsLyricMode as a side effect; in manual album state a new lyric line could skip layoutMusicWidget and keep drawing the lyric at the lyric-state top position AY(26), hidden behind the large round cover). Fix: axsLyricMode starts YES and changes ONLY on column-2 vertical swipe; every layoutMusicWidget pass fully resets ALL column-2 subviews (titleLabel / bigTitleLabel / artistLabel / circleView / artworkView / playPauseView / tag 701,702,704,705 lyric rows / tag 703 time) before laying out the active state, so the two states can never mix. In album state the 4 upper lyric rows stay hidden and empty and ONLY the current lyric line is shown at AY(318) (below the time, above the artist, falling back to the song name when no lyric exists) — never at the top. ZERO new ivar, ObjC core metadata identical to v10.9 (__objc_ivar=0x160, __objc_const=0x2160, __objc_data=0x280, __objc_classlist=0x40). v10.17 HISTORICAL (superseded by v10.18): LYRIC-ONLY COLUMN 2 (ALL MODE DETECTION REMOVED): deleted axs_detectLyricMode, axs_isInstrumentalPrompt, axs_isSongTitleLike, axs_hasLyricShape, axs_hasLyricPunctuation and all static decision state (axsLyricMode / axsLyricSongKey / axsLyricPrevTitle / axsLyricLocked / axsManualLyricMode), removed the column-2 vertical swipe state toggle and both album-emphasis branches in layoutMusicWidget and axs_applyNowPlayingInfo. Column 2 always renders the lyric state: 5 real LRC lines (current app line anchored + next 4) on top, bottom row play/pause (no background) - "song - artist" - bottom-aligned 44px cover. ZERO new ivar, ObjC core metadata identical to v10.9. v10.16 LIVE-LINE ANCHORED LRC QUEUE (FIX HALF-A-BEAT LAG): the highlighted line was lagging behind the actual singing because MediaRemote's ElapsedTime / 1s polling can trail playback and a different audio version can shift the LRC timeline. Fix: anchor the 5-line queue to the app's live lyric line in kMRMediaRemoteNowPlayingInfoTitle (which is confirmed in sync with playback) — axs_lrcAnchorIndex normalizes and matches that line against the cached LRC rows (exact match or >=4-char substring, choosing the nearest occurrence for repeated choruses), then returns that row plus the next 4 real LRC lines. Fallback when no anchor matches: elapsed time + 0.8s lead compensation. ZERO new ivar, ObjC metadata unchanged (__objc_ivar=0x160, __objc_const=0x2160, __objc_data=0x280). v10.15 ONLINE LRC 5-LINE REAL UPCOMING LYRICS: no longer waits for the music app to push multi-line Title. Fetches a time-coded LRC for the current (singer, song) via NetEase public search + lyric APIs (name/artist/duration scoring, cached in file-level static vars — ZERO ivar), parses [mm:ss.xxx] timestamps and filters metadata lines, then indexes the queue by MediaRemote's elapsed time so ALL 5 ROWS are real upcoming lyrics in sync with playback (current line bold white, next four progressively smaller/dimmer). While loading or if no LRC is available, falls back to only the real lines in Title (never fabricated history). Existing 1s poll refreshes the queue every second; switching songs triggers a new lookup. ZERO new ivar, ObjC metadata unchanged (__objc_ivar=0x160, __objc_const=0x2160, __objc_data=0x280). v10.14 REAL-LINES-ONLY LYRIC LIST: fixed lines 2..5 showing lyrics that did not match current playback. MediaRemote has NO upcoming-lyrics field — most music apps push ONLY the current lyric line in kMRMediaRemoteNowPlayingInfoTitle; the old axs_lyricWindow rolled previously seen lines down as fake "upcoming" context, so line 2 was an already-sung line and looked completely out of sync. Fix: removed the rolling history cache entirely; axs_splitLyricLines now returns ONLY the real lines contained in the current Title payload (up to 5). When the app pushes multiple newline-separated lines, lines 1..5 show those real lines; when it pushes just the current line, that single accurate line is vertically centred in the lyric area and lines 2..5 are hidden — never fabricated. ZERO new ivar, ObjC metadata unchanged (__objc_ivar=0x160, __objc_const=0x2160, __objc_data=0x280). v10.13 LYRIC-STATE BOTTOM ROW REORDER: bottom row now reads left-to-right PLAY/PAUSE BUTTON -> "SONG NAME - ARTIST" -> ALBUM COVER. (1) Play/pause button detached from the cover and placed at the far left with NO background (backgroundColor=clearColor, cornerRadius=0), plain white template glyph only. (2) Song name and artist joined by " - " in bigTitleLabel attributedText (song white bold, dash and artist dimmed). (3) 44px circular album cover (progress ring + artwork) moved to the far right and bottom-aligned to AY(362), matching the right column's date/lunar block bottom; no play overlay on the cover. Album-emphasis state unchanged; ZERO new ivar, ObjC metadata unchanged (__objc_ivar=0x160, __objc_const=0x2160, __objc_data=0x280). v10.12 FIVE-LINE LYRIC LIST + SINGLE BOTTOM META ROW: lyric state now shows 5 lyric lines (current line AF32 bold white, following four AF22/AF20/AF18/AF16 progressively smaller and 70%/56%/44%/32% grey) instead of 3; axs_splitLyricLines and axs_lyricWindow now handle 5 lines (real multi-line Title or static rolling window). The bottom row is now ONE line: 44px cover + "song name (white bold)  artist (dimmed)" combined via bigTitleLabel attributedText (artistLabel hidden), with its bottom edge at AY(362) strictly bottom-aligned to the right column's date/lunar block bottom (AY(338)+AF(24)). Two extra lyric labels use tags 704/705 (tag703 is the playback time label) — ZERO new ivar, ObjC metadata unchanged (__objc_ivar=0x160, __objc_const=0x2160, __objc_data=0x280). Album-emphasis layout unchanged. v10.11 LAYERED LYRIC / NO-LYRIC CLASSIFIER: replaced the crude "Title >= 11 chars / Artist contains --" heuristic with explicit negative and positive signals compared against the song's own name parsed from Artist ("歌手--歌曲"). NEGATIVE (album state): instrumental placeholder ("该歌曲为纯音乐请欣赏"), Title equal to / containing the song name (song-name variants like "歌名 (Live)" without lyric punctuation), or "歌手 - 歌曲" metadata in Title. POSITIVE (lyric state): multi-line Title, lyric punctuation (，。！？、；：,.!?;:), Title >= 8 chars not matching the song name, OR Title changes within the same song to a non-metadata / non-instrumental string. New song resets lock and manual override; second-column vertical swipe still locks the chosen state as manual fallback. Pure C static functions — ZERO new ivar, ObjC metadata unchanged (__objc_ivar=0x160, __objc_const=0x2160, __objc_data=0x280). v10.10 INSTRUMENTAL PLACEHOLDER -> ALBUM STATE: when the music app pushes a no-lyric placeholder such as "该歌曲为纯音乐请欣赏" (or "纯音乐" / "Instrumental") in the Title field, the widget now immediately switches to the album-emphasis state instead of treating the placeholder as a lyric line. axs_isInstrumentalPrompt is checked both in axs_detectLyricMode and in axs_applyNowPlayingInfo so it overrides lyric lock and manual swipe selection, and clears axsManualLyricMode for that track. Pure C static functions — ZERO new ivar, ObjC metadata unchanged (__objc_ivar=0x160, __objc_const=0x2160, __objc_data=0x280). v10.9 LIVE MUSIC REFRESH IN SETTINGS PREVIEW: fixed the Airaw settings-page "widget placement preview" where tapping the car image worked but column 2 (song title / lyric lines / play-pause state) stayed frozen on the first snapshot. Root cause: the preview host process does not receive MediaRemote now-playing notifications, and the old 30s refreshTimer only refreshed weather + BMW bridge. Fix: refreshTimer now ticks every 1s and calls playerStatus + axs_pollNowPlayingInfo (active MediaRemote XPC query); getMusicInfo: is refactored into axs_applyNowPlayingInfo:allowAnimation: so the poll path updates song / lyric / elapsed text and play-pause icon without driving updateAnimation (no 2x progress ring). Weather/BMW bridge still refresh every 30s. ZERO new ivar, ZERO new timer object, binary ObjC metadata unchanged (__objc_ivar=0x160, __objc_const=0x2160, __objc_data=0x280). v10.8 CAR DRIVE-OUT / DRIVE-IN ANIMATION: tapping the car icon now drives the current car OFF to the left (0.42s easeIn) and drives the next car IN from the right (0.46s easeOut, 0.04s delay) instead of a plain crossfade. axs_reloadPhotos is split into directory-array reload + display so the tap path never flashes a crossfade first. The outgoing car is a transient UIImageView (tag 903, removed on completion) below photoView, clipped by photoColumn.clipsToBounds=YES so it never crosses into column 2/3; rapid taps clean up the previous outgoing view. ZERO new ivar, ZERO new gesture object. v10.7 COLUMN-2 VERTICAL SWIPE TOGGLE: swiping up or down inside the music column (column 2) now toggles between ALBUM state and LYRIC state. Reuses the existing swipeUp/swipeDown recognizers with the existing axs_touchInMusicColumn: coordinate check — zero new ivar, zero new gesture object, no crash. The chosen state is locked for the current song via a file-level static override (axsManualLyricMode) and automatic multi-signal detection resumes on the next song. Column 1/3 vertical swipes still cycle the car image; horizontal swipes still skip tracks. v10.6 CLEAN BUILD: all on-device debug-log features removed; Config.plist restored to the original standard cells only. Functionality matches the v9.9 baseline, zero ivar, no custom cellClass, no PreferenceLoader, no swizzling. v9.9 LYRIC LIST: the lyric state no longer shows one horizontal line — it renders a VERTICAL 3-line list. Current line on top, AF(36) bold pure white; the following two lines are progressively smaller (AF22 / AF19) and dimmer (60% / 40% grey), a karaoke-style queue. Data comes from the Title field: when the app pushes multi-line lyrics, they are split on newlines into real current+upcoming lines; when it pushes a single line, a rolling window shifts recent lines down for context (MediaRemote has no upcoming-lyrics field, so future lines cannot be invented). Reuses tag701/702 + static rolling window — zero ivar, binary layout unchanged, no crash. v9.8 THREE improvements. (1) MULTI-SIGNAL lyric detection replacing the single "--" test: PRIMARY = Title changes within the same song (song identity = artist+duration stays constant; a song name never changes but a lyric line advances every few seconds, most reliable), AUX = long Title (>=11 chars), FALLBACK = Artist contains "--". Once a song is confirmed lyric it is LOCKED for that song so instrumental gaps don't flip the layout back. (2) Lyric-state cover SHRUNK from 150px to ~44px — visually the same size as the song-name text (user: cover size should match the song-name font); the small cover sits on ONE ROW with the song name, singer below, time hidden. (3) Marquee CONDITIONAL: lyric/song-name scroll only when the text does not fit on one line; short text stays static (on-device CBAutoScrollLabel already has labelWidth<=bounds -> no scroll; preview JS matches this via width measurement). Album-emphasis state unchanged (v9.6). All state is file-level static vars — zero ivar, binary layout unchanged, no crash. v9.7 TWO-STATE music layout: auto-switches on whether the music app pushes a lyric line into the Title field. v9.6 ROOT-CAUSE FIX for the cover flicker: cover updates gated on a song fingerprint (artist+duration) so lyric ticks never touch the cover and nil artwork never clears it; the cover flashed on every lyric line before because nil artwork ran imageView.image=nil. Zero ivar (static vars only), no crash. v9.5: RESTORED the v9.3 lyric enhancement — line 1 is the lyric slot (music apps push the current lyric line into the MediaRemote Title field), font AF(30)->AF(36) bold, pure white highlight, long lines auto-scroll, line 2 shows "artist--song" AF(17)->AF(18); progress ring + time label restored. v9.2: column-3 weather/date fonts enlarged ~15% (city/temp/condition/range/wind/date/lunar) with adjusted frames. v9.1: artwork cover no longer flashes (cached via associated object). v9.1: artwork cover no longer flashes — MediaRemote info notification fires every second; cover bytes are now cached via associated object and only re-decoded/re-tinted when the song actually changes (zero ivar). v8.6: average fuel consumption > 10 L/100km turns the number red (tag806). v8.5: any tire pressure < 2.2 bar turns that number red and its wheel pill red (left/right independent, via attributed string + axs_icon_car_tinted). v8.4: remaining range < 100 km shows the number in red; fuel level < 30% shows the fuel bar in red; BMW roundel before the model name is hidden. v8.3 makes the green BMW (bundled bmw.png) ALWAYS the default first image; directory images are appended after it. v8.2 hid the UIPageControl page dots below the car image (zero ivar, property kept but hidden). v8.1 added directory-based car images + tap-the-car-to-swap: drop png/jpg/jpeg/heic into /var/jb/var/mobile/Library/SUMusicWidget/Images/ and tap the car image itself (no visible button) to re-read the folder and cycle to the next image (natural filename order). Uses only tags + viewWithTag, zero new ivars, no config-page custom cell — no crash. v8.0 first introduced directory images with a visible swap button; v7.3 removed all car-image upload/slot code (v7.0-v7.2 custom cell crashed the Airaw config page) and restored the stable v6.9 swipe-photo album + original Config.plist (no custom cell, no 9-slot grid). No SUMusicWidget entry in iOS Settings. v6.9 weather polish, v6.8 tire icons, v6.7 fuel row, v6.6 layout coordinates. Green-stroked gauge/fuelpump/car-tire icons drawn with Core Graphics, drawn moon-cloud weather, location pin, wind icon. Transparent background, elements positioned to reference 1080x512 grid. All data dynamic via Scriptable bridge + Open-Meteo + MediaRemote.
Maintainer: BMW Edition mod
Author: sugiuta (original), mod by community
Section: Addons
Installed-Size: {widget_size + prefs_size + 64}
"""
print("--- control ---"); print(control)

# --- control.tar.gz ---
cdir = os.path.join(STAGE, "ctrl")
os.makedirs(cdir, exist_ok=True)
with open(os.path.join(cdir, "control"), "w") as f: f.write(control)
postinst = os.path.join(ROOT, "layout/DEBIAN/postinst")
if os.path.exists(postinst):
    shutil.copy2(postinst, os.path.join(cdir, "postinst"))
    os.chmod(os.path.join(cdir, "postinst"), 0o755)

control_tar = os.path.join(STAGE, "control.tar.gz")
with tarfile.open(control_tar, "w:gz") as tf:
    for f in sorted(os.listdir(cdir)):
        full = os.path.join(cdir, f)
        ti = tf.gettarinfo(full, arcname=f)
        ti.uid = ti.gid = 0; ti.uname = ti.gname = "root"; ti.mtime = 0
        ti.mode = os.stat(full).st_mode & 0o777
        tf.addfile(ti, open(full, "rb"))

# --- assemble ar archive ---
deb_name = os.path.join(ROOT, "packages", f"{PKG}_{VER}_iphoneos-arm64.deb")
os.makedirs(os.path.dirname(deb_name), exist_ok=True)
with open(deb_name, "wb") as out:
    out.write(b"!<arch>\n")
    def add_member(name, data):
        header = (f"{name[:16]:<16}{int(time.time()):<12}0     0     100644  {len(data):<10}`\n").encode()
        out.write(header); out.write(data)
        if len(data) % 2: out.write(b"\n")
    add_member("debian-binary", b"2.0\n")
    add_member("control.tar.gz", open(control_tar, "rb").read())
    if use_lzma:
        add_member("data.tar.lzma", open(data_lzma, "rb").read())
    else:
        add_member("data.tar.gz", open(data_gz, "rb").read())

print("=== DEB BUILT ===")
print(deb_name, os.path.getsize(deb_name), "bytes")
