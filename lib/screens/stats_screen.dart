import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../core/format_utils.dart';
import '../core/theme.dart';
import '../engine/vibe_engine.dart';
import '../models/music_models.dart';
import '../services/history_storage.dart';
import '../state/app_providers.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../widgets/artwork_image.dart';
import '../widgets/shimmer_skeleton.dart';
import 'history_screen.dart';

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

String _describePeakHour(int hour) {
  final h12 = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour);
  final suffix = hour >= 12 ? 'PM' : 'AM';
  final phase = (hour >= 22 || hour < 5)
      ? 'Night Owl'
      : (hour < 12)
          ? 'Morning Focus'
          : (hour < 17)
              ? 'Afternoon Flow'
              : 'Evening Pulse';
  return '$h12 $suffix · $phase';
}

class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key});

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen> {
  _StatRange _statRange = _StatRange.w1;

  @override
  Widget build(BuildContext context) {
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
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _StatRange.values
                      .map(
                        (r) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(_statRangeLabel(r), style: const TextStyle(fontSize: 12)),
                            selected: _statRange == r,
                            onSelected: (_) => setState(() => _statRange = r),
                            selectedColor: RiVibeColors.accent,
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
              const SizedBox(height: 10),
            ]),
          ),
        ),
        _StatsSliver(range: _statRange, bottomPad: bottomPad),
      ],
      ),
    );
  }
}

class _StatsSliver extends ConsumerWidget {
  const _StatsSliver({required this.range, required this.bottomPad});

  final _StatRange range;
  final double bottomPad;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(historyEntriesProvider);
    final catalog = ref.watch(libraryProvider.select((s) => s.catalog));
    final catalogById = {for (final t in catalog) t.id: t};
    final overlayNotifier = ref.read(overlayProvider.notifier);
    final playerNotifier = ref.read(playerProvider.notifier);

    return async.when(
      loading: () => const SliverToBoxAdapter(
        child: ShimmerStatsSkeleton(),
      ),
      error: (_, _) => const SliverFillRemaining(
        child: Center(child: Text('Error loading stats')),
      ),
      data: (all) {
        final sinceMs = _statRangeMs(range);
        final entries = all.where((e) => e.playedAtMs >= sinceMs).toList();

        final artistStats = <String, ({int count, PlayHistoryEntry latestEntry})>{};
        for (final e in entries) {
          final parsedArtists = splitArtistNames(e.artist);
          final names = parsedArtists.isNotEmpty ? parsedArtists : [e.artist.trim()];
          for (final rawName in names) {
            final cleanName = rawName.trim();
            if (cleanName.isEmpty) continue;
            final prev = artistStats[cleanName];
            artistStats[cleanName] = (
              count: (prev?.count ?? 0) + 1,
              latestEntry: prev?.latestEntry ?? e,
            );
          }
        }
        final topArtists = artistStats.entries.toList()
          ..sort((a, b) => b.value.count.compareTo(a.value.count));

        final songCount = <String, (int count, PlayHistoryEntry entry)>{};
        for (final e in entries) {
          songCount[e.trackId] = (
            (songCount[e.trackId]?.$1 ?? 0) + 1,
            e,
          );
        }
        final topSongs = songCount.values.toList()..sort((a, b) => b.$1.compareTo(a.$1));

        final totalPlays = entries.length;
        final totalMins = entries.fold(0, (s, e) => s + e.listenedSec) ~/ 60;
        final hourCounts = <int, int>{};
        for (final e in entries) {
          final h = DateTime.fromMillisecondsSinceEpoch(e.playedAtMs).hour;
          hourCounts[h] = (hourCounts[h] ?? 0) + 1;
        }
        final peakHourEntry = hourCounts.entries.isEmpty
            ? null
            : (hourCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first;
        final peakHourLabel = peakHourEntry == null
            ? 'Warming up'
            : _describePeakHour(peakHourEntry.key);
        final loyaltyPct = totalPlays == 0
            ? 0
            : (((totalPlays - songCount.length) / totalPlays) * 100).round().clamp(0, 100);

        return SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Row(
                children: [
                  _StatCard(label: 'Plays', value: '$totalPlays'),
                  const SizedBox(width: 10),
                  _StatCard(label: 'Minutes', value: '$totalMins'),
                ],
              ),
              if (totalPlays == 0) ...[
                const SizedBox(height: 12),
                Center(
                  child: OutlinedButton.icon(
                    key: const ValueKey('stats-start-listening-btn'),
                    onPressed: () => overlayNotifier.selectTab(AppTab.home),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Start Listening'),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF121622),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: RiVibeColors.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.auto_graph_rounded,
                            size: 16, color: RiVibeColors.accentBright),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'Listening DNA',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            '$loyaltyPct% Loyalty',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: RiVibeColors.accentBright,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Peak vibe: $peakHourLabel • ${songCount.length} unique tracks',
                      style: const TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        key: const ValueKey('save-era-mix-btn'),
                        onPressed: () {
                          final lib = ref.read(libraryProvider);
                          final topHistoryTracks = topSongs
                              .take(12)
                              .map((s) => trackFromHistoryEntry(s.$2, catalogById))
                              .toList();
                          final seedIds = topHistoryTracks.map((t) => t.id).toSet();
                          final rankedExtras = rankRecommendations(
                            lib.catalog,
                            lib.tasteProfile,
                            excludeIds: seedIds,
                            limit: math.max(10, 25 - topHistoryTracks.length),
                          ).map((r) => r.track);
                          final mix = <Track>[...topHistoryTracks, ...rankedExtras].take(25).toList();
                          if (mix.isEmpty) return;
                          final label = _statRangeLabel(range);
                          ref.read(libraryProvider.notifier).createPlaylistWithTracks(
                                'Current Era Mix ($label)',
                                mix,
                                description: 'Generated from your Listening DNA ($peakHourLabel)',
                              );
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Saved "Current Era Mix ($label)" (${mix.length} songs) to Library',
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.playlist_add_rounded,
                            size: 16, color: RiVibeColors.accentBright),
                        label: const Text(
                          'Save My Current Era Mix',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const Text(
                'Top Artists',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              if (topArtists.isEmpty)
                const Text(
                  'No data yet',
                  style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                )
              else
                SizedBox(
                  height: 98,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: math.min(8, topArtists.length),
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (_, i) {
                      final artist = topArtists[i];
                      return _TopArtistAvatarTile(
                        artistName: artist.key,
                        fallbackEntry: artist.value.latestEntry,
                        onTap: () => overlayNotifier.openArtistInfo(artist.key),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 22),
              const Text(
                'Top Songs',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              if (topSongs.isEmpty)
                const Text(
                  'No data yet',
                  style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                )
              else
                ...topSongs.take(5).map((s) {
                  final e = s.$2;
                  final track = trackFromHistoryEntry(e, catalogById);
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
                                Text(
                                  e.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  e.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: RiVibeColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: RiVibeColors.accent.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              '${s.$1}×',
                              style: const TextStyle(
                                fontSize: 11,
                                color: RiVibeColors.accentBright,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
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

class _TopArtistAvatarTile extends ConsumerWidget {
  const _TopArtistAvatarTile({
    required this.artistName,
    required this.fallbackEntry,
    required this.onTap,
  });

  final String artistName;
  final PlayHistoryEntry fallbackEntry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncImg = ref.watch(artistImageUrlProvider(artistName));
    final fetchedUrl = asyncImg.valueOrNull ?? '';
    final effectiveSrc = fetchedUrl.isNotEmpty
        ? fetchedUrl
        : (asyncImg.isLoading ? '' : fallbackEntry.artworkUrl);
    final ytId = effectiveSrc.isEmpty && !asyncImg.isLoading && fallbackEntry.trackId.startsWith('yt-')
        ? fallbackEntry.trackId.substring(3)
        : null;

    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF161B26),
              border: Border.all(color: RiVibeColors.borderSubtle),
            ),
            child: ClipOval(
              child: ArtworkImage(
                src: effectiveSrc,
                youtubeVideoId: ytId,
                width: 60,
                height: 60,
                borderRadius: BorderRadius.circular(999),
                keepPreviousImage: true,
                maxCacheDimension: 180,
              ),
            ),
          ),
          const SizedBox(height: 5),
          SizedBox(
            width: 68,
            child: Text(
              artistName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 10.5),
            ),
          ),
        ],
      ),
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
            Text(value, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
            Text(label, style: const TextStyle(fontSize: 11, color: RiVibeColors.textSecondary)),
          ],
        ),
      ),
    );
  }
}
