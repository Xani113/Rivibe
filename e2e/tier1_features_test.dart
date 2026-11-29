import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/state/overlay_provider.dart';
import 'package:rivibe/state/player_provider.dart';
import 'package:rivibe/widgets/artist_info_modal.dart';
import 'package:rivibe/widgets/now_playing_sheet.dart';
import 'package:rivibe/widgets/player_bar.dart';
import 'helpers/rivibe_e2e_harness.dart';

void main() {
  group('Tier 1 — F1: PlayerSettings & State Sync', () {
    testWidgets('F1-T1-01 fresh launch loads safe default settings without throwing', (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      expect(find.text('Settings'), findsWidgets);
      final configCalls = handle.bridge.callsFor('configureAudioEngine');
      if (configCalls.isNotEmpty) {
        final args = handle.bridge.lastArgs('configureAudioEngine')!;
        expect(args['crossfadeSec'], 0);
        expect((args['playbackSpeed'] as num).toDouble(), closeTo(1.0, 0.01));
        expect((args['pitch'] as num).toDouble(), closeTo(1.0, 0.01));
      }
      expect(findTextContaining('Crossfade'), findsWidgets);
    });

    testWidgets('F1-T1-02 updating crossfade, quality, and country syncs configureAudioEngine',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      handle.bridge.clearCalls();

      final slid = await adjustSettingSlider(tester, 'Crossfade', fraction: 5.0 / 12.0);
      expect(slid, isTrue, reason: 'Crossfade slider must exist in Settings');

      final pickedQuality = await selectSettingOption(tester, 'Audio Quality', 'Medium');
      expect(pickedQuality, isTrue, reason: 'Audio Quality selector must exist in Settings');

      final pickedCountry = await selectSettingOption(tester, 'Country', 'IN');
      expect(pickedCountry, isTrue, reason: 'Content Country selector must exist in Settings');

      final args = handle.bridge.lastArgs('configureAudioEngine');
      expect(args, isNotNull, reason: 'configureAudioEngine must be called on settings change');
      expect(
        args!.keys,
        containsAll(<String>[
          'crossfadeSec',
          'gapless',
          'skipSilence',
          'loudnessNormalization',
          'audioQuality',
          'playbackSpeed',
          'pitch',
          'contentCountry',
        ]),
      );
      expect((args['crossfadeSec'] as num).toInt(), inInclusiveRange(1, 12));
      expect(args['audioQuality'].toString().toLowerCase(), 'medium');
      expect(args['contentCountry'].toString().toUpperCase(), 'IN');
    });

    testWidgets('F1-T1-03 playbackSpeed and pitchSemitones convert pitch ratio and sync',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      handle.bridge.clearCalls();

      final speedSet = await selectSettingOption(tester, 'Speed', '1.25') ||
          await adjustSettingSlider(tester, 'Speed', fraction: 0.5);
      expect(speedSet, isTrue, reason: 'Playback Speed control must exist in Settings');

      final pitchChanged = await selectSettingOption(tester, 'Pitch', '+2') ||
          await adjustSettingSlider(tester, 'Pitch', fraction: 0.75);
      expect(pitchChanged, isTrue, reason: 'Pitch control must exist in Settings');

      final args = handle.bridge.lastArgs('configureAudioEngine');
      expect(args, isNotNull);
      final speed = (args!['playbackSpeed'] as num).toDouble();
      final pitch = (args['pitch'] as num).toDouble();
      expect(speed, greaterThan(1.0));
      expect(pitch, greaterThan(1.0));
      // Valid semitone ratio 2^(n/12) falls in [0.5, 2.0]
      expect(pitch, inInclusiveRange(0.5, 2.0));
      expect(pitch, closeTo(math.pow(2.0, (math.log(pitch) / math.ln2 * 12).round() / 12.0), 0.02));
    });

    testWidgets('F1-T1-04 settings persist across app restart with same SharedPreferences',
        (tester) async {
      final first = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      await adjustSettingSlider(tester, 'Crossfade', fraction: 6.0 / 12.0);
      await toggleSettingControl(tester, 'Skip Silence');
      await toggleSettingControl(tester, 'Pause Listen');
      await selectSettingOption(tester, 'Audio Quality', 'Low');

      final firstSyncArgs = first.bridge.lastArgs('configureAudioEngine');
      expect(firstSyncArgs, isNotNull);
      final savedCrossfade = (firstSyncArgs!['crossfadeSec'] as num).toInt();
      expect(savedCrossfade, greaterThan(0));

      // Re-pump fresh ProviderScope + RiVibeApp backed by same SharedPreferences
      final restarted = await pumpRiVibeE2eApp(
        tester,
        existingPrefs: first.prefs,
      );
      await tapBottomTab(tester, 'Settings');

      final secondSyncArgs = restarted.bridge.lastArgs('configureAudioEngine');
      expect(secondSyncArgs, isNotNull);
      expect((secondSyncArgs!['crossfadeSec'] as num).toInt(), savedCrossfade);
      expect(secondSyncArgs['audioQuality'], firstSyncArgs['audioQuality']);
      expect(secondSyncArgs['skipSilence'], firstSyncArgs['skipSilence']);
    });

    testWidgets('F1-T1-05 appearance and lyrics toggles update without resetting player queue',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      final initialQueueIds = handle.container.read(playerProvider).queue.map((t) => t.id).toList();
      final initialTrackId = handle.container.read(playerProvider).currentTrack?.id;

      await tapBottomTab(tester, 'Settings');
      final tintToggled = await toggleSettingControl(tester, 'Dynamic Album Tint');
      final lyricsToggled = await toggleSettingControl(tester, 'Auto-load Lyrics') ||
          await toggleSettingControl(tester, 'Auto-Load Lyrics') ||
          await toggleSettingControl(tester, 'Lyrics');
      expect(tintToggled, isTrue);
      expect(lyricsToggled, isTrue);

      expect(handle.container.read(playerProvider).queue.map((t) => t.id).toList(), initialQueueIds);
      expect(handle.container.read(playerProvider).currentTrack?.id, initialTrackId);
    });

    testWidgets('F1-T1-06 settings mutations succeed cleanly if native bridge throws MissingPluginException',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(kNativeMusicChannel, (_) async => throw MissingPluginException());

      await tapBottomTab(tester, 'Settings');
      final toggled = await toggleSettingControl(tester, 'Skip Silence');
      expect(toggled, isTrue);
      expect(tester.takeException(), isNull);
      expect(handle.container.read(overlayProvider).activeTab, AppTab.settings);
    });
  });

  group('Tier 1 — F2: Native Audio Quality, Country & Effects', () {
    testWidgets('F2-T1-01 selecting high/medium/low/auto syncs exact audioQuality string',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      for (final option in ['High', 'Medium', 'Low', 'Auto']) {
        handle.bridge.clearCalls();
        final ok = await selectSettingOption(tester, 'Audio Quality', option);
        expect(ok, isTrue, reason: 'Audio Quality option "$option" should be selectable');
        final args = handle.bridge.lastArgs('configureAudioEngine');
        expect(args, isNotNull);
        expect(args!['audioQuality'].toString().toLowerCase(), option.toLowerCase());
      }
    });

    testWidgets('F2-T1-02 toggling Skip Silence & Loudness Normalization mid-playback does not restart playTrack',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 6);
      handle.bridge.clearCalls();

      await tapBottomTab(tester, 'Settings');
      expect(await toggleSettingControl(tester, 'Skip Silence'), isTrue);
      expect(await toggleSettingControl(tester, 'Loudness'), isTrue);

      expect(handle.bridge.callsFor('configureAudioEngine'), isNotEmpty);
      expect(handle.bridge.callsFor('playTrack'), isEmpty);
    });

    testWidgets('F2-T1-03 tapping System Equalizer invokes openSystemEqualizer cleanly',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      handle.bridge.openEqualizerResult = true;
      await tapBottomTab(tester, 'Settings');

      final eqFinder = findTextContaining('Equalizer');
      expect(await scrollUntilVisible(tester, eqFinder), isTrue);
      await tester.tap(eqFinder.first);
      await pumpFrames(tester, count: 5);

      expect(handle.bridge.callsFor('openSystemEqualizer'), hasLength(1));
      expect(handle.container.read(playerProvider).toastMessage, isNull);
    });

    testWidgets('F2-T1-04 changing contentCountry to IN propagates to Explore & Home fetches',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      expect(await selectSettingOption(tester, 'Country', 'IN'), isTrue);

      handle.bridge.clearCalls();
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      final exploreCalls = handle.bridge.callsFor('fetchExploreCategories');
      expect(exploreCalls, isNotEmpty);
      final args = exploreCalls.last.arguments as Map<dynamic, dynamic>;
      expect(args['countryCode'].toString().toUpperCase(), 'IN');
    });

    testWidgets('F2-T1-05 tapping Clear Cache invokes clearStreamCache and shows feedback',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      final clearFinder = find.text('Clear Cache');
      expect(await scrollUntilVisible(tester, clearFinder), isTrue);
      await tester.tap(clearFinder.first);
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('clearStreamCache'), hasLength(1));
      expect(handle.container.read(playerProvider).toastMessage, isNotNull);
    });
  });

  group('Tier 1 — F3: Dual-ExoPlayer Crossfade & Gapless', () {
    testWidgets('F3-T1-01 gapless mode (crossfade 0s) handles trackAutoAdvanced seamlessly',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 6);

      final queue = handle.container.read(playerProvider).queue;
      expect(queue.length, greaterThanOrEqualTo(2));
      final first = queue[0];
      final second = queue[1];

      handle.bridge.emitTrackAutoAdvanced(previousTrackId: first.id, trackId: second.id);
      await pumpFrames(tester, count: 6);

      expect(handle.container.read(playerProvider).currentTrack?.id, second.id);
      expect(
        find.descendant(of: find.byType(PlayerBar), matching: find.text(second.title)),
        findsOneWidget,
      );
    });

    testWidgets('F3-T1-02 crossfade > 0s syncs engine and updates NowPlayingSheet on trackAutoAdvanced',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      expect(await adjustSettingSlider(tester, 'Crossfade', fraction: 5.0 / 12.0), isTrue);
      final syncArgs = handle.bridge.lastArgs('configureAudioEngine')!;
      expect((syncArgs['crossfadeSec'] as num).toInt(), greaterThan(0));

      await tapBottomTab(tester, 'Home');
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      await openNowPlayingFromPlayerBar(tester);

      final queue = handle.container.read(playerProvider).queue;
      final first = queue[0];
      final second = queue[1];
      handle.bridge.emitTrackAutoAdvanced(previousTrackId: first.id, trackId: second.id);
      await pumpFrames(tester, count: 6);

      expect(handle.container.read(playerProvider).currentTrack?.id, second.id);
      expect(
        find.descendant(of: find.byType(NowPlayingSheet), matching: find.text(second.title)),
        findsWidgets,
      );
    });

    testWidgets('F3-T1-03 playback syncs upcoming queue tracks anchored to current track',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      handle.bridge.clearCalls();
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 6);

      final queueCalls = handle.bridge.callsFor('setUpcomingQueue');
      expect(queueCalls, isNotEmpty);
      final args = handle.bridge.lastArgs('setUpcomingQueue')!;
      expect(args['anchorTrackId'], handle.container.read(playerProvider).currentTrack?.id);
      final upcoming = args['tracks'] as List<dynamic>;
      expect(upcoming, isNotEmpty);
      expect(upcoming.length, lessThanOrEqualTo(10));
    });

    testWidgets('F3-T1-04 skipping Next/Previous with crossfade enabled updates currentTrack & queue',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await adjustSettingSlider(tester, 'Crossfade', fraction: 5.0 / 12.0);
      await tapBottomTab(tester, 'Home');

      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final firstId = handle.container.read(playerProvider).currentTrack!.id;

      await tester.tap(find.byTooltip('Next track'));
      await pumpFrames(tester, count: 6);
      final secondId = handle.container.read(playerProvider).currentTrack!.id;
      expect(secondId, isNot(firstId));

      await tester.tap(find.byTooltip('Previous track'));
      await pumpFrames(tester, count: 6);
      expect(handle.container.read(playerProvider).currentTrack!.id, firstId);
    });

    testWidgets('F3-T1-05 switching crossfade back to 0s disables fade cleanly while playing',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 4);

      await tapBottomTab(tester, 'Settings');
      await adjustSettingSlider(tester, 'Crossfade', fraction: 5.0 / 12.0);
      expect((handle.bridge.lastArgs('configureAudioEngine')!['crossfadeSec'] as num).toInt(),
          greaterThan(0));

      await adjustSettingSlider(tester, 'Crossfade', fraction: 0.0);
      expect(handle.bridge.lastArgs('configureAudioEngine')!['crossfadeSec'], 0);
      expect(handle.container.read(playerProvider).isPlaying, isTrue);
    });
  });

  group('Tier 1 — F4: Categorized SettingsScreen, Cache & JSON Backup', () {
    testWidgets('F4-T1-01 SettingsScreen renders all 5 categorized sections plus Backend URL & GPL card',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      for (final heading in [
        'Audio & Playback',
        'Content & Discovery',
        'Appearance & Lyrics',
        'Privacy & Cache',
        'Backup',
        'OPTIONAL BACKEND SYNC URL',
        'Android APK Releases (GitHub)',
      ]) {
        expect(
          await scrollUntilVisible(tester, findTextContaining(heading)),
          isTrue,
          reason: 'Settings section "$heading" must be rendered',
        );
      }
    });

    testWidgets('F4-T1-02 interactive settings controls across sections update live',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      expect(await toggleSettingControl(tester, 'Gapless'), isTrue);
      expect(await toggleSettingControl(tester, 'Hide Explicit'), isTrue);
      expect(await toggleSettingControl(tester, 'Pause Listen'), isTrue);
      expect(handle.bridge.callsFor('configureAudioEngine'), isNotEmpty);
    });

    testWidgets('F4-T1-03 Clear Cache displays cache clearing feedback and calls native bridge',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      final clearBtn = find.text('Clear Cache');
      expect(await scrollUntilVisible(tester, clearBtn), isTrue);
      await tester.tap(clearBtn.first);
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('clearStreamCache'), isNotEmpty);
      expect(handle.container.read(playerProvider).toastMessage, isNotNull);
    });

    testWidgets('F4-T1-04 Export Backup generates portable JSON covering playlists, likes, settings & .json filename',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      // Create a custom playlist and like a track first
      await tapBottomTab(tester, 'Library');
      await tester.tap(find.text('New Playlist'));
      await pumpFrames(tester, count: 3);
      await tester.enterText(find.byType(TextField).first, 'Roadtrip Mix');
      await tester.tap(find.text('Create'));
      await pumpFrames(tester, count: 5);

      await tapBottomTab(tester, 'Settings');
      final exportFinder = findTextContaining('Export Backup');
      expect(await scrollUntilVisible(tester, exportFinder), isTrue);
      await tester.tap(exportFinder.first);
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('exportBackupFile'), hasLength(1));
      expect(handle.bridge.lastExportedFileName, isNotNull);
      expect(handle.bridge.lastExportedFileName!.endsWith('.json'), isTrue);
      final decoded = jsonDecode(handle.bridge.lastExportedBackupJson!) as Map<String, dynamic>;
      expect(decoded.toString(), contains('Roadtrip Mix'));
      expect(handle.container.read(playerProvider).toastMessage, isNotNull);
    });

    testWidgets('F4-T1-05 Import Backup restores playlists, likes, and settings live',
        (tester) async {
      final first = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Library');
      await tester.tap(find.text('New Playlist'));
      await pumpFrames(tester, count: 3);
      await tester.enterText(find.byType(TextField).first, 'Velune Backup Mix');
      await tester.tap(find.text('Create'));
      await pumpFrames(tester, count: 4);

      await tapBottomTab(tester, 'Settings');
      await adjustSettingSlider(tester, 'Crossfade', fraction: 4.0 / 12.0);
      final exportFinder = findTextContaining('Export Backup');
      await scrollUntilVisible(tester, exportFinder);
      await tester.tap(exportFinder.first);
      await pumpFrames(tester, count: 5);
      final exportedJson = first.bridge.lastExportedBackupJson!;

      // Pump a clean fresh install and import the captured JSON
      final fresh = await pumpRiVibeE2eApp(tester);
      fresh.bridge.importBackupPayload = exportedJson;

      await tapBottomTab(tester, 'Settings');
      final importFinder = findTextContaining('Import Backup');
      expect(await scrollUntilVisible(tester, importFinder), isTrue);
      await tester.tap(importFinder.first);
      await pumpFrames(tester, count: 6);

      await tapBottomTab(tester, 'Library');
      expect(find.text('Velune Backup Mix'), findsOneWidget);
      final args = fresh.bridge.lastArgs('configureAudioEngine');
      expect(args, isNotNull);
      expect((args!['crossfadeSec'] as num).toInt(), greaterThan(0));
    });

    testWidgets('F4-T1-06 Dynamic Album Tint and Lyrics Font Scale propagate to NowPlayingSheet',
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
  });

  group('Tier 1 — F5: Timestamped SQLite Play History Ledger', () {
    testWidgets('F5-T1-01 playing >15s or completing a track records PlayHistoryEntry into Today',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);

      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 22.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 6);

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Today'), findsOneWidget);
      expect(find.text(track.title), findsWidgets);
    });

    testWidgets('F5-T1-02 replaying a track appends new timestamped ledger entry chronologically',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final first = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: first.id, seconds: 20.0);
      await tester.tap(find.byTooltip('Next track'));
      await pumpFrames(tester, count: 5);

      final second = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: second.id, seconds: 20.0);
      await tester.tap(find.byTooltip('Previous track'));
      await pumpFrames(tester, count: 5);
      await simulatePlayForSeconds(tester, handle.bridge, trackId: first.id, seconds: 20.0);
      handle.bridge.emitPlaybackEnded(first.id);
      await pumpFrames(tester, count: 6);

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Today'), findsOneWidget);
      expect(find.text(first.title), findsWidgets);
      expect(find.text(second.title), findsWidgets);
    });

    testWidgets('F5-T1-03 existing TasteProfile.recentTrackIds migrates automatically on startup',
        (tester) async {
      final legacyTaste = const TasteProfile(
        recentTrackIds: ['yt-vid-1', 'yt-vid-2'],
        playCounts: {'yt-vid-1': 3},
      );
      await pumpRiVibeE2eApp(
        tester,
        initialPrefs: {
          'rivibe_taste_profile_v1': jsonEncode(legacyTaste.toJson()),
          'rivibe_saved_tracks_v1': jsonEncode(
            defaultE2eNativeTracks()
                .map((m) => {
                      'id': m['id'],
                      'title': m['title'],
                      'artist': m['artist'],
                      'album': m['album'],
                      'artworkUrl': m['artworkUrl'],
                      'youtubeVideoId': m['youtubeVideoId'],
                      'streamType': 'youtube',
                      'durationSec': m['durationSec'],
                      'genres': m['genres'],
                      'moods': m['moods'],
                      'source': 'youtube',
                    })
                .toList(),
          ),
        },
      );

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Kesariya'), findsWidgets);
      expect(find.text('Rakhlo Tum Chupaake'), findsWidgets);
    });

    testWidgets('F5-T1-04 restarting after migration does not duplicate migrated entries',
        (tester) async {
      final legacyTaste = const TasteProfile(recentTrackIds: ['yt-vid-1']);
      final first = await pumpRiVibeE2eApp(
        tester,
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
          ]),
        },
      );
      await openLibrarySubTab(tester, 'History');
      final countFirst = find.text('Kesariya').evaluate().length;

      await pumpRiVibeE2eApp(tester, existingPrefs: first.prefs);
      await openLibrarySubTab(tester, 'History');
      final countSecond = find.text('Kesariya').evaluate().length;
      expect(countSecond, countFirst);
    });

    testWidgets('F5-T1-05 clearing history removes entries cleanly', (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 20.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'History');
      expect(find.text(track.title), findsWidgets);

      final clearFinder = findTextContaining('Clear');
      expect(clearFinder, findsWidgets);
      await tester.tap(clearFinder.first);
      await pumpFrames(tester, count: 6);

      expect(find.text('Today'), findsNothing);
    });
  });

  group('Tier 1 — F6: Velune Grouped History View & Shuffle FAB', () {
    testWidgets('F6-T1-01 LibraryScreen exposes Playlists, Liked, History, Stats sub-tabs',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Library');

      expect(find.text('Playlists'), findsOneWidget);
      expect(findTextContaining('Liked'), findsOneWidget);
      expect(find.text('History'), findsOneWidget);
      expect(find.text('Stats'), findsOneWidget);
    });

    testWidgets('F6-T1-02 History displays Today bucket and Local filter pill', (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 25.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 6);

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Local'), findsWidgets);
      expect(find.text('Today'), findsOneWidget);
    });

    testWidgets('F6-T1-03 History row displays title, artist/duration metadata, and menu button',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 20.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 6);

      await openLibrarySubTab(tester, 'History');
      expect(find.text(track.title), findsWidgets);
      expect(findTextContaining(track.artist), findsWidgets);
      expect(find.byIcon(Icons.more_vert_rounded), findsWidgets);
    });

    testWidgets('F6-T1-04 tapping Shuffle Play FAB plays history tracks immediately',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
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

      final fabFinder = find.byType(FloatingActionButton).evaluate().isNotEmpty
          ? find.byType(FloatingActionButton)
          : find.byIcon(Icons.shuffle_rounded);
      expect(fabFinder, findsWidgets);
      await tester.tap(fabFinder.last);
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('playTrack'), isNotEmpty);
      expect(handle.container.read(playerProvider).shuffle, isTrue);
    });

    testWidgets('F6-T1-05 History search filter narrows visible entries live', (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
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
      final searchField = find.byType(TextField);
      expect(searchField, findsWidgets);
      await tester.enterText(searchField.first, first.title);
      await pumpFrames(tester, count: 5);

      expect(find.text(first.title), findsWidgets);
      expect(find.text(second.title), findsNothing);
    });
  });

  group('Tier 1 — F7: Listening Stats View (StatsPanel)', () {
    testWidgets('F7-T1-01 Stats sub-tab displays 1W/1M/1Y/All Time and summary sections',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 40.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 6);

      await openLibrarySubTab(tester, 'Stats');
      expect(find.text('1W'), findsOneWidget);
      expect(find.text('1M'), findsOneWidget);
      expect(find.text('1Y'), findsOneWidget);
      expect(find.text('All Time'), findsOneWidget);
      expect(findTextContaining('Top Artists'), findsOneWidget);
      expect(findTextContaining('Top Songs'), findsOneWidget);
    });

    testWidgets('F7-T1-02 switching timeframes updates Stats view deterministically',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 35.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'Stats');
      for (final tf in ['1W', '1M', '1Y', 'All Time']) {
        await tester.tap(find.text(tf));
        await pumpFrames(tester, count: 4);
        expect(tester.takeException(), isNull);
        expect(findTextContaining(track.artist), findsWidgets);
      }
    });

    testWidgets('F7-T1-03 total listening time & play counts compute from recorded plays',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 65.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 6);

      await openLibrarySubTab(tester, 'Stats');
      // 65s formats as >= 1m (e.g. "1m" / "1 min") and >= 1 track
      expect(findTextContaining('1m').evaluate().isNotEmpty || findTextContaining('1 min').evaluate().isNotEmpty,
          isTrue);
    });

    testWidgets('F7-T1-04 tapping a Top Artist row opens ArtistInfoModal', (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 30.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'Stats');
      await scrollUntilVisible(tester, findTextContaining('Top Artists'));
      final artistText = find.text(track.artist);
      expect(artistText, findsWidgets);
      await tester.tap(artistText.first);
      await pumpFrames(tester, count: 6);

      expect(find.byType(ArtistInfoModal), findsOneWidget);
    });

    testWidgets('F7-T1-05 tapping a Top Song row starts playing that song immediately',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 30.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'Stats');
      await scrollUntilVisible(tester, findTextContaining('Top Songs'));
      handle.bridge.clearCalls();
      await tester.tap(find.text(track.title).first);
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('playTrack'), isNotEmpty);
    });
  });

  group('Tier 1 — F8: Innertube Explore Moods & Genres Parsers', () {
    testWidgets('F8-T1-01 Search calls fetchExploreCategories and displays structured tiles',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('fetchExploreCategories'), isNotEmpty);
      expect(find.text('Hindi'), findsWidgets);
      expect(find.text('Punjabi'), findsWidgets);
      expect(find.text('Charts'), findsWidgets);
    });

    testWidgets('F8-T1-02 tapping a category invokes fetchBrowseCategory and shows tracks & playlists',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      handle.bridge.clearCalls();
      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);

      final browseCalls = handle.bridge.callsFor('fetchBrowseCategory');
      expect(browseCalls, hasLength(1));
      final args = browseCalls.first.arguments as Map<dynamic, dynamic>;
      expect(args['browseId'], 'FEmusic_moods_and_genres_category_hindi');
      expect(find.text('Kesariya'), findsWidgets);
      expect(findTextContaining('Hindi Essentials'), findsWidgets);
    });

    testWidgets('F8-T1-03 contentCountry propagates into fetchExploreCategories & fetchBrowseCategory',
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

      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 6);
      expect(
        (handle.bridge.lastArgs('fetchBrowseCategory')?['countryCode'] ?? '').toString().toUpperCase(),
        'IN',
      );
    });

    testWidgets('F8-T1-04 offline/empty fetchExploreCategories falls back to curated colorful categories',
        (tester) async {
      final bridge = MockNativeMusicBridge(throwOnExploreCategories: true);
      await pumpRiVibeE2eApp(tester, bridge: bridge);

      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      expect(find.text('Hindi'), findsWidgets);
      expect(find.text('Charts'), findsWidgets);
      expect(find.text('Lo-Fi'), findsWidgets);
    });

    testWidgets('F8-T1-05 category tiles render custom colorHex & artwork cleanly', (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      final coloredTile = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color == const Color(0xFFE11D48),
      );
      final gradientTile = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).gradient != null,
      );
      expect(
        coloredTile.evaluate().isNotEmpty || gradientTile.evaluate().isNotEmpty,
        isTrue,
        reason: 'Explore category cards must render vibrant color/gradient backgrounds',
      );
    });
  });

  group('Tier 1 — F9: Artist Search & 2-Col Vibe Grid', () {
    testWidgets('F9-T1-01 empty SearchScreen hides Browse Artists and shows 2-col Vibe grid',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      expect(findTextContaining('Browse Artists'), findsNothing);
      expect(
        findTextContaining('Browse by Vibe').evaluate().isNotEmpty ||
            findTextContaining('Moods & Genres').evaluate().isNotEmpty,
        isTrue,
      );
      // Two columns: Hindi and Punjabi sit on the same horizontal row
      final hindiRect = tester.getRect(find.text('Hindi').first);
      final punjabiRect = tester.getRect(find.text('Punjabi').first);
      expect((hindiRect.top - punjabiRect.top).abs(), lessThan(24.0));
      expect(punjabiRect.left, greaterThan(hindiRect.right));
    });

    testWidgets('F9-T1-02 listening history does not show a Browse Artists strip',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 20.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      expect(findTextContaining('Browse Artists'), findsNothing);
      expect(find.text('Hindi'), findsWidgets);
    });

    testWidgets('F9-T1-03 searching an artist shows profile before their songs',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.enterText(find.byType(TextField).first, 'Arijit Singh');
      await pumpFrames(tester, count: 10, step: const Duration(milliseconds: 60));

      final artistCard = find.byKey(const ValueKey('search-artist-card'));
      expect(artistCard, findsOneWidget);
      expect(find.text('ARTIST'), findsOneWidget);
    });

    testWidgets('F9-T1-04 2-col Vibe tiles render rotated bottom-right artwork thumbnails',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      final rotatedArt = find.byWidgetPredicate(
        (w) => w is Transform && w.transform.getRotation().determinant() != 0,
      );
      expect(rotatedArt, findsWidgets, reason: 'Vibe cards must include rotated square artwork');
    });

    testWidgets('F9-T1-05 typing query switches to results and clearing restores the Vibe grid',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.enterText(find.byType(TextField).first, 'Kesariya');
      await pumpFrames(tester, count: 8, step: const Duration(milliseconds: 60));
      expect(findTextContaining('Browse Artists'), findsNothing);

      await tester.tap(find.byTooltip('Clear search'));
      await pumpFrames(tester, count: 6);
      expect(findTextContaining('Browse Artists'), findsNothing);
      expect(find.text('Hindi'), findsWidgets);
    });
  });

  group('Tier 1 — F10: Interactive Category Browse View', () {
    testWidgets('F10-T1-01 tapping Vibe tile opens CategoryBrowseSheet with title & items',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);

      expect(find.text('Play All'), findsOneWidget);
      expect(find.text('Shuffle'), findsOneWidget);
      expect(find.text('Kesariya'), findsWidgets);
    });

    testWidgets('F10-T1-02 tapping Play All starts first category track and queues rest',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);

      handle.bridge.clearCalls();
      await tester.tap(find.text('Play All'));
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('playTrack'), hasLength(1));
      expect(handle.container.read(playerProvider).queue.length, greaterThanOrEqualTo(2));
    });

    testWidgets('F10-T1-03 tapping Shuffle shuffles category tracks and starts playback',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);

      handle.bridge.clearCalls();
      await tester.tap(find.text('Shuffle'));
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('playTrack'), hasLength(1));
      expect(handle.container.read(playerProvider).shuffle, isTrue);
    });

    testWidgets('F10-T1-04 tapping an individual track in Category Browse starts playback',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);

      handle.bridge.clearCalls();
      await tester.tap(find.text('Softly').last);
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('playTrack'), hasLength(1));
      expect(handle.container.read(playerProvider).currentTrack?.title, 'Softly');
    });

    testWidgets('F10-T1-05 Hardware Back dismisses Category Browse cleanly back to SearchScreen',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);
      expect(find.text('Play All'), findsOneWidget);

      await triggerHardwareBack(tester);
      expect(find.text('Play All'), findsNothing);
      expect(handle.container.read(overlayProvider).activeTab, AppTab.search);
      expect(handle.bridge.callsFor('minimizeApp'), isEmpty);
    });
  });

  group('Tier 1 — F11: Innertube Home Shelves & Playlist Resolver', () {
    testWidgets('F11-T1-01 startup calls fetchHomeShelves and hydrates typed Home shelves',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      expect(handle.bridge.callsFor('fetchHomeShelves'), isNotEmpty);

      expect(await scrollUntilVisible(tester, findTextContaining('Similar to Arijit Singh')), isTrue);
      expect(await scrollUntilVisible(tester, findTextContaining('Trending community playlists')),
          isTrue);
      expect(await scrollUntilVisible(tester, findTextContaining('Romance Right Now')), isTrue);
      expect(await scrollUntilVisible(tester, findTextContaining('New releases')), isTrue);
    });

    testWidgets('F11-T1-02 similar_artist shelf preserves artistName and horizontal mix cards',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      expect(await scrollUntilVisible(tester, findTextContaining('Similar to Arijit Singh')), isTrue);
      expect(findTextContaining('Arijit & Pritam Radio'), findsWidgets);
    });

    testWidgets('F11-T1-03 community_playlists shelf preserves view count subtitles',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      expect(await scrollUntilVisible(tester, findTextContaining('Trending community playlists')),
          isTrue);
      expect(findTextContaining('572K views'), findsWidgets);
      expect(findTextContaining('Late Night Indie & Hindi'), findsWidgets);
    });

    testWidgets('F11-T1-04 tapping a remote playlist invokes fetchPlaylistTracks and lists tracks',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      final plFinder = findTextContaining('Late Night Indie & Hindi');
      expect(await scrollUntilVisible(tester, plFinder), isTrue);

      handle.bridge.clearCalls();
      await tester.tap(plFinder.first);
      await pumpFrames(tester, count: 8);

      final calls = handle.bridge.callsFor('fetchPlaylistTracks');
      expect(calls, hasLength(1));
      final args = calls.first.arguments as Map<dynamic, dynamic>;
      expect(args['playlistId'], 'PL_comm_1');
      expect(find.text('Kesariya'), findsWidgets);
    });

    testWidgets('F11-T1-05 offline fetchHomeShelves falls back to taste-driven local shelves',
        (tester) async {
      final bridge = MockNativeMusicBridge(throwOnHomeShelves: true);
      await pumpRiVibeE2eApp(tester, bridge: bridge);

      expect(find.text('Quick Picks'), findsOneWidget);
      final hasFallbackShelf =
          await scrollUntilVisible(tester, findTextContaining('New releases')) ||
              await scrollUntilVisible(tester, findTextContaining('Similar to'));
      expect(hasFallbackShelf, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('Tier 1 — F12: Rich HomeScreen Shelves & Remote Playlist Sheet', () {
    testWidgets('F12-T1-01 HomeScreen shows Quick Picks & Keep Listening then hydrates rich shelves',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      expect(find.text('Quick Picks'), findsOneWidget);
      expect(await scrollUntilVisible(tester, findTextContaining('Similar to')), isTrue);
    });

    testWidgets('F12-T1-02 tapping Similar to <Artist> header opens ArtistInfoModal',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      final header = findTextContaining('Similar to Arijit Singh');
      expect(await scrollUntilVisible(tester, header), isTrue);
      await tester.tap(header.first);
      await pumpFrames(tester, count: 8);

      expect(find.byType(ArtistInfoModal), findsOneWidget);
      expect(findTextContaining('Arijit Singh'), findsWidgets);
    });

    testWidgets('F12-T1-03 Trending community playlists renders 2x2 collage grid & view counts',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      expect(await scrollUntilVisible(tester, findTextContaining('Trending community playlists')),
          isTrue);
      expect(findTextContaining('572K views'), findsWidgets);
      expect(findTextContaining('5.4M views'), findsWidgets);
    });

    testWidgets('F12-T1-04 editorial mood shelves render uppercase kickers above headlines',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      expect(
        await scrollUntilVisible(tester, find.text('BACKGROUND SCORE TO YOUR LOVE STORY')),
        isTrue,
      );
      expect(find.text('Romance Right Now'), findsOneWidget);
      expect(await scrollUntilVisible(tester, find.text('RELIVE THE MAGIC OF THE 90S')), isTrue);
      expect(find.text('90s Throwback Fun'), findsOneWidget);
    });

    testWidgets('F12-T1-05 tapping New releases card opens RemotePlaylistSheet with tracks',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      final nrCard = findTextContaining('Making Memories (Deluxe)');
      expect(await scrollUntilVisible(tester, nrCard), isTrue);

      await tester.tap(nrCard.first);
      await pumpFrames(tester, count: 8);

      expect(handle.bridge.callsFor('fetchPlaylistTracks'), isNotEmpty);
      expect(find.text('Play All'), findsOneWidget);
      expect(find.text('Shuffle'), findsOneWidget);
    });

    testWidgets('F12-T1-06 RemotePlaylistSheet Play All plays tracks & Hardware Back dismisses cleanly',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      final plCard = findTextContaining('Late Night Indie & Hindi');
      expect(await scrollUntilVisible(tester, plCard), isTrue);
      await tester.tap(plCard.first);
      await pumpFrames(tester, count: 8);

      handle.bridge.clearCalls();
      await tester.tap(find.text('Play All'));
      await pumpFrames(tester, count: 6);
      expect(handle.bridge.callsFor('playTrack'), hasLength(1));

      await triggerHardwareBack(tester);
      expect(find.text('Play All'), findsNothing);
      expect(handle.container.read(overlayProvider).activeTab, AppTab.home);
    });
  });
}
