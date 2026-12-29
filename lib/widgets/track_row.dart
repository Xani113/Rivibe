import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import 'artwork_image.dart';

class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.track,
    required this.index,
    required this.isActive,
    required this.isPlaying,
    required this.isLiked,
    this.compact = false,
    this.minimal = false,
    this.trailingHandle,
    required this.onPlay,
    required this.onAddToQueue,
    required this.onToggleLike,
    required this.onOpenMenu,
  });

  final Track track;
  final int index;
  final bool isActive;
  final bool isPlaying;
  final bool isLiked;
  final bool compact;

  /// Larger artwork; Add to Queue moves into the overflow menu.
  final bool minimal;
  final Widget? trailingHandle;
  final VoidCallback onPlay;
  final VoidCallback onAddToQueue;
  final VoidCallback onToggleLike;
  final VoidCallback onOpenMenu;

  @override
  Widget build(BuildContext context) {
    final subtitle = !compact && track.album.isNotEmpty
        ? '${track.artist} · ${track.album}'
        : track.artist;
    final stateLabel = isActive
        ? (isPlaying ? ', playing' : ', paused')
        : '';
    final likedLabel = isLiked ? ', liked' : '';

    return Semantics(
      container: true,
      label: '${track.title} by $subtitle$stateLabel$likedLabel',
      customSemanticsActions: {
        CustomSemanticsAction(label: 'Add ${track.title} to queue'): onAddToQueue,
        CustomSemanticsAction(
          label: isLiked ? 'Unlike ${track.title}' : 'Like ${track.title}',
        ): onToggleLike,
        CustomSemanticsAction(label: 'More options for ${track.title}'): onOpenMenu,
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          color: isActive ? RiVibeColors.accent.withValues(alpha: 0.13) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isActive
                ? RiVibeColors.accentBright.withValues(alpha: 0.34)
                : Colors.transparent,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onPlay,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              children: [
                SizedBox(
                  width: minimal ? 52 : 44,
                  height: minimal ? 52 : 44,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ArtworkImage(
                        src: track.artworkUrl,
                        youtubeVideoId: track.youtubeVideoId,
                        width: minimal ? 52 : 44,
                        height: minimal ? 52 : 44,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      if (isActive && isPlaying)
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.48),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: const EqualizerBars(color: RiVibeColors.accentBright, height: 14),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: isActive ? RiVibeColors.accentBright : RiVibeColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: RiVibeColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!minimal)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Add ${track.title} to queue',
                    onPressed: onAddToQueue,
                    icon: const Icon(
                      Icons.playlist_add_rounded,
                      size: 19,
                      color: RiVibeColors.textSecondary,
                    ),
                  ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: isLiked ? 'Unlike ${track.title}' : 'Like ${track.title}',
                  onPressed: onToggleLike,
                  icon: Icon(
                    isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    size: 18,
                    color: isLiked ? RiVibeColors.accentBright : RiVibeColors.textSecondary,
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'More options for ${track.title}',
                  onPressed: onOpenMenu,
                  icon: const Icon(
                    Icons.more_vert_rounded,
                    size: 19,
                    color: RiVibeColors.textSecondary,
                  ),
                ),
                ?trailingHandle,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
