import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:rivibe/app.dart';
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/screens/home_screen.dart';
import 'package:rivibe/services/music_apis.dart';
import 'package:rivibe/services/native_audio_bridge.dart';
import 'package:rivibe/services/storage_service.dart';
import 'package:rivibe/state/app_providers.dart';
import 'package:rivibe/state/overlay_provider.dart';
import 'package:rivibe/state/player_provider.dart';
import 'package:rivibe/widgets/artwork_image.dart';
import 'package:rivibe/widgets/player_bar.dart';
import 'package:rivibe/widgets/playlist_cover.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _WidgetFakeBridge implements NativeAudioBridge {
  final StreamController<NativeAudioEvent> controller =
      StreamController<NativeAudioEvent>.broadcast();

  int minimizeCount = 0;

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
  Future<LyricsResult> fetchLyrics(String artist, String title) async => LyricsResult(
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
  _WidgetFakeBridge fakeBridge,
) async {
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
      ],
      child: const RiVibeApp(),
    ),
  );
  await tester.pump(const Duration(milliseconds: 350));

  final element = tester.element(find.byType(RiVibeApp));
  return ProviderScope.containerOf(element);
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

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

    expect(find.text('RiVibe'), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Search'), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);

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

    final titleRect = tester.getRect(find.text('RiVibe'));
    // Header brand stays strictly below the 52px status/cutout inset without excessive padding
    expect(titleRect.top, greaterThanOrEqualTo(52.0));
    expect(titleRect.bottom, lessThanOrEqualTo(98.0));

    final moodStripRect = tester.getRect(find.text('All').first);
    expect(moodStripRect.top - titleRect.bottom, lessThanOrEqualTo(36.0));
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

    // Compact opaque bottom nav bar (no translucent bleed-through, <= 52dp above system inset)
    final navMaterialFinder = find.byWidgetPredicate(
      (w) => w is Material && w.color == const Color(0xFF0A0D14),
    );
    expect(navMaterialFinder, findsOneWidget);
    final navRect = tester.getRect(navMaterialFinder);
    expect(navRect.height - 24.0, lessThanOrEqualTo(52.0));

    // Switch to Search tab
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    // Enter an artist query and pump past the 280ms search debounce
    await tester.enterText(find.byType(TextField), 'Arpit Bala');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    final artistCardFinder = find.byKey(const ValueKey('search-artist-card'));
    expect(artistCardFinder, findsOneWidget);
    expect(find.text('ARTIST'), findsOneWidget);
    expect(
      find.descendant(of: artistCardFinder, matching: find.text('Arpit Bala')),
      findsOneWidget,
    );
    expect(find.text('About Artist'), findsOneWidget);
    expect(find.text('Songs by Arpit Bala'), findsOneWidget);
    expect(find.text('Rakhlo Tum Chupaake'), findsWidgets);

    // Open full artist profile modal from Search card
    await tester.tap(find.text('About Artist'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(container.read(overlayProvider).artistInfo?.artistQuery, 'Arpit Bala');
  });
}
