import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../models/music_models.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../widgets/artwork_image.dart';
import '../widgets/onboarding_card.dart';
import '../widgets/shimmer_skeleton.dart';
import '../widgets/spotlight_hero.dart';
import '../widgets/track_row.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final PageController _multiPageController = PageController(
    viewportFraction: 0.92,
  );
  final PageController _singlePageController = PageController(
    viewportFraction: 1.0,
  );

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
          homeShelves: s.homeShelves,
          isLoadingHomeShelves: s.isLoadingHomeShelves,
          likedIds: s.tasteProfile.likedTrackIds,
        ),
      ),
    );
    final playerSlice = ref.watch(
      playerProvider.select(
        (s) => (currentTrackId: s.currentTrack?.id, isPlaying: s.isPlaying),
      ),
    );
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final playerNotifier = ref.read(playerProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    final tracks = libSlice.homeTracks;
    final quickPicks = tracks.take(8).toList(growable: false);
    // Spotlight uses songs beyond Quick Picks when there are enough of them.
    final hasExtra = tracks.length > 8;
    final spotlight = tracks.skip(hasExtra ? 8 : 0).take(5).toList(growable: false);
    final moreTracks = tracks.skip(13).take(12).toList(growable: false);
    final seenRecent = <String>{};
    final recentStrip = libSlice.recentTracks
        .where((t) => seenRecent.add('${t.title}|${t.artist}'.toLowerCase()))
        .take(8)
        .toList(growable: false);
    final likedIds = libSlice.likedIds;
    final pageCount = (quickPicks.length / 4).ceil();

    return RefreshIndicator(
      color: RiVibeColors.accentBright,
      backgroundColor: RiVibeColors.bgElevated,
      onRefresh: () => libraryNotifier.loadDiscovery(
        libSlice.activeMood,
        forceRefresh: true,
      ),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        scrollCacheExtent: const ScrollCacheExtent.pixels(320),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              // First-run non-blocking welcome card
              const OnboardingCard(),

              if (spotlight.isNotEmpty) ...[
                SpotlightHero(
                  tracks: spotlight,
                  currentTrackId: playerSlice.currentTrackId,
                  isPlaying: playerSlice.isPlaying,
                  onPlay: (track) {
                    if (playerSlice.currentTrackId == track.id) {
                      playerNotifier.togglePlay();
                    } else {
                      playerNotifier.playTrack(
                        track,
                        contextTracks: tracks,
                        appendSimilar: true,
                      );
                    }
                  },
                  onAddToQueue: playerNotifier.addToQueue,
                  onOpenMenu: (track) => overlayNotifier.openTrackMenu(
                    TrackMenuTarget(track: track),
                  ),
                ),
                const SizedBox(height: 26),
              ],

              // Quick Picks Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Semantics(
                    header: true,
                    child: const Text('Quick Picks', style: _sectionTitle),
                  ),
                  if (quickPicks.isNotEmpty)
                    OutlinedButton(
                      onPressed: () => playerNotifier.playTrack(
                        quickPicks.first,
                        contextTracks: tracks,
                        appendSimilar: true,
                      ),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: RiVibeColors.bgElevated,
                        side: BorderSide.none,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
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
                const ShimmerTrackList(
                  itemCount: 4,
                  semanticLabel: 'Loading quick picks',
                )
              else if (quickPicks.isNotEmpty)
                SizedBox(
                  height: math.min(4, quickPicks.length) * 74.0,
                  child: PageView.builder(
                    controller: pageCount > 1
                        ? _multiPageController
                        : _singlePageController,
                    padEnds: false,
                    itemCount: pageCount,
                    itemBuilder: (_, pageIdx) {
                      final slice = quickPicks
                          .skip(pageIdx * 4)
                          .take(4)
                          .toList(growable: false);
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
                                  minimal: true,
                                  isActive:
                                      playerSlice.currentTrackId ==
                                      entry.value.id,
                                  isPlaying: playerSlice.isPlaying,
                                  isLiked: likedIds.contains(entry.value.id),
                                  onPlay: () => playerNotifier.playTrack(
                                    entry.value,
                                    contextTracks: tracks,
                                    appendSimilar: true,
                                  ),
                                  onAddToQueue: () =>
                                      playerNotifier.addToQueue(entry.value),
                                  onToggleLike: () =>
                                      libraryNotifier.toggleLike(entry.value),
                                  onOpenMenu: () =>
                                      overlayNotifier.openTrackMenu(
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
                const SizedBox(height: 28),
                Semantics(
                  header: true,
                  child: const Text('Keep Listening', style: _sectionTitle),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 204,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: recentStrip.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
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
                        onOpenMenu: () => overlayNotifier.openTrackMenu(
                          TrackMenuTarget(track: track),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ]),
          ),
        ),
        for (final shelf in libSlice.homeShelves)
          if (shelf.items.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.only(top: 28),
              sliver: SliverToBoxAdapter(
                child: _HomeShelfSection(
                  shelf: shelf,
                  onOpenArtist: (artist) =>
                      overlayNotifier.openArtistInfo(artist),
                  onOpenPlaylist: (item) {
                    if (item.isPlayableTrack &&
                        item.playlistId.isEmpty &&
                        item.browseId.isEmpty) {
                      final track = Track(
                        id: 'yt-${item.youtubeVideoId}',
                        title: item.title,
                        artist: item.subtitle.isNotEmpty
                            ? item.subtitle
                            : shelf.title,
                        album: shelf.title,
                        artworkUrl: item.artworkUrl,
                        youtubeVideoId: item.youtubeVideoId,
                        streamType: StreamType.youtube,
                        durationSec: 210,
                        genres: const ['YouTube Music'],
                        moods: const ['for-you'],
                        source: MusicProviderId.youtube,
                      );
                      playerNotifier.playTrack(
                        track,
                        contextTracks: [track],
                        appendSimilar: true,
                      );
                    } else {
                      overlayNotifier.openRemotePlaylist(item);
                    }
                  },
                ),
              ),
            ),
        if (libSlice.homeShelves.isEmpty && libSlice.isLoadingHomeShelves)
          const SliverToBoxAdapter(
            child: ShimmerShelfStrip(itemCount: 3),
          ),
        if (moreTracks.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 28, 16, 12),
            sliver: SliverToBoxAdapter(
              child: Semantics(
                header: true,
                child: const Text('More to Explore', style: _sectionTitle),
              ),
            ),
          ),
        if (moreTracks.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 190),
            sliver: SliverGrid.builder(
              itemCount: moreTracks.length,
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 200,
                mainAxisSpacing: 16,
                crossAxisSpacing: 14,
                childAspectRatio: 0.76,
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
                  onOpenMenu: () => overlayNotifier.openTrackMenu(
                    TrackMenuTarget(track: track),
                  ),
                );
              },
            ),
          )
        else
          const SliverToBoxAdapter(child: SizedBox(height: 190)),
      ],
      ),
    );
  }
}

const TextStyle _sectionTitle = TextStyle(
  fontSize: 21,
  fontWeight: FontWeight.w800,
  letterSpacing: -0.4,
);

class _HomeShelfSection extends StatelessWidget {
  const _HomeShelfSection({
    required this.shelf,
    required this.onOpenArtist,
    required this.onOpenPlaylist,
  });

  final HomeShelf shelf;
  final ValueChanged<String> onOpenArtist;
  final ValueChanged<RemotePlaylistSummary> onOpenPlaylist;

  @override
  Widget build(BuildContext context) {
    final isArtistShelf = shelf.kind == HomeShelfKind.similarToArtist;
    final artistName = shelf.title
        .replaceFirst(RegExp(r'^Similar to\s+', caseSensitive: false), '')
        .trim();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isArtistShelf)
            Semantics(
              button: true,
              label: 'Open artist $artistName',
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: artistName.isEmpty
                    ? null
                    : () => onOpenArtist(artistName),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      ArtworkImage(
                        src: shelf.headerArtworkUrl,
                        width: 40,
                        height: 40,
                        borderRadius: BorderRadius.circular(20),
                        maxCacheDimension: 120,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              shelf.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (shelf.strapline.isNotEmpty)
                              Text(
                                shelf.strapline.toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 9,
                                  letterSpacing: 1.2,
                                  fontWeight: FontWeight.w700,
                                  color: RiVibeColors.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.arrow_forward_rounded,
                        color: RiVibeColors.textMuted,
                        size: 19,
                      ),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            if (shelf.strapline.isNotEmpty) ...[
              Text(
                shelf.strapline.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 9,
                  letterSpacing: 1.3,
                  fontWeight: FontWeight.w700,
                  color: RiVibeColors.accentBright,
                ),
              ),
              const SizedBox(height: 3),
            ],
            Semantics(
              header: true,
              child: Text(
                shelf.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _sectionTitle,
              ),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            height: 204,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: shelf.items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) => _HomeShelfCard(
                summary: shelf.items[index],
                showPlayBadge: shelf.kind == HomeShelfKind.newReleases,
                onTap: () => onOpenPlaylist(shelf.items[index]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeShelfCard extends StatelessWidget {
  const _HomeShelfCard({
    required this.summary,
    required this.showPlayBadge,
    required this.onTap,
  });

  final RemotePlaylistSummary summary;
  final bool showPlayBadge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final collages = summary.collageArtworks;

    return SizedBox(
      width: 144,
      child: Semantics(
        button: true,
        label:
            '${summary.title}${summary.subtitle.isEmpty ? '' : ', ${summary.subtitle}'}',
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (collages.length >= 2)
                          GridView.count(
                            physics: const NeverScrollableScrollPhysics(),
                            padding: EdgeInsets.zero,
                            crossAxisCount: 2,
                            mainAxisSpacing: 2,
                            crossAxisSpacing: 2,
                            children: List.generate(4, (index) {
                              final image = collages[index % collages.length];
                              return ArtworkImage(
                                src: image,
                                maxCacheDimension: 140,
                              );
                            }),
                          )
                        else
                          ArtworkImage(
                            src: summary.artworkUrl,
                            youtubeVideoId: summary.youtubeVideoId.isNotEmpty
                                ? summary.youtubeVideoId
                                : null,
                            maxCacheDimension: 360,
                          ),
                        if (showPlayBadge)
                          Positioned(
                            right: 6,
                            bottom: 6,
                            child: Container(
                              width: 26,
                              height: 26,
                              decoration: const BoxDecoration(
                                color: RiVibeColors.accent,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.play_arrow_rounded,
                                color: Colors.white,
                                size: 17,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  summary.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (summary.subtitle.isNotEmpty)
                  Text(
                    summary.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: RiVibeColors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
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
    required this.onOpenMenu,
    this.width,
  });

  final Track track;
  final bool isActive;
  final bool isPlaying;
  final VoidCallback onPlay;
  final VoidCallback onAddToQueue;
  final VoidCallback onOpenMenu;
  final double? width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Semantics(
        button: true,
        label: '${track.title} by ${track.artist}',
        customSemanticsActions: {
          CustomSemanticsAction(label: 'Add ${track.title} to queue'): onAddToQueue,
          CustomSemanticsAction(label: 'More options for ${track.title}'): onOpenMenu,
        },
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onPlay,
          onLongPress: onOpenMenu,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ArtworkImage(
                      src: track.artworkUrl,
                      youtubeVideoId: track.youtubeVideoId,
                      borderRadius: BorderRadius.circular(18),
                      maxCacheDimension: 360,
                    ),
                    if (isActive)
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: const BoxDecoration(
                            color: RiVibeColors.accent,
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: isPlaying
                              ? const EqualizerBars(color: Colors.white, height: 12)
                              : const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 18,
                                  color: Colors.white,
                                ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isActive ? RiVibeColors.accentBright : RiVibeColors.textPrimary,
                ),
              ),
              Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: RiVibeColors.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
