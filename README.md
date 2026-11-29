# RiVibe (Flutter Edition)

**RiVibe** is an Obsidian-dark music discovery, streaming, queue-radio, and synced-lyrics player built with **Flutter + Riverpod** and powered on Android by a native **Media3 + Innertube + NewPipeExtractor** playback engine.

> **Branch note:** This `flutter-app` branch contains the native Flutter (Dart) rewrite of RiVibe while keeping the original React + Capacitor app preserved on [`main`](../../tree/main).

## Features

- **Obsidian Dark + Studio Iris UI**: Full-bleed dark `#090B10` chrome with `RiVibe` signature header, floating Mini-Player, album-artwork dominant tint sampling, and full-screen Now Playing canvas (`Radio` stacked above `Like`, queue-synced Shuffle & Repeat, Autoplay in `⋯`).
- **Swipe-Interactive Queue & Lyrics Drawer**: Minimal `Queue · Sleep Timer · Lyrics` quick bar (with album-synced Sleep Timer popover), smooth header/top-scroll drag gestures, long-press drag reordering (`Up Next`), Live Lyrics lookup (`LRCLIB` / `lyrics.ovh`), and **Know About Artist** modal with multi-artist tab splitting.
- **On-Device Recommendation Engine (`vibe_engine.dart`)**: Local-first taste profiling (`Likes`, `Skips`, `Plays`, genre/mood affinities) generating 40+ track Radio sessions with no server tracking required.
- **Native Android Audio Engine (`com.rivibe.app.nativeaudio`)**: Background playback via Android Media3 (`RiVibePlaybackService`), `YouTube Music` Innertube search/suggestions, direct audio stream resolution via `NewPipeExtractor` + `PoTokenGenerator`, lock-screen notification controls, and `MethodChannel` / `EventChannel` state sync.
- **6-Layer Android Back Stack**: Dismisses open menus/modals -> collapses Queue/Lyrics drawer -> collapses Now Playing -> unfocuses Search -> exits playlist/tabs back to Home -> double-back to minimize while keeping background audio alive.

## Project Structure

- `lib/main.dart`, `lib/app.dart` — App bootstrap, Riverpod `ProviderScope`, obsidian navigation shell, floating Mini-Player, and layered `PopScope` handler
- `lib/core/` — Theme tokens, format helpers, dominant artwork tint extraction (`dart:ui` pixel sampler)
- `lib/models/`, `lib/engine/` — Immutable music domain models and on-device `vibe_engine` scoring + radio builder
- `lib/services/` — Method/EventChannel audio bridge, SharedPreferences persistence, multi-provider search/lyrics APIs, curated seed catalog
- `lib/state/` — Riverpod `LibraryNotifier`, `PlayerNotifier`, and `OverlayNotifier`
- `lib/screens/`, `lib/widgets/` — Home, Search, Library (heart-shaped Liked Songs icon), Settings, Mini-Player, Now Playing, Reorderable Queue, Track Action Sheet, Know About Artist
- `android/app/src/main/java/com/rivibe/app/` — `MainActivity` + `RiVibeFlutterAudioBridge` + Media3/Innertube/NewPipe Java audio engine
- `backend/` — Optional Next.js companion metadata/sync service

## Development

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

To run Android native unit tests (`InnertubeJsonParserTest`):

```bash
cd android && ./gradlew testDebugUnitTest
```

## License

RiVibe is licensed under the **GNU General Public License v3.0 or later** (`GPL-3.0-or-later`). See [LICENSE](LICENSE) for the full license text.
