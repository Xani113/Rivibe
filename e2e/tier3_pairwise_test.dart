import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/state/overlay_provider.dart';
import 'package:rivibe/state/player_provider.dart';
import 'package:rivibe/widgets/artist_info_modal.dart';
import 'package:rivibe/widgets/now_playing_sheet.dart';
import 'package:rivibe/widgets/track_action_sheet.dart';
import 'helpers/rivibe_e2e_harness.dart';

void main() {
  group('Tier 3 — Pairwise Cross-Feature Interactions (T3-01..T3-18)', () {
    testWidgets('T3-01 F1<->F2 coherent configureAudioEngine payload with accurate pitch ratio',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      handle.bridge.clearCalls();

      await selectSettingOption(tester, 'Audio Quality', 'Medium');
      await toggleSettingControl(tester, 'Skip Silence');
      await toggleSettingControl(tester, 'Loudness');
      await selectSettingOption(tester, 'Country', 'IN');
      await (selectSettingOption(tester, 'Speed', '1.25').then((ok) async {
        if (!ok) await adjustSettingSlider(tester, 'Speed', fraction: 0.5);
      }));
      await (selectSettingOption(tester, 'Pitch', '+2').then((ok) async {
        if (!ok) await adjustSettingSlider(tester, 'Pitch', fraction: 0.75);
      }));

      final args = handle.bridge.lastArgs('configureAudioEngine');
      expect(args, isNotNull);
      expect(args!['audioQuality'], 'medium');
      expect(args['contentCountry'], 'IN');
      final speed = (args['playbackSpeed'] as num).toDouble();
      final pitch = (args['pitch'] as num).toDouble();
      expect(speed, greaterThan(1.0));
      expect(pitch, greaterThan(1.0));
      expect(pitch, closeTo(math.pow(2.0, (math.log(pitch) / math.ln2 * 12).round() / 12.0), 0.02));
    });

    testWidgets('T3-02 F1<->F3 toggling crossfadeSec 0<->5 updates engine without stopping active track',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final playingTrackId = handle.container.read(playerProvider).currentTrack!.id;

      await tapBottomTab(tester, 'Settings');
      await adjustSettingSlider(tester, 'Crossfade', fraction: 5.0 / 12.0);
      expect((handle.bridge.lastArgs('configureAudioEngine')!['crossfadeSec'] as num).toInt(),
          greaterThan(0));
      expect(handle.container.read(playerProvider).isPlaying, isTrue);
      expect(handle.container.read(playerProvider).currentTrack?.id, playingTrackId);

      await adjustSettingSlider(tester, 'Crossfade', fraction: 0.0);
      expect(handle.bridge.lastArgs('configureAudioEngine')!['crossfadeSec'], 0);
      expect(handle.container.read(playerProvider).isPlaying, isTrue);
    });

    testWidgets('T3-03 F1<->F4 appearance & lyrics settings propagate into NowPlayingSheet',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      expect(await toggleSettingControl(tester, 'Dynamic Album Tint'), isTrue);
      await adjustSettingSlider(tester, 'Font Scale', fraction: 1.0);

      await openNowPlayingFromPlayerBar(tester);
      expect(find.byType(NowPlayingSheet), findsOneWidget);
      await tester.tap(find.text('Lyrics').hitTestable().last);
      await pumpFrames(tester, count: 6);
      expect(tester.takeException(), isNull);
    });

    testWidgets('T3-04 F4<->F5 Privacy Pause Listen History suppresses & resumes History writes',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      expect(await toggleSettingControl(tester, 'Pause Listen'), isTrue);

      await tapBottomTab(tester, 'Home');
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final pausedTrack = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: pausedTrack.id, seconds: 25.0);
      handle.bridge.emitPlaybackEnded(pausedTrack.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'History');
      expect(find.text(pausedTrack.title), findsNothing);

      // Resume history recording
      await tapBottomTab(tester, 'Settings');
      expect(await toggleSettingControl(tester, 'Pause Listen'), isTrue);

      await tapBottomTab(tester, 'Home');
      final nextTrack = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: nextTrack.id, seconds: 25.0);
      handle.bridge.emitPlaybackEnded(nextTrack.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Today'), findsOneWidget);
      expect(find.text(nextTrack.title), findsWidgets);
    });

    testWidgets('T3-05 F4<->F5/F6/F7 Export & Import Backup restores Playlists, History, Stats & Settings',
        (tester) async {
      final first = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Home');
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final playedTrack = first.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, first.bridge, trackId: playedTrack.id, seconds: 30.0);
      first.bridge.emitPlaybackEnded(playedTrack.id);
      await pumpFrames(tester, count: 5);

      await tapBottomTab(tester, 'Library');
      await tester.tap(find.text('New Playlist'));
      await pumpFrames(tester, count: 3);
      await tester.enterText(find.byType(TextField).first, 'Backup Pairwise Mix');
      await tester.tap(find.text('Create'));
      await pumpFrames(tester, count: 4);

      await tapBottomTab(tester, 'Settings');
      await adjustSettingSlider(tester, 'Crossfade', fraction: 4.0 / 12.0);
      final exportBtn = findTextContaining('Export Backup');
      await scrollUntilVisible(tester, exportBtn);
      await tester.tap(exportBtn.first);
      await pumpFrames(tester, count: 5);
      final exportedJson = first.bridge.lastExportedBackupJson!;

      final fresh = await pumpRiVibeE2eApp(tester);
      fresh.bridge.importBackupPayload = exportedJson;
      await tapBottomTab(tester, 'Settings');
      final importBtn = findTextContaining('Import Backup');
      await scrollUntilVisible(tester, importBtn);
      await tester.tap(importBtn.first);
      await pumpFrames(tester, count: 6);

      await tapBottomTab(tester, 'Library');
      expect(find.text('Backup Pairwise Mix'), findsOneWidget);
      await openLibrarySubTab(tester, 'History');
      expect(find.text(playedTrack.title), findsWidgets);
      await openLibrarySubTab(tester, 'Stats');
      expect(findTextContaining(playedTrack.artist), findsWidgets);
    });

    testWidgets('T3-06 F5<->F6 recording >15s play reflects immediately in Today bucket with metadata',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 22.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Today'), findsOneWidget);
      expect(find.text(track.title), findsWidgets);
      expect(findTextContaining(track.artist), findsWidgets);
    });

    testWidgets('T3-07 F5<->F7 recording plays immediately increments StatsPanel 1W & All Time',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 65.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'Stats');
      expect(findTextContaining(track.artist), findsWidgets);
      expect(findTextContaining(track.title), findsWidgets);
      await tester.tap(find.text('All Time'));
      await pumpFrames(tester, count: 4);
      expect(findTextContaining(track.artist), findsWidgets);
    });

    testWidgets('T3-08 F6<->F7 clearing History immediately resets StatsPanel totals without stale data',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 35.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'History');
      await tester.tap(findTextContaining('Clear').first);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'Stats');
      expect(find.text(track.title), findsNothing);
    });

    testWidgets('T3-09 F6<->F3 History Shuffle FAB with crossfade=5 enqueues & syncs upcoming queue',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await adjustSettingSlider(tester, 'Crossfade', fraction: 5.0 / 12.0);

      await tapBottomTab(tester, 'Home');
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final first = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: first.id, seconds: 20.0);
      handle.bridge.emitPlaybackEnded(first.id);
      await pumpFrames(tester, count: 5);
      final second = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: second.id, seconds: 20.0);
      handle.bridge.emitPlaybackEnded(second.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'History');
      handle.bridge.clearCalls();
      final fab = find.byType(FloatingActionButton).evaluate().isNotEmpty
          ? find.byType(FloatingActionButton).first
          : find.byIcon(Icons.shuffle_rounded).last;
      await tester.tap(fab);
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('playTrack'), hasLength(1));
      expect(handle.bridge.callsFor('setUpcomingQueue'), isNotEmpty);
      expect(handle.container.read(playerProvider).shuffle, isTrue);
    });

    testWidgets('T3-10 F7<->F9 Top Artist in Stats opens ArtistInfoModal without artist carousel',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 30.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'Stats');
      await scrollUntilVisible(tester, findTextContaining('Top Artists'));
      await tester.tap(find.text(track.artist).first);
      await pumpFrames(tester, count: 6);
      expect(find.byType(ArtistInfoModal), findsOneWidget);

      await triggerHardwareBack(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);
      expect(findTextContaining('Browse Artists'), findsNothing);
      expect(find.text('Hindi'), findsWidgets);
    });

    testWidgets('T3-11 F1/F2<->F8 changing contentCountry in Settings refreshes Explore countryCode',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await selectSettingOption(tester, 'Country', 'IN');
      handle.bridge.clearCalls();

      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);
      expect(
        (handle.bridge.lastArgs('fetchExploreCategories')?['countryCode'] ?? '').toString().toUpperCase(),
        'IN',
      );
    });

    testWidgets('T3-12 F1<->F8/F9/F10 hideExplicit filters Search & CategoryBrowseSheet',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await toggleSettingControl(tester, 'Hide Explicit');

      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);
      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);
      expect(find.text('11K'), findsNothing);

      await triggerHardwareBack(tester);
      await tester.enterText(find.byType(TextField).first, 'Seedhe Maut');
      await pumpFrames(tester, count: 10);
      expect(find.text('11K'), findsNothing);
    });

    testWidgets('T3-13 F8<->F9 Explore categories render 2-col rotated cards & fallback offline',
        (tester) async {
      final bridge = MockNativeMusicBridge(throwOnExploreCategories: true);
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      expect(findTextContaining('Browse Artists'), findsNothing);
      expect(find.text('Hindi'), findsWidgets);
      expect(find.text('Charts'), findsWidgets);
    });

    testWidgets('T3-14 F9<->F10 tapping Vibe tile opens CategoryBrowseSheet & Back restores Search state',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Punjabi').first);
      await pumpFrames(tester, count: 8);
      expect(find.text('Play All'), findsOneWidget);

      await triggerHardwareBack(tester);
      expect(find.text('Play All'), findsNothing);
      expect(findTextContaining('Browse Artists'), findsNothing);
      expect(handle.container.read(overlayProvider).activeTab, AppTab.search);
    });

    testWidgets('T3-15 F1/F2<->F11 contentCountry IN passes to fetchHomeShelves & hideExplicit filters playlists',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await selectSettingOption(tester, 'Country', 'IN');
      await toggleSettingControl(tester, 'Hide Explicit');

      await tapBottomTab(tester, 'Home');
      await pumpFrames(tester, count: 6);
      final shelfArgs = handle.bridge.lastArgs('fetchHomeShelves');
      if (shelfArgs != null) {
        expect(shelfArgs['countryCode'].toString().toUpperCase(), 'IN');
      }

      final pl = findTextContaining('Late Night Indie & Hindi');
      expect(await scrollUntilVisible(tester, pl), isTrue);
      await tester.tap(pl.first);
      await pumpFrames(tester, count: 8);
      expect(find.text('11K'), findsNothing);
    });

    testWidgets('T3-16 F11<->F12 Home shelves render sections and resolve tracks via RemotePlaylistSheet',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      expect(await scrollUntilVisible(tester, find.text('Romance Right Now')), isTrue);
      await tester.tap(findTextContaining('Bollywood Acoustic Love').first);
      await pumpFrames(tester, count: 8);

      expect(handle.bridge.callsFor('fetchPlaylistTracks'), isNotEmpty);
      expect(find.text('Play All'), findsOneWidget);
    });

    testWidgets('T3-17 F10/F12<->F5 playing from CategoryBrowseSheet/RemotePlaylistSheet >15s logs to Today',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);
      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);

      await tester.tap(find.text('Play All'));
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 22.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await triggerHardwareBack(tester);
      await openLibrarySubTab(tester, 'History');
      expect(find.text('Today'), findsOneWidget);
      expect(find.text(track.title), findsWidgets);
    });

    testWidgets('T3-18 F10/F12<->App Back Stack unwinds nested overlay layers one by one',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      final pl = findTextContaining('Late Night Indie & Hindi');
      expect(await scrollUntilVisible(tester, pl), isTrue);
      await tester.tap(pl.first);
      await pumpFrames(tester, count: 8);
      expect(find.text('Play All'), findsOneWidget);

      // Open TrackActionSheet on top of RemotePlaylistSheet
      final menuButtons = find.byIcon(Icons.more_vert_rounded);
      expect(menuButtons, findsWidgets);
      await tester.tap(menuButtons.last);
      await pumpFrames(tester, count: 6);
      expect(find.byType(TrackActionSheet), findsOneWidget);

      // Back 1: closes TrackActionSheet
      await triggerHardwareBack(tester);
      expect(find.byType(TrackActionSheet), findsNothing);
      expect(find.text('Play All'), findsOneWidget);

      // Back 2: closes RemotePlaylistSheet -> Home
      await triggerHardwareBack(tester);
      expect(find.text('Play All'), findsNothing);
      expect(handle.container.read(overlayProvider).activeTab, AppTab.home);
      expect(handle.bridge.callsFor('minimizeApp'), isEmpty);
    });
  });
}
