import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/format_utils.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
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
  late List<String> _artists;
  late String _selectedArtist;
  ArtistProfileInfo? _profile;
  bool _loading = false;
  int _fetchSeq = 0;

  @override
  void initState() {
    super.initState();
    _initArtists();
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

  void _loadProfile(String name) {
    if (name.trim().isEmpty) return;
    final seq = ++_fetchSeq;
    setState(() {
      _selectedArtist = name;
      _loading = true;
    });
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
    final heroArt = (_profile?.artworkUrl.isNotEmpty ?? false) ? _profile!.artworkUrl : fallbackArt;
    final topTracks = _profile?.topTracks ?? const <Track>[];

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
                              ArtworkImage(
                                src: heroArt,
                                width: 76,
                                height: 76,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      (_profile?.subtitle ?? 'Artist').toUpperCase(),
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
                        const SizedBox(height: 18),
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
                        if (_loading && _profile == null)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: LinearProgressIndicator(minHeight: 2),
                          )
                        else
                          Text(
                            _profile?.bio ??
                                'Discover top songs and similar tracks for $_selectedArtist.',
                            style: const TextStyle(
                              fontSize: 13,
                              height: 1.5,
                              color: Color(0xD6F4F5F7),
                            ),
                          ),
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                'TOP & RELATED TRACKS (${topTracks.length})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.0,
                                  color: RiVibeColors.textMuted,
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
                        if (topTracks.isEmpty && !_loading)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 20),
                            child: Center(
                              child: Text(
                                'No tracks found right now.',
                                style: TextStyle(fontSize: 12, color: RiVibeColors.textMuted),
                              ),
                            ),
                          )
                        else
                          ...topTracks.asMap().entries.map(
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
}
