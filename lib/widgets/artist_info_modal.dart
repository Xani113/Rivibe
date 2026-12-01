import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/format_utils.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import '../services/music_apis.dart';
import '../state/app_providers.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import 'artwork_image.dart';
import 'track_row.dart';

class ArtistInfoModal extends ConsumerStatefulWidget {
  const ArtistInfoModal({super.key, required this.target});
  final ArtistInfoTarget target;

  @override
  ConsumerState<ArtistInfoModal> createState() => _ArtistInfoModalState();
}

class _ArtistInfoModalState extends ConsumerState<ArtistInfoModal> {
  final ScrollController _scrollController = ScrollController();
  late List<String> _artists;
  late String _selectedArtist;
  ArtistProfileInfo? _profile;
  bool _loading = false;
  bool _showAllTopSongs = false;
  int _fetchSeq = 0;

  @override
  void initState() {
    super.initState();
    _initArtists();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ArtistInfoModal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.target.artistQuery != widget.target.artistQuery) {
      _initArtists();
    }
  }

  void _initArtists() {
    _artists = splitArtistNames(widget.target.artistQuery);
    _selectedArtist = _artists.firstOrNull ?? widget.target.artistQuery;
    _loadProfile(_selectedArtist);
  }

  void _loadProfile(String name, {bool resetChipList = false}) {
    if (name.trim().isEmpty) return;
    final seq = ++_fetchSeq;
    setState(() {
      if (resetChipList) {
        _artists = splitArtistNames(name);
      }
      _selectedArtist = name;
      _profile = null;
      _loading = true;
      _showAllTopSongs = false;
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    final api = ref.read(musicApiServiceProvider);
    final catalog = ref.read(libraryProvider).catalog;
    unawaited(
      api.fetchArtistProfile(name, catalogFallback: catalog).then((info) {
        if (!mounted || seq != _fetchSeq) return;
        setState(() {
          _profile = info;
          _loading = false;
        });
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playerState = ref.watch(playerProvider);
    final libraryState = ref.watch(libraryProvider);
    final playerNotifier = ref.read(playerProvider.notifier);
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    final fallbackArt = widget.target.seedTrack?.artworkUrl ?? '';
    final asyncArtistImg = ref.watch(artistImageUrlProvider(_selectedArtist));
    final fetchedArtistImg = asyncArtistImg.valueOrNull ?? '';
    final profileArt = _profile?.artworkUrl ?? '';
    final heroArt = fetchedArtistImg.isNotEmpty
        ? fetchedArtistImg
        : profileArt.isNotEmpty
            ? profileArt
            : (_loading || asyncArtistImg.isLoading ? '' : fallbackArt);
    final topTracks = _profile?.topTracks ?? const <Track>[];
    final visibleTopTracks =
        _showAllTopSongs ? topTracks : topTracks.take(5).toList(growable: false);
    final albums = _profile?.albums ?? const <RemotePlaylistSummary>[];
    final singles = _profile?.singles ?? const <RemotePlaylistSummary>[];
    final artistPlaylists = _profile?.playlists ?? const <RemotePlaylistSummary>[];
    final relatedArtists = _profile?.relatedArtists ?? const <RelatedArtistSummary>[];

    return GestureDetector(
      onTap: overlayNotifier.closeArtistInfo,
      child: Material(
        color: Colors.black.withValues(alpha: 0.72),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: GestureDetector(
            onTap: () {},
            child: Container(
              width: double.infinity,
              height: MediaQuery.sizeOf(context).height * 0.86,
              constraints: const BoxConstraints(maxWidth: 560),
              decoration: BoxDecoration(
                color: const Color(0xFF0D1017),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.12))),
              ),
              padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                    child: Row(
                      children: [
                        const Icon(Icons.person_outline_rounded, size: 18, color: RiVibeColors.accentBright),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Know About Artist',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close artist info',
                          onPressed: overlayNotifier.closeArtistInfo,
                          icon: const Icon(Icons.close_rounded, color: RiVibeColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (_artists.length > 1)
                    SizedBox(
                      height: 46,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                        itemCount: _artists.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) {
                          final name = _artists[idx];
                          final selected = name == _selectedArtist;
                          return ChoiceChip(
                            label: Text(name, style: const TextStyle(fontSize: 12)),
                            selected: selected,
                            selectedColor: RiVibeColors.accent,
                            backgroundColor: RiVibeColors.bgElevated,
                            side: BorderSide(
                              color: selected ? RiVibeColors.accent : RiVibeColors.borderSubtle,
                            ),
                            onSelected: (_) => _loadProfile(name),
                          );
                        },
                      ),
                    ),
                  const Divider(height: 1, color: RiVibeColors.borderSubtle),
                  Expanded(
                    child: ListView(
                      controller: _scrollController,
                      padding: const EdgeInsets.all(20),
                      children: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFF121622),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: RiVibeColors.borderSubtle),
                          ),
                          child: Row(
                            children: [
                              ClipOval(
                                child: ArtworkImage(
                                  src: heroArt,
                                  width: 76,
                                  height: 76,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      (_profile?.monthlyAudience.isNotEmpty == true
                                              ? _profile!.monthlyAudience
                                              : (_profile?.subtitle ?? 'Artist'))
                                          .toUpperCase(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.0,
                                        color: RiVibeColors.accentBright,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _selectedArtist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                                    ),
                                    if (_profile != null && _profile!.genres.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 6),
                                        child: Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          children: _profile!.genres.take(3).map((g) {
                                            return Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                              decoration: BoxDecoration(
                                                color: Colors.white.withValues(alpha: 0.08),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(g, style: const TextStyle(fontSize: 10)),
                                            );
                                          }).toList(),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                'Top Songs (${topTracks.length})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: RiVibeColors.textPrimary,
                                ),
                              ),
                            ),
                            if (topTracks.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  FilledButton.icon(
                                    onPressed: () => playerNotifier.playTrack(
                                      topTracks.first,
                                      contextTracks: topTracks,
                                      appendSimilar: true,
                                    ),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: RiVibeColors.accent,
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    icon: const Icon(Icons.play_arrow_rounded, size: 15),
                                    label: const Text('Play', style: TextStyle(fontSize: 11.5)),
                                  ),
                                  const SizedBox(width: 6),
                                  OutlinedButton.icon(
                                    onPressed: () => playerNotifier.startTrackRadio(topTracks.first),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    icon: const Icon(Icons.radio_rounded, size: 14, color: RiVibeColors.accentBright),
                                    label: const Text('Radio', style: TextStyle(fontSize: 11.5)),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (_loading && topTracks.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: LinearProgressIndicator(minHeight: 2),
                          )
                        else if (topTracks.isEmpty && !_loading)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 20),
                            child: Center(
                              child: Text(
                                'No tracks found right now.',
                                style: TextStyle(fontSize: 12, color: RiVibeColors.textMuted),
                              ),
                            ),
                          )
                        else ...[
                          ...visibleTopTracks.asMap().entries.map(
                            (e) => TrackRow(
                              track: e.value,
                              index: e.key,
                              compact: true,
                              isActive: playerState.currentTrack?.id == e.value.id,
                              isPlaying: playerState.isPlaying,
                              isLiked: libraryState.tasteProfile.likedTrackIds.contains(e.value.id),
                              onPlay: () => playerNotifier.playTrack(
                                e.value,
                                contextTracks: topTracks,
                                appendSimilar: true,
                              ),
                              onAddToQueue: () => playerNotifier.addToQueue(e.value),
                              onToggleLike: () => libraryNotifier.toggleLike(e.value),
                              onOpenMenu: () => overlayNotifier.openTrackMenu(
                                TrackMenuTarget(track: e.value),
                              ),
                            ),
                          ),
                          if (topTracks.length > 5) ...[
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton(
                                key: const ValueKey('artist-songs-more-btn'),
                                onPressed: () =>
                                    setState(() => _showAllTopSongs = !_showAllTopSongs),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  side: const BorderSide(color: RiVibeColors.borderStrong),
                                  shape: const StadiumBorder(),
                                ),
                                child: Text(
                                  _showAllTopSongs ? 'Show less' : 'More',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: RiVibeColors.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                        if (albums.isNotEmpty) ...[
                          const SizedBox(height: 24),
                          _ArtistCollectionShelf(
                            key: const ValueKey('artist-albums-shelf'),
                            title: 'Albums',
                            items: albums,
                            onMore: (_profile?.albumsMoreBrowseId.isNotEmpty ?? false)
                                ? () => overlayNotifier.openCategory(
                                      ExploreCategory(
                                        id: 'alb-$_selectedArtist',
                                        title: 'Albums · $_selectedArtist',
                                        colorValue: 0xFF7C5CFF,
                                        browseId: _profile!.albumsMoreBrowseId,
                                        query: '$_selectedArtist albums',
                                      ),
                                    )
                                : null,
                            onTapItem: (item) => _openReleaseItem(
                              item,
                              topTracks,
                              playerNotifier,
                              overlayNotifier,
                            ),
                          ),
                        ],
                        if (singles.isNotEmpty) ...[
                          const SizedBox(height: 24),
                          _ArtistCollectionShelf(
                            key: const ValueKey('artist-singles-shelf'),
                            title: 'Singles & EPs',
                            items: singles,
                            onMore: (_profile?.singlesMoreBrowseId.isNotEmpty ?? false)
                                ? () => overlayNotifier.openCategory(
                                      ExploreCategory(
                                        id: 'sng-$_selectedArtist',
                                        title: 'Singles & EPs · $_selectedArtist',
                                        colorValue: 0xFF7C5CFF,
                                        browseId: _profile!.singlesMoreBrowseId,
                                        query: '$_selectedArtist singles',
                                      ),
                                    )
                                : null,
                            onTapItem: (item) => _openReleaseItem(
                              item,
                              topTracks,
                              playerNotifier,
                              overlayNotifier,
                            ),
                          ),
                        ],
                        if (artistPlaylists.isNotEmpty) ...[
                          const SizedBox(height: 24),
                          _ArtistCollectionShelf(
                            key: const ValueKey('artist-playlists-shelf'),
                            title: 'Playlists by $_selectedArtist',
                            items: artistPlaylists,
                            onMore: (_profile?.playlistsMoreBrowseId.isNotEmpty ?? false)
                                ? () => overlayNotifier.openCategory(
                                      ExploreCategory(
                                        id: 'pl-$_selectedArtist',
                                        title: 'Playlists by $_selectedArtist',
                                        colorValue: 0xFF7C5CFF,
                                        browseId: _profile!.playlistsMoreBrowseId,
                                        query: '$_selectedArtist playlist',
                                      ),
                                    )
                                : null,
                            onTapItem: (item) => _openReleaseItem(
                              item,
                              topTracks,
                              playerNotifier,
                              overlayNotifier,
                            ),
                          ),
                        ],
                        if (relatedArtists.isNotEmpty) ...[
                          const SizedBox(height: 24),
                          _RelatedArtistsShelf(
                            key: const ValueKey('artist-related-shelf'),
                            artists: relatedArtists,
                            onTapArtist: (rel) => _loadProfile(rel.name, resetChipList: true),
                          ),
                        ],
                        const SizedBox(height: 24),
                        const Text(
                          'ABOUT',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
                            color: RiVibeColors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Builder(
                          builder: (_) {
                            final cleanBio = MusicApiService.cleanArtistBio(_profile?.bio ?? '');
                            return Text(
                              cleanBio.isNotEmpty
                                  ? cleanBio
                                  : 'Discover top songs and similar tracks for $_selectedArtist.',
                              style: const TextStyle(
                                fontSize: 13,
                                height: 1.5,
                                color: Color(0xD6F4F5F7),
                              ),
                            );
                          },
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

  void _openReleaseItem(
    RemotePlaylistSummary item,
    List<Track> artistTopTracks,
    PlayerNotifier playerNotifier,
    OverlayNotifier overlayNotifier,
  ) {
    if (item.browseId.isNotEmpty || item.playlistId.isNotEmpty) {
      overlayNotifier.openRemotePlaylist(item);
      return;
    }
    if (item.youtubeVideoId.isNotEmpty) {
      final matched = artistTopTracks
          .where((t) => t.youtubeVideoId == item.youtubeVideoId)
          .firstOrNull;
      if (matched != null) {
        playerNotifier.playTrack(matched, contextTracks: artistTopTracks, appendSimilar: true);
        return;
      }
    }
    overlayNotifier.openRemotePlaylist(item);
  }
}

class _ArtistCollectionShelf extends StatelessWidget {
  const _ArtistCollectionShelf({
    super.key,
    required this.title,
    required this.items,
    required this.onTapItem,
    this.onMore,
  });

  final String title;
  final List<RemotePlaylistSummary> items;
  final void Function(RemotePlaylistSummary item) onTapItem;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: RiVibeColors.textPrimary,
                ),
              ),
            ),
            if (onMore != null || items.length > 4)
              OutlinedButton(
                onPressed: onMore ?? () => onTapItem(items.first),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  side: const BorderSide(color: RiVibeColors.borderStrong),
                  shape: const StadiumBorder(),
                ),
                child: const Text(
                  'More',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: RiVibeColors.textPrimary,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 184,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, idx) {
              final item = items[idx];
              return SizedBox(
                width: 126,
                child: InkWell(
                  onTap: () => onTapItem(item),
                  borderRadius: BorderRadius.circular(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ArtworkImage(
                        src: item.artworkUrl,
                        youtubeVideoId:
                            item.youtubeVideoId.isNotEmpty ? item.youtubeVideoId : null,
                        width: 126,
                        height: 126,
                        borderRadius: BorderRadius.circular(8),
                        maxCacheDimension: 320,
                      ),
                      const SizedBox(height: 7),
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: RiVibeColors.textPrimary,
                        ),
                      ),
                      if (item.subtitle.isNotEmpty || item.explicit)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Row(
                            children: [
                              if (item.explicit)
                                Container(
                                  margin: const EdgeInsets.only(right: 4),
                                  padding: const EdgeInsets.symmetric(horizontal: 3.5, vertical: 0.5),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.25),
                                    borderRadius: BorderRadius.circular(2.5),
                                  ),
                                  child: const Text(
                                    'E',
                                    style: TextStyle(
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0A0C12),
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: Text(
                                  item.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: RiVibeColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _RelatedArtistsShelf extends StatelessWidget {
  const _RelatedArtistsShelf({
    super.key,
    required this.artists,
    required this.onTapArtist,
  });

  final List<RelatedArtistSummary> artists;
  final void Function(RelatedArtistSummary artist) onTapArtist;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Fans might also like',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: RiVibeColors.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 144,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: artists.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (_, idx) {
              final rel = artists[idx];
              return _RelatedArtistCard(
                key: ValueKey('related-artist-${rel.name}'),
                artist: rel,
                onTap: () => onTapArtist(rel),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _RelatedArtistCard extends ConsumerWidget {
  const _RelatedArtistCard({
    super.key,
    required this.artist,
    required this.onTap,
  });

  final RelatedArtistSummary artist;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncImg = ref.watch(artistImageUrlProvider(artist.name));
    final fetchedUrl = asyncImg.valueOrNull ?? '';
    final isVerifiedYtmPortrait =
        artist.subtitle.toLowerCase().contains('monthly audience') &&
            artist.artworkUrl.contains('lh3.googleusercontent.com');
    final resolvedArt = fetchedUrl.isNotEmpty
        ? fetchedUrl
        : isVerifiedYtmPortrait
            ? artist.artworkUrl
            : (asyncImg.isLoading ? '' : artist.artworkUrl);

    return SizedBox(
      width: 102,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Column(
          children: [
            ClipOval(
              child: ArtworkImage(
                src: resolvedArt,
                width: 96,
                height: 96,
                keepPreviousImage: true,
                maxCacheDimension: 240,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              artist.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: RiVibeColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
