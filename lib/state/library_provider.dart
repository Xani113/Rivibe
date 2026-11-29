import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/format_utils.dart';
import '../engine/vibe_engine.dart';
import '../models/music_models.dart';
import '../services/music_apis.dart';
import '../services/storage_service.dart';
import 'app_providers.dart';
import 'settings_provider.dart';

@immutable
class LibraryState {
  const LibraryState({
    required this.tasteProfile,
    required this.apiVault,
    required this.playlists,
    required this.catalog,
    required this.homeTracks,
    required this.likedTracks,
    required this.recentTracks,
    required this.recentSearches,
    required this.activeMood,
    required this.searchQuery,
    required this.searchResults,
    required this.isSearching,
    required this.isLoadingCatalog,
    this.matchedArtistProfile,
    this.isLoadingArtistProfile = false,
    this.exploreCategories = const [],
    this.homeShelves = const [],
    this.isLoadingHomeShelves = false,
  });

  final TasteProfile tasteProfile;
  final ApiVault apiVault;
  final List<Playlist> playlists;
  final List<Track> catalog;
  final List<Track> homeTracks;
  final List<Track> likedTracks;
  final List<Track> recentTracks;
  final List<String> recentSearches;
  final MoodId activeMood;
  final String searchQuery;
  final List<Track> searchResults;
  final bool isSearching;
  final bool isLoadingCatalog;
  final ArtistProfileInfo? matchedArtistProfile;
  final bool isLoadingArtistProfile;
  final List<ExploreCategory> exploreCategories;
  final List<HomeShelf> homeShelves;
  final bool isLoadingHomeShelves;

  LibraryState copyWith({
    TasteProfile? tasteProfile,
    ApiVault? apiVault,
    List<Playlist>? playlists,
    List<Track>? catalog,
    List<Track>? homeTracks,
    List<Track>? likedTracks,
    List<Track>? recentTracks,
    List<String>? recentSearches,
    MoodId? activeMood,
    String? searchQuery,
    List<Track>? searchResults,
    bool? isSearching,
    bool? isLoadingCatalog,
    ArtistProfileInfo? matchedArtistProfile,
    bool clearMatchedArtistProfile = false,
    bool? isLoadingArtistProfile,
    List<ExploreCategory>? exploreCategories,
    List<HomeShelf>? homeShelves,
    bool? isLoadingHomeShelves,
  }) {
    return LibraryState(
      tasteProfile: tasteProfile ?? this.tasteProfile,
      apiVault: apiVault ?? this.apiVault,
      playlists: playlists ?? this.playlists,
      catalog: catalog ?? this.catalog,
      homeTracks: homeTracks ?? this.homeTracks,
      likedTracks: likedTracks ?? this.likedTracks,
      recentTracks: recentTracks ?? this.recentTracks,
      recentSearches: recentSearches ?? this.recentSearches,
      activeMood: activeMood ?? this.activeMood,
      searchQuery: searchQuery ?? this.searchQuery,
      searchResults: searchResults ?? this.searchResults,
      isSearching: isSearching ?? this.isSearching,
      isLoadingCatalog: isLoadingCatalog ?? this.isLoadingCatalog,
      matchedArtistProfile: clearMatchedArtistProfile
          ? null
          : (matchedArtistProfile ?? this.matchedArtistProfile),
      isLoadingArtistProfile: isLoadingArtistProfile ?? this.isLoadingArtistProfile,
      exploreCategories: exploreCategories ?? this.exploreCategories,
      homeShelves: homeShelves ?? this.homeShelves,
      isLoadingHomeShelves: isLoadingHomeShelves ?? this.isLoadingHomeShelves,
    );
  }
}

List<Track> _computeHomeTracks(
  List<Track> catalog,
  TasteProfile taste,
  MoodId mood, {
  bool hideExplicit = false,
}) {
  final playable = catalog
      .where(
        (t) =>
            t.source != MusicProviderId.seed &&
            t.streamType != StreamType.none &&
            (!hideExplicit || !t.explicit),
      )
      .toList();
  final fallbackPool = hideExplicit ? catalog.where((t) => !t.explicit).toList() : catalog;
  final pool = playable.isNotEmpty ? playable : fallbackPool;
  return rankRecommendations(
    pool,
    taste,
    limit: 24,
    maxPerArtist: 3,
    moodFilter: mood,
  ).map((s) => s.track).toList(growable: false);
}

List<Track> _computeIdsToTracks(List<String> ids, Map<String, Track> trackById) {
  if (ids.isEmpty) return const [];
  return ids.map((id) => trackById[id]).whereType<Track>().toList(growable: false);
}

class LibraryNotifier extends Notifier<LibraryState> {
  StorageService get _storage => ref.read(storageServiceProvider);
  MusicApiService get _api => ref.read(musicApiServiceProvider);

  Timer? _searchDebounce;
  Timer? _catalogSaveDebounce;
  int _searchRequestSeq = 0;
  List<Track> _rawSearchResults = const [];

  bool get _hideExplicit => ref.read(settingsProvider).hideExplicit;

  @override
  LibraryState build() {
    ref.onDispose(() {
      _searchDebounce?.cancel();
      _catalogSaveDebounce?.cancel();
    });

    ref.listen<bool>(
      settingsProvider.select((s) => s.hideExplicit),
      (prev, next) {
        if (prev != next) {
          _applyHideExplicitFilter(next);
        }
      },
    );

    ref.listen<String>(
      settingsProvider.select((s) => s.contentCountry),
      (prev, next) {
        if (prev != next) {
          unawaited(refreshExploreAndHomeShelves());
        }
      },
    );

    final taste = _storage.loadTasteProfile();
    final vault = _storage.loadApiVault();
    final playlists = _storage.loadPlaylists();
    final catalog = _storage.loadSavedTracks();
    final recentSearches = _storage.loadRecentSearches();
    final hideExplicit = _hideExplicit;

    final trackById = {for (final t in catalog) t.id: t};
    final initialHome = _computeHomeTracks(
      catalog,
      taste,
      taste.preferredMood,
      hideExplicit: hideExplicit,
    );
    final initialLiked = _computeIdsToTracks(taste.likedTrackIds, trackById);
    final initialRecent = _computeIdsToTracks(taste.recentTrackIds, trackById);
    final hasCachedLive = catalog.any((t) => t.source != MusicProviderId.seed);

    Future.microtask(() {
      loadDiscovery(taste.preferredMood);
      if (initialRecent.isNotEmpty) {
        unawaited(ref.read(historyStorageProvider).migrateFromRecentTracks(initialRecent));
      }
    });

    return LibraryState(
      tasteProfile: taste,
      apiVault: vault,
      playlists: playlists,
      catalog: catalog,
      homeTracks: initialHome,
      likedTracks: initialLiked,
      recentTracks: initialRecent,
      recentSearches: recentSearches,
      activeMood: taste.preferredMood,
      searchQuery: '',
      searchResults: const [],
      isSearching: false,
      isLoadingCatalog: !hasCachedLive,
      exploreCategories: MusicApiService.defaultExploreCategories,
      homeShelves: MusicApiService.buildFallbackHomeShelves(
        tasteProfile: taste,
        catalog: catalog,
      ),
    );
  }

  void _scheduleTracksSave(List<Track> tracks) {
    _catalogSaveDebounce?.cancel();
    _catalogSaveDebounce = Timer(const Duration(milliseconds: 900), () {
      unawaited(_storage.saveTracksCache(tracks));
    });
  }

  ({List<Track> merged, bool changed}) _mergeTracks(List<Track> existing, List<Track> incoming) {
    int rank(Track t) => switch (t.streamType) {
          StreamType.full => 3,
          StreamType.youtube => 2,
          StreamType.preview => 1,
          StreamType.none => 0,
        };

    final map = <String, Track>{};
    for (final t in existing) {
      map[t.id] = t;
    }

    var changed = false;
    for (final t in incoming) {
      if (t.streamType == StreamType.none) continue;
      final prev = map[t.id];
      if (prev == null) {
        map[t.id] = t;
        changed = true;
      } else {
        final prevMissingAudio = (prev.audioUrl == null || prev.audioUrl!.isEmpty) &&
            (prev.youtubeVideoId == null || prev.youtubeVideoId!.isEmpty);
        final nextHasAudio =
            (t.audioUrl?.isNotEmpty ?? false) || (t.youtubeVideoId?.isNotEmpty ?? false);
        if (prevMissingAudio && nextHasAudio) {
          map[t.id] = t;
          changed = true;
        }
      }
    }

    if (!changed) return (merged: existing, changed: false);

    final merged = map.values.toList();
    merged.sort((a, b) {
      final aLive = a.source != MusicProviderId.seed ? rank(a) : -1;
      final bLive = b.source != MusicProviderId.seed ? rank(b) : -1;
      return bLive.compareTo(aLive);
    });
    return (merged: merged, changed: true);
  }

  void _applyHideExplicitFilter(bool hideExplicit) {
    final visibleSearch = hideExplicit
        ? _rawSearchResults.where((t) => !t.explicit).toList(growable: false)
        : _rawSearchResults;
    state = state.copyWith(
      homeTracks: _computeHomeTracks(
        state.catalog,
        state.tasteProfile,
        state.activeMood,
        hideExplicit: hideExplicit,
      ),
      searchResults: visibleSearch,
    );
  }

  void reloadFromStorage() {
    final taste = _storage.loadTasteProfile();
    final vault = _storage.loadApiVault();
    final playlists = _storage.loadPlaylists();
    final catalog = _storage.loadSavedTracks();
    final recentSearches = _storage.loadRecentSearches();
    final hideExplicit = _hideExplicit;
    final trackById = {for (final t in catalog) t.id: t};

    state = state.copyWith(
      tasteProfile: taste,
      apiVault: vault,
      playlists: playlists,
      catalog: catalog,
      recentSearches: recentSearches,
      activeMood: taste.preferredMood,
      homeTracks: _computeHomeTracks(
        catalog,
        taste,
        taste.preferredMood,
        hideExplicit: hideExplicit,
      ),
      likedTracks: _computeIdsToTracks(taste.likedTrackIds, trackById),
      recentTracks: _computeIdsToTracks(taste.recentTrackIds, trackById),
    );
  }

  void registerTracks(List<Track> incoming) {
    if (incoming.isEmpty) return;
    final res = _mergeTracks(state.catalog, incoming);
    if (!res.changed) return;
    final merged = res.merged;
    final trackById = {for (final t in merged) t.id: t};
    state = state.copyWith(
      catalog: merged,
      homeTracks: _computeHomeTracks(
        merged,
        state.tasteProfile,
        state.activeMood,
        hideExplicit: _hideExplicit,
      ),
      likedTracks: _computeIdsToTracks(state.tasteProfile.likedTrackIds, trackById),
      recentTracks: _computeIdsToTracks(state.tasteProfile.recentTrackIds, trackById),
    );
    _scheduleTracksSave(merged);
  }

  Future<void> loadDiscovery(MoodId mood) async {
    final hasCachedLive = state.catalog.any((t) => t.source != MusicProviderId.seed);
    if (!hasCachedLive && !state.isLoadingCatalog) {
      state = state.copyWith(isLoadingCatalog: true);
    }
    final tracks = await _api.fetchDiscoveryTracks(mood);
    registerTracks(tracks);
    if (state.isLoadingCatalog) {
      state = state.copyWith(isLoadingCatalog: false);
    }
    unawaited(refreshExploreAndHomeShelves());
  }

  Future<void> refreshExploreAndHomeShelves() async {
    final country = ref.read(settingsProvider).contentCountry;
    state = state.copyWith(isLoadingHomeShelves: true);
    try {
      final results = await Future.wait([
        _api.fetchExploreCategories(
          countryCode: country,
          catalogFallback: state.catalog,
        ),
        _api.fetchHomeShelves(
          countryCode: country,
          tasteProfile: state.tasteProfile,
          catalogFallback: state.catalog,
        ),
      ]);
      final cats = results[0] as List<ExploreCategory>;
      final shelves = results[1] as List<HomeShelf>;
      state = state.copyWith(
        exploreCategories: cats,
        homeShelves: shelves,
        isLoadingHomeShelves: false,
      );
    } catch (_) {
      state = state.copyWith(isLoadingHomeShelves: false);
    }
  }

  void setActiveMood(MoodId mood) {
    if (state.activeMood == mood) return;
    final nextTaste = state.tasteProfile.copyWith(preferredMood: mood);
    state = state.copyWith(
      activeMood: mood,
      tasteProfile: nextTaste,
      homeTracks: _computeHomeTracks(
        state.catalog,
        nextTaste,
        mood,
        hideExplicit: _hideExplicit,
      ),
    );
    unawaited(_storage.saveTasteProfile(nextTaste));
    unawaited(loadDiscovery(mood));
  }

  String? _detectMatchedArtist(String query, List<Track> results, List<Track> catalog) {
    final nq = normalizeText(query);
    if (nq.length < 2) return null;

    final scores = <String, int>{};
    final exactHits = <String, int>{};
    final displayNames = <String, String>{};
    var exactSongScore = 0;

    void scan(List<Track> list, int weight) {
      for (var idx = 0; idx < list.length; idx++) {
        final t = list[idx];
        final nt = normalizeText(t.title);
        if (weight > 1 && idx < 6) {
          if (nt == nq) {
            exactSongScore += 14;
          } else if (nt.startsWith('$nq ')) {
            exactSongScore += 7;
          }
        }
        for (final rawArtist in splitArtistNames(t.artist)) {
          final na = normalizeText(rawArtist);
          if (na.isEmpty) continue;
          var pts = 0;
          if (na == nq) {
            pts = 12 * weight;
            exactHits[na] = (exactHits[na] ?? 0) + 1;
          } else if (na.startsWith('$nq ') || (nq.length >= 3 && na.startsWith(nq))) {
            pts = 6 * weight;
          } else if (nq.length >= 4 && na.contains(nq)) {
            pts = 4 * weight;
          }
          if (pts > 0) {
            displayNames.putIfAbsent(na, () => rawArtist);
            scores[na] = (scores[na] ?? 0) + pts;
          }
        }
      }
    }

    scan(results, 2);
    scan(catalog, 1);
    if (scores.isEmpty) return null;

    final bestEntry = scores.entries.reduce((a, b) => a.value >= b.value ? a : b);
    final bestExact = exactHits[bestEntry.key] ?? 0;
    if (bestEntry.value < 8) return null;
    if (exactSongScore >= 14 && bestExact == 0) return null;
    return displayNames[bestEntry.key];
  }

  void setSearchQuery(String query) {
    _searchDebounce?.cancel();
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      _searchRequestSeq++;
      _rawSearchResults = const [];
      if (state.searchQuery.isNotEmpty ||
          state.searchResults.isNotEmpty ||
          state.isSearching ||
          state.matchedArtistProfile != null ||
          state.isLoadingArtistProfile) {
        state = state.copyWith(
          searchQuery: '',
          searchResults: const [],
          isSearching: false,
          clearMatchedArtistProfile: true,
          isLoadingArtistProfile: false,
        );
      }
      return;
    }

    final seq = ++_searchRequestSeq;
    _searchDebounce = Timer(const Duration(milliseconds: 280), () async {
      state = state.copyWith(
        searchQuery: query,
        isSearching: true,
        clearMatchedArtistProfile: true,
        isLoadingArtistProfile: false,
      );
      final results = await _api.searchAllMusic(trimmed);
      if (seq != _searchRequestSeq) return;
      _rawSearchResults = results;
      registerTracks(results);

      final visibleResults = _hideExplicit
          ? results.where((t) => !t.explicit).toList(growable: false)
          : results;
      final artistCandidate = _detectMatchedArtist(trimmed, visibleResults, state.catalog);
      state = state.copyWith(
        searchQuery: query,
        searchResults: visibleResults,
        isSearching: false,
        isLoadingArtistProfile: artistCandidate != null,
      );

      if (artistCandidate != null) {
        final profile = await _api.fetchArtistProfile(
          artistCandidate,
          catalogFallback: [...results, ...state.catalog],
        );
        if (seq != _searchRequestSeq) return;
        registerTracks(profile.topTracks);
        state = state.copyWith(
          matchedArtistProfile: profile,
          isLoadingArtistProfile: false,
        );
      }
    });
  }

  void addRecentSearch(String query) {
    final clean = query.trim();
    if (clean.isEmpty) return;
    final next = [
      clean,
      ...state.recentSearches.where((q) => normalizeText(q) != normalizeText(clean)),
    ].take(8).toList();
    state = state.copyWith(recentSearches: next);
    unawaited(_storage.saveRecentSearches(next));
  }

  void clearRecentSearches() {
    state = state.copyWith(recentSearches: const []);
    unawaited(_storage.saveRecentSearches(const []));
  }

  void toggleLike(Track track) {
    registerTracks([track]);
    final alreadyLiked = state.tasteProfile.likedTrackIds.contains(track.id);
    final nextTaste = applyInteractionToTaste(
      state.tasteProfile,
      track,
      alreadyLiked ? TasteInteraction.unlike : TasteInteraction.like,
    );

    final nextPlaylists = state.playlists.map((pl) {
      if (pl.id != 'pl-liked') return pl;
      final exists = pl.trackIds.contains(track.id);
      final nextIds = exists
          ? pl.trackIds.where((id) => id != track.id).toList()
          : [track.id, ...pl.trackIds];
      return pl.copyWith(
        coverUrl: track.artworkUrl.isNotEmpty ? track.artworkUrl : pl.coverUrl,
        trackIds: nextIds,
      );
    }).toList();

    final trackById = {for (final t in state.catalog) t.id: t};
    state = state.copyWith(
      tasteProfile: nextTaste,
      playlists: nextPlaylists,
      homeTracks: _computeHomeTracks(
        state.catalog,
        nextTaste,
        state.activeMood,
        hideExplicit: _hideExplicit,
      ),
      likedTracks: _computeIdsToTracks(nextTaste.likedTrackIds, trackById),
    );
    unawaited(_storage.saveTasteProfile(nextTaste));
    unawaited(_storage.savePlaylists(nextPlaylists));
  }

  void recordPlay(Track track) {
    registerTracks([track]);
    final pauseHistory = ref.read(settingsProvider).pauseListenHistory;
    final rawNext = applyInteractionToTaste(state.tasteProfile, track, TasteInteraction.play);
    final nextTaste = pauseHistory
        ? rawNext.copyWith(recentTrackIds: state.tasteProfile.recentTrackIds)
        : rawNext;
    final trackById = {for (final t in state.catalog) t.id: t};
    state = state.copyWith(
      tasteProfile: nextTaste,
      recentTracks: _computeIdsToTracks(nextTaste.recentTrackIds, trackById),
    );
    unawaited(_storage.saveTasteProfile(nextTaste));
  }

  void recordComplete(Track track) {
    final nextTaste = applyInteractionToTaste(state.tasteProfile, track, TasteInteraction.complete);
    state = state.copyWith(tasteProfile: nextTaste);
    unawaited(_storage.saveTasteProfile(nextTaste));
  }

  void recordSkip(Track track) {
    final nextTaste = applyInteractionToTaste(state.tasteProfile, track, TasteInteraction.skip);
    state = state.copyWith(tasteProfile: nextTaste);
    unawaited(_storage.saveTasteProfile(nextTaste));
  }

  Playlist createPlaylist(String name, {String description = 'Created in RiVibe', Track? initialTrack}) {
    if (initialTrack != null) registerTracks([initialTrack]);
    final created = Playlist(
      id: 'pl-${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? 'Untitled Playlist' : name.trim(),
      description: description.trim().isEmpty ? 'Created in RiVibe' : description.trim(),
      coverUrl: initialTrack?.artworkUrl ?? state.catalog.firstOrNull?.artworkUrl ?? '',
      trackIds: initialTrack != null ? [initialTrack.id] : const [],
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    final next = [...state.playlists, created];
    state = state.copyWith(playlists: next);
    unawaited(_storage.savePlaylists(next));
    return created;
  }

  void deletePlaylist(String playlistId) {
    final target = state.playlists.where((p) => p.id == playlistId).firstOrNull;
    if (target == null || target.isSystem) return;
    final next = state.playlists.where((p) => p.id != playlistId).toList();
    state = state.copyWith(playlists: next);
    unawaited(_storage.savePlaylists(next));
  }

  void addTrackToPlaylist(String playlistId, Track track) {
    registerTracks([track]);
    final next = state.playlists.map((pl) {
      if (pl.id != playlistId || pl.trackIds.contains(track.id)) return pl;
      return pl.copyWith(
        coverUrl: pl.coverUrl.isNotEmpty ? pl.coverUrl : track.artworkUrl,
        trackIds: [...pl.trackIds, track.id],
      );
    }).toList();
    state = state.copyWith(playlists: next);
    unawaited(_storage.savePlaylists(next));
  }

  void removeTrackFromPlaylist(String playlistId, String trackId) {
    final next = state.playlists.map((pl) {
      if (pl.id != playlistId) return pl;
      return pl.copyWith(trackIds: pl.trackIds.where((id) => id != trackId).toList());
    }).toList();
    state = state.copyWith(playlists: next);
    unawaited(_storage.savePlaylists(next));
  }

  void updateApiVault(ApiVault nextVault) {
    state = state.copyWith(apiVault: nextVault);
    unawaited(_storage.saveApiVault(nextVault));
  }

  void clearApiVault() {
    const clean = ApiVault();
    state = state.copyWith(apiVault: clean);
    unawaited(_storage.saveApiVault(clean));
  }
}

final libraryProvider = NotifierProvider<LibraryNotifier, LibraryState>(LibraryNotifier.new);
