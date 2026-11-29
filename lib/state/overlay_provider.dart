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
    this.nowPlayingOpen = false,
    this.nowPlayingTab = 'queue',
    this.nowPlayingExpanded = false,
    this.trackMenu,
    this.artistInfo,
  });

  final AppTab activeTab;
  final String? activePlaylistId;
  final bool nowPlayingOpen;
  final String nowPlayingTab; // 'queue' | 'lyrics'
  final bool nowPlayingExpanded;
  final TrackMenuTarget? trackMenu;
  final ArtistInfoTarget? artistInfo;

  OverlayState copyWith({
    AppTab? activeTab,
    String? activePlaylistId,
    bool clearActivePlaylistId = false,
    bool? nowPlayingOpen,
    String? nowPlayingTab,
    bool? nowPlayingExpanded,
    TrackMenuTarget? trackMenu,
    bool clearTrackMenu = false,
    ArtistInfoTarget? artistInfo,
    bool clearArtistInfo = false,
  }) {
    return OverlayState(
      activeTab: activeTab ?? this.activeTab,
      activePlaylistId:
          clearActivePlaylistId ? null : (activePlaylistId ?? this.activePlaylistId),
      nowPlayingOpen: nowPlayingOpen ?? this.nowPlayingOpen,
      nowPlayingTab: nowPlayingTab ?? this.nowPlayingTab,
      nowPlayingExpanded: nowPlayingExpanded ?? this.nowPlayingExpanded,
      trackMenu: clearTrackMenu ? null : (trackMenu ?? this.trackMenu),
      artistInfo: clearArtistInfo ? null : (artistInfo ?? this.artistInfo),
    );
  }
}

class OverlayNotifier extends Notifier<OverlayState> {
  @override
  OverlayState build() => const OverlayState();

  void selectTab(AppTab tab) {
    state = state.copyWith(activeTab: tab, clearActivePlaylistId: true);
  }

  void selectPlaylist(String? playlistId) {
    state = state.copyWith(
      activeTab: AppTab.library,
      activePlaylistId: playlistId,
      clearActivePlaylistId: playlistId == null,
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
}

final overlayProvider = NotifierProvider<OverlayNotifier, OverlayState>(OverlayNotifier.new);
