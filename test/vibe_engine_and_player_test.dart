import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rivibe/core/format_utils.dart';
import 'package:rivibe/engine/vibe_engine.dart';
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/services/music_apis.dart';
import 'package:rivibe/services/native_audio_bridge.dart';
import 'package:rivibe/services/storage_service.dart';
import 'package:rivibe/state/app_providers.dart';
import 'package:rivibe/state/library_provider.dart';
import 'package:rivibe/state/player_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _UnitFakeBridge implements NativeAudioBridge {
  final StreamController<NativeAudioEvent> controller =
      StreamController<NativeAudioEvent>.broadcast();

  final List<double> seekPositions = [];
  int pauseCount = 0;
  int resumeCount = 0;
  RepeatMode? lastRepeatMode;

  @override
  bool get isNativeAvailable => false;

  @override
  Stream<NativeAudioEvent> get events => controller.stream;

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
  Future<NativePlaybackSnapshot?> playTrack(Track track) async {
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
}

class _UnitFakeApi extends MusicApiService {
  _UnitFakeApi(super.bridge);
  int searchCalls = 0;

  @override
  Future<List<Track>> fetchDiscoveryTracks(MoodId mood) async => _sampleCatalog();

  @override
  Future<List<Track>> searchAllMusic(String query) async {
    searchCalls++;
    return _sampleCatalog();
  }

  @override
  Future<List<Track>> fetchPersonalizedRecommendations(Track seedTrack, MoodId mood) async =>
      const [];

  @override
  Future<Track> resolveFullSongTrack(Track track) async => track;

  @override
  Future<LyricsResult> fetchLyrics(String artist, String title) async => LyricsResult(
        artist: artist,
        title: title,
        lyrics: 'Test lyrics line',
        source: 'mock',
      );
}

Track _makeTrack(
  String id, {
  String title = 'Track',
  String artist = 'Artist',
  int durationSec = 200,
  List<String> genres = const ['Indie'],
  List<String> moods = const ['chill'],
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
    popularity: 80,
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
  });
}
