import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rivibe/core/format_utils.dart';
import 'package:rivibe/core/lyric_romanizer.dart';
import 'package:rivibe/engine/vibe_engine.dart';
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/services/account_db.dart';
import 'package:rivibe/services/app_update_service.dart';
import 'package:rivibe/services/auth_sync_service.dart';
import 'package:rivibe/services/history_storage.dart';
import 'package:rivibe/services/jam_service.dart';
import 'package:rivibe/services/local_jam_server.dart';
import 'package:rivibe/services/local_track_matcher.dart';
import 'package:rivibe/services/music_apis.dart';
import 'package:rivibe/services/native_audio_bridge.dart';
import 'package:rivibe/services/playlist_importer.dart';
import 'package:rivibe/services/seed_catalog.dart';
import 'package:rivibe/services/semantic_search_engine.dart';
import 'package:rivibe/services/storage_service.dart';
import 'package:rivibe/state/app_providers.dart';
import 'package:rivibe/state/auth_provider.dart';
import 'package:rivibe/state/library_provider.dart';
import 'package:rivibe/state/player_provider.dart';
import 'package:rivibe/state/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _UnitFakeBridge implements NativeAudioBridge {
  final StreamController<NativeAudioEvent> controller =
      StreamController<NativeAudioEvent>.broadcast();

  final List<double> seekPositions = [];
  final List<Track> playedTracks = [];
  int pauseCount = 0;
  int resumeCount = 0;
  RepeatMode? lastRepeatMode;

  final List<Map<String, dynamic>> engineConfigs = [];
  int openEqualizerCount = 0;
  bool equalizerAvailable = true;
  int clearStreamCacheCount = 0;
  final List<({String jsonPayload, String fileName})> exportedBackups = [];
  bool exportBackupResult = true;
  String? mockImportPayload;

  @override
  bool get isNativeAvailable => false;

  @override
  Stream<NativeAudioEvent> get events => controller.stream;

  List<RemotePlaylistSummary> mockSearchPlaylists = const [];
  RemotePlaylistDetail? mockPlaylistDetail;

  @override
  Future<List<Track>> searchCatalog(String query, {int limit = 14}) async => const [];

  @override
  Future<NativeSearchSummary> searchCatalogSummary(String query, {int limit = 18}) async =>
      NativeSearchSummary(tracks: await searchCatalog(query, limit: limit));

  @override
  Future<List<RemotePlaylistSummary>> searchPlaylists(String query, {int limit = 14}) async =>
      mockSearchPlaylists;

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
  Future<NativePlaybackSnapshot?> playTrack(Track track) async {
    playedTracks.add(track);
    return NativePlaybackSnapshot(
      trackId: track.id,
      isPlaying: true,
      currentTime: 0,
      duration: track.durationSec.toDouble(),
      isBuffering: false,
    );
  }

  @override
  Future<void> setUpcomingQueue(String anchorTrackId, List<Track> tracks) async {}

  @override
  Future<QueueSnapshotEvent?> playQueue({
    required String mode,
    required List<Track> tracks,
    int startIndex = 0,
    String playlistId = '',
    bool infiniteRadio = true,
    bool hideExplicit = false,
    bool keepCurrentPlayback = false,
    bool shuffle = false,
    bool alreadyShuffled = false,
    bool playWhenReady = true,
    Set<String> autoplayIds = const {},
  }) async =>
      null;

  @override
  Future<QueueSnapshotEvent?> playQueueIndex(int index) async => null;

  @override
  Future<void> skipToNext() async {}

  @override
  Future<void> skipToPrevious({bool forcePrevious = false}) async {}

  @override
  Future<void> addToQueueNative(List<Track> tracks) async {}

  @override
  Future<void> playNextNative(List<Track> tracks) async {}

  @override
  Future<void> removeFromQueueNative(int index) async {}

  @override
  Future<void> moveQueueItemNative(int fromIndex, int toIndex) async {}

  @override
  Future<void> clearUpcomingQueueNative() async {}

  @override
  Future<void> reorderUpcomingQueueNative(
    List<Track> tracks, {
    String anchorTrackId = '',
    bool? shuffle,
  }) async {}

  @override
  Future<void> setInfiniteRadioNative(bool enabled) async {}

  @override
  Future<void> setHideExplicitNative(bool enabled) async {}

  @override
  Future<QueueSnapshotEvent?> getQueueSnapshot() async => null;

  @override
  Future<void> setRepeatMode(RepeatMode mode) async {
    lastRepeatMode = mode;
  }

  @override
  Future<void> pause() async {
    pauseCount++;
  }

  @override
  Future<void> resume() async {
    resumeCount++;
  }

  @override
  Future<void> seekTo(double positionSec) async {
    seekPositions.add(positionSec);
  }

  @override
  Future<void> setVolume(double volume, {bool muted = false}) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<NativePlaybackSnapshot?> getPlaybackState() async => null;

  @override
  Future<void> minimizeApp() async {}

  @override
  Future<void> configureAudioEngine({
    required int crossfadeSec,
    required bool gapless,
    required bool skipSilence,
    required bool loudnessNormalization,
    required AudioQuality audioQuality,
    required double playbackSpeed,
    required double pitch,
    required String contentCountry,
    int bassBoostStrength = 0,
    int reverbPreset = 0,
    bool smartCrossfade = false,
  }) async {
    engineConfigs.add({
      'crossfadeSec': crossfadeSec,
      'gapless': gapless,
      'skipSilence': skipSilence,
      'loudnessNormalization': loudnessNormalization,
      'audioQuality': audioQuality,
      'playbackSpeed': playbackSpeed,
      'pitch': pitch,
      'contentCountry': contentCountry,
      'smartCrossfade': smartCrossfade,
      'bassBoostStrength': bassBoostStrength,
      'reverbPreset': reverbPreset,
    });
  }

  AudioOutputRoute currentAudioRoute = AudioOutputRoute.speaker;

  @override
  Future<AudioOutputRoute> getAudioRoute() async => currentAudioRoute;

  @override
  Future<bool> openSystemEqualizer() async {
    openEqualizerCount++;
    return equalizerAvailable;
  }

  @override
  Future<void> clearStreamCache() async {
    clearStreamCacheCount++;
  }

  @override
  Future<bool> exportBackupFile({
    required String jsonPayload,
    required String fileName,
  }) async {
    exportedBackups.add((jsonPayload: jsonPayload, fileName: fileName));
    return exportBackupResult;
  }

  @override
  Future<String?> importBackupFile() async => mockImportPayload;

  @override
  Future<Map<String, dynamic>?> fetchYoutubeMusicLyrics(String videoId) async => null;

  @override
  Future<List<ExploreCategory>> fetchExploreCategories({String? countryCode}) async => const [];

  @override
  Future<BrowseCategoryResult> fetchBrowseCategory({
    required String browseId,
    String params = '',
    String fallbackQuery = '',
    int limit = 24,
  }) async =>
      const BrowseCategoryResult();

  @override
  Future<List<HomeShelf>> fetchHomeShelves({String? countryCode}) async => const [];

  @override
  Future<RemotePlaylistDetail> fetchPlaylistTracks({
    String playlistId = '',
    String browseId = '',
    int limit = 300,
  }) async =>
      mockPlaylistDetail ?? const RemotePlaylistDetail();

  @override
  Future<List<String>> getSearchSuggestions(String query) async => const [];

  @override
  Future<ArtistProfileInfo?> fetchArtistProfile(String artistName) async => null;

  bool localPermission = false;
  List<Track> scannedLocalTracks = const [];
  final List<CachedAudioEntry> offlineCachedEntries = [];
  final List<({String trackId, int playCount, int maxCacheMb, bool pinned})> cacheRequests = [];

  @override
  Future<bool> hasLocalAudioPermission() async => localPermission;

  @override
  Future<bool> requestLocalAudioPermission() async {
    localPermission = true;
    return true;
  }

  @override
  Future<List<Track>> scanLocalAudio({int limit = 500}) async => scannedLocalTracks;

  @override
  Future<void> cacheTrackForOffline(
    Track track, {
    required int playCount,
    required int maxCacheMb,
    bool pinned = false,
  }) async {
    cacheRequests.add((
      trackId: track.id,
      playCount: playCount,
      maxCacheMb: maxCacheMb,
      pinned: pinned,
    ));
    if (!offlineCachedEntries.any((e) => e.trackId == track.id)) {
      offlineCachedEntries.add(
        CachedAudioEntry(
          trackId: track.id,
          youtubeVideoId: track.youtubeVideoId ?? '',
          title: track.title,
          artist: track.artist,
          album: track.album,
          artworkUrl: track.artworkUrl,
          durationSec: track.durationSec,
          playCount: playCount,
          lastPlayedMs: DateTime.now().millisecondsSinceEpoch,
          byteSize: 4 * 1024 * 1024,
          pinned: pinned,
          localUri: 'file:///cache/${track.id}.m4a',
        ),
      );
    }
  }

  @override
  Future<({int totalBytes, List<CachedAudioEntry> entries})> getOfflineCacheSummary() async {
    final total = offlineCachedEntries.fold<int>(0, (s, e) => s + e.byteSize);
    return (totalBytes: total, entries: List<CachedAudioEntry>.from(offlineCachedEntries));
  }

  @override
  Future<bool> removeCachedTrack(String trackId) async {
    offlineCachedEntries.removeWhere((e) => e.trackId == trackId);
    return true;
  }

  @override
  Future<bool> setCachedTrackPinned(String trackId, bool pinned) async {
    final idx = offlineCachedEntries.indexWhere((e) => e.trackId == trackId);
    if (idx < 0) return false;
    final old = offlineCachedEntries[idx];
    offlineCachedEntries[idx] = CachedAudioEntry(
      trackId: old.trackId,
      youtubeVideoId: old.youtubeVideoId,
      title: old.title,
      artist: old.artist,
      album: old.album,
      artworkUrl: old.artworkUrl,
      durationSec: old.durationSec,
      playCount: old.playCount,
      lastPlayedMs: old.lastPlayedMs,
      byteSize: old.byteSize,
      pinned: pinned,
      localUri: old.localUri,
    );
    return true;
  }

  @override
  Future<void> clearOfflineAudioCache() async {
    offlineCachedEntries.clear();
  }

  @override
  Future<Map<String, dynamic>> getAppBuildInfo() async => const {
        'versionName': '1.0.0',
        'versionCode': 3,
        'supportedAbis': ['arm64-v8a'],
      };

  @override
  Future<String> downloadAndInstallApk(String downloadUrl) async => 'installer_launched';

  final List<({String filePath, String text})> sharedImages = [];
  bool shareImageResult = true;

  @override
  Future<bool> shareImageFile({required String filePath, String text = ''}) async {
    sharedImages.add((filePath: filePath, text: text));
    return shareImageResult;
  }
}

class _UnitFakeApi extends MusicApiService {
  _UnitFakeApi(super.bridge);
  int searchCalls = 0;
  int lyricsCalls = 0;
  final List<String> recommendationSeeds = [];
  List<Track> recommendationResults = const [];
  ArtistProfileInfo? artistProfileOverride;

  @override
  Future<List<Track>> fetchDiscoveryTracks(MoodId mood) async => _sampleCatalog();

  @override
  Future<List<Track>> searchAllMusic(String query) async {
    searchCalls++;
    return _sampleCatalog();
  }

  @override
  Future<List<Track>> fetchPersonalizedRecommendations(Track seedTrack, MoodId mood) async {
    recommendationSeeds.add(seedTrack.id);
    return recommendationResults;
  }

  @override
  Future<ArtistProfileInfo> fetchArtistProfile(
    String artistName, {
    List<Track> catalogFallback = const [],
  }) async {
    final override = artistProfileOverride;
    if (override != null) return override;
    return super.fetchArtistProfile(artistName, catalogFallback: catalogFallback);
  }

  @override
  Future<Track> resolveFullSongTrack(Track track) async => track;

  @override
  Future<LyricsResult> fetchLyrics(
    String artist,
    String title, {
    String? youtubeVideoId,
    int? durationSec,
    bool forceRefresh = false,
    String? wordSyncEndpointOverride,
  }) async {
    lyricsCalls++;
    return LyricsResult(
      artist: artist,
      title: title,
      lyrics: 'Test lyrics line',
      source: 'mock',
    );
  }
}

Track _makeTrack(
  String id, {
  String title = 'Track',
  String artist = 'Artist',
  int durationSec = 200,
  List<String> genres = const ['Indie'],
  List<String> moods = const ['chill'],
  bool explicit = false,
  int popularity = 80,
}) {
  return Track(
    id: id,
    title: title,
    artist: artist,
    album: 'Test Album',
    artworkUrl: '',
    audioUrl: 'https://example.invalid/$id.mp3',
    streamType: StreamType.full,
    durationSec: durationSec,
    genres: genres,
    moods: moods,
    source: MusicProviderId.audius,
    explicit: explicit,
    popularity: popularity,
  );
}

List<Track> _sampleCatalog() => [
      _makeTrack('t-1', title: 'Rakhlo Tum Chupaake', artist: 'Arpit Bala, Adil'),
      _makeTrack('t-2', title: 'Woh', artist: 'Arpit Bala', moods: const ['late-night']),
      _makeTrack('t-3', title: 'Shaayar', artist: 'Bharat Chauhan, Seedhe Maut'),
      _makeTrack('t-4', title: '11K', artist: 'Seedhe Maut', genres: const ['Hip-Hop']),
      _makeTrack('t-5', title: 'Midnight Jazz', artist: 'Miles Davis', genres: const ['Jazz'], moods: const ['jazz']),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FormatUtils', () {
    test('formats valid, negative, and non-finite track durations safely', () {
      expect(formatDuration(double.nan), '0:00');
      expect(formatDuration(double.infinity), '0:00');
      expect(formatDuration(-12), '0:00');
      expect(formatDuration(0), '0:00');
      expect(formatDuration(185.7), '3:05');

      expect(formatTotalDuration(0), '0s');
      expect(formatTotalDuration(95), '1m 35s');
      expect(formatTotalDuration(3725), '1h 2m 5s');
    });

    test('splits collaborative artists cleanly without duplicates', () {
      expect(
        splitArtistNames('Arpit Bala, Adil & Seedhe Maut feat. Arpit Bala'),
        ['Arpit Bala', 'Adil', 'Seedhe Maut'],
      );
    });
  });

  group('VibeEngine', () {
    test('updates taste profile affinities on like, play, and skip', () {
      const initial = TasteProfile();
      final seed = _makeTrack(
        'seed-1',
        title: '11K',
        artist: 'Seedhe Maut',
        genres: const ['Hip-Hop'],
        moods: const ['workout'],
      );

      final liked = applyInteractionToTaste(initial, seed, TasteInteraction.like);
      expect(liked.likedTrackIds, contains('seed-1'));
      expect(liked.genreWeights['hip-hop'], greaterThan(1.0));
      expect(liked.artistWeights['seedhe maut'], greaterThan(1.5));

      final skipped = applyInteractionToTaste(liked, seed, TasteInteraction.skip);
      expect(skipped.dislikedTrackIds, contains('seed-1'));
      expect(skipped.artistWeights['seedhe maut']!, lessThan(liked.artistWeights['seedhe maut']!));
    });

    test('buildTrackRadioQueue puts seed first and ranks collaborative artist match higher', () {
      final catalog = _sampleCatalog();
      final seed = catalog[0]; // Arpit Bala, Adil
      final radio = buildTrackRadioQueue(seed, catalog, const TasteProfile(), limit: 10);

      expect(radio.first.id, seed.id);
      // t-2 shares artist "Arpit Bala" with "Arpit Bala, Adil"
      expect(radio[1].id, 't-2');
      // t-5 (Miles Davis / Jazz / jazz) shares no artist, genre, or mood -> excluded
      expect(radio.any((t) => t.id == 't-5'), isFalse);
    });

    test('MusicApiService.fetchPersonalizedRecommendations supplements via seed query instead of generic discovery fallback',
        () async {
      final baseHttp = MockClient(
        (_) async => http.Response(jsonEncode({'data': <dynamic>[], 'results': <dynamic>[]}), 200),
      );
      final seededBridge = _UnitFakeBridge();
      addTearDown(seededBridge.controller.close);
      final api = MusicApiService(seededBridge, baseHttp);

      final seed = _makeTrack(
        'seed-hindi',
        title: 'Vaaroon',
        artist: 'Anand Bhaskar, Romy',
        genres: const ['Hindi Pop'],
        moods: const ['feel-good'],
      );
      // Even when online iTunes/Audius return empty (count < 25), fallback must NOT
      // return unrelated static Focus/Jazz seedTracks from seed_catalog.
      final recs = await api.fetchPersonalizedRecommendations(seed, MoodId.focus);
      expect(recs.any((t) => t.source == MusicProviderId.seed), isFalse);
    });
  });

  group('PlayerNotifier & Queue Operations', () {
    late _UnitFakeBridge fakeBridge;
    late ProviderContainer container;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      fakeBridge = _UnitFakeBridge();
      container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(fakeBridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(fakeBridge)),
        ],
      );
      addTearDown(() async {
        await fakeBridge.controller.close();
        container.dispose();
      });
    });

    test('toggleShuffle reorders upcoming tracks in queue and restores original order off', () async {
      final tracks = _sampleCatalog();
      final player = container.read(playerProvider.notifier);

      await player.playTrack(tracks[0], contextTracks: tracks);
      final beforeIds = container.read(playerProvider).queue.map((t) => t.id).toList();
      expect(beforeIds, ['t-1', 't-2', 't-3', 't-4', 't-5']);
      expect(container.read(playerProvider).queueIndex, 0);

      player.toggleShuffle();
      final shuffledState = container.read(playerProvider);
      expect(shuffledState.shuffle, isTrue);
      expect(shuffledState.queue.first.id, 't-1');
      expect(
        shuffledState.queue.map((t) => t.id).toList(),
        isNot(equals(beforeIds)),
      );
      expect(shuffledState.queue.map((t) => t.id).toSet(), beforeIds.toSet());

      player.toggleShuffle();
      final restoredState = container.read(playerProvider);
      expect(restoredState.shuffle, isFalse);
      expect(restoredState.queue.map((t) => t.id).toList(), beforeIds);
    });

    test('playNext, addToQueue, moveQueueItem, and removeFromQueue maintain queueIndex accurately',
        () async {
      final tracks = _sampleCatalog();
      final player = container.read(playerProvider.notifier);
      await player.playTrack(tracks[1], contextTracks: [tracks[0], tracks[1], tracks[2]]);

      expect(container.read(playerProvider).queueIndex, 1);

      // Insert after active index 1 -> becomes index 2
      player.playNext(tracks[3]);
      expect(
        container.read(playerProvider).queue.map((t) => t.id).toList(),
        ['t-1', 't-2', 't-4', 't-3'],
      );
      expect(container.read(playerProvider).queueIndex, 1);

      // Move earlier item (index 0) past active index (1 -> 2) -> active becomes index 1 -> 0
      player.moveQueueItem(0, 2);
      expect(
        container.read(playerProvider).queue.map((t) => t.id).toList(),
        ['t-2', 't-4', 't-1', 't-3'],
      );
      expect(container.read(playerProvider).queueIndex, 0);

      // Append to end
      player.addToQueue(tracks[4]);
      expect(container.read(playerProvider).queue.last.id, 't-5');

      // Remove index 2 -> preserves active index 0
      player.removeFromQueue(2);
      expect(
        container.read(playerProvider).queue.map((t) => t.id).toList(),
        ['t-2', 't-4', 't-3', 't-5'],
      );
      expect(container.read(playerProvider).queueIndex, 0);
    });

    test('seekTo clamps out-of-range values and ignores NaN', () async {
      final track = _sampleCatalog().first; // duration 200
      final player = container.read(playerProvider.notifier);
      await player.playTrack(track, contextTracks: [track]);

      player.seekTo(double.nan);
      expect(container.read(playerProvider).currentTime, 0.0);
      expect(fakeBridge.seekPositions, isEmpty);

      player.seekTo(99999);
      expect(container.read(playerProvider).currentTime, 200.0);
      expect(fakeBridge.seekPositions.last, 200.0);

      player.seekTo(-25);
      expect(container.read(playerProvider).currentTime, 0.0);
      expect(fakeBridge.seekPositions.last, 0.0);
    });

    test('startTrackRadio seeds queue from active track', () async {
      final catalog = _sampleCatalog();
      container.read(libraryProvider.notifier).registerTracks(catalog);
      final player = container.read(playerProvider.notifier);

      await player.startTrackRadio(catalog[2]);
      final st = container.read(playerProvider);
      expect(st.queue.first.id, 't-3');
      expect(st.queueIndex, 0);
      expect(st.queue.length, greaterThanOrEqualTo(4));
    });

    test('LibraryNotifier memoizes homeTracks and debounces rapid search keystrokes', () async {
      final api = _UnitFakeApi(fakeBridge);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final debouncedContainer = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(fakeBridge),
          musicApiServiceProvider.overrideWithValue(api),
        ],
      );
      addTearDown(debouncedContainer.dispose);

      final lib = debouncedContainer.read(libraryProvider.notifier);
      final catalog = _sampleCatalog();
      lib.registerTracks(catalog);
      final homeBefore = debouncedContainer.read(libraryProvider).homeTracks;

      // Re-registering identical tracks must keep homeTracks memoized (no re-sort/reallocation)
      lib.registerTracks(catalog);
      final homeAfter = debouncedContainer.read(libraryProvider).homeTracks;
      expect(identical(homeBefore, homeAfter), isTrue);

      // Typing 3 characters within < 280ms triggers only 1 debounced network search
      lib.setSearchQuery('s');
      lib.setSearchQuery('sh');
      lib.setSearchQuery('sha');
      expect(api.searchCalls, 0);
      await Future<void>.delayed(const Duration(milliseconds: 340));
      expect(api.searchCalls, 1);
      expect(debouncedContainer.read(libraryProvider).searchQuery, 'sha');
    });

    test('auto-extends queue after ending the last song using the first song played as seed',
        () async {
      final api = _UnitFakeApi(fakeBridge);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tailContainer = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(fakeBridge),
          musicApiServiceProvider.overrideWithValue(api),
        ],
      );
      addTearDown(tailContainer.dispose);

      final firstSong = _makeTrack('q-1', title: 'First Seed Song', artist: 'Arpit Bala');
      final middleAndLast = [
        _makeTrack('q-2', title: 'Queue Song 2', artist: 'Artist B'),
        _makeTrack('q-3', title: 'Queue Song 3', artist: 'Artist C'),
        _makeTrack('q-4', title: 'Queue Song 4', artist: 'Artist D'),
        _makeTrack('q-5', title: 'Queue Song 5', artist: 'Artist E'),
        _makeTrack('q-6', title: 'Last Queue Song', artist: 'Artist F'),
      ];
      final initialQueue = [firstSong, ...middleAndLast];
      final simTracks = [
        _makeTrack('sim-1', title: 'Similar 1', artist: 'Arpit Bala'),
        _makeTrack('sim-2', title: 'Similar 2', artist: 'Arpit Bala'),
        _makeTrack('sim-3', title: 'Similar 3', artist: 'Seedhe Maut'),
        _makeTrack('sim-4', title: 'Similar 4', artist: 'Arpit Bala'),
      ];
      api.recommendationResults = simTracks;

      final player = tailContainer.read(playerProvider.notifier);
      // Play the first song inside a multi-song context queue
      await player.playTrack(firstSong, contextTracks: initialQueue);
      expect(tailContainer.read(playerProvider).queue.length, 6);

      // Jump to the last song while deferring pre-fetch so ending triggers immediate extension
      player.setInfiniteRadio(false);
      await player.playQueueIndex(5);
      expect(tailContainer.read(playerProvider).currentTrack?.id, 'q-6');
      player.setInfiniteRadio(true);
      expect(api.recommendationSeeds, isEmpty);

      // Native playback finishes the last song in the queue
      fakeBridge.controller.add(const PlaybackEndedEvent('q-6'));
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final extendedState = tailContainer.read(playerProvider);
      expect(api.recommendationSeeds, ['q-1']);
      expect(extendedState.queue.length, greaterThanOrEqualTo(10));
      expect(extendedState.queueIndex, 6);
      expect(extendedState.currentTrack?.id, 'sim-1');
    });

    test('playTrack & endless extension keep unrelated Focus/Piano catalog tracks out of Up Next',
        () async {
      final api = _UnitFakeApi(fakeBridge);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final simContainer = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(fakeBridge),
          musicApiServiceProvider.overrideWithValue(api),
        ],
      );
      addTearDown(simContainer.dispose);

      final activeSong = _makeTrack(
        'v-1',
        title: 'Vaaroon',
        artist: 'Romy',
        genres: const ['Bollywood'],
        moods: const ['romantic'],
      );
      final unrelatedFocus = _makeTrack(
        'focus-piano',
        title: 'Deep Focus Music for Studying',
        artist: 'Greenred Productions',
        genres: const ['Ambient Piano'],
        moods: const ['focus'],
      );
      final relatedSong = _makeTrack(
        'v-2',
        title: 'Kesariya',
        artist: 'Romy, Arijit',
        genres: const ['Bollywood'],
        moods: const ['romantic'],
      );

      // Register both unrelated Focus track and related track into library catalog
      simContainer.read(libraryProvider.notifier).registerTracks([unrelatedFocus, relatedSong]);
      api.recommendationResults = [relatedSong];

      final player = simContainer.read(playerProvider.notifier);
      await player.playTrack(activeSong);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final queueIds = simContainer.read(playerProvider).queue.map((t) => t.id).toSet();
      expect(queueIds, containsAll(['v-1', 'v-2']));
      expect(queueIds.contains('focus-piano'), isFalse);
    });

    test('LibraryNotifier loads matchedArtistProfile and prioritizes artist songs on artist query',
        () async {
      final api = _UnitFakeApi(fakeBridge);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final artistContainer = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(fakeBridge),
          musicApiServiceProvider.overrideWithValue(api),
        ],
      );
      addTearDown(artistContainer.dispose);

      final lib = artistContainer.read(libraryProvider.notifier);
      lib.registerTracks(_sampleCatalog());

      lib.setSearchQuery('Arpit Bala');
      await Future<void>.delayed(const Duration(milliseconds: 360));

      final st = artistContainer.read(libraryProvider);
      expect(st.matchedArtistProfile, isNotNull);
      expect(st.matchedArtistProfile!.name, 'Arpit Bala');
      expect(
        st.matchedArtistProfile!.topTracks.map((t) => t.id),
        containsAll(['t-1', 't-2']),
      );
      expect(st.isLoadingArtistProfile, isFalse);
    });
  });

  group('PlayerSettings, Storage Backup & SettingsProvider (M1)', () {
    test('PlayerSettings clamps bounds, computes pitchRatio, and migrates partial JSON safely', () {
      const defaults = PlayerSettings();
      expect(defaults.crossfadeSec, 0);
      expect(defaults.gapless, isTrue);
      expect(defaults.skipSilence, isFalse);
      expect(defaults.loudnessNormalization, isFalse);
      expect(defaults.audioQuality, AudioQuality.auto);
      expect(defaults.playbackSpeed, 1.0);
      expect(defaults.pitchSemitones, 0);
      expect(defaults.pitchRatio, 1.0);
      expect(defaults.contentCountry, 'AUTO');

      final clamped = defaults.copyWith(
        crossfadeSec: 99,
        playbackSpeed: 4.5,
        pitchSemitones: -12,
        lyricsFontScale: 0.2,
        contentCountry: ' in ',
      );
      expect(clamped.crossfadeSec, 12);
      expect(clamped.playbackSpeed, 2.0);
      expect(clamped.pitchSemitones, -6);
      expect(clamped.pitchRatio, closeTo(math.pow(2.0, -6 / 12.0), 0.0001));
      expect(clamped.lyricsFontScale, 0.85);
      expect(clamped.contentCountry, 'IN');

      // Backwards-compatible migration from empty/partial/invalid JSON
      final migrated = PlayerSettings.fromJson({
        'crossfadeSec': -5,
        'playbackSpeed': double.nan,
        'contentCountry': '123',
        'audioQuality': 'medium',
      });
      expect(migrated.crossfadeSec, 0);
      expect(migrated.playbackSpeed, 1.0);
      expect(migrated.contentCountry, 'AUTO');
      expect(migrated.audioQuality, AudioQuality.medium);
      expect(migrated.dynamicAlbumTint, isTrue);
      expect(migrated.lyricsAutoLoad, isTrue);

      // Non-finite numbers and mismatched JSON field types must fall back safely without throwing
      final nonFinite = PlayerSettings.fromJson({
        'version': double.nan,
        'crossfadeSec': double.nan,
        'playbackSpeed': double.infinity,
        'pitchSemitones': double.negativeInfinity,
        'lyricsFontScale': double.nan,
      });
      expect(nonFinite.version, 1);
      expect(nonFinite.crossfadeSec, 0);
      expect(nonFinite.playbackSpeed, 1.0);
      expect(nonFinite.pitchSemitones, 0);
      expect(nonFinite.lyricsFontScale, 1.15);

      final wrongTypes = PlayerSettings.fromJson({
        'version': '1',
        'crossfadeSec': '5',
        'playbackSpeed': '1.25',
        'pitchSemitones': <dynamic>[],
        'lyricsFontScale': <String, dynamic>{},
        'gapless': 'false',
        'skipSilence': 'true',
        'audioQuality': 42,
        'contentCountry': ['IN'],
      });
      expect(wrongTypes.version, 1);
      expect(wrongTypes.crossfadeSec, 0);
      expect(wrongTypes.playbackSpeed, 1.0);
      expect(wrongTypes.pitchSemitones, 0);
      expect(wrongTypes.lyricsFontScale, 1.15);
      expect(wrongTypes.gapless, isTrue);
      expect(wrongTypes.skipSilence, isFalse);
      expect(wrongTypes.audioQuality, AudioQuality.auto);
      expect(wrongTypes.contentCountry, 'AUTO');
    });

    test('StorageService persists PlayerSettings and validates rivibe_backup_v1 export/import',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);

      const customSettings = PlayerSettings(
        crossfadeSec: 6,
        skipSilence: true,
        loudnessNormalization: true,
        audioQuality: AudioQuality.high,
        playbackSpeed: 1.25,
        pitchSemitones: 2,
        contentCountry: 'IN',
        hideExplicit: true,
      );
      await storage.savePlayerSettings(customSettings);
      expect(storage.loadPlayerSettings(), customSettings);

      final customTrack = _makeTrack('yt-exp-1', title: 'Exported Track', artist: 'Tester');
      await storage.saveTracksCache([customTrack]);
      await storage.savePlaylists([
        ...storage.loadPlaylists(),
        Playlist(
          id: 'pl-custom-1',
          name: 'Night Drive',
          description: 'Roadtrip',
          coverUrl: '',
          trackIds: const ['yt-exp-1'],
          createdAt: 123456,
        ),
      ]);
      await storage.saveApiVault(const ApiVault(backendUrl: 'https://sync.example.com'));

      final exported = storage.exportBackupJson(
        playHistory: const [
          {'id': 'h-1', 'trackId': 'yt-exp-1'},
        ],
      );
      final decodedExport = jsonDecode(exported) as Map<String, dynamic>;
      expect(decodedExport['schema'], StorageService.backupSchema);
      expect((decodedExport['playHistory'] as List).length, 1);

      // Restore into a fresh SharedPreferences instance
      SharedPreferences.setMockInitialValues({});
      final freshPrefs = await SharedPreferences.getInstance();
      final freshStorage = StorageService(freshPrefs);

      await expectLater(
        () => freshStorage.importBackupJson('{"schema":"other","version":1}'),
        throwsFormatException,
      );
      await expectLater(
        () => freshStorage.importBackupJson('{"schema":"rivibe_backup_v1","version":"1"}'),
        throwsFormatException,
      );
      await expectLater(
        () => freshStorage.importBackupJson('{not-json'),
        throwsFormatException,
      );

      // Atomic rollback: pre-existing settings remain untouched if a later nested section fails
      const initialSettings = PlayerSettings(crossfadeSec: 4, audioQuality: AudioQuality.medium);
      await freshStorage.savePlayerSettings(initialSettings);

      final malformedTasteBackup = jsonEncode({
        'schema': StorageService.backupSchema,
        'version': 1,
        'settings': {'crossfadeSec': 9, 'audioQuality': 'high'},
        'tasteProfile': {
          'version': 1,
          'genreWeights': {'indie': 'not-a-number'},
        },
      });
      await expectLater(
        () => freshStorage.importBackupJson(malformedTasteBackup),
        throwsFormatException,
      );
      expect(freshStorage.loadPlayerSettings(), initialSettings);

      final malformedPlaylistBackup = jsonEncode({
        'schema': StorageService.backupSchema,
        'version': 1,
        'settings': {'crossfadeSec': 11, 'audioQuality': 'low'},
        'tasteProfile': const TasteProfile(displayName: 'New Listener').toJson(),
        'playlists': [
          {'id': 'pl-1', 'name': 'Test', 'createdAt': 'bad-timestamp'},
        ],
      });
      await expectLater(
        () => freshStorage.importBackupJson(malformedPlaylistBackup),
        throwsFormatException,
      );
      expect(freshStorage.loadPlayerSettings(), initialSettings);

      final importResult = await freshStorage.importBackupJson(exported);
      expect(importResult.restoredSettings, isTrue);
      expect(importResult.playlistCount, 2);
      expect(importResult.trackCount, 1);
      expect(importResult.playHistoryCount, 1);
      expect(freshStorage.loadPlayerSettings(), customSettings);
      expect(freshStorage.loadApiVault().backendUrl, 'https://sync.example.com');
      expect(freshStorage.loadSavedTracks().any((t) => t.id == 'yt-exp-1'), isTrue);
    });

    test('SettingsNotifier syncs engine-only fields, filters explicit tracks, and respects lyricsAutoLoad & dedup',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fakeBridge = _UnitFakeBridge();
      final fakeApi = _UnitFakeApi(fakeBridge);
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(fakeBridge),
          musicApiServiceProvider.overrideWithValue(fakeApi),
        ],
      );
      addTearDown(() async {
        await fakeBridge.controller.close();
        container.dispose();
      });

      // Reading playerProvider triggers eager settings initialization + microtask sync
      final player = container.read(playerProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      expect(fakeBridge.engineConfigs.length, 1);

      var libraryRebuildCount = 0;
      container.listen<LibraryState>(libraryProvider, (_, _) {
        libraryRebuildCount++;
      });

      final settingsNotifier = container.read(settingsProvider.notifier);
      // UI-only changes must NOT trigger native engine sync or library rebuilds
      settingsNotifier.setDynamicAlbumTint(false);
      settingsNotifier.setLyricsFontScale(1.2);
      settingsNotifier.setPauseListenHistory(true);
      await Future<void>.delayed(Duration.zero);
      expect(fakeBridge.engineConfigs.length, 1);
      expect(libraryRebuildCount, 0);

      // Engine changes must sync pitchRatio to native bridge without rebuilding library
      settingsNotifier.setCrossfadeSec(5);
      settingsNotifier.setPitchSemitones(3);
      expect(fakeBridge.engineConfigs.length, 3);
      expect(fakeBridge.engineConfigs.last['crossfadeSec'], 5);
      expect(
        fakeBridge.engineConfigs.last['pitch'] as double,
        closeTo(math.pow(2.0, 3 / 12.0), 0.0001),
      );
      expect(libraryRebuildCount, 0);

      // Hide explicit filters homeTracks and searchResults via hideExplicit listener
      final lib = container.read(libraryProvider.notifier);
      final cleanTrack = _makeTrack('clean-1', title: 'Clean Song', explicit: false);
      final explicitTrack = _makeTrack('exp-1', title: 'Explicit Song', explicit: true);
      lib.registerTracks([cleanTrack, explicitTrack]);
      expect(
        container.read(libraryProvider).homeTracks.any((t) => t.id == 'exp-1'),
        isTrue,
      );

      settingsNotifier.setHideExplicit(true);
      expect(
        container.read(libraryProvider).homeTracks.any((t) => t.id == 'exp-1'),
        isFalse,
      );

      // lyricsAutoLoad = false skips auto-fetch until force: true
      final callsBefore = fakeApi.lyricsCalls;
      settingsNotifier.setLyricsAutoLoad(false);
      await player.playTrack(cleanTrack, contextTracks: [cleanTrack, explicitTrack]);
      await Future<void>.delayed(Duration.zero);
      expect(fakeApi.lyricsCalls, callsBefore);

      await player.loadLyricsForCurrentTrack(force: true);
      expect(fakeApi.lyricsCalls, callsBefore + 1);

      // TrackAutoAdvancedEvent dedup guard prevents duplicate playCount increment
      fakeBridge.controller.add(
        const TrackAutoAdvancedEvent(trackId: 'exp-1', previousTrackId: 'clean-1'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(playerProvider).queueIndex, 1);
      final playsAfterFirst =
          container.read(libraryProvider).tasteProfile.playCounts['exp-1'] ?? 0;

      // Duplicate event for same trackId + queueIndex must be ignored
      fakeBridge.controller.add(
        const TrackAutoAdvancedEvent(trackId: 'exp-1', previousTrackId: 'clean-1'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(libraryProvider).tasteProfile.playCounts['exp-1'],
        playsAfterFirst,
      );
    });
  });

  group('HistoryStorage & Pause Listen History (M2)', () {
    test('supports insert, fetchAll, fetchSince, deleteEntry, clear & legacy migration', () async {
      final history = HistoryStorage.inMemory();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final twoDaysAgo = nowMs - const Duration(days: 2).inMilliseconds;

      await history.insert(
        PlayHistoryEntry(
          trackId: 't-old',
          title: 'Older Track',
          artist: 'Artist A',
          artworkUrl: '',
          durationSec: 180,
          playedAtMs: twoDaysAgo,
          listenedSec: 180,
          sourceType: 'stream',
        ),
      );
      await history.insert(
        PlayHistoryEntry(
          trackId: 't-new',
          title: 'Recent Track',
          artist: 'Artist B',
          artworkUrl: '',
          durationSec: 200,
          playedAtMs: nowMs,
          listenedSec: 120,
          sourceType: 'local',
        ),
      );

      final all = await history.fetchAll();
      expect(all.map((e) => e.trackId).toList(), ['t-new', 't-old']);

      final sinceOneDay = await history.fetchSince(
        nowMs - const Duration(days: 1).inMilliseconds,
      );
      expect(sinceOneDay.map((e) => e.trackId).toList(), ['t-new']);

      await history.deleteEntry(all.first);
      expect((await history.fetchAll()).map((e) => e.trackId).toList(), ['t-old']);

      await history.clear();
      expect(await history.fetchAll(), isEmpty);

      // Legacy migration populates once when empty and skips on second call
      final migratedFirst = await history.migrateFromRecentTracks(_sampleCatalog().take(2).toList());
      expect(migratedFirst, isTrue);
      expect((await history.fetchAll()).length, 2);

      final migratedSecond = await history.migrateFromRecentTracks(_sampleCatalog());
      expect(migratedSecond, isFalse);
    });

    test('pauseListenHistory prevents appending new tracks to recentTrackIds', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final bridge = _UnitFakeBridge();
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(bridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(bridge)),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        ],
      );
      addTearDown(() async {
        await bridge.controller.close();
        container.dispose();
      });

      final tracks = _sampleCatalog();
      final lib = container.read(libraryProvider.notifier);
      final settings = container.read(settingsProvider.notifier);

      lib.recordPlay(tracks[0]);
      expect(container.read(libraryProvider).tasteProfile.recentTrackIds, ['t-1']);

      settings.setPauseListenHistory(true);
      lib.recordPlay(tracks[1]);
      expect(container.read(libraryProvider).tasteProfile.recentTrackIds, ['t-1']);
    });
  });

  group('Search Ranking, Artist Disambiguation & History Seek Tracking', () {
    test('rankSearchTracks prioritizes famous official hits ahead of unrequested covers', () {
      const cover = Track(
        id: 'cover-1',
        title: 'Kesariya (Fingerstyle Guitar Cover)',
        artist: 'Acoustic Channel',
        album: 'Covers',
        artworkUrl: '',
        audioUrl: 'https://example.invalid/cover.mp3',
        streamType: StreamType.full,
        durationSec: 190,
        genres: ['Pop'],
        moods: ['chill'],
        source: MusicProviderId.audius,
        popularity: 45,
      );
      const slowed = Track(
        id: 'slowed-1',
        title: 'Kesariya (Slowed + Reverb)',
        artist: 'Lofi Flips',
        album: 'Flips',
        artworkUrl: '',
        audioUrl: 'https://example.invalid/slowed.mp3',
        streamType: StreamType.full,
        durationSec: 230,
        genres: ['Pop'],
        moods: ['chill'],
        source: MusicProviderId.audius,
        popularity: 40,
      );
      const official = Track(
        id: 'off-1',
        title: 'Kesariya',
        artist: 'Arijit Singh, Pritam',
        album: 'Brahmastra',
        artworkUrl: '',
        youtubeVideoId: 'BddP6PYo2gs',
        streamType: StreamType.youtube,
        durationSec: 268,
        genres: ['Bollywood'],
        moods: ['for-you'],
        source: MusicProviderId.youtube,
        popularity: 95,
      );

      final rankedDefault = MusicApiService.rankSearchTracks('Kesariya', [cover, slowed, official]);
      expect(rankedDefault.first.id, 'off-1');

      final rankedSlowed = MusicApiService.rankSearchTracks(
        'Kesariya slowed reverb',
        [cover, official, slowed],
      );
      expect(rankedSlowed.first.id, 'slowed-1');
    });

    test('song title query skips false Artist card while artist query selects matched artist',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final bridge = _UnitFakeBridge();
      final fakeApi = _UnitFakeApi(bridge)
        ..artistProfileOverride = ArtistProfileInfo(
          name: 'Seedhe Maut',
          subtitle: 'Hip-Hop Duo',
          bio: 'Seedhe Maut bio',
          artworkUrl: '',
          genres: const ['Hip-Hop'],
          topTracks: _sampleCatalog().where((t) => t.artist.contains('Seedhe Maut')).toList(),
        );
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(bridge),
          musicApiServiceProvider.overrideWithValue(fakeApi),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        ],
      );
      addTearDown(() async {
        await bridge.controller.close();
        container.dispose();
      });

      final lib = container.read(libraryProvider.notifier);
      // Wait past seed init
      await Future<void>.delayed(Duration.zero);

      lib.setSearchQuery('Shaayar');
      await Future<void>.delayed(const Duration(milliseconds: 360));
      expect(container.read(libraryProvider).matchedArtistProfile, isNull);

      lib.setSearchQuery('Seedhe Maut');
      await Future<void>.delayed(const Duration(milliseconds: 360));
      expect(container.read(libraryProvider).matchedArtistProfile?.name, 'Seedhe Maut');
    });

    test('history records listen progress even when user seeks forward before skipping', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final bridge = _UnitFakeBridge();
      final history = HistoryStorage.inMemory();
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(bridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(bridge)),
          historyStorageProvider.overrideWithValue(history),
        ],
      );
      addTearDown(() async {
        await bridge.controller.close();
        container.dispose();
      });

      final tracks = _sampleCatalog();
      final player = container.read(playerProvider.notifier);
      await player.playTrack(tracks[0], contextTracks: tracks);

      bridge.controller.add(
        const PlaybackStateEvent(
          NativePlaybackSnapshot(
            trackId: 't-1',
            isPlaying: true,
            currentTime: 26.0,
            duration: 210.0,
            isBuffering: false,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      await player.nextTrack();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final rows = await history.fetchAll();
      expect(rows.any((r) => r.trackId == 't-1' && r.listenedSec >= 26), isTrue);
    });
  });

  group('AccountDb & Auth Sync Persistence', () {
    test('rejects duplicate email / bad password and restores playlists & likes per user',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final bridge = _UnitFakeBridge();
      final accountDb = AccountDb.inMemory();
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(bridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(bridge)),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
          accountDbProvider.overrideWithValue(accountDb),
        ],
      );
      addTearDown(() async {
        await bridge.controller.close();
        container.dispose();
      });

      final auth = container.read(authProvider.notifier);
      final lib = container.read(libraryProvider.notifier);

      expect(
        await auth.signUp(
          displayName: 'Aarav',
          email: 'aarav@rivibe.app',
          password: 'password1',
        ),
        isTrue,
      );
      expect(
        await auth.signUp(
          displayName: 'Duplicate',
          email: 'aarav@rivibe.app',
          password: 'password2',
        ),
        isFalse,
      );

      final track = _sampleCatalog().first;
      lib.createPlaylist('Gym Hits', initialTrack: track);
      lib.toggleLike(track);
      await auth.syncNow();
      await auth.signOut();

      expect(container.read(libraryProvider).playlists.any((p) => p.name == 'Gym Hits'), isFalse);

      expect(await auth.login(email: 'aarav@rivibe.app', password: 'wrong'), isFalse);
      expect(await auth.login(email: 'aarav@rivibe.app', password: 'password1'), isTrue);

      final restoredLib = container.read(libraryProvider);
      expect(restoredLib.playlists.any((p) => p.name == 'Gym Hits'), isTrue);
      expect(restoredLib.tasteProfile.likedTrackIds, contains(track.id));
    });
  });

  group('Local Phone Music & Smart Most-Listened Offline Cache', () {
    test('requests permission, scans local tracks, and auto-caches stream after minPlays',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final bridge = _UnitFakeBridge()
        ..scannedLocalTracks = [
          const Track(
            id: 'local-101',
            title: 'Voice Memo Song',
            artist: 'Phone Artist',
            album: 'Device Music',
            artworkUrl: '',
            audioUrl: 'content://media/external/audio/media/101',
            streamType: StreamType.full,
            durationSec: 195,
            genres: ['Local'],
            moods: ['for-you'],
            source: MusicProviderId.local,
          ),
        ];

      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(bridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(bridge)),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
          accountDbProvider.overrideWithValue(AccountDb.inMemory()),
        ],
      );
      addTearDown(() async {
        await bridge.controller.close();
        container.dispose();
      });

      final lib = container.read(libraryProvider.notifier);
      final player = container.read(playerProvider.notifier);

      // Scan device local audio
      final ok = await lib.requestAndScanLocalMusic();
      expect(ok, isTrue);
      expect(container.read(libraryProvider).localTracks.length, 1);
      expect(container.read(libraryProvider).localTracks.first.id, 'local-101');

      // 1st listen >= 15s -> playCount = 1 (below default threshold 2 -> NOT cached yet)
      final tracks = _sampleCatalog();
      await player.playTrack(tracks[0], contextTracks: tracks);
      bridge.controller.add(
        const PlaybackStateEvent(
          NativePlaybackSnapshot(
            trackId: 't-1',
            isPlaying: true,
            currentTime: 20.0,
            duration: 210.0,
            isBuffering: false,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await player.nextTrack();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(bridge.cacheRequests, isEmpty);

      // 2nd listen >= 15s -> playCount = 2 -> triggers automatic offline caching!
      await player.playTrack(tracks[0], contextTracks: tracks);
      bridge.controller.add(
        const PlaybackStateEvent(
          NativePlaybackSnapshot(
            trackId: 't-1',
            isPlaying: true,
            currentTime: 22.0,
            duration: 210.0,
            isBuffering: false,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await player.nextTrack();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(bridge.cacheRequests.length, 1);
      expect(bridge.cacheRequests.first.trackId, 't-1');
      expect(container.read(libraryProvider).cachedEntries.first.trackId, 't-1');
    });

    test('AppUpdateService selects device ABI APK and compares releases cleanly', () async {
      expect(AppUpdateService.compareSemver('v1.0.2', '1.0.1'), greaterThan(0));
      expect(AppUpdateService.compareSemver('1.0.0', '1.0.0'), 0);

      final bridge = _UnitFakeBridge();
      addTearDown(bridge.controller.close);
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'tag_name': 'v1.1.0',
            'name': 'RiVibe v1.1.0',
            'published_at': '2026-12-01T00:00:00Z',
            'assets': [
              {
                'name': 'rivibe-android-universal.apk',
                'browser_download_url': 'https://github.com/Xani113/Rivibe/releases/latest/download/rivibe-android-universal.apk',
                'size': 40000000,
              },
              {
                'name': 'rivibe-android.apk',
                'browser_download_url': 'https://github.com/Xani113/Rivibe/releases/latest/download/rivibe-android.apk',
                'size': 21000000,
              },
            ],
          }),
          200,
        );
      });

      final service = AppUpdateService(bridge, httpClient: client);
      final update = await service.checkForUpdate();
      expect(update.hasUpdate, isTrue);
      expect(update.assetName, 'rivibe-android.apk');
      expect(await service.downloadAndInstall(update), 'installer_launched');

      final debugClient = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'tag_name': 'latest',
            'name': 'RiVibe Latest Android APK',
            'body': 'Automated build [build:55] [signing:debug].',
            'assets': [
              {
                'name': 'rivibe-android.apk',
                'browser_download_url': 'https://github.com/Xani113/Rivibe/releases/latest/download/rivibe-android.apk',
                'size': 21000000,
              },
            ],
          }),
          200,
        );
      });
      final debugCheck = await AppUpdateService(bridge, httpClient: debugClient).checkForUpdate();
      expect(debugCheck.isDebugSigned, isTrue);
      expect(debugCheck.hasUpdate, isFalse);
    });

    test('MusicApiService.fetchArtistImageUrl resolves and caches artist photos', () async {
      final bridge = _UnitFakeBridge();
      addTearDown(bridge.controller.close);
      var deezerHits = 0;
      final client = MockClient((req) async {
        final u = req.url.toString();
        if (u.contains('api.deezer.com/search/artist')) {
          deezerHits += 1;
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'name': 'The Local Train',
                  'picture_medium': 'https://cdn-images.dzcdn.net/images/artist/local-train/250x250.jpg',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final api = MusicApiService(bridge, client);
      final img1 = await api.fetchArtistImageUrl('The Local Train');
      final img2 = await api.fetchArtistImageUrl('The Local Train');
      expect(img1, 'https://cdn-images.dzcdn.net/images/artist/local-train/250x250.jpg');
      expect(img2, img1);
      expect(deezerHits, 1);
    });

    test('AccountDb recovery vault restores accounts + playlists across fresh DB wipe', () async {
      final oldDb = AccountDb.inMemory();
      final user = await oldDb.signUp(
        displayName: 'Sanidhya',
        email: 'sanidhya@rivibe.app',
        password: 'mypassword',
      );
      await oldDb.saveSnapshot(
        userId: user.id,
        tasteProfile: const TasteProfile(likedTrackIds: ['t-1']),
        playlists: [
          ...defaultPlaylists,
          const Playlist(
            id: 'pl-custom-1',
            name: 'Post Reinstall Favorites',
            description: 'Saved across uninstall',
            coverUrl: '',
            trackIds: ['t-1'],
            createdAt: 1000,
          ),
        ],
        tracks: _sampleCatalog().take(1).toList(),
      );

      final exported = await oldDb.exportVaultMap();

      // Simulate fresh install after uninstall
      final freshDb = AccountDb.inMemory();
      expect(
        () => freshDb.login(email: 'sanidhya@rivibe.app', password: 'mypassword'),
        throwsA(
          predicate<AccountAuthException>(
            (e) => e.message.contains('No account found for "sanidhya@rivibe.app"'),
          ),
        ),
      );

      final count = await freshDb.importVaultMap(exported);
      expect(count, 1);
      final restoredUser = await freshDb.login(
        email: 'sanidhya@rivibe.app',
        password: 'mypassword',
      );
      expect(restoredUser.displayName, 'Sanidhya');
      final snap = await freshDb.loadSnapshot(restoredUser.id);
      expect(snap?.tasteProfile.likedTrackIds, contains('t-1'));
      expect(snap?.playlists.any((p) => p.name == 'Post Reinstall Favorites'), isTrue);
    });

    test('Search ranks songs and artists by popularity cleanly', () {
      const lessPopular = Track(
        id: 'yt-low',
        title: 'Love Story Demo',
        artist: 'Indie Cover Band',
        album: 'Covers',
        artworkUrl: '',
        youtubeVideoId: 'low1',
        streamType: StreamType.youtube,
        durationSec: 200,
        genres: ['Pop'],
        moods: ['for-you'],
        source: MusicProviderId.youtube,
        popularity: 42,
      );
      const viralHit = Track(
        id: 'yt-high',
        title: 'Love Story',
        artist: 'Taylor Swift',
        album: 'Fearless',
        artworkUrl: '',
        youtubeVideoId: 'high1',
        streamType: StreamType.youtube,
        durationSec: 235,
        genres: ['Pop'],
        moods: ['for-you'],
        source: MusicProviderId.youtube,
        popularity: 98,
      );
      const midHit = Track(
        id: 'yt-mid',
        title: 'Love Story Live',
        artist: 'Taylor Swift',
        album: 'Tour',
        artworkUrl: '',
        youtubeVideoId: 'mid1',
        streamType: StreamType.youtube,
        durationSec: 240,
        genres: ['Pop'],
        moods: ['for-you'],
        source: MusicProviderId.youtube,
        popularity: 85,
      );

      final sortedSongs = MusicApiService.rankSearchTracks(
        'Love',
        [lessPopular, midHit, viralHit],
        sortByPopularity: true,
      );
      expect(sortedSongs.map((t) => t.id), ['yt-high', 'yt-mid', 'yt-low']);

      final sortedArtists = MusicApiService.rankArtistsByPopularity(
        query: 'Love',
        tracks: [lessPopular, midHit, viralHit],
      );
      expect(sortedArtists.first.name, 'Taylor Swift');
      expect(sortedArtists.first.tracks.length, 2);
      expect(sortedArtists.first.popularityScore, greaterThan(sortedArtists.last.popularityScore));
    });

    test('HistoryStorage classifies HTTPS Audius streams as stream rather than local & AuthSync preserves preferredMood',
        () async {
      final hist = HistoryStorage.inMemory();
      final httpsStreamTrack = _makeTrack(
        'aud-stream',
        title: 'Streamed Track',
        artist: 'Audius Artist',
      );
      const localTrack = Track(
        id: 'loc-1',
        title: 'Offline File',
        artist: 'Device Artist',
        album: 'Downloads',
        artworkUrl: '',
        audioUrl: 'file:///storage/emulated/0/Music/track.mp3',
        streamType: StreamType.full,
        durationSec: 190,
        genres: ['Acoustic'],
        moods: ['chill'],
        source: MusicProviderId.local,
      );

      final migrated = await hist.migrateFromRecentTracks([httpsStreamTrack, localTrack]);
      expect(migrated, isTrue);
      final entries = await hist.fetchAll();
      final byId = {for (final e in entries) e.trackId: e};
      expect(byId['aud-stream']?.sourceType, 'stream');
      expect(byId['loc-1']?.sourceType, 'local');

      Map<String, dynamic>? pushedBody;
      final mockClient = MockClient((req) async {
        if (req.method == 'PUT' && req.url.path.endsWith('/api/library')) {
          pushedBody = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        if (req.method == 'GET' && req.url.path.endsWith('/api/library')) {
          return http.Response(
            jsonEncode({
              'snapshot': {
                'displayName': 'Manoj',
                'genreWeights': <String, num>{},
                'artistWeights': <String, num>{},
                'moodWeights': <String, num>{},
                'likedTracks': <dynamic>[],
                'dislikedTrackIds': <dynamic>[],
                'recentTrackIds': <dynamic>[],
                'seedArtists': <dynamic>[],
                'preferredMood': 'late-night',
              },
              'playlists': <dynamic>[],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final sync = AuthSyncService(AccountDb.inMemory(), mockClient);
      const account = UserAccount(
        id: 'u-1',
        email: 'manoj@rivibe.app',
        displayName: 'Manoj',
        createdAtMs: 1,
        remoteToken: 'tok-123',
      );
      await sync.saveSnapshot(
        account: account,
        tasteProfile: const TasteProfile(preferredMood: MoodId.lateNight),
        playlists: defaultPlaylists,
        catalogTracks: const [],
        backendUrl: 'https://rivibe.example.com',
      );
      expect(pushedBody?['preferredMood'], 'late-night');

      final loaded = await sync.loadSnapshot(
        account: account,
        backendUrl: 'https://rivibe.example.com',
      );
      expect(loaded?.tasteProfile.preferredMood, MoodId.lateNight);
    });

    test('MusicApiService.buildUnifiedSearchResults ranks prefix popular artist + hits together Spotify-style',
        () {
      final tracks = [
        const Track(
          id: 't-cover',
          title: 'Post Cover Acoustic',
          artist: 'Cover Studio',
          album: 'Covers',
          artworkUrl: '',
          youtubeVideoId: 'c1',
          streamType: StreamType.youtube,
          durationSec: 180,
          genres: ['Acoustic'],
          moods: ['chill'],
          source: MusicProviderId.youtube,
          popularity: 70,
        ),
        const Track(
          id: 't-circles',
          title: 'Circles',
          artist: 'Post Malone',
          album: "Hollywood's Bleeding",
          artworkUrl: '',
          youtubeVideoId: 'c2',
          streamType: StreamType.youtube,
          durationSec: 215,
          genres: ['Pop'],
          moods: ['for-you'],
          source: MusicProviderId.youtube,
          popularity: 98,
        ),
        const Track(
          id: 't-poster',
          title: 'poster boy',
          artist: '2hollis',
          album: 'boy',
          artworkUrl: '',
          youtubeVideoId: 'c3',
          streamType: StreamType.youtube,
          durationSec: 165,
          genres: ['Electronic'],
          moods: ['workout'],
          source: MusicProviderId.youtube,
          popularity: 92,
        ),
      ];

      final unified = MusicApiService.buildUnifiedSearchResults(
        query: 'post',
        tracks: tracks,
      );

      expect(unified.first, isA<UnifiedArtistSearchItem>());
      expect((unified.first as UnifiedArtistSearchItem).artist.name, 'Post Malone');
      final trackIds = unified.whereType<UnifiedTrackSearchItem>().map((i) => i.track.id).toList();
      expect(trackIds.take(2), containsAll(['t-circles', 't-poster']));
      expect(trackIds.last, 't-cover');
    });

    test('MusicApiService.cleanArtistBio removes Wikipedia Creative Commons attribution footer', () {
      const raw = 'Mohammed Irfan is an Indian playback singer.\n\n'
          'From Wikipedia (https://en.wikipedia.org/wiki/Mohamme...) under Creative Commons Attribution CC-BY-SA 3.0 (http://creativecommons.org/licenses/b...)';
      expect(
        MusicApiService.cleanArtistBio(raw),
        'Mohammed Irfan is an Indian playback singer.',
      );
      expect(
        MusicApiService.cleanArtistBio('Pritam Chakraborty is a composer.'),
        'Pritam Chakraborty is a composer.',
      );
      expect(
        MusicApiService.normalizeArtistAvatarUrl(
          'https://lh3.googleusercontent.com/abc=w1920-h800-p-l90-rj',
        ),
        'https://lh3.googleusercontent.com/abc=w544-h544-p-l90-rj',
      );
    });

    test('MusicApiService.fetchArtistImageUrl prefers exact Deezer match and never falls back to wrong artist',
        () async {
      final mockClient = MockClient((req) async {
        final uri = req.url;
        if (uri.host == 'api.deezer.com') {
          final q = uri.queryParameters['q'] ?? '';
          if (q == 'Harshit Saxena') {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'name': 'Harshit Saxena',
                    'nb_fan': 634,
                    'picture_big': 'https://cdn-images.dzcdn.net/images/artist/harshit/500x500.jpg',
                  },
                  {
                    'name': 'Arijit Singh',
                    'nb_fan': 234182,
                    'picture_big': 'https://cdn-images.dzcdn.net/images/artist/arijit/500x500.jpg',
                  },
                ],
              }),
              200,
            );
          }
          // Missing target: Deezer returns unrelated popular artists + a blank /artist// entry
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'name': 'Unknown Artist',
                  'nb_fan': 0,
                  'picture_big': 'https://cdn-images.dzcdn.net/images/artist//500x500-000000-80-0-0.jpg',
                },
                {
                  'name': 'Arijit Singh',
                  'nb_fan': 234182,
                  'picture_big': 'https://cdn-images.dzcdn.net/images/artist/arijit/500x500.jpg',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final api = MusicApiService(_UnitFakeBridge(), mockClient);
      expect(
        await api.fetchArtistImageUrl('Harshit Saxena'),
        'https://cdn-images.dzcdn.net/images/artist/harshit/500x500.jpg',
      );
      // Must NOT return Arijit Singh's photo for an unmatched artist
      expect(await api.fetchArtistImageUrl('Obscure Local Singer'), '');
    });

    test('MusicApiService.fetchArtistImageUrl rejects non-musician Wiki false matches like husband containing band',
        () async {
      final mockClient = MockClient((req) async {
        if (req.url.host == 'en.wikipedia.org' && !req.url.path.contains('(')) {
          return http.Response(
            jsonEncode({
              'type': 'standard',
              'title': 'John Sample',
              'description': 'politician and author',
              'extract': 'John Sample is known as the husband of a mayor.',
              'thumbnail': {'source': 'https://upload.wikimedia.org/wrong.jpg'},
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final api = MusicApiService(_UnitFakeBridge(), mockClient);
      expect(await api.fetchArtistImageUrl('John Sample'), '');
    });

    test('SemanticSearchEngine resolves "Blinding Lites" typo and ranks late-night coding vibe via 16D cosine similarity',
        () {
      final typoResult = SemanticSearchEngine.analyzeAndRank(
        query: 'Blinding Lites',
        tracks: _sampleCatalog(),
        userPlaylists: defaultPlaylists,
        exploreCategories: MusicApiService.defaultExploreCategories,
      );
      expect(typoResult.correctedQuery, 'Blinding Lights');
      expect(typoResult.topResult?.title, 'Blinding Lights');
      expect(typoResult.artists.any((a) => a.name == 'The Weeknd'), isTrue);

      final vibeResult = SemanticSearchEngine.analyzeAndRank(
        query: '',
        vibeQuery: 'lofi music for late night coding',
        tracks: _sampleCatalog(),
        userPlaylists: defaultPlaylists,
        exploreCategories: MusicApiService.defaultExploreCategories,
      );
      expect(vibeResult.songs.first.track.title, 'Midnight Terminal');
      expect(vibeResult.songs.first.vectorSimilarity, greaterThan(0.85));
      expect(vibeResult.playlists.isNotEmpty, isTrue);

      // Non-lexicon phrases must remain separable instead of collapsing to 1.0 similarity
      final artistVec = SemanticSearchEngine.encodeTextToVector('Taylor Swift');
      final catVec = SemanticSearchEngine.encodeTextToVector('Devotional Mix');
      expect(SemanticSearchEngine.cosineSimilarity(artistVec, catVec), lessThan(0.95));
    });

    test('PlayerSettings.autoplayEnabled persists, migrates safely, and affects equality', () {
      const defaults = PlayerSettings();
      expect(defaults.autoplayEnabled, isTrue);

      final disabled = defaults.copyWith(autoplayEnabled: false);
      expect(disabled.autoplayEnabled, isFalse);
      expect(disabled == defaults, isFalse);
      expect(disabled.hashCode == defaults.hashCode, isFalse);

      final roundTrip = PlayerSettings.fromJson(disabled.toJson());
      expect(roundTrip, disabled);
      expect(PlayerSettings.fromJson(const {}).autoplayEnabled, isTrue);
    });

    test('PlayerNotifier rolling window trims played history and 30s negative skip pivots Autoplay away from skipped genre',
        () async {
      final localBridge = _UnitFakeBridge();
      addTearDown(localBridge.controller.close);
      final api = _UnitFakeApi(localBridge);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final qContainer = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(localBridge),
          musicApiServiceProvider.overrideWithValue(api),
        ],
      );
      addTearDown(qContainer.dispose);

      // Register rich catalog spanning Hip-Hop, Indie, and EDM so 30s skip can pivot away from EDM
      final edmSeeded = [
        _makeTrack('auto-edm-1', title: 'Neon Pulse', artist: 'DJ Synth', genres: const ['EDM'], moods: const ['party']),
        _makeTrack('auto-edm-2', title: 'Drop Zone', artist: 'DJ Bass', genres: const ['EDM'], moods: const ['workout']),
        _makeTrack('auto-indie-1', title: 'Sunset Drive', artist: 'Arpit Bala', genres: const ['Indie'], moods: const ['chill']),
        _makeTrack('auto-indie-2', title: 'Rooftop Tape', artist: 'Arpit Bala', genres: const ['Indie'], moods: const ['late-night']),
      ];
      qContainer.read(libraryProvider.notifier).registerTracks(edmSeeded);

      // Long initial history of 16 tracks + jump to index 14 so rolling extension trims far-past played items
      final longHistory = [
        for (var i = 0; i < 16; i++)
          _makeTrack('hist-$i', title: 'History $i', artist: 'Arpit Bala', genres: const ['Indie']),
      ];
      api.recommendationResults = edmSeeded;

      final player = qContainer.read(playerProvider.notifier);
      await player.playTrack(longHistory.first, contextTracks: longHistory);
      player.setInfiniteRadio(false);
      await player.playQueueIndex(14);
      player.setInfiniteRadio(true);

      // Finish hist-14 -> only 1 upcoming item (hist-15), triggering rolling top-up & trim
      localBridge.controller.add(const PlaybackEndedEvent('hist-14'));
      await Future<void>.delayed(const Duration(milliseconds: 80));

      var state = qContainer.read(playerProvider);
      expect(state.queueIndex, 8);
      expect(state.autoplayTrackIds, containsAll(['auto-edm-1', 'auto-indie-1']));
      // hist-0 was trimmed from far-past history while index stays consistent
      expect(state.queue.any((t) => t.id == 'hist-0'), isFalse);

      // Add an explicit user track -> must insert BEFORE the first upcoming Autoplay track
      final explicitPick = _makeTrack('explicit-1', title: 'User Pick', artist: 'Seedhe Maut');
      player.addToQueue(explicitPick);
      // Promoting an upcoming Autoplay track to explicit queue must strip the duplicate tail copy
      player.addToQueue(edmSeeded[3]);
      state = qContainer.read(playerProvider);
      expect(state.queue.where((t) => t.id == edmSeeded[3].id).length, 1);
      final firstAutoIdx = state.queue.indexWhere(
        (t) => state.autoplayTrackIds.contains(t.id),
        state.queueIndex + 1,
      );
      final explicitIdx = state.queue.indexWhere((t) => t.id == 'explicit-1');
      expect(explicitIdx, greaterThan(state.queueIndex));
      expect(explicitIdx, lessThan(firstAutoIdx));
      expect(state.autoplayTrackIds.contains('explicit-1'), isFalse);

      // Jump onto an EDM Autoplay track, play only 5 seconds (< 30s), then skip -> negative reward
      final edmPlayIdx = state.queue.indexWhere((t) => t.id == 'auto-edm-1');
      await player.playQueueIndex(edmPlayIdx);
      localBridge.controller.add(
        PlaybackStateEvent(
          const NativePlaybackSnapshot(
            trackId: 'auto-edm-1',
            isPlaying: true,
            currentTime: 5.0,
            duration: 200.0,
            isBuffering: false,
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await player.nextTrack(userSkipped: true);

      final afterSkipState = qContainer.read(playerProvider);
      expect(qContainer.read(libraryProvider).tasteProfile.dislikedTrackIds, contains('auto-edm-1'));
      final upcomingIds = afterSkipState.queue
          .skip(afterSkipState.queueIndex + 1)
          .where((t) => afterSkipState.autoplayTrackIds.contains(t.id))
          .map((t) => t.id)
          .toList();
      // Indie recommendations should outrank remaining EDM track after skipping EDM < 30s
      if (upcomingIds.contains('auto-indie-1') && upcomingIds.contains('auto-edm-2')) {
        expect(upcomingIds.indexOf('auto-indie-1'), lessThan(upcomingIds.indexOf('auto-edm-2')));
      }
      expect(afterSkipState.queue.any((t) => t.id == 'explicit-1'), isTrue);
    });

    test('Phase 1: Audio presets, Bluetooth route switching, and track intro/outro trim auto-advance',
        () async {
      final phase1Bridge = _UnitFakeBridge();
      addTearDown(phase1Bridge.controller.close);
      final api = _UnitFakeApi(phase1Bridge);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final pContainer = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(phase1Bridge),
          musicApiServiceProvider.overrideWithValue(api),
        ],
      );
      addTearDown(pContainer.dispose);

      final settingsNotifier = pContainer.read(settingsProvider.notifier);
      settingsNotifier.saveDeviceProfile(
        AudioOutputRoute.bluetooth,
        const DeviceAudioProfile(
          preset: AudioEffectPreset.slowedReverb,
          crossfadeSec: 6,
          loudnessNormalization: true,
          bassBoostStrength: 420,
          reverbPreset: 4,
        ),
      );

      final t1 = _makeTrack('trim-1', title: 'Skit Track', artist: 'Artist One', durationSec: 180);
      final t2 = _makeTrack('trim-2', title: 'Next Cut', artist: 'Artist One', durationSec: 180);
      settingsNotifier.setTrackTrim('trim-1', const TrackTrimRange(startSec: 12.0, endSec: 60.0));

      final player = pContainer.read(playerProvider.notifier);
      await player.playTrack(t1, contextTracks: [t1, t2]);

      // Start trim should have seeked immediately to 12.0s
      expect(phase1Bridge.seekPositions, contains(12.0));

      // Emitting Bluetooth route change switches native engine profile automatically
      phase1Bridge.controller.add(const AudioRouteChangedEvent(AudioOutputRoute.bluetooth));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(pContainer.read(playerProvider).activeAudioRoute, AudioOutputRoute.bluetooth);
      expect(phase1Bridge.engineConfigs.last['bassBoostStrength'], 420);
      expect(phase1Bridge.engineConfigs.last['reverbPreset'], 4);
      expect(phase1Bridge.engineConfigs.last['playbackSpeed'], closeTo(0.85, 0.01));

      // Hitting trim.endSec triggers automatic advance to trim-2
      phase1Bridge.controller.add(
        PlaybackStateEvent(
          const NativePlaybackSnapshot(
            trackId: 'trim-1',
            isPlaying: true,
            currentTime: 61.0,
            duration: 180.0,
            isBuffering: false,
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(pContainer.read(playerProvider).currentTrack?.id, 'trim-2');
    });

    test('Phase 2: Blocklist filtering, Studio Audio Enforcer, energy drift, and match explanations',
        () async {
      const studioTrack = Track(
        id: 'p2-studio',
        title: 'Midnight Echoes',
        artist: 'Prateek Kuhad',
        album: 'Studio Album',
        artworkUrl: '',
        audioUrl: 'https://example.invalid/studio.mp3',
        streamType: StreamType.full,
        durationSec: 210,
        genres: ['Indie'],
        moods: ['chill'],
        source: MusicProviderId.audius,
      );
      const energeticStudioTrack = Track(
        id: 'p2-energy',
        title: 'Electric Pulse',
        artist: 'The Weeknd',
        album: 'After Hours',
        artworkUrl: '',
        audioUrl: 'https://example.invalid/energy.mp3',
        streamType: StreamType.full,
        durationSec: 200,
        genres: ['EDM', 'Dance'],
        moods: ['workout'],
        source: MusicProviderId.audius,
      );
      const fanUploadTrack = Track(
        id: 'p2-slowed',
        title: 'Midnight Echoes (Slowed + Reverb 8D Cover)',
        artist: 'Bedroom Flipz',
        album: 'Reuploads',
        artworkUrl: '',
        audioUrl: 'https://example.invalid/slowed.mp3',
        streamType: StreamType.full,
        durationSec: 245,
        genres: ['Indie'],
        moods: ['chill'],
        source: MusicProviderId.audius,
      );

      expect(isStudioAudioTrack(studioTrack), isTrue);
      expect(isStudioAudioTrack(fanUploadTrack), isFalse);

      const blockedTaste = TasteProfile(
        blockedArtists: ['Bedroom Flipz'],
        blockedKeywords: ['slowed'],
      );
      expect(isTrackBlocked(fanUploadTrack, blockedTaste), isTrue);
      expect(isTrackBlocked(studioTrack, blockedTaste), isFalse);

      // Studio-only rankRecommendations filters out fan uploads
      final studioOnlyRanked = rankRecommendations(
        [fanUploadTrack, studioTrack, energeticStudioTrack],
        const TasteProfile(),
        studioAudioOnly: true,
        limit: 10,
      );
      expect(studioOnlyRanked.map((s) => s.track.id), isNot(contains('p2-slowed')));

      // Positive energy bias promotes energeticStudioTrack over calm studioTrack
      final highEnergyRanked = rankRecommendations(
        [studioTrack, energeticStudioTrack],
        const TasteProfile(),
        energyBias: 0.9,
        limit: 10,
      );
      expect(highEnergyRanked.first.track.id, 'p2-energy');

      final reasons = explainTrackMatch(
        studioTrack,
        const TasteProfile(
          genreWeights: {'indie': 4.0},
          artistWeights: {'prateek kuhad': 4.0},
        ),
        seedTrack: const Track(
          id: 'p2-seed',
          title: 'Kasoor',
          artist: 'Prateek Kuhad',
          album: 'Kasoor',
          artworkUrl: '',
          audioUrl: 'https://example.invalid/seed.mp3',
          streamType: StreamType.full,
          durationSec: 198,
          genres: ['Indie'],
          moods: ['chill'],
          source: MusicProviderId.audius,
        ),
      );
      expect(reasons, isNotEmpty);

      // LibraryNotifier blockArtist / addBlockedKeyword persist & prune home tracks
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final p2Bridge = _UnitFakeBridge();
      addTearDown(p2Bridge.controller.close);
      final p2Container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(p2Bridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(p2Bridge)),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        ],
      );
      addTearDown(p2Container.dispose);

      final libNotifier = p2Container.read(libraryProvider.notifier);
      libNotifier.registerTracks([studioTrack, fanUploadTrack, energeticStudioTrack]);
      libNotifier.blockArtist('The Weeknd');
      libNotifier.addBlockedKeyword('8D Cover');
      final tasteAfter = p2Container.read(libraryProvider).tasteProfile;
      expect(tasteAfter.blockedArtists, contains('The Weeknd'));
      expect(tasteAfter.blockedKeywords, contains('8D Cover'));
      expect(
        p2Container.read(libraryProvider).homeTracks.any((t) => t.id == 'p2-energy'),
        isFalse,
      );
    });

    test('Phase 3: LyricRomanizer transliterates Devanagari, Gurmukhi, Hangul & Kana', () {
      expect(LyricRomanizer.hasNonLatinScript('Hello World'), isFalse);
      expect(LyricRomanizer.hasNonLatinScript('दिल की बात'), isTrue);

      final hindi = LyricRomanizer.romanize('दिल की बात');
      expect(hindi.toLowerCase(), contains('dil'));
      expect(hindi.toLowerCase(), contains('baat'));

      final punjabi = LyricRomanizer.romanize('ਸਤ ਸ੍ਰੀ ਅਕਾਲ');
      expect(punjabi.toLowerCase(), contains('sat'));

      final korean = LyricRomanizer.romanize('사랑해');
      expect(korean.toLowerCase(), contains('saranghae'));

      final japanese = LyricRomanizer.romanize('さくら きょう');
      expect(japanese.toLowerCase(), contains('sakura'));
      expect(japanese.toLowerCase(), contains('kyou'));
    });

    test('Phase 4: LocalTrackMatcher prefers local copy & PlaylistImporter parses URL/text',
        () async {
      const online = Track(
        id: 'audius-abc1234',
        title: 'Kesariya (Official Video)',
        artist: 'Arijit Singh, Pritam',
        album: 'Brahmastra',
        artworkUrl: '',
        audioUrl: 'https://example.invalid/kesariya.mp3',
        streamType: StreamType.full,
        durationSec: 268,
        genres: ['Bollywood'],
        moods: ['chill'],
        source: MusicProviderId.audius,
      );
      const localFlac = Track(
        id: 'local-99',
        title: 'Kesariya',
        artist: 'Arijit Singh',
        album: 'Local Library',
        artworkUrl: '',
        audioUrl: 'file:///storage/emulated/0/Music/kesariya.flac',
        streamType: StreamType.full,
        durationSec: 266,
        genres: ['Local'],
        moods: ['all'],
        source: MusicProviderId.local,
      );

      final matched = LocalTrackMatcher.findBestLocalMatch(online, [localFlac]);
      expect(matched?.id, 'local-99');

      expect(
        PlaylistImporter.extractYouTubePlaylistId(
          'https://music.youtube.com/playlist?list=PL1234567890ABCD',
        ),
        'PL1234567890ABCD',
      );
      final parsed = PlaylistImporter.parseTracklistLines(
        '1. Kesariya - Arijit Singh\n- Blinding Lights — The Weeknd\n1. Kesariya - Arijit Singh\n',
      );
      expect(parsed, ['Kesariya Arijit Singh', 'Blinding Lights The Weeknd']);

      final p4Bridge = _UnitFakeBridge();
      addTearDown(p4Bridge.controller.close);
      p4Bridge.localPermission = true;
      p4Bridge.scannedLocalTracks = [localFlac];
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final p4Container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(p4Bridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(p4Bridge)),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        ],
      );
      addTearDown(p4Container.dispose);
      await Future<void>.delayed(Duration.zero);

      await p4Container.read(libraryProvider.notifier).refreshLocalMusic();
      await p4Container.read(playerProvider.notifier).playTrack(online, contextTracks: [online]);
      expect(p4Bridge.playedTracks.last.source, MusicProviderId.local);
      expect(p4Bridge.playedTracks.last.id, 'local-99');

      final imported = await PlaylistImporter.importFromInput(
        'Shaayar - Seedhe Maut\nBlinding Lights - The Weeknd',
        customName: 'Roadtrip Import',
        api: _UnitFakeApi(p4Bridge),
      );
      expect(imported.suggestedTitle, 'Roadtrip Import');
      expect(imported.tracks, isNotEmpty);
    });

    test('Phase 5: JamNotifier starts host session, ingests guest requests & syncs host queue',
        () async {
      final p5Bridge = _UnitFakeBridge();
      addTearDown(p5Bridge.controller.close);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveApiVault(const ApiVault(backendUrl: 'https://jam.rivibe.test'));

      var patchCalled = false;
      var deleteCalled = false;
      final mockClient = MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/api/jam') {
          return http.Response(
            jsonEncode({
              'code': 'RV7K2P',
              'hostSecret': 'secret-host-12345',
              'sharePath': '/jam/RV7K2P',
            }),
            201,
          );
        }
        if (req.method == 'GET' && req.url.path == '/api/jam/RV7K2P') {
          return http.Response(
            jsonEncode({
              'session': {
                'code': 'RV7K2P',
                'hostName': 'Manik',
                'currentTrack': null,
                'queue': [],
                'contributions': [
                  {
                    'id': 'contrib-1',
                    'guestName': 'Kabir',
                    'addedAt': 1700000000000,
                    'track': {
                      'id': 'jam-guest-1',
                      'title': 'Midnight City',
                      'artist': 'M83',
                      'album': 'Hurry Up',
                      'artworkUrl': '',
                      'audioUrl': null,
                      'streamType': 'none',
                      'durationSec': 243,
                      'genres': ['Synthpop'],
                      'moods': ['late-night'],
                      'source': 'seed',
                    },
                  }
                ],
                'updatedAt': 1700000000000,
              }
            }),
            200,
          );
        }
        if (req.method == 'PATCH' && req.url.path == '/api/jam/RV7K2P') {
          patchCalled = true;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['consumedContributionIds'], ['contrib-1']);
          return http.Response(jsonEncode({'session': {'code': 'RV7K2P'}}), 200);
        }
        if (req.method == 'DELETE' && req.url.path == '/api/jam/RV7K2P') {
          deleteCalled = true;
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response('Not found', 404);
      });

      final p5Container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          nativeAudioBridgeProvider.overrideWithValue(p5Bridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(p5Bridge)),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
          jamServiceProvider.overrideWithValue(JamService(client: mockClient)),
        ],
      );
      addTearDown(p5Container.dispose);
      await Future<void>.delayed(Duration.zero);

      final jam = p5Container.read(jamProvider.notifier);
      final started = await jam.startJam(hostName: 'Manik');
      expect(started, isTrue);
      expect(p5Container.read(jamProvider).code, 'RV7K2P');

      await jam.syncNow();
      expect(patchCalled, isTrue);
      expect(p5Container.read(jamProvider).guestTracksAdded, 1);
      expect(
        p5Container.read(playerProvider).queue.any((t) => t.id == 'jam-guest-1'),
        isTrue,
      );

      await jam.endJam();
      expect(deleteCalled, isTrue);
      expect(p5Container.read(jamProvider).isActive, isFalse);

      // Zero-config LocalJamServer starts on device HTTP port and ingests guest requests
      final localServer = LocalJamServer();
      final queuedGuests = <({String guestName, Track track})>[];
      final localApi = _UnitFakeApi(p5Bridge);
      final startedLocal = await localServer.start(
        api: localApi,
        bindAddress: InternetAddress.loopbackIPv4,
        readSnapshot: () => (
          hostName: 'Manik Local',
          currentTrack: _makeTrack('loc-now', title: 'Kar Agomon', artist: 'Artist'),
          queue: const [],
        ),
        onGuestTrack: (guest, t) => queuedGuests.add((guestName: guest, track: t)),
      );
      addTearDown(localServer.stop);

      await HttpOverrides.runWithHttpOverrides(() async {
        final client = http.Client();
        try {
          final base = 'http://127.0.0.1:${localServer.port}';
          final htmlRes = await client.get(Uri.parse('$base/jam/${startedLocal.code}'));
          expect(htmlRes.statusCode, 200);
          expect(htmlRes.body, contains(startedLocal.code));

          final stateRes = await client.get(
            Uri.parse('$base/api/jam/state?code=${startedLocal.code}'),
          );
          expect(stateRes.statusCode, 200);
          expect(jsonDecode(stateRes.body)['currentTrack']['title'], 'Kar Agomon');

          final addRes = await client.post(
            Uri.parse('$base/api/jam/add'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'code': startedLocal.code,
              'guestName': 'Riya',
              'track': JamService.trackToCloudJson(
                _makeTrack('guest-loc-1', title: 'Tum Se Hi', artist: 'Mohit Chauhan'),
              ),
            }),
          );
          expect(addRes.statusCode, 201);
          expect(queuedGuests.single.guestName, 'Riya');
          expect(queuedGuests.single.track.title, 'Tum Se Hi');
        } finally {
          client.close();
        }
      }, _RealLocalHttpOverrides());
    });

    test('Playlist Search merges local & remote playlists, and Importer handles Spotify & 109+ songs',
        () async {
      final bridge = _UnitFakeBridge()
        ..mockSearchPlaylists = const [
          RemotePlaylistSummary(
            id: 'PL_remote_1',
            title: 'Late Night Bollywood Drive',
            subtitle: 'Playlist • RiVibe',
            artworkUrl: '',
            browseId: 'VLPL_remote_1',
            playlistId: 'PL_remote_1',
          ),
        ]
        ..mockPlaylistDetail = RemotePlaylistDetail(
          title: 'Massive 109 Mix',
          tracks: [
            for (var i = 1; i <= 109; i++)
              _makeTrack('big-$i', title: 'Track $i', artist: 'Artist $i'),
          ],
        );
      addTearDown(bridge.controller.close);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(bridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(bridge)),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        ],
      );
      addTearDown(container.dispose);
      await Future<void>.delayed(Duration.zero);

      final lib = container.read(libraryProvider.notifier);
      lib.createPlaylist('Midnight Bollywood Cuts');
      lib.setSearchQuery('Bollywood');
      await Future<void>.delayed(const Duration(milliseconds: 340));

      final searchPls = container.read(libraryProvider).searchPlaylists;
      expect(searchPls.any((p) => p.title == 'Midnight Bollywood Cuts'), isTrue);
      expect(searchPls.any((p) => p.title == 'Late Night Bollywood Drive'), isTrue);

      // 109-track YouTube playlist imports all 109 tracks (not capped at 40)
      final bigYtImport = await PlaylistImporter.importFromInput(
        'https://music.youtube.com/playlist?list=PL1234567890BIGLIST',
        api: _UnitFakeApi(bridge),
      );
      expect(bigYtImport.tracks.length, 109);

      // Spotify embed HTML parsing & resolution without API key
      expect(
        PlaylistImporter.extractSpotifyPlaylistId(
          'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc',
        ),
        '37i9dQZF1DXcBWIGoYBM5M',
      );
      final mockSpotifyClient = MockClient((req) async {
        expect(req.url.toString(), contains('open.spotify.com/embed/playlist/37i9dQZF1DXcBWIGoYBM5M'));
        final nextData = jsonEncode({
          'props': {
            'pageProps': {
              'state': {
                'data': {
                  'entity': {
                    'name': 'Spotify Favorites',
                    'trackList': [
                      {'title': 'Shaayar', 'subtitle': 'Seedhe Maut'},
                      {'title': 'Blinding Lights', 'subtitle': 'The Weeknd'},
                    ],
                  },
                },
              },
            },
          },
        });
        return http.Response(
          '<html><head></head><body><script id="__NEXT_DATA__" type="application/json">$nextData</script></body></html>',
          200,
        );
      });

      final spotifyImport = await PlaylistImporter.importFromInput(
        'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=share',
        api: _UnitFakeApi(bridge),
        httpClient: mockSpotifyClient,
      );
      expect(spotifyImport.suggestedTitle, 'Spotify Favorites');
      expect(spotifyImport.tracks, isNotEmpty);

      // Plain-text batch parser handles > 100 lines cleanly (109 lines)
      final lines109 = [for (var i = 1; i <= 109; i++) '$i. Song $i - Artist $i'].join('\n');
      expect(PlaylistImporter.parseTracklistLines(lines109).length, 109);

      // Strict artist accuracy: ignores higher-index cover / slowed versions and picks exact artist
      final accuracyApi = _PerQueryFakeApi(
        bridge,
        byQuery: {
          'tum hi ho arijit singh': [
            _makeTrack('cov-1', title: 'Tum Hi Ho (Lofi Cover)', artist: 'Neha Kakkar', durationSec: 210),
            _makeTrack('slow-1', title: 'Tum Hi Ho (Slowed + Reverb)', artist: 'Arijit Singh', durationSec: 300),
            const Track(
              id: 'orig-1',
              title: 'Tum Hi Ho (From "Aashiqui 2")',
              artist: 'Arijit Singh, Mithoon',
              album: 'Aashiqui 2',
              artworkUrl: '',
              youtubeVideoId: 'orig-yt-1',
              streamType: StreamType.youtube,
              durationSec: 262,
              genres: ['Bollywood'],
              moods: ['chill'],
              source: MusicProviderId.youtube,
            ),
          ],
          'arijit singh tum hi ho': [
            const Track(
              id: 'orig-1',
              title: 'Tum Hi Ho (From "Aashiqui 2")',
              artist: 'Arijit Singh, Mithoon',
              album: 'Aashiqui 2',
              artworkUrl: '',
              youtubeVideoId: 'orig-yt-1',
              streamType: StreamType.youtube,
              durationSec: 262,
              genres: ['Bollywood'],
              moods: ['chill'],
              source: MusicProviderId.youtube,
            ),
          ],
        },
      );

      final exactArtistClient = MockClient((_) async {
        final nextData = jsonEncode({
          'props': {
            'pageProps': {
              'state': {
                'data': {
                  'entity': {
                    'name': 'Exact Artist Check',
                    'trackList': [
                      {'title': 'Tum Hi Ho', 'subtitle': 'Arijit Singh', 'duration': 262000},
                    ],
                  },
                },
              },
            },
          },
        });
        return http.Response(
          '<script id="__NEXT_DATA__" type="application/json">$nextData</script>',
          200,
        );
      });

      final exactImport = await PlaylistImporter.importFromInput(
        'https://open.spotify.com/playlist/37i9dQZF1DX0XUfTFmNBRM',
        api: accuracyApi,
        httpClient: exactArtistClient,
      );
      expect(exactImport.tracks.length, 1);
      expect(exactImport.tracks.single.id, 'orig-1');

      // Reversed "Artist - Song" plain text also selects exact artist
      final reversedImport = await PlaylistImporter.importFromInput(
        'Arijit Singh - Tum Hi Ho',
        api: accuracyApi,
      );
      expect(reversedImport.tracks.single.id, 'orig-1');

      // Playlist embeds full Track objects & never loses 109 tracks even after 300+ catalog floods + restart
      SharedPreferences.setMockInitialValues({});
      final persistPrefs = await SharedPreferences.getInstance();
      final pBridge1 = _UnitFakeBridge();
      addTearDown(pBridge1.controller.close);
      final c1 = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(persistPrefs)),
          nativeAudioBridgeProvider.overrideWithValue(pBridge1),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(pBridge1)),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        ],
      );
      await Future<void>.delayed(Duration.zero);

      final bigTracks = [
        for (var i = 1; i <= 109; i++)
          _makeTrack('keep-$i', title: 'Keep Song $i', artist: 'Artist $i'),
      ];
      final lib1 = c1.read(libraryProvider.notifier);
      final created = lib1.createPlaylistWithTracks('109 Survivor', bigTracks);
      // Flood catalog with 350 unrelated tracks that would previously evict playlist items
      lib1.registerTracks([
        for (var i = 1; i <= 350; i++)
          _makeTrack('flood-$i', title: 'Flood $i', artist: 'Other $i'),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 950));
      c1.dispose();

      final pBridge2 = _UnitFakeBridge();
      addTearDown(pBridge2.controller.close);
      final c2 = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(persistPrefs)),
          nativeAudioBridgeProvider.overrideWithValue(pBridge2),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(pBridge2)),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        ],
      );
      addTearDown(c2.dispose);
      await Future<void>.delayed(Duration.zero);

      final reloadedPl = c2.read(libraryProvider).playlists.firstWhere((p) => p.id == created.id);
      expect(reloadedPl.trackIds.length, 109);
      expect(reloadedPl.tracks.length, 109);
      for (final id in reloadedPl.trackIds) {
        expect(c2.read(libraryProvider).catalog.any((t) => t.id == id), isTrue);
      }
    });

    test('search suppresses fake verified artists, noisy channel wrappers, and singles in playlists', () async {
      final results = MusicApiService.buildUnifiedSearchResults(
        query: 'Alfaaz',
        tracks: [
          _makeTrack('t-1', title: 'Alfaaz', artist: 'Hamza Malik & Zain Zohaib', popularity: 90),
          _makeTrack('t-2', title: 'Alfaaz', artist: 'Alfaaz Music', popularity: 88),
          _makeTrack('t-3', title: 'Laal Pari', artist: 'Yo Yo Honey Singh, Alfaaz', popularity: 92),
        ],
      );

      final artistRows = results.whereType<UnifiedArtistSearchItem>().toList();
      // Noisy uploader variant like "Alfaaz Music" must never appear as a fake verified artist.
      expect(artistRows.any((a) => a.artist.name == 'Alfaaz Music'), isFalse);
      // Unverified synthetic buckets must never get verified badge.
      for (final row in artistRows) {
        expect(row.artist.isVerified, isFalse);
      }

      // Only verified ArtistProfileInfo promotes a verified artist badge.
      final verifiedResults = MusicApiService.buildUnifiedSearchResults(
        query: 'Alfaaz',
        tracks: [
          _makeTrack('t-3', title: 'Laal Pari', artist: 'Yo Yo Honey Singh, Alfaaz', popularity: 92),
        ],
        matchedProfile: const ArtistProfileInfo(
          name: 'Alfaaz',
          subtitle: '2.1M monthly audience',
          bio: 'Punjabi singer',
          artworkUrl: 'https://cdn-images.dzcdn.net/images/artist/alfaaz/500x500-000000-80-0-0.jpg',
          genres: ['Punjabi'],
          topTracks: [],
          monthlyAudience: '2.1M monthly audience',
          isVerified: true,
        ),
      );
      final verifiedAlfaaz = verifiedResults.whereType<UnifiedArtistSearchItem>().single;
      expect(verifiedAlfaaz.artist.name, 'Alfaaz');
      expect(verifiedAlfaaz.artist.isVerified, isTrue);

      // When a trending exact-title song exists by another artist, the song must
      // outrank the colliding artist profile (Mochy/YTMusic-style exact match).
      final collidingResults = MusicApiService.buildUnifiedSearchResults(
        query: 'Alfaaz',
        tracks: [
          _makeTrack('t-1', title: 'Alfaaz', artist: 'Hamza Malik, Zain Zohaib', popularity: 90),
          _makeTrack('t-3', title: 'Laal Pari', artist: 'Yo Yo Honey Singh, Alfaaz', popularity: 92),
        ],
        matchedProfile: const ArtistProfileInfo(
          name: 'Alfaaz',
          subtitle: '2.1M monthly audience',
          bio: 'Punjabi singer',
          artworkUrl: 'https://cdn-images.dzcdn.net/images/artist/alfaaz/500x500-000000-80-0-0.jpg',
          genres: ['Punjabi'],
          topTracks: [],
          monthlyAudience: '2.1M monthly audience',
          isVerified: true,
        ),
      );
      expect(collidingResults.first, isA<UnifiedTrackSearchItem>());
      expect((collidingResults.first as UnifiedTrackSearchItem).track.id, 't-1');
      expect(collidingResults[1], isA<UnifiedArtistSearchItem>());
      expect((collidingResults[1] as UnifiedArtistSearchItem).artist.name, 'Alfaaz');

      // Playlist search filter rejects singles/albums
      expect(
        MusicApiService.isPlaylistSummary(
          const RemotePlaylistSummary(
            id: 's1',
            title: 'Alfaaz - Acoustic',
            subtitle: 'Single • Hamza Malik',
            browseId: 'MPREb_abc',
          ),
        ),
        isFalse,
      );
      expect(
        MusicApiService.isPlaylistSummary(
          const RemotePlaylistSummary(
            id: 'p1',
            title: 'Alfaaz Hits Mix',
            subtitle: 'Playlist • YouTube Music',
            browseId: 'VLPL_123',
            playlistId: 'PL_123',
          ),
        ),
        isTrue,
      );

      // Audio FX preset reset to Original immediately restores 1.0x speed, 0st pitch, 0 bass, 0 reverb
      SharedPreferences.setMockInitialValues({});
      final fxPrefs = await SharedPreferences.getInstance();
      final fxBridge = _UnitFakeBridge();
      addTearDown(fxBridge.controller.close);
      final fxContainer = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(fxPrefs)),
          nativeAudioBridgeProvider.overrideWithValue(fxBridge),
        ],
      );
      addTearDown(fxContainer.dispose);
      final settingsNotifier = fxContainer.read(settingsProvider.notifier);
      settingsNotifier.applyAudioPreset(AudioEffectPreset.slowedReverb);
      expect(fxContainer.read(settingsProvider).activePreset, AudioEffectPreset.slowedReverb);
      expect(fxContainer.read(settingsProvider).reverbPreset, greaterThan(0));

      settingsNotifier.applyAudioPreset(AudioEffectPreset.original);
      final restored = fxContainer.read(settingsProvider);
      expect(restored.activePreset, AudioEffectPreset.original);
      expect(restored.playbackSpeed, 1.0);
      expect(restored.pitchSemitones, 0);
      expect(restored.bassBoostStrength, 0);
      expect(restored.reverbPreset, 0);
    });

    test('prevTrack restarts track 0 when no previous exists and native recs filter unrelated Audius noise',
        () async {
      SharedPreferences.setMockInitialValues({});
      final qPrefs = await SharedPreferences.getInstance();
      final qBridge = _QueueNativeMockBridge();
      addTearDown(qBridge.controller.close);

      final client = MockClient((req) async {
        if (req.url.host.contains('audius')) {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'aud-noise',
                  'title': 'Random EDM Bootleg',
                  'user': {'name': 'RandomDJ'},
                  'duration': 210,
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'results': []}), 200);
      });
      final api = MusicApiService(qBridge, client);

      qBridge.mockRecommendations = [
        for (var i = 1; i <= 8; i++)
          _makeTrack('yt-rel-$i', title: 'Related $i', artist: 'Mitraz').copyWith(
            youtubeVideoId: 'vid-rel-$i',
            streamType: StreamType.youtube,
            source: MusicProviderId.youtube,
          ),
      ];

      final seed = _makeTrack('yt-seed', title: 'Muskurahat', artist: 'Mitraz').copyWith(
        youtubeVideoId: 'vid-seed',
        streamType: StreamType.youtube,
        source: MusicProviderId.youtube,
      );
      final recs = await api.fetchPersonalizedRecommendations(seed, MoodId.all);
      expect(recs.any((t) => t.artist == 'RandomDJ'), isFalse);
      expect(recs.length, greaterThanOrEqualTo(8));

      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(qPrefs)),
          nativeAudioBridgeProvider.overrideWithValue(qBridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(qBridge)),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        ],
      );
      addTearDown(container.dispose);
      container.read(settingsProvider.notifier).setDynamicAlbumTint(false);
      qBridge.mockRecommendations = const [];

      final tracks = [
        _makeTrack('q-0', title: 'First', artist: 'Artist A'),
        _makeTrack('q-1', title: 'Second', artist: 'Artist B'),
        _makeTrack('q-2', title: 'Third', artist: 'Artist C'),
      ];
      final notifier = container.read(playerProvider.notifier);
      await notifier.playTrack(tracks.first, contextTracks: tracks, playlistId: 'pl-peace');

      // At index 0 with RepeatMode.off, prevTrack (even forcePrevious) must restart track 0, NOT jump to track 2
      qBridge.seekPositions.clear();
      await notifier.prevTrack(forcePrevious: true);
      expect(container.read(playerProvider).queueIndex, 0);
      expect(container.read(playerProvider).currentTrack?.id, 'q-0');
      expect(qBridge.seekPositions, contains(0.0));

      // Moving to index 1 then pressing Previous returns to index 0
      await notifier.nextTrack(userSkipped: true);
      expect(container.read(playerProvider).queueIndex, 1);
      await notifier.prevTrack(forcePrevious: true);
      expect(container.read(playerProvider).queueIndex, 0);

      // Repeat All explicitly allows wrapping from 0 -> last
      notifier.cycleRepeatMode();
      expect(container.read(playerProvider).repeatMode, RepeatMode.all);
      await notifier.prevTrack(forcePrevious: true);
      expect(container.read(playerProvider).queueIndex, 2);
    });

    test('Search avoids bogus zero-fan Deezer artists, synthetic word-match artists, and iTunes noise', () async {
      final zeroFanClient = MockClient((req) async {
        final u = req.url.toString();
        if (u.contains('api.deezer.com/search/artist')) {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'name': 'Alfaaz Music',
                  'nb_fan': 0,
                  'picture_medium': 'https://cdn-images.dzcdn.net/images/artist/fake/250x250.jpg',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      final bridge = _UnitFakeBridge();
      addTearDown(bridge.controller.close);
      final api = MusicApiService(bridge, zeroFanClient);
      expect(await api.fetchArtistImageUrl('Alfaaz'), '');

      final tracks = List.generate(
        6,
        (i) => _makeTrack(
          'yt-$i',
          title: 'Alfaaz Track $i',
          artist: i == 0 ? 'Unrelated Random Words' : 'Hamza Malik',
          popularity: 70,
        ).copyWith(youtubeVideoId: 'vid_$i'),
      );
      final results = MusicApiService.buildUnifiedSearchResults(
        query: 'Alfaaz',
        tracks: tracks,
      );
      // Should not invent a synthetic artist from partial words or single low-popularity song title overlap
      expect(results.whereType<UnifiedArtistSearchItem>(), isEmpty);

      final nativeBridge = _SearchNativeMockBridge(tracks);
      addTearDown(nativeBridge.controller.close);
      var itunesCalled = false;
      final itunesMockClient = MockClient((req) async {
        if (req.url.toString().contains('itunes.apple.com')) {
          itunesCalled = true;
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'trackId': 999999,
                  'trackName': 'Alfaaz Noise',
                  'artistName': 'Bogus iTunes Artist',
                  'collectionName': 'Spam Album',
                  'trackTimeMillis': 180000,
                  'artworkUrl100': 'https://example.invalid/art.jpg',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });
      final nativeApi = MusicApiService(nativeBridge, itunesMockClient);
      final merged = await nativeApi.searchAllMusic('Alfaaz');
      expect(merged.length, 6);
      expect(merged.every((t) => t.id.startsWith('yt-')), isTrue);
      expect(itunesCalled, isFalse);
    });

    test('Native YouTube suggestions ignore cached remote catalog and keep local songs + recent searches', () async {
      final nativeBridge = _SearchNativeMockBridge(
        const [],
        suggestions: const ['alfaaz song', 'alfaaz hamza malik'],
      );
      addTearDown(nativeBridge.controller.close);
      final api = MusicApiService(nativeBridge);

      final cachedRemote = _makeTrack(
        'cached-1',
        title: 'Alfaaz Cached Random Song',
        artist: 'Cached Remote Artist',
      );
      final localPhoneSong = Track(
        id: 'local-1',
        title: 'Alfaaz Offline Guitar',
        artist: 'Local Phone Artist',
        album: 'Phone',
        artworkUrl: '',
        durationSec: 180,
        genres: const [],
        moods: const [],
        source: MusicProviderId.local,
        streamType: StreamType.full,
      );

      final out = await api.fetchSearchSuggestions(
        'alfaaz',
        recentSearches: const ['alfaaz acoustic'],
        catalog: [cachedRemote, localPhoneSong],
      );
      expect(out, containsAll(['alfaaz song', 'alfaaz hamza malik', 'alfaaz acoustic', 'Alfaaz Offline Guitar']));
      expect(out.any((s) => s.contains('Cached Random') || s.contains('Cached Remote')), isFalse);
    });

    test('Native playTrack leads with live YouTube Mix and skip keeps related-artist Mix tracks intact', () async {
      final qBridge = _QueueNativeMockBridge();
      addTearDown(qBridge.controller.close);

      // Cached catalog items matching seed artist/genre that used to hijack slots 1..N
      final cachedMatches = [
        _makeTrack('cat-1', title: 'Old Cached Song', artist: 'Mitraz', genres: const ['Indie']),
        _makeTrack('cat-2', title: 'Other Cached Indie', artist: 'Other Indie', genres: const ['Indie']),
      ];
      // Tag-less native YouTube Mix tracks (diverse related artists, empty genres/moods)
      final ytMix = [
        Track(
          id: 'yt-mix-1',
          title: 'Related Hit 1',
          artist: 'Prateek Kuhad',
          album: 'YouTube Music',
          artworkUrl: '',
          youtubeVideoId: 'mix1',
          streamType: StreamType.youtube,
          durationSec: 200,
          genres: const [],
          moods: const [],
          source: MusicProviderId.youtube,
        ),
        Track(
          id: 'yt-mix-2',
          title: 'Related Hit 2',
          artist: 'Anuv Jain',
          album: 'YouTube Music',
          artworkUrl: '',
          youtubeVideoId: 'mix2',
          streamType: StreamType.youtube,
          durationSec: 210,
          genres: const [],
          moods: const [],
          source: MusicProviderId.youtube,
        ),
        Track(
          id: 'yt-mix-3',
          title: 'Related Hit 3',
          artist: 'When Chai Met Toast',
          album: 'YouTube Music',
          artworkUrl: '',
          youtubeVideoId: 'mix3',
          streamType: StreamType.youtube,
          durationSec: 195,
          genres: const [],
          moods: const [],
          source: MusicProviderId.youtube,
        ),
      ];
      qBridge.mockRecommendations = ytMix;

      var externalFallbackCalled = false;
      final client = MockClient((req) async {
        final u = req.url.toString();
        if (u.contains('itunes.apple.com') || u.contains('audius')) {
          externalFallbackCalled = true;
        }
        return http.Response('{}', 200);
      });

      final api = MusicApiService(qBridge, client);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(qBridge),
          musicApiServiceProvider.overrideWithValue(api),
        ],
      );
      addTearDown(c.dispose);

      c.read(settingsProvider.notifier).setDynamicAlbumTint(false);
      c.read(libraryProvider.notifier).registerTracks(cachedMatches);
      final seed = Track(
        id: 'yt-seed',
        title: 'Muskurahat',
        artist: 'Mitraz',
        album: 'YouTube Music',
        artworkUrl: '',
        youtubeVideoId: 'seed1',
        streamType: StreamType.youtube,
        durationSec: 190,
        genres: const ['Indie'],
        moods: const [],
        source: MusicProviderId.youtube,
      );

      final player = c.read(playerProvider.notifier);
      await player.playTrack(seed);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final afterPlay = c.read(playerProvider);
      expect(afterPlay.queue.first.id, 'yt-seed');
      // YouTube Mix tracks lead immediately after seed ahead of cached catalog items
      expect(afterPlay.queue.skip(1).take(3).map((t) => t.id).toList(), ['yt-mix-1', 'yt-mix-2', 'yt-mix-3']);

      // Early skip (< 30s) on yt-mix-1 advances cleanly to yt-mix-2 and keeps yt-mix-3 up next without cached catalog hijacking
      await player.playQueueIndex(1);
      await player.nextTrack(userSkipped: true);

      final afterSkip = c.read(playerProvider);
      expect(afterSkip.currentTrack?.id, 'yt-mix-2');
      final activeAndUpcomingIds = [
        if (afterSkip.currentTrack != null) afterSkip.currentTrack!.id,
        ...afterSkip.queue.skip(afterSkip.queueIndex + 1).map((t) => t.id),
      ];
      expect(activeAndUpcomingIds, containsAll(['yt-mix-2', 'yt-mix-3']));
      expect(activeAndUpcomingIds, isNot(contains('cat-1')));

      // Playlist playback anchors Autoplay on the completed playlist tail song rather than track #1
      final p0 = _makeTrack('pl-0', title: 'Playlist Open', artist: 'Artist One').copyWith(artworkUrl: '');
      final p1 = _makeTrack('pl-1', title: 'Playlist Mid', artist: 'Artist Two').copyWith(artworkUrl: '');
      final p2 = _makeTrack('pl-2', title: 'Playlist Closer', artist: 'Artist Three').copyWith(artworkUrl: '');
      await player.playTrack(p0, contextTracks: [p0, p1, p2], playlistId: 'pl-custom');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      qBridge.lastRecArtist = null;
      await player.playQueueIndex(2);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(qBridge.lastRecArtist, 'Artist Three');
      expect(externalFallbackCalled, isFalse);
    });

    test('Catalog is strictly YT Music + Local (no iTunes/Audius/seed) and artwork normalizes to high-res',
        () async {
      final qBridge = _QueueNativeMockBridge();
      addTearDown(qBridge.controller.close);
      qBridge.scannedLocalTracks = [
        const Track(
          id: 'local-1',
          title: 'Muskurahat',
          artist: 'Mitraz',
          album: 'Local Phone',
          artworkUrl: 'file:///cache/local_art/alb_hd_1.jpg',
          audioUrl: 'content://media/external/audio/media/1',
          streamType: StreamType.full,
          durationSec: 192,
          genres: [],
          moods: [],
          source: MusicProviderId.local,
        ),
      ];

      var externalCatalogHit = false;
      final client = MockClient((req) async {
        final u = req.url.toString();
        if (u.contains('itunes.apple.com') || u.contains('audius')) {
          externalCatalogHit = true;
        }
        return http.Response('{}', 200);
      });
      final api = MusicApiService(qBridge, client);

      expect(await api.searchAllMusic('Mitraz'), isEmpty);
      expect(await api.fetchDiscoveryTracks(MoodId.all), isEmpty);
      expect(externalCatalogHit, isFalse);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      expect(storage.loadSavedTracks(), isEmpty);

      final c = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          nativeAudioBridgeProvider.overrideWithValue(qBridge),
          musicApiServiceProvider.overrideWithValue(api),
        ],
      );
      addTearDown(c.dispose);
      c.read(settingsProvider.notifier).setDynamicAlbumTint(false);
      await c.read(libraryProvider.notifier).refreshLocalMusic();

      // Local match keeps queue item ID and currentTrack synced while clearing youtubeVideoId
      const ytSong = Track(
        id: 'yt-seed-local',
        title: 'Muskurahat',
        artist: 'Mitraz',
        album: 'YouTube Music',
        artworkUrl: 'https://lh3.googleusercontent.com/abc=w120-h120-l90-rj',
        youtubeVideoId: 'seed-vid',
        streamType: StreamType.youtube,
        durationSec: 190,
        genres: ['Indie'],
        moods: [],
        source: MusicProviderId.youtube,
      );
      final player = c.read(playerProvider.notifier);
      await player.playTrack(ytSong);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final state = c.read(playerProvider);
      expect(state.currentTrack?.id, 'local-1');
      expect(state.queue[state.queueIndex].id, 'local-1');
      expect(state.currentTrack?.source, MusicProviderId.local);
      expect(state.currentTrack?.audioUrl, 'content://media/external/audio/media/1');

      // High-res artwork URL normalization
      expect(
        normalizeArtworkUrl('https://lh3.googleusercontent.com/xyz=w120-h120-l90-rj'),
        'https://lh3.googleusercontent.com/xyz=w800-h800-l95-rj',
      );
      expect(
        normalizeArtworkUrl('https://i.ytimg.com/vi/abc123/mqdefault.jpg?sqp=-oaymwE'),
        'https://i.ytimg.com/vi/abc123/hqdefault.jpg',
      );
    });

    test('Velune-style native Media3 queue stays 1:1 synced across radio, jumps, edits, and auto-advance', () async {
      final qBridge = _QueueNativeMockBridge();
      addTearDown(qBridge.controller.close);
      qBridge.mockRecommendations = [
        for (var i = 1; i <= 4; i++)
          Track(
            id: 'yt-upnext-$i',
            title: 'Up Next $i',
            artist: 'Artist $i',
            album: 'YouTube Music',
            artworkUrl: 'https://lh3.googleusercontent.com/up$i=w120-h120',
            youtubeVideoId: 'upnext-$i',
            streamType: StreamType.youtube,
            durationSec: 200,
            genres: const ['YouTube Music'],
            moods: const [],
            source: MusicProviderId.youtube,
          ),
      ];

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(qBridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(qBridge)),
        ],
      );
      addTearDown(c.dispose);
      c.read(settingsProvider.notifier).setDynamicAlbumTint(false);

      const tapped = Track(
        id: 'yt-tapped',
        title: 'Blinding Lights',
        artist: 'The Weeknd',
        album: 'After Hours',
        artworkUrl: '',
        youtubeVideoId: 'vid-tapped',
        streamType: StreamType.youtube,
        durationSec: 200,
        genres: ['Synthpop'],
        moods: [],
        source: MusicProviderId.youtube,
      );
      const queuedNext = Track(
        id: 'yt-manual-next',
        title: 'Save Your Tears',
        artist: 'The Weeknd',
        album: 'After Hours',
        artworkUrl: '',
        youtubeVideoId: 'vid-manual',
        streamType: StreamType.youtube,
        durationSec: 215,
        genres: ['Synthpop'],
        moods: [],
        source: MusicProviderId.youtube,
      );

      final player = c.read(playerProvider.notifier);
      await player.playTrack(tapped);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      var st = c.read(playerProvider);
      expect(st.currentTrack?.id, 'yt-tapped');
      expect(st.queue.map((t) => t.id).toList(), [
        'yt-tapped',
        'yt-upnext-1',
        'yt-upnext-2',
        'yt-upnext-3',
        'yt-upnext-4',
      ]);

      // playNext + jump + auto-advance all stay locked 1:1 to ExoPlayer's timeline
      player.playNext(queuedNext);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      st = c.read(playerProvider);
      expect(st.queue[1].id, 'yt-manual-next');

      qBridge.simulateAutoAdvance(1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      st = c.read(playerProvider);
      expect(st.queueIndex, 1);
      expect(st.currentTrack?.id, 'yt-manual-next');
      expect(st.queue[st.queueIndex].id, 'yt-manual-next');

      await player.playQueueIndex(3);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      st = c.read(playerProvider);
      expect(st.queueIndex, 3);
      expect(st.currentTrack?.id, st.queue[3].id);
    });

    test('Shuffle state stays 1:1 synced across youtube_radio, toggleShuffle, and playlist Shuffle play',
        () async {
      final qBridge = _QueueNativeMockBridge();
      addTearDown(qBridge.controller.close);
      qBridge.mockRecommendations = [
        for (var i = 1; i <= 5; i++)
          Track(
            id: 'yt-shuf-$i',
            title: 'Shuf Track $i',
            artist: 'Artist $i',
            album: 'YouTube Music',
            artworkUrl: '',
            youtubeVideoId: 'shuf-$i',
            streamType: StreamType.youtube,
            durationSec: 200,
            genres: const ['YouTube Music'],
            moods: const [],
            source: MusicProviderId.youtube,
          ),
      ];

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(qBridge),
          musicApiServiceProvider.overrideWithValue(_UnitFakeApi(qBridge)),
        ],
      );
      addTearDown(c.dispose);
      c.read(settingsProvider.notifier).setDynamicAlbumTint(false);

      const seed = Track(
        id: 'yt-shuf-seed',
        title: 'Seed Track',
        artist: 'Seed Artist',
        album: 'Seed Album',
        artworkUrl: '',
        youtubeVideoId: 'shuf-seed',
        streamType: StreamType.youtube,
        durationSec: 210,
        genres: ['Pop'],
        moods: [],
        source: MusicProviderId.youtube,
      );

      final player = c.read(playerProvider.notifier);
      // Turn Shuffle ON first, then tap single YouTube track -> youtube_radio receives shuffle: true
      player.toggleShuffle();
      expect(c.read(playerProvider).shuffle, isTrue);

      await player.playTrack(seed);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      var st = c.read(playerProvider);
      expect(qBridge.lastPlayQueueShuffle, isTrue);
      expect(qBridge.nativeShuffle, isTrue);
      expect(st.shuffle, isTrue);
      expect(st.currentTrack?.id, 'yt-shuf-seed');
      expect(st.queue.map((t) => t.id).toList(), qBridge.nativeQueue.map((t) => t.id).toList());
      // Native queue was shuffled rather than left in raw ascending order
      expect(
        qBridge.nativeQueue.skip(1).map((t) => t.id).toList(),
        isNot(equals(['yt-shuf-1', 'yt-shuf-2', 'yt-shuf-3', 'yt-shuf-4', 'yt-shuf-5'])),
      );

      // Skipping plays the exact song displayed next in queue
      final expectedNextId = st.queue[1].id;
      await player.nextTrack(userSkipped: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      st = c.read(playerProvider);
      expect(st.currentTrack?.id, expectedNextId);
      expect(st.queue[st.queueIndex].id, expectedNextId);

      // Playlist Shuffle button pattern (enableShuffle: true): picks track in middle, puts all others in Up Next, sets shuffle ON, and restores original order when toggled OFF
      final playlist = [
        for (var i = 1; i <= 5; i++)
          Track(
            id: 'pl-track-$i',
            title: 'PL Track $i',
            artist: 'PL Artist',
            album: 'PL Album',
            artworkUrl: '',
            youtubeVideoId: 'pl-vid-$i',
            streamType: StreamType.youtube,
            durationSec: 180,
            genres: const ['Pop'],
            moods: const [],
            source: MusicProviderId.youtube,
          ),
      ];
      await player.playTrack(
        playlist[2],
        contextTracks: playlist,
        playlistId: 'pl-shuf',
        enableShuffle: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      st = c.read(playerProvider);
      expect(st.shuffle, isTrue);
      expect(st.queueIndex, 0);
      expect(st.currentTrack?.id, 'pl-track-3');
      expect(st.queue.map((t) => t.id).toSet(), playlist.map((t) => t.id).toSet());
      expect(st.queue.map((t) => t.id).toList(), qBridge.nativeQueue.map((t) => t.id).toList());

      // Toggle Shuffle OFF -> restores original order in Up Next & syncs anchorTrackId to native
      player.toggleShuffle();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      st = c.read(playerProvider);
      expect(st.shuffle, isFalse);
      expect(qBridge.nativeShuffle, isFalse);
      expect(qBridge.lastReorderAnchorId, 'pl-track-3');
      expect(
        st.queue.map((t) => t.id).toList(),
        ['pl-track-3', 'pl-track-1', 'pl-track-2', 'pl-track-4', 'pl-track-5'],
      );
      expect(st.queue.map((t) => t.id).toList(), qBridge.nativeQueue.map((t) => t.id).toList());
    });

    test('Lyric search preserves semantic #1 match and reuses summary playlists without extra lookup',
        () async {
      final sBridge = _SummaryMockBridge();
      addTearDown(sBridge.controller.close);

      const lyricMatch = Track(
        id: 'yt-perfect',
        title: 'Perfect',
        artist: 'Ed Sheeran',
        album: 'Divide',
        artworkUrl: '',
        youtubeVideoId: '2Vv-BfVoq4g',
        streamType: StreamType.youtube,
        durationSec: 263,
        genres: ['Pop'],
        moods: [],
        source: MusicProviderId.youtube,
        popularity: 78,
      );
      const literalOverlap = Track(
        id: 'yt-overlap',
        title: 'Love For Me',
        artist: 'Viral Artist',
        album: 'Singles',
        artworkUrl: '',
        youtubeVideoId: 'ovl-1',
        streamType: StreamType.youtube,
        durationSec: 190,
        genres: ['Pop'],
        moods: [],
        source: MusicProviderId.youtube,
        popularity: 95,
      );

      sBridge.mockSummary = NativeSearchSummary(
        tracks: const [lyricMatch, literalOverlap],
        playlists: [
          for (var i = 1; i <= 4; i++)
            RemotePlaylistSummary(
              id: 'pl-$i',
              title: 'Romantic Mix $i',
              subtitle: 'Playlist • YouTube Music',
              browseId: 'VLPL$i',
            ),
        ],
        correctedQuery: 'i found a love for me',
        lyricMatched: true,
      );

      final api = MusicApiService(sBridge);
      final ranked = await api.searchAllMusic('i found a love for me darling just dive right in');
      expect(ranked.first.id, 'yt-perfect');
      expect(api.peekCorrectedSearchQuery('i found a love for me darling just dive right in'),
          'i found a love for me');

      final unified = MusicApiService.buildUnifiedSearchResults(
        query: 'i found a love for me darling just dive right in',
        tracks: ranked,
      );
      expect(unified.first, isA<UnifiedTrackSearchItem>());
      expect((unified.first as UnifiedTrackSearchItem).track.id, 'yt-perfect');

      // Because searchCatalogSummary already supplied >=4 playlists, searchPlaylists avoids extra bridge call
      final pls = await api.searchPlaylists('i found a love for me darling just dive right in');
      expect(pls.length, 4);
      expect(sBridge.searchPlaylistsCalls, 0);
    });
  });
}

class _SearchNativeMockBridge extends _UnitFakeBridge {
  _SearchNativeMockBridge(this.songs, {this.suggestions = const []});
  final List<Track> songs;
  final List<String> suggestions;

  @override
  bool get isNativeAvailable => true;

  @override
  Future<List<Track>> searchCatalog(String query, {int limit = 14}) async => songs;

  @override
  Future<List<String>> getSearchSuggestions(String query) async => suggestions;
}

class _QueueNativeMockBridge extends _UnitFakeBridge {
  List<Track> mockRecommendations = const [];
  String? lastRecVideoId;
  String? lastRecArtist;

  List<Track> nativeQueue = [];
  int nativeIndex = 0;
  RepeatMode nativeRepeat = RepeatMode.off;
  bool nativeInfinite = true;
  bool nativeShuffle = false;
  bool? lastPlayQueueShuffle;
  String? lastReorderAnchorId;
  Set<String> nativeAutoplayIds = {};

  @override
  bool get isNativeAvailable => true;

  @override
  Future<List<Track>> getRecommendations({
    String? videoId,
    String? artist,
    String? title,
    String? mood,
    int limit = 45,
  }) async {
    lastRecVideoId = videoId;
    lastRecArtist = artist;
    return mockRecommendations;
  }

  QueueSnapshotEvent _emitNativeSnapshot({
    String previousTrackId = '',
    bool autoTransition = false,
  }) {
    final active = nativeQueue.isNotEmpty
        ? nativeQueue[nativeIndex.clamp(0, nativeQueue.length - 1)]
        : null;
    final ev = QueueSnapshotEvent(
      items: List<Track>.from(nativeQueue),
      queueIndex: nativeQueue.isNotEmpty ? nativeIndex.clamp(0, nativeQueue.length - 1) : 0,
      snapshot: NativePlaybackSnapshot(
        trackId: active?.id ?? '',
        isPlaying: active != null,
        currentTime: 0,
        duration: (active?.durationSec ?? 0).toDouble(),
        isBuffering: false,
      ),
      repeatMode: nativeRepeat,
      shuffle: nativeShuffle,
      autoplayIds: Set<String>.from(nativeAutoplayIds),
      previousTrackId: previousTrackId,
      autoTransition: autoTransition,
    );
    controller.add(ev);
    return ev;
  }

  void _maybeExtendNativeTail() {
    if (!nativeInfinite || nativeRepeat != RepeatMode.off || nativeQueue.isEmpty) return;
    final remaining = nativeQueue.length - 1 - nativeIndex;
    if (remaining > 0) return;
    final tail = nativeQueue.last;
    lastRecVideoId = tail.youtubeVideoId ?? tail.id;
    lastRecArtist = tail.artist;
    final existing = nativeQueue.map((t) => t.id).toSet();
    for (final rec in mockRecommendations) {
      if (existing.add(rec.id)) {
        nativeQueue.add(rec);
        nativeAutoplayIds.add(rec.id);
      }
    }
  }

  void simulateAutoAdvance(int nextIdx) {
    if (nextIdx < 0 || nextIdx >= nativeQueue.length) return;
    final prevId = nativeQueue.isNotEmpty ? nativeQueue[nativeIndex].id : '';
    nativeIndex = nextIdx;
    _maybeExtendNativeTail();
    _emitNativeSnapshot(previousTrackId: prevId, autoTransition: true);
  }

  @override
  Future<QueueSnapshotEvent?> playQueue({
    required String mode,
    required List<Track> tracks,
    int startIndex = 0,
    String playlistId = '',
    bool infiniteRadio = true,
    bool hideExplicit = false,
    bool keepCurrentPlayback = false,
    bool shuffle = false,
    bool alreadyShuffled = false,
    bool playWhenReady = true,
    Set<String> autoplayIds = const {},
  }) async {
    nativeInfinite = infiniteRadio;
    nativeShuffle = shuffle;
    lastPlayQueueShuffle = shuffle;
    nativeAutoplayIds = Set<String>.from(autoplayIds);
    final seed = tracks[startIndex.clamp(0, tracks.length - 1)];
    if (mode == 'youtube_radio') {
      lastRecVideoId = seed.youtubeVideoId ?? seed.id;
      lastRecArtist = seed.artist;
      final upcoming = [
        for (final r in mockRecommendations)
          if (r.id != seed.id && (!hideExplicit || !r.explicit)) r,
      ];
      if (shuffle && upcoming.length > 1) {
        final rotated = [...upcoming.skip(1), upcoming.first];
        upcoming
          ..clear()
          ..addAll(rotated.reversed);
      }
      nativeQueue = [seed, ...upcoming];
      nativeIndex = 0;
      nativeAutoplayIds = nativeQueue.skip(1).map((t) => t.id).toSet();
    } else {
      nativeQueue = List<Track>.from(tracks);
      nativeIndex = startIndex.clamp(0, nativeQueue.length - 1);
      if (shuffle && !alreadyShuffled && nativeQueue.length - 1 - nativeIndex > 1) {
        final tail = nativeQueue.skip(nativeIndex + 1).toList().reversed.toList();
        nativeQueue = [...nativeQueue.take(nativeIndex + 1), ...tail];
      }
      _maybeExtendNativeTail();
    }
    return _emitNativeSnapshot();
  }

  @override
  Future<QueueSnapshotEvent?> playQueueIndex(int index) async {
    if (index >= 0 && index < nativeQueue.length) {
      final prevId = nativeQueue[nativeIndex].id;
      nativeIndex = index;
      _maybeExtendNativeTail();
      return _emitNativeSnapshot(previousTrackId: prevId);
    }
    return _emitNativeSnapshot();
  }

  @override
  Future<void> skipToNext() async {
    if (nativeQueue.isEmpty) return;
    final prevId = nativeQueue[nativeIndex].id;
    if (nativeIndex + 1 < nativeQueue.length) {
      nativeIndex++;
    } else {
      nativeIndex = 0;
    }
    _maybeExtendNativeTail();
    _emitNativeSnapshot(previousTrackId: prevId);
  }

  @override
  Future<void> skipToPrevious({bool forcePrevious = false}) async {
    if (nativeQueue.isEmpty) return;
    final prevId = nativeQueue[nativeIndex].id;
    if (nativeIndex > 0) {
      nativeIndex--;
      _emitNativeSnapshot(previousTrackId: prevId);
      return;
    }
    if (nativeRepeat == RepeatMode.all && nativeQueue.length > 1) {
      nativeIndex = nativeQueue.length - 1;
      _emitNativeSnapshot(previousTrackId: prevId);
      return;
    }
    seekPositions.add(0.0);
    _emitNativeSnapshot(previousTrackId: prevId);
  }

  @override
  Future<void> playNextNative(List<Track> tracks) async {
    if (nativeQueue.isEmpty) {
      nativeQueue = List<Track>.from(tracks);
      nativeIndex = 0;
    } else {
      final insertAt = (nativeIndex + 1).clamp(0, nativeQueue.length);
      nativeQueue.insertAll(insertAt, tracks);
    }
    for (final t in tracks) {
      nativeAutoplayIds.remove(t.id);
    }
    _emitNativeSnapshot();
  }

  @override
  Future<void> addToQueueNative(List<Track> tracks) async {
    for (final t in tracks) {
      nativeAutoplayIds.remove(t.id);
    }
    nativeQueue.addAll(tracks);
    _emitNativeSnapshot();
  }

  @override
  Future<void> removeFromQueueNative(int index) async {
    if (index < 0 || index >= nativeQueue.length) return;
    nativeQueue.removeAt(index);
    if (nativeQueue.isEmpty) {
      nativeIndex = 0;
    } else if (index <= nativeIndex) {
      nativeIndex = (nativeIndex - 1).clamp(0, nativeQueue.length - 1);
    }
    _emitNativeSnapshot();
  }

  @override
  Future<void> moveQueueItemNative(int fromIndex, int toIndex) async {
    final moved = nativeQueue.removeAt(fromIndex);
    nativeQueue.insert(toIndex, moved);
    if (fromIndex == nativeIndex) {
      nativeIndex = toIndex;
    }
    _emitNativeSnapshot();
  }

  @override
  Future<void> clearUpcomingQueueNative() async {
    if (nativeQueue.isNotEmpty) {
      nativeQueue = [nativeQueue[nativeIndex]];
      nativeIndex = 0;
    }
    nativeAutoplayIds.clear();
    _emitNativeSnapshot();
  }

  @override
  Future<void> reorderUpcomingQueueNative(
    List<Track> tracks, {
    String anchorTrackId = '',
    bool? shuffle,
  }) async {
    lastReorderAnchorId = anchorTrackId;
    if (shuffle != null) {
      nativeShuffle = shuffle;
    }
    if (nativeQueue.isNotEmpty) {
      final currId = nativeQueue[nativeIndex].id;
      if (anchorTrackId.isNotEmpty && anchorTrackId != currId) {
        _emitNativeSnapshot();
        return;
      }
      final seen = <String>{currId};
      final filtered = <Track>[];
      for (final t in tracks) {
        if (seen.add(t.id)) {
          filtered.add(t);
        }
      }
      nativeQueue = [...nativeQueue.take(nativeIndex + 1), ...filtered];
    }
    _emitNativeSnapshot();
  }

  @override
  Future<void> setRepeatMode(RepeatMode mode) async {
    nativeRepeat = mode;
    lastRepeatMode = mode;
  }

  @override
  Future<void> setInfiniteRadioNative(bool enabled) async {
    nativeInfinite = enabled;
  }
}

class _PerQueryFakeApi extends _UnitFakeApi {
  _PerQueryFakeApi(super.bridge, {required this.byQuery});
  final Map<String, List<Track>> byQuery;

  @override
  Future<List<Track>> searchAllMusic(String query) async {
    final norm = normalizeText(query).replaceAll(RegExp(r'[^a-z0-9\s]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return byQuery[norm] ?? const [];
  }
}

class _SummaryMockBridge extends _UnitFakeBridge {
  NativeSearchSummary mockSummary = const NativeSearchSummary();
  int searchPlaylistsCalls = 0;

  @override
  bool get isNativeAvailable => true;

  @override
  Future<NativeSearchSummary> searchCatalogSummary(String query, {int limit = 18}) async =>
      mockSummary;

  @override
  Future<List<RemotePlaylistSummary>> searchPlaylists(String query, {int limit = 14}) async {
    searchPlaylistsCalls++;
    return const [];
  }
}

class _RealLocalHttpOverrides extends HttpOverrides {}
