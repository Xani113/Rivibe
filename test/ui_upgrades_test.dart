import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:rivibe/app.dart';
import 'package:rivibe/core/haptics.dart';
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
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  test('PlayerSettings round-trips pureBlackOled, accentPreset, and hapticsEnabled', () {
    const initial = PlayerSettings(
      pureBlackOled: true,
      accentPreset: 'emerald',
      hapticsEnabled: false,
    );
    final decoded = PlayerSettings.fromJson(initial.toJson());
    expect(decoded, equals(initial));
    expect(decoded.pureBlackOled, isTrue);
    expect(decoded.accentPreset, 'emerald');
    expect(decoded.hapticsEnabled, isFalse);

    // Invalid preset falls back safely to violet.
    expect(PlayerSettings.normalizeAccentPreset('nonexistent'), 'violet');
    expect(PlayerSettings.fromJson(const {}).hapticsEnabled, isTrue);
    expect(PlayerSettings.fromJson(const {}).pureBlackOled, isFalse);
  });

  test('buildRiVibeTheme applies Pure Black OLED canvas and accent preset colors', () {
    final defaultTheme = buildRiVibeTheme();
    expect(defaultTheme.scaffoldBackgroundColor, RiVibeColors.bgCanvas);
    expect(defaultTheme.colorScheme.primary, RiVibeAccentPreset.violet.accent);

    final oledTheme = buildRiVibeTheme(
      pureBlack: true,
      accentPreset: RiVibeAccentPreset.ocean,
    );
    expect(oledTheme.scaffoldBackgroundColor, const Color(0xFF000000));
    expect(oledTheme.canvasColor, const Color(0xFF000000));
    expect(oledTheme.colorScheme.primary, RiVibeAccentPreset.ocean.accent);
    expect(oledTheme.colorScheme.secondary, RiVibeAccentPreset.ocean.accentBright);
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

  testWidgets('Settings toggles Pure Black OLED, Accent Color, and Haptics live', (tester) async {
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
    expect(container.read(settingsProvider).pureBlackOled, isTrue);

    final oceanFinder = find.byKey(const ValueKey('settings-accent-ocean'));
    await tester.ensureVisible(oceanFinder);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(oceanFinder);
    await tester.pump(const Duration(milliseconds: 120));
    expect(container.read(settingsProvider).accentPreset, 'ocean');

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
              LyricLine(timeSec: 9, text: 'Active glowing chorus'),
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
    expect(find.text('Active glowing chorus'), findsOneWidget);
    expect(find.text('Up Next (1)'), findsOneWidget);
  });
}
