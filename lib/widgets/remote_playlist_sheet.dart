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
import 'swipe_track_action.dart';
import 'track_row.dart';

class RemotePlaylistSheet extends ConsumerStatefulWidget {
  const RemotePlaylistSheet({super.key, required this.summary});

  final RemotePlaylistSummary summary;

  @override
  ConsumerState<RemotePlaylistSheet> createState() => _RemotePlaylistSheetState();
}

class _RemotePlaylistSheetState extends ConsumerState<RemotePlaylistSheet> {
  RemotePlaylistDetail? _detail;
  bool _loading = true;
  int _fetchSeq = 0;

  @override
  void initState() {
    super.initState();
    _loadPlaylist();
  }

  @override
  void didUpdateWidget(covariant RemotePlaylistSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.summary.id != widget.summary.id ||
        oldWidget.summary.browseId != widget.summary.browseId ||
        oldWidget.summary.playlistId != widget.summary.playlistId) {
      _loadPlaylist();
    }
  }

  Future<void> _loadPlaylist() async {
    final seq = ++_fetchSeq;
    setState(() => _loading = true);
    final api = ref.read(musicApiServiceProvider);
    final lib = ref.read(libraryProvider);
    try {
      final res = await api.fetchPlaylistTracks(
        summary: widget.summary,
        catalogFallback: lib.catalog,
      );
      if (!mounted || seq != _fetchSeq) return;
      if (res.tracks.isNotEmpty) {
        ref.read(libraryProvider.notifier).registerTracks(res.tracks);
      }
      setState(() {
        _detail = res;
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

    final title = (_detail?.title.isNotEmpty ?? false)
        ? _detail!.title
        : widget.summary.title;
    final subtitle = (_detail?.subtitle.isNotEmpty ?? false)
        ? _detail!.subtitle
        : widget.summary.subtitle;
    final art = (_detail?.artworkUrl.isNotEmpty ?? false)
        ? _detail!.artworkUrl
        : widget.summary.artworkUrl;
    final tracks = _detail?.tracks ?? const <Track>[];

    return Material(
      color: RiVibeColors.bgCanvas,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 12, 12),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Back',
                  onPressed: overlayNotifier.closeRemotePlaylist,
                  icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                ),
                ArtworkImage(
                  src: art,
                  youtubeVideoId: widget.summary.youtubeVideoId.isNotEmpty
                      ? widget.summary.youtubeVideoId
                      : null,
                  width: 56,
                  height: 56,
                  borderRadius: BorderRadius.circular(12),
                  maxCacheDimension: 180,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (subtitle.isNotEmpty)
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
                IconButton(
                  tooltip: 'Close playlist',
                  onPressed: overlayNotifier.closeRemotePlaylist,
                  icon: const Icon(Icons.close_rounded, color: RiVibeColors.textSecondary),
                ),
              ],
            ),
          ),
          if (tracks.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              child: Row(
                children: [
                  FilledButton.icon(
                    onPressed: () => playerNotifier.playTrack(
                      tracks.first,
                      contextTracks: tracks,
                      playlistId: widget.summary.id,
                    ),
                    style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Play All', style: TextStyle(fontSize: 12.5)),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: () {
                      final picked = tracks[math.Random().nextInt(tracks.length)];
                      playerNotifier.playTrack(
                        picked,
                        contextTracks: tracks,
                        playlistId: widget.summary.id,
                        enableShuffle: true,
                      );
                    },
                    icon: const Icon(Icons.shuffle_rounded, size: 16),
                    label: const Text('Shuffle', style: TextStyle(fontSize: 12.5)),
                  ),
                ],
              ),
            ),
          const Divider(height: 1, color: RiVibeColors.borderSubtle),
          Expanded(
            child: _loading && tracks.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : tracks.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.only(bottom: 122),
                          child: Text(
                            'No playable tracks found in this playlist.',
                            style: TextStyle(color: RiVibeColors.textSecondary),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 122),
                        itemCount: tracks.length,
                        itemBuilder: (_, idx) {
                          final track = tracks[idx];
                          final liked = likedIds.contains(track.id);
                          return SwipeTrackAction(
                            key: ValueKey('rpl-tr-${track.id}'),
                            leftAction: TrackSwipeAction(
                              label: liked ? 'Remove like' : 'Add to library',
                              icon: liked
                                  ? Icons.favorite_rounded
                                  : Icons.library_add_rounded,
                              color: const Color(0xFF7C3AED),
                              onTrigger: () {
                                libraryNotifier.toggleLike(track);
                                playerNotifier.showToast(
                                  liked
                                      ? 'Removed "${track.title}" from Liked Songs'
                                      : 'Added "${track.title}" to Liked Songs',
                                );
                              },
                            ),
                            rightAction: TrackSwipeAction(
                              label: 'Play next',
                              icon: Icons.playlist_play_rounded,
                              color: const Color(0xFF1F9D55),
                              onTrigger: () => playerNotifier.playNext(track),
                            ),
                            child: TrackRow(
                              track: track,
                              index: idx,
                              isActive: playerSlice.currentTrackId == track.id,
                              isPlaying: playerSlice.isPlaying,
                              isLiked: liked,
                              onPlay: () => playerNotifier.playTrack(
                                track,
                                contextTracks: tracks,
                                playlistId: widget.summary.id,
                              ),
                              onAddToQueue: () => playerNotifier.addToQueue(track),
                              onToggleLike: () => libraryNotifier.toggleLike(track),
                              onOpenMenu: () => overlayNotifier.openTrackMenu(
                                TrackMenuTarget(track: track),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
