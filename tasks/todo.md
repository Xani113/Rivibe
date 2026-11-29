# Task Breakdown: Velune Feature Parity Plan

---

## Phase 1: Settings Foundation & Native Audio Engine

## Task 1: Add PlayerSettings model, Riverpod settings state, and bridge configuration sync
**Description:** Introduce a strongly typed immutable `PlayerSettings` model (crossfade seconds `0..12`, gapless enabled, skipSilence, loudnessNormalization, audioQuality `auto|high|medium|low`, playbackSpeed, pitchSemitones, dynamicAlbumTint, lyricsAutoLoad, lyricsFontScale, contentCountry, hideExplicit, pauseListenHistory) persisted in `StorageService` and synced to native audio via `NativeAudioBridge`.

**Acceptance criteria:**
- [ ] `PlayerSettings` serializes/deserializes cleanly in `StorageService` with backwards-compatible defaults when keys are missing.
- [ ] A dedicated Riverpod settings provider exposes updates cleanly without triggering unrelated player/library rebuilds.
- [ ] Calling settings setters pushes `configureAudioEngine(...)` over `MethodChannel` cleanly when native bridge is active, and no-ops safely in unit tests.

**Verification:**
- [ ] Tests pass: `flutter test test/vibe_engine_and_player_test.dart`
- [ ] Static check: `flutter analyze` passes with 0 issues.
- [ ] Manual check: Modify crossfade, country, and audio quality, restart app, and confirm values persist.

**Dependencies:** None

**Files likely touched:**
- `lib/models/music_models.dart`
- `lib/services/storage_service.dart`
- `lib/state/settings_provider.dart` (new)
- `lib/services/native_audio_bridge.dart`
- `test/vibe_engine_and_player_test.dart`

**Estimated scope:** Medium (5 files)

---

## Task 2: Wire Audio Quality, Skip Silence, Speed/Pitch, Normalization & System EQ in Android Media3
**Description:** Connect Settings values from Task 1 into Android Media3/ExoPlayer and Innertube stream resolution. Replace the hardcoded `"HIGHEST"` quality parameter in `RiVibePlaybackService` with live configured `audioQuality`, wire `setSkipSilenceEnabled`, `PlaybackParameters(speed, pitch)`, `LoudnessEnhancer` normalization bound to the ExoPlayer audio session ID, and expose a native launcher for Android's System Equalizer (`ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL`).

**Acceptance criteria:**
- [ ] `InnertubeMusicClient.resolveAudioStream` honors `auto`/`high`/`medium`/`low` bitrates from user settings.
- [ ] Toggling Skip Silence or changing Speed/Pitch updates active ExoPlayer playback immediately without restarting the current song.
- [ ] Opening System Equalizer launches the device equalizer activity (or shows a friendly notice if the OEM has no EQ activity).

**Verification:**
- [ ] Tests pass: `cd android && .\gradlew.bat :app:testDebugUnitTest`
- [ ] Build succeeds: `flutter build apk --release --split-per-abi`
- [ ] Manual check: On Realme device, adjust Speed to `1.25x`, toggle Skip Silence & Normalization, open Equalizer from Settings.

**Dependencies:** Task 1

**Files likely touched:**
- `android/app/src/main/java/com/rivibe/app/nativeaudio/NativeStreamRegistry.java`
- `android/app/src/main/java/com/rivibe/app/nativeaudio/RiVibePlaybackService.java`
- `android/app/src/main/java/com/rivibe/app/nativeaudio/RiVibeFlutterAudioBridge.java`
- `android/app/src/main/java/com/rivibe/app/nativeaudio/InnertubeMusicClient.java`
- `lib/services/native_audio_bridge.dart`

**Estimated scope:** Medium (5 files)

---

## Task 3: Implement Dual-ExoPlayer Crossfade Engine & Gapless switching in RiVibePlaybackService
**Description:** Add smooth configurable crossfade (`1s–12s`) inside `RiVibePlaybackService` by maintaining a primary and standby `ExoPlayer` pair when `crossfadeSec > 0` while preserving single-player zero-overhead gapless playback when `crossfadeSec == 0`. Schedule fade-out/fade-in volume ramps near track end (`duration - crossfadeMs`) and emit `trackAutoAdvanced` / update `MediaSession` metadata seamlessly on handoff.

**Acceptance criteria:**
- [ ] With `crossfadeSec == 0`, consecutive tracks play gaplessly on a single `ExoPlayer`.
- [ ] With `crossfadeSec > 0`, the next track pre-buffers and blends smoothly over the configured fade duration (`1s–12s`), updating lock-screen metadata & Flutter Now Playing immediately at handoff.
- [ ] Pausing, seeking within the fade window, skipping next/previous, or changing crossfade mid-playback never leaves orphan audio playing simultaneously.

**Verification:**
- [ ] Tests pass: `cd android && .\gradlew.bat :app:testDebugUnitTest`
- [ ] Build succeeds: `flutter build apk --release --split-per-abi`
- [ ] Manual check: Play queue on Realme device with `5s` crossfade and verify smooth overlap transition + no stuck player on pause/skip.

**Dependencies:** Task 2

**Files likely touched:**
- `android/app/src/main/java/com/rivibe/app/nativeaudio/RiVibePlaybackService.java`
- `android/app/src/main/java/com/rivibe/app/nativeaudio/RiVibeFlutterAudioBridge.java`
- `lib/state/player_provider.dart`
- `test/vibe_engine_and_player_test.dart`

**Estimated scope:** Medium (4 files)

---

## Task 4: Redesign SettingsScreen into categorized Audio, Content, Appearance, Storage & Backup sections
**Description:** Transform `SettingsScreen` from a basic sync/releases page into an organized Velune-style multi-category Obsidian settings hub (**Audio & Playback**, **Content & Discovery**, **Appearance & Lyrics**, **Privacy & Cache**, **Backup, Sync & About**) with interactive sliders/pickers, cache size calculation + clear action, and JSON backup export/import.

**Acceptance criteria:**
- [ ] All audio/content/appearance/privacy controls bind cleanly to `settingsProvider` and apply live.
- [ ] Clear Image/Stream Cache shows feedback and frees disk/memory image cache cleanly.
- [ ] Export Backup generates portable JSON covering playlists, likes, settings, and taste profile; Import Backup restores them safely with schema validation.

**Verification:**
- [ ] Tests pass: `flutter test test/widget_test.dart`
- [ ] Build succeeds: `flutter analyze` (0 issues)
- [ ] Manual check: Export backup file on phone, clear state, re-import, and verify playlists & settings restore intact.

**Dependencies:** Task 1, Task 2, Task 3

**Files likely touched:**
- `lib/screens/settings_screen.dart`
- `lib/services/storage_service.dart`
- `lib/state/settings_provider.dart`
- `lib/widgets/now_playing_sheet.dart` (speed/pitch quick access or dynamic tint setting wiring)
- `test/widget_test.dart`

**Estimated scope:** Medium (5 files)

---

## Checkpoint 1: After Tasks 1-4 (Audio Engine & Settings)
- [ ] `flutter analyze` = 0 issues, all Flutter & Android unit tests pass.
- [ ] Split `arm64-v8a` release build compiles cleanly (`R8` + resource shrinking enabled).
- [ ] On Realme device: verified Crossfade (`0s` gapless & `5s` blend), Audio Quality switch, Skip Silence, Normalization, System EQ intent, and Backup Export/Import.
- [ ] Human checkpoint review before starting Phase 2.

---

## Phase 2: Timestamped Listening History & Stats (Velune Photo 2)

## Task 5: Build persistent Timestamped Play History Ledger (PlayHistoryEntry)
**Description:** Replace reliance on untimestamped `TasteProfile.recentTrackIds` for History/Stats with an append-only timestamped play history ledger (`PlayHistoryEntry`: track snapshot, `playedAtMs`, `listenedSec`, `sourceType`: `local`) backed by local SQLite/structured storage (`sqflite` / in-memory fake for tests). Hook `PlayerNotifier` / `LibraryNotifier` so completed or >15s plays log accurately unless `pauseListenHistory` is enabled.

**Acceptance criteria:**
- [ ] Playing tracks records timestamped `PlayHistoryEntry` rows with `playedAtMs` and cumulative `listenedSec` cleanly.
- [ ] Enabling `pauseListenHistory` suppresses new history entries without breaking queue playback.
- [ ] Existing users' `recentTrackIds` migrate cleanly into initial ledger entries on upgrade so existing history isn't lost.

**Verification:**
- [ ] Tests pass: `flutter test test/vibe_engine_and_player_test.dart`
- [ ] Static check: `flutter analyze` passes.
- [ ] Manual check: Play 2 songs, check ledger contains timestamps & durations accurately.

**Dependencies:** Task 1

**Files likely touched:**
- `pubspec.yaml`
- `lib/models/music_models.dart`
- `lib/services/history_storage.dart` (new)
- `lib/state/library_provider.dart`
- `test/vibe_engine_and_player_test.dart`

**Estimated scope:** Medium (5 files)

---

## Task 6: Build Velune-style grouped History view with Shuffle FAB & filters
**Description:** Upgrade the History view in `LibraryScreen` (matching Reference Photo 2) to group entries cleanly into **Today**, **Yesterday**, **This week**, **This month**, and **Older** buckets with artist + duration metadata, filter chips (`Local`, search query), individual item removal/clear actions, and a bottom-right floating **Shuffle Play** button above the mini-player.

**Acceptance criteria:**
- [ ] History list groups plays chronologically under `Today`, `Yesterday`, `This week`, `Older` headers with smooth `SliverList` scrolling.
- [ ] Tapping the floating Shuffle Play button shuffles and plays filtered history tracks immediately.
- [ ] Bottom-right Shuffle FAB sits cleanly above `PlayerBar` + compact bottom nav without overlapping track menus.

**Verification:**
- [ ] Tests pass: `flutter test test/widget_test.dart`
- [ ] Static check: `flutter analyze` passes.
- [ ] Manual check: Inspect History tab on Realme phone across light/heavy play counts vs Photo 2 layout.

**Dependencies:** Task 5

**Files likely touched:**
- `lib/screens/library_screen.dart`
- `lib/widgets/track_row.dart`
- `lib/state/library_provider.dart`
- `test/widget_test.dart`

**Estimated scope:** Medium (4 files)

---

## Task 7: Build Listening Stats view (1W / 1M / 1Y / All Time)
**Description:** Add a dedicated **Stats** view accessible from `LibraryScreen`'s top sub-tabs (`Playlists · Liked · History · Stats`) summarizing listening analytics computed from the SQLite history ledger: time-range selector (`1W`, `1M`, `1Y`, `All Time`), total listening duration, tracks played, Top Artists list (tapping opens Artist Profile), Top Songs, and Top Moods/Genres.

**Acceptance criteria:**
- [ ] Timeframe filter updates total minutes/hours listened, Top Artists, and Top Songs deterministically.
- [ ] Tapping any Top Artist opens `ArtistInfoModal` or Search artist view; tapping any Top Song starts playback.
- [ ] Handles zero-play / fresh-install state cleanly with an encouraging empty card instead of division-by-zero or empty blanks.

**Verification:**
- [ ] Tests pass: `flutter test test/vibe_engine_and_player_test.dart test/widget_test.dart`
- [ ] Static check: `flutter analyze` passes.
- [ ] Manual check: Play tracks on device and inspect `1W` vs `All Time` stats rendering.

**Dependencies:** Task 5, Task 6

**Files likely touched:**
- `lib/screens/library_screen.dart`
- `lib/widgets/stats_panel.dart` (new)
- `lib/services/history_storage.dart`
- `test/widget_test.dart`

**Estimated scope:** Medium (4 files)

---

## Checkpoint 2: After Tasks 5-7 (History & Stats)
- [ ] `flutter analyze` = 0 issues, all Flutter tests pass.
- [ ] Release APK builds and verifies APK size delta stays minimal (`apkanalyzer.bat`).
- [ ] On Realme device: playback records into `Today` in History, Shuffle FAB works, Stats `1W`/`All Time` reflect accurate totals.
- [ ] Human checkpoint review before starting Phase 3.

---

## Phase 3: Search Colorful Moods & Genres Grid & Artist Strip (Velune Photo 3)

## Task 8: Add Innertube Moods & Genres and category playlist parsers
**Description:** Extend `InnertubeMusicClient` & `InnertubeJsonParser` with native `fetchExploreCategories(countryCode)` (`browseId: FEmusic_moods_and_genres`) and `fetchBrowseSection(browseId, params)` to fetch localized category tiles (accent hex color, title, browseId, params, artwork thumbnails) plus curated playlists and tracks for each category, backed by rich curated offline fallback categories.

**Acceptance criteria:**
- [ ] `InnertubeJsonParser` parses `musicNavigationButtonRenderer` / mood-and-genre category sections cleanly with unit-tested fixtures.
- [ ] Category drill-down resolves tracks and playable playlists via MethodChannel `fetchExploreCategories` & `fetchBrowseCategory`.
- [ ] When Innertube returns empty/offline, curated colorful fallback mood/genre categories (`Hindi`, `Punjabi`, `Indian Hip-Hop`, `Charts`, `Chill`, `Workout`, `Focus`, `Love`, `Sleep`, `Party`, `90s`, `Rock`, `Lo-Fi`, `Indie`) remain fully interactive.

**Verification:**
- [ ] Tests pass: `cd android && .\gradlew.bat :app:testDebugUnitTest`
- [ ] Static check: `flutter analyze` passes.
- [ ] Manual check: Verify India/global category responses match chosen `contentCountry` setting.

**Dependencies:** Task 1

**Files likely touched:**
- `android/app/src/main/java/com/rivibe/app/nativeaudio/InnertubeJsonParser.java`
- `android/app/src/main/java/com/rivibe/app/nativeaudio/InnertubeMusicClient.java`
- `android/app/src/main/java/com/rivibe/app/nativeaudio/RiVibeFlutterAudioBridge.java`
- `android/app/src/test/java/com/rivibe/app/nativeaudio/InnertubeJsonParserTest.java`
- `lib/services/native_audio_bridge.dart`

**Estimated scope:** Medium (5 files)

---

## Task 9: Upgrade empty SearchScreen with Browse Artists strip & colorful 2-column Vibe/Genre grid
**Description:** Redesign the empty-query state of `SearchScreen` (matching Reference Photo 3) to replace the 6 monochrome dark cards with:
1. A **`Browse Artists`** horizontal circular-avatar carousel seeded from top user-listened artists + featured artists (tapping populates search with that artist, displaying their Profile card + Songs).
2. A **2-column colorful `Browse by Vibe & Genre` grid** using vibrant gradient/solid category tiles with bold category labels and bottom-right rotated (~22 deg) clipped square artwork thumbnails.

**Acceptance criteria:**
- [ ] Empty Search screen renders both `Browse Artists` circular strip and the vibrant 2-column rotated-art `Moods & Genres` grid smoothly at 60–120 FPS with bounded `maxCacheDimension` thumbnails.
- [ ] Tapping an artist avatar jumps immediately into Search Artist Profile + Songs view for that artist.
- [ ] Visual spacing, card contrast, and bottom clearance work seamlessly above `PlayerBar` + compact bottom nav.

**Verification:**
- [ ] Tests pass: `flutter test test/widget_test.dart`
- [ ] Build succeeds: `flutter analyze` passes with 0 issues.
- [ ] Manual check: Compare Search empty state screenshot on Realme phone against Photo 3.

**Dependencies:** Task 8

**Files likely touched:**
- `lib/models/music_models.dart`
- `lib/services/music_apis.dart`
- `lib/state/library_provider.dart`
- `lib/screens/search_screen.dart`
- `test/widget_test.dart`

**Estimated scope:** Medium (5 files)

---

## Task 10: Build interactive Category Browse view for tapped Mood & Genre tiles
**Description:** When the user taps any colorful category card in Search (e.g., `Hindi`, `Indian Hip-Hop`, `90s`, `Charts`, `Sleep`), open an Obsidian Category Browse modal/panel displaying curated playlists and songs for that vibe with **Play All** and **Shuffle** controls rather than only injecting a text query.

**Acceptance criteria:**
- [ ] Tapping any vibe/genre tile loads & displays its category tracks/mixes smoothly with a fallback search query if a category has no `browseId`.
- [ ] Hardware Back closes the category browse view cleanly back to Search.
- [ ] Zero image-loading flicker or overflow errors across category tiles & song rows.

**Verification:**
- [ ] Tests pass: `flutter test test/widget_test.dart`
- [ ] Build succeeds: `flutter analyze` passes.
- [ ] Manual check: Tap 3 distinct vibe cards (`Hindi`, `Charts`, `Lo-Fi`) on device and confirm tracks/playlists load & play cleanly.

**Dependencies:** Task 9

**Files likely touched:**
- `lib/widgets/category_browse_sheet.dart` (new)
- `lib/screens/search_screen.dart`
- `lib/state/overlay_provider.dart`
- `lib/app.dart`
- `test/widget_test.dart`

**Estimated scope:** Medium (5 files)

---

## Checkpoint 3: After Tasks 8-10 (Explore & Artist Browse)
- [ ] `flutter analyze` = 0 issues, Android + Flutter tests pass.
- [ ] Screenshot visual parity audit on Realme phone matches Photo 3 colorful card & rotated thumbnail composition + interactive `Browse Artists` strip.
- [ ] Human checkpoint review before starting Phase 4.

---

## Phase 4: Rich Home Feed Shelves — Similar Artists, Community Playlists & New Releases (Velune Photo 1)

## Task 11: Add Innertube Home & New Releases shelf parser and playlist resolver
**Description:** Extend `InnertubeMusicClient` & `InnertubeJsonParser` with `fetchHomeShelves(countryCode)` (`browseId: FEmusic_home` + `FEmusic_new_releases`) and `fetchPlaylistTracks(playlistId)` returning structured `HomeShelf` items categorized into: artist-seeded `Similar to <Artist>` shelves (with artist avatar), `Trending community playlists` (title, 2x2/collage or cover URL, view count text), editorial mood shelves (eyebrow kicker + headline), and `New releases`.

**Acceptance criteria:**
- [ ] `InnertubeJsonParser` extracts shelf titles, eyebrow kickers, artist thumbnails, playlist view counts, and item endpoints cleanly under unit test fixtures.
- [ ] Tapping a playlist/album/mix resolves its underlying full song list via `fetchPlaylistTracks` (`VL...` / `OLAK5uy_...`).
- [ ] Graceful taste-driven fallback builds local `Similar to <TopArtist>`, editorial mood rows, and `New releases` shelves when network fails.

**Verification:**
- [ ] Tests pass: `cd android && .\gradlew.bat :app:testDebugUnitTest`
- [ ] Static check: `flutter analyze` passes.
- [ ] Manual check: Verify MethodChannel returns typed shelf JSON cleanly on device.

**Dependencies:** Task 1, Task 8

**Files likely touched:**
- `android/app/src/main/java/com/rivibe/app/nativeaudio/InnertubeJsonParser.java`
- `android/app/src/main/java/com/rivibe/app/nativeaudio/InnertubeMusicClient.java`
- `android/app/src/main/java/com/rivibe/app/nativeaudio/RiVibeFlutterAudioBridge.java`
- `android/app/src/test/java/com/rivibe/app/nativeaudio/InnertubeJsonParserTest.java`
- `lib/services/native_audio_bridge.dart`

**Estimated scope:** Medium (5 files)

---

## Task 12: Render Similar Artists, Community Playlists, Editorial Shelves & New Releases in HomeScreen
**Description:** Enrich `HomeScreen` (matching Reference Photo 1) below `Quick Picks` & `Keep Listening` with lazy vertical sections for `Similar to <Artist>` (artist header avatar + `→` arrow + horizontal mix cards), `Trending community playlists` (`2x2` artwork collage + view-count subtitle), editorial shelves (`Romance Right Now`, `Easy Mornings`, `90s Throwback Fun` with uppercase kickers), and `New releases` (with play icon badge). Add an interactive remote Playlist/Mix detail sheet when tapping any community playlist or new release.

**Acceptance criteria:**
- [ ] Home feed preserves fast startup (`Quick Picks` cached immediately) while progressively hydrating personalized/editorial shelves cleanly without layout jumps.
- [ ] `Similar to <Artist>` header navigates to that artist's profile; community playlist & new release cards open playable track lists.
- [ ] Scrolling through all Home shelves maintains smooth frame pacing on 60–120 Hz devices without redundant full-list rebuilds.

**Verification:**
- [ ] Tests pass: `flutter test test/widget_test.dart`
- [ ] Build succeeds: `flutter build apk --release --split-per-abi`
- [ ] Manual check: Scroll full Home feed on Realme phone, tap a `Similar to ...` header, a community playlist, and a New release card.

**Dependencies:** Task 11

**Files likely touched:**
- `lib/models/music_models.dart`
- `lib/services/music_apis.dart`
- `lib/state/library_provider.dart`
- `lib/screens/home_screen.dart`
- `lib/widgets/remote_playlist_sheet.dart` (new)

**Estimated scope:** Medium (5 files)

---

## Checkpoint 4: After Tasks 11-12 (Complete Release & Verification)
- [ ] `flutter analyze` passes (0 issues), all Flutter tests, backend tests (`npm --prefix backend test`), and `:app:testDebugUnitTest` pass.
- [ ] Measure release split APK sizes with `apkanalyzer.bat` to ensure no bloat regression.
- [ ] Full end-to-end Realme device verification covering Home shelves, Search colorful vibe grid & Artist browse, History/Stats, Crossfade & Settings, zero crashes/overflows in `logcat`, and visual screenshot sign-off.
