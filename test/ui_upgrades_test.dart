import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:rivibe/app.dart';
import 'package:rivibe/core/haptics.dart';
import 'package:rivibe/core/lyric_romanizer.dart';
import 'package:rivibe/core/theme.dart';
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/screens/settings_screen.dart';
import 'package:rivibe/services/account_db.dart';
import 'package:rivibe/services/history_storage.dart';
import 'package:rivibe/services/native_audio_bridge.dart';
import 'package:rivibe/services/storage_service.dart';
import 'package:rivibe/state/app_providers.dart';
import 'package:rivibe/state/overlay_provider.dart';
import 'package:rivibe/state/player_provider.dart';
import 'package:rivibe/state/settings_provider.dart';
import 'package:rivibe/widgets/now_playing_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopBridge implements NativeAudioBridge {
  @override
  bool get isNativeAvailable => false;

  @override
  Stream<NativeAudioEvent> get events => const Stream<NativeAudioEvent>.empty();

  @override
  Future<bool> hasLocalAudioPermission() async => false;

  @override
  Future<bool> requestLocalAudioPermission() async => false;

  @override
  Future<bool> openSystemEqualizer() async => false;

  @override
  Future<bool> exportBackupFile({
    required String jsonPayload,
    required String fileName,
  }) async =>
      true;

  @override
  Future<AudioOutputRoute> getAudioRoute() async => AudioOutputRoute.speaker;

  @override
  Future<NativePlaybackSnapshot?> getPlaybackState() async => null;

  @override
  Future<NativePlaybackSnapshot?> playTrack(Track track) async => null;

  @override
  Future<String?> importBackupFile() async => null;

  @override
  Future<Map<String, dynamic>> getAppBuildInfo() async => const {};

  @override
  Future<List<Track>> searchCatalog(String query, {int limit = 14}) async => const [];

  @override
  Future<List<Track>> getRecommendations({
    String? videoId,
    String? artist,
    String? title,
    String? mood,
    int limit = 45,
  }) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  test('PlayerSettings round-trips pureBlackOled and hapticsEnabled', () {
    const initial = PlayerSettings(
      pureBlackOled: true,
      hapticsEnabled: false,
    );
    final decoded = PlayerSettings.fromJson(initial.toJson());
    expect(decoded, equals(initial));
    expect(decoded.pureBlackOled, isTrue);
    expect(decoded.hapticsEnabled, isFalse);

    // Unknown legacy keys (e.g. accentPreset) are safely ignored; OLED defaults to true.
    final legacy = PlayerSettings.fromJson(const {'accentPreset': 'ocean'});
    expect(legacy.pureBlackOled, isTrue);
    expect(legacy.lyricsFontScale, 1.15);
    expect(legacy.hapticsEnabled, isTrue);
  });

  test('buildRiVibeTheme applies Pure Black OLED black-and-white colors', () {
    final defaultTheme = buildRiVibeTheme();
    expect(defaultTheme.scaffoldBackgroundColor, RiVibeColors.bgCanvas);
    expect(defaultTheme.colorScheme.primary, RiVibeColors.accent);
    expect(defaultTheme.colorScheme.onPrimary, Colors.white);

    final oledTheme = buildRiVibeTheme(pureBlack: true);
    expect(oledTheme.scaffoldBackgroundColor, const Color(0xFF000000));
    expect(oledTheme.canvasColor, const Color(0xFF000000));
    expect(oledTheme.colorScheme.primary, Colors.white);
    expect(oledTheme.colorScheme.onPrimary, const Color(0xFF090B10));
  });

  test('formatBadgeLabelForTrack derives accurate codec and source labels', () {
    Track makeTrack({
      required MusicProviderId source,
      required StreamType streamType,
      String? audioUrl,
    }) {
      return Track(
        id: 't1',
        title: 'Test',
        artist: 'Artist',
        album: 'Album',
        artworkUrl: '',
        audioUrl: audioUrl,
        streamType: streamType,
        durationSec: 180,
        genres: const ['indie'],
        moods: const ['chill'],
        source: source,
      );
    }

    expect(
      formatBadgeLabelForTrack(
        makeTrack(
          source: MusicProviderId.local,
          streamType: StreamType.full,
          audioUrl: 'file:///Music/track.flac',
        ),
        AudioQuality.auto,
      ),
      'FLAC · LOCAL',
    );
    expect(
      formatBadgeLabelForTrack(
        makeTrack(
          source: MusicProviderId.youtube,
          streamType: StreamType.youtube,
        ),
        AudioQuality.high,
      ),
      'OPUS · YT HQ',
    );
    expect(
      formatBadgeLabelForTrack(
        makeTrack(
          source: MusicProviderId.youtube,
          streamType: StreamType.youtube,
        ),
        AudioQuality.low,
      ),
      'AAC · YT LOW',
    );
    expect(
      formatBadgeLabelForTrack(
        makeTrack(
          source: MusicProviderId.itunes,
          streamType: StreamType.preview,
          audioUrl: 'https://audio-ssl.mzstatic.com/preview.m4a',
        ),
        AudioQuality.auto,
      ),
      'M4A · PREVIEW',
    );
  });

  testWidgets('Settings toggles Pure Black OLED and Haptics live without Accent Color picker',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        storageServiceProvider.overrideWithValue(StorageService(prefs)),
        historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        nativeAudioBridgeProvider.overrideWithValue(_NoopBridge()),
        accountDbProvider.overrideWithValue(AccountDb.inMemory()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const RiVibeApp()),
    );
    await tester.pump(const Duration(milliseconds: 200));

    container.read(overlayProvider.notifier).openSettings();
    await tester.pump(const Duration(milliseconds: 250));

    final settingsScroll = find
        .descendant(
          of: find.byType(SettingsScreen),
          matching: find.byType(Scrollable),
        )
        .first;

    final oledFinder = find.byKey(const ValueKey('settings-pure-black-switch'));
    await tester.scrollUntilVisible(oledFinder, 200, scrollable: settingsScroll);
    await tester.ensureVisible(oledFinder);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(oledFinder);
    await tester.pump(const Duration(milliseconds: 120));
    expect(container.read(settingsProvider).pureBlackOled, isFalse);
    expect(find.text('Accent Color'), findsNothing);
    expect(find.byKey(const ValueKey('settings-accent-ocean')), findsNothing);

    final hapticsFinder = find.byKey(const ValueKey('settings-haptics-switch'));
    await tester.ensureVisible(hapticsFinder);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(hapticsFinder);
    await tester.pump(const Duration(milliseconds: 120));
    expect(container.read(settingsProvider).hapticsEnabled, isFalse);
    expect(RiVibeHaptics.enabled, isFalse);
  });

  testWidgets('NowPlayingSheet switches to landscape split view with format badge and lyrics', (tester) async {
    tester.view.physicalSize = const Size(1000, 520);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        storageServiceProvider.overrideWithValue(StorageService(prefs)),
        historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        nativeAudioBridgeProvider.overrideWithValue(_NoopBridge()),
        accountDbProvider.overrideWithValue(AccountDb.inMemory()),
      ],
    );
    addTearDown(container.dispose);

    const sampleTrack = Track(
      id: 'yt-demo',
      title: 'Midnight Echo',
      artist: 'Aurora Lane',
      album: 'Neon Drift',
      artworkUrl: '',
      youtubeVideoId: 'abc123',
      streamType: StreamType.youtube,
      durationSec: 210,
      genres: ['indie'],
      moods: ['chill'],
      source: MusicProviderId.youtube,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const RiVibeApp()),
    );
    await tester.pump(const Duration(milliseconds: 150));

    container.read(playerProvider.notifier).state = container.read(playerProvider).copyWith(
          currentTrack: sampleTrack,
          queue: const [sampleTrack],
          queueIndex: 0,
          isPlaying: true,
          currentTime: 10.0,
          duration: 210.0,
          lyrics: const LyricsResult(
            artist: 'Aurora Lane',
            title: 'Midnight Echo',
            lyrics: 'First glowing line\nActive glowing chorus\nTrailing lyric line',
            source: 'lrclib',
            syncedLines: [
              LyricLine(timeSec: 0, text: 'First glowing line'),
              LyricLine(timeSec: 9, text: 'तेरी मेरी कहानी'),
              LyricLine(timeSec: 20, text: 'Trailing lyric line'),
            ],
          ),
        );
    container.read(overlayProvider.notifier).openNowPlaying();
    container.read(overlayProvider.notifier).setNowPlayingTab('lyrics');
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(const ValueKey('now-playing-landscape-split')), findsOneWidget);
    expect(find.byKey(const ValueKey('now-playing-format-badge')), findsOneWidget);
    expect(find.text('OPUS · YT'), findsOneWidget);
    expect(find.text('तेरी मेरी कहानी'), findsOneWidget);
    expect(find.text('Up Next (1)'), findsOneWidget);
    // Romanize button is removed and non-Latin lyrics auto-romanize.
    expect(find.text('Romanize'), findsNothing);
    expect(find.text(LyricRomanizer.romanize('तेरी मेरी कहानी')), findsOneWidget);

    // Sync controls and Share Card sit cleanly on a single line.
    final syncRect = tester.getRect(find.byKey(const ValueKey('lyrics-sync-controls')));
    final shareRect = tester.getRect(find.text('Share Card'));
    expect((syncRect.center.dy - shareRect.center.dy).abs(), lessThan(4.0));

    await tester.tap(find.text('+0.5'));
    await tester.pump();
    expect(find.text('+0.5s'), findsOneWidget);
    await tester.tap(find.text('+0.5s'));
    await tester.pump();
    expect(find.text('Sync 0s'), findsOneWidget);

    // Tapping a forward or previous lyric line seeks playback directly to that timestamp.
    await tester.tap(find.text('Trailing lyric line'));
    await tester.pump();
    expect(container.read(playerProvider).currentTime, closeTo(20.0, 0.1));
    await tester.tap(find.text('First glowing line'));
    await tester.pump();
    expect(container.read(playerProvider).currentTime, closeTo(0.0, 0.1));
  });

  testWidgets('Long active Devanagari lyric wraps without right-edge clipping in portrait',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        storageServiceProvider.overrideWithValue(StorageService(prefs)),
        historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        nativeAudioBridgeProvider.overrideWithValue(_NoopBridge()),
        accountDbProvider.overrideWithValue(AccountDb.inMemory()),
      ],
    );
    addTearDown(container.dispose);

    const longLine = 'सांभ-सांभ राखी बहुत, छाती कै लगाई मन्नै';
    const track = Track(
      id: 'bairan-1',
      title: 'Bairan',
      artist: 'Banjaare',
      album: 'Bairan',
      artworkUrl: '',
      youtubeVideoId: 'bairan123',
      streamType: StreamType.youtube,
      durationSec: 210,
      genres: ['indian'],
      moods: ['sad'],
      source: MusicProviderId.youtube,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const RiVibeApp()),
    );
    await tester.pump(const Duration(milliseconds: 150));

    container.read(playerProvider.notifier).state = container.read(playerProvider).copyWith(
          currentTrack: track,
          queue: const [track],
          queueIndex: 0,
          isPlaying: true,
          currentTime: 10.0,
          duration: 210.0,
          lyrics: const LyricsResult(
            artist: 'Banjaare',
            title: 'Bairan',
            lyrics: 'हो, मन्नै सांभ-सांभ राखे\n$longLine\nजित भी गया, रै, तेरी याद खड़ी पाई मन्नै',
            source: 'lrclib',
            syncedLines: [
              LyricLine(timeSec: 0, text: 'हो, मन्नै सांभ-सांभ राखे'),
              LyricLine(timeSec: 8, text: longLine),
              LyricLine(timeSec: 18, text: 'जित भी गया, रै, तेरी याद खड़ी पाई मन्नै'),
            ],
          ),
        );
    container.read(overlayProvider.notifier).openNowPlaying(initialTab: 'lyrics');
    container.read(overlayProvider.notifier).setNowPlayingExpanded(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    final lyricRect = tester.getRect(find.text(longLine));
    expect(lyricRect.right, lessThanOrEqualTo(412.0 - 20.0));
    expect(lyricRect.left, greaterThanOrEqualTo(18.0));
  });
}
