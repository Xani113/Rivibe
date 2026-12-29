import 'package:material_ui/material_ui.dart';

import '../models/music_models.dart';
import 'artwork_image.dart';

/// Large swipeable artwork cards that lead the Home feed.
class SpotlightHero extends StatefulWidget {
  const SpotlightHero({
    super.key,
    required this.tracks,
    required this.currentTrackId,
    required this.isPlaying,
    required this.onPlay,
    required this.onAddToQueue,
    required this.onOpenMenu,
  });

  final List<Track> tracks;
  final String? currentTrackId;
  final bool isPlaying;
  final ValueChanged<Track> onPlay;
  final ValueChanged<Track> onAddToQueue;
  final ValueChanged<Track> onOpenMenu;

  @override
  State<SpotlightHero> createState() => _SpotlightHeroState();
}

class _SpotlightHeroState extends State<SpotlightHero> {
  final PageController _controller = PageController();
  int _page = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tracks = widget.tracks;
    if (tracks.isEmpty) return const SizedBox.shrink();

    final height = (MediaQuery.sizeOf(context).height * 0.4).clamp(240.0, 380.0);
    final page = _page < tracks.length ? _page : tracks.length - 1;

    return Column(
      children: [
        SizedBox(
          height: height,
          child: PageView.builder(
            controller: _controller,
            itemCount: tracks.length,
            onPageChanged: (index) => setState(() => _page = index),
            itemBuilder: (_, index) {
              final track = tracks[index];
              final active = widget.currentTrackId == track.id;
              return _SpotlightCard(
                track: track,
                isPlaying: active && widget.isPlaying,
                onPlay: () => widget.onPlay(track),
                onAddToQueue: () => widget.onAddToQueue(track),
                onOpenMenu: () => widget.onOpenMenu(track),
              );
            },
          ),
        ),
        if (tracks.length > 1) ...[
          const SizedBox(height: 10),
          ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < tracks.length; i++)
                  AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == page ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: i == page ? 0.9 : 0.24),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _SpotlightCard extends StatelessWidget {
  const _SpotlightCard({
    required this.track,
    required this.isPlaying,
    required this.onPlay,
    required this.onAddToQueue,
    required this.onOpenMenu,
  });

  final Track track;
  final bool isPlaying;
  final VoidCallback onPlay;
  final VoidCallback onAddToQueue;
  final VoidCallback onOpenMenu;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ArtworkImage(
              src: track.artworkUrl,
              youtubeVideoId: track.youtubeVideoId,
              maxCacheDimension: 720,
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.3, 1.0],
                  colors: [Color(0x00000000), Color(0xF2000000)],
                ),
              ),
            ),
            Positioned(
              left: 20,
              right: 12,
              bottom: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    track.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 25,
                      height: 1.12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, color: Color(0xCCFFFFFF)),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      FilledButton.icon(
                        onPressed: onPlay,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Colors.black,
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                        ),
                        icon: Icon(
                          isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          size: 22,
                        ),
                        label: Text(isPlaying ? 'Pause' : 'Play'),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Add ${track.title} to queue',
                        onPressed: onAddToQueue,
                        icon: const Icon(Icons.playlist_add_rounded, color: Colors.white),
                      ),
                      IconButton(
                        tooltip: 'More options for ${track.title}',
                        onPressed: onOpenMenu,
                        icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
