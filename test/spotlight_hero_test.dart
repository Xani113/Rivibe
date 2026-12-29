import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/widgets/spotlight_hero.dart';

Track _track(String id, String title) => Track(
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
  testWidgets('SpotlightHero auto-advances smoothly and loops back to first slide',
      (tester) async {
    final tracks = [
      _track('s1', 'Spotlight One'),
      _track('s2', 'Spotlight Two'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SpotlightHero(
            tracks: tracks,
            currentTrackId: null,
            isPlaying: false,
            autoAdvanceInterval: const Duration(seconds: 4),
            onPlay: (_) {},
            onAddToQueue: (_) {},
            onOpenMenu: (_) {},
          ),
        ),
      ),
    );

    final initialPage = tester.widget<PageView>(find.byType(PageView)).controller!;
    expect(initialPage.page?.round(), 0);

    // Advances to slide 1 after interval
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 700));
    expect(initialPage.page?.round(), 1);

    // Loops back to slide 0 at end
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 700));
    expect(initialPage.page?.round(), 0);

    // Resuming from background refreshes back to slide 0
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(initialPage.page?.round(), 0);
  });
}
