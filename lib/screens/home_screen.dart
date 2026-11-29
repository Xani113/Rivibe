import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../widgets/artwork_image.dart';
import '../widgets/track_row.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  static const _moods = [
    MoodId.all,
    MoodId.chill,
    MoodId.focus,
    MoodId.lateNight,
    MoodId.workout,
    MoodId.indie,
    MoodId.jazz,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final libraryState = ref.watch(libraryProvider);
    final playerState = ref.watch(playerProvider);
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final playerNotifier = ref.read(playerProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    final tracks = libraryState.homeTracks;
    final quickPicks = tracks.take(8).toList();
    final moreTracks = tracks.skip(8).take(12).toList();
    final recentStrip = libraryState.recentTracks.take(8).toList();
    final likedIds = libraryState.tasteProfile.likedTrackIds;

    // Split Quick Picks into 4-row vertical pages matching the horizontal mobile carousel
    final pageCount = (quickPicks.length / 4).ceil();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 148),
      children: [
        // Mood Filter Strip
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _moods.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final mood = _moods[idx];
              final active = libraryState.activeMood == mood;
              return InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => libraryNotifier.setActiveMood(mood),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                  decoration: BoxDecoration(
                    color: active ? RiVibeColors.accent : const Color(0xFF121620),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: active ? const Color(0xFF8D70FF) : RiVibeColors.borderSubtle,
                    ),
                    boxShadow: active
                        ? [
                            BoxShadow(
                              color: RiVibeColors.accent.withValues(alpha: 0.35),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    mood.label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: active ? Colors.white : RiVibeColors.textSecondary,
                    ),
                  ),
                ),
              );
            },
          ),
        ),

        const SizedBox(height: 20),

        // Quick Picks Header
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'START LISTENING',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                    color: RiVibeColors.accentBright,
                  ),
                ),
                Text(
                  'Quick Picks',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            if (quickPicks.isNotEmpty)
              OutlinedButton(
                onPressed: () => playerNotifier.playTrack(
                  quickPicks.first,
                  contextTracks: tracks,
                  appendSimilar: true,
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xFF121620),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  minimumSize: Size.zero,
                ),
                child: const Text(
                  'Play all',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: RiVibeColors.textPrimary),
                ),
              ),
          ],
        ),

        const SizedBox(height: 10),

        if (libraryState.isLoadingCatalog && quickPicks.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (quickPicks.isNotEmpty)
          SizedBox(
            height: math.min(4, quickPicks.length) * 66.0,
            child: PageView.builder(
              controller: PageController(viewportFraction: pageCount > 1 ? 0.92 : 1.0),
              padEnds: false,
              itemCount: pageCount,
              itemBuilder: (_, pageIdx) {
                final slice = quickPicks.skip(pageIdx * 4).take(4).toList();
                return Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Column(
                    children: slice
                        .asMap()
                        .entries
                        .map(
                          (entry) => TrackRow(
                            track: entry.value,
                            index: pageIdx * 4 + entry.key,
                            compact: true,
                            isActive: playerState.currentTrack?.id == entry.value.id,
                            isPlaying: playerState.isPlaying,
                            isLiked: likedIds.contains(entry.value.id),
                            onPlay: () => playerNotifier.playTrack(
                              entry.value,
                              contextTracks: tracks,
                              appendSimilar: true,
                            ),
                            onAddToQueue: () => playerNotifier.addToQueue(entry.value),
                            onToggleLike: () => libraryNotifier.toggleLike(entry.value),
                            onOpenMenu: () => overlayNotifier.openTrackMenu(
                              TrackMenuTarget(track: entry.value),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                );
              },
            ),
          ),

        // Keep Listening Horizontal Strip
        if (recentStrip.isNotEmpty) ...[
          const SizedBox(height: 20),
          const Text(
            'Keep Listening',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 202,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: recentStrip.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, idx) {
                final track = recentStrip[idx];
                return _SquareTrackCard(
                  track: track,
                  width: 144,
                  isActive: playerState.currentTrack?.id == track.id,
                  isPlaying: playerState.isPlaying,
                  onPlay: () => playerNotifier.playTrack(
                    track,
                    contextTracks: recentStrip,
                    appendSimilar: true,
                  ),
                  onAddToQueue: () => playerNotifier.addToQueue(track),
                );
              },
            ),
          ),
        ],

        // More to Explore 2-Column Grid
        if (moreTracks.isNotEmpty) ...[
          const SizedBox(height: 20),
          const Text(
            'More to Explore',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: moreTracks.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.77,
            ),
            itemBuilder: (_, idx) {
              final track = moreTracks[idx];
              return _SquareTrackCard(
                track: track,
                isActive: playerState.currentTrack?.id == track.id,
                isPlaying: playerState.isPlaying,
                onPlay: () => playerNotifier.playTrack(
                  track,
                  contextTracks: tracks,
                  appendSimilar: true,
                ),
                onAddToQueue: () => playerNotifier.addToQueue(track),
              );
            },
          ),
        ],
      ],
    );
  }
}

class _SquareTrackCard extends StatelessWidget {
  const _SquareTrackCard({
    required this.track,
    required this.isActive,
    required this.isPlaying,
    required this.onPlay,
    required this.onAddToQueue,
    this.width,
  });

  final Track track;
  final bool isActive;
  final bool isPlaying;
  final VoidCallback onPlay;
  final VoidCallback onAddToQueue;
  final double? width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isActive ? RiVibeColors.accent.withValues(alpha: 0.08) : const Color(0xFF10131B),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isActive
              ? RiVibeColors.accentBright.withValues(alpha: 0.48)
              : Colors.white.withValues(alpha: 0.07),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onPlay,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ArtworkImage(
                    src: track.artworkUrl,
                    youtubeVideoId: track.youtubeVideoId,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  if (isActive)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: const BoxDecoration(
                          color: RiVibeColors.accent,
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: isPlaying
                            ? const EqualizerBars(color: Colors.white, height: 12)
                            : const Icon(Icons.play_arrow_rounded, size: 18, color: Colors.white),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: onPlay,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: isActive ? RiVibeColors.accentBright : RiVibeColors.textPrimary,
                        ),
                      ),
                      Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: RiVibeColors.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Add ${track.title} to queue',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onPressed: onAddToQueue,
                icon: const Icon(Icons.playlist_add_rounded, size: 17, color: RiVibeColors.textMuted),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
