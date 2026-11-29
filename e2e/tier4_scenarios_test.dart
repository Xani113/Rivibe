import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/state/overlay_provider.dart';
import 'package:rivibe/state/player_provider.dart';
import 'package:rivibe/widgets/artist_info_modal.dart';
import 'package:rivibe/widgets/player_bar.dart';
import 'helpers/rivibe_e2e_harness.dart';

void main() {
  group('Tier 4 — Real-World User Journeys (J1..J6)', () {
    testWidgets('J1 Audio Customization & Backup Round-Trip (F1+F2+F3+F4)', (tester) async {
      final first = await pumpRiVibeE2eApp(tester);

      // Create custom playlist first
      await tapBottomTab(tester, 'Library');
      await tester.tap(find.text('New Playlist'));
      await pumpFrames(tester, count: 3);
      await tester.enterText(find.byType(TextField).first, 'Realme Drive Mix');
      await tester.tap(find.text('Create'));
      await pumpFrames(tester, count: 4);

      // Customize audio settings
      await tapBottomTab(tester, 'Settings');
      await adjustSettingSlider(tester, 'Crossfade', fraction: 5.0 / 12.0);
      await selectSettingOption(tester, 'Audio Quality', 'Medium');
      await toggleSettingControl(tester, 'Skip Silence');
      await toggleSettingControl(tester, 'Loudness');
      await (selectSettingOption(tester, 'Speed', '1.25').then((ok) async {
        if (!ok) await adjustSettingSlider(tester, 'Speed', fraction: 0.5);
      }));
      await selectSettingOption(tester, 'Country', 'IN');
      await adjustSettingSlider(tester, 'Font Scale', fraction: 0.7);

      final synced = first.bridge.lastArgs('configureAudioEngine');
      expect(synced, isNotNull);
      expect((synced!['crossfadeSec'] as num).toInt(), greaterThan(0));
      expect(synced['audioQuality'], 'medium');
      expect(synced['contentCountry'], 'IN');

      // Export backup
      final exportBtn = findTextContaining('Export Backup');
      expect(await scrollUntilVisible(tester, exportBtn), isTrue);
      await tester.tap(exportBtn.first);
      await pumpFrames(tester, count: 6);
      final exportedJson = first.bridge.lastExportedBackupJson!;
      expect(exportedJson, contains('Realme Drive Mix'));

      // Fresh install & Import backup
      final fresh = await pumpRiVibeE2eApp(tester);
      fresh.bridge.importBackupPayload = exportedJson;
      await tapBottomTab(tester, 'Settings');
      final importBtn = findTextContaining('Import Backup');
      expect(await scrollUntilVisible(tester, importBtn), isTrue);
      await tester.tap(importBtn.first);
      await pumpFrames(tester, count: 6);

      await tapBottomTab(tester, 'Library');
      expect(find.text('Realme Drive Mix'), findsOneWidget);
      final restoredSync = fresh.bridge.lastArgs('configureAudioEngine');
      expect(restoredSync, isNotNull);
      expect(restoredSync!['audioQuality'], 'medium');
      expect(restoredSync['contentCountry'], 'IN');
    });

    testWidgets('J2 Listen >15s, Pause History, Resume, Filter & Shuffle Play (F4+F5+F6+F7)',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);

      // Play Track A > 15s
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final trackA = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: trackA.id, seconds: 25.0);
      handle.bridge.emitPlaybackEnded(trackA.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Today'), findsOneWidget);
      expect(find.text(trackA.title), findsWidgets);

      // Pause Listen History in Settings
      await tapBottomTab(tester, 'Settings');
      expect(await toggleSettingControl(tester, 'Pause Listen'), isTrue);

      // Play Track B > 15s while paused
      await tapBottomTab(tester, 'Home');
      final trackB = handle.container.read(playerProvider).currentTrack!;
      expect(trackB.id, isNot(trackA.id));
      await simulatePlayForSeconds(tester, handle.bridge, trackId: trackB.id, seconds: 25.0);
      handle.bridge.emitPlaybackEnded(trackB.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'History');
      expect(find.text(trackB.title), findsNothing);

      // Disable Pause Listen History and complete Track C
      await tapBottomTab(tester, 'Settings');
      expect(await toggleSettingControl(tester, 'Pause Listen'), isTrue);

      await tapBottomTab(tester, 'Home');
      final trackC = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: trackC.id, seconds: 30.0);
      handle.bridge.emitPlaybackEnded(trackC.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'Stats');
      expect(findTextContaining(trackA.artist), findsWidgets);

      await openLibrarySubTab(tester, 'History');
      expect(find.text(trackC.title), findsWidgets);
      handle.bridge.clearCalls();
      final fab = find.byType(FloatingActionButton).evaluate().isNotEmpty
          ? find.byType(FloatingActionButton).first
          : find.byIcon(Icons.shuffle_rounded).last;
      await tester.tap(fab);
      await pumpFrames(tester, count: 6);
      expect(handle.bridge.callsFor('playTrack'), isNotEmpty);
      expect(handle.container.read(playerProvider).shuffle, isTrue);
    });

    testWidgets('J3 Search Discovery: Artist Search -> Vibe Grid -> Category Browse -> Back Stack (F8+F9+F10)',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      expect(findTextContaining('Browse Artists'), findsNothing);
      expect(find.text('Hindi'), findsWidgets);
      expect(find.text('Lo-Fi'), findsWidgets);

      // Search for an artist; the profile header appears before the song list.
      await tester.enterText(find.byType(TextField).first, 'Arijit Singh');
      await pumpFrames(tester, count: 10, step: const Duration(milliseconds: 60));
      expect(find.byKey(const ValueKey('search-artist-card')), findsOneWidget);

      // Clear search -> Vibe grid restored
      await tester.tap(find.byTooltip('Clear search'));
      await pumpFrames(tester, count: 6);
      expect(findTextContaining('Browse Artists'), findsNothing);
      expect(find.text('Hindi'), findsWidgets);

      // Tap Vibe card -> CategoryBrowseSheet -> Shuffle -> NowPlaying -> Back stack unwind
      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);
      expect(find.text('Shuffle'), findsOneWidget);
      await tester.tap(find.text('Shuffle'));
      await pumpFrames(tester, count: 5);

      await openNowPlayingFromPlayerBar(tester);
      expect(handle.container.read(overlayProvider).nowPlayingOpen, isTrue);

      await triggerHardwareBack(tester);
      expect(handle.container.read(overlayProvider).nowPlayingOpen, isFalse);
      expect(find.text('Shuffle'), findsOneWidget);

      await triggerHardwareBack(tester);
      expect(find.text('Shuffle'), findsNothing);
      expect(handle.container.read(overlayProvider).activeTab, AppTab.search);
    });

    testWidgets('J4 Rich Home Feed -> Similar Artist -> Community Playlist -> New Release -> History (F11+F12+F5)',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);

      expect(find.text('Quick Picks'), findsOneWidget);
      final similarHeader = findTextContaining('Similar to Arijit Singh');
      expect(await scrollUntilVisible(tester, similarHeader), isTrue);
      await tester.tap(similarHeader.first);
      await pumpFrames(tester, count: 8);
      expect(find.byType(ArtistInfoModal), findsOneWidget);
      await triggerHardwareBack(tester);

      final communityPl = findTextContaining('Late Night Indie & Hindi');
      expect(await scrollUntilVisible(tester, communityPl), isTrue);
      expect(findTextContaining('572K views'), findsWidgets);
      await tester.tap(communityPl.first);
      await pumpFrames(tester, count: 8);

      await tester.tap(find.text('Play All'));
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 22.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await triggerHardwareBack(tester);
      expect(await scrollUntilVisible(tester, findTextContaining('New releases')), isTrue);

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Today'), findsOneWidget);
      expect(find.text(track.title), findsWidgets);
    });

    testWidgets('J5 Upgrade Migration & Offline Fallback Resilience (F5+F8+F11)', (tester) async {
      final bridge = MockNativeMusicBridge(
        throwOnExploreCategories: true,
        throwOnHomeShelves: true,
      );
      final legacyTaste = const TasteProfile(
        recentTrackIds: ['yt-vid-1', 'yt-vid-2'],
        playCounts: {'yt-vid-1': 5, 'yt-vid-2': 2},
      );
      await pumpRiVibeE2eApp(
        tester,
        bridge: bridge,
        initialPrefs: {
          'rivibe_taste_profile_v1': jsonEncode(legacyTaste.toJson()),
          'rivibe_saved_tracks_v1': jsonEncode([
            {
              'id': 'yt-vid-1',
              'title': 'Kesariya',
              'artist': 'Arijit Singh',
              'album': 'Brahmastra',
              'artworkUrl': '',
              'youtubeVideoId': 'vid-1',
              'streamType': 'youtube',
              'durationSec': 268,
              'genres': ['Bollywood'],
              'moods': ['chill'],
              'source': 'youtube',
            },
            {
              'id': 'yt-vid-2',
              'title': 'Rakhlo Tum Chupaake',
              'artist': 'Arpit Bala, Adil',
              'album': 'Keychain Laalu',
              'artworkUrl': '',
              'youtubeVideoId': 'vid-2',
              'streamType': 'youtube',
              'durationSec': 205,
              'genres': ['Indie'],
              'moods': ['chill'],
              'source': 'youtube',
            },
          ]),
        },
      );

      expect(find.text('Quick Picks'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);
      expect(find.text('Hindi'), findsWidgets);
      expect(find.text('Charts'), findsWidgets);

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Kesariya'), findsWidgets);
      expect(find.text('Rakhlo Tum Chupaake'), findsWidgets);

      await openLibrarySubTab(tester, 'Stats');
      expect(findTextContaining('Arijit Singh'), findsWidgets);
    });

    testWidgets('J6 Explicit Filter & Realme 360x800 dp Viewport Layout Integrity (F1+F8+F9+F12)',
        (tester) async {
      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = errors.add;
      try {
        // Realme RMX5003: 1080x2400 @ 480 dpi (dpr 3.0 -> 360x800 logical dp)
        final handle = await pumpRiVibeE2eApp(
          tester,
          viewportSize: const Size(360, 800),
          devicePixelRatio: 3.0,
        );

        await tapBottomTab(tester, 'Settings');
        expect(await toggleSettingControl(tester, 'Hide Explicit'), isTrue);
        await scrollUntilVisible(tester, findTextContaining('Android APK Releases'));

        // Home tab scroll + RemotePlaylistSheet explicit check
        await tapBottomTab(tester, 'Home');
        await scrollUntilVisible(tester, findTextContaining('New releases'));
        await tester.tap(findTextContaining('Late Night Indie & Hindi').first);
        await pumpFrames(tester, count: 6);
        expect(find.text('11K'), findsNothing);
        await triggerHardwareBack(tester);

        // Library -> History (FAB + PlayerBar) + Stats
        await tester.tap(find.text('Play all').first);
        await pumpFrames(tester, count: 5);
        final track = handle.container.read(playerProvider).currentTrack!;
        await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 22.0);
        handle.bridge.emitPlaybackEnded(track.id);
        await pumpFrames(tester, count: 5);

        await openLibrarySubTab(tester, 'History');
        final fab = find.byType(FloatingActionButton).evaluate().isNotEmpty
            ? find.byType(FloatingActionButton).first
            : find.byIcon(Icons.shuffle_rounded).last;
        expect(tester.getRect(fab).bottom, lessThanOrEqualTo(tester.getRect(find.byType(PlayerBar)).top + 8.0));

        await openLibrarySubTab(tester, 'Stats');
        await pumpFrames(tester, count: 4);

        // Search tab + keyboard open
        await tapBottomTab(tester, 'Search');
        await tester.tap(find.byType(TextField).first);
        tester.view.viewInsets = const FakeViewPadding(bottom: 840); // 280 dp * 3.0 dpr
        addTearDown(tester.view.resetViewInsets);
        await pumpFrames(tester, count: 5);
      } finally {
        FlutterError.onError = oldHandler;
      }

      expect(
        errors.where((e) => e.toString().contains('overflowed')),
        isEmpty,
        reason: 'Zero RenderFlex overflow errors allowed on 360x800 Realme viewport',
      );
      expect(tester.takeException(), isNull);
    });
  });
}
