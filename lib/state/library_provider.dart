import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/diag_log.dart';
import '../core/format_utils.dart';
import '../engine/vibe_engine.dart';
import '../models/music_models.dart';
import '../services/account_db.dart';
import '../services/music_apis.dart';
import '../services/seed_catalog.dart';
import '../services/semantic_search_engine.dart';
import '../services/storage_service.dart';
import 'app_providers.dart';
import 'auth_provider.dart';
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
    this.correctedSearchQuery,
    required this.searchResults,
    this.searchSuggestions = const [],
    this.searchPlaylists = const [],
    required this.isSearching,
    required this.isLoadingCatalog,
    this.matchedArtistProfile,
    this.isLoadingArtistProfile = false,
    this.exploreCategories = const [],
    this.homeShelves = const [],
    this.isLoadingHomeShelves = false,
    this.localTracks = const [],
    this.hasLocalAudioPermission = false,
    this.isScanningLocalAudio = false,
    this.cachedEntries = const [],
    this.cachedTotalBytes = 0,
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
  final String? correctedSearchQuery;
  final List<Track> searchResults;
  final List<String> searchSuggestions;
  final List<RemotePlaylistSummary> searchPlaylists;
  final bool isSearching;
  final bool isLoadingCatalog;
  final ArtistProfileInfo? matchedArtistProfile;
  final bool isLoadingArtistProfile;
  final List<ExploreCategory> exploreCategories;
  final List<HomeShelf> homeShelves;
  final bool isLoadingHomeShelves;
  final List<Track> localTracks;
  final bool hasLocalAudioPermission;
  final bool isScanningLocalAudio;
  final List<CachedAudioEntry> cachedEntries;
  final int cachedTotalBytes;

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
    String? correctedSearchQuery,
    bool clearCorrectedSearchQuery = false,
    List<Track>? searchResults,
    List<String>? searchSuggestions,
    List<RemotePlaylistSummary>? searchPlaylists,
    bool? isSearching,
    bool? isLoadingCatalog,
    ArtistProfileInfo? matchedArtistProfile,
    bool clearMatchedArtistProfile = false,
    bool? isLoadingArtistProfile,
    List<ExploreCategory>? exploreCategories,
    List<HomeShelf>? homeShelves,
    bool? isLoadingHomeShelves,
    List<Track>? localTracks,
    bool? hasLocalAudioPermission,
    bool? isScanningLocalAudio,
    List<CachedAudioEntry>? cachedEntries,
    int? cachedTotalBytes,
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
      correctedSearchQuery: clearCorrectedSearchQuery
          ? null
          : (correctedSearchQuery ?? this.correctedSearchQuery),
      searchResults: searchResults ?? this.searchResults,
      searchSuggestions: searchSuggestions ?? this.searchSuggestions,
      searchPlaylists: searchPlaylists ?? this.searchPlaylists,
      isSearching: isSearching ?? this.isSearching,
      isLoadingCatalog: isLoadingCatalog ?? this.isLoadingCatalog,
      matchedArtistProfile: clearMatchedArtistProfile
          ? null
          : (matchedArtistProfile ?? this.matchedArtistProfile),
      isLoadingArtistProfile: isLoadingArtistProfile ?? this.isLoadingArtistProfile,
      exploreCategories: exploreCategories ?? this.exploreCategories,
      homeShelves: homeShelves ?? this.homeShelves,
      isLoadingHomeShelves: isLoadingHomeShelves ?? this.isLoadingHomeShelves,
      localTracks: localTracks ?? this.localTracks,
      hasLocalAudioPermission: hasLocalAudioPermission ?? this.hasLocalAudioPermission,
      isScanningLocalAudio: isScanningLocalAudio ?? this.isScanningLocalAudio,
      cachedEntries: cachedEntries ?? this.cachedEntries,
      cachedTotalBytes: cachedTotalBytes ?? this.cachedTotalBytes,
    );
  }
}

List<Track> _computeHomeTracks(
  List<Track> catalog,
  TasteProfile taste,
  MoodId mood, {
  bool hideExplicit = false,
  bool studioAudioOnly = false,
  double energyBias = 0.0,
}) {
  final ytAndLocal = catalog
      .where(
        (t) =>
            (t.source == MusicProviderId.youtube || t.source == MusicProviderId.local) &&
            t.streamType != StreamType.none &&
            (!hideExplicit || !t.explicit) &&
            !isTrackBlocked(t, taste),
      )
      .toList();
  final playable = ytAndLocal.isNotEmpty
      ? ytAndLocal
      : catalog
          .where(
            (t) =>
                t.source != MusicProviderId.seed &&
                t.source != MusicProviderId.itunes &&
                t.streamType != StreamType.none &&
                (!hideExplicit || !t.explicit) &&
                !isTrackBlocked(t, taste),
          )
          .toList();
  return rankRecommendations(
    playable,
    taste,
    limit: 24,
    maxPerArtist: 3,
    moodFilter: mood,
    studioAudioOnly: studioAudioOnly,
    energyBias: energyBias,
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
  bool _disposed = false;

  bool get _hideExplicit => ref.read(settingsProvider).hideExplicit;

  @override
  LibraryState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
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
    ref.listen<bool>(
      settingsProvider.select((s) => s.studioAudioOnly),
      (prev, next) {
        if (prev != next) {
          _applyDiscoveryRules();
        }
      },
    );

    final taste = _storage.loadTasteProfile();
    final vault = _storage.loadApiVault();
    final rawPlaylists = _storage.loadPlaylists();
    final rawCatalog = _storage.loadSavedTracks();
    final hydrated = _hydratePlaylistsAndCatalog(rawPlaylists, rawCatalog);
    final playlists = hydrated.playlists;
    final catalog = hydrated.catalog;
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
      if (_disposed) return;
      loadDiscovery(taste.preferredMood);
      if (initialRecent.isNotEmpty) {
        unawaited(ref.read(historyStorageProvider).migrateFromRecentTracks(initialRecent));
      }
      unawaited(refreshOfflineCache());
      unawaited(initLocalMusicIfPermitted());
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

  List<Track> _prioritizeProtectedTracks(List<Track> tracks) {
    final protectedIds = <String>{
      ...state.tasteProfile.likedTrackIds,
      ...state.tasteProfile.recentTrackIds,
      for (final pl in state.playlists) ...pl.trackIds,
    };
    if (protectedIds.isEmpty) return tracks;
    final protected = <Track>[];
    final rest = <Track>[];
    for (final t in tracks) {
      if (protectedIds.contains(t.id)) {
        protected.add(t);
      } else {
        rest.add(t);
      }
    }
    return [...protected, ...rest];
  }

  ({List<Playlist> playlists, List<Track> catalog}) _hydratePlaylistsAndCatalog(
    List<Playlist> rawPlaylists,
    List<Track> rawCatalog,
  ) {
    final embeddedTracks = <Track>[
      for (final pl in rawPlaylists) ...pl.tracks,
    ];
    final catalog = embeddedTracks.isEmpty
        ? rawCatalog
        : _mergeTracks(rawCatalog, embeddedTracks).merged;
    final byId = {for (final t in catalog) t.id: t};

    final hydratedPlaylists = rawPlaylists.map((pl) {
      final embeddedById = {for (final t in pl.tracks) t.id: t};
      final resolved = <Track>[];
      final seen = <String>{};
      for (final id in pl.trackIds) {
        final found = byId[id] ?? embeddedById[id];
        if (found != null && seen.add(id)) {
          resolved.add(found);
        }
      }
      for (final t in pl.tracks) {
        if (seen.add(t.id)) {
          resolved.add(t);
        }
      }
      if (resolved.length == pl.tracks.length && pl.tracks.isNotEmpty) {
        return pl;
      }
      return pl.copyWith(tracks: resolved);
    }).toList(growable: false);

    return (playlists: hydratedPlaylists, catalog: catalog);
  }

  void _scheduleTracksSave(List<Track> tracks) {
    _catalogSaveDebounce?.cancel();
    _catalogSaveDebounce = Timer(const Duration(milliseconds: 900), () {
      unawaited(_storage.saveTracksCache(_prioritizeProtectedTracks(tracks)));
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
      if (t.streamType == StreamType.none ||
          t.source == MusicProviderId.seed ||
          t.source == MusicProviderId.itunes) {
        continue;
      }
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
    final rawPlaylists = _storage.loadPlaylists();
    final rawCatalog = _storage.loadSavedTracks();
    final hydrated = _hydratePlaylistsAndCatalog(rawPlaylists, rawCatalog);
    final playlists = hydrated.playlists;
    final catalog = hydrated.catalog;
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

  Future<void> loadDiscovery(MoodId mood, {bool forceRefresh = false}) async {
    if (_disposed) return;
    final hasCachedLive = state.catalog.any((t) => t.source != MusicProviderId.seed);
    if ((!hasCachedLive || forceRefresh) && !state.isLoadingCatalog) {
      state = state.copyWith(isLoadingCatalog: true);
    }
    final tracks = await _api.fetchDiscoveryTracks(mood);
    if (_disposed) return;
    registerTracks(tracks);
    if (state.isLoadingCatalog) {
      state = state.copyWith(isLoadingCatalog: false);
    }
    await refreshExploreAndHomeShelves();
  }

  Future<void> refreshLibraryView() async {
    reloadFromStorage();
    await Future.wait([
      refreshOfflineCache(),
      ref.read(authProvider.notifier).syncNow(),
    ]);
  }

  Future<void> refreshExploreAndHomeShelves() async {
    if (_disposed) return;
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
      if (_disposed) return;
      final cats = results[0] as List<ExploreCategory>;
      final shelves = results[1] as List<HomeShelf>;
      state = state.copyWith(
        exploreCategories: cats,
        homeShelves: shelves,
        isLoadingHomeShelves: false,
      );
    } catch (_) {
      if (!_disposed) {
        state = state.copyWith(isLoadingHomeShelves: false);
      }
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
    if (nq.length < 2 || nq.contains(' lyrics')) return null;
    final qTokens = nq.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList(growable: false);
    if (qTokens.length >= 4) return null;
    if (MusicApiService.isSemanticOrLyricQuery(query, results)) return null;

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
          if (na.isEmpty || MusicApiService.isNoisyChannelVariant(rawArtist, query)) {
            continue;
          }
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
    if (exactSongScore >= 14 && bestExact < 2) return null;
    return displayNames[bestEntry.key];
  }

  void retrySearch(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    setSearchQuery(query, immediate: true);
  }

  void setSearchQuery(String query, {bool immediate = false}) {
    _searchDebounce?.cancel();
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      _searchRequestSeq++;
      _rawSearchResults = const [];
      if (state.searchQuery.isNotEmpty ||
          state.searchResults.isNotEmpty ||
          state.searchSuggestions.isNotEmpty ||
          state.searchPlaylists.isNotEmpty ||
          state.correctedSearchQuery != null ||
          state.isSearching ||
          state.matchedArtistProfile != null ||
          state.isLoadingArtistProfile) {
        state = state.copyWith(
          searchQuery: '',
          searchResults: const [],
          searchSuggestions: const [],
          searchPlaylists: const [],
          clearCorrectedSearchQuery: true,
          isSearching: false,
          clearMatchedArtistProfile: true,
          isLoadingArtistProfile: false,
        );
      }
      return;
    }

    final initialPool = _api.isNativeAvailable
        ? (_hideExplicit
            ? state.localTracks.where((t) => !t.explicit).toList(growable: false)
            : state.localTracks)
        : (_hideExplicit
            ? state.catalog.where((t) => !t.explicit).toList(growable: false)
            : state.catalog);
    final instantHybrid = SemanticSearchEngine.analyzeAndRank(
      query: trimmed,
      tracks: initialPool,
      userPlaylists: state.playlists,
      exploreCategories: state.exploreCategories,
      tasteProfile: state.tasteProfile,
    );
    final nqInstant = normalizeText(trimmed);
    final instantSuggestions = _api.isNativeAvailable
        ? <String>{
            for (final r in state.recentSearches)
              if (normalizeText(r).contains(nqInstant)) r.trim(),
            ...instantHybrid.suggestions,
          }.take(5).toList(growable: false)
        : instantHybrid.suggestions;
    final instantPlaylists = _matchingLocalPlaylists(trimmed);
    state = state.copyWith(
      searchQuery: query,
      correctedSearchQuery: instantHybrid.correctedQuery,
      clearCorrectedSearchQuery: instantHybrid.correctedQuery == null,
      searchSuggestions: instantSuggestions,
      searchPlaylists: instantPlaylists,
    );

    final seq = ++_searchRequestSeq;
    _searchDebounce = Timer(
      immediate ? Duration.zero : const Duration(milliseconds: 130),
      () async {
      state = state.copyWith(
        searchQuery: query,
        isSearching: true,
        clearMatchedArtistProfile: true,
        isLoadingArtistProfile: false,
      );

      final backendUrl = state.apiVault.backendUrl.trim();
      final suggestionsFuture = _api.fetchSearchSuggestions(
        trimmed,
        recentSearches: state.recentSearches,
        catalog: _api.isNativeAvailable ? state.localTracks : state.catalog,
      );
      unawaited(
        suggestionsFuture.then((suggestions) {
          if (seq != _searchRequestSeq || suggestions.isEmpty) return;
          state = state.copyWith(
            searchSuggestions: suggestions.take(5).toList(growable: false),
          );
        }),
      );

      final tracksFuture = _api.searchAllMusic(trimmed);
      final backendFuture = backendUrl.isNotEmpty
          ? _api.fetchBackendInstantSearch(backendUrl, trimmed)
          : Future<({String? correctedQuery, List<Track> tracks})>.value(
              (correctedQuery: null, tracks: const <Track>[]),
            );

      final (results, suggestions) = await (tracksFuture, suggestionsFuture).wait;
      if (seq != _searchRequestSeq) return;

      var effectiveRemoteResults = results;
      // If initial search returned zero tracks, automatically retry once with
      // the spell-corrected query when available.
      if (effectiveRemoteResults.isEmpty) {
        final fallbackQuery = _api.peekCorrectedSearchQuery(trimmed) ?? instantHybrid.correctedQuery;
        if (fallbackQuery != null &&
            fallbackQuery.trim().isNotEmpty &&
            normalizeText(fallbackQuery) != normalizeText(trimmed)) {
          DiagLog.instance.info('search', 'Empty for "$trimmed", retrying "$fallbackQuery"');
          final retried = await _api.searchAllMusic(fallbackQuery.trim());
          if (seq != _searchRequestSeq) return;
          if (retried.isNotEmpty) {
            effectiveRemoteResults = retried;
          }
        }
        if (effectiveRemoteResults.isEmpty) {
          DiagLog.instance.warn('search', 'No remote tracks for "$trimmed"');
        }
      }

      final nqRemote = normalizeText(trimmed);
      final seenKeys = <String>{};
      final combinedResults = <Track>[];
      void addResultTrack(Track t) {
        if (t.source == MusicProviderId.seed || t.source == MusicProviderId.itunes) return;
        final key = '${normalizeText(t.title)}::${normalizeText(t.artist)}';
        if (seenKeys.add(key)) {
          combinedResults.add(t);
        }
      }

      for (final t in effectiveRemoteResults) {
        addResultTrack(t);
      }
      if (nqRemote.isNotEmpty) {
        for (final t in state.localTracks) {
          if (normalizeText(t.title).contains(nqRemote) ||
              normalizeText(t.artist).contains(nqRemote)) {
            addResultTrack(t);
          }
        }
      }
      _rawSearchResults = combinedResults;
      registerTracks(combinedResults);

      final visibleResults = _hideExplicit
          ? combinedResults.where((t) => !t.explicit).toList(growable: false)
          : combinedResults;
      final artistCandidate = _detectMatchedArtist(trimmed, visibleResults, state.catalog);
      final rankPool = _api.isNativeAvailable
          ? (_hideExplicit
              ? [...visibleResults, ...state.localTracks.where((t) => !t.explicit)]
              : [...visibleResults, ...state.localTracks])
          : (_hideExplicit
              ? [...visibleResults, ...state.catalog.where((t) => !t.explicit)]
              : [...visibleResults, ...state.catalog]);

      final refreshedHybrid = SemanticSearchEngine.analyzeAndRank(
        query: trimmed,
        tracks: rankPool,
        userPlaylists: state.playlists,
        exploreCategories: state.exploreCategories,
        tasteProfile: state.tasteProfile,
      );
      final nativeCorrected = _api.peekCorrectedSearchQuery(trimmed);
      final resolvedQuery = nativeCorrected ?? refreshedHybrid.correctedQuery;
      final mergedSuggestions = _api.isNativeAvailable
          ? suggestions.take(5).toList(growable: false)
          : <String>{
              ...suggestions,
              ...refreshedHybrid.suggestions,
            }.take(5).toList(growable: false);

      final localMatchedPlaylists = _matchingLocalPlaylists(trimmed);
      state = state.copyWith(
        searchQuery: query,
        searchResults: visibleResults,
        searchSuggestions: mergedSuggestions,
        searchPlaylists: localMatchedPlaylists,
        correctedSearchQuery: resolvedQuery,
        clearCorrectedSearchQuery: resolvedQuery == null,
        isSearching: false,
        isLoadingArtistProfile: artistCandidate != null,
      );

      // Hydrate playlists (reuses Innertube search summary cache if >=4 playlists returned)
      // and optional backend instant results in parallel without blocking song rendering.
      final (remotePlaylists, backendInstant) = await (
        _api.searchPlaylists(trimmed),
        backendFuture,
      ).wait;
      if (seq != _searchRequestSeq) return;

      final combinedPlaylists = _mergeSearchPlaylists(localMatchedPlaylists, remotePlaylists);
      final backendAdditions = backendInstant.tracks;
      if (backendAdditions.isNotEmpty) {
        final mergedWithBackend = <Track>[...backendAdditions, ...combinedResults];
        final backendDedupKeys = <String>{};
        final nextCombined = <Track>[];
        for (final t in mergedWithBackend) {
          if (t.source == MusicProviderId.seed || t.source == MusicProviderId.itunes) continue;
          final key = '${normalizeText(t.title)}::${normalizeText(t.artist)}';
          if (backendDedupKeys.add(key)) nextCombined.add(t);
        }
        _rawSearchResults = nextCombined;
        registerTracks(nextCombined);
        final nextVisible = _hideExplicit
            ? nextCombined.where((t) => !t.explicit).toList(growable: false)
            : nextCombined;
        state = state.copyWith(
          searchResults: nextVisible,
          searchPlaylists: combinedPlaylists,
          correctedSearchQuery: backendInstant.correctedQuery ?? resolvedQuery,
          clearCorrectedSearchQuery: (backendInstant.correctedQuery ?? resolvedQuery) == null,
        );
      } else if (combinedPlaylists.length != localMatchedPlaylists.length) {
        state = state.copyWith(searchPlaylists: combinedPlaylists);
      }

      if (artistCandidate != null) {
        final profile = await _api.fetchArtistProfile(
          artistCandidate,
          catalogFallback: [..._rawSearchResults, ...state.catalog],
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

  /// Fetches a deeper page of search results (up to 40 tracks) and appends
  /// unique tracks without clearing existing results.
  Future<void> loadMoreSearchResults() async {
    final q = state.searchQuery.trim();
    if (q.isEmpty || state.isSearching) return;
    final seq = _searchRequestSeq;
    state = state.copyWith(isSearching: true);
    try {
      final more = await _api.searchMoreMusic(q, limit: 40);
      if (seq != _searchRequestSeq) return;
      final seenKeys = <String>{
        for (final t in _rawSearchResults)
          '${normalizeText(t.title)}::${normalizeText(t.artist)}',
      };
      final merged = <Track>[..._rawSearchResults];
      for (final t in more) {
        if (t.source == MusicProviderId.seed || t.source == MusicProviderId.itunes) continue;
        final key = '${normalizeText(t.title)}::${normalizeText(t.artist)}';
        if (seenKeys.add(key)) merged.add(t);
      }
      _rawSearchResults = merged;
      registerTracks(merged);
      final visible = _hideExplicit
          ? merged.where((t) => !t.explicit).toList(growable: false)
          : merged;
      state = state.copyWith(searchResults: visible, isSearching: false);
    } catch (e) {
      DiagLog.instance.warn('search', 'loadMore failed: $e');
      if (seq == _searchRequestSeq) {
        state = state.copyWith(isSearching: false);
      }
    }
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
    ref.read(authProvider.notifier).scheduleSyncFromLibrary();
  }

  void _applyDiscoveryRules() {
    final s = ref.read(settingsProvider);
    state = state.copyWith(
      homeTracks: _computeHomeTracks(
        state.catalog,
        state.tasteProfile,
        state.activeMood,
        hideExplicit: s.hideExplicit,
        studioAudioOnly: s.studioAudioOnly,
        energyBias: s.autoplayEnergyBias,
      ),
    );
  }

  void blockArtist(String artistName) {
    final clean = artistName.trim();
    if (clean.isEmpty) return;
    final norm = normalizeText(clean);
    final prev = state.tasteProfile.blockedArtists;
    if (prev.any((a) => normalizeText(a) == norm)) return;
    final nextTaste = state.tasteProfile.copyWith(
      blockedArtists: [...prev, clean],
    );
    state = state.copyWith(tasteProfile: nextTaste);
    _applyDiscoveryRules();
    unawaited(_storage.saveTasteProfile(nextTaste));
    ref.read(authProvider.notifier).scheduleSyncFromLibrary();
  }

  void unblockArtist(String artistName) {
    final norm = normalizeText(artistName);
    final nextArtists = state.tasteProfile.blockedArtists
        .where((a) => normalizeText(a) != norm)
        .toList(growable: false);
    final nextTaste = state.tasteProfile.copyWith(blockedArtists: nextArtists);
    state = state.copyWith(tasteProfile: nextTaste);
    _applyDiscoveryRules();
    unawaited(_storage.saveTasteProfile(nextTaste));
    ref.read(authProvider.notifier).scheduleSyncFromLibrary();
  }

  void addBlockedKeyword(String keyword) {
    final clean = keyword.trim();
    if (clean.isEmpty) return;
    final norm = normalizeText(clean);
    final prev = state.tasteProfile.blockedKeywords;
    if (prev.any((k) => normalizeText(k) == norm)) return;
    final nextTaste = state.tasteProfile.copyWith(
      blockedKeywords: [...prev, clean],
    );
    state = state.copyWith(tasteProfile: nextTaste);
    _applyDiscoveryRules();
    unawaited(_storage.saveTasteProfile(nextTaste));
    ref.read(authProvider.notifier).scheduleSyncFromLibrary();
  }

  void removeBlockedKeyword(String keyword) {
    final norm = normalizeText(keyword);
    final nextKeywords = state.tasteProfile.blockedKeywords
        .where((k) => normalizeText(k) != norm)
        .toList(growable: false);
    final nextTaste = state.tasteProfile.copyWith(blockedKeywords: nextKeywords);
    state = state.copyWith(tasteProfile: nextTaste);
    _applyDiscoveryRules();
    unawaited(_storage.saveTasteProfile(nextTaste));
    ref.read(authProvider.notifier).scheduleSyncFromLibrary();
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
      tracks: initialTrack != null ? [initialTrack] : const [],
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    final next = [...state.playlists, created];
    state = state.copyWith(playlists: next);
    unawaited(_storage.savePlaylists(next));
    ref.read(authProvider.notifier).scheduleSyncFromLibrary();
    return created;
  }

  Playlist createPlaylistWithTracks(
    String name,
    List<Track> tracks, {
    String description = 'Created in RiVibe',
  }) {
    if (tracks.isNotEmpty) registerTracks(tracks);
    final seen = <String>{};
    final ids = <String>[];
    final cleanTracks = <Track>[];
    for (final t in tracks) {
      if (t.id.isNotEmpty && seen.add(t.id)) {
        ids.add(t.id);
        cleanTracks.add(t);
      }
    }
    final cover = cleanTracks.firstWhere((t) => t.artworkUrl.isNotEmpty, orElse: () => const Track(
      id: '',
      title: '',
      artist: '',
      album: '',
      artworkUrl: '',
      streamType: StreamType.none,
      durationSec: 0,
      genres: [],
      moods: [],
      source: MusicProviderId.seed,
    )).artworkUrl;
    final created = Playlist(
      id: 'pl-${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? 'Untitled Playlist' : name.trim(),
      description: description.trim().isEmpty ? 'Created in RiVibe' : description.trim(),
      coverUrl: cover,
      trackIds: ids,
      tracks: cleanTracks,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    final next = [...state.playlists, created];
    state = state.copyWith(playlists: next);
    unawaited(_storage.savePlaylists(next));
    unawaited(_storage.saveTracksCache(_prioritizeProtectedTracks(state.catalog)));
    ref.read(authProvider.notifier).scheduleSyncFromLibrary();
    return created;
  }

  void deletePlaylist(String playlistId) {
    final target = state.playlists.where((p) => p.id == playlistId).firstOrNull;
    if (target == null || target.isSystem) return;
    final next = state.playlists.where((p) => p.id != playlistId).toList();
    state = state.copyWith(playlists: next);
    unawaited(_storage.savePlaylists(next));
    ref.read(authProvider.notifier).scheduleSyncFromLibrary();
  }

  void addTrackToPlaylist(String playlistId, Track track) {
    registerTracks([track]);
    final next = state.playlists.map((pl) {
      if (pl.id != playlistId || pl.trackIds.contains(track.id)) return pl;
      final nextTracks = pl.tracks.any((t) => t.id == track.id)
          ? pl.tracks
          : [...pl.tracks, track];
      return pl.copyWith(
        coverUrl: pl.coverUrl.isNotEmpty ? pl.coverUrl : track.artworkUrl,
        trackIds: [...pl.trackIds, track.id],
        tracks: nextTracks,
      );
    }).toList();
    state = state.copyWith(playlists: next);
    unawaited(_storage.savePlaylists(next));
    unawaited(_storage.saveTracksCache(_prioritizeProtectedTracks(state.catalog)));
    ref.read(authProvider.notifier).scheduleSyncFromLibrary();
  }

  void removeTrackFromPlaylist(String playlistId, String trackId) {
    final next = state.playlists.map((pl) {
      if (pl.id != playlistId) return pl;
      return pl.copyWith(
        trackIds: pl.trackIds.where((id) => id != trackId).toList(),
        tracks: pl.tracks.where((t) => t.id != trackId).toList(),
      );
    }).toList();
    state = state.copyWith(playlists: next);
    unawaited(_storage.savePlaylists(next));
    ref.read(authProvider.notifier).scheduleSyncFromLibrary();
  }

  void reorderPlaylistTracks(String playlistId, int oldIndex, int newIndex) {
    if (oldIndex == newIndex || oldIndex < 0 || newIndex < 0) return;

    if (playlistId == 'pl-liked') {
      final currentIds = List<String>.from(state.tasteProfile.likedTrackIds);
      if (oldIndex >= currentIds.length || newIndex >= currentIds.length) return;
      final moved = currentIds.removeAt(oldIndex);
      currentIds.insert(newIndex, moved);
      final nextTaste = state.tasteProfile.copyWith(likedTrackIds: currentIds);
      final nextPlaylists = state.playlists.map((pl) {
        if (pl.id != 'pl-liked') return pl;
        return pl.copyWith(trackIds: currentIds);
      }).toList();
      final trackById = {for (final t in state.catalog) t.id: t};
      state = state.copyWith(
        tasteProfile: nextTaste,
        playlists: nextPlaylists,
        likedTracks: _computeIdsToTracks(currentIds, trackById),
      );
      unawaited(_storage.saveTasteProfile(nextTaste));
      unawaited(_storage.savePlaylists(nextPlaylists));
      ref.read(authProvider.notifier).scheduleSyncFromLibrary();
      return;
    }

    final next = state.playlists.map((pl) {
      if (pl.id != playlistId) return pl;
      if (oldIndex >= pl.trackIds.length || newIndex >= pl.trackIds.length) {
        return pl;
      }
      final ids = List<String>.from(pl.trackIds);
      final movedId = ids.removeAt(oldIndex);
      ids.insert(newIndex, movedId);

      List<Track> reorderedTracks = pl.tracks;
      if (pl.tracks.length == pl.trackIds.length) {
        final copy = List<Track>.from(pl.tracks);
        final movedTrack = copy.removeAt(oldIndex);
        copy.insert(newIndex, movedTrack);
        reorderedTracks = copy;
      }
      return pl.copyWith(trackIds: ids, tracks: reorderedTracks);
    }).toList();
    state = state.copyWith(playlists: next);
    unawaited(_storage.savePlaylists(next));
    ref.read(authProvider.notifier).scheduleSyncFromLibrary();
  }

  void applyAccountSnapshot(AccountSnapshot snapshot) {
    if (snapshot.tracks.isNotEmpty) {
      registerTracks(snapshot.tracks);
    }

    final mergedLikedIds = <String>[
      ...snapshot.tasteProfile.likedTrackIds,
      ...state.tasteProfile.likedTrackIds.where(
        (id) => !snapshot.tasteProfile.likedTrackIds.contains(id),
      ),
    ];

    final byId = <String, Playlist>{};
    for (final pl in snapshot.playlists) {
      if (pl.id != 'pl-liked') {
        byId[pl.id] = pl;
      }
    }
    for (final pl in state.playlists) {
      if (pl.id == 'pl-liked') continue;
      final existing = byId[pl.id];
      if (existing == null) {
        byId[pl.id] = pl;
      } else {
        final mergedTrackIds = <String>[
          ...existing.trackIds,
          ...pl.trackIds.where((id) => !existing.trackIds.contains(id)),
        ];
        byId[pl.id] = existing.copyWith(trackIds: mergedTrackIds);
      }
    }

    final mergedTaste = TasteProfile(
      genreWeights: {...snapshot.tasteProfile.genreWeights, ...state.tasteProfile.genreWeights},
      artistWeights: {...snapshot.tasteProfile.artistWeights, ...state.tasteProfile.artistWeights},
      moodWeights: {...snapshot.tasteProfile.moodWeights, ...state.tasteProfile.moodWeights},
      likedTrackIds: mergedLikedIds,
      dislikedTrackIds: {
        ...snapshot.tasteProfile.dislikedTrackIds,
        ...state.tasteProfile.dislikedTrackIds,
      }.toList(growable: false),
      recentTrackIds: [
        ...state.tasteProfile.recentTrackIds,
        ...snapshot.tasteProfile.recentTrackIds.where(
          (id) => !state.tasteProfile.recentTrackIds.contains(id),
        ),
      ].take(60).toList(growable: false),
      playCounts: {...snapshot.tasteProfile.playCounts, ...state.tasteProfile.playCounts},
      seedArtists: {
        ...snapshot.tasteProfile.seedArtists,
        ...state.tasteProfile.seedArtists,
      }.take(30).toList(growable: false),
      preferredMood: snapshot.tasteProfile.preferredMood,
      blockedTrackIds: {
        ...snapshot.tasteProfile.blockedTrackIds,
        ...state.tasteProfile.blockedTrackIds,
      }.toList(growable: false),
      blockedArtists: {
        ...snapshot.tasteProfile.blockedArtists,
        ...state.tasteProfile.blockedArtists,
      }.toList(growable: false),
      blockedKeywords: {
        ...snapshot.tasteProfile.blockedKeywords,
        ...state.tasteProfile.blockedKeywords,
      }.toList(growable: false),
    );

    final trackById = {for (final t in state.catalog) t.id: t};
    final likedPlaylist = Playlist(
      id: 'pl-liked',
      name: 'Liked Songs',
      description: 'Tracks you hearted',
      coverUrl: mergedLikedIds.isNotEmpty ? (trackById[mergedLikedIds.first]?.artworkUrl ?? '') : '',
      trackIds: mergedLikedIds,
      createdAt: 0,
      isSystem: true,
    );

    final mergedRawPlaylists = [likedPlaylist, ...byId.values];
    final prevCatalogLength = state.catalog.length;
    final hydrated = _hydratePlaylistsAndCatalog(mergedRawPlaylists, state.catalog);
    final mergedPlaylists = hydrated.playlists;
    final updatedCatalog = hydrated.catalog;
    final hydratedById = {for (final t in updatedCatalog) t.id: t};
    state = state.copyWith(
      tasteProfile: mergedTaste,
      playlists: mergedPlaylists,
      catalog: updatedCatalog,
      homeTracks: _computeHomeTracks(
        updatedCatalog,
        mergedTaste,
        state.activeMood,
        hideExplicit: _hideExplicit,
      ),
      likedTracks: _computeIdsToTracks(mergedLikedIds, hydratedById),
      recentTracks: _computeIdsToTracks(mergedTaste.recentTrackIds, hydratedById),
    );
    unawaited(_storage.saveTasteProfile(mergedTaste));
    unawaited(_storage.savePlaylists(mergedPlaylists));
    if (updatedCatalog.length != prevCatalogLength) {
      _scheduleTracksSave(updatedCatalog);
    }
  }

  void resetForSignedOutSession() {
    const cleanTaste = TasteProfile();
    final cleanPlaylists = List<Playlist>.from(defaultPlaylists);
    state = state.copyWith(
      tasteProfile: cleanTaste,
      playlists: cleanPlaylists,
      homeTracks: _computeHomeTracks(
        state.catalog,
        cleanTaste,
        state.activeMood,
        hideExplicit: _hideExplicit,
      ),
      likedTracks: const [],
      recentTracks: const [],
    );
    unawaited(_storage.saveTasteProfile(cleanTaste));
    unawaited(_storage.savePlaylists(cleanPlaylists));
  }

  Future<void> initLocalMusicIfPermitted() async {
    final bridge = ref.read(nativeAudioBridgeProvider);
    final granted = await bridge.hasLocalAudioPermission();
    state = state.copyWith(hasLocalAudioPermission: granted);
    if (granted) {
      await refreshLocalMusic();
    }
  }

  Future<bool> requestAndScanLocalMusic() async {
    final bridge = ref.read(nativeAudioBridgeProvider);
    var granted = await bridge.hasLocalAudioPermission();
    if (!granted) {
      granted = await bridge.requestLocalAudioPermission();
    }
    state = state.copyWith(hasLocalAudioPermission: granted);
    if (!granted) return false;
    await refreshLocalMusic();
    return true;
  }

  Future<void> refreshLocalMusic() async {
    if (state.isScanningLocalAudio) return;
    state = state.copyWith(isScanningLocalAudio: true);
    try {
      final scanned = await ref.read(nativeAudioBridgeProvider).scanLocalAudio(limit: 500);
      if (scanned.isNotEmpty) {
        registerTracks(scanned);
      }
      state = state.copyWith(
        localTracks: scanned,
        isScanningLocalAudio: false,
      );
    } catch (_) {
      state = state.copyWith(isScanningLocalAudio: false);
    }
  }

  Future<void> refreshOfflineCache() async {
    try {
      final summary = await ref.read(nativeAudioBridgeProvider).getOfflineCacheSummary();
      final cachedTracks = summary.entries.map((e) => e.toTrack()).toList(growable: false);
      if (cachedTracks.isNotEmpty) {
        registerTracks(cachedTracks);
      }
      state = state.copyWith(
        cachedEntries: summary.entries,
        cachedTotalBytes: summary.totalBytes,
      );
    } catch (_) {}
  }

  Future<void> toggleCachedPin(String trackId, bool pinned) async {
    await ref.read(nativeAudioBridgeProvider).setCachedTrackPinned(trackId, pinned);
    await refreshOfflineCache();
  }

  Future<void> removeCachedTrack(String trackId) async {
    await ref.read(nativeAudioBridgeProvider).removeCachedTrack(trackId);
    await refreshOfflineCache();
  }

  Future<void> clearOfflineCache() async {
    await ref.read(nativeAudioBridgeProvider).clearOfflineAudioCache();
    state = state.copyWith(cachedEntries: const [], cachedTotalBytes: 0);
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

  List<RemotePlaylistSummary> _matchingLocalPlaylists(String query) {
    final nq = normalizeText(query);
    if (nq.isEmpty) return const [];
    final tokens = nq.split(RegExp(r'\s+')).where((t) => t.length >= 2).toList(growable: false);
    final matches = <RemotePlaylistSummary>[];
    final seen = <String>{};

    bool textMatches(String raw) {
      final norm = normalizeText(raw);
      if (norm.contains(nq)) return true;
      return tokens.isNotEmpty && tokens.every(norm.contains);
    }

    for (final pl in state.playlists) {
      final searchableDesc = (pl.description == 'Created in RiVibe' ||
              pl.description == 'Imported into RiVibe' ||
              pl.description == 'Tracks you liked across RiVibe.')
          ? ''
          : pl.description;
      if (!textMatches('${pl.name} $searchableDesc')) continue;
      if (!seen.add('local:${pl.id}')) continue;
      matches.add(
        RemotePlaylistSummary(
          id: 'local-${pl.id}',
          title: pl.name,
          subtitle: '${pl.trackIds.length} songs · Your Playlist',
          artworkUrl: pl.coverUrl,
          browseId: 'local-pl:${pl.id}',
          itemType: 'playlist',
        ),
      );
    }

    for (final shelf in state.homeShelves) {
      for (final item in shelf.items) {
        if (item.itemType == 'track') continue;
        if (!MusicApiService.isPlaylistSummary(item)) continue;
        if (!textMatches('${item.title} ${item.subtitle}')) continue;
        final key = item.playlistId.isNotEmpty
            ? item.playlistId
            : (item.browseId.isNotEmpty ? item.browseId : item.id);
        if (key.isEmpty || !seen.add(key)) continue;
        matches.add(item);
      }
    }
    return matches.take(16).toList(growable: false);
  }

  static List<RemotePlaylistSummary> _mergeSearchPlaylists(
    List<RemotePlaylistSummary> local,
    List<RemotePlaylistSummary> remote,
  ) {
    final merged = <RemotePlaylistSummary>[];
    final seen = <String>{};
    for (final item in [...local, ...remote]) {
      final key = item.playlistId.isNotEmpty
          ? item.playlistId
          : (item.browseId.isNotEmpty ? item.browseId : item.id);
      if (key.isEmpty || !seen.add(key)) continue;
      merged.add(item);
      if (merged.length >= 16) break;
    }
    return merged;
  }
}

final libraryProvider = NotifierProvider<LibraryNotifier, LibraryState>(LibraryNotifier.new);
