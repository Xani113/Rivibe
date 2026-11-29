import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../widgets/track_row.dart';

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

  static const _quickSearches = [
    'Synthwave',
    'Lo-Fi Beats',
    'Miles Davis',
    'Porter Robinson',
    'Troye Sivan',
    'Ambient Study',
  ];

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
          recentSearches: s.recentSearches,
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
    final bottomPad = 140.0 + keyboardInset;
    final query = libSlice.searchQuery;
    final hasQuery = query.trim().isNotEmpty;
    final results = libSlice.searchResults;
    final likedIds = libSlice.likedIds;

    return CustomScrollView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(300),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              const Text('Search', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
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
              const SizedBox(height: 18),
              if (hasQuery) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Results for "${query.trim()}"',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      libSlice.isSearching ? 'Searching...' : '${results.length} tracks',
                      style: const TextStyle(fontSize: 12, color: RiVibeColors.textMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (libSlice.isSearching && results.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: LinearProgressIndicator(minHeight: 2),
                  )
                else if (results.isEmpty)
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
                  'BROWSE BY VIBE & ARTIST',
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
        if (hasQuery && results.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
            sliver: SliverList.builder(
              itemCount: results.length,
              itemBuilder: (_, idx) {
                final track = results[idx];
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
                      contextTracks: results,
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
              itemCount: _quickSearches.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 2.05,
              ),
              itemBuilder: (_, idx) {
                final term = _quickSearches[idx];
                return InkWell(
                  key: ValueKey('qs-$term'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _applyQuery(term),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10131B),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: RiVibeColors.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          term,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Tap to search tracks',
                          style: TextStyle(fontSize: 11, color: RiVibeColors.textMuted),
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
    );
  }
}
