import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/haptics.dart';
import '../core/theme.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../state/settings_provider.dart';
import 'artwork_image.dart';

class PlayerBar extends ConsumerWidget {
  const PlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slice = ref.watch(
      playerProvider.select(
        (s) => (
          track: s.currentTrack,
          isPlaying: s.isPlaying,
        ),
      ),
    );
    final track = slice.track;
    final liked = ref.watch(
      libraryProvider.select(
        (s) => track != null && s.tasteProfile.likedTrackIds.contains(track.id),
      ),
    );
    final playerNotifier = ref.read(playerProvider.notifier);
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    final miniSummary = track == null
        ? 'Mini player. Nothing queued.'
        : 'Mini player. ${track.title} by ${track.artist}, ${slice.isPlaying ? 'playing' : 'paused'}.';

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
        child: Semantics(
          container: true,
          label: miniSummary,
          customSemanticsActions: {
            const CustomSemanticsAction(label: 'Open now playing'):
                overlayNotifier.openNowPlaying,
            const CustomSemanticsAction(label: 'Next track'):
                () => playerNotifier.nextTrack(userSkipped: true),
            const CustomSemanticsAction(label: 'Previous track'):
                playerNotifier.prevTrack,
          },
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
          child: Material(
            color: const Color(0xF20D1018),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.11)),
            ),
            elevation: 10,
            shadowColor: Colors.black.withValues(alpha: 0.52),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _MiniPlayerProgressBar(),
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
                          keepPreviousImage: true,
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
                            onPressed: () {
                              RiVibeHaptics.selection();
                              libraryNotifier.toggleLike(track);
                            },
                            icon: Icon(
                              liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                              size: 19,
                              color: liked ? RiVibeColors.accentBright : RiVibeColors.textSecondary,
                            ),
                          ),
                        IconButton(
                          tooltip: 'Previous track',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            RiVibeHaptics.light();
                            playerNotifier.prevTrack();
                          },
                          icon: const Icon(
                            Icons.skip_previous_rounded,
                            size: 22,
                            color: RiVibeColors.textPrimary,
                          ),
                        ),
                        InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () {
                            RiVibeHaptics.medium();
                            playerNotifier.togglePlay();
                          },
                          child: Semantics(
                            button: true,
                            label: slice.isPlaying ? 'Pause' : 'Play',
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: const BoxDecoration(
                                color: RiVibeColors.textPrimary,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: AnimatedSwitcher(
                                duration: MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : const Duration(milliseconds: 160),
                                transitionBuilder: (child, anim) => ScaleTransition(
                                  scale: anim,
                                  child: FadeTransition(opacity: anim, child: child),
                                ),
                                child: Icon(
                                  slice.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                  key: ValueKey(slice.isPlaying),
                                  color: RiVibeColors.bgCanvas,
                                  size: 21,
                                ),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Next track',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            RiVibeHaptics.light();
                            playerNotifier.nextTrack(userSkipped: true);
                          },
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
        ),
      ),
    );
  }
}

class _MiniPlayerProgressBar extends ConsumerWidget {
  const _MiniPlayerProgressBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bar = ref.watch(
      playerProvider.select(
        (s) => (
          currentTime: s.currentTime,
          duration: s.duration,
          accentColor: s.activeTint.accentColor,
        ),
      ),
    );
    final dynamicTint = ref.watch(
      settingsProvider.select((s) => s.dynamicAlbumTint),
    );
    final activeColor = dynamicTint ? bar.accentColor : RiVibeColors.accent;
    final canSeek = bar.duration.isFinite && bar.duration > 0;
    final progress = canSeek ? (bar.currentTime / bar.duration).clamp(0.0, 1.0) : 0.0;

    return RepaintBoundary(
      child: SizedBox(
        height: 2.5,
        width: double.infinity,
        child: ColoredBox(
          color: Colors.white.withValues(alpha: 0.10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: progress,
              child: Container(color: activeColor),
            ),
          ),
        ),
      ),
    );
  }
}
