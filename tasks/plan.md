# Implementation Plan: Velune Feature Parity & Experience Upgrade for RiVibe

## Overview
Upgrade **RiVibe** (Flutter + Android Media3/ExoPlayer + keyless Innertube client) toward feature parity with **Velune** while preserving RiVibe's Studio Iris Obsidian visual identity (`#090B10` / `#7C5CFF` / `#A78BFA`), low-jank performance on 60–120 Hz displays, and keyless zero-account operation. This plan covers four vertical areas requested from the reference screenshots and Velune settings comparison:
1. **Rich Settings & Audio Engine** (Crossfade, Gapless, Skip Silence, Loudness Normalization, Speed/Pitch, Audio Quality, System EQ, Content Country/Explicit filter, Dynamic Tint/Lyrics customization, Cache Inspector, Backup/Restore).
2. **Timestamped Listening History & Stats** (`Today` / `Yesterday` / `This week` / `Older`, `Local` filter, Shuffle FAB, and selectable Stats across `1W` / `1M` / `1Y` / `All Time`).
3. **Artist-first Search Results + Browse Moods & Genres** (Photo 3: artist photo/profile before songs, plus a vibrant 2-column rotated-artwork genre/mood grid backed by `FEmusic_moods_and_genres`; no separate artist carousel).
4. **Rich Editorial & Community Home Shelves** (Photo 1: `Similar to <Artist>` carousels, `Trending community playlists` with 2x2 collage covers & view counts, editorial mood shelves with kickers, and `New releases`).

---

## Current RiVibe vs. Velune Gap Analysis

| Area | Current State in RiVibe | Target Velune Parity |
|---|---|---|
| **Settings UI & Categories** | Single flat page with Backend Sync URL + GitHub/GPL card ([settings_screen.dart](file:///C:/Users/mkgsa/rivibe/lib/screens/settings_screen.dart)) | Organized sections: **Audio & Playback**, **Content & Country**, **Appearance & Lyrics**, **Storage & Privacy**, **Backup & Sync** |
| **Audio Engine** | Single `ExoPlayer` instance, hardcoded `"HIGHEST"` stream quality ([RiVibePlaybackService.java](file:///C:/Users/mkgsa/rivibe/android/app/src/main/java/com/rivibe/app/nativeaudio/RiVibePlaybackService.java)) | Configurable **Crossfade (`0–12s`)**, explicit **Gapless**, **Skip Silence**, **Loudness Normalization**, **Speed & Pitch**, dynamic **Audio Quality** (`Auto`/`High`/`Medium`/`Low`), and **System Equalizer** shortcut |
| **Listening History** | Flat list of track IDs (`TasteProfile.recentTrackIds`) inside Library sub-tab without timestamps ([library_screen.dart](file:///C:/Users/mkgsa/rivibe/lib/screens/library_screen.dart)) | Persistent timestamped play ledger grouped by **Today / Yesterday / This week / Older**, source filter chip, search, & **Shuffle Play FAB** |
| **Listening Stats** | Only raw `Map<String, int> playCounts` stored internally | Dedicated **Stats** view showing total listening time, track count, Top Artists, Top Songs, and Mood mix over `1W / 1M / 1Y / All` |
| **Search Empty State / Browse** | `6` plain dark rectangular quick-search boxes | Recent searches + **2-column vibrant Moods & Genres grid** with tilted cover art and drill-down pages; artist searches put profile photo above songs |
| **Home Feed Shelves** | Mood chips, `Quick Picks`, `Keep Listening`, `More to Explore` single-track grid ([home_screen.dart](file:///C:/Users/mkgsa/rivibe/lib/screens/home_screen.dart)) | **Similar to `<Artist>`** mixes with artist headers, **Trending community playlists** (`2x2` art + view counts), **Editorial shelves** (`Romance Right Now`, `90s Throwback Fun`), and **New releases** |

---

## Architecture Decisions
- **Preserve Compact Navigation Bar (`Home · Search · Library · Settings`)**: Keep RiVibe's 4-tab solid `#0A0D14` bottom navigation bar rather than adding a 5th bottom tab. Expose **History** and **Stats** prominently as top sub-tabs inside `Library` (and quick-access header icons on Home/Library) so tabs never crowd on small displays.
- **Dual-`ExoPlayer` Crossfade Switcher in `RiVibePlaybackService`**: A single Android `ExoPlayer` plays sequential items gaplessly (`Crossfade = Off`), so overlapping fade-out/fade-in requires two managed `ExoPlayer` instances inside [RiVibePlaybackService.java](file:///C:/Users/mkgsa/rivibe/android/app/src/main/java/com/rivibe/app/nativeaudio/RiVibePlaybackService.java). When `crossfadeSec == 0`, keep a single `ExoPlayer` active for zero memory/overhead penalty and true gapless transitions; when `crossfadeSec > 0`, pre-prepare the next queue item on the standby player and schedule a volume ramp across `crossfadeSec * 1000` ms while swapping `ForwardingPlayer`'s active target for `MediaSession`.
- **Native Media3 Audio Effects & Parameters**:
  - `Skip Silence`: native `exoPlayer.setSkipSilenceEnabled(enabled)`.
  - `Speed & Pitch`: `PlaybackParameters(speed, pitch)` configurable both in Settings and Now Playing overflow.
  - `Loudness Normalization`: Android `LoudnessEnhancer` / `DynamicsProcessing` (API 28+) bound to `player.getAudioSessionId()` with safe clamp gain (`<= 600 mB`) to avoid clipping.
  - `Audio Quality`: Plumb Settings choice (`auto`, `high`, `medium`, `low`) into [RiVibePlaybackService.java](file:///C:/Users/mkgsa/rivibe/android/app/src/main/java/com/rivibe/app/nativeaudio/RiVibePlaybackService.java) -> `InnertubeMusicClient.resolveAudioStream(videoId, quality)`.
- **SQLite Play History Ledger (`sqflite`)**: Store timestamped plays in SQLite rather than expanding `SharedPreferences` JSON indefinitely (reusing the `sqflite_android` plugin already compiled in Android dependencies after verifying Dart `sqflite` wiring cleanly in `pubspec.yaml`, or structured capped JSON fallback on desktop/unit tests via interface injection). Backfill existing `recentTrackIds` cleanly on migration.
- **Innertube Browse & Home Parsers with Offline/Region Fallback**: Extend [InnertubeMusicClient.java](file:///C:/Users/mkgsa/rivibe/android/app/src/main/java/com/rivibe/app/nativeaudio/InnertubeMusicClient.java) and [InnertubeJsonParser.java](file:///C:/Users/mkgsa/rivibe/android/app/src/main/java/com/rivibe/app/nativeaudio/InnertubeJsonParser.java) for `FEmusic_moods_and_genres`, `FEmusic_home`, `FEmusic_new_releases`, and playlist/browse drill-downs parameterized by `contentCountry` (`gl`), while retaining local catalog/taste fallbacks when rate-limited or offline.
- **Backup & Restore via JSON Export/Import**: Allow exporting playlists, liked tracks, history, taste weights, and settings to a `.json` file (shared/saved via SAF / system file intent) so clean release reinstalls never erase library data.

---

## Task List

### Phase 1: Settings Foundation & Native Audio Engine
- [ ] **Task 1**: Add `PlayerSettings` model, Riverpod settings state, and bridge configuration sync (`M`)
- [ ] **Task 2**: Wire Audio Quality, Skip Silence, Speed/Pitch, Normalization & System EQ in Android Media3 (`M`)
- [ ] **Task 3**: Implement Dual-ExoPlayer Crossfade Engine & Gapless switching in `RiVibePlaybackService` (`M`)
- [ ] **Task 4**: Redesign `SettingsScreen` into categorized Audio, Content, Appearance, Storage & Backup sections (`M`)

### Checkpoint 1: Audio Engine & Settings Verification
- [ ] Native unit tests (`:app:testDebugUnitTest`), Flutter unit/widget tests, release build, and physical Realme verification of Crossfade, Skip Silence, Quality selector, Normalization, Speed/Pitch, System EQ, and Backup Export/Import.

### Phase 2: Timestamped Listening History & Stats (Velune Photo 2)
- [ ] **Task 5**: Build persistent Timestamped Play History Ledger (`PlayHistoryEntry`) & pause-history control (`M`)
- [ ] **Task 6**: Build Velune-style grouped History view (`Today`, `Yesterday`, `This week`, `Older`) with Shuffle FAB & filters (`M`)
- [ ] **Task 7**: Build Listening Stats view (`1W / 1M / 1Y / All Time`) with Top Artists, Top Songs & total time (`M`)

### Checkpoint 2: History & Stats Verification
- [ ] Ledger persistence, migration, date-bucketing, and Stats aggregation tests pass (`flutter test`), plus live Realme playback verification recording plays into `Today`.

### Phase 3: Artist-first Search & Colorful Moods & Genres Grid (Velune Photo 3)
- [ ] **Task 8**: Add Innertube Moods & Genres (`FEmusic_moods_and_genres`) and category playlist parsers (`M`)
- [ ] **Task 9**: Show artist profile before songs; keep the 2-column colorful vibe grid without a Browse Artists strip (`M`)
- [ ] **Task 10**: Build interactive Category Browse sheet/view for tapped Mood & Genre cards (`S`)

### Checkpoint 3: Explore & Search Visual Audit
- [ ] Visual comparison on Realme phone against Reference Photo 3, zero grid overflow, deity artwork on Devotional, and artist profile above search songs.

### Phase 4: Rich Home Shelves — Similar Artists, Community Playlists & New Releases (Velune Photo 1)
- [ ] **Task 11**: Add Innertube Home & New Releases shelves parser (`FEmusic_home`, `FEmusic_new_releases`) & playlist resolver (`M`)
- [ ] **Task 12**: Render `Similar to <Artist>`, `Trending community playlists`, Editorial shelves & `New releases` in `HomeScreen` (`M`)

### Checkpoint 4: Full End-to-End Verification & Release Push
- [ ] All unit/widget/Android tests pass (`flutter analyze`, `flutter test`, `backend test`, `:app:testDebugUnitTest`), APK size stays lean (~21 MB `arm64-v8a` split), full walkthrough verified on Realme phone with screenshots & `logcat`, ready for commit & push.

---

## Risks and Mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Dual-ExoPlayer crossfade causing transient audio focus loss or `MediaSession` flicker | High | Keep single-player path default (`crossfadeSec == 0`); during fade keep `setAudioAttributes(..., handleAudioFocus: true)` only on primary focus holder and fade standby player cleanly with `AUDIOFOCUS_NONE`, swapping via synchronized wrapper. |
| Adding `sqflite` / UI widgets increases APK size or breaks R8 | Medium | Note `sqflite_android` plugin native `.so` isn't bundled (`sqflite` uses Android framework SQLite!); verify with `apkanalyzer.bat` and add keep rules if needed at Checkpoint 1/2. |
| Innertube `FEmusic_home` / `FEmusic_moods_and_genres` JSON structure drift | Medium | Write defensive JSON traversers + `InnertubeJsonParserTest` fixtures and always preserve taste-ranked local shelf & colorful curated category fallbacks. |
| Overloading Home scroll with too many nested horizontal lists & large covers | Medium | Keep `SliverList`/item builders lazy, preserve `maxCacheDimension` (`240–320 px`) on every card cover, and wrap dynamic shelf lists with `RepaintBoundary`. |
| Uninstalling signature-mismatched APKs wipes user library on device | High | Ship Backup/Restore JSON Export in **Phase 1 Task 4** before heavy feature iterations and keep release signing consistent locally/in CI. |

---

## Open Questions (Confirm Before Coding)
1. **Bottom Navigation Tabs vs. Library Sub-Tabs**: In Velune Photo 2, bottom tabs are `Home · Stats · History · Library` (with Search & Settings in the top bar), whereas RiVibe currently has `Home · Search · Library · Settings` with a slim compact nav bar and Playlists/Liked/History inside Library. Should we **keep RiVibe's `Home · Search · Library · Settings` bar** (putting History & Stats inside `Library` + quick top-bar icon shortcuts) OR adopt Velune's `Home · Stats · History · Library` layout?
2. **External Scrobbling Priority**: Should **Phase 1/2** focus purely on RiVibe's local History & Stats ledger first, or do you also want **Last.fm / ListenBrainz** login & scrobbling in Settings?
3. **Offline Audio Cache / Downloads**: Do you want a **Song Cache Limit (`512 MB / 1 GB`) + Offline Downloaded Tracks** feature bundled right away after Crossfade, or prioritize **Settings + History/Stats + Explore Grid (Photo 3) + Home Shelves (Photo 1)** first?
