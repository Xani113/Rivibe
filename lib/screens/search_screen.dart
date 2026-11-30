import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/format_utils.dart';
import '../core/theme.dart';
import '../models/music_models.dart' hide RepeatMode;
import '../services/music_apis.dart';
import '../state/app_providers.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../widgets/artwork_image.dart';
import '../widgets/track_row.dart';

enum _SearchResultFilter { all, songs, artists }

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, required this.focusNode});
  final FocusNode focusNode;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  late final TextEditingController _controller = TextEditingController(
    text: ref.read(libraryProvider).searchQuery,
  );
  _SearchResultFilter _filter = _SearchResultFilter.all;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _applyQuery(String value) {
    _controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    ref.read(libraryProvider.notifier).setSearchQuery(value);
  }

  @override
  Widget build(BuildContext context) {
    final libSlice = ref.watch(
      libraryProvider.select(
        (s) => (
          searchQuery: s.searchQuery,
          searchResults: s.searchResults,
          isSearching: s.isSearching,
          matchedArtistProfile: s.matchedArtistProfile,
          isLoadingArtistProfile: s.isLoadingArtistProfile,
          recentSearches: s.recentSearches,
          exploreCategories: s.exploreCategories,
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
    final query = libSlice.searchQuery;
    final hasQuery = query.trim().isNotEmpty;
    final results = libSlice.searchResults;
    final artistProfile = libSlice.matchedArtistProfile;
    final displayTracks = _mergeArtistAndSearchTracks(
      query,
      artistProfile,
      results,
      sortByPopularity: _filter == _SearchResultFilter.songs,
    );
    final artistMatches = hasQuery
        ? MusicApiService.rankArtistsByPopularity(
            query: query,
            tracks: displayTracks,
            matchedProfile: artistProfile,
          )
        : const <SearchArtistMatch>[];
    final likedIds = libSlice.likedIds;

    return CustomScrollView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(300),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              TextField(
                controller: _controller,
                focusNode: widget.focusNode,
                autofocus: false,
                textInputAction: TextInputAction.search,
                onChanged: libraryNotifier.setSearchQuery,
                onSubmitted: libraryNotifier.addRecentSearch,
                style: const TextStyle(fontSize: 14, color: RiVibeColors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Search songs, artists, albums...',
                  hintStyle: const TextStyle(color: RiVibeColors.textMuted),
                  filled: true,
                  fillColor: const Color(0xFF10131B),
                  prefixIcon: const Icon(Icons.search_rounded, size: 20, color: RiVibeColors.textMuted),
                  suffixIcon: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _controller,
                    builder: (_, val, _) {
                      if (val.text.trim().isEmpty) return const SizedBox.shrink();
                      return IconButton(
                        tooltip: 'Clear search',
                        onPressed: () => _applyQuery(''),
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: RiVibeColors.textSecondary,
                        ),
                      );
                    },
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: RiVibeColors.borderSubtle),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: RiVibeColors.accentBright),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              if (hasQuery) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('All', style: TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      selected: _filter == _SearchResultFilter.all,
                      selectedColor: RiVibeColors.accent,
                      onSelected: (_) => setState(() => _filter = _SearchResultFilter.all),
                    ),
                    ChoiceChip(
                      label: const Text('Songs', style: TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      selected: _filter == _SearchResultFilter.songs,
                      selectedColor: RiVibeColors.accent,
                      onSelected: (_) => setState(() => _filter = _SearchResultFilter.songs),
                    ),
                    ChoiceChip(
                      label: const Text('Artists', style: TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      selected: _filter == _SearchResultFilter.artists,
                      selectedColor: RiVibeColors.accent,
                      onSelected: (_) => setState(() => _filter = _SearchResultFilter.artists),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(left: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.trending_up_rounded,
                            size: 14,
                            color: RiVibeColors.accentBright,
                          ),
                          SizedBox(width: 4),
                          Text(
                            'By popularity',
                            style: TextStyle(
                              fontSize: 11,
                              color: RiVibeColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_filter == _SearchResultFilter.all &&
                    libSlice.isLoadingArtistProfile &&
                    artistProfile == null) ...[
                  Row(
                    children: [
                      const Icon(
                        Icons.person_search_rounded,
                        size: 16,
                        color: RiVibeColors.accentBright,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Looking up artist profile...',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: RiVibeColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const LinearProgressIndicator(minHeight: 2),
                  const SizedBox(height: 14),
                ] else if (_filter == _SearchResultFilter.all && artistProfile != null) ...[
                  _ArtistSearchProfileCard(
                    key: const ValueKey('search-artist-card'),
                    profile: artistProfile,
                    onPlayArtist: artistProfile.topTracks.isNotEmpty
                        ? () {
                            libraryNotifier.addRecentSearch(query);
                            playerNotifier.playTrack(
                              artistProfile.topTracks.first,
                              contextTracks: artistProfile.topTracks,
                              appendSimilar: true,
                            );
                          }
                        : null,
                    onOpenProfile: () {
                      libraryNotifier.addRecentSearch(query);
                      overlayNotifier.openArtistInfo(
                        artistProfile.name,
                        artistProfile.topTracks.isNotEmpty
                            ? artistProfile.topTracks.first
                            : (displayTracks.isNotEmpty ? displayTracks.first : null),
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                ],
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        _filter == _SearchResultFilter.artists
                            ? 'Artists sorted by popularity'
                            : (_filter == _SearchResultFilter.songs
                                ? 'Songs sorted by popularity'
                                : (artistProfile != null
                                    ? 'Songs by ${artistProfile.name}'
                                    : 'Results for "${query.trim()}"')),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      (libSlice.isSearching || libSlice.isLoadingArtistProfile) &&
                              displayTracks.isEmpty
                          ? 'Searching...'
                          : (_filter == _SearchResultFilter.artists
                              ? '${artistMatches.length} artists'
                              : '${displayTracks.length} tracks'),
                      style: const TextStyle(fontSize: 12, color: RiVibeColors.textMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if ((libSlice.isSearching || libSlice.isLoadingArtistProfile) &&
                    displayTracks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: LinearProgressIndicator(minHeight: 2),
                  )
                else if (_filter == _SearchResultFilter.artists && artistMatches.isEmpty ||
                    _filter != _SearchResultFilter.artists &&
                        displayTracks.isEmpty &&
                        artistProfile == null)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 20),
                    decoration: BoxDecoration(
                      color: RiVibeColors.bgSurface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: RiVibeColors.borderSubtle),
                    ),
                    child: const Column(
                      children: [
                        Text('No matching tracks found.', style: TextStyle(fontWeight: FontWeight.w600)),
                        SizedBox(height: 4),
                        Text(
                          'Try another song title or artist name.',
                          style: TextStyle(fontSize: 12, color: RiVibeColors.textMuted),
                        ),
                      ],
                    ),
                  ),
              ] else ...[
                if (libSlice.recentSearches.isNotEmpty) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'RECENT SEARCHES',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: RiVibeColors.textMuted,
                        ),
                      ),
                      TextButton(
                        onPressed: libraryNotifier.clearRecentSearches,
                        child: const Text('Clear', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: libSlice.recentSearches
                        .map(
                          (term) => ActionChip(
                            label: Text(term, style: const TextStyle(fontSize: 12)),
                            backgroundColor: const Color(0xFF121620),
                            side: const BorderSide(color: RiVibeColors.borderSubtle),
                            onPressed: () => _applyQuery(term),
                          ),
                        )
                        .toList(growable: false),
                  ),
                  const SizedBox(height: 20),
                ],
                const Text(
                  'BROWSE BY VIBE & GENRE',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                    color: RiVibeColors.textMuted,
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ]),
          ),
        ),
        if (hasQuery && _filter == _SearchResultFilter.artists && artistMatches.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
            sliver: SliverList.builder(
              itemCount: artistMatches.length,
              itemBuilder: (_, idx) {
                final match = artistMatches[idx];
                return _PopularArtistResultRow(
                  key: ValueKey('artist-pop-${match.name}'),
                  artist: match,
                  onPlay: match.tracks.isNotEmpty
                      ? () {
                          libraryNotifier.addRecentSearch(query);
                          playerNotifier.playTrack(
                            match.tracks.first,
                            contextTracks: match.tracks,
                            appendSimilar: true,
                          );
                        }
                      : null,
                  onOpenProfile: () {
                    libraryNotifier.addRecentSearch(query);
                    overlayNotifier.openArtistInfo(
                      match.name,
                      match.tracks.isNotEmpty ? match.tracks.first : null,
                    );
                  },
                );
              },
            ),
          )
        else if (hasQuery && _filter != _SearchResultFilter.artists && displayTracks.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
            sliver: SliverList.builder(
              itemCount: displayTracks.length,
              itemBuilder: (_, idx) {
                final track = displayTracks[idx];
                return TrackRow(
                  key: ValueKey('sr-${track.id}'),
                  track: track,
                  index: idx,
                  isActive: playerSlice.currentTrackId == track.id,
                  isPlaying: playerSlice.isPlaying,
                  isLiked: likedIds.contains(track.id),
                  onPlay: () {
                    libraryNotifier.addRecentSearch(query);
                    playerNotifier.playTrack(
                      track,
                      contextTracks: displayTracks,
                      appendSimilar: true,
                    );
                  },
                  onAddToQueue: () {
                    libraryNotifier.addRecentSearch(query);
                    playerNotifier.addToQueue(track);
                  },
                  onToggleLike: () => libraryNotifier.toggleLike(track),
                  onOpenMenu: () => overlayNotifier.openTrackMenu(
                    TrackMenuTarget(track: track),
                  ),
                );
              },
            ),
          )
        else if (!hasQuery)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
            sliver: SliverGrid.builder(
              itemCount: (libSlice.exploreCategories.isNotEmpty
                      ? libSlice.exploreCategories
                      : MusicApiService.defaultExploreCategories)
                  .length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.82,
              ),
              itemBuilder: (_, idx) {
                final cats = libSlice.exploreCategories.isNotEmpty
                    ? libSlice.exploreCategories
                    : MusicApiService.defaultExploreCategories;
                final cat = cats[idx];
                return _VibeCategoryCard(
                  key: ValueKey('vibe-${cat.id}'),
                  category: cat,
                  onTap: () => overlayNotifier.openCategory(cat),
                );
              },
            ),
          )
        else
          SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
      ],
    );
  }

  static List<Track> _mergeArtistAndSearchTracks(
    String query,
    ArtistProfileInfo? artistProfile,
    List<Track> searchResults, {
    bool sortByPopularity = false,
  }) {
    final merged = <Track>[];
    final seenIds = <String>{};
    final seenKeys = <String>{};

    void addTrack(Track track) {
      final normKey = '${normalizeText(track.title)}::${normalizeText(track.artist)}';
      if (seenIds.add(track.id) && seenKeys.add(normKey)) {
        merged.add(track);
      }
    }

    if (artistProfile != null && artistProfile.topTracks.isNotEmpty) {
      for (final track in artistProfile.topTracks) {
        addTrack(track);
      }
    }
    for (final track in searchResults) {
      addTrack(track);
    }
    if (merged.length <= 1 || query.trim().isEmpty) return merged;
    return MusicApiService.rankSearchTracks(
      query,
      merged,
      sortByPopularity: sortByPopularity,
    );
  }
}

class _PopularArtistResultRow extends ConsumerWidget {
  const _PopularArtistResultRow({
    super.key,
    required this.artist,
    required this.onPlay,
    required this.onOpenProfile,
  });

  final SearchArtistMatch artist;
  final VoidCallback? onPlay;
  final VoidCallback onOpenProfile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncImg = ref.watch(artistImageUrlProvider(artist.name));
    final fetchedUrl = asyncImg.valueOrNull ?? '';
    final effectiveImg = fetchedUrl.isNotEmpty ? fetchedUrl : artist.artworkUrl;
    final seedTrack = artist.tracks.isNotEmpty ? artist.tracks.first : null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onOpenProfile,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF0E1017),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: RiVibeColors.borderSubtle),
          ),
          child: Row(
            children: [
              ClipOval(
                child: ArtworkImage(
                  src: effectiveImg,
                  youtubeVideoId: seedTrack?.youtubeVideoId,
                  width: 52,
                  height: 52,
                  keepPreviousImage: true,
                  maxCacheDimension: 160,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            artist.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: RiVibeColors.textPrimary,
                            ),
                          ),
                        ),
                        if (artist.isVerified) ...[
                          const SizedBox(width: 5),
                          const Icon(
                            Icons.verified_rounded,
                            size: 15,
                            color: Color(0xFF93E8AE),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Artist • ${artist.tracks.length} matching hit${artist.tracks.length == 1 ? '' : 's'}',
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
              if (onPlay != null)
                IconButton(
                  tooltip: 'Play ${artist.name}',
                  onPressed: onPlay,
                  icon: const Icon(
                    Icons.play_circle_fill_rounded,
                    size: 32,
                    color: RiVibeColors.accent,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ArtistSearchProfileCard extends StatelessWidget {
  const _ArtistSearchProfileCard({
    super.key,
    required this.profile,
    required this.onPlayArtist,
    required this.onOpenProfile,
  });

  final ArtistProfileInfo profile;
  final VoidCallback? onPlayArtist;
  final VoidCallback onOpenProfile;

  @override
  Widget build(BuildContext context) {
    final seedVideoId =
        profile.topTracks.isNotEmpty ? profile.topTracks.first.youtubeVideoId : null;
    final visibleGenres = profile.genres.take(2).toList(growable: false);

    return InkWell(
      onTap: onOpenProfile,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF0E1017),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: RiVibeColors.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ClipOval(
                  child: ArtworkImage(
                    src: profile.artworkUrl,
                    youtubeVideoId: seedVideoId,
                    width: 60,
                    height: 60,
                    maxCacheDimension: 180,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              profile.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: RiVibeColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(
                            Icons.verified_rounded,
                            size: 17,
                            color: Color(0xFF93E8AE),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Artist',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w400,
                          color: RiVibeColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onPlayArtist,
                  icon: const Icon(Icons.play_arrow_rounded, size: 17),
                  label: const Text('Play'),
                  style: FilledButton.styleFrom(
                    backgroundColor: RiVibeColors.accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    minimumSize: const Size(0, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: onOpenProfile,
                  icon: const Icon(Icons.person_outline_rounded, size: 16),
                  label: const Text('About Artist'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: RiVibeColors.textPrimary,
                    side: const BorderSide(color: RiVibeColors.borderStrong),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    minimumSize: const Size(0, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                for (final genre in visibleGenres)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF171B26),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      genre,
                      style: const TextStyle(
                        fontSize: 11,
                        color: RiVibeColors.textMuted,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}


// ─────────────────────────────────────────────
//  Velune Photo-3 Vibe & Genre Card
// ─────────────────────────────────────────────
class _VibeCategoryCard extends StatelessWidget {
  const _VibeCategoryCard({
    super.key,
    required this.category,
    required this.onTap,
  });

  final ExploreCategory category;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final baseColor = Color(category.colorValue);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      baseColor,
                      Color.lerp(baseColor, Colors.black, 0.34) ?? baseColor,
                    ],
                  ),
                ),
              ),
              // Slanted album artwork cover on bottom-right matching Velune Photo 3
              Positioned(
                right: -8,
                bottom: -8,
                child: Transform.rotate(
                  angle: 0.38,
                  child: Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      color: Colors.black.withValues(alpha: 0.24),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
                          blurRadius: 10,
                          offset: const Offset(-2, 3),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: category.artworkUrl.isNotEmpty
                          ? ArtworkImage(
                              src: category.artworkUrl,
                              width: 60,
                              height: 60,
                              maxCacheDimension: 180,
                            )
                          : Center(
                              child: Icon(
                                Icons.music_note_rounded,
                                size: 26,
                                color: Colors.white.withValues(alpha: 0.55),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 58, 12),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Text(
                    category.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      height: 1.15,
                      color: Colors.white,
                      shadows: [
                        Shadow(
                          blurRadius: 4,
                          color: Colors.black38,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
