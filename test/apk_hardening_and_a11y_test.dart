import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:rivibe/core/diag_log.dart';
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/services/intent_link_handler.dart';
import 'package:rivibe/services/music_apis.dart';
import 'package:rivibe/services/native_audio_bridge.dart';
import 'package:rivibe/services/storage_service.dart';
import 'package:rivibe/state/app_providers.dart';
import 'package:rivibe/state/library_provider.dart';
import 'package:rivibe/widgets/onboarding_card.dart';
import 'package:rivibe/widgets/player_bar.dart';
import 'package:rivibe/widgets/shimmer_skeleton.dart';
import 'package:rivibe/widgets/track_row.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopBridge implements NativeAudioBridge {
  @override
  bool get isNativeAvailable => false;

  @override
  Stream<NativeAudioEvent> get events => const Stream<NativeAudioEvent>.empty();

  @override
  Future<List<Track>> searchCatalog(String query, {int limit = 14}) async => const [];

  @override
  Future<List<RemotePlaylistSummary>> searchPlaylists(String query, {int limit = 14}) async =>
      const [];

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
  Future<NativePlaybackSnapshot?> playTrack(Track track) async => null;

  @override
  Future<NativePlaybackSnapshot?> getPlaybackState() async => null;

  @override
  Future<AudioOutputRoute> getAudioRoute() async => AudioOutputRoute.speaker;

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
  Future<Map<String, dynamic>> getAppBuildInfo() async => const {};

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  group('parseSharedIntentText', () {
    test('parses YouTube Music watch URL', () {
      final t = parseSharedIntentText('https://music.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(t, isNotNull);
      expect(t!.kind, IntentTargetKind.youtubeTrack);
      expect(t.videoId, 'dQw4w9WgXcQ');
    });

    test('parses youtu.be short link embedded in shared text', () {
      final t = parseSharedIntentText('Check this song https://youtu.be/abc123DEF45?si=xyz');
      expect(t, isNotNull);
      expect(t!.kind, IntentTargetKind.youtubeTrack);
      expect(t.videoId, 'abc123DEF45');
    });

    test('parses YouTube shorts URL', () {
      final t = parseSharedIntentText('https://www.youtube.com/shorts/shortID9876');
      expect(t, isNotNull);
      expect(t!.kind, IntentTargetKind.youtubeTrack);
      expect(t.videoId, 'shortID9876');
    });

    test('parses YouTube playlist URL', () {
      final t = parseSharedIntentText(
        'https://www.youtube.com/playlist?list=PL1234567890ABCDEF',
      );
      expect(t, isNotNull);
      expect(t!.kind, IntentTargetKind.youtubePlaylist);
      expect(t.playlistId, 'PL1234567890ABCDEF');
    });

    test('prefers track when watch URL includes both v and list', () {
      final t = parseSharedIntentText(
        'https://music.youtube.com/watch?v=vid12345678&list=RDAMVMvid12345678',
      );
      expect(t, isNotNull);
      expect(t!.kind, IntentTargetKind.youtubeTrack);
      expect(t.videoId, 'vid12345678');
      expect(t.playlistId, 'RDAMVMvid12345678');
    });

    test('returns null for unsupported external HTTP URLs and empty strings', () {
      expect(parseSharedIntentText(''), isNull);
      expect(parseSharedIntentText('   '), isNull);
      expect(parseSharedIntentText(null), isNull);
      expect(parseSharedIntentText('https://example.com/some-page'), isNull);
    });

    test('falls back to search query for plain text and truncates over 120 chars', () {
      final q = parseSharedIntentText('Nujabes   Feather');
      expect(q, isNotNull);
      expect(q!.kind, IntentTargetKind.searchQuery);
      expect(q.query, 'Nujabes Feather');

      final longText = List.filled(40, 'hello').join(' ');
      final truncated = parseSharedIntentText(longText);
      expect(truncated, isNotNull);
      expect(truncated!.kind, IntentTargetKind.searchQuery);
      expect(truncated.query!.length, 120);
    });
  });

  test('StorageService round-trips onboarding completion flag', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);

    expect(storage.loadOnboardingCompleted(), isFalse);
    await storage.saveOnboardingCompleted(true);
    expect(storage.loadOnboardingCompleted(), isTrue);
    await storage.saveOnboardingCompleted(false);
    expect(storage.loadOnboardingCompleted(), isFalse);
  });

  testWidgets('Shimmer skeletons render cleanly with reduced motion enabled', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  ShimmerTrackList(itemCount: 3),
                  ShimmerShelfStrip(itemCount: 3),
                  ShimmerStatsSkeleton(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(ShimmerTrackList), findsOneWidget);
    expect(find.byType(ShimmerShelfStrip), findsOneWidget);
    expect(find.byType(ShimmerStatsSkeleton), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('OnboardingCard opens 2-step sheet, sets mood, and persists completion',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);

    final container = ProviderContainer(
      overrides: [
        storageServiceProvider.overrideWithValue(storage),
        nativeAudioBridgeProvider.overrideWithValue(_NoopBridge()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: OnboardingCard()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('onboarding-card')), findsOneWidget);
    await tester.tap(find.text('Quick Setup'));
    await tester.pumpAndSettle();

    expect(find.text('Choose your vibe'), findsOneWidget);
    await tester.tap(find.text('Focus'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();

    expect(find.text('Ready to listen'), findsOneWidget);
    await tester.tap(find.text('Start Listening'));
    await tester.pumpAndSettle();

    expect(storage.loadOnboardingCompleted(), isTrue);
    expect(container.read(libraryProvider).activeMood, MoodId.focus);
    expect(find.byKey(const ValueKey('onboarding-card')), findsNothing);
  });

  testWidgets('TrackRow and PlayerBar expose TalkBack customSemanticsActions', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    final handle = tester.ensureSemantics();

    const track = Track(
      id: 't1',
      title: 'Midnight Drift',
      artist: 'Klang',
      album: 'Nocturne',
      artworkUrl: '',
      streamType: StreamType.youtube,
      durationSec: 200,
      genres: ['Electronic'],
      moods: ['late-night'],
      source: MusicProviderId.youtube,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          nativeAudioBridgeProvider.overrideWithValue(_NoopBridge()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TrackRow(
                  track: track,
                  index: 0,
                  isActive: true,
                  isPlaying: true,
                  isLiked: true,
                  onPlay: () {},
                  onAddToQueue: () {},
                  onToggleLike: () {},
                  onOpenMenu: () {},
                ),
                const PlayerBar(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final rowNode = tester.getSemantics(find.byType(TrackRow));
    expect(rowNode.label, contains('Midnight Drift'));
    expect(rowNode.label, contains('playing'));
    expect(rowNode.label, contains('liked'));
    final rowData = rowNode.getSemanticsData();
    expect(rowData.customSemanticsActionIds, isNotEmpty);

    final barFinder = find.bySemanticsLabel(RegExp('Mini player'));
    expect(barFinder, findsOneWidget);
    final barNode = tester.getSemantics(barFinder);
    expect(barNode.label, contains('Mini player'));
    final barData = barNode.getSemanticsData();
    expect(barData.customSemanticsActionIds, isNotEmpty);
    handle.dispose();
  });

  test('rankSearchTracks prefers studio/album audio over music video unless requested', () {
    const videoUpload = Track(
      id: 'yt-vid',
      title: 'Midnight Echo (Official Music Video)',
      artist: 'Aurora Lane',
      album: '',
      artworkUrl: '',
      youtubeVideoId: 'vid12345678',
      streamType: StreamType.youtube,
      durationSec: 260,
      genres: ['indie'],
      moods: ['chill'],
      source: MusicProviderId.youtube,
      popularity: 92,
    );
    const albumTrack = Track(
      id: 'yt-aud',
      title: 'Midnight Echo',
      artist: 'Aurora Lane',
      album: 'Neon Drift',
      artworkUrl: '',
      youtubeVideoId: 'aud12345678',
      streamType: StreamType.youtube,
      durationSec: 210,
      genres: ['indie'],
      moods: ['chill'],
      source: MusicProviderId.youtube,
      popularity: 85,
    );

    final defaultRanked = MusicApiService.rankSearchTracks(
      'Midnight Echo',
      const [videoUpload, albumTrack],
      sortByPopularity: true,
    );
    expect(defaultRanked.first.id, 'yt-aud');

    final videoRequested = MusicApiService.rankSearchTracks(
      'Midnight Echo official video',
      const [albumTrack, videoUpload],
      sortByPopularity: true,
    );
    expect(videoRequested.first.id, 'yt-vid');
  });

  test('DiagLog ring buffer caps at 150 entries, formats report, and clears', () {
    final log = DiagLog.instance;
    log.clear();
    expect(log.length, 0);
    expect(log.formatReport(), contains('empty'));

    for (var i = 0; i < 165; i++) {
      log.info('test', 'event-$i');
    }
    expect(log.length, DiagLog.maxEntries);
    expect(log.entries.first.message, 'event-15');
    expect(log.entries.last.message, 'event-164');
    expect(log.formatReport(), contains('[INFO][test] event-164'));

    log.clear();
    expect(log.length, 0);
  });

  test('historyLimitProvider paginates in 100-item pages', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(historyLimitProvider), 100);
    container.read(historyLimitProvider.notifier).loadMore();
    expect(container.read(historyLimitProvider), 200);
  });
}
