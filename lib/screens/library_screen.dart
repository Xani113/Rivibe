import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import '../services/history_storage.dart';
import '../state/app_providers.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../widgets/artwork_image.dart';
import '../widgets/playlist_cover.dart';
import '../widgets/track_row.dart';

// ─────────────────────────────────────────────
//  Async providers for history
// ─────────────────────────────────────────────
final _historyEntriesProvider = FutureProvider<List<PlayHistoryEntry>>((ref) async {
  ref.watch(historyRevisionProvider);
  final storage = ref.read(historyStorageProvider);
  final recentTracks = ref.read(libraryProvider).recentTracks;
  if (recentTracks.isNotEmpty) {
    final migrated = await storage.migrateFromRecentTracks(recentTracks);
    if (migrated) {
      // Newly migrated entries are immediately visible in fetchAll below.
    }
  }
  return storage.fetchAll(limit: 500);
});

// ─────────────────────────────────────────────
//  Helpers
// ─────────────────────────────────────────────
enum _TimeGroup { today, yesterday, thisWeek, thisMonth, older }

_TimeGroup _groupFor(int playedAtMs) {
  final now = DateTime.now();
  final played = DateTime.fromMillisecondsSinceEpoch(playedAtMs);
  final todayStart = DateTime(now.year, now.month, now.day);
  final yesterdayStart = todayStart.subtract(const Duration(days: 1));
  final weekStart = todayStart.subtract(Duration(days: now.weekday - 1));
  final monthStart = DateTime(now.year, now.month, 1);
  if (!played.isBefore(todayStart)) return _TimeGroup.today;
  if (!played.isBefore(yesterdayStart)) return _TimeGroup.yesterday;
  if (!played.isBefore(weekStart)) return _TimeGroup.thisWeek;
  if (!played.isBefore(monthStart)) return _TimeGroup.thisMonth;
  return _TimeGroup.older;
}

String _groupLabel(_TimeGroup g) => switch (g) {
      _TimeGroup.today => 'Today',
      _TimeGroup.yesterday => 'Yesterday',
      _TimeGroup.thisWeek => 'This week',
      _TimeGroup.thisMonth => 'This month',
      _TimeGroup.older => 'Older',
    };

Track _trackFromHistoryEntry(PlayHistoryEntry e, Map<String, Track> catalogById) {
  final existing = catalogById[e.trackId];
  if (existing != null) return existing;
  final ytId = e.trackId.startsWith('yt-') ? e.trackId.substring(3) : null;
  return Track(
    id: e.trackId,
    title: e.title.isNotEmpty ? e.title : 'Untitled',
    artist: e.artist.isNotEmpty ? e.artist : 'Unknown Artist',
    album: '',
    artworkUrl: e.artworkUrl,
    youtubeVideoId: ytId,
    streamType: ytId != null ? StreamType.youtube : StreamType.none,
    durationSec: e.durationSec > 0 ? e.durationSec : 180,
    genres: const [],
    moods: const [],
    source: ytId != null ? MusicProviderId.youtube : MusicProviderId.seed,
  );
}

String _fmtDur(int secs) {
  if (secs <= 0) return '';
  final m = secs ~/ 60;
  final s = secs % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

// ─────────────────────────────────────────────
//  Stats helpers
// ─────────────────────────────────────────────
enum _StatRange { w1, m1, y1, all }

String _statRangeLabel(_StatRange r) => switch (r) {
      _StatRange.w1 => '1W',
      _StatRange.m1 => '1M',
      _StatRange.y1 => '1Y',
      _StatRange.all => 'All Time',
    };

int _statRangeMs(_StatRange r) {
  final now = DateTime.now().millisecondsSinceEpoch;
  return switch (r) {
    _StatRange.w1 => now - const Duration(days: 7).inMilliseconds,
    _StatRange.m1 => now - const Duration(days: 30).inMilliseconds,
    _StatRange.y1 => now - const Duration(days: 365).inMilliseconds,
    _StatRange.all => 0,
  };
}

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
  final TextEditingController _historySearchCtrl = TextEditingController();
  bool _localOnlyHistory = false;
  String _historyQuery = '';
  _StatRange _statRange = _StatRange.w1;

  @override
  void dispose() {
    _nameController.dispose();
    _historySearchCtrl.dispose();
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

    // ── Active playlist detail ──
    final activePlaylist = activePlaylistId == null
        ? null
        : libSlice.playlists
            .where((p) => p.id == activePlaylistId)
            .firstOrNull;

    if (activePlaylist != null) {
      final trackById = {for (final t in libSlice.catalog) t.id: t};
      final tracks = activePlaylist.trackIds
          .map((id) => trackById[id])
          .whereType<Track>()
          .toList(growable: false);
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
                    icon:
                        const Icon(Icons.arrow_back_rounded, size: 17),
                    label: const Text('Back to Library',
                        style: TextStyle(fontSize: 12.5)),
                  ),
                ),
                _PlaylistHeader(
                  playlist: activePlaylist,
                  tracks: tracks,
                  onPlayAll: () => playerNotifier.playTrack(
                    tracks.first,
                    contextTracks: tracks,
                  ),
                  onQueueAll: () {
                    for (final t in tracks) {
                      playerNotifier.addToQueue(t);
                    }
                  },
                  onDelete: activePlaylist.isSystem
                      ? null
                      : () {
                          libraryNotifier
                              .deletePlaylist(activePlaylist.id);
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
              sliver: SliverList.builder(
                itemCount: tracks.length,
                itemBuilder: (_, idx) {
                  final track = tracks[idx];
                  return TrackRow(
                    key: ValueKey('pl-${activePlaylist.id}-${track.id}'),
                    track: track,
                    index: idx,
                    isActive:
                        playerSlice.currentTrackId == track.id,
                    isPlaying: playerSlice.isPlaying,
                    isLiked: likedIds.contains(track.id),
                    onPlay: () => playerNotifier.playTrack(track,
                        contextTracks: tracks),
                    onAddToQueue: () =>
                        playerNotifier.addToQueue(track),
                    onToggleLike: () =>
                        libraryNotifier.toggleLike(track),
                    onOpenMenu: () =>
                        overlayNotifier.openTrackMenu(
                      TrackMenuTarget(
                        track: track,
                        onRemoveFromPlaylist: (tid) =>
                            libraryNotifier.removeTrackFromPlaylist(
                                activePlaylist.id, tid),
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
      );
    }

    final likedTracks = libSlice.likedTracks;

    // ── Main library view ──
    return Stack(
      children: [
        CustomScrollView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(300),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  const Text('Library',
                      style: TextStyle(
                          fontSize: 21, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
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
                        const SizedBox(width: 8),
                        _SubTabChip(
                          icon: Icons.favorite_rounded,
                          label:
                              'Liked (${likedTracks.length})',
                          selected: subTab == 'liked',
                          onTap: () =>
                              overlayNotifier.selectLibrarySubTab('liked'),
                        ),
                        const SizedBox(width: 8),
                        _SubTabChip(
                          icon: Icons.history_rounded,
                          label: 'History',
                          selected: subTab == 'history',
                          onTap: () =>
                              overlayNotifier.selectLibrarySubTab('history'),
                        ),
                        const SizedBox(width: 8),
                        _SubTabChip(
                          icon: Icons.bar_chart_rounded,
                          label: 'Stats',
                          selected: subTab == 'stats',
                          onTap: () =>
                              overlayNotifier.selectLibrarySubTab('stats'),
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
                        OutlinedButton.icon(
                          onPressed: () => setState(
                              () => _creating = !_creating),
                          icon: const Icon(Icons.add_rounded,
                              size: 16,
                              color: RiVibeColors.accentBright),
                          label: const Text('New Playlist',
                              style: TextStyle(fontSize: 12)),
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
                  ] else if (subTab == 'history') ...[
                    Row(
                      children: [
                        ChoiceChip(
                          avatar: Icon(
                            _localOnlyHistory
                                ? Icons.check_rounded
                                : Icons.all_inclusive_rounded,
                            size: 14,
                            color: _localOnlyHistory
                                ? Colors.white
                                : RiVibeColors.textSecondary,
                          ),
                          label: const Text('Local', style: TextStyle(fontSize: 12)),
                          selected: _localOnlyHistory,
                          onSelected: (v) => setState(() => _localOnlyHistory = v),
                          selectedColor: RiVibeColors.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SizedBox(
                            height: 36,
                            child: TextField(
                              controller: _historySearchCtrl,
                              onChanged: (v) => setState(() => _historyQuery = v),
                              style: const TextStyle(fontSize: 12.5),
                              decoration: InputDecoration(
                                hintText: 'Filter history...',
                                hintStyle: const TextStyle(
                                  fontSize: 12,
                                  color: RiVibeColors.textMuted,
                                ),
                                filled: true,
                                fillColor: const Color(0xFF10131B),
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                prefixIcon: const Icon(
                                  Icons.search_rounded,
                                  size: 16,
                                  color: RiVibeColors.textMuted,
                                ),
                                suffixIcon: _historyQuery.isEmpty
                                    ? null
                                    : IconButton(
                                        padding: EdgeInsets.zero,
                                        icon: const Icon(Icons.close_rounded, size: 15),
                                        onPressed: () {
                                          _historySearchCtrl.clear();
                                          setState(() => _historyQuery = '');
                                        },
                                      ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                    color: RiVibeColors.borderSubtle,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                    color: RiVibeColors.borderSubtle,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Clear history',
                          onPressed: () async {
                            await ref.read(historyStorageProvider).clear();
                            ref.read(historyRevisionProvider.notifier).bump();
                          },
                          icon: const Icon(
                            Icons.delete_sweep_outlined,
                            size: 20,
                            color: RiVibeColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                  ] else if (subTab == 'stats') ...[
                    // Stats range chips
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _StatRange.values
                            .map(
                              (r) => Padding(
                                padding:
                                    const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(
                                      _statRangeLabel(r),
                                      style: const TextStyle(
                                          fontSize: 12)),
                                  selected: _statRange == r,
                                  onSelected: (_) => setState(
                                      () => _statRange = r),
                                  selectedColor:
                                      RiVibeColors.accent,
                                ),
                              ),
                            )
                            .toList(),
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
                          crossAxisCount: 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.78,
                        ),
                        itemBuilder: (_, idx) {
                          final pl = libSlice.playlists[idx];
                          return InkWell(
                            key: ValueKey('pl-card-${pl.id}'),
                            borderRadius:
                                BorderRadius.circular(14),
                            onTap: () =>
                                overlayNotifier.selectPlaylist(pl.id),
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10131B),
                                borderRadius:
                                    BorderRadius.circular(14),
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
                                        borderRadius:
                                            BorderRadius.circular(10),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    pl.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    '${pl.trackIds.length} track${pl.trackIds.length == 1 ? '' : 's'}',
                                    style: const TextStyle(
                                        fontSize: 11,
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
                    : SliverList.builder(
                        itemCount: likedTracks.length,
                        itemBuilder: (_, idx) {
                          final track = likedTracks[idx];
                          return TrackRow(
                            key: ValueKey('liked-${track.id}'),
                            track: track,
                            index: idx,
                            isActive: playerSlice.currentTrackId ==
                                track.id,
                            isPlaying: playerSlice.isPlaying,
                            isLiked: true,
                            onPlay: () => playerNotifier.playTrack(
                                track,
                                contextTracks: likedTracks),
                            onAddToQueue: () =>
                                playerNotifier.addToQueue(track),
                            onToggleLike: () =>
                                libraryNotifier.toggleLike(track),
                            onOpenMenu: () =>
                                overlayNotifier.openTrackMenu(
                              TrackMenuTarget(track: track),
                            ),
                          );
                        },
                      ),
              )
            else if (subTab == 'history')
              _HistorySliver(
                localOnly: _localOnlyHistory,
                query: _historyQuery,
                bottomPad: bottomPad,
              )
            else if (subTab == 'stats')
              _StatsSliver(range: _statRange, bottomPad: bottomPad)
            else
              SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
          ],
        ),

        // ── History shuffle FAB ──
        if (subTab == 'history')
          Positioned(
            right: 20,
            bottom: bottomPad + 8,
            child: _HistoryShuffleFab(
              localOnly: _localOnlyHistory,
              query: _historyQuery,
            ),
          ),
      ],
    );
  }
}

List<PlayHistoryEntry> _applyHistoryFilters(
  List<PlayHistoryEntry> entries, {
  required bool localOnly,
  required String query,
}) {
  final cleanQ = query.trim().toLowerCase();
  return entries.where((e) {
    if (localOnly && e.sourceType != 'local') return false;
    if (cleanQ.isNotEmpty) {
      final matchesTitle = e.title.toLowerCase().contains(cleanQ);
      final matchesArtist = e.artist.toLowerCase().contains(cleanQ);
      if (!matchesTitle && !matchesArtist) return false;
    }
    return true;
  }).toList(growable: false);
}

// ─────────────────────────────────────────────
//  History grouped sliver
// ─────────────────────────────────────────────
class _HistorySliver extends ConsumerWidget {
  const _HistorySliver({
    required this.localOnly,
    required this.query,
    required this.bottomPad,
  });
  final bool localOnly;
  final String query;
  final double bottomPad;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_historyEntriesProvider);
    final catalog = ref.watch(libraryProvider.select((s) => s.catalog));
    final catalogById = {for (final t in catalog) t.id: t};
    final playerNotifier = ref.read(playerProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    return async.when(
      loading: () => const SliverFillRemaining(
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (_, _) => const SliverFillRemaining(
        child: Center(
            child: Text('Error loading history',
                style: TextStyle(color: RiVibeColors.textSecondary))),
      ),
      data: (rawEntries) {
        final entries = _applyHistoryFilters(
          rawEntries,
          localOnly: localOnly,
          query: query,
        );
        if (entries.isEmpty) {
          return SliverFillRemaining(
            child: Center(
              child: Text(
                rawEntries.isEmpty
                    ? 'Your listening history will appear here.'
                    : 'No history entries match this filter.',
                style: const TextStyle(
                    fontSize: 12.5, color: RiVibeColors.textSecondary),
              ),
            ),
          );
        }

        // Group entries
        final grouped = <_TimeGroup, List<PlayHistoryEntry>>{};
        for (final e in entries) {
          grouped.putIfAbsent(_groupFor(e.playedAtMs), () => []).add(e);
        }

        final sections = <({String label, List<PlayHistoryEntry> items})>[];
        for (final g in _TimeGroup.values) {
          if (grouped.containsKey(g)) {
            sections.add((label: _groupLabel(g), items: grouped[g]!));
          }
        }

        // Build flat item list with headers
        final items = <Object>[]; // String = header, PlayHistoryEntry = row
        for (final sec in sections) {
          items.add(sec.label);
          items.addAll(sec.items);
        }

        final allTracks = entries
            .map((e) => _trackFromHistoryEntry(e, catalogById))
            .toList(growable: false);

        return SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
          sliver: SliverList.builder(
            itemCount: items.length,
            itemBuilder: (ctx, idx) {
              final item = items[idx];
              if (item is String) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(0, 18, 0, 8),
                  child: Text(
                    item,
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Colors.white),
                  ),
                );
              }
              final e = item as PlayHistoryEntry;
              final track = _trackFromHistoryEntry(e, catalogById);
              return _HistoryRow(
                entry: e,
                onTap: () => playerNotifier.playTrack(
                  track,
                  contextTracks: allTracks,
                ),
                onMenu: () => overlayNotifier.openTrackMenu(
                  TrackMenuTarget(track: track),
                ),
                onDelete: () async {
                  await ref.read(historyStorageProvider).deleteEntry(e);
                  ref.read(historyRevisionProvider.notifier).bump();
                },
              );
            },
          ),
        );
      },
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.entry,
    required this.onTap,
    required this.onMenu,
    required this.onDelete,
  });
  final PlayHistoryEntry entry;
  final VoidCallback onTap;
  final VoidCallback onMenu;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: ArtworkImage(
                src: entry.artworkUrl,
                youtubeVideoId: entry.trackId.startsWith('yt-')
                    ? entry.trackId.substring(3)
                    : null,
                width: 52,
                height: 52,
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
                    style: const TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    entry.durationSec > 0
                        ? '${entry.artist} • ${_fmtDur(entry.durationSec)}'
                        : entry.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11.5, color: RiVibeColors.textSecondary),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Remove from history',
              icon: const Icon(Icons.close_rounded,
                  size: 17, color: RiVibeColors.textMuted),
              onPressed: onDelete,
            ),
            IconButton(
              tooltip: 'Track options',
              icon: const Icon(Icons.more_vert_rounded,
                  size: 18, color: RiVibeColors.textSecondary),
              onPressed: onMenu,
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────
//  Shuffle FAB
// ─────────────────────────────────────────────
class _HistoryShuffleFab extends ConsumerWidget {
  const _HistoryShuffleFab({required this.localOnly, required this.query});
  final bool localOnly;
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FloatingActionButton(
      heroTag: 'history_shuffle_fab',
      backgroundColor: const Color(0xFF7C3AED),
      onPressed: () async {
        final rawEntries =
            await ref.read(historyStorageProvider).fetchAll(limit: 500);
        final entries = _applyHistoryFilters(
          rawEntries,
          localOnly: localOnly,
          query: query,
        );
        if (entries.isEmpty) return;
        final playerNotifier = ref.read(playerProvider.notifier);
        final shuffled = List<PlayHistoryEntry>.from(entries)
          ..shuffle(math.Random());
        final catalog = ref.read(libraryProvider).catalog;
        final idToTrack = {for (final t in catalog) t.id: t};
        final tracks = shuffled
            .map((e) => _trackFromHistoryEntry(e, idToTrack))
            .toList(growable: false);
        await playerNotifier.playTrack(tracks.first, contextTracks: tracks);
      },
      child: const Icon(Icons.shuffle_rounded, color: Colors.white),
    );
  }
}

// ─────────────────────────────────────────────
//  Stats sliver
// ─────────────────────────────────────────────
class _StatsSliver extends ConsumerWidget {
  const _StatsSliver({required this.range, required this.bottomPad});
  final _StatRange range;
  final double bottomPad;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_historyEntriesProvider);
    final catalog = ref.watch(libraryProvider.select((s) => s.catalog));
    final catalogById = {for (final t in catalog) t.id: t};
    final overlayNotifier = ref.read(overlayProvider.notifier);
    final playerNotifier = ref.read(playerProvider.notifier);

    return async.when(
      loading: () => const SliverFillRemaining(
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (_, _) => const SliverFillRemaining(
        child: Center(child: Text('Error loading stats')),
      ),
      data: (all) {
        final sinceMs = _statRangeMs(range);
        final entries =
            all.where((e) => e.playedAtMs >= sinceMs).toList();

        // Top artists
        final artistCount = <String, int>{};
        for (final e in entries) {
          artistCount[e.artist] =
              (artistCount[e.artist] ?? 0) + 1;
        }
        final topArtists = artistCount.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));

        // Top songs
        final songCount = <String, (int count, PlayHistoryEntry entry)>{};
        for (final e in entries) {
          songCount[e.trackId] = (
            (songCount[e.trackId]?.$1 ?? 0) + 1,
            e,
          );
        }
        final topSongs = songCount.values.toList()
          ..sort((a, b) => b.$1.compareTo(a.$1));

        final totalPlays = entries.length;
        final totalMins =
            entries.fold(0, (s, e) => s + e.listenedSec) ~/ 60;

        return SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              // ── Summary row ──
              Row(
                children: [
                  _StatCard(
                      label: 'Plays',
                      value: '$totalPlays'),
                  const SizedBox(width: 10),
                  _StatCard(
                      label: 'Minutes',
                      value: '$totalMins'),
                ],
              ),
              const SizedBox(height: 22),

              // ── Top Artists ──
              const Text('Top Artists',
                  style: TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              if (topArtists.isEmpty)
                const Text('No data yet',
                    style: TextStyle(
                        fontSize: 12, color: RiVibeColors.textSecondary))
              else
                SizedBox(
                  height: 90,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: math.min(8, topArtists.length),
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: 14),
                    itemBuilder: (_, i) {
                      final artist = topArtists[i];
                      return GestureDetector(
                        onTap: () => overlayNotifier.openArtistInfo(artist.key),
                        child: Column(
                          children: [
                            CircleAvatar(
                              radius: 30,
                              backgroundColor: const Color(0xFF7C3AED),
                              child: Text(
                                artist.key.isNotEmpty
                                    ? artist.key[0].toUpperCase()
                                    : '?',
                                style: const TextStyle(
                                    fontSize: 20,
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                            const SizedBox(height: 4),
                            SizedBox(
                              width: 60,
                              child: Text(
                                artist.key,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 10),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 22),

              // ── Top Songs ──
              const Text('Top Songs',
                  style: TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              if (topSongs.isEmpty)
                const Text('No data yet',
                    style: TextStyle(
                        fontSize: 12, color: RiVibeColors.textSecondary))
              else
                ...topSongs.take(5).map((s) {
                  final e = s.$2;
                  final track = _trackFromHistoryEntry(e, catalogById);
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => playerNotifier.playTrack(track),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: ArtworkImage(
                              src: e.artworkUrl,
                              youtubeVideoId: e.trackId.startsWith('yt-')
                                  ? e.trackId.substring(3)
                                  : null,
                              width: 44,
                              height: 44,
                              maxCacheDimension: 144,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(e.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600)),
                                Text(e.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: RiVibeColors.textSecondary)),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: RiVibeColors.accent.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text('${s.$1}×',
                                style: const TextStyle(
                                    fontSize: 11,
                                    color: RiVibeColors.accentBright,
                                    fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              const SizedBox(height: 22),
              const Text(
                'Top Moods & Genres',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              Builder(
                builder: (_) {
                  final moodCounts = <String, int>{};
                  for (final e in entries) {
                    final track = catalogById[e.trackId];
                    if (track == null) continue;
                    for (final m in track.moods) {
                      if (m == 'all' || m == 'for-you') continue;
                      moodCounts[m] = (moodCounts[m] ?? 0) + 1;
                    }
                    for (final g in track.genres) {
                      if (g == 'YouTube Music' || g == 'Music') continue;
                      moodCounts[g] = (moodCounts[g] ?? 0) + 1;
                    }
                  }
                  if (moodCounts.isEmpty) {
                    final weights = ref.read(libraryProvider).tasteProfile.moodWeights;
                    weights.forEach((k, v) {
                      if (k != 'all' && k != 'for-you' && v > 0) {
                        moodCounts[k] = v.round();
                      }
                    });
                  }
                  if (moodCounts.isEmpty) {
                    return const Text(
                      'No mood telemetry yet',
                      style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                    );
                  }
                  final sortedMoods = moodCounts.entries.toList()
                    ..sort((a, b) => b.value.compareTo(a.value));
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: sortedMoods.take(6).map((m) {
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF141824),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: RiVibeColors.borderSubtle),
                        ),
                        child: Text(
                          '${m.key} (${m.value})',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: RiVibeColors.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      );
                    }).toList(growable: false),
                  );
                },
              ),
            ]),
          ),
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF10131B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: RiVibeColors.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value,
                style: const TextStyle(
                    fontSize: 28, fontWeight: FontWeight.w800)),
            Text(label,
                style: const TextStyle(
                    fontSize: 11, color: RiVibeColors.textSecondary)),
          ],
        ),
      ),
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
              if (tracks.isNotEmpty) ...[
                FilledButton.icon(
                  onPressed: onPlayAll,
                  style: FilledButton.styleFrom(
                      backgroundColor: RiVibeColors.accent),
                  icon: const Icon(Icons.play_arrow_rounded, size: 17),
                  label: const Text('Play All',
                      style: TextStyle(fontSize: 12)),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: onQueueAll,
                  icon: const Icon(Icons.playlist_add_rounded, size: 17),
                  label: const Text('Queue All',
                      style: TextStyle(fontSize: 12)),
                ),
              ],
              const Spacer(),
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
            const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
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
