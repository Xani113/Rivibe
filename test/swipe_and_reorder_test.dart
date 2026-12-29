import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/services/account_db.dart';
import 'package:rivibe/services/history_storage.dart';
import 'package:rivibe/services/storage_service.dart';
import 'package:rivibe/state/app_providers.dart';
import 'package:rivibe/state/library_provider.dart';
import 'package:rivibe/state/player_provider.dart';
import 'package:rivibe/widgets/queue_list.dart';
import 'package:rivibe/widgets/swipe_track_action.dart';
import 'package:shared_preferences/shared_preferences.dart';

Track _sampleTrack(String id, String title) => Track(
      id: id,
      title: title,
      artist: 'Artist $id',
      album: 'Album',
      artworkUrl: '',
      youtubeVideoId: id,
      streamType: StreamType.youtube,
      durationSec: 180,
      genres: const ['pop'],
      moods: const ['chill'],
      source: MusicProviderId.youtube,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('SwipeTrackAction triggers left/right actions and springs back',
      (tester) async {
    var leftCalls = 0;
    var rightCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: SwipeTrackAction(
              leftAction: TrackSwipeAction(
                label: 'Remove',
                icon: Icons.remove_circle_outline_rounded,
                color: const Color(0xFFD9383A),
                onTrigger: () => leftCalls++,
              ),
              rightAction: TrackSwipeAction(
                label: 'Play next',
                icon: Icons.playlist_play_rounded,
                color: const Color(0xFF1F9D55),
                onTrigger: () => rightCalls++,
              ),
              child: const SizedBox(
                height: 60,
                width: 360,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Swipeable row'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    // Small drag below threshold does not fire either action.
    await tester.drag(find.text('Swipeable row'), const Offset(-30, 0));
    await tester.pumpAndSettle();
    expect(leftCalls, 0);
    expect(rightCalls, 0);

    // Swipe LEFT past threshold fires rightAction ("Play next").
    await tester.drag(find.text('Swipeable row'), const Offset(-110, 0));
    await tester.pumpAndSettle();
    expect(rightCalls, 1);
    expect(leftCalls, 0);

    // Swipe RIGHT past threshold fires leftAction ("Remove").
    await tester.drag(find.text('Swipeable row'), const Offset(110, 0));
    await tester.pumpAndSettle();
    expect(leftCalls, 1);
    expect(rightCalls, 1);
  });

  test('reorderPlaylistTracks reorders both custom playlists and liked songs',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        storageServiceProvider.overrideWithValue(StorageService(prefs)),
        historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        accountDbProvider.overrideWithValue(AccountDb.inMemory()),
      ],
    );
    addTearDown(container.dispose);

    final lib = container.read(libraryProvider.notifier);
    final t1 = _sampleTrack('t1', 'One');
    final t2 = _sampleTrack('t2', 'Two');
    final t3 = _sampleTrack('t3', 'Three');

    lib.registerTracks([t1, t2, t3]);
    lib.toggleLike(t1);
    lib.toggleLike(t2);
    lib.toggleLike(t3);
    // Liked songs prepend newest first: [t3, t2, t1]
    expect(
      container.read(libraryProvider).likedTracks.map((t) => t.id).toList(),
      ['t3', 't2', 't1'],
    );

    lib.reorderPlaylistTracks('pl-liked', 2, 0);
    expect(
      container.read(libraryProvider).likedTracks.map((t) => t.id).toList(),
      ['t1', 't3', 't2'],
    );

    final customPl = lib.createPlaylist('Roadtrip');
    lib.addTrackToPlaylist(customPl.id, t1);
    lib.addTrackToPlaylist(customPl.id, t2);
    lib.addTrackToPlaylist(customPl.id, t3);

    lib.reorderPlaylistTracks(customPl.id, 0, 2);
    final updated = container
        .read(libraryProvider)
        .playlists
        .firstWhere((p) => p.id == customPl.id);
    expect(updated.trackIds, ['t2', 't3', 't1']);
  });

  testWidgets('QueueList keeps only 3-dot button and supports swipe Play next & Remove',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        storageServiceProvider.overrideWithValue(StorageService(prefs)),
        historyStorageProvider.overrideWithValue(HistoryStorage.inMemory()),
        accountDbProvider.overrideWithValue(AccountDb.inMemory()),
      ],
    );
    addTearDown(container.dispose);

    final t1 = _sampleTrack('q1', 'First Track');
    final t2 = _sampleTrack('q2', 'Second Track');
    final t3 = _sampleTrack('q3', 'Third Track');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: QueueList()),
        ),
      ),
    );

    container.read(playerProvider.notifier).state =
        container.read(playerProvider).copyWith(
              currentTrack: t1,
              queue: [t1, t2, t3],
              queueIndex: 0,
            );
    await tester.pump();

    expect(find.byIcon(Icons.drag_handle_rounded), findsNothing);
    expect(find.byIcon(Icons.more_vert_rounded), findsNWidgets(3));

    // Swipe LEFT on Third Track -> moves immediately after First Track.
    await tester.drag(find.text('Third Track'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(
      container.read(playerProvider).queue.map((t) => t.id).toList(),
      ['q1', 'q3', 'q2'],
    );

    // Swipe RIGHT on Second Track -> removes it from queue.
    await tester.drag(find.text('Second Track'), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(
      container.read(playerProvider).queue.map((t) => t.id).toList(),
      ['q1', 'q3'],
    );
  });
}
