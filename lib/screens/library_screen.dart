import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../widgets/playlist_cover.dart';
import '../widgets/track_row.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  String _subTab = 'playlists'; // 'playlists' | 'liked' | 'history'
  bool _creating = false;
  final TextEditingController _nameController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activePlaylistId = ref.watch(overlayProvider.select((s) => s.activePlaylistId));
    final libSlice = ref.watch(
      libraryProvider.select(
        (s) => (
          playlists: s.playlists,
          likedTracks: s.likedTracks,
          recentTracks: s.recentTracks,
          catalog: s.catalog,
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

    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPad = 122.0 + keyboardInset;
    final likedIds = libSlice.likedIds;

    final activePlaylist = activePlaylistId == null
        ? null
        : libSlice.playlists.where((p) => p.id == activePlaylistId).firstOrNull;

    if (activePlaylist != null) {
      final trackById = {for (final t in libSlice.catalog) t.id: t};
      final tracks =
          activePlaylist.trackIds.map((id) => trackById[id]).whereType<Track>().toList(growable: false);
      return CustomScrollView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(300),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => overlayNotifier.selectPlaylist(null),
                    icon: const Icon(Icons.arrow_back_rounded, size: 17),
                    label: const Text('Back to Library', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10131B),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: RiVibeColors.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          PlaylistCover(
                            playlist: activePlaylist,
                            size: 76,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'PLAYLIST',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.0,
                                    color: RiVibeColors.accentBright,
                                  ),
                                ),
                                Text(
                                  activePlaylist.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                                ),
                                Text(
                                  '${tracks.length} track${tracks.length == 1 ? '' : 's'}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: RiVibeColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          if (tracks.isNotEmpty) ...[
                            FilledButton.icon(
                              onPressed: () => playerNotifier.playTrack(
                                tracks.first,
                                contextTracks: tracks,
                              ),
                              style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                              icon: const Icon(Icons.play_arrow_rounded, size: 17),
                              label: const Text('Play All', style: TextStyle(fontSize: 12)),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: () {
                                for (final t in tracks) {
                                  playerNotifier.addToQueue(t);
                                }
                              },
                              icon: const Icon(Icons.playlist_add_rounded, size: 17),
                              label: const Text('Queue All', style: TextStyle(fontSize: 12)),
                            ),
                          ],
                          const Spacer(),
                          if (!activePlaylist.isSystem)
                            IconButton(
                              tooltip: 'Delete playlist ${activePlaylist.name}',
                              onPressed: () {
                                libraryNotifier.deletePlaylist(activePlaylist.id);
                                overlayNotifier.selectPlaylist(null);
                              },
                              icon: const Icon(Icons.delete_outline_rounded, color: RiVibeColors.coral),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (tracks.isEmpty) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
                    decoration: BoxDecoration(
                      color: RiVibeColors.bgSurface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: RiVibeColors.borderSubtle),
                    ),
                    child: const Text(
                      'No songs in this playlist yet. Use the ⋮ menu on any track to add songs here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                    ),
                  ),
                ],
              ]),
            ),
          ),
          if (tracks.isNotEmpty)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
              sliver: SliverList.builder(
                itemCount: tracks.length,
                itemBuilder: (_, idx) {
                  final track = tracks[idx];
                  return TrackRow(
                    key: ValueKey('pl-${activePlaylist.id}-${track.id}'),
                    track: track,
                    index: idx,
                    isActive: playerSlice.currentTrackId == track.id,
                    isPlaying: playerSlice.isPlaying,
                    isLiked: likedIds.contains(track.id),
                    onPlay: () => playerNotifier.playTrack(track, contextTracks: tracks),
                    onAddToQueue: () => playerNotifier.addToQueue(track),
                    onToggleLike: () => libraryNotifier.toggleLike(track),
                    onOpenMenu: () => overlayNotifier.openTrackMenu(
                      TrackMenuTarget(
                        track: track,
                        onRemoveFromPlaylist: (tid) =>
                            libraryNotifier.removeTrackFromPlaylist(activePlaylist.id, tid),
                      ),
                    ),
                  );
                },
              ),
            )
          else
            SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
        ],
      );
    }

    final likedTracks = libSlice.likedTracks;
    final recentTracks = libSlice.recentTracks;

    return CustomScrollView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(300),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              const Text('Library', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _SubTabChip(
                      icon: Icons.queue_music_rounded,
                      label: 'Playlists',
                      selected: _subTab == 'playlists',
                      onTap: () => setState(() => _subTab = 'playlists'),
                    ),
                    const SizedBox(width: 8),
                    _SubTabChip(
                      icon: Icons.favorite_rounded,
                      label: 'Liked (${likedTracks.length})',
                      selected: _subTab == 'liked',
                      onTap: () => setState(() => _subTab = 'liked'),
                    ),
                    const SizedBox(width: 8),
                    _SubTabChip(
                      icon: Icons.history_rounded,
                      label: 'History',
                      selected: _subTab == 'history',
                      onTap: () => setState(() => _subTab = 'history'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (_subTab == 'playlists') ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${libSlice.playlists.length} playlists',
                      style: const TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _creating = !_creating),
                      icon: const Icon(Icons.add_rounded, size: 16, color: RiVibeColors.accentBright),
                      label: const Text('New Playlist', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                if (_creating) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _nameController,
                          decoration: InputDecoration(
                            hintText: 'Enter playlist name...',
                            filled: true,
                            fillColor: RiVibeColors.bgElevated,
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                        onPressed: () {
                          final name = _nameController.text.trim();
                          if (name.isEmpty) return;
                          libraryNotifier.createPlaylist(name);
                          _nameController.clear();
                          setState(() => _creating = false);
                        },
                        child: const Text('Create', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
              ] else if (_subTab == 'liked') ...[
                if (likedTracks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 44),
                    child: Center(
                      child: Text(
                        'Songs you heart will appear here.',
                        style: TextStyle(fontSize: 12.5, color: RiVibeColors.textSecondary),
                      ),
                    ),
                  )
                else ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: () => playerNotifier.playTrack(
                        likedTracks.first,
                        contextTracks: likedTracks,
                      ),
                      style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                      icon: const Icon(Icons.play_arrow_rounded, size: 17),
                      label: const Text('Play Liked Songs', style: TextStyle(fontSize: 12)),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ] else if (recentTracks.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 44),
                  child: Center(
                    child: Text(
                      'Your listening history will appear here.',
                      style: TextStyle(fontSize: 12.5, color: RiVibeColors.textSecondary),
                    ),
                  ),
                ),
            ]),
          ),
        ),
        if (_subTab == 'playlists')
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
            sliver: SliverGrid.builder(
              itemCount: libSlice.playlists.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.78,
              ),
              itemBuilder: (_, idx) {
                final pl = libSlice.playlists[idx];
                return InkWell(
                  key: ValueKey('pl-card-${pl.id}'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => overlayNotifier.selectPlaylist(pl.id),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10131B),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: RiVibeColors.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: SizedBox(
                            width: double.infinity,
                            child: PlaylistCover(
                              playlist: pl,
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          pl.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${pl.trackIds.length} track${pl.trackIds.length == 1 ? '' : 's'}',
                          style: const TextStyle(fontSize: 11, color: RiVibeColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          )
        else if (_subTab == 'liked' && likedTracks.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
            sliver: SliverList.builder(
              itemCount: likedTracks.length,
              itemBuilder: (_, idx) {
                final track = likedTracks[idx];
                return TrackRow(
                  key: ValueKey('liked-${track.id}'),
                  track: track,
                  index: idx,
                  isActive: playerSlice.currentTrackId == track.id,
                  isPlaying: playerSlice.isPlaying,
                  isLiked: true,
                  onPlay: () => playerNotifier.playTrack(track, contextTracks: likedTracks),
                  onAddToQueue: () => playerNotifier.addToQueue(track),
                  onToggleLike: () => libraryNotifier.toggleLike(track),
                  onOpenMenu: () => overlayNotifier.openTrackMenu(
                    TrackMenuTarget(track: track),
                  ),
                );
              },
            ),
          )
        else if (_subTab == 'history' && recentTracks.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
            sliver: SliverList.builder(
              itemCount: recentTracks.length,
              itemBuilder: (_, idx) {
                final track = recentTracks[idx];
                return TrackRow(
                  key: ValueKey('hist-${track.id}'),
                  track: track,
                  index: idx,
                  isActive: playerSlice.currentTrackId == track.id,
                  isPlaying: playerSlice.isPlaying,
                  isLiked: likedIds.contains(track.id),
                  onPlay: () => playerNotifier.playTrack(track, contextTracks: recentTracks),
                  onAddToQueue: () => playerNotifier.addToQueue(track),
                  onToggleLike: () => libraryNotifier.toggleLike(track),
                  onOpenMenu: () => overlayNotifier.openTrackMenu(
                    TrackMenuTarget(track: track),
                  ),
                );
              },
            ),
          )
        else
          SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
      ],
    );
  }
}

class _SubTabChip extends StatelessWidget {
  const _SubTabChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? RiVibeColors.accent : const Color(0xFF121620),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? RiVibeColors.accent : RiVibeColors.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: selected ? Colors.white : RiVibeColors.textSecondary),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : RiVibeColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
