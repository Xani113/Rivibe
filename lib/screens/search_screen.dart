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

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _applyQuery(String value, {bool commitHistory = false}) {
    _controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    final notifier = ref.read(libraryProvider.notifier);
    notifier.setSearchQuery(value);
    if (commitHistory && value.trim().isNotEmpty) {
      notifier.addRecentSearch(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final libSlice = ref.watch(
      libraryProvider.select(
        (s) => (
          searchQuery: s.searchQuery,
          correctedSearchQuery: s.correctedSearchQuery,
          searchResults: s.searchResults,
          searchSuggestions: s.searchSuggestions,
          searchPlaylists: s.searchPlaylists,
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
    final correctedQuery = libSlice.correctedSearchQuery;
    final effectiveUnifiedQuery = correctedQuery ?? query;
    final displayTracks = _mergeArtistAndSearchTracks(
      effectiveUnifiedQuery,
      artistProfile,
      results,
      sortByPopularity: true,
    );
    final unifiedItems = hasQuery
        ? MusicApiService.buildUnifiedSearchResults(
            query: effectiveUnifiedQuery,
            tracks: displayTracks,
            matchedProfile: artistProfile,
          )
        : const <UnifiedSearchItem>[];
    final suggestions = hasQuery ? libSlice.searchSuggestions : const <String>[];
    final searchPlaylists = hasQuery ? libSlice.searchPlaylists : const <RemotePlaylistSummary>[];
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
                key: const ValueKey('traditional-search-input'),
                controller: _controller,
                focusNode: widget.focusNode,
                autofocus: false,
                textInputAction: TextInputAction.search,
                onChanged: libraryNotifier.setSearchQuery,
                onSubmitted: (value) {
                  libraryNotifier.addRecentSearch(value);
                  if (libSlice.searchResults.isEmpty) {
                    libraryNotifier.retrySearch(value);
                  }
                },
                style: const TextStyle(fontSize: 15, color: RiVibeColors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'What do you want to listen to?',
                  hintStyle: const TextStyle(color: RiVibeColors.textMuted, fontSize: 14),
                  filled: true,
                  fillColor: const Color(0xFF141821),
                  contentPadding: const EdgeInsets.symmetric(vertical: 11),
                  prefixIcon: hasQuery
                      ? IconButton(
                          tooltip: 'Back',
                          onPressed: () {
                            widget.focusNode.unfocus();
                            _applyQuery('');
                          },
                          icon: const Icon(
                            Icons.arrow_back_rounded,
                            size: 20,
                            color: RiVibeColors.textPrimary,
                          ),
                        )
                      : const Icon(
                          Icons.search_rounded,
                          size: 20,
                          color: RiVibeColors.textMuted,
                        ),
                  suffixIcon: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _controller,
                    builder: (_, val, _) {
                      if (val.text.trim().isEmpty) return const SizedBox.shrink();
                      return IconButton(
                        tooltip: 'Clear search',
                        onPressed: () => _applyQuery(''),
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 20,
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
              const SizedBox(height: 8),
              if (hasQuery) ...[
                if (correctedQuery != null && correctedQuery.isNotEmpty) ...[
                  InkWell(
                    key: const ValueKey('typo-correction-banner'),
                    onTap: () => _applyQuery(correctedQuery, commitHistory: true),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: RiVibeColors.accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: RiVibeColors.accentBright.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                text: 'Showing results for ',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: RiVibeColors.textSecondary,
                                ),
                                children: [
                                  TextSpan(
                                    text: correctedQuery,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: RiVibeColors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                if (suggestions.isNotEmpty) ...[
                  for (final s in suggestions)
                    _SearchSuggestionRow(
                      suggestion: s,
                      query: effectiveUnifiedQuery,
                      onSelect: () {
                        widget.focusNode.unfocus();
                        _applyQuery(s, commitHistory: true);
                      },
                      onFill: () => _applyQuery(s),
                    ),
                  const SizedBox(height: 6),
                ],
                if ((libSlice.isSearching || libSlice.isLoadingArtistProfile) &&
                    unifiedItems.isEmpty &&
                    searchPlaylists.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: LinearProgressIndicator(minHeight: 2),
                  )
                else if (unifiedItems.isEmpty && searchPlaylists.isEmpty)
                  Container(
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 20),
                    decoration: BoxDecoration(
                      color: RiVibeColors.bgSurface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: RiVibeColors.borderSubtle),
                    ),
                    child: Column(
                      children: [
                        const Text('No matching results found.', style: TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        const Text(
                          'Try another song title or artist name.',
                          style: TextStyle(fontSize: 12, color: RiVibeColors.textMuted),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          key: const ValueKey('search-retry-button'),
                          onPressed: () => libraryNotifier.retrySearch(query),
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('Retry search'),
                        ),
                      ],
                    ),
                  ),
              ] else ...[
                const SizedBox(height: 6),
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
        if (hasQuery && searchPlaylists.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 0, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'PLAYLISTS',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      color: RiVibeColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 168,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.only(right: 16),
                      itemCount: searchPlaylists.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (_, idx) {
                        final pl = searchPlaylists[idx];
                        return SizedBox(
                          width: 122,
                          child: InkWell(
                            key: ValueKey('search-playlist-${pl.id}'),
                            borderRadius: BorderRadius.circular(14),
                            onTap: () {
                              libraryNotifier.addRecentSearch(query);
                              if (pl.browseId.startsWith('local-pl:')) {
                                overlayNotifier.selectPlaylist(
                                  pl.browseId.substring('local-pl:'.length),
                                );
                              } else {
                                overlayNotifier.openRemotePlaylist(pl);
                              }
                            },
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ArtworkImage(
                                  src: pl.artworkUrl,
                                  youtubeVideoId: pl.youtubeVideoId,
                                  width: 122,
                                  height: 122,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  pl.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (pl.subtitle.isNotEmpty)
                                  Text(
                                    pl.subtitle,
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
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (hasQuery && unifiedItems.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, bottomPad),
            sliver: SliverList.builder(
              itemCount: unifiedItems.length,
              itemBuilder: (_, idx) {
                final item = unifiedItems[idx];
                switch (item) {
                  case UnifiedArtistSearchItem(:final artist):
                    return _SpotifyArtistResultTile(
                      key: ValueKey('search-artist-row-${artist.name}'),
                      artist: artist,
                      onTap: () {
                        if (hasQuery) libraryNotifier.addRecentSearch(query);
                        overlayNotifier.openArtistInfo(
                          artist.name,
                          artist.tracks.isNotEmpty ? artist.tracks.first : null,
                        );
                      },
                    );
                  case UnifiedTrackSearchItem(:final track):
                    return _SpotifyTrackResultTile(
                      key: ValueKey('sr-${track.id}'),
                      track: track,
                      isActive: playerSlice.currentTrackId == track.id,
                      isPlaying: playerSlice.isPlaying,
                      isLiked: likedIds.contains(track.id),
                      onTap: () {
                        if (hasQuery) libraryNotifier.addRecentSearch(query);
                        playerNotifier.playTrack(track, appendSimilar: true);
                      },
                      onToggleLike: () => libraryNotifier.toggleLike(track),
                      onOpenMenu: () => overlayNotifier.openTrackMenu(
                        TrackMenuTarget(track: track),
                      ),
                    );
                }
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
    bool sortByPopularity = true,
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

    for (final track in searchResults) {
      addTrack(track);
    }
    if (artistProfile != null && artistProfile.topTracks.isNotEmpty) {
      for (final track in artistProfile.topTracks) {
        addTrack(track);
      }
    }
    if (merged.length <= 1 || query.trim().isEmpty) return merged;
    return MusicApiService.rankSearchTracks(
      query,
      merged,
      sortByPopularity: sortByPopularity,
    );
  }
}

class _SearchSuggestionRow extends StatelessWidget {
  const _SearchSuggestionRow({
    required this.suggestion,
    required this.query,
    required this.onSelect,
    required this.onFill,
  });

  final String suggestion;
  final String query;
  final VoidCallback onSelect;
  final VoidCallback onFill;

  @override
  Widget build(BuildContext context) {
    final cleanQ = query.trim().toLowerCase();
    final lowerS = suggestion.toLowerCase();
    final startsWithPrefix = cleanQ.isNotEmpty && lowerS.startsWith(cleanQ);

    return InkWell(
      onTap: onSelect,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          children: [
            const Icon(Icons.search_rounded, size: 19, color: RiVibeColors.textSecondary),
            const SizedBox(width: 14),
            Expanded(
              child: startsWithPrefix
                  ? RichText(
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      text: TextSpan(
                        style: const TextStyle(fontSize: 14.5, color: RiVibeColors.textPrimary),
                        children: [
                          TextSpan(
                            text: suggestion.substring(0, cleanQ.length),
                            style: const TextStyle(color: RiVibeColors.textSecondary),
                          ),
                          TextSpan(
                            text: suggestion.substring(cleanQ.length),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    )
                  : Text(
                      suggestion,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5, color: RiVibeColors.textPrimary),
                    ),
            ),
            IconButton(
              tooltip: 'Fill suggestion',
              onPressed: onFill,
              visualDensity: VisualDensity.compact,
              icon: const Icon(
                Icons.north_west_rounded,
                size: 18,
                color: RiVibeColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpotifyArtistResultTile extends ConsumerWidget {
  const _SpotifyArtistResultTile({
    super.key,
    required this.artist,
    required this.onTap,
  });

  final SearchArtistMatch artist;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncImg = ref.watch(artistImageUrlProvider(artist.name));
    final fetchedUrl = asyncImg.valueOrNull ?? '';
    final hasDedicatedPortrait = artist.artworkUrl.contains('cdn-images.dzcdn.net/images/artist/') ||
        artist.artworkUrl.contains('lh3.googleusercontent.com') ||
        artist.artworkUrl.contains('wikimedia.org');
    final effectiveImg = fetchedUrl.isNotEmpty
        ? fetchedUrl
        : hasDedicatedPortrait
            ? artist.artworkUrl
            : '';

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
        child: Row(
          children: [
            ClipOval(
              child: effectiveImg.isNotEmpty
                  ? ArtworkImage(
                      src: effectiveImg,
                      width: 50,
                      height: 50,
                      keepPreviousImage: true,
                      maxCacheDimension: 160,
                    )
                  : Container(
                      width: 50,
                      height: 50,
                      color: RiVibeColors.bgElevated,
                      alignment: Alignment.center,
                      child: Text(
                        artist.name.trim().isNotEmpty
                            ? artist.name.trim()[0].toUpperCase()
                            : '♪',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: RiVibeColors.textSecondary,
                        ),
                      ),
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
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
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
                  const Text(
                    'Artist',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: RiVibeColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpotifyTrackResultTile extends StatelessWidget {
  const _SpotifyTrackResultTile({
    super.key,
    required this.track,
    required this.isActive,
    required this.isPlaying,
    required this.isLiked,
    required this.onTap,
    required this.onToggleLike,
    required this.onOpenMenu,
  });

  final Track track;
  final bool isActive;
  final bool isPlaying;
  final bool isLiked;
  final VoidCallback onTap;
  final VoidCallback onToggleLike;
  final VoidCallback onOpenMenu;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
        child: Row(
          children: [
            ArtworkImage(
              src: track.artworkUrl,
              youtubeVideoId: track.youtubeVideoId,
              width: 50,
              height: 50,
              borderRadius: BorderRadius.circular(6),
              keepPreviousImage: true,
              maxCacheDimension: 160,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                      color: isActive && isPlaying
                          ? RiVibeColors.accentBright
                          : RiVibeColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      if (track.explicit)
                        Container(
                          margin: const EdgeInsets.only(right: 5),
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: const Text(
                            'E',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0A0C12),
                            ),
                          ),
                        ),
                      Expanded(
                        child: Text(
                          'Song · ${track.artist}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: RiVibeColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Track actions',
              onPressed: onOpenMenu,
              visualDensity: VisualDensity.compact,
              icon: const Icon(
                Icons.more_vert_rounded,
                size: 19,
                color: RiVibeColors.textSecondary,
              ),
            ),
            IconButton(
              tooltip: isLiked ? 'Remove from Liked' : 'Save to Liked',
              onPressed: onToggleLike,
              visualDensity: VisualDensity.compact,
              icon: Icon(
                isLiked ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                size: 20,
                color: isLiked ? RiVibeColors.accentBright : RiVibeColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


// ─────────────────────────────────────────────
//  Vibe & Genre Explore Card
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
              // Slanted album artwork cover anchored bottom-right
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
