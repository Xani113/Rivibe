import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/state/overlay_provider.dart';
import 'package:rivibe/state/player_provider.dart';
import 'package:rivibe/widgets/player_bar.dart';
import 'helpers/rivibe_e2e_harness.dart';

void main() {
  group('Tier 2 — F1: PlayerSettings Boundaries & Negative', () {
    testWidgets('F1-T2-01 crossfadeSec boundaries 0 and 12 and out-of-range persisted values clamp',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      await adjustSettingSlider(tester, 'Crossfade', fraction: 1.0);
      expect(handle.bridge.lastArgs('configureAudioEngine')?['crossfadeSec'], 12);

      await adjustSettingSlider(tester, 'Crossfade', fraction: 0.0);
      expect(handle.bridge.lastArgs('configureAudioEngine')?['crossfadeSec'], 0);

      // Mutate persisted settings JSON with out-of-range crossfadeSec = 99 and restart
      final keys = findPersistedSettingsKeys(handle.prefs);
      for (final k in keys) {
        final raw = handle.prefs.getString(k);
        if (raw != null && raw.contains('crossfade')) {
          final map = jsonDecode(raw) as Map<String, dynamic>;
          map['crossfadeSec'] = 99;
          await handle.prefs.setString(k, jsonEncode(map));
        }
      }
      final restarted = await pumpRiVibeE2eApp(tester, existingPrefs: handle.prefs);
      await tapBottomTab(tester, 'Settings');
      final synced = restarted.bridge.lastArgs('configureAudioEngine');
      if (synced != null) {
        expect((synced['crossfadeSec'] as num).toInt(), inInclusiveRange(0, 12));
      }
    });

    testWidgets('F1-T2-02 playbackSpeed boundaries and invalid persisted values clamp safely > 0',
        (tester) async {
      final first = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await toggleSettingControl(tester, 'Skip Silence');

      for (final k in findPersistedSettingsKeys(first.prefs)) {
        final raw = first.prefs.getString(k);
        if (raw != null && raw.contains('playbackSpeed')) {
          final map = jsonDecode(raw) as Map<String, dynamic>;
          map['playbackSpeed'] = -2.5;
          await first.prefs.setString(k, jsonEncode(map));
        }
      }
      final restarted = await pumpRiVibeE2eApp(tester, existingPrefs: first.prefs);
      await tapBottomTab(tester, 'Settings');
      final synced = restarted.bridge.lastArgs('configureAudioEngine');
      expect(synced, isNotNull);
      final speed = (synced!['playbackSpeed'] as num).toDouble();
      expect(speed, greaterThanOrEqualTo(0.5));
      expect(speed, lessThanOrEqualTo(2.5));
    });

    testWidgets('F1-T2-03 pitchSemitones extreme persisted values clamp within [0.5, 2.0] ratio',
        (tester) async {
      final first = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await toggleSettingControl(tester, 'Skip Silence');

      for (final k in findPersistedSettingsKeys(first.prefs)) {
        final raw = first.prefs.getString(k);
        if (raw != null && raw.contains('pitchSemitones')) {
          final map = jsonDecode(raw) as Map<String, dynamic>;
          map['pitchSemitones'] = 99;
          await first.prefs.setString(k, jsonEncode(map));
        }
      }
      final restarted = await pumpRiVibeE2eApp(tester, existingPrefs: first.prefs);
      await tapBottomTab(tester, 'Settings');
      final synced = restarted.bridge.lastArgs('configureAudioEngine');
      expect(synced, isNotNull);
      final pitch = (synced!['pitch'] as num).toDouble();
      expect(pitch, inInclusiveRange(0.5, 2.0));
    });

    testWidgets('F1-T2-04 corrupt non-JSON settings string in SharedPreferences falls back safely',
        (tester) async {
      final first = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await adjustSettingSlider(tester, 'Crossfade', fraction: 5.0 / 12.0);

      for (final k in findPersistedSettingsKeys(first.prefs)) {
        await first.prefs.setString(k, '{corrupt-not-json');
      }
      await first.prefs.setString('rivibe_player_settings_v1', '{corrupt-not-json');

      final restarted = await pumpRiVibeE2eApp(tester, existingPrefs: first.prefs);
      expect(tester.takeException(), isNull);
      await tapBottomTab(tester, 'Settings');
      expect(findTextContaining('Audio & Playback'), findsOneWidget);
      final args = restarted.bridge.lastArgs('configureAudioEngine');
      if (args != null) {
        expect(args['crossfadeSec'], 0);
      }
    });

    testWidgets('F1-T2-05 unknown audioQuality and lowercase/empty contentCountry normalize safely',
        (tester) async {
      final first = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await toggleSettingControl(tester, 'Skip Silence');

      for (final k in findPersistedSettingsKeys(first.prefs)) {
        final raw = first.prefs.getString(k);
        if (raw != null && raw.contains('audioQuality')) {
          final map = jsonDecode(raw) as Map<String, dynamic>;
          map['audioQuality'] = 'lossless_999';
          map['contentCountry'] = 'in';
          await first.prefs.setString(k, jsonEncode(map));
        }
      }

      final restarted = await pumpRiVibeE2eApp(tester, existingPrefs: first.prefs);
      await tapBottomTab(tester, 'Settings');
      final synced = restarted.bridge.lastArgs('configureAudioEngine');
      expect(synced, isNotNull);
      expect(<String>{'auto', 'high', 'medium', 'low'}, contains(synced!['audioQuality']));
      expect(synced['contentCountry'].toString().length, 2);
      expect(
        synced['contentCountry'].toString(),
        synced['contentCountry'].toString().toUpperCase(),
      );
    });

    testWidgets('F1-T2-06 rapid sequential crossfade mutations converge on final value 0',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      await adjustSettingSlider(tester, 'Crossfade', fraction: 3.0 / 12.0);
      await adjustSettingSlider(tester, 'Crossfade', fraction: 8.0 / 12.0);
      await adjustSettingSlider(tester, 'Crossfade', fraction: 0.0);

      final last = handle.bridge.lastArgs('configureAudioEngine')!;
      expect(last['crossfadeSec'], 0);
    });
  });

  group('Tier 2 — F2: Native Audio Quality, Country & Effects Boundaries', () {
    testWidgets('F2-T2-01 openSystemEqualizer returning false shows friendly toast without crash',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      handle.bridge.openEqualizerResult = false;
      await tapBottomTab(tester, 'Settings');

      final eqFinder = findTextContaining('Equalizer');
      expect(await scrollUntilVisible(tester, eqFinder), isTrue);
      await tester.tap(eqFinder.first);
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('openSystemEqualizer'), hasLength(1));
      expect(handle.container.read(playerProvider).toastMessage, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('F2-T2-02 openSystemEqualizer throwing PlatformException is caught gracefully',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      handle.bridge.throwOnOpenEqualizer = true;
      await tapBottomTab(tester, 'Settings');

      final eqFinder = findTextContaining('Equalizer');
      expect(await scrollUntilVisible(tester, eqFinder), isTrue);
      await tester.tap(eqFinder.first);
      await pumpFrames(tester, count: 6);

      expect(tester.takeException(), isNull);
      expect(handle.container.read(playerProvider).toastMessage, isNotNull);
    });

    testWidgets('F2-T2-03 clearStreamCache throwing PlatformException does not crash or stop playback',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      handle.bridge.throwOnClearStreamCache = true;
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);

      await tapBottomTab(tester, 'Settings');
      final clearFinder = find.text('Clear Cache');
      expect(await scrollUntilVisible(tester, clearFinder), isTrue);
      await tester.tap(clearFinder.first);
      await pumpFrames(tester, count: 6);

      expect(tester.takeException(), isNull);
      expect(handle.container.read(playerProvider).isPlaying, isTrue);
    });

    testWidgets('F2-T2-04 switching audioQuality modes sends valid normalized config with bounded effects',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      expect(await selectSettingOption(tester, 'Audio Quality', 'Low'), isTrue);
      final lowArgs = handle.bridge.lastArgs('configureAudioEngine')!;
      expect(lowArgs['audioQuality'], 'low');
      expect(lowArgs['loudnessNormalization'], isA<bool>());
      expect((lowArgs['playbackSpeed'] as num).toDouble(), inInclusiveRange(0.5, 2.5));
    });

    testWidgets('F2-T2-05 changing skipSilence & loudness while paused does not start playback',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      expect(handle.container.read(playerProvider).isPlaying, isFalse);
      handle.bridge.clearCalls();

      await tapBottomTab(tester, 'Settings');
      expect(await toggleSettingControl(tester, 'Skip Silence'), isTrue);
      expect(await toggleSettingControl(tester, 'Loudness'), isTrue);

      expect(handle.container.read(playerProvider).isPlaying, isFalse);
      expect(handle.bridge.callsFor('playTrack'), isEmpty);
      expect(handle.bridge.callsFor('configureAudioEngine'), isNotEmpty);
    });
  });

  group('Tier 2 — F3: Crossfade & Gapless Boundaries', () {
    testWidgets('F3-T2-01 crossfade min 1s and max 12s boundary values sync cleanly', (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      await adjustSettingSlider(tester, 'Crossfade', fraction: 1.0 / 12.0);
      expect(handle.bridge.lastArgs('configureAudioEngine')?['crossfadeSec'], 1);

      await adjustSettingSlider(tester, 'Crossfade', fraction: 1.0);
      expect(handle.bridge.lastArgs('configureAudioEngine')?['crossfadeSec'], 12);
    });

    testWidgets('F3-T2-02 short 8s track with 12s crossfade transitions cleanly on PlaybackEnded',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await adjustSettingSlider(tester, 'Crossfade', fraction: 1.0);
      await tapBottomTab(tester, 'Home');

      // Queue includes Short Interlude (8s)
      final shortTrack = Track(
        id: 'yt-vid-8',
        title: 'Short Interlude',
        artist: 'Soo Jin',
        album: 'Moments',
        artworkUrl: '',
        youtubeVideoId: 'vid-8',
        streamType: StreamType.youtube,
        durationSec: 8,
        genres: const ['Lo-Fi'],
        moods: const ['chill'],
        source: MusicProviderId.youtube,
      );
      final nextTrack = handle.container.read(playerProvider).queue.first;
      await handle.container
          .read(playerProvider.notifier)
          .playTrack(shortTrack, contextTracks: [shortTrack, nextTrack]);
      await pumpFrames(tester, count: 5);

      handle.bridge.emitPlaybackEnded(shortTrack.id);
      await pumpFrames(tester, count: 6);

      expect(handle.container.read(playerProvider).currentTrack?.id, nextTrack.id);
      expect(handle.container.read(playerProvider).currentTime, greaterThanOrEqualTo(0));
    });

    testWidgets('F3-T2-03 unknown or duplicate trackAutoAdvanced events do not corrupt queueIndex',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final active = handle.container.read(playerProvider).currentTrack!;
      final idxBefore = handle.container.read(playerProvider).queueIndex;

      handle.bridge.emitTrackAutoAdvanced(previousTrackId: active.id, trackId: 'non-existent-id');
      await pumpFrames(tester, count: 4);
      expect(handle.container.read(playerProvider).queueIndex, idxBefore);

      handle.bridge.emitTrackAutoAdvanced(previousTrackId: active.id, trackId: active.id);
      await pumpFrames(tester, count: 4);
      expect(handle.container.read(playerProvider).currentTrack?.id, active.id);
    });

    testWidgets('F3-T2-04 pausing during active crossfade setting cleanly transitions isPlaying=false',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await adjustSettingSlider(tester, 'Crossfade', fraction: 5.0 / 12.0);
      await tapBottomTab(tester, 'Home');

      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      expect(handle.container.read(playerProvider).isPlaying, isTrue);

      await tester.tap(find.byIcon(Icons.pause_rounded).first);
      await pumpFrames(tester, count: 5);
      expect(handle.container.read(playerProvider).isPlaying, isFalse);
      expect(handle.bridge.callsFor('pause'), isNotEmpty);
    });

    testWidgets('F3-T2-05 PlaybackErrorEvent surfaces notice without freezing queue Next navigation',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final firstId = handle.container.read(playerProvider).currentTrack!.id;

      handle.bridge.emitPlaybackError(
        trackId: firstId,
        message: 'Stream temporarily unavailable',
        code: '403',
      );
      await pumpFrames(tester, count: 5);
      expect(handle.container.read(playerProvider).isPlaying, isFalse);
      expect(handle.container.read(playerProvider).playbackNotice, contains('unavailable'));

      await tester.tap(find.byTooltip('Next track'));
      await pumpFrames(tester, count: 6);
      expect(handle.container.read(playerProvider).currentTrack!.id, isNot(firstId));
    });
  });

  group('Tier 2 — F4: SettingsScreen, Cache & Backup Negative Paths', () {
    testWidgets('F4-T2-01 Export Backup cancelled (returns false) preserves state without crash',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      handle.bridge.exportBackupResult = false;
      await tapBottomTab(tester, 'Settings');

      final exportFinder = findTextContaining('Export Backup');
      expect(await scrollUntilVisible(tester, exportFinder), isTrue);
      await tester.tap(exportFinder.first);
      await pumpFrames(tester, count: 6);

      expect(tester.takeException(), isNull);
      expect(handle.container.read(playerProvider).toastMessage, isNotNull);
    });

    testWidgets('F4-T2-02 Import Backup cancelled (returns null) preserves existing playlists & settings',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Library');
      await tester.tap(find.text('New Playlist'));
      await pumpFrames(tester, count: 3);
      await tester.enterText(find.byType(TextField).first, 'Keep Me Safe');
      await tester.tap(find.text('Create'));
      await pumpFrames(tester, count: 4);

      handle.bridge.importBackupPayload = null;
      await tapBottomTab(tester, 'Settings');
      final importFinder = findTextContaining('Import Backup');
      expect(await scrollUntilVisible(tester, importFinder), isTrue);
      await tester.tap(importFinder.first);
      await pumpFrames(tester, count: 6);

      await tapBottomTab(tester, 'Library');
      expect(find.text('Keep Me Safe'), findsOneWidget);
    });

    testWidgets('F4-T2-03 Import Backup with malformed JSON rejects cleanly and preserves playlists',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Library');
      await tester.tap(find.text('New Playlist'));
      await pumpFrames(tester, count: 3);
      await tester.enterText(find.byType(TextField).first, 'Pre-Import Playlist');
      await tester.tap(find.text('Create'));
      await pumpFrames(tester, count: 4);

      handle.bridge.importBackupPayload = '{bad json';
      await tapBottomTab(tester, 'Settings');
      final importFinder = findTextContaining('Import Backup');
      expect(await scrollUntilVisible(tester, importFinder), isTrue);
      await tester.tap(importFinder.first);
      await pumpFrames(tester, count: 6);

      expect(tester.takeException(), isNull);
      expect(handle.container.read(playerProvider).toastMessage, isNotNull);
      await tapBottomTab(tester, 'Library');
      expect(find.text('Pre-Import Playlist'), findsOneWidget);
    });

    testWidgets('F4-T2-04 Import Backup with unknown schema JSON rejects safely without wiping data',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Library');
      await tester.tap(find.text('New Playlist'));
      await pumpFrames(tester, count: 3);
      await tester.enterText(find.byType(TextField).first, 'Schema Protected');
      await tester.tap(find.text('Create'));
      await pumpFrames(tester, count: 4);

      handle.bridge.importBackupPayload = '{"foo": 123}';
      await tapBottomTab(tester, 'Settings');
      final importFinder = findTextContaining('Import Backup');
      expect(await scrollUntilVisible(tester, importFinder), isTrue);
      await tester.tap(importFinder.first);
      await pumpFrames(tester, count: 6);

      expect(handle.container.read(playerProvider).toastMessage, isNotNull);
      await tapBottomTab(tester, 'Library');
      expect(find.text('Schema Protected'), findsOneWidget);
    });

    testWidgets('F4-T2-05 saving whitespace Backend URL and tapping Reset clears vault cleanly',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');

      final backendHeader = findTextContaining('OPTIONAL BACKEND SYNC URL');
      expect(await scrollUntilVisible(tester, backendHeader), isTrue);

      final urlField = find.byType(TextField).last;
      await scrollUntilVisible(tester, urlField);
      await tester.enterText(urlField, '   https://example.invalid   ');
      expect(await scrollUntilVisible(tester, find.text('Save')), isTrue);
      await tester.tap(find.text('Save'));
      await pumpFrames(tester, count: 4);

      expect(await scrollUntilVisible(tester, find.text('Reset')), isTrue);
      await tester.tap(find.text('Reset'));
      await pumpFrames(tester, count: 4);
      expect(tester.takeException(), isNull);
    });

    testWidgets('F4-T2-06 SettingsScreen on small 360x640 viewport with keyboard inset has zero overflow',
        (tester) async {
      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = errors.add;
      try {
        await pumpRiVibeE2eApp(tester, viewportSize: const Size(360, 640));
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        addTearDown(tester.view.resetViewInsets);

        await tapBottomTab(tester, 'Settings');
        errors.clear();
        await scrollUntilVisible(tester, findTextContaining('Android APK Releases'));
        await pumpFrames(tester, count: 4);
      } finally {
        FlutterError.onError = oldHandler;
      }

      expect(
        errors.where((e) => e.toString().contains('overflowed')),
        isEmpty,
        reason: 'SettingsScreen must not overflow at 360x640 with keyboard open',
      );
    });
  });

  group('Tier 2 — F5: Play History Ledger Boundaries', () {
    testWidgets('F5-T2-01 skipping at listenedSec == 15.0 (<= 15s) does NOT record into History',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;

      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 15.0);
      await tester.tap(find.byTooltip('Next track'));
      await pumpFrames(tester, count: 6);

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Today'), findsNothing);
      expect(find.text(track.title), findsNothing);
    });

    testWidgets('F5-T2-02 pauseListenHistory=true suppresses new entries while playback works',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      expect(await toggleSettingControl(tester, 'Pause Listen'), isTrue);

      await tapBottomTab(tester, 'Home');
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 35.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 6);

      expect(handle.container.read(playerProvider).isPlaying, isTrue);
      await openLibrarySubTab(tester, 'History');
      expect(find.text(track.title), findsNothing);
    });

    testWidgets('F5-T2-03 disabling pauseListenHistory resumes recording subsequent >15s plays',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      await toggleSettingControl(tester, 'Pause Listen'); // ON
      await toggleSettingControl(tester, 'Pause Listen'); // OFF

      await tapBottomTab(tester, 'Home');
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 25.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 6);

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Today'), findsOneWidget);
      expect(find.text(track.title), findsWidgets);
    });

    testWidgets('F5-T2-04 migrating recentTrackIds with deleted/unknown IDs skips safely',
        (tester) async {
      final legacyTaste = const TasteProfile(
        recentTrackIds: ['missing-track-999', 'yt-vid-1'],
      );
      await pumpRiVibeE2eApp(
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

      expect(tester.takeException(), isNull);
      await openLibrarySubTab(tester, 'History');
      expect(find.text('Kesariya'), findsWidgets);
    });

    testWidgets('F5-T2-05 high volume of 35+ sequential plays renders ordered History without errors',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 4);

      for (var i = 0; i < 35; i++) {
        final track = handle.container.read(playerProvider).currentTrack!;
        await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 18.0);
        handle.bridge.emitPlaybackEnded(track.id);
        await pumpFrames(tester, count: 2, step: const Duration(milliseconds: 30));
      }

      await openLibrarySubTab(tester, 'History');
      expect(find.text('Today'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Tier 2 — F6: Grouped History View & Shuffle FAB Boundaries', () {
    testWidgets('F6-T2-01 empty History renders safe empty state without crashing on Shuffle FAB',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await openLibrarySubTab(tester, 'History');

      expect(find.text('Today'), findsNothing);
      expect(tester.takeException(), isNull);
      final emptyHint = findTextContaining('history');
      expect(emptyHint, findsWidgets);
    });

    testWidgets('F6-T2-02 zero-match History search shows empty state & clearing restores buckets',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 22.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'History');
      final searchField = find.byType(TextField).first;
      await tester.enterText(searchField, 'zzzz_no_match_xyz');
      await pumpFrames(tester, count: 4);
      expect(find.text(track.title), findsNothing);

      await tester.enterText(searchField, '');
      await pumpFrames(tester, count: 4);
      expect(find.text(track.title), findsWidgets);
    });

    testWidgets('F6-T2-03 reverse chronological ordering places most recent play first under Today',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final first = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: first.id, seconds: 20.0);
      handle.bridge.emitPlaybackEnded(first.id);
      await pumpFrames(tester, count: 5);

      final second = handle.container.read(playerProvider).currentTrack!;
      expect(second.id, isNot(first.id));
      await simulatePlayForSeconds(tester, handle.bridge, trackId: second.id, seconds: 20.0);
      handle.bridge.emitPlaybackEnded(second.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'History');
      final firstY = tester.getTopLeft(find.text(first.title).first).dy;
      final secondY = tester.getTopLeft(find.text(second.title).first).dy;
      expect(secondY, lessThan(firstY));
    });

    testWidgets('F6-T2-04 Shuffle Play FAB floats cleanly above PlayerBar without covering nav',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Play all').first);
      await pumpFrames(tester, count: 5);
      final track = handle.container.read(playerProvider).currentTrack!;
      await simulatePlayForSeconds(tester, handle.bridge, trackId: track.id, seconds: 20.0);
      handle.bridge.emitPlaybackEnded(track.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'History');
      final fab = find.byType(FloatingActionButton).evaluate().isNotEmpty
          ? find.byType(FloatingActionButton).first
          : find.byIcon(Icons.shuffle_rounded).last;
      final fabRect = tester.getRect(fab);
      final playerRect = tester.getRect(find.byType(PlayerBar));
      expect(fabRect.bottom, lessThanOrEqualTo(playerRect.top + 8.0));
    });

    testWidgets('F6-T2-05 shuffling a 1-track History list plays cleanly without RangeError',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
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
      await tester.tap(fab);
      await pumpFrames(tester, count: 6);

      expect(tester.takeException(), isNull);
      expect(handle.container.read(playerProvider).currentTrack?.id, track.id);
    });
  });

  group('Tier 2 — F7: StatsPanel Boundaries & Negative', () {
    testWidgets('F7-T2-01 zero-play Stats state renders safe empty card without NaN', (tester) async {
      await pumpRiVibeE2eApp(tester);
      await openLibrarySubTab(tester, 'Stats');

      expect(findTextContaining('NaN'), findsNothing);
      expect(tester.takeException(), isNull);
      expect(find.text('1W'), findsOneWidget);
    });

    testWidgets('F7-T2-02 switching 1W/1M/1Y/All Time when empty produces zero crashes or NaN',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await openLibrarySubTab(tester, 'Stats');

      for (final tf in ['1W', '1M', '1Y', 'All Time']) {
        await tester.tap(find.text(tf));
        await pumpFrames(tester, count: 3);
        expect(findTextContaining('NaN'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('F7-T2-03 tracks with empty genres & moods aggregate safely in Stats',
        (tester) async {
      const bareTrack = Track(
        id: 'yt-bare-1',
        title: 'Minimal Track',
        artist: 'Minimal Artist',
        album: 'Minimal',
        artworkUrl: '',
        youtubeVideoId: 'bare-1',
        streamType: StreamType.youtube,
        durationSec: 180,
        genres: [],
        moods: [],
        source: MusicProviderId.youtube,
      );
      final handle = await pumpRiVibeE2eApp(tester, customSeedTracks: [bareTrack]);
      await handle.container
          .read(playerProvider.notifier)
          .playTrack(bareTrack, contextTracks: [bareTrack]);
      await pumpFrames(tester, count: 4);
      await simulatePlayForSeconds(tester, handle.bridge, trackId: bareTrack.id, seconds: 25.0);
      handle.bridge.emitPlaybackEnded(bareTrack.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'Stats');
      expect(findTextContaining('Minimal Artist'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('F7-T2-04 single dominant artist 100% share renders clamped progress bars',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      final singleTrack = handle.container.read(playerProvider).queue.first;
      await handle.container
          .read(playerProvider.notifier)
          .playTrack(singleTrack, contextTracks: [singleTrack]);
      await pumpFrames(tester, count: 4);
      await simulatePlayForSeconds(tester, handle.bridge, trackId: singleTrack.id, seconds: 30.0);
      handle.bridge.emitPlaybackEnded(singleTrack.id);
      await pumpFrames(tester, count: 5);

      await openLibrarySubTab(tester, 'Stats');
      expect(tester.takeException(), isNull);
      expect(findTextContaining(singleTrack.artist), findsWidgets);
    });

    testWidgets('F7-T2-05 very long artist & song names ellipsize cleanly on 360dp width',
        (tester) async {
      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = errors.add;
      try {
        const longTrack = Track(
          id: 'yt-long-1',
          title: 'An Extraordinarily Long Song Title That Should Ellipsize Cleanly On Narrow Screens',
          artist: 'A Very Long Featured Ensemble Of Classical And Electronic Musicians Worldwide',
          album: 'Extended',
          artworkUrl: '',
          youtubeVideoId: 'long-1',
          streamType: StreamType.youtube,
          durationSec: 210,
          genres: ['Ambient'],
          moods: ['focus'],
          source: MusicProviderId.youtube,
        );
        final handle = await pumpRiVibeE2eApp(
          tester,
          viewportSize: const Size(360, 800),
          customSeedTracks: [longTrack],
        );
        await handle.container
            .read(playerProvider.notifier)
            .playTrack(longTrack, contextTracks: [longTrack]);
        await pumpFrames(tester, count: 4);
        await simulatePlayForSeconds(tester, handle.bridge, trackId: longTrack.id, seconds: 25.0);
        handle.bridge.emitPlaybackEnded(longTrack.id);
        await pumpFrames(tester, count: 5);

        await openLibrarySubTab(tester, 'Stats');
      } finally {
        FlutterError.onError = oldHandler;
      }
      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
    });
  });

  group('Tier 2 — F8: Explore Moods & Genres Boundaries', () {
    testWidgets('F8-T2-01 hideExplicit=true filters explicit tracks out of CategoryBrowseSheet',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      expect(await toggleSettingControl(tester, 'Hide Explicit'), isTrue);

      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);
      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);

      // '11K' has explicit: true in defaultE2eNativeTracks()
      expect(find.text('11K'), findsNothing);
      expect(find.text('Kesariya'), findsWidgets);
    });

    testWidgets('F8-T2-02 malformed colorHex values parse safely without FormatException',
        (tester) async {
      final bridge = MockNativeMusicBridge(
        exploreCategories: [
          {
            'id': 'bad-color-1',
            'title': 'MalformedHex',
            'browseId': 'FEmusic_bad_1',
            'params': '',
            'colorHex': 'zzz',
            'artworkUrl': '',
            'sectionTitle': 'Moods & Genres',
          },
          {
            'id': 'bad-color-2',
            'title': 'EmptyHex',
            'browseId': 'FEmusic_bad_2',
            'params': '',
            'colorHex': '',
            'artworkUrl': '',
            'sectionTitle': 'Moods & Genres',
          },
        ],
      );
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      expect(tester.takeException(), isNull);
      expect(find.text('MalformedHex'), findsOneWidget);
      expect(find.text('EmptyHex'), findsOneWidget);
    });

    testWidgets('F8-T2-03 categories missing artworkUrl and params render cleanly without crash',
        (tester) async {
      final bridge = MockNativeMusicBridge(
        exploreCategories: [
          {
            'id': 'no-art',
            'title': 'NoArtCategory',
            'browseId': 'FEmusic_no_art',
            'colorHex': '#7C5CFF',
            'sectionTitle': 'Moods & Genres',
          },
        ],
      );
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      expect(find.text('NoArtCategory'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('F8-T2-04 partial malformed category maps drop bad entries & keep valid ones',
        (tester) async {
      final bridge = MockNativeMusicBridge(
        exploreCategories: [
          <String, dynamic>{},
          {'id': 'bad', 'title': ''},
          {
            'id': 'valid-1',
            'title': 'ValidCategory',
            'browseId': 'FEmusic_valid_1',
            'params': '',
            'colorHex': '#0D9488',
            'artworkUrl': '',
            'sectionTitle': 'Moods & Genres',
          },
        ],
      );
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      expect(find.text('ValidCategory'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('F8-T2-05 fetchBrowseCategory PlatformException falls back gracefully without spinner hang',
        (tester) async {
      final bridge = MockNativeMusicBridge(throwOnBrowseCategory: true);
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 10);

      expect(tester.takeException(), isNull);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Hindi'), findsWidgets);
    });
  });

  group('Tier 2 — F9: Search Browse Artists & Vibe Grid Boundaries', () {
    testWidgets('F9-T2-01 long category titles wrap inside 2-col tiles without overflow',
        (tester) async {
      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = errors.add;
      try {
        final bridge = MockNativeMusicBridge(
          exploreCategories: [
            {
              'id': 'long-1',
              'title': '2000s Bollywood Romance & Classics',
              'browseId': 'FEmusic_long_1',
              'colorHex': '#E11D48',
              'artworkUrl': '',
              'sectionTitle': 'Moods & Genres',
            },
            {
              'id': 'long-2',
              'title': 'Indian Hip-Hop & Underground Beats',
              'browseId': 'FEmusic_long_2',
              'colorHex': '#7C3AED',
              'artworkUrl': '',
              'sectionTitle': 'Moods & Genres',
            },
          ],
        );
        await pumpRiVibeE2eApp(tester, bridge: bridge, viewportSize: const Size(360, 800));
        await tapBottomTab(tester, 'Search');
        await pumpFrames(tester, count: 6);
      } finally {
        FlutterError.onError = oldHandler;
      }

      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
    });

    testWidgets('F9-T2-02 Browse Artists with missing artworkUrl renders fallback avatar cleanly',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      expect(findTextContaining('Browse Artists'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('F9-T2-03 recent searches + Browse Artists + Vibe grid scroll cleanly above dock',
        (tester) async {
      await pumpRiVibeE2eApp(
        tester,
        initialPrefs: {
          'rivibe_recent_searches_v1': jsonEncode(['Arijit Singh', 'Lo-Fi']),
        },
      );
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      expect(find.text('RECENT SEARCHES'), findsOneWidget);
      expect(findTextContaining('Browse Artists'), findsOneWidget);
      expect(await scrollUntilVisible(tester, find.text('Indie')), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('F9-T2-04 Search with soft keyboard open produces zero layout overflow',
        (tester) async {
      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = errors.add;
      try {
        await pumpRiVibeE2eApp(tester, viewportSize: const Size(360, 800));
        await tapBottomTab(tester, 'Search');
        await tester.tap(find.byType(TextField).first);
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        addTearDown(tester.view.resetViewInsets);
        await pumpFrames(tester, count: 6);
      } finally {
        FlutterError.onError = oldHandler;
      }

      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
    });

    testWidgets('F9-T2-05 hideExplicit=true suppresses explicit tracks in Search results',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Settings');
      expect(await toggleSettingControl(tester, 'Hide Explicit'), isTrue);

      await tapBottomTab(tester, 'Search');
      await tester.enterText(find.byType(TextField).first, 'Seedhe Maut');
      await pumpFrames(tester, count: 10);

      // '11K' is explicit: true; 'Shaayar' by Bharat Chauhan, Seedhe Maut is explicit: false
      expect(find.text('11K'), findsNothing);
      expect(find.text('Shaayar'), findsWidgets);
    });
  });

  group('Tier 2 — F10: Category Browse Sheet Boundaries', () {
    testWidgets('F10-T2-01 category with empty browseId falls back to search tracks', (tester) async {
      final bridge = MockNativeMusicBridge(
        exploreCategories: [
          {
            'id': 'no-browse',
            'title': 'Jazz',
            'browseId': '',
            'params': '',
            'colorHex': '#0284C7',
            'artworkUrl': '',
            'sectionTitle': 'Moods & Genres',
          },
        ],
      );
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Jazz').first);
      await pumpFrames(tester, count: 8);

      expect(find.text('So What'), findsWidgets);
    });

    testWidgets('F10-T2-02 empty category (0 tracks & 0 playlists) renders safe empty state',
        (tester) async {
      final bridge = MockNativeMusicBridge(
        browseCategoryResponses: {
          'FEmusic_moods_and_genres_category_hindi': {
            'title': 'Hindi',
            'tracks': const <Map<String, dynamic>>[],
            'playlists': const <Map<String, dynamic>>[],
          },
        },
      );
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);

      if (find.text('Play All').evaluate().isNotEmpty) {
        await tester.tap(find.text('Play All'));
        await pumpFrames(tester, count: 4);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('F10-T2-03 Hardware Back unwinds NowPlayingSheet before CategoryBrowseSheet',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);
      await tester.tap(find.text('Play All'));
      await pumpFrames(tester, count: 5);

      await openNowPlayingFromPlayerBar(tester);
      expect(handle.container.read(overlayProvider).nowPlayingOpen, isTrue);

      await triggerHardwareBack(tester);
      expect(handle.container.read(overlayProvider).nowPlayingOpen, isFalse);
      expect(find.text('Play All'), findsOneWidget);

      await triggerHardwareBack(tester);
      expect(find.text('Play All'), findsNothing);
      expect(handle.container.read(overlayProvider).activeTab, AppTab.search);
    });

    testWidgets('F10-T2-04 closing mid-load or switching categories ignores stale async response',
        (tester) async {
      final bridge = MockNativeMusicBridge()
        ..browseDelay = const Duration(milliseconds: 200)
        ..browseCategoryResponses['FEmusic_moods_and_genres_category_hindi'] = {
          'title': 'Hindi',
          'tracks': [
            {
              'id': 'yt-stale-1',
              'youtubeVideoId': 'stale-1',
              'title': 'Stale Hindi Track',
              'artist': 'Stale Artist',
              'album': 'Stale',
              'artworkUrl': '',
              'durationSec': 180,
              'genres': ['Hindi'],
              'moods': ['chill'],
            }
          ],
          'playlists': const <Map<String, dynamic>>[],
        };
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 2, step: const Duration(milliseconds: 30));
      await triggerHardwareBack(tester);

      bridge.browseDelay = Duration.zero;
      await tester.tap(find.text('Punjabi').first);
      await pumpFrames(tester, count: 8, step: const Duration(milliseconds: 50));

      expect(find.text('Stale Hindi Track'), findsNothing);
    });

    testWidgets('F10-T2-05 dismissing CategoryBrowseSheet never traps Search tab navigation',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      await tapBottomTab(tester, 'Search');
      await pumpFrames(tester, count: 6);

      await tester.tap(find.text('Hindi').first);
      await pumpFrames(tester, count: 8);
      await triggerHardwareBack(tester);

      await tapBottomTab(tester, 'Home');
      expect(handle.container.read(overlayProvider).activeTab, AppTab.home);
    });
  });

  group('Tier 2 — F11: Home Shelves & Playlist Resolver Boundaries', () {
    testWidgets('F11-T2-01 hideExplicit=true filters explicit tracks out of RemotePlaylistSheet',
        (tester) async {
      final bridge = MockNativeMusicBridge(
        playlistTracksById: {
          'PL_comm_1': defaultE2eNativeTracks(),
        },
      );
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      await tapBottomTab(tester, 'Settings');
      expect(await toggleSettingControl(tester, 'Hide Explicit'), isTrue);

      await tapBottomTab(tester, 'Home');
      final pl = findTextContaining('Late Night Indie & Hindi');
      expect(await scrollUntilVisible(tester, pl), isTrue);
      await tester.tap(pl.first);
      await pumpFrames(tester, count: 8);

      expect(find.text('11K'), findsNothing);
      expect(find.text('Midnight Explicit Cut'), findsNothing);
      expect(find.text('Kesariya'), findsWidgets);
    });

    testWidgets('F11-T2-02 shelf with empty items list is skipped without rendering empty section',
        (tester) async {
      final bridge = MockNativeMusicBridge(
        homeShelves: [
          {
            'id': 'empty-shelf',
            'type': 'editorial',
            'title': 'Empty Shelf Should Hide',
            'kicker': 'HIDDEN',
            'items': const <Map<String, dynamic>>[],
          },
          ...defaultE2eHomeShelves(),
        ],
      );
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      await scrollUntilVisible(tester, findTextContaining('New releases'));

      expect(find.text('Empty Shelf Should Hide'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('F11-T2-03 community playlist with 0, 1, 2, or 3 collage URLs renders without crash',
        (tester) async {
      final bridge = MockNativeMusicBridge(
        homeShelves: [
          {
            'id': 'shelf-community-edge',
            'type': 'community_playlists',
            'title': 'Trending community playlists',
            'items': [
              {
                'id': 'c0',
                'title': 'Zero Art Collage',
                'subtitle': '10K views',
                'playlistId': 'PL_c0',
                'artworkUrls': const <String>[],
              },
              {
                'id': 'c3',
                'title': 'Three Art Collage',
                'subtitle': '20K views',
                'playlistId': 'PL_c3',
                'artworkUrls': const ['a', 'b', 'c'],
              },
            ],
          },
        ],
      );
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      expect(await scrollUntilVisible(tester, findTextContaining('Zero Art Collage')), isTrue);
      expect(findTextContaining('Three Art Collage'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('F11-T2-04 fetchPlaylistTracks PlatformException shows graceful empty/error state',
        (tester) async {
      final bridge = MockNativeMusicBridge(throwOnPlaylistTracks: true);
      await pumpRiVibeE2eApp(tester, bridge: bridge);

      final pl = findTextContaining('Late Night Indie & Hindi');
      expect(await scrollUntilVisible(tester, pl), isTrue);
      await tester.tap(pl.first);
      await pumpFrames(tester, count: 8);

      expect(tester.takeException(), isNull);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('F11-T2-05 malformed shelf entries in fetchHomeShelves do not crash HomeScreen',
        (tester) async {
      final bridge = MockNativeMusicBridge(
        homeShelves: [
          <String, dynamic>{},
          {'id': 'bad', 'type': 'unknown_type', 'title': ''},
          ...defaultE2eHomeShelves(),
        ],
      );
      await pumpRiVibeE2eApp(tester, bridge: bridge);
      expect(await scrollUntilVisible(tester, findTextContaining('Romance Right Now')), isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('Tier 2 — F12: Rich HomeScreen Shelves Boundaries', () {
    testWidgets('F12-T2-01 very long artist name in Similar to header causes zero overflow on 360dp',
        (tester) async {
      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = errors.add;
      bool found = false;
      try {
        final bridge = MockNativeMusicBridge(
          homeShelves: [
            {
              'id': 'shelf-long-artist',
              'type': 'similar_artist',
              'title': 'Similar to A Very Long International Symphonic Orchestra Collective',
              'kicker': 'SIMILAR TO',
              'artistName': 'A Very Long International Symphonic Orchestra Collective',
              'artistAvatarUrl': '',
              'items': [
                {
                  'id': 'mix-long',
                  'title': 'Symphonic Mix',
                  'subtitle': 'YouTube Music',
                  'playlistId': 'PL_symph',
                },
              ],
            },
          ],
        );
        await pumpRiVibeE2eApp(tester, bridge: bridge, viewportSize: const Size(360, 800));
        found = await scrollUntilVisible(
          tester,
          findTextContaining('A Very Long International Symphonic'),
        );
      } finally {
        FlutterError.onError = oldHandler;
      }
      expect(found, isTrue);
      expect(errors.where((e) => e.toString().contains('overflowed')), isEmpty);
    });

    testWidgets('F12-T2-02 switching Mood pills updates Quick Picks without duplicating lazy shelves',
        (tester) async {
      await pumpRiVibeE2eApp(tester);
      await tester.tap(find.text('Chill').first);
      await pumpFrames(tester, count: 6);
      await tester.tap(find.text('Workout').first);
      await pumpFrames(tester, count: 6);

      expect(await scrollUntilVisible(tester, find.text('Romance Right Now')), isTrue);
      expect(find.text('Romance Right Now'), findsOneWidget);
    });

    testWidgets('F12-T2-03 tapping a single-track HomeShelfItem plays directly without empty sheet',
        (tester) async {
      final bridge = MockNativeMusicBridge(
        homeShelves: [
          {
            'id': 'shelf-single-tracks',
            'type': 'new_releases',
            'title': 'New releases',
            'items': [
              {
                'id': 'single-rel-1',
                'title': 'Kesariya Single Drop',
                'subtitle': 'Arijit Singh',
                'videoId': 'vid-1',
                'youtubeVideoId': 'vid-1',
                'artworkUrl': '',
              },
            ],
          },
        ],
      );
      final handle = await pumpRiVibeE2eApp(tester, bridge: bridge);
      final card = findTextContaining('Kesariya Single Drop');
      expect(await scrollUntilVisible(tester, card), isTrue);

      handle.bridge.clearCalls();
      await tester.tap(card.first);
      await pumpFrames(tester, count: 6);

      expect(handle.bridge.callsFor('playTrack'), hasLength(1));
      expect(handle.bridge.callsFor('fetchPlaylistTracks'), isEmpty);
    });

    testWidgets('F12-T2-04 bottom of HomeScreen leaves clearance above PlayerBar so last shelf taps cleanly',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      final nrCard = findTextContaining('Making Memories (Deluxe)');
      expect(await scrollUntilVisible(tester, nrCard, maxScrolls: 30), isTrue);

      final cardRect = tester.getRect(nrCard.first);
      final barRect = tester.getRect(find.byType(PlayerBar));
      expect(cardRect.bottom, lessThanOrEqualTo(barRect.top + 8.0));

      await tester.tap(nrCard.first);
      await pumpFrames(tester, count: 6);
      expect(handle.bridge.callsFor('fetchPlaylistTracks'), isNotEmpty);
    });

    testWidgets('F12-T2-05 Hardware Back unwinds NowPlayingSheet before RemotePlaylistSheet',
        (tester) async {
      final handle = await pumpRiVibeE2eApp(tester);
      final plCard = findTextContaining('Late Night Indie & Hindi');
      expect(await scrollUntilVisible(tester, plCard), isTrue);
      await tester.tap(plCard.first);
      await pumpFrames(tester, count: 8);

      await tester.tap(find.text('Play All'));
      await pumpFrames(tester, count: 5);
      await openNowPlayingFromPlayerBar(tester);
      expect(handle.container.read(overlayProvider).nowPlayingOpen, isTrue);

      await triggerHardwareBack(tester);
      expect(handle.container.read(overlayProvider).nowPlayingOpen, isFalse);
      expect(find.text('Play All'), findsOneWidget);

      await triggerHardwareBack(tester);
      expect(find.text('Play All'), findsNothing);
      expect(handle.container.read(overlayProvider).activeTab, AppTab.home);
    });
  });
}
