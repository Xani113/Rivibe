import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import '../services/history_storage.dart';
import '../state/app_providers.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../widgets/artwork_image.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/shimmer_skeleton.dart';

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

Track trackFromHistoryEntry(PlayHistoryEntry e, Map<String, Track> catalogById) {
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

List<PlayHistoryEntry> applyHistoryFilters(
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

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  late final TextEditingController _historySearchCtrl;

  @override
  void initState() {
    super.initState();
    _historySearchCtrl = TextEditingController(text: ref.read(historyQueryProvider));
  }

  @override
  void dispose() {
    _historySearchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final localOnlyHistory = ref.watch(historyLocalOnlyProvider);
    final historyQuery = ref.watch(historyQueryProvider);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPad = 126.0 + keyboardInset;

    return RefreshIndicator(
      color: RiVibeColors.accentBright,
      backgroundColor: RiVibeColors.bgElevated,
      onRefresh: () async {
        ref.read(historyRevisionProvider.notifier).bump();
        await ref.read(historyEntriesProvider.future);
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        scrollCacheExtent: const ScrollCacheExtent.pixels(300),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Row(
                children: [
                  FilterChip(
                    avatar: Icon(
                      localOnlyHistory ? Icons.check_rounded : Icons.phone_android_rounded,
                      size: 14,
                      color: localOnlyHistory ? Colors.white : RiVibeColors.textSecondary,
                    ),
                    label: const Text('Local', style: TextStyle(fontSize: 12)),
                    selected: localOnlyHistory,
                    onSelected: (v) =>
                        ref.read(historyLocalOnlyProvider.notifier).setLocalOnly(v),
                    selectedColor: RiVibeColors.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 36,
                      child: TextField(
                        controller: _historySearchCtrl,
                        onChanged: (v) =>
                            ref.read(historyQueryProvider.notifier).setQuery(v),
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
                          suffixIcon: historyQuery.isEmpty
                              ? null
                              : IconButton(
                                  padding: EdgeInsets.zero,
                                  icon: const Icon(Icons.close_rounded, size: 15),
                                  onPressed: () {
                                    _historySearchCtrl.clear();
                                    ref.read(historyQueryProvider.notifier).setQuery('');
                                  },
                                ),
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
                  ),
                  IconButton(
                    tooltip: 'Clear history',
                    onPressed: () async {
                      final confirmed = await showDeleteConfirmDialog(
                        context,
                        title: 'Clear listening history?',
                        message: 'This will remove all listening history entries from this device.',
                        confirmLabel: 'Clear All',
                      );
                      if (!confirmed) return;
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
            ]),
          ),
        ),
        _HistorySliver(
          localOnly: localOnlyHistory,
          query: historyQuery,
          bottomPad: bottomPad,
        ),
      ],
      ),
    );
  }
}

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
    final async = ref.watch(historyEntriesProvider);
    final catalog = ref.watch(libraryProvider.select((s) => s.catalog));
    final catalogById = {for (final t in catalog) t.id: t};
    final playerNotifier = ref.read(playerProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    return async.when(
      loading: () => const SliverToBoxAdapter(
        child: ShimmerTrackList(
          itemCount: 8,
          padding: EdgeInsets.fromLTRB(6, 8, 6, 24),
          semanticLabel: 'Loading listening history',
        ),
      ),
      error: (_, _) => const SliverFillRemaining(
        child: Center(
          child: Text('Error loading history', style: TextStyle(color: RiVibeColors.textSecondary)),
        ),
      ),
      data: (rawEntries) {
        final historyLimit = ref.watch(historyLimitProvider);
        final entries = applyHistoryFilters(
          rawEntries,
          localOnly: localOnly,
          query: query,
        );
        if (entries.isEmpty) {
          final isFiltering = rawEntries.isNotEmpty;
          return SliverFillRemaining(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isFiltering ? Icons.filter_list_off_rounded : Icons.history_rounded,
                      size: 36,
                      color: RiVibeColors.textMuted,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      isFiltering
                          ? 'No history entries match this filter.'
                          : 'Your listening history will appear here.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13, color: RiVibeColors.textSecondary),
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      key: ValueKey(isFiltering ? 'history-clear-filter-btn' : 'history-discover-btn'),
                      onPressed: () {
                        if (isFiltering) {
                          ref.read(historyLocalOnlyProvider.notifier).setLocalOnly(false);
                          ref.read(historyQueryProvider.notifier).setQuery('');
                        } else {
                          overlayNotifier.selectTab(AppTab.home);
                        }
                      },
                      icon: Icon(
                        isFiltering ? Icons.close_rounded : Icons.explore_outlined,
                        size: 16,
                      ),
                      label: Text(isFiltering ? 'Clear filters' : 'Discover Music'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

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

        final items = <Object>[];
        for (final sec in sections) {
          items.add(sec.label);
          items.addAll(sec.items);
        }

        final allTracks = entries
            .map((e) => trackFromHistoryEntry(e, catalogById))
            .toList(growable: false);

        final hasMorePages = rawEntries.length >= historyLimit && historyLimit < 2000;
        return SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
          sliver: SliverList.builder(
            itemCount: items.length + (hasMorePages ? 1 : 0),
            itemBuilder: (ctx, idx) {
              if (idx >= items.length) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Center(
                    child: OutlinedButton.icon(
                      key: const ValueKey('history-load-more-btn'),
                      onPressed: () => ref.read(historyLimitProvider.notifier).loadMore(),
                      icon: const Icon(Icons.expand_more_rounded, size: 18),
                      label: const Text('Load more history'),
                    ),
                  ),
                );
              }
              final item = items[idx];
              if (item is String) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(0, 18, 0, 8),
                  child: Text(
                    item,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                );
              }
              final e = item as PlayHistoryEntry;
              final track = trackFromHistoryEntry(e, catalogById);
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
                  final confirmed = await showDeleteConfirmDialog(
                    ctx,
                    title: 'Remove from history?',
                    message: 'Remove "${e.title}" from your listening history?',
                    confirmLabel: 'Remove',
                  );
                  if (!confirmed) return;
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
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    entry.durationSec > 0
                        ? '${entry.artist} • ${_fmtDur(entry.durationSec)}'
                        : entry.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Remove from history',
              icon: const Icon(Icons.close_rounded, size: 17, color: RiVibeColors.textMuted),
              onPressed: onDelete,
            ),
            IconButton(
              tooltip: 'Track options',
              icon: const Icon(Icons.more_vert_rounded, size: 18, color: RiVibeColors.textSecondary),
              onPressed: onMenu,
            ),
          ],
        ),
      ),
    );
  }
}
