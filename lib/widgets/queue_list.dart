import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/dominant_color.dart';
import '../core/format_utils.dart';
import '../core/theme.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../state/settings_provider.dart';
import 'artwork_image.dart';

const double _queueItemExtent = 68;

class QueueList extends ConsumerWidget {
  const QueueList({
    super.key,
    this.showSummaryHeader = true,
    this.emptyMessage = 'Tap + queue or Play on any song to build your queue.',
    this.scrollController,
  });

  final bool showSummaryHeader;
  final String emptyMessage;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slice = ref.watch(
      playerProvider.select(
        (s) => (
          queue: s.queue,
          queueIndex: s.queueIndex,
          activeTint: s.activeTint,
          infiniteRadio: s.infiniteRadio,
          isPlaying: s.isPlaying,
        ),
      ),
    );
    final playerNotifier = ref.read(playerProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);
    final dynamicTint = ref.watch(
      settingsProvider.select((s) => s.dynamicAlbumTint),
    );

    final queue = slice.queue;
    final queueIndex = slice.queueIndex;
    final activeTint = dynamicTint ? slice.activeTint : obsidianDefaultTint;
    final queueIdCounts = <String, int>{};
    for (final item in queue) {
      queueIdCounts.update(item.id, (count) => count + 1, ifAbsent: () => 1);
    }

    if (queue.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Queue is empty',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: RiVibeColors.textPrimary),
              ),
              const SizedBox(height: 6),
              Text(
                emptyMessage,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: RiVibeColors.textMuted),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        if (showSummaryHeader)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    slice.infiniteRadio ? 'Autoplaying similar music' : 'Up next in queue',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: RiVibeColors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const _RemainingQueueDuration(),
              ],
            ),
          ),
        Expanded(
          child: ReorderableListView.builder(
            scrollController: scrollController,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            itemExtent: _queueItemExtent,
            buildDefaultDragHandles: false,
            itemCount: queue.length,
            onReorderItem: (oldIndex, newIndex) =>
                playerNotifier.moveQueueItem(oldIndex, newIndex),
            proxyDecorator: (child, _, _) => Material(
              color: Colors.transparent,
              elevation: 8,
              child: child,
            ),
            itemBuilder: (context, idx) {
              final item = queue[idx];
              final isCurrent = idx == queueIndex;
              return ReorderableDelayedDragStartListener(
                key: ValueKey((item.id, queueIdCounts[item.id] == 1 ? null : idx)),
                index: idx,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 4),
                  decoration: BoxDecoration(
                    color: isCurrent ? activeTint.cardBg : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => playerNotifier.playQueueIndex(idx),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 44,
                            height: 44,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ArtworkImage(
                                  src: item.artworkUrl,
                                  youtubeVideoId: item.youtubeVideoId,
                                  width: 44,
                                  height: 44,
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                if (isCurrent)
                                  Container(
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.45),
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    alignment: Alignment.center,
                                    child: slice.isPlaying
                                        ? const EqualizerBars(color: Colors.white, height: 14)
                                        : const Icon(
                                            Icons.play_arrow_rounded,
                                            color: Colors.white,
                                            size: 20,
                                          ),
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
                                  item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: RiVibeColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${item.artist} • ${formatDuration(item.durationSec.toDouble())}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isCurrent ? FontWeight.w500 : FontWeight.w400,
                                    color: isCurrent
                                        ? activeTint.subtextColor
                                        : RiVibeColors.textSecondary,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'More options for ${item.title}',
                            onPressed: () => overlayNotifier.openTrackMenu(
                              TrackMenuTarget(track: item, queueIndex: idx),
                            ),
                            icon: const Icon(
                              Icons.more_vert_rounded,
                              size: 19,
                              color: RiVibeColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _RemainingQueueDuration extends ConsumerWidget {
  const _RemainingQueueDuration();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slice = ref.watch(
      playerProvider.select(
        (s) => (
          queue: s.queue,
          queueIndex: s.queueIndex,
          currentTime: s.currentTime,
          duration: s.duration,
        ),
      ),
    );
    var remainingDurationSec = 0.0;
    final startIdx = slice.queueIndex < 0 ? 0 : slice.queueIndex;
    for (var i = startIdx; i < slice.queue.length; i++) {
      final item = slice.queue[i];
      if (i == slice.queueIndex) {
        final activeDur = slice.duration > 0 ? slice.duration : item.durationSec.toDouble();
        remainingDurationSec += (activeDur - slice.currentTime).clamp(0.0, activeDur);
      } else {
        remainingDurationSec += item.durationSec.toDouble();
      }
    }

    return Text(
      formatTotalDuration(remainingDurationSec),
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: RiVibeColors.textPrimary,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
  }
}
