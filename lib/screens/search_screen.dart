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
    final libraryState = ref.watch(libraryProvider);
    final playerState = ref.watch(playerProvider);
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final playerNotifier = ref.read(playerProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    final query = libraryState.searchQuery;
    final hasQuery = query.trim().isNotEmpty;
    final results = libraryState.searchResults;
    final likedIds = libraryState.tasteProfile.likedTrackIds;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 148),
      children: [
        const Text('Search', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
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
            suffixIcon: hasQuery
                ? IconButton(
                    tooltip: 'Clear search',
                    onPressed: () => _applyQuery(''),
                    icon: const Icon(Icons.close_rounded, size: 18, color: RiVibeColors.textSecondary),
                  )
                : null,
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
        const SizedBox(height: 20),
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
                libraryState.isSearching ? 'Searching...' : '${results.length} tracks',
                style: const TextStyle(fontSize: 12, color: RiVibeColors.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (libraryState.isSearching && results.isEmpty)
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
            )
          else
            ...results.asMap().entries.map(
              (entry) => TrackRow(
                track: entry.value,
                index: entry.key,
                isActive: playerState.currentTrack?.id == entry.value.id,
                isPlaying: playerState.isPlaying,
                isLiked: likedIds.contains(entry.value.id),
                onPlay: () {
                  libraryNotifier.addRecentSearch(query);
                  playerNotifier.playTrack(
                    entry.value,
                    contextTracks: results,
                    appendSimilar: true,
                  );
                },
                onAddToQueue: () {
                  libraryNotifier.addRecentSearch(query);
                  playerNotifier.addToQueue(entry.value);
                },
                onToggleLike: () => libraryNotifier.toggleLike(entry.value),
                onOpenMenu: () => overlayNotifier.openTrackMenu(
                  TrackMenuTarget(track: entry.value),
                ),
              ),
            ),
        ] else ...[
          if (libraryState.recentSearches.isNotEmpty) ...[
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
              children: libraryState.recentSearches
                  .map(
                    (term) => ActionChip(
                      label: Text(term, style: const TextStyle(fontSize: 12)),
                      backgroundColor: const Color(0xFF121620),
                      side: const BorderSide(color: RiVibeColors.borderSubtle),
                      onPressed: () => _applyQuery(term),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 22),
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
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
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
        ],
      ],
    );
  }
}
