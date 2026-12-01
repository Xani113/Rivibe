import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';

@immutable
class TrackMenuTarget {
  const TrackMenuTarget({
    required this.track,
    this.queueIndex,
    this.onPlayOverride,
    this.onRemoveFromPlaylist,
  });

  final Track track;
  final int? queueIndex;
  final void Function(Track track)? onPlayOverride;
  final void Function(String trackId)? onRemoveFromPlaylist;
}

@immutable
class ArtistInfoTarget {
  const ArtistInfoTarget({required this.artistQuery, this.seedTrack});
  final String artistQuery;
  final Track? seedTrack;
}

@immutable
class OverlayState {
  const OverlayState({
    this.activeTab = AppTab.home,
    this.activePlaylistId,
    this.librarySubTab = 'playlists',
    this.settingsOpen = false,
    this.nowPlayingOpen = false,
    this.nowPlayingTab = 'queue',
    this.nowPlayingExpanded = false,
    this.trackMenu,
    this.artistInfo,
    this.activeCategory,
    this.activeRemotePlaylist,
  });

  final AppTab activeTab;
  final String? activePlaylistId;
  final String librarySubTab; // 'playlists' | 'liked' | 'local' | 'cached'
  final bool settingsOpen;
  final bool nowPlayingOpen;
  final String nowPlayingTab; // 'queue' | 'lyrics'
  final bool nowPlayingExpanded;
  final TrackMenuTarget? trackMenu;
  final ArtistInfoTarget? artistInfo;
  final ExploreCategory? activeCategory;
  final RemotePlaylistSummary? activeRemotePlaylist;

  OverlayState copyWith({
    AppTab? activeTab,
    String? activePlaylistId,
    bool clearActivePlaylistId = false,
    String? librarySubTab,
    bool? settingsOpen,
    bool? nowPlayingOpen,
    String? nowPlayingTab,
    bool? nowPlayingExpanded,
    TrackMenuTarget? trackMenu,
    bool clearTrackMenu = false,
    ArtistInfoTarget? artistInfo,
    bool clearArtistInfo = false,
    ExploreCategory? activeCategory,
    bool clearActiveCategory = false,
    RemotePlaylistSummary? activeRemotePlaylist,
    bool clearActiveRemotePlaylist = false,
  }) {
    return OverlayState(
      activeTab: activeTab ?? this.activeTab,
      activePlaylistId:
          clearActivePlaylistId ? null : (activePlaylistId ?? this.activePlaylistId),
      librarySubTab: librarySubTab ?? this.librarySubTab,
      settingsOpen: settingsOpen ?? this.settingsOpen,
      nowPlayingOpen: nowPlayingOpen ?? this.nowPlayingOpen,
      nowPlayingTab: nowPlayingTab ?? this.nowPlayingTab,
      nowPlayingExpanded: nowPlayingExpanded ?? this.nowPlayingExpanded,
      trackMenu: clearTrackMenu ? null : (trackMenu ?? this.trackMenu),
      artistInfo: clearArtistInfo ? null : (artistInfo ?? this.artistInfo),
      activeCategory:
          clearActiveCategory ? null : (activeCategory ?? this.activeCategory),
      activeRemotePlaylist: clearActiveRemotePlaylist
          ? null
          : (activeRemotePlaylist ?? this.activeRemotePlaylist),
    );
  }
}

class OverlayNotifier extends Notifier<OverlayState> {
  @override
  OverlayState build() => const OverlayState();

  void selectTab(AppTab tab) {
    state = state.copyWith(
      activeTab: tab,
      clearActivePlaylistId: true,
      clearActiveCategory: true,
      clearActiveRemotePlaylist: true,
      clearArtistInfo: true,
      clearTrackMenu: true,
      settingsOpen: false,
    );
  }

  void selectLibrarySubTab(String subTab) {
    if (subTab == 'history') {
      selectTab(AppTab.history);
      return;
    }
    if (subTab == 'stats') {
      selectTab(AppTab.stats);
      return;
    }
    state = state.copyWith(
      activeTab: AppTab.library,
      librarySubTab: subTab,
      clearActivePlaylistId: true,
      clearActiveCategory: true,
      clearActiveRemotePlaylist: true,
      clearArtistInfo: true,
      clearTrackMenu: true,
      settingsOpen: false,
    );
  }

  void openSettings() {
    state = state.copyWith(
      settingsOpen: true,
      clearActiveCategory: true,
      clearActiveRemotePlaylist: true,
      clearArtistInfo: true,
      clearTrackMenu: true,
    );
  }

  void closeSettings() {
    state = state.copyWith(settingsOpen: false);
  }

  void selectPlaylist(String? playlistId) {
    state = state.copyWith(
      activeTab: AppTab.library,
      activePlaylistId: playlistId,
      clearActivePlaylistId: playlistId == null,
      clearActiveCategory: true,
      clearActiveRemotePlaylist: true,
      clearArtistInfo: true,
      clearTrackMenu: true,
      settingsOpen: false,
    );
  }

  void openNowPlaying({String initialTab = 'queue'}) {
    state = state.copyWith(
      nowPlayingOpen: true,
      nowPlayingTab: initialTab,
      nowPlayingExpanded: initialTab == 'lyrics',
    );
  }

  void closeNowPlaying() {
    state = state.copyWith(
      nowPlayingOpen: false,
      nowPlayingExpanded: false,
    );
  }

  void setNowPlayingTab(String tab) {
    state = state.copyWith(nowPlayingTab: tab);
  }

  void setNowPlayingExpanded(bool expanded) {
    state = state.copyWith(nowPlayingExpanded: expanded);
  }

  void openTrackMenu(TrackMenuTarget target) {
    state = state.copyWith(trackMenu: target);
  }

  void closeTrackMenu() {
    state = state.copyWith(clearTrackMenu: true);
  }

  void openArtistInfo(String artistQuery, [Track? seedTrack]) {
    state = state.copyWith(
      clearTrackMenu: true,
      artistInfo: ArtistInfoTarget(artistQuery: artistQuery, seedTrack: seedTrack),
    );
  }

  void closeArtistInfo() {
    state = state.copyWith(clearArtistInfo: true);
  }

  void openCategory(ExploreCategory category) {
    state = state.copyWith(
      clearTrackMenu: true,
      clearArtistInfo: true,
      activeCategory: category,
    );
  }

  void closeCategory() {
    state = state.copyWith(clearActiveCategory: true);
  }

  void openRemotePlaylist(RemotePlaylistSummary playlist) {
    state = state.copyWith(
      clearTrackMenu: true,
      clearArtistInfo: true,
      activeRemotePlaylist: playlist,
    );
  }

  void closeRemotePlaylist() {
    state = state.copyWith(clearActiveRemotePlaylist: true);
  }
}

final overlayProvider = NotifierProvider<OverlayNotifier, OverlayState>(OverlayNotifier.new);
