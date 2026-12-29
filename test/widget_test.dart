import 'dart:async';
import 'dart:convert';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:rivibe/app.dart';
import 'package:rivibe/core/theme.dart';
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/screens/home_screen.dart';
import 'package:rivibe/screens/search_screen.dart';
import 'package:rivibe/screens/settings_screen.dart';
import 'package:rivibe/services/account_db.dart';
import 'package:rivibe/services/history_storage.dart';
import 'package:rivibe/services/jam_service.dart';
import 'package:rivibe/services/music_apis.dart';
import 'package:rivibe/services/native_audio_bridge.dart';
import 'package:rivibe/services/storage_service.dart';
import 'package:rivibe/state/app_providers.dart';
import 'package:rivibe/state/library_provider.dart';
import 'package:rivibe/state/overlay_provider.dart';
import 'package:rivibe/state/player_provider.dart';
import 'package:rivibe/state/settings_provider.dart';
import 'package:rivibe/widgets/artist_info_modal.dart';
import 'package:rivibe/widgets/artwork_image.dart';
import 'package:rivibe/widgets/jam_host_sheet.dart';
import 'package:rivibe/widgets/lyric_share_sheet.dart';
import 'package:rivibe/widgets/player_bar.dart';
import 'package:rivibe/widgets/playlist_cover.dart';
import 'package:rivibe/widgets/remote_playlist_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _WidgetFakeBridge implements NativeAudioBridge {
  final StreamController<NativeAudioEvent> controller =
      StreamController<NativeAudioEvent>.broadcast();

  int minimizeCount = 0;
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
  Future<NativePlaybackSnapshot?> playTrack(Track track) async => NativePlaybackSnapshot(
        trackId: track.id,
        isPlaying: false,
        currentTime: 0,
        duration: track.durationSec.toDouble(),
        isBuffering: false,
      );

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
  Future<void> setRepeatMode(RepeatMode mode) async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<void> seekTo(double positionSec) async {}

  @override
  Future<void> setVolume(double volume, {bool muted = false}) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<NativePlaybackSnapshot?> getPlaybackState() async => null;

  @override
  Future<void> minimizeApp() async {
    minimizeCount++;
  }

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

  @override
  Future<AudioOutputRoute> getAudioRoute() async => AudioOutputRoute.speaker;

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
      const RemotePlaylistDetail();

  @override
  Future<List<String>> getSearchSuggestions(String query) async => const [];

  @override
  Future<ArtistProfileInfo?> fetchArtistProfile(String artistName) async => null;

  bool localPermission = false;
  List<Track> scannedLocalTracks = const [];
  final List<CachedAudioEntry> offlineCachedEntries = [];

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

List<Track> _widgetCatalog() => const [
      Track(
        id: 'wt-1',
        title: 'Rakhlo Tum Chupaake',
        artist: 'Arpit Bala, Adil',
        album: 'Keychain Laalu',
        artworkUrl: '',
        audioUrl: 'https://example.invalid/wt1.mp3',
        streamType: StreamType.full,
        durationSec: 205,
        genres: ['Indie'],
        moods: ['chill'],
        source: MusicProviderId.audius,
      ),
      Track(
        id: 'wt-2',
        title: 'Shaayar',
        artist: 'Bharat Chauhan, Seedhe Maut',
        album: 'Single',
        artworkUrl: '',
        audioUrl: 'https://example.invalid/wt2.mp3',
        streamType: StreamType.full,
        durationSec: 275,
        genres: ['Indie'],
        moods: ['late-night'],
        source: MusicProviderId.audius,
      ),
      Track(
        id: 'wt-3',
        title: '11K',
        artist: 'Seedhe Maut',
        album: '11K',
        artworkUrl: '',
        audioUrl: 'https://example.invalid/wt3.mp3',
        streamType: StreamType.full,
        durationSec: 174,
        genres: ['Hip-Hop'],
        moods: ['workout'],
        source: MusicProviderId.audius,
      ),
    ];

class _WidgetFakeApi extends MusicApiService {
  _WidgetFakeApi(super.bridge);

  @override
  Future<List<Track>> fetchDiscoveryTracks(MoodId mood) async => _widgetCatalog();

  @override
  Future<List<Track>> searchAllMusic(String query) async => _widgetCatalog();

  @override
  Future<List<Track>> fetchPersonalizedRecommendations(Track seedTrack, MoodId mood) async =>
      const [];

  @override
  Future<Track> resolveFullSongTrack(Track track) async => track;

  @override
  Future<String> fetchArtistImageUrl(String artistName) async => '';

  @override
  Future<ArtistProfileInfo> fetchArtistProfile(
    String artistName, {
    List<Track> catalogFallback = const [],
  }) async {
    return ArtistProfileInfo(
      name: artistName,
      subtitle: '1 top track match in RiVibe',
      bio: '$artistName — indie & hip-hop artist profile.',
      artworkUrl: '',
      genres: const ['Indie', 'Hip-Hop'],
      topTracks: catalogFallback.isNotEmpty
          ? catalogFallback
          : _widgetCatalog().where((t) => t.artist.contains(artistName)).toList(),
    );
  }

  @override
  Future<LyricsResult> fetchLyrics(
    String artist,
    String title, {
    String? youtubeVideoId,
    int? durationSec,
    bool forceRefresh = false,
    String? wordSyncEndpointOverride,
  }) async =>
      LyricsResult(
        artist: artist,
        title: title,
        lyrics: 'First verse line\nSecond verse line',
        syncedLines: const [
          LyricLine(timeSec: 0, text: 'First verse line'),
          LyricLine(timeSec: 12, text: 'Second verse line'),
        ],
        source: 'mock',
      );
}

Future<ProviderContainer> _pumpRiVibeApp(
  WidgetTester tester,
  _WidgetFakeBridge fakeBridge, {
  HistoryStorage? historyStorage,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final storage = StorageService(prefs);
  await storage.saveQueueState(_widgetCatalog(), 0);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        storageServiceProvider.overrideWithValue(storage),
        nativeAudioBridgeProvider.overrideWithValue(fakeBridge),
        musicApiServiceProvider.overrideWithValue(_WidgetFakeApi(fakeBridge)),
        historyStorageProvider.overrideWithValue(historyStorage ?? HistoryStorage.inMemory()),
        accountDbProvider.overrideWithValue(AccountDb.inMemory()),
      ],
      child: const RiVibeApp(),
    ),
  );
  await tester.pump(const Duration(milliseconds: 350));

  final element = tester.element(find.byType(RiVibeApp));
  return ProviderScope.containerOf(element);
}

void main() {
  testWidgets('PlaylistCover renders heart emblem specifically for Liked Songs playlist',
      (tester) async {
    const liked = Playlist(
      id: 'pl-liked',
      name: 'Liked Songs',
      description: 'Saved tracks',
      coverUrl: '',
      trackIds: [],
      createdAt: 0,
      isSystem: true,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: PlaylistCover(playlist: liked, size: 64),
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
  });

  testWidgets(
      'NowPlaying stacks Radio above Like, hides inline Autoplay, shows Sleep Timer popover, and swipes down Queue drawer',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);

    expect(find.byKey(const ValueKey('profile-avatar-btn')), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Search'), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Stats'), findsOneWidget);
    expect(find.text('Settings'), findsNothing);

    // Open full-screen Now Playing from the floating mini-player title
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Rakhlo Tum Chupaake'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    expect(container.read(overlayProvider).nowPlayingOpen, isTrue);

    // Radio button is stacked above Like button (no inline Autoplay pill)
    final radioFinder = find.byTooltip('Build radio queue from track');
    final likeFinder = find.byTooltip('Like track');
    expect(radioFinder, findsOneWidget);
    expect(likeFinder, findsOneWidget);
    expect(find.text('Autoplay'), findsNothing);

    final radioBox = tester.getRect(radioFinder);
    final likeBox = tester.getRect(likeFinder);
    expect(radioBox.bottom, lessThanOrEqualTo(likeBox.top));

    // Minimal Queue · Moon Sleep Timer · Lyrics bar
    expect(find.text('Queue').hitTestable(), findsOneWidget);
    expect(find.text('Lyrics').hitTestable(), findsOneWidget);
    final moonFinder = find.byIcon(Icons.dark_mode_outlined);
    expect(moonFinder, findsOneWidget);

    // Tap moon button -> inline album-synced Sleep Timer popover appears
    await tester.tap(moonFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('SLEEP TIMER'), findsOneWidget);
    expect(find.text('15m'), findsOneWidget);

    await tester.tap(find.text('15m'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(container.read(playerProvider).sleepTimerMode, SleepTimerMode.m15);
    expect(find.text('SLEEP TIMER'), findsNothing);

    // Expand Queue drawer -> verify unnumbered queue rows -> swipe down header to collapse
    await tester.tap(find.text('Queue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));
    expect(container.read(overlayProvider).nowPlayingExpanded, isTrue);
    expect(find.text('Up Next (3)').hitTestable(), findsOneWidget);
    expect(find.text('Shaayar'), findsWidgets);
    expect(find.text('1'), findsNothing);

    await tester.drag(find.text('Up Next (3)'), const Offset(0, 140));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));
    expect(container.read(overlayProvider).nowPlayingExpanded, isFalse);

    // Cancel pending sleep/toast timers cleanly
    container.read(playerProvider.notifier).setSleepTimer(SleepTimerMode.off);
    container.read(playerProvider.notifier).clearToast();
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('Hardware Back navigates deterministically across all 6 overlay/screen layers',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);
    final overlay = container.read(overlayProvider.notifier);

    // Set up nested stack: Search tab + Playlist detail -> NowPlaying expanded -> Track Menu
    overlay.selectTab(AppTab.search);
    overlay.selectPlaylist('pl-liked');
    overlay.openNowPlaying(initialTab: 'queue');
    overlay.setNowPlayingExpanded(true);
    overlay.openTrackMenu(TrackMenuTarget(track: _widgetCatalog().first));
    await tester.pump(const Duration(milliseconds: 350));

    // Layer 1: Closes track menu first
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 120));
    expect(container.read(overlayProvider).trackMenu, isNull);
    expect(container.read(overlayProvider).nowPlayingExpanded, isTrue);

    // Layer 2: Collapses expanded Queue drawer -> keeps Now Playing open
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 320));
    expect(container.read(overlayProvider).nowPlayingExpanded, isFalse);
    expect(container.read(overlayProvider).nowPlayingOpen, isTrue);

    // Layer 3: Closes Now Playing -> returns to Library playlist detail
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 340));
    expect(container.read(overlayProvider).nowPlayingOpen, isFalse);
    expect(container.read(overlayProvider).activePlaylistId, 'pl-liked');

    // Layer 5a: Exits playlist detail -> Library root
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 120));
    expect(container.read(overlayProvider).activePlaylistId, isNull);
    expect(container.read(overlayProvider).activeTab, AppTab.library);

    // Layer 4: Focus search input on Search tab -> back unfocuses first before tab switch
    overlay.selectTab(AppTab.search);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(find.byType(TextField).first);
    await tester.pump(const Duration(milliseconds: 120));
    expect(FocusManager.instance.primaryFocus?.hasFocus, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 120));
    expect(container.read(overlayProvider).activeTab, AppTab.search);

    // Layer 5b: Non-Home tab -> returns to Home
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 120));
    expect(container.read(overlayProvider).activeTab, AppTab.home);
    expect(bridge.minimizeCount, 0);

    // Layer 6: First back on Home shows toast; second within 2s minimizes app
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 120));
    expect(container.read(playerProvider).toastMessage, 'Press back again to exit');
    expect(bridge.minimizeCount, 0);

    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 120));
    expect(bridge.minimizeCount, 1);

    container.read(playerProvider.notifier).clearToast();
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('350ms playback progress ticks do not mark HomeScreen or PlayerBar shell dirty',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await _pumpRiVibeApp(tester, bridge);

    final homeElement = tester.element(find.byType(HomeScreen));
    final playerBarTitleElement = tester.element(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Rakhlo Tum Chupaake'),
      ),
    );
    expect(homeElement.dirty, isFalse);
    expect(playerBarTitleElement.dirty, isFalse);

    // Emit multiple 350ms playback state progress ticks while playing stays constant
    for (final sec in [1.0, 2.5, 4.0, 12.0]) {
      bridge.controller.add(
        PlaybackStateEvent(
          NativePlaybackSnapshot(
            trackId: 'wt-1',
            isPlaying: false,
            currentTime: sec,
            duration: 205.0,
            isBuffering: false,
          ),
        ),
      );
      await Future<void>.microtask(() {});
      await tester.idle();
      expect(homeElement.dirty, isFalse);
      expect(playerBarTitleElement.dirty, isFalse);
      await tester.pump();
    }

    final barBox = tester.widget<FractionallySizedBox>(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.byType(FractionallySizedBox),
      ),
    );
    expect(barBox.widthFactor, closeTo(12.0 / 205.0, 0.001));
  });

  testWidgets('Top notch WindowInsets keeps RiVibe header compact and below 52px cutout',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 52, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 52, bottom: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);

    await _pumpRiVibeApp(tester, bridge);

    final avatarRect = tester.getRect(find.byKey(const ValueKey('profile-avatar-btn')));
    // Header avatar and inline mood pills stay strictly below the 52px status/cutout inset
    expect(avatarRect.top, greaterThanOrEqualTo(52.0));
    expect(avatarRect.bottom, lessThanOrEqualTo(98.0));

    final moodStripRect = tester.getRect(find.text('All').first);
    expect(moodStripRect.top, greaterThanOrEqualTo(52.0));
    expect((moodStripRect.center.dy - avatarRect.center.dy).abs(), lessThanOrEqualTo(6.0));
  });

  testWidgets('ArtworkImage downsamples thumbnails in memory and disables 160ms fade flash',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(devicePixelRatio: 2.0),
          child: Scaffold(
            body: ArtworkImage(
              src: 'https://example.invalid/cover.jpg',
              width: 44,
              height: 44,
              keepPreviousImage: true,
            ),
          ),
        ),
      ),
    );

    final img = tester.widget<CachedNetworkImage>(find.byType(CachedNetworkImage));
    expect(img.memCacheWidth, 96); // 44 * 2 = 88 clamped to min 96 instead of 2000px decode
    expect(img.memCacheHeight, 96);
    expect(img.fadeInDuration, Duration.zero);
    expect(img.useOldImageOnUrlChange, isTrue);
  });

  testWidgets('Bottom nav bar stays compact and opaque, and Search shows Artist profile + songs',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 37, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 37, bottom: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);

    final container = await _pumpRiVibeApp(tester, bridge);

    // Compact transparent gradient 5-tab bottom nav bar (no top-right history/stats/gear icons, <= 52dp above system inset)
    final navFinder = find.byKey(const ValueKey('bottom-nav-bar'));
    expect(navFinder, findsOneWidget);
    final navRect = tester.getRect(navFinder);
    expect(navRect.height - 24.0, lessThanOrEqualTo(52.0));
    expect(find.byTooltip('Listening history'), findsNothing);
    expect(find.byTooltip('Listening stats'), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsNothing);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Stats'), findsOneWidget);
    expect(find.byKey(const ValueKey('global-shuffle-fab')), findsOneWidget);

    // Switch to Search tab
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byKey(const ValueKey('global-shuffle-fab')), findsOneWidget);

    // Enter an artist query and pump past the 240ms search debounce
    await tester.enterText(find.byKey(const ValueKey('traditional-search-input')), 'Arpit Bala');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    // Filter chips / By popularity / About Artist button must be removed cleanly
    expect(find.text('By popularity'), findsNothing);
    expect(find.text('About Artist'), findsNothing);
    expect(find.text('Songs sorted by popularity'), findsNothing);

    // Unified Spotify-style list shows verified Artist + Tracks together
    final searchScrollable = find
        .descendant(of: find.byType(SearchScreen), matching: find.byType(Scrollable))
        .first;
    final artistRowFinder = find.byKey(const ValueKey('search-artist-row-Arpit Bala'));
    await tester.scrollUntilVisible(artistRowFinder, 180, scrollable: searchScrollable);
    await tester.pump();
    while (tester.getRect(artistRowFinder).bottom > 740) {
      await tester.drag(searchScrollable, const Offset(0, -180));
      await tester.pump();
    }
    expect(artistRowFinder, findsOneWidget);
    expect(
      find.descendant(of: artistRowFinder, matching: find.byIcon(Icons.verified_rounded)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: artistRowFinder, matching: find.text('Artist')),
      findsOneWidget,
    );
    expect(find.text('Rakhlo Tum Chupaake'), findsWidgets);

    // Tapping artist row opens full Artist Profile modal with Top Songs & About
    await tester.tap(artistRowFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(container.read(overlayProvider).artistInfo?.artistQuery, 'Arpit Bala');
    expect(find.text('Know About Artist'), findsOneWidget);
  });

  testWidgets(
      'SettingsScreen renders 5 Obsidian categories, syncs audio controls, clears cache & runs SAF backup flow',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    bridge.equalizerAvailable = false;
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);

    await tester.tap(find.byKey(const ValueKey('profile-avatar-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await tester.tap(find.text('Settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text('AUDIO & PLAYBACK'), findsOneWidget);

    // Tap Medium quality chip
    await tester.tap(find.text('Med'));
    await tester.pump();
    expect(container.read(settingsProvider).audioQuality, AudioQuality.medium);
    expect(bridge.engineConfigs.last['audioQuality'], AudioQuality.medium);

    final settingsScrollable = find
        .descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable))
        .first;

    Future<void> scrollToSafeArea(Finder target) async {
      await tester.scrollUntilVisible(target, 220, scrollable: settingsScrollable);
      await tester.pump();
      while (tester.getRect(target).bottom > 740) {
        await tester.drag(settingsScrollable, const Offset(0, -180));
        await tester.pump();
      }
    }

    // System Equalizer fallback toast when unavailable
    await scrollToSafeArea(find.text('System Equalizer'));
    await tester.tap(find.text('System Equalizer'));
    await tester.pump();
    expect(bridge.openEqualizerCount, 1);
    expect(
      container.read(playerProvider).toastMessage,
      'System Equalizer is unavailable on this device',
    );

    // Content & Discovery + Appearance & Lyrics sections
    await scrollToSafeArea(find.text('CONTENT & DISCOVERY'));
    expect(find.text('CONTENT & DISCOVERY'), findsOneWidget);

    await scrollToSafeArea(find.text('APPEARANCE & LYRICS'));
    expect(find.text('APPEARANCE & LYRICS'), findsOneWidget);

    // Privacy & Cache -> Clear Cache invokes native clearStreamCache()
    await scrollToSafeArea(find.text('PRIVACY & CACHE'));
    expect(find.text('PRIVACY & CACHE'), findsOneWidget);
    await scrollToSafeArea(find.text('Clear Cache'));
    await tester.tap(find.text('Clear Cache'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(bridge.clearStreamCacheCount, 1);

    // Backup, Sync & About -> Export & Import Backup
    await scrollToSafeArea(find.text('BACKUP, SYNC & ABOUT'));
    expect(find.text('BACKUP, SYNC & ABOUT'), findsOneWidget);
    await scrollToSafeArea(find.text('Export Backup'));
    await tester.tap(find.text('Export Backup'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(bridge.exportedBackups.length, 1);
    final exportedMap = jsonDecode(bridge.exportedBackups.first.jsonPayload) as Map<String, dynamic>;
    expect(exportedMap['schema'], StorageService.backupSchema);

    // Import valid backup with crossfadeSec = 7
    final modifiedExport = Map<String, dynamic>.from(exportedMap);
    modifiedExport['settings'] = const PlayerSettings(crossfadeSec: 7).toJson();
    bridge.mockImportPayload = jsonEncode(modifiedExport);
    await scrollToSafeArea(find.text('Import Backup'));
    await tester.tap(find.text('Import Backup'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(settingsProvider).crossfadeSec, 7);

    // Import invalid backup shows validation toast
    bridge.mockImportPayload = '{"schema":"invalid"}';
    await tester.tap(find.text('Import Backup'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(playerProvider).toastMessage, contains('Invalid backup'));

    container.read(playerProvider.notifier).clearToast();
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets(
      'NowPlayingSheet & PlayerBar honor dynamicAlbumTint, lyricsAutoLoad, lyricsFontScale, and quick speed/pitch controls',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);
    final settingsNotifier = container.read(settingsProvider.notifier);

    // Disabling dynamicAlbumTint switches mini-player progress bar to RiVibeColors.accent
    settingsNotifier.setDynamicAlbumTint(false);
    settingsNotifier.setLyricsAutoLoad(false);
    settingsNotifier.setLyricsFontScale(1.25);
    await tester.pump();

    final barContainer = tester.widget<Container>(
      find.descendant(
        of: find.descendant(
          of: find.byType(PlayerBar),
          matching: find.byType(FractionallySizedBox),
        ),
        matching: find.byType(Container),
      ),
    );
    expect(barContainer.color, RiVibeColors.accent);

    // Open NowPlayingSheet and expand Lyrics tab while lyricsAutoLoad == false
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Rakhlo Tum Chupaake'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    // Re-trigger track load with lyricsAutoLoad=false so initial lyrics are cleared
    await container.read(playerProvider.notifier).playTrack(_widgetCatalog()[1], contextTracks: _widgetCatalog());
    await tester.pump();

    await tester.tap(find.text('Lyrics').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));

    expect(find.text('Auto-load lyrics is paused'), findsOneWidget);
    await tester.tap(find.text('Load Lyrics'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Scaled synced lyric line should reflect 16.0 * 1.25 = 20.0 (animated via AnimatedDefaultTextStyle)
    final lyricElement = tester.element(find.text('First verse line'));
    expect(DefaultTextStyle.of(lyricElement).style.fontSize, closeTo(20.0, 0.1));

    // Collapse drawer and open menu dialog -> verify speed & pitch controls
    await tester.tap(find.byTooltip('Minimize panel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(find.byTooltip('Playlist options'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('PLAYBACK SPEED & PITCH'), findsOneWidget);
    await tester.tap(find.text('1.25x'));
    await tester.pump();
    expect(container.read(settingsProvider).playbackSpeed, 1.25);

    await tester.tap(find.byTooltip('Increase pitch'));
    await tester.pump();
    expect(container.read(settingsProvider).pitchSemitones, 1);

    container.read(playerProvider.notifier).clearToast();
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('Library History groups by date, filters Local/text, shuffles & shows Stats ranges',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final history = HistoryStorage.inMemory();
    final now = DateTime.now();
    final todayMs = DateTime(now.year, now.month, now.day, 12, 0).millisecondsSinceEpoch;
    final yesterdayMs = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(hours: 12))
        .millisecondsSinceEpoch;
    final oldMs = DateTime(now.year - 1, 5, 10, 10, 0).millisecondsSinceEpoch;

    await history.insert(
      PlayHistoryEntry(
        trackId: 'wt-1',
        title: 'Rakhlo Tum Chupaake',
        artist: 'Arpit Bala, Adil',
        artworkUrl: '',
        durationSec: 205,
        playedAtMs: todayMs,
        listenedSec: 180,
        sourceType: 'local',
      ),
    );
    await history.insert(
      PlayHistoryEntry(
        trackId: 'wt-2',
        title: 'Shaayar',
        artist: 'Bharat Chauhan, Seedhe Maut',
        artworkUrl: '',
        durationSec: 275,
        playedAtMs: yesterdayMs,
        listenedSec: 240,
        sourceType: 'stream',
      ),
    );
    await history.insert(
      PlayHistoryEntry(
        trackId: 'wt-3',
        title: '11K',
        artist: 'Seedhe Maut',
        artworkUrl: '',
        durationSec: 174,
        playedAtMs: oldMs,
        listenedSec: 120,
        sourceType: 'stream',
      ),
    );

    final container = await _pumpRiVibeApp(tester, bridge, historyStorage: history);

    // Bottom nav tab #4 navigates straight to History
    await tester.tap(find.text('History'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('Older'), findsOneWidget);

    // Toggle Local filter chip -> narrows down to local entry only
    await tester.tap(find.text('Local'));
    await tester.pump();
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Older'), findsNothing);

    // Shuffle FAB plays from filtered history
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(container.read(playerProvider).currentTrack?.id, 'wt-1');

    // Bottom nav tab #5 opens Stats & verifies 1W vs All Time range toggle
    await tester.tap(find.text('Stats'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Top Artists'), findsOneWidget);
    expect(find.byType(CircleAvatar), findsNothing);
    expect(find.text('Arpit Bala'), findsOneWidget);
    expect(find.text('Adil'), findsOneWidget);
    expect(find.text('Seedhe Maut'), findsOneWidget);
    expect(find.text('Top Songs'), findsOneWidget);
    expect(find.text('Top Moods & Genres'), findsOneWidget);
    expect(find.text('2'), findsWidgets); // 2 plays within 1W

    await tester.tap(find.text('All Time'));
    await tester.pump();
    expect(find.text('3'), findsWidgets); // 3 plays across All Time
  });

  testWidgets('Category keeps PlayerBar visible, Verified Artist badge & Home shelves render',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await _pumpRiVibeApp(tester, bridge);
    await tester.pump(const Duration(milliseconds: 300));

    // Home renders Photo-1 discovery shelves (scroll down to inspect Trending community playlists)
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -520));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Trending community playlists'), findsOneWidget);

    // Search screen shows Vibe & Genre grid; tapping a category preserves PlayerBar
    await tester.tap(find.text('Search').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('BROWSE BY VIBE & GENRE'), findsOneWidget);
    final vibeCard = find.byKey(const ValueKey('vibe-cat-hindi'));
    await tester.ensureVisible(vibeCard);
    await tester.tap(vibeCard);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // PlayerBar remains visible and interactive inside CategoryBrowseSheet
    expect(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Rakhlo Tum Chupaake'),
      ),
      findsOneWidget,
    );

    // Close category sheet cleanly
    await tester.tap(find.byTooltip('Close category'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Scroll Search back up to Reveal TextField and search an Artist
    await tester.drag(find.byType(CustomScrollView).last, const Offset(0, 350));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('traditional-search-input')), 'Seedhe Maut');
    await tester.pump(const Duration(milliseconds: 380));
    await tester.pump(const Duration(milliseconds: 200));

    final searchScrollable2 = find
        .descendant(of: find.byType(SearchScreen), matching: find.byType(Scrollable))
        .first;
    final artistRow = find.byKey(const ValueKey('search-artist-row-Seedhe Maut'));
    await tester.scrollUntilVisible(artistRow, 180, scrollable: searchScrollable2);
    await tester.pump();
    while (tester.getRect(artistRow).bottom > 740) {
      await tester.drag(searchScrollable2, const Offset(0, -180));
      await tester.pump();
    }
    expect(artistRow, findsOneWidget);
    expect(
      find.descendant(of: artistRow, matching: find.byIcon(Icons.verified_rounded)),
      findsOneWidget,
    );
    expect(find.descendant(of: artistRow, matching: find.text('Artist')), findsOneWidget);

    // Open NowPlaying & Queue drawer, then minimize smoothly (Offstage hides drawer when collapsed)
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Rakhlo Tum Chupaake'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    await tester.tap(find.text('Queue').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('Up Next ('), findsOneWidget);

    await tester.tap(find.byTooltip('Minimize panel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byTooltip('Minimize panel').hitTestable(), findsNothing);
  });

  testWidgets(
      'Account avatar Sign Up -> save playlist/liked songs -> Sign Out -> Sign In auto-restores',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);

    // Open left-side Account & Settings drawer from top-left Avatar
    await tester.tap(find.byKey(const ValueKey('profile-avatar-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));
    final closeDrawerRect = tester.getRect(find.byTooltip('Close account drawer'));
    expect(closeDrawerRect.right, lessThanOrEqualTo(340));
    expect(find.text('Your RiVibe Account'), findsOneWidget);

    await tester.tap(find.text('Create Account'));
    await tester.pump();

    await tester.enterText(find.byKey(const ValueKey('auth-name-field')), 'Sameer');
    await tester.enterText(find.byKey(const ValueKey('auth-email-field')), 'sameer@rivibe.app');
    await tester.enterText(find.byKey(const ValueKey('auth-password-field')), 'secret123');
    await tester.tap(find.byKey(const ValueKey('auth-submit-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Sameer'), findsWidgets);
    expect(find.text('Synced'), findsOneWidget);

    // Close left-side account drawer by tapping backdrop on the right
    await tester.tapAt(const Offset(390, 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));

    // Avatar now reflects logged-in user initial 'S'
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('profile-avatar-btn')),
        matching: find.text('S'),
      ),
      findsOneWidget,
    );

    // Create playlist & like track while signed in
    final lib = container.read(libraryProvider.notifier);
    final created = lib.createPlaylist('Late Night Road', initialTrack: _widgetCatalog().first);
    lib.toggleLike(_widgetCatalog()[1]);
    await tester.pump(const Duration(milliseconds: 650));

    // Sign out -> verify clean guest library
    await tester.tap(find.byKey(const ValueKey('profile-avatar-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Sign Out'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(
      container.read(libraryProvider).playlists.any((p) => p.id == created.id),
      isFalse,
    );
    expect(container.read(libraryProvider).tasteProfile.likedTrackIds, isEmpty);

    // Log back in -> saved playlist & liked song automatically restore
    await tester.enterText(find.byKey(const ValueKey('auth-email-field')), 'sameer@rivibe.app');
    await tester.enterText(find.byKey(const ValueKey('auth-password-field')), 'secret123');
    await tester.tap(find.byKey(const ValueKey('auth-submit-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(
      container.read(libraryProvider).playlists.any((p) => p.name == 'Late Night Road'),
      isTrue,
    );
    expect(
      container.read(libraryProvider).tasteProfile.likedTrackIds,
      contains(_widgetCatalog()[1].id),
    );
  });

  testWidgets('Library renders Local Music scanner & Smart Offline Cached section with pin/remove',
      (tester) async {
    final bridge = _WidgetFakeBridge()
      ..scannedLocalTracks = [
        const Track(
          id: 'local-77',
          title: 'Local Acoustic Demo',
          artist: 'Device Artist',
          album: 'My Phone',
          artworkUrl: '',
          audioUrl: 'content://media/external/audio/media/77',
          streamType: StreamType.full,
          durationSec: 185,
          genres: ['Local'],
          moods: ['for-you'],
          source: MusicProviderId.local,
        ),
      ]
      ..offlineCachedEntries.add(
        const CachedAudioEntry(
          trackId: 'wt-1',
          youtubeVideoId: '',
          title: 'Rakhlo Tum Chupaake',
          artist: 'Arpit Bala, Adil',
          album: 'Keychain Laalu',
          artworkUrl: '',
          durationSec: 205,
          playCount: 4,
          lastPlayedMs: 1700000000000,
          byteSize: 4 * 1024 * 1024,
          pinned: false,
          localUri: 'file:///cache/wt-1.m4a',
        ),
      );
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await _pumpRiVibeApp(tester, bridge);

    await tester.tap(find.text('Library'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    // Local tab: scan & show device song
    await tester.ensureVisible(find.text('Local (0)'));
    await tester.tap(find.text('Local (0)'));
    await tester.pump();
    expect(find.text('Scan Local Music'), findsOneWidget);

    await tester.tap(find.text('Scan Local Music'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Local Acoustic Demo'), findsOneWidget);

    // Cached tab: show smart cached song with play count & pin/remove
    await tester.ensureVisible(find.text('Cached (1)'));
    await tester.tap(find.text('Cached (1)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('Smart Offline Cache'), findsOneWidget);
    expect(find.textContaining('4 plays • 4.0 MB'), findsOneWidget);

    await tester.tap(find.byTooltip('Pin offline'));
    await tester.pump();
    expect(bridge.offlineCachedEntries.first.pinned, isTrue);

    await tester.tap(find.byTooltip('Remove from cache'));
    await tester.pump();
    expect(bridge.offlineCachedEntries, isEmpty);

    // Verify Spotify-style contextual header titles replace RiVibe logo & Shuffle FAB spans all tabs
    expect(find.text('Your Library'), findsOneWidget);
    expect(find.text('RiVibe'), findsNothing);
    expect(find.byKey(const ValueKey('global-shuffle-fab')), findsOneWidget);
    await tester.tap(find.text('History'));
    await tester.pump();
    expect(find.text('Your History'), findsOneWidget);
    expect(find.byKey(const ValueKey('global-shuffle-fab')), findsOneWidget);
    await tester.tap(find.text('Stats'));
    await tester.pump();
    expect(find.text('Your Stats'), findsOneWidget);
    expect(find.byKey(const ValueKey('global-shuffle-fab')), findsOneWidget);
    expect(
      buildRiVibeTheme().textTheme.bodyMedium?.fontFamily,
      ThemeData.dark(useMaterial3: true).textTheme.bodyMedium?.fontFamily,
    );
  });

  testWidgets('Tapping another tab closes an open remote playlist or category overlay',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);
    final overlay = container.read(overlayProvider.notifier);

    // Simulate opening a remote playlist sheet (e.g. Jailer 2) over Home
    overlay.openRemotePlaylist(
      const RemotePlaylistSummary(
        id: 'rem-pl-1',
        title: 'Jailer 2',
        subtitle: 'Anirudh Ravichander',
        playlistId: 'PL-jailer-2',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(container.read(overlayProvider).activeRemotePlaylist?.title, 'Jailer 2');

    // Tapping Search bottom tab must close the open playlist and switch tab
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(container.read(overlayProvider).activeTab, AppTab.search);
    expect(container.read(overlayProvider).activeRemotePlaylist, isNull);

    // Open a category overlay and verify tapping Library dismisses it immediately
    overlay.openCategory(
      const ExploreCategory(
        id: 'cat-1',
        title: 'Workout Hits',
        colorValue: 0xFF7C5CFF,
        browseId: 'FEmusic_moods_and_genres_category',
        query: 'Workout Hits',
      ),
    );
    await tester.pump();
    expect(container.read(overlayProvider).activeCategory?.title, 'Workout Hits');

    await tester.tap(find.text('Library'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(container.read(overlayProvider).activeTab, AppTab.library);
    expect(container.read(overlayProvider).activeCategory, isNull);
  });

  testWidgets('NowPlaying Spotify-style swipe plays next on swipe left and previous on swipe right',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);
    final tracks = _widgetCatalog();
    await container.read(playerProvider.notifier).playTrack(tracks[0], contextTracks: tracks);
    await tester.pump();

    // Open NowPlayingSheet
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text(tracks[0].title),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));
    expect(container.read(overlayProvider).nowPlayingOpen, isTrue);
    expect(container.read(playerProvider).currentTrack?.id, tracks[0].id);

    final gestureArea = find.byKey(const ValueKey('now-playing-gesture-area'));
    expect(gestureArea, findsOneWidget);

    // Swipe left -> next song
    await tester.fling(gestureArea, const Offset(-180, 0), 900);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(container.read(playerProvider).currentTrack?.id, tracks[1].id);

    // Simulate > 3s elapsed playback to ensure swipe right still returns to previous song directly
    container.read(playerProvider.notifier).seekTo(12);
    await tester.pump();

    // Swipe right -> previous song
    await tester.fling(gestureArea, const Offset(180, 0), 900);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(container.read(playerProvider).currentTrack?.id, tracks[0].id);

    container.read(playerProvider.notifier).clearToast();
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('ArtistInfoModal shows More toggle on famous songs plus Albums, Singles, Playlists and Related Artists',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final sixTracks = [
      for (var i = 1; i <= 6; i++)
        Track(
          id: 'pm-$i',
          title: 'Post Hit $i',
          artist: 'Post Malone',
          album: 'AUSTIN',
          artworkUrl: '',
          youtubeVideoId: 'vid-$i',
          streamType: StreamType.youtube,
          durationSec: 200,
          genres: const ['Pop'],
          moods: const ['for-you'],
          source: MusicProviderId.youtube,
          popularity: 99 - i,
        ),
    ];

    final richApi = _RichArtistFakeApi(
      bridge,
      richProfile: ArtistProfileInfo(
        name: 'Post Malone',
        subtitle: '211M monthly audience',
        monthlyAudience: '211M monthly audience',
        bio: 'Post Malone artist bio.\n\nFrom Wikipedia (https://en.wikipedia.org/wiki/Post_Malone) under Creative Commons Attribution CC-BY-SA 3.0 (http://creativecommons.org/licenses/by-sa/3.0/)',
        artworkUrl: '',
        genres: const ['Pop', 'Hip-Hop'],
        topTracks: sixTracks,
        albums: const [
          RemotePlaylistSummary(
            id: 'alb-1',
            title: 'F-1 Trillion',
            subtitle: '2024',
            browseId: 'MPREb_1',
            explicit: true,
          ),
        ],
        singles: const [
          RemotePlaylistSummary(
            id: 'sng-1',
            title: 'Cold',
            subtitle: 'Single • 2025',
            browseId: 'MPREb_2',
          ),
        ],
        playlists: const [
          RemotePlaylistSummary(
            id: 'pl-1',
            title: 'Post Malone - Official Music Videos',
            subtitle: 'Playlist • Post Malone',
            browseId: 'VLPL_1',
          ),
        ],
        relatedArtists: const [
          RelatedArtistSummary(
            name: 'Khalid',
            subtitle: '211M monthly audience',
            browseId: 'UC_khalid',
          ),
        ],
      ),
    );

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        storageServiceProvider.overrideWithValue(StorageService(prefs)),
        nativeAudioBridgeProvider.overrideWithValue(bridge),
        musicApiServiceProvider.overrideWithValue(richApi),
        historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        accountDbProvider.overrideWithValue(AccountDb.inMemory()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const RiVibeApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    container.read(overlayProvider.notifier).openArtistInfo('Post Malone');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    // Top 5 tracks shown initially; 6th appears after tapping More
    expect(find.text('Top Songs (6)'), findsOneWidget);
    expect(find.text('Post Hit 1'), findsOneWidget);
    expect(find.text('Post Hit 6'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('artist-songs-more-btn')));
    await tester.pump();
    expect(find.text('Post Hit 6'), findsOneWidget);

    // Scroll down to verify Albums, Singles & EPs, Playlists by Artist, and Fans might also like
    final modalScrollable = find
        .descendant(
          of: find.byType(ArtistInfoModal),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Albums'),
      220,
      scrollable: modalScrollable,
    );
    expect(find.text('F-1 Trillion'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Singles & EPs'),
      220,
      scrollable: modalScrollable,
    );
    expect(find.text('Cold'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Playlists by Post Malone'),
      220,
      scrollable: modalScrollable,
    );
    expect(find.text('Post Malone - Official Music Videos'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Fans might also like'),
      220,
      scrollable: modalScrollable,
    );
    expect(find.text('Khalid'), findsOneWidget);
    // Yellow-marked removals: related-artist subscriber/monthly-audience labels & Wikipedia CC footer
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('artist-related-shelf')),
        matching: find.text('211M monthly audience'),
      ),
      findsNothing,
    );

    await tester.scrollUntilVisible(
      find.text('ABOUT'),
      220,
      scrollable: modalScrollable,
    );
    expect(find.text('Post Malone artist bio.'), findsOneWidget);
    expect(find.textContaining('From Wikipedia'), findsNothing);
    expect(find.textContaining('Creative Commons Attribution'), findsNothing);
  });

  testWidgets('SearchScreen keeps single search input without Vibe/Instant Search boxes and resolves typo queries',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final traditionalInput = find.byKey(const ValueKey('traditional-search-input'));
    expect(traditionalInput, findsOneWidget);
    expect(find.byKey(const ValueKey('vibe-search-input')), findsNothing);
    expect(find.byKey(const ValueKey('instant-results-dropdown')), findsNothing);
    expect(find.text('INSTANT SEARCH'), findsNothing);

    // Simulate incremental typo typing journey -> "Blinding Lites"
    await tester.enterText(traditionalInput, 'Bli');
    await tester.pump();
    await tester.enterText(traditionalInput, 'Blinding Lit');
    await tester.pump();
    await tester.enterText(traditionalInput, 'Blinding Lites');
    await tester.pump(const Duration(milliseconds: 300));

    // Typo auto-correction still resolves without the Instant Search dropdown card
    expect(find.byKey(const ValueKey('typo-correction-banner')), findsOneWidget);
    expect(container.read(libraryProvider).correctedSearchQuery, 'Blinding Lights');
    expect(find.byKey(const ValueKey('instant-results-dropdown')), findsNothing);
  });

  testWidgets('SettingsScreen Autoplay toggle syncs infiniteRadio and QueueList restores clean UI without duration timer',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);

    await container.read(playerProvider.notifier).playTrack(_widgetCatalog().first);
    await tester.pump();

    // Verify older clean QueueList UI without extra section banners or header duration timer
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Rakhlo Tum Chupaake'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    await tester.tap(find.text('Queue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));

    expect(find.text('Autoplaying similar music'), findsOneWidget);
    expect(find.byKey(const ValueKey('queue-explicit-section-header')), findsNothing);
    expect(find.byKey(const ValueKey('queue-autoplay-section-header')), findsNothing);
    // Remaining queue duration timer on right side of Autoplaying similar music is removed
    expect(find.textContaining(RegExp(r'\d+m \d+s')), findsNothing);

    // Close Now Playing and verify SettingsScreen Autoplay toggle
    container.read(overlayProvider.notifier).setNowPlayingExpanded(false);
    container.read(overlayProvider.notifier).closeNowPlaying();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    await tester.tap(find.byKey(const ValueKey('profile-avatar-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await tester.tap(find.text('Settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    final autoplayTile = find.byKey(const ValueKey('settings-autoplay-toggle'));
    await tester.scrollUntilVisible(
      autoplayTile,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(
      find.text('Autoplay: Keep the music going with similar tracks when your queue ends.'),
      findsOneWidget,
    );
    expect(container.read(playerProvider).infiniteRadio, isTrue);

    await tester.tap(autoplayTile);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(container.read(settingsProvider).autoplayEnabled, isFalse);
    expect(container.read(playerProvider).infiniteRadio, isFalse);
  });

  testWidgets(
      'NowPlayingSheet opens Queue only from swipe zone above SeekBar while bottom bar ignores vertical swipe and Slider scrubs',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Rakhlo Tum Chupaake'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    final swipeZone = find.byKey(const ValueKey('now-playing-seekbar-swipe-zone'));
    final bottomBar = find.byKey(const ValueKey('now-playing-bottom-bar'));
    final slider = find.byType(Slider);
    expect(swipeZone, findsOneWidget);
    expect(bottomBar, findsOneWidget);
    expect(slider, findsOneWidget);

    // Geometry: invisible swipe zone sits directly above the SeekBar (Slider) without a visible notch
    expect(tester.getRect(swipeZone).bottom, lessThanOrEqualTo(tester.getRect(slider).top + 8));
    expect(find.descendant(of: swipeZone, matching: find.byType(Container)), findsNothing);

    // Bottom bar vertical swipe up must NOT expand the Queue drawer
    await tester.drag(bottomBar, const Offset(0, -140));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(container.read(overlayProvider).nowPlayingExpanded, isFalse);

    // Horizontal drag directly on SeekBar scrubs without opening Queue drawer
    await tester.drag(slider, const Offset(120, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(container.read(overlayProvider).nowPlayingExpanded, isFalse);
    expect(container.read(playerProvider).currentTime, greaterThan(10));

    // Vertical swipe up inside the touch-interceptor zone above SeekBar opens Queue drawer
    await tester.drag(swipeZone, const Offset(0, -150));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));
    expect(container.read(overlayProvider).nowPlayingExpanded, isTrue);
    expect(container.read(overlayProvider).nowPlayingTab, 'queue');
  });

  testWidgets('Phase 3: LyricShareSheet toggles themes, romanization & opens cleanly', (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
          nativeAudioBridgeProvider.overrideWithValue(bridge),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: LyricShareSheet(
              track: _widgetCatalog().first,
              lines: const [
                'तेरी मेरी कहानी',
                'दिल की बात सुनो',
                'Just a golden sky',
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Share Lyric Card'), findsOneWidget);
    expect(find.text('Romanize'), findsOneWidget);
    expect(find.text('Share Card'), findsOneWidget);
    expect(find.text('RiVibe'), findsOneWidget);

    await tester.tap(find.text('Crimson'));
    await tester.pump();
    expect(find.text('Copy Quote'), findsOneWidget);
  });

  testWidgets('Phase 4: StatsScreen shows Listening DNA & saves Current Era Mix, Library opens Import',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);
    await container.read(historyStorageProvider).insert(
          PlayHistoryEntry(
            trackId: 'w-1',
            title: 'Rakhlo Tum Chupaake',
            artist: 'Arpit Bala',
            artworkUrl: '',
            durationSec: 210,
            playedAtMs: DateTime.now().millisecondsSinceEpoch,
            listenedSec: 180,
            sourceType: 'stream',
          ),
        );
    container.read(historyRevisionProvider.notifier).bump();

    // Open Library tab -> Import button opens Import Playlist sheet
    await tester.tap(find.text('Library'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('Import'), findsOneWidget);
    await tester.tap(find.text('Import'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(find.text('Import Playlist'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    // Open Stats tab -> Listening DNA & Save My Current Era Mix creates playlist
    await tester.tap(find.text('Stats'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));
    expect(find.text('Listening DNA'), findsOneWidget);
    final beforeCount = container.read(libraryProvider).playlists.length;
    await tester.tap(find.byKey(const ValueKey('save-era-mix-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(container.read(libraryProvider).playlists.length, beforeCount + 1);
  });

  testWidgets('Phase 5: JamHostSheet works with zero setup on same Wi-Fi/hotspot', (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        storageServiceProvider.overrideWithValue(StorageService(prefs)),
        nativeAudioBridgeProvider.overrideWithValue(bridge),
        musicApiServiceProvider.overrideWithValue(_WidgetFakeApi(bridge)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: JamHostSheet()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Shared Jam Queue'), findsOneWidget);
    expect(find.text('Works on same Wi-Fi or your hotspot'), findsOneWidget);

    await tester.runAsync(() async {
      await container.read(jamProvider.notifier).startJam(hostName: 'Host', forceLocalWifi: true);
    });
    await tester.pump();

    expect(find.text('LOCAL WI-FI ROOM'), findsOneWidget);
    expect(find.text('Copy Invite Link'), findsOneWidget);

    await tester.runAsync(() => container.read(jamProvider.notifier).endJam());
    await tester.pump();
    expect(container.read(jamProvider).isActive, isFalse);
  });

  testWidgets('SearchScreen displays matching playlists section alongside track results',
      (tester) async {
    final bridge = _WidgetFakeBridge()
      ..mockSearchPlaylists = const [
        RemotePlaylistSummary(
          id: 'pl-sr-1',
          title: 'Monsoon Chill Mix',
          subtitle: 'Playlist • RiVibe',
          artworkUrl: '',
          browseId: 'VLPL_monsoon',
          playlistId: 'PL_monsoon',
        ),
      ];
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await _pumpRiVibeApp(tester, bridge);
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));

    await tester.enterText(find.byKey(const ValueKey('traditional-search-input')), 'Monsoon');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    expect(find.text('PLAYLISTS'), findsOneWidget);
    expect(find.text('Monsoon Chill Mix'), findsOneWidget);
  });

  testWidgets('Delete confirmations protect playlists/history & swipe down refreshes Home',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);
    // Home has RefreshIndicator (pull-to-refresh)
    expect(find.byType(RefreshIndicator), findsWidgets);

    // Create a playlist in Library, open it, tap Delete -> Cancel keeps it, Delete removes it
    container.read(libraryProvider.notifier).createPlaylistWithTracks(
          'Weekend Mix',
          [_widgetCatalog().first],
        );
    await tester.tap(find.text('Library'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await tester.tap(find.text('Weekend Mix'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('1 track'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete playlist'));
    await tester.pumpAndSettle();
    expect(find.text('Delete playlist?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(container.read(libraryProvider).playlists.any((p) => p.name == 'Weekend Mix'), isTrue);

    await tester.tap(find.byTooltip('Delete playlist'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(container.read(libraryProvider).playlists.any((p) => p.name == 'Weekend Mix'), isFalse);

    // History clear asks confirmation before removing entries
    await container.read(historyStorageProvider).insert(
          PlayHistoryEntry(
            trackId: 'h-1',
            title: 'History Song',
            artist: 'History Artist',
            artworkUrl: '',
            durationSec: 180,
            playedAtMs: DateTime.now().millisecondsSinceEpoch,
            listenedSec: 90,
            sourceType: 'stream',
          ),
        );
    container.read(historyRevisionProvider.notifier).bump();
    await tester.tap(find.text('History'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('History Song'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear history'));
    await tester.pumpAndSettle();
    expect(find.text('Clear listening history?'), findsOneWidget);
    await tester.tap(find.text('Clear All'));
    await tester.pumpAndSettle();
    expect(find.text('History Song'), findsNothing);
  });

  testWidgets('RemotePlaylistSheet Play All and track tap queue all tracks of the playlist',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    const playlistTracks = [
      Track(
        id: 'pl-r1',
        title: 'Aarzu',
        artist: 'Noor',
        album: 'Peace',
        artworkUrl: '',
        youtubeVideoId: 'yt-r1',
        streamType: StreamType.youtube,
        durationSec: 195,
        genres: ['Indie'],
        moods: ['chill'],
        source: MusicProviderId.youtube,
      ),
      Track(
        id: 'pl-r2',
        title: 'Udi Udi',
        artist: 'Aneesh',
        album: 'Peace',
        artworkUrl: '',
        youtubeVideoId: 'yt-r2',
        streamType: StreamType.youtube,
        durationSec: 210,
        genres: ['Indie'],
        moods: ['chill'],
        source: MusicProviderId.youtube,
      ),
      Track(
        id: 'pl-r3',
        title: 'Taare',
        artist: 'Farak',
        album: 'Peace',
        artworkUrl: '',
        youtubeVideoId: 'yt-r3',
        streamType: StreamType.youtube,
        durationSec: 205,
        genres: ['Indie'],
        moods: ['chill'],
        source: MusicProviderId.youtube,
      ),
    ];

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.saveQueueState(_widgetCatalog(), 0);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          nativeAudioBridgeProvider.overrideWithValue(bridge),
          musicApiServiceProvider.overrideWithValue(
            _FixedPlaylistFakeApi(
              bridge,
              detail: const RemotePlaylistDetail(
                title: 'Peace',
                subtitle: 'Syrax3691',
                artworkUrl: '',
                tracks: playlistTracks,
              ),
            ),
          ),
          historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
          accountDbProvider.overrideWithValue(AccountDb.inMemory()),
        ],
        child: const RiVibeApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    final container = ProviderScope.containerOf(tester.element(find.byType(RiVibeApp)));

    container.read(overlayProvider.notifier).openRemotePlaylist(
          const RemotePlaylistSummary(
            id: 'VLPL_peace',
            title: 'Peace',
            subtitle: 'Syrax3691',
            browseId: 'VLPL_peace',
            playlistId: 'PL_peace',
          ),
        );
    await tester.pumpAndSettle();

    final sheetFinder = find.byType(RemotePlaylistSheet);
    expect(find.descendant(of: sheetFinder, matching: find.text('Peace')), findsOneWidget);
    expect(find.descendant(of: sheetFinder, matching: find.text('Aarzu')), findsOneWidget);
    expect(find.descendant(of: sheetFinder, matching: find.text('Udi Udi')), findsOneWidget);
    expect(find.descendant(of: sheetFinder, matching: find.text('Taare')), findsOneWidget);

    // 1. Pressing Play All queues ALL songs of the playlist in order
    await tester.tap(find.descendant(of: sheetFinder, matching: find.text('Play All')));
    await tester.pumpAndSettle();
    var pState = container.read(playerProvider);
    expect(pState.currentTrack?.id, 'pl-r1');
    expect(pState.queue.map((t) => t.id).toList(), ['pl-r1', 'pl-r2', 'pl-r3']);
    expect(pState.queueIndex, 0);

    // 2. Tapping a specific song inside the playlist starts at that song with full playlist queue
    await tester.tap(find.descendant(of: sheetFinder, matching: find.text('Taare')));
    await tester.pumpAndSettle();
    pState = container.read(playerProvider);
    expect(pState.currentTrack?.id, 'pl-r3');
    expect(pState.queue.map((t) => t.id).toList(), ['pl-r1', 'pl-r2', 'pl-r3']);
    expect(pState.queueIndex, 2);

    // 3. Pressing Shuffle queues all playlist songs starting with the shuffled track
    await tester.tap(find.descendant(of: sheetFinder, matching: find.text('Shuffle')));
    await tester.pumpAndSettle();
    pState = container.read(playerProvider);
    expect(pState.queue.length, 3);
    expect(pState.queue.map((t) => t.id).toSet(), {'pl-r1', 'pl-r2', 'pl-r3'});
    expect(pState.queueIndex, 0);

    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('NowPlaying options sheet closes on swipe down and SeekBar scrubs forward/backward without snapback',
      (tester) async {
    final bridge = _WidgetFakeBridge();
    addTearDown(bridge.controller.close);
    tester.view.physicalSize = const Size(412, 680);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = await _pumpRiVibeApp(tester, bridge);
    await tester.tap(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Rakhlo Tum Chupaake'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    // Open ... options sheet (tall modal body on compact viewport)
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    expect(find.text('ADD TO PLAYLIST'), findsOneWidget);

    // Swipe down directly on scrollable sheet body closes the modal
    await tester.drag(find.text('ADD TO PLAYLIST'), const Offset(0, 180));
    await tester.pumpAndSettle();
    expect(find.text('ADD TO PLAYLIST'), findsNothing);

    // Scrub forward on SeekBar -> seeks cleanly and resists stale native ticks
    final slider = find.byType(Slider);
    expect(slider, findsOneWidget);
    final sliderRect = tester.getRect(slider);
    final startLeft = Offset(sliderRect.left + 20, sliderRect.center.dy);
    await tester.dragFrom(startLeft, const Offset(200, 0));
    await tester.pump();
    final forwardPos = container.read(playerProvider).currentTime;
    expect(forwardPos, greaterThan(40));

    final activeId = container.read(playerProvider).currentTrack!.id;
    final dur = container.read(playerProvider).duration;
    bridge.controller.add(
      PlaybackStateEvent(
        NativePlaybackSnapshot(
          trackId: activeId,
          isPlaying: true,
          currentTime: 2.0,
          duration: dur,
          isBuffering: false,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(playerProvider).currentTime, closeTo(forwardPos, 0.5));

    // Scrub backward on SeekBar -> moves backward cleanly
    final midRight = Offset(sliderRect.left + 220, sliderRect.center.dy);
    await tester.dragFrom(midRight, const Offset(-140, 0));
    await tester.pump();
    expect(container.read(playerProvider).currentTime, lessThan(forwardPos - 20));
  });
}

class _FixedPlaylistFakeApi extends _WidgetFakeApi {
  _FixedPlaylistFakeApi(super.bridge, {required this.detail});
  final RemotePlaylistDetail detail;

  @override
  Future<RemotePlaylistDetail> fetchPlaylistTracks({
    required RemotePlaylistSummary summary,
    List<Track> catalogFallback = const [],
    int limit = 300,
  }) async =>
      detail;
}

class _RichArtistFakeApi extends _WidgetFakeApi {
  _RichArtistFakeApi(super.bridge, {required this.richProfile});
  final ArtistProfileInfo richProfile;

  @override
  Future<ArtistProfileInfo> fetchArtistProfile(
    String artistName, {
    List<Track> catalogFallback = const [],
  }) async {
    return richProfile;
  }
}
