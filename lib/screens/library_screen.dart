import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/haptics.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import '../services/playlist_importer.dart';
import '../state/app_providers.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../state/settings_provider.dart';
import '../widgets/artwork_image.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/playlist_cover.dart';
import '../widgets/swipe_track_action.dart';
import '../widgets/track_row.dart';

// ─────────────────────────────────────────────
//  Root widget
// ─────────────────────────────────────────────
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  bool _creating = false;
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _localFilterCtrl = TextEditingController();
  String _localQuery = '';

  @override
  void dispose() {
    _nameController.dispose();
    _localFilterCtrl.dispose();
    super.dispose();
  }

  // ── Build ───────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final activePlaylistId =
        ref.watch(overlayProvider.select((s) => s.activePlaylistId));
    final subTab =
        ref.watch(overlayProvider.select((s) => s.librarySubTab));
    final libSlice = ref.watch(
      libraryProvider.select(
        (s) => (
          playlists: s.playlists,
          likedTracks: s.likedTracks,
          recentTracks: s.recentTracks,
          catalog: s.catalog,
          likedIds: s.tasteProfile.likedTrackIds,
          localTracks: s.localTracks,
          hasLocalPermission: s.hasLocalAudioPermission,
          isScanningLocal: s.isScanningLocalAudio,
          cachedEntries: s.cachedEntries,
          cachedTotalBytes: s.cachedTotalBytes,
        ),
      ),
    );
    final settings = ref.watch(settingsProvider);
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

    // ── Active playlist detail ──
    final activePlaylist = activePlaylistId == null
        ? null
        : libSlice.playlists
            .where((p) => p.id == activePlaylistId)
            .firstOrNull;

    if (activePlaylist != null) {
      final catalogById = {for (final t in libSlice.catalog) t.id: t};
      final embeddedById = {for (final t in activePlaylist.tracks) t.id: t};
      final tracks = <Track>[];
      final seenIds = <String>{};
      for (final id in activePlaylist.trackIds) {
        final t = catalogById[id] ?? embeddedById[id];
        if (t != null && seenIds.add(id)) {
          tracks.add(t);
        }
      }
      for (final t in activePlaylist.tracks) {
        if (seenIds.add(t.id)) {
          tracks.add(t);
        }
      }
      return RefreshIndicator(
        color: RiVibeColors.accentBright,
        backgroundColor: RiVibeColors.bgElevated,
        onRefresh: libraryNotifier.refreshLibraryView,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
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
                  _PlaylistHeader(
                    playlist: activePlaylist,
                    tracks: tracks,
                    onPlayAll: () {
                      if (tracks.isEmpty) return;
                      playerNotifier.playTrack(
                        tracks.first,
                        contextTracks: tracks,
                      );
                    },
                    onQueueAll: () {
                      for (final t in tracks) {
                        playerNotifier.addToQueue(t);
                      }
                    },
                    onDelete: activePlaylist.isSystem
                        ? null
                        : () async {
                            final confirmed = await showDeleteConfirmDialog(
                              context,
                              title: 'Delete playlist?',
                              message:
                                  'Delete "${activePlaylist.name}" from your library?',
                              confirmLabel: 'Delete',
                            );
                            if (!confirmed) return;
                            libraryNotifier.deletePlaylist(activePlaylist.id);
                            overlayNotifier.selectPlaylist(null);
                          },
                  ),
                if (tracks.isEmpty) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        vertical: 40, horizontal: 20),
                    decoration: BoxDecoration(
                      color: RiVibeColors.bgSurface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                          color: RiVibeColors.borderSubtle),
                    ),
                    child: const Text(
                      'No songs in this playlist yet. Use the ⋮ menu on any track to add songs here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12,
                          color: RiVibeColors.textSecondary),
                    ),
                  ),
                ],
              ]),
            ),
          ),
          if (tracks.isNotEmpty)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
              sliver: SliverReorderableList(
                itemCount: tracks.length,
                onReorderItem: (oldIndex, newIndex) {
                  RiVibeHaptics.selection();
                  libraryNotifier.reorderPlaylistTracks(
                      activePlaylist.id, oldIndex, newIndex);
                },
                proxyDecorator: _reorderProxyDecorator,
                itemBuilder: (_, idx) {
                  final track = tracks[idx];
                  return ReorderableDelayedDragStartListener(
                    key: ValueKey('pl-${activePlaylist.id}-${track.id}'),
                    index: idx,
                    child: SwipeTrackAction(
                      leftAction: TrackSwipeAction(
                        label: 'Remove',
                        icon: Icons.remove_circle_outline_rounded,
                        color: const Color(0xFFD9383A),
                        onTrigger: () {
                          libraryNotifier.removeTrackFromPlaylist(
                              activePlaylist.id, track.id);
                          playerNotifier.showToast(
                              'Removed "${track.title}" from ${activePlaylist.name}');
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
                        isLiked: likedIds.contains(track.id),
                        onPlay: () => playerNotifier.playTrack(track,
                            contextTracks: tracks),
                        onAddToQueue: () => playerNotifier.addToQueue(track),
                        onToggleLike: () => libraryNotifier.toggleLike(track),
                        onOpenMenu: () => overlayNotifier.openTrackMenu(
                          TrackMenuTarget(
                            track: track,
                            onRemoveFromPlaylist: (tid) =>
                                libraryNotifier.removeTrackFromPlaylist(
                                    activePlaylist.id, tid),
                          ),
                        ),
                        trailingHandle: ReorderableDragStartListener(
                          index: idx,
                          child: const Padding(
                            padding: EdgeInsets.fromLTRB(2, 10, 4, 10),
                            child: Icon(
                              Icons.drag_handle_rounded,
                              size: 20,
                              color: RiVibeColors.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            )
          else
            SliverToBoxAdapter(
                child: SizedBox(height: bottomPad)),
        ],
        ),
      );
    }

    final likedTracks = libSlice.likedTracks;
    final cleanLocalQ = _localQuery.trim().toLowerCase();
    final visibleLocalTracks = cleanLocalQ.isEmpty
        ? libSlice.localTracks
        : libSlice.localTracks
            .where(
              (t) =>
                  t.title.toLowerCase().contains(cleanLocalQ) ||
                  t.artist.toLowerCase().contains(cleanLocalQ) ||
                  t.album.toLowerCase().contains(cleanLocalQ),
            )
            .toList(growable: false);
    final cachedTracks = libSlice.cachedEntries.map((e) => e.toTrack()).toList(growable: false);

    // ── Main library view ──
    return Stack(
      children: [
        RefreshIndicator(
          color: RiVibeColors.accentBright,
          backgroundColor: RiVibeColors.bgElevated,
          onRefresh: () {
            if (subTab == 'local') {
              return libraryNotifier.refreshLocalMusic();
            }
            if (subTab == 'cached') {
              return libraryNotifier.refreshOfflineCache();
            }
            return libraryNotifier.refreshLibraryView();
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            scrollCacheExtent: const ScrollCacheExtent.pixels(300),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  // ── Sub-tab chips ──
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _SubTabChip(
                          icon: Icons.queue_music_rounded,
                          label: 'Playlists',
                          selected: subTab == 'playlists',
                          onTap: () =>
                              overlayNotifier.selectLibrarySubTab('playlists'),
                        ),
                        const SizedBox(width: 6),
                        _SubTabChip(
                          icon: Icons.favorite_rounded,
                          label:
                              'Liked (${likedTracks.length})',
                          selected: subTab == 'liked',
                          onTap: () =>
                              overlayNotifier.selectLibrarySubTab('liked'),
                        ),
                        const SizedBox(width: 6),
                        _SubTabChip(
                          icon: Icons.phone_android_rounded,
                          label: 'Local (${libSlice.localTracks.length})',
                          selected: subTab == 'local',
                          onTap: () =>
                              overlayNotifier.selectLibrarySubTab('local'),
                        ),
                        const SizedBox(width: 6),
                        _SubTabChip(
                          icon: Icons.offline_pin_rounded,
                          label: 'Cached (${libSlice.cachedEntries.length})',
                          selected: subTab == 'cached',
                          onTap: () =>
                              overlayNotifier.selectLibrarySubTab('cached'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  // ── Playlists header ──
                  if (subTab == 'playlists') ...[
                    Row(
                      mainAxisAlignment:
                          MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${libSlice.playlists.length} playlists',
                          style: const TextStyle(
                              fontSize: 12,
                              color: RiVibeColors.textSecondary),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => showModalBottomSheet<void>(
                                context: context,
                                isScrollControlled: true,
                                backgroundColor: RiVibeColors.bgElevated,
                                shape: const RoundedRectangleBorder(
                                  borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
                                ),
                                builder: (_) => const _ImportPlaylistSheet(),
                              ),
                              icon: const Icon(Icons.playlist_add_check_rounded,
                                  size: 16, color: RiVibeColors.accentBright),
                              label: const Text('Import', style: TextStyle(fontSize: 12)),
                            ),
                            const SizedBox(width: 6),
                            OutlinedButton.icon(
                              onPressed: () => setState(() => _creating = !_creating),
                              icon: const Icon(Icons.add_rounded,
                                  size: 16,
                                  color: RiVibeColors.accentBright),
                              label: const Text('New',
                                  style: TextStyle(fontSize: 12)),
                            ),
                          ],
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
                                hintText:
                                    'Enter playlist name...',
                                filled: true,
                                fillColor: RiVibeColors.bgElevated,
                                isDense: true,
                                border: OutlineInputBorder(
                                    borderRadius:
                                        BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            style: FilledButton.styleFrom(
                                backgroundColor:
                                    RiVibeColors.accent),
                            onPressed: () {
                              final name =
                                  _nameController.text.trim();
                              if (name.isEmpty) return;
                              libraryNotifier.createPlaylist(name);
                              _nameController.clear();
                              setState(() => _creating = false);
                            },
                            child: const Text('Create',
                                style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                  ] else if (subTab == 'liked') ...[
                    if (likedTracks.isNotEmpty)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.icon(
                          onPressed: () =>
                              playerNotifier.playTrack(
                            likedTracks.first,
                            contextTracks: likedTracks,
                          ),
                          style: FilledButton.styleFrom(
                              backgroundColor: RiVibeColors.accent),
                          icon: const Icon(
                              Icons.play_arrow_rounded,
                              size: 17),
                          label: const Text('Play Liked Songs',
                              style: TextStyle(fontSize: 12)),
                        ),
                      ),
                    const SizedBox(height: 10),
                  ] else if (subTab == 'local') ...[
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            libSlice.isScanningLocal
                                ? 'Scanning device audio...'
                                : '${libSlice.localTracks.length} local tracks',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: RiVibeColors.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: const Size(0, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: libSlice.isScanningLocal
                              ? null
                              : libraryNotifier.requestAndScanLocalMusic,
                          icon: const Icon(Icons.refresh_rounded, size: 15),
                          label: Text(
                            libSlice.hasLocalPermission ? 'Rescan' : 'Grant Access',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        if (visibleLocalTracks.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: RiVibeColors.accent,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              minimumSize: const Size(0, 34),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => playerNotifier.playTrack(
                              visibleLocalTracks.first,
                              contextTracks: visibleLocalTracks,
                            ),
                            icon: const Icon(Icons.play_arrow_rounded, size: 16),
                            label: const Text('Play', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ],
                    ),
                    if (libSlice.localTracks.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 38,
                        child: TextField(
                          controller: _localFilterCtrl,
                          onChanged: (v) => setState(() => _localQuery = v),
                          style: const TextStyle(fontSize: 12.5),
                          decoration: InputDecoration(
                            hintText: 'Filter local songs, artists, albums...',
                            hintStyle: const TextStyle(fontSize: 12, color: RiVibeColors.textMuted),
                            filled: true,
                            fillColor: const Color(0xFF10131B),
                            isDense: true,
                            prefixIcon: const Icon(Icons.search_rounded, size: 17, color: RiVibeColors.textMuted),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(color: RiVibeColors.borderSubtle),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(color: RiVibeColors.borderSubtle),
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                  ] else if (subTab == 'cached') ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10131B),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: RiVibeColors.borderSubtle),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.offline_bolt_rounded,
                                size: 20,
                                color: Color(0xFF93E8AE),
                              ),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  'Smart Offline Cache',
                                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                                ),
                              ),
                              Text(
                                '${(libSlice.cachedTotalBytes / (1024 * 1024)).toStringAsFixed(1)} / ${settings.maxOfflineCacheMb} MB',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: RiVibeColors.accentBright,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            settings.autoCacheMostPlayed
                                ? 'Auto-caches your most listened songs (${settings.autoCacheMinPlays}+ plays) for offline playback.'
                                : 'Auto-caching paused. Enable in Settings to cache most listened songs.',
                            style: const TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
                          ),
                          if (cachedTracks.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                                  onPressed: () => playerNotifier.playTrack(
                                    cachedTracks.first,
                                    contextTracks: cachedTracks,
                                  ),
                                  icon: const Icon(Icons.play_arrow_rounded, size: 17),
                                  label: const Text('Play Offline', style: TextStyle(fontSize: 12)),
                                ),
                                const Spacer(),
                                TextButton.icon(
                                  onPressed: () async {
                                    final confirmed = await showDeleteConfirmDialog(
                                      context,
                                      title: 'Clear offline cache?',
                                      message: 'Remove all offline cached songs from this device?',
                                      confirmLabel: 'Clear All',
                                    );
                                    if (confirmed) {
                                      await libraryNotifier.clearOfflineCache();
                                    }
                                  },
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 16,
                                    color: RiVibeColors.coral,
                                  ),
                                  label: const Text(
                                    'Clear',
                                    style: TextStyle(fontSize: 12, color: RiVibeColors.coral),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                ]),
              ),
            ),

            // ── Sliver body ──
            if (subTab == 'playlists')
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
                sliver: libSlice.playlists.isEmpty
                    ? SliverToBoxAdapter(
                        child: Padding(
                          padding:
                              const EdgeInsets.symmetric(vertical: 44),
                          child: Center(
                            child: Text(
                              'No playlists yet. Tap "New Playlist" to create one.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  color: RiVibeColors.textSecondary),
                            ),
                          ),
                        ),
                      )
                    : SliverGrid.builder(
                        itemCount: libSlice.playlists.length,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.70,
                        ),
                        itemBuilder: (_, idx) {
                          final pl = libSlice.playlists[idx];
                          return InkWell(
                            key: ValueKey('pl-card-${pl.id}'),
                            borderRadius:
                                BorderRadius.circular(12),
                            onTap: () =>
                                overlayNotifier.selectPlaylist(pl.id),
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10131B),
                                borderRadius:
                                    BorderRadius.circular(12),
                                border: Border.all(
                                    color:
                                        RiVibeColors.borderSubtle),
                              ),
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: SizedBox(
                                      width: double.infinity,
                                      child: PlaylistCover(
                                        playlist: pl,
                                        iconScale: 0.48,
                                        borderRadius:
                                            BorderRadius.circular(10),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    pl.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    '${pl.trackIds.length} track${pl.trackIds.length == 1 ? '' : 's'}',
                                    style: const TextStyle(
                                        fontSize: 10.5,
                                        color: RiVibeColors.textMuted),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              )
            else if (subTab == 'liked')
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
                sliver: likedTracks.isEmpty
                    ? SliverToBoxAdapter(
                        child: const Padding(
                          padding:
                              EdgeInsets.symmetric(vertical: 44),
                          child: Center(
                            child: Text(
                              'Songs you heart will appear here.',
                              style: TextStyle(
                                  fontSize: 12.5,
                                  color: RiVibeColors.textSecondary),
                            ),
                          ),
                        ),
                      )
                    : SliverReorderableList(
                        itemCount: likedTracks.length,
                        onReorderItem: (oldIndex, newIndex) {
                          RiVibeHaptics.selection();
                          libraryNotifier.reorderPlaylistTracks(
                              'pl-liked', oldIndex, newIndex);
                        },
                        proxyDecorator: _reorderProxyDecorator,
                        itemBuilder: (_, idx) {
                          final track = likedTracks[idx];
                          return ReorderableDelayedDragStartListener(
                            key: ValueKey('liked-${track.id}'),
                            index: idx,
                            child: SwipeTrackAction(
                              leftAction: TrackSwipeAction(
                                label: 'Remove',
                                icon: Icons.heart_broken_rounded,
                                color: const Color(0xFFD9383A),
                                onTrigger: () {
                                  libraryNotifier.toggleLike(track);
                                  playerNotifier.showToast(
                                      'Removed "${track.title}" from Liked Songs');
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
                                isLiked: true,
                                onPlay: () => playerNotifier.playTrack(track,
                                    contextTracks: likedTracks),
                                onAddToQueue: () =>
                                    playerNotifier.addToQueue(track),
                                onToggleLike: () =>
                                    libraryNotifier.toggleLike(track),
                                onOpenMenu: () => overlayNotifier.openTrackMenu(
                                  TrackMenuTarget(track: track),
                                ),
                                trailingHandle: ReorderableDragStartListener(
                                  index: idx,
                                  child: const Padding(
                                    padding: EdgeInsets.fromLTRB(2, 10, 4, 10),
                                    child: Icon(
                                      Icons.drag_handle_rounded,
                                      size: 20,
                                      color: RiVibeColors.textMuted,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              )
            else if (subTab == 'local')
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
                sliver: visibleLocalTracks.isEmpty
                    ? SliverToBoxAdapter(
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 18),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10131B),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: RiVibeColors.borderSubtle),
                          ),
                          child: Column(
                            children: [
                              const Icon(
                                Icons.library_music_outlined,
                                size: 36,
                                color: RiVibeColors.accentBright,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                libSlice.hasLocalPermission
                                    ? 'No audio files found on device.'
                                    : 'Listen to Local Phone Music',
                                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                libSlice.hasLocalPermission
                                    ? 'Place MP3, M4A, or FLAC music files in your Music folder and tap Rescan.'
                                    : 'Allow audio permission to show MP3, M4A, and FLAC songs stored on this phone.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                              ),
                              const SizedBox(height: 14),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                                onPressed: libraryNotifier.requestAndScanLocalMusic,
                                icon: const Icon(Icons.folder_open_rounded, size: 17),
                                label: Text(
                                  libSlice.hasLocalPermission ? 'Rescan Device' : 'Scan Local Music',
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : SliverList.builder(
                        itemCount: visibleLocalTracks.length,
                        itemBuilder: (_, idx) {
                          final track = visibleLocalTracks[idx];
                          return TrackRow(
                            key: ValueKey('local-${track.id}'),
                            track: track,
                            index: idx,
                            isActive: playerSlice.currentTrackId == track.id,
                            isPlaying: playerSlice.isPlaying,
                            isLiked: likedIds.contains(track.id),
                            onPlay: () => playerNotifier.playTrack(
                              track,
                              contextTracks: visibleLocalTracks,
                            ),
                            onAddToQueue: () => playerNotifier.addToQueue(track),
                            onToggleLike: () => libraryNotifier.toggleLike(track),
                            onOpenMenu: () => overlayNotifier.openTrackMenu(
                              TrackMenuTarget(track: track),
                            ),
                          );
                        },
                      ),
              )
            else if (subTab == 'cached')
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
                sliver: libSlice.cachedEntries.isEmpty
                    ? const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 42),
                          child: Center(
                            child: Text(
                              'Play your favorite songs a couple times and RiVibe will cache them here for offline listening.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12.5, color: RiVibeColors.textSecondary),
                            ),
                          ),
                        ),
                      )
                    : SliverList.builder(
                        itemCount: libSlice.cachedEntries.length,
                        itemBuilder: (_, idx) {
                          final entry = libSlice.cachedEntries[idx];
                          final track = cachedTracks[idx];
                          final active = playerSlice.currentTrackId == entry.trackId;
                          final sizeMb = (entry.byteSize / (1024 * 1024)).toStringAsFixed(1);
                          return InkWell(
                            key: ValueKey('cached-${entry.trackId}'),
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => playerNotifier.playTrack(
                              track,
                              contextTracks: cachedTracks,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: ArtworkImage(
                                      src: entry.artworkUrl,
                                      youtubeVideoId: entry.youtubeVideoId.isNotEmpty
                                          ? entry.youtubeVideoId
                                          : null,
                                      width: 50,
                                      height: 50,
                                      maxCacheDimension: 160,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          entry.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: active
                                                ? RiVibeColors.accentBright
                                                : RiVibeColors.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${entry.artist} • ${entry.playCount} plays • $sizeMb MB',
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
                                  IconButton(
                                    tooltip: entry.pinned ? 'Unpin cached track' : 'Pin offline',
                                    icon: Icon(
                                      entry.pinned
                                          ? Icons.push_pin_rounded
                                          : Icons.push_pin_outlined,
                                      size: 18,
                                      color: entry.pinned
                                          ? const Color(0xFF93E8AE)
                                          : RiVibeColors.textMuted,
                                    ),
                                    onPressed: () => libraryNotifier.toggleCachedPin(
                                      entry.trackId,
                                      !entry.pinned,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Remove from cache',
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 18,
                                      color: RiVibeColors.textMuted,
                                    ),
                                    onPressed: () =>
                                        libraryNotifier.removeCachedTrack(entry.trackId),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              )
            else
              SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
          ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────
//  Playlist header card
// ─────────────────────────────────────────────
class _PlaylistHeader extends StatelessWidget {
  const _PlaylistHeader({
    required this.playlist,
    required this.tracks,
    required this.onPlayAll,
    required this.onQueueAll,
    this.onDelete,
  });
  final Playlist playlist;
  final List<Track> tracks;
  final VoidCallback onPlayAll;
  final VoidCallback onQueueAll;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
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
                playlist: playlist,
                size: 64,
                borderRadius: BorderRadius.circular(12),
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
                      playlist.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 20, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${tracks.length} track${tracks.length == 1 ? '' : 's'}',
                      style: const TextStyle(
                          fontSize: 12, color: RiVibeColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: tracks.isEmpty
                    ? const SizedBox.shrink()
                    : Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          FilledButton.icon(
                            onPressed: onPlayAll,
                            style: FilledButton.styleFrom(
                              backgroundColor: RiVibeColors.accent,
                            ),
                            icon: const Icon(Icons.play_arrow_rounded, size: 17),
                            label: const Text('Play All', style: TextStyle(fontSize: 12)),
                          ),
                          OutlinedButton.icon(
                            onPressed: onQueueAll,
                            icon: const Icon(Icons.playlist_add_rounded, size: 17),
                            label: const Text('Queue All', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
              ),
              if (onDelete != null)
                IconButton(
                  tooltip: 'Delete playlist',
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline_rounded,
                      color: RiVibeColors.coral),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────
//  Sub-tab chip
// ─────────────────────────────────────────────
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
        padding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? RiVibeColors.accent
              : const Color(0xFF121620),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? RiVibeColors.accent
                : RiVibeColors.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 14,
                color: selected
                    ? Colors.white
                    : RiVibeColors.textSecondary),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: selected
                    ? Colors.white
                    : RiVibeColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportPlaylistSheet extends ConsumerStatefulWidget {
  const _ImportPlaylistSheet();

  @override
  ConsumerState<_ImportPlaylistSheet> createState() => _ImportPlaylistSheetState();
}

class _ImportPlaylistSheetState extends ConsumerState<_ImportPlaylistSheet> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _sourceCtrl = TextEditingController();
  bool _importing = false;
  String? _statusMessage;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _sourceCtrl.dispose();
    super.dispose();
  }

  Future<void> _runImport() async {
    final raw = _sourceCtrl.text.trim();
    if (raw.isEmpty || _importing) return;
    setState(() {
      _importing = true;
      _statusMessage = null;
    });
    try {
      final result = await PlaylistImporter.importFromInput(
        raw,
        customName: _nameCtrl.text.trim(),
        api: ref.read(musicApiServiceProvider),
      );
      if (!mounted) return;
      if (result.tracks.isEmpty) {
        setState(() {
          _importing = false;
          _statusMessage = 'No matching songs found. Paste a YouTube playlist URL or "Title - Artist" lines.';
        });
        return;
      }
      ref.read(libraryProvider.notifier).createPlaylistWithTracks(
            result.suggestedTitle,
            result.tracks,
            description: 'Imported into RiVibe',
          );
      Navigator.of(context).pop();
      final skippedNote = result.unmatchedLines.isNotEmpty
          ? ' (${result.unmatchedLines.length} unmatched)'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Imported "${result.suggestedTitle}" with ${result.tracks.length} songs$skippedNote',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _statusMessage = 'Import failed. Check your connection or link format.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 16, 18, bottomInset + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Import Playlist',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const Text(
            'Paste a Spotify or YouTube Music playlist link, or up to 250 lines of "Song - Artist".',
            style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _nameCtrl,
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(
              hintText: 'Playlist name (optional)',
              isDense: true,
              filled: true,
              fillColor: RiVibeColors.bgCanvas,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _sourceCtrl,
            maxLines: 5,
            minLines: 3,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              hintText: 'https://open.spotify.com/playlist/...\nor https://music.youtube.com/playlist?list=...\nor lines of: Kesariya - Arijit Singh',
              filled: true,
              fillColor: RiVibeColors.bgCanvas,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _statusMessage!,
              style: const TextStyle(fontSize: 12, color: Colors.redAccent),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
              onPressed: _importing ? null : _runImport,
              icon: const Icon(Icons.download_done_rounded, size: 18),
              label: Text(_importing ? 'Matching Tracks...' : 'Import into Library'),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _reorderProxyDecorator(Widget child, int index, Animation<double> animation) {
  return AnimatedBuilder(
    animation: animation,
    builder: (_, inner) {
      final t = Curves.easeOutCubic.transform(animation.value);
      return Transform.scale(
        scale: 1.0 + 0.02 * t,
        child: Material(
          color: Color.lerp(Colors.transparent, const Color(0xEC24242A), t),
          borderRadius: BorderRadius.circular(14),
          elevation: 10 * t,
          shadowColor: Colors.black54,
          child: inner,
        ),
      );
    },
    child: child,
  );
}
