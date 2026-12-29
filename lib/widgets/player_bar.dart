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
import 'frosted.dart';

class PlayerBar extends ConsumerWidget {
  const PlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slice = ref.watch(
      playerProvider.select(
        (s) => (
          track: s.currentTrack,
          isPlaying: s.isPlaying,
          accentColor: s.activeTint.accentColor,
        ),
      ),
    );
    final track = slice.track;
    final dynamicTint = ref.watch(
      settingsProvider.select((s) => s.dynamicAlbumTint),
    );
    final tint = dynamicTint ? slice.accentColor : RiVibeColors.accent;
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
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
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
          child: Frosted(
            radius: 26,
            color: Color.alphaBlend(
              tint.withValues(alpha: 0.14),
              const Color(0xD114151C),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  onTap: () => overlayNotifier.openNowPlaying(),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 9, 10, 6),
                    child: Row(
                      children: [
                        ArtworkImage(
                          src: track?.artworkUrl,
                          youtubeVideoId: track?.youtubeVideoId,
                          width: 48,
                          height: 48,
                          borderRadius: BorderRadius.circular(16),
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
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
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
                              width: 40,
                              height: 40,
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
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 0, 24, 3),
                  child: _MiniPlayerProgressBar(),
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
        height: 2,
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
