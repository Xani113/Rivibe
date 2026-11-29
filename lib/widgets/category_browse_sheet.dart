import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import '../state/app_providers.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import 'artwork_image.dart';
import 'track_row.dart';

class CategoryBrowseSheet extends ConsumerStatefulWidget {
  const CategoryBrowseSheet({super.key, required this.category});

  final ExploreCategory category;

  @override
  ConsumerState<CategoryBrowseSheet> createState() => _CategoryBrowseSheetState();
}

class _CategoryBrowseSheetState extends ConsumerState<CategoryBrowseSheet> {
  BrowseCategoryResult _result = const BrowseCategoryResult();
  bool _loading = true;
  int _fetchSeq = 0;

  @override
  void initState() {
    super.initState();
    _loadCategory();
  }

  @override
  void didUpdateWidget(covariant CategoryBrowseSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.category.id != widget.category.id ||
        oldWidget.category.title != widget.category.title) {
      _loadCategory();
    }
  }

  Future<void> _loadCategory() async {
    final seq = ++_fetchSeq;
    setState(() => _loading = true);
    final api = ref.read(musicApiServiceProvider);
    final lib = ref.read(libraryProvider);
    try {
      final res = await api.fetchBrowseCategory(
        widget.category,
        catalogFallback: lib.catalog,
      );
      if (!mounted || seq != _fetchSeq) return;
      if (res.tracks.isNotEmpty) {
        ref.read(libraryProvider.notifier).registerTracks(res.tracks);
      }
      setState(() {
        _result = res;
        _loading = false;
      });
    } catch (_) {
      if (mounted && seq == _fetchSeq) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final overlayNotifier = ref.read(overlayProvider.notifier);
    final playerNotifier = ref.read(playerProvider.notifier);
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final playerSlice = ref.watch(
      playerProvider.select(
        (s) => (
          currentTrackId: s.currentTrack?.id,
          isPlaying: s.isPlaying,
        ),
      ),
    );
    final likedIds = ref.watch(libraryProvider.select((s) => s.tasteProfile.likedTrackIds));
    final accentColor = Color(widget.category.colorValue);
    final tracks = _result.tracks;
    final playlists = _result.playlists;

    return Material(
      color: const Color(0xCC06080E),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF0E111A),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: RiVibeColors.borderSubtle),
              ),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(18, 14, 10, 16),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          accentColor.withValues(alpha: 0.72),
                          const Color(0xFF10131C),
                        ],
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'VIBE & GENRE',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.2,
                                      color: Colors.white70,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    widget.category.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Close category',
                              onPressed: overlayNotifier.closeCategory,
                              icon: const Icon(Icons.close_rounded, color: Colors.white),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: tracks.isEmpty
                                  ? null
                                  : () => playerNotifier.playTrack(
                                        tracks.first,
                                        contextTracks: tracks,
                                        appendSimilar: true,
                                      ),
                              style: FilledButton.styleFrom(
                                backgroundColor: RiVibeColors.accent,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 36),
                              ),
                              icon: const Icon(Icons.play_arrow_rounded, size: 18),
                              label: const Text('Play All'),
                            ),
                            OutlinedButton.icon(
                              onPressed: tracks.isEmpty
                                  ? null
                                  : () {
                                      final shuffled = List<Track>.from(tracks)
                                        ..shuffle(math.Random());
                                      playerNotifier.playTrack(
                                        shuffled.first,
                                        contextTracks: shuffled,
                                        appendSimilar: true,
                                      );
                                    },
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: const BorderSide(color: Colors.white38),
                                minimumSize: const Size(0, 36),
                              ),
                              icon: const Icon(Icons.shuffle_rounded, size: 16),
                              label: const Text('Shuffle'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: RiVibeColors.borderSubtle),
                  Expanded(
                    child: _loading && tracks.isEmpty && playlists.isEmpty
                        ? const Center(child: CircularProgressIndicator())
                        : CustomScrollView(
                            slivers: [
                              if (playlists.isNotEmpty) ...[
                                const SliverToBoxAdapter(
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(16, 16, 16, 10),
                                    child: Text(
                                      'CURATED MIXES',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.0,
                                        color: RiVibeColors.textMuted,
                                      ),
                                    ),
                                  ),
                                ),
                                SliverToBoxAdapter(
                                  child: SizedBox(
                                    height: 158,
                                    child: ListView.separated(
                                      scrollDirection: Axis.horizontal,
                                      padding: const EdgeInsets.symmetric(horizontal: 16),
                                      itemCount: playlists.length,
                                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                                      itemBuilder: (_, idx) {
                                        final pl = playlists[idx];
                                        return InkWell(
                                          borderRadius: BorderRadius.circular(14),
                                          onTap: () => overlayNotifier.openRemotePlaylist(pl),
                                          child: SizedBox(
                                            width: 118,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                ArtworkImage(
                                                  src: pl.artworkUrl,
                                                  youtubeVideoId: pl.youtubeVideoId.isNotEmpty
                                                      ? pl.youtubeVideoId
                                                      : null,
                                                  width: 118,
                                                  height: 118,
                                                  borderRadius: BorderRadius.circular(12),
                                                  maxCacheDimension: 280,
                                                ),
                                                const SizedBox(height: 6),
                                                Text(
                                                  pl.title,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ],
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                                  child: Text(
                                    'TRACKS (${tracks.length})',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.0,
                                      color: RiVibeColors.textMuted,
                                    ),
                                  ),
                                ),
                              ),
                              if (tracks.isEmpty)
                                const SliverFillRemaining(
                                  hasScrollBody: false,
                                  child: Center(
                                    child: Padding(
                                      padding: EdgeInsets.all(24),
                                      child: Text(
                                        'No tracks found for this vibe right now.',
                                        style: TextStyle(color: RiVibeColors.textSecondary),
                                      ),
                                    ),
                                  ),
                                )
                              else
                                SliverPadding(
                                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                                  sliver: SliverList.builder(
                                    itemCount: tracks.length,
                                    itemBuilder: (_, idx) {
                                      final track = tracks[idx];
                                      return TrackRow(
                                        key: ValueKey('cat-tr-${track.id}'),
                                        track: track,
                                        index: idx,
                                        isActive: playerSlice.currentTrackId == track.id,
                                        isPlaying: playerSlice.isPlaying,
                                        isLiked: likedIds.contains(track.id),
                                        onPlay: () => playerNotifier.playTrack(
                                          track,
                                          contextTracks: tracks,
                                          appendSimilar: true,
                                        ),
                                        onAddToQueue: () => playerNotifier.addToQueue(track),
                                        onToggleLike: () => libraryNotifier.toggleLike(track),
                                        onOpenMenu: () => overlayNotifier.openTrackMenu(
                                          TrackMenuTarget(track: track),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                            ],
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
