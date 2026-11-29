import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import 'artwork_image.dart';

class PlayerBar extends ConsumerWidget {
  const PlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playerState = ref.watch(playerProvider);
    final libraryState = ref.watch(libraryProvider);
    final playerNotifier = ref.read(playerProvider.notifier);
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    final track = playerState.currentTrack;
    final tint = playerState.activeTint;
    final liked = track != null && libraryState.tasteProfile.likedTrackIds.contains(track.id);
    final canSeek = playerState.duration.isFinite && playerState.duration > 0;
    final progress = canSeek
        ? (playerState.currentTime / playerState.duration).clamp(0.0, 1.0)
        : 0.0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: GestureDetector(
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) < -240) {
            overlayNotifier.openNowPlaying();
          }
        },
        onHorizontalDragEnd: (details) {
          final v = details.primaryVelocity ?? 0;
          if (v < -260) {
            playerNotifier.nextTrack(userSkipped: true);
          } else if (v > 260) {
            playerNotifier.prevTrack();
          }
        },
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xF20D1018),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.52),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 2.5,
                width: double.infinity,
                child: ColoredBox(
                  color: Colors.white.withValues(alpha: 0.10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: progress,
                      child: Container(color: tint.accentColor),
                    ),
                  ),
                ),
              ),
              InkWell(
                onTap: () => overlayNotifier.openNowPlaying(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(
                    children: [
                      ArtworkImage(
                        src: track?.artworkUrl,
                        youtubeVideoId: track?.youtubeVideoId,
                        width: 44,
                        height: 44,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              track?.title ?? 'Nothing queued',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: RiVibeColors.textPrimary,
                              ),
                            ),
                            Text(
                              track?.artist ?? 'Pick a song to play',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: RiVibeColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (track != null)
                        IconButton(
                          tooltip: liked ? 'Unlike current track' : 'Like current track',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => libraryNotifier.toggleLike(track),
                          icon: Icon(
                            liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                            size: 19,
                            color: liked ? RiVibeColors.accentBright : RiVibeColors.textSecondary,
                          ),
                        ),
                      IconButton(
                        tooltip: 'Previous track',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => playerNotifier.prevTrack(),
                        icon: const Icon(
                          Icons.skip_previous_rounded,
                          size: 22,
                          color: RiVibeColors.textPrimary,
                        ),
                      ),
                      InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => playerNotifier.togglePlay(),
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: const BoxDecoration(
                            color: RiVibeColors.textPrimary,
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            playerState.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: RiVibeColors.bgCanvas,
                            size: 21,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next track',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => playerNotifier.nextTrack(userSkipped: true),
                        icon: const Icon(
                          Icons.skip_next_rounded,
                          size: 22,
                          color: RiVibeColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
