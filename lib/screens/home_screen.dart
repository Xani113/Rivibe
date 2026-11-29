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

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  static const _moods = [
    MoodId.all,
    MoodId.chill,
    MoodId.focus,
    MoodId.lateNight,
    MoodId.workout,
    MoodId.indie,
    MoodId.jazz,
  ];

  final PageController _multiPageController = PageController(viewportFraction: 0.92);
  final PageController _singlePageController = PageController(viewportFraction: 1.0);

  @override
  void dispose() {
    _multiPageController.dispose();
    _singlePageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final libSlice = ref.watch(
      libraryProvider.select(
        (s) => (
          homeTracks: s.homeTracks,
          recentTracks: s.recentTracks,
          activeMood: s.activeMood,
          isLoadingCatalog: s.isLoadingCatalog,
          likedIds: s.tasteProfile.likedTrackIds,
        ),
      ),
    );
    final playerSlice = ref.watch(
      playerProvider.select(
        (s) => (
          currentTrackId: s.currentTrack?.id,
          isPlaying: s.isPlaying,
        ),
      ),
    );
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final playerNotifier = ref.read(playerProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    final tracks = libSlice.homeTracks;
    final quickPicks = tracks.take(8).toList(growable: false);
    final moreTracks = tracks.skip(8).take(12).toList(growable: false);
    final recentStrip = libSlice.recentTracks.take(8).toList(growable: false);
    final likedIds = libSlice.likedIds;
    final pageCount = (quickPicks.length / 4).ceil();

    return CustomScrollView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(320),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              // Mood Filter Strip
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _moods.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final mood = _moods[idx];
                    final active = libSlice.activeMood == mood;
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

              const SizedBox(height: 18),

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
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: RiVibeColors.textPrimary,
                        ),
                      ),
                    ),
                ],
              ),

              const SizedBox(height: 10),

              if (libSlice.isLoadingCatalog && quickPicks.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (quickPicks.isNotEmpty)
                SizedBox(
                  height: math.min(4, quickPicks.length) * 66.0,
                  child: PageView.builder(
                    controller: pageCount > 1 ? _multiPageController : _singlePageController,
                    padEnds: false,
                    itemCount: pageCount,
                    itemBuilder: (_, pageIdx) {
                      final slice = quickPicks.skip(pageIdx * 4).take(4).toList(growable: false);
                      return Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Column(
                          children: slice
                              .asMap()
                              .entries
                              .map(
                                (entry) => TrackRow(
                                  key: ValueKey('qp-${entry.value.id}'),
                                  track: entry.value,
                                  index: pageIdx * 4 + entry.key,
                                  compact: true,
                                  isActive: playerSlice.currentTrackId == entry.value.id,
                                  isPlaying: playerSlice.isPlaying,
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
                              .toList(growable: false),
                        ),
                      );
                    },
                  ),
                ),

              // Keep Listening Horizontal Strip
              if (recentStrip.isNotEmpty) ...[
                const SizedBox(height: 18),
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
                        key: ValueKey('recent-${track.id}'),
                        track: track,
                        width: 144,
                        isActive: playerSlice.currentTrackId == track.id,
                        isPlaying: playerSlice.isPlaying,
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

              if (moreTracks.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text(
                  'More to Explore',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
              ],
            ]),
          ),
        ),
        if (moreTracks.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 140),
            sliver: SliverGrid.builder(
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
                  key: ValueKey('more-${track.id}'),
                  track: track,
                  isActive: playerSlice.currentTrackId == track.id,
                  isPlaying: playerSlice.isPlaying,
                  onPlay: () => playerNotifier.playTrack(
                    track,
                    contextTracks: tracks,
                    appendSimilar: true,
                  ),
                  onAddToQueue: () => playerNotifier.addToQueue(track),
                );
              },
            ),
          )
        else
          const SliverToBoxAdapter(child: SizedBox(height: 140)),
      ],
    );
  }
}

class _SquareTrackCard extends StatelessWidget {
  const _SquareTrackCard({
    super.key,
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
                    maxCacheDimension: 320,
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
