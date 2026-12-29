import 'dart:async';
import 'package:flutter/services.dart';
import '../core/format_utils.dart';
import '../models/music_models.dart';

sealed class NativeAudioEvent {
  const NativeAudioEvent();
}

final class PlaybackStateEvent extends NativeAudioEvent {
  const PlaybackStateEvent(this.snapshot);
  final NativePlaybackSnapshot snapshot;
}

final class TrackAutoAdvancedEvent extends NativeAudioEvent {
  const TrackAutoAdvancedEvent({required this.trackId, this.previousTrackId});
  final String trackId;
  final String? previousTrackId;
}

final class PlaybackEndedEvent extends NativeAudioEvent {
  const PlaybackEndedEvent(this.trackId);
  final String trackId;
}

final class PlaybackErrorEvent extends NativeAudioEvent {
  const PlaybackErrorEvent({required this.trackId, required this.message, this.code});
  final String trackId;
  final String message;
  final String? code;
}

final class MediaNextEvent extends NativeAudioEvent {
  const MediaNextEvent();
}

final class MediaPreviousEvent extends NativeAudioEvent {
  const MediaPreviousEvent();
}

final class AudioRouteChangedEvent extends NativeAudioEvent {
  const AudioRouteChangedEvent(this.route);
  final AudioOutputRoute route;
}

final class QueueSnapshotEvent extends NativeAudioEvent {
  const QueueSnapshotEvent({
    required this.items,
    required this.queueIndex,
    required this.snapshot,
    required this.repeatMode,
    this.shuffle,
    this.autoplayIds = const {},
    this.previousTrackId = '',
    this.autoTransition = false,
  });

  final List<Track> items;
  final int queueIndex;
  final NativePlaybackSnapshot snapshot;
  final RepeatMode repeatMode;
  final bool? shuffle;
  final Set<String> autoplayIds;
  final String previousTrackId;
  final bool autoTransition;
}

class NativeSearchSummary {
  const NativeSearchSummary({
    this.tracks = const [],
    this.playlists = const [],
    this.correctedQuery = '',
    this.lyricMatched = false,
  });

  final List<Track> tracks;
  final List<RemotePlaylistSummary> playlists;
  final String correctedQuery;
  final bool lyricMatched;
}

abstract class NativeAudioBridge {
  bool get isNativeAvailable;
  Stream<NativeAudioEvent> get events;
  Future<List<Track>> searchCatalog(String query, {int limit = 14});
  Future<NativeSearchSummary> searchCatalogSummary(String query, {int limit = 18}) async {
    final tracks = await searchCatalog(query, limit: limit);
    return NativeSearchSummary(tracks: tracks);
  }
  Future<List<RemotePlaylistSummary>> searchPlaylists(String query, {int limit = 14});
  Future<List<Track>> getRecommendations({
    String? videoId,
    String? artist,
    String? title,
    String? mood,
    int limit = 45,
  });
  Future<NativePlaybackSnapshot?> playTrack(Track track);
  Future<void> setUpcomingQueue(String anchorTrackId, List<Track> tracks);
  Future<QueueSnapshotEvent?> playQueue({
    required String mode,
    required List<Track> tracks,
    int startIndex = 0,
    String playlistId = '',
    bool infiniteRadio = true,
    bool hideExplicit = false,
    bool keepCurrentPlayback = false,
    bool shuffle = false,
    bool alreadyShuffled = false,
    bool playWhenReady = true,
    Set<String> autoplayIds = const {},
  }) async =>
      null;
  Future<QueueSnapshotEvent?> playQueueIndex(int index) async => null;
  Future<void> skipToNext() async {}
  Future<void> skipToPrevious({bool forcePrevious = false}) async {}
  Future<void> addToQueueNative(List<Track> tracks) async {}
  Future<void> playNextNative(List<Track> tracks) async {}
  Future<void> removeFromQueueNative(int index) async {}
  Future<void> moveQueueItemNative(int fromIndex, int toIndex) async {}
  Future<void> clearUpcomingQueueNative() async {}
  Future<void> reorderUpcomingQueueNative(
    List<Track> tracks, {
    String anchorTrackId = '',
    bool? shuffle,
  }) async {}
  Future<void> setInfiniteRadioNative(bool enabled) async {}
  Future<void> setHideExplicitNative(bool enabled) async {}
  Future<QueueSnapshotEvent?> getQueueSnapshot() async => null;
  Future<void> setRepeatMode(RepeatMode mode);
  Future<void> pause();
  Future<void> resume();
  Future<void> seekTo(double positionSec);
  Future<void> setVolume(double volume, {bool muted = false});
  Future<void> stop();
  Future<NativePlaybackSnapshot?> getPlaybackState();
  Future<void> minimizeApp();
  Future<void> configureAudioEngine({
    required int crossfadeSec,
    required bool gapless,
    required bool skipSilence,
    required bool loudnessNormalization,
    required AudioQuality audioQuality,
    required double playbackSpeed,
    required double pitch,
    required String contentCountry,
    int bassBoostStrength = 0,
    int reverbPreset = 0,
    bool smartCrossfade = false,
  });
  Future<AudioOutputRoute> getAudioRoute();
  Future<bool> openSystemEqualizer();
  Future<void> clearStreamCache();
  Future<bool> exportBackupFile({required String jsonPayload, required String fileName});
  Future<String?> importBackupFile();
  Future<Map<String, dynamic>?> fetchYoutubeMusicLyrics(String videoId);
  Future<List<ExploreCategory>> fetchExploreCategories({String? countryCode});
  Future<BrowseCategoryResult> fetchBrowseCategory({
    required String browseId,
    String params = '',
    String fallbackQuery = '',
    int limit = 24,
  });
  Future<List<HomeShelf>> fetchHomeShelves({String? countryCode});
  Future<RemotePlaylistDetail> fetchPlaylistTracks({
    String playlistId = '',
    String browseId = '',
    int limit = 300,
  });
  Future<List<String>> getSearchSuggestions(String query);
  Future<ArtistProfileInfo?> fetchArtistProfile(String artistName);
  Future<bool> hasLocalAudioPermission();
  Future<bool> requestLocalAudioPermission();
  Future<List<Track>> scanLocalAudio({int limit = 500});
  Future<void> cacheTrackForOffline(
    Track track, {
    required int playCount,
    required int maxCacheMb,
    bool pinned = false,
  });
  Future<({int totalBytes, List<CachedAudioEntry> entries})> getOfflineCacheSummary();
  Future<bool> removeCachedTrack(String trackId);
  Future<bool> setCachedTrackPinned(String trackId, bool pinned);
  Future<void> clearOfflineAudioCache();
  Future<Map<String, dynamic>> getAppBuildInfo();
  Future<String> downloadAndInstallApk(String downloadUrl);
  Future<bool> shareImageFile({required String filePath, String text = ''});
}

Set<String> _inferMoods(String seed) {
  final n = normalizeText(seed);
  final moods = <String>{'for-you'};
  if (n.contains('chill') || n.contains('lofi') || n.contains('lo-fi') || n.contains('acoustic')) {
    moods.add('chill');
  }
  if (n.contains('focus') || n.contains('study') || n.contains('ambient') || n.contains('piano')) {
    moods.add('focus');
  }
  if (n.contains('jazz') || n.contains('blues')) moods.add('jazz');
  if (n.contains('night') || n.contains('synth') || n.contains('r&b')) moods.add('late-night');
  if (n.contains('workout') || n.contains('dance') || n.contains('edm') || n.contains('pop')) {
    moods.add('workout');
  }
  if (n.contains('indie') || n.contains('alt')) moods.add('indie');
  return moods;
}

Track normalizeNativeTrackDto(Map<dynamic, dynamic> dto) {
  final rawSource = (dto['source'] ?? '').toString().trim().toLowerCase();
  final rawAudioUrl = (dto['audioUrl'] ?? '').toString().trim();
  final rawExplicitId = (dto['id'] ?? '').toString().trim();
  final rawVid = (dto['youtubeVideoId'] ?? '')
      .toString()
      .replaceFirst(RegExp(r'^yt-'), '')
      .trim();
  final resolvedVid = rawVid.isNotEmpty
      ? rawVid
      : (rawSource != 'local' && rawAudioUrl.isEmpty
          ? rawExplicitId.replaceFirst(RegExp(r'^yt-'), '').trim()
          : '');
  final isLocal = rawSource == 'local' || (resolvedVid.isEmpty && rawAudioUrl.isNotEmpty);

  final artwork = normalizeArtworkUrl(dto['artworkUrl']?.toString(), resolvedVid);
  final rawDuration = (dto['durationSec'] as num?)?.round() ?? 200;
  final title = (dto['title'] ?? '').toString().trim();
  final artist = (dto['artist'] ?? '').toString().trim();
  final album = (dto['album'] ?? '').toString().trim();
  final genres = (dto['genres'] as List<dynamic>? ?? const [])
      .map((e) => e.toString())
      .where((g) => g.isNotEmpty)
      .toList();
  final moods = (dto['moods'] as List<dynamic>? ?? const [])
      .map((e) => e.toString())
      .where((m) => m.isNotEmpty)
      .toList();

  if (isLocal) {
    return Track(
      id: rawExplicitId.isNotEmpty ? rawExplicitId : rawAudioUrl,
      title: title.isEmpty ? 'Unknown Track' : title,
      artist: artist.isEmpty ? 'Local Audio' : artist,
      album: album.isEmpty ? 'On This Device' : album,
      artworkUrl: artwork,
      audioUrl: rawAudioUrl.isNotEmpty ? rawAudioUrl : null,
      youtubeVideoId: resolvedVid.isNotEmpty ? resolvedVid : null,
      streamType: StreamType.full,
      durationSec: rawDuration > 0 ? rawDuration : 180,
      genres: genres.isNotEmpty ? genres : const ['Local'],
      moods: moods.isNotEmpty ? moods : const ['for-you'],
      source: MusicProviderId.local,
      explicit: dto['explicit'] == true,
      popularity: (dto['popularity'] as num?)?.toInt().clamp(1, 100) ?? 78,
    );
  }

  return Track(
    id: 'yt-$resolvedVid',
    title: title.isEmpty ? 'Untitled' : title,
    artist: artist.isEmpty ? 'YouTube Music' : artist,
    album: album.isEmpty ? 'YouTube Music' : album,
    artworkUrl: artwork,
    youtubeVideoId: resolvedVid,
    audioUrl: rawAudioUrl.isNotEmpty ? rawAudioUrl : null,
    streamType: StreamType.youtube,
    durationSec: rawDuration > 0 ? rawDuration : 200,
    genres: genres.isNotEmpty ? genres : const ['YouTube Music'],
    moods: moods.isNotEmpty ? moods : _inferMoods('$title $artist $album').toList(),
    source: MusicProviderId.youtube,
    externalUrl: dto['externalUrl']?.toString() ??
        (resolvedVid.isNotEmpty ? 'https://music.youtube.com/watch?v=$resolvedVid' : null),
    explicit: dto['explicit'] == true,
    popularity: (dto['popularity'] as num?)?.toInt().clamp(1, 100) ?? 78,
  );
}

QueueSnapshotEvent? _parseQueueSnapshotMap(Map<dynamic, dynamic>? raw) {
  if (raw == null) return null;
  final rawItems = raw['items'] as List<dynamic>? ?? const [];
  final items = rawItems
      .whereType<Map<dynamic, dynamic>>()
      .map(normalizeNativeTrackDto)
      .where((t) =>
          (t.youtubeVideoId?.isNotEmpty ?? false) || (t.audioUrl?.isNotEmpty ?? false))
      .toList(growable: false);
  final rawIdx = (raw['queueIndex'] as num?)?.toInt() ?? 0;
  final clampedIdx = items.isNotEmpty ? rawIdx.clamp(0, items.length - 1) : 0;
  final rawRepeat = (raw['repeatMode'] ?? 'off').toString().toLowerCase();
  final repeatMode = switch (rawRepeat) {
    'one' => RepeatMode.one,
    'all' => RepeatMode.all,
    _ => RepeatMode.off,
  };
  final autoplayIds = (raw['autoplayIds'] as List<dynamic>? ?? const [])
      .map((e) => e.toString())
      .where((s) => s.isNotEmpty)
      .toSet();
  return QueueSnapshotEvent(
    items: items,
    queueIndex: clampedIdx,
    snapshot: NativePlaybackSnapshot.fromMap(raw),
    repeatMode: repeatMode,
    shuffle: raw['shuffle'] is bool ? raw['shuffle'] as bool : null,
    autoplayIds: autoplayIds,
    previousTrackId: (raw['previousTrackId'] ?? '').toString(),
    autoTransition: raw['autoTransition'] == true,
  );
}

class MethodChannelNativeAudioBridge implements NativeAudioBridge {
  static const MethodChannel _channel = MethodChannel('com.rivibe.app/native_music');
  static const EventChannel _eventChannel = EventChannel('com.rivibe.app/native_music_events');

  Stream<NativeAudioEvent>? _broadcastStream;

  @override
  bool get isNativeAvailable => true;

  @override
  Stream<NativeAudioEvent> get events {
    return _broadcastStream ??= _eventChannel
        .receiveBroadcastStream()
        .map<NativeAudioEvent?>((dynamic raw) {
          if (raw is! Map) return null;
          final type = raw['type']?.toString();
          return switch (type) {
            'playbackState' => PlaybackStateEvent(NativePlaybackSnapshot.fromMap(raw)),
            'queueSnapshot' => _parseQueueSnapshotMap(raw),
            'trackAutoAdvanced' => TrackAutoAdvancedEvent(
                trackId: (raw['trackId'] ?? '').toString(),
                previousTrackId: raw['previousTrackId']?.toString(),
              ),
            'playbackEnded' => PlaybackEndedEvent((raw['trackId'] ?? '').toString()),
            'playbackError' => PlaybackErrorEvent(
                trackId: (raw['trackId'] ?? '').toString(),
                message: (raw['message'] ?? 'Audio playback failed').toString(),
                code: raw['code']?.toString(),
              ),
            'mediaNext' => const MediaNextEvent(),
            'mediaPrevious' => const MediaPreviousEvent(),
            'audioRoute' => AudioRouteChangedEvent(
                AudioOutputRoute.fromName(raw['route']?.toString()),
              ),
            _ => null,
          };
        })
        .where((e) => e != null)
        .cast<NativeAudioEvent>()
        .asBroadcastStream();
  }

  @override
  Future<List<Track>> searchCatalog(String query, {int limit = 14}) async {
    final summary = await searchCatalogSummary(query, limit: limit);
    return summary.tracks;
  }

  @override
  Future<NativeSearchSummary> searchCatalogSummary(String query, {int limit = 18}) async {
    if (query.trim().isEmpty) return const NativeSearchSummary();
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('searchCatalog', {
        'query': query.trim(),
        'limit': limit,
      });
      final rawTracks = res?['tracks'] as List<dynamic>? ?? const [];
      final tracks = rawTracks
          .whereType<Map<dynamic, dynamic>>()
          .map(normalizeNativeTrackDto)
          .where((t) => (t.youtubeVideoId?.isNotEmpty ?? false) && t.title.isNotEmpty)
          .toList();
      final playlists = _parseSummaryList(res?['playlists']);
      final correctedQuery = (res?['correctedQuery'] ?? '').toString().trim();
      final lyricMatched = res?['lyricMatched'] == true;
      return NativeSearchSummary(
        tracks: tracks,
        playlists: playlists,
        correctedQuery: correctedQuery,
        lyricMatched: lyricMatched,
      );
    } catch (_) {
      return const NativeSearchSummary();
    }
  }

  @override
  Future<List<RemotePlaylistSummary>> searchPlaylists(String query, {int limit = 14}) async {
    if (query.trim().isEmpty) return const [];
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('searchPlaylists', {
        'query': query.trim(),
        'limit': limit,
      });
      return _parseSummaryList(res?['playlists']);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<Track>> getRecommendations({
    String? videoId,
    String? artist,
    String? title,
    String? mood,
    int limit = 45,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('getRecommendations', {
        'videoId': videoId ?? '',
        'artist': artist ?? '',
        'title': title ?? '',
        'mood': mood ?? 'all',
        'limit': limit,
      });
      final rawTracks = res?['tracks'] as List<dynamic>? ?? const [];
      return rawTracks
          .whereType<Map<dynamic, dynamic>>()
          .map(normalizeNativeTrackDto)
          .where((t) => (t.youtubeVideoId?.isNotEmpty ?? false) && t.title.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<NativePlaybackSnapshot?> playTrack(Track track) async {
    final res = await _channel.invokeMapMethod<dynamic, dynamic>('playTrack', {
      'trackId': track.id,
      'title': track.title,
      'artist': track.artist,
      'album': track.album,
      'artworkUrl': normalizeArtworkUrl(track.artworkUrl, track.youtubeVideoId),
      'youtubeVideoId': track.youtubeVideoId ?? '',
      'audioUrl': track.audioUrl ?? '',
      'isLiveStream': false,
    });
    return res == null ? null : NativePlaybackSnapshot.fromMap(res);
  }

  Map<String, dynamic> _serializeTrack(Track t) => {
        'trackId': t.id,
        'id': t.id,
        'title': t.title,
        'artist': t.artist,
        'album': t.album,
        'artworkUrl': normalizeArtworkUrl(t.artworkUrl, t.youtubeVideoId),
        'youtubeVideoId': t.youtubeVideoId ?? '',
        'audioUrl': t.audioUrl ?? '',
        'durationSec': t.durationSec,
        'source': t.source.name,
        'explicit': t.explicit,
        'popularity': t.popularity,
        'isLiveStream': false,
      };

  bool _isPlayableTrack(Track t) =>
      (t.youtubeVideoId?.isNotEmpty ?? false) || (t.audioUrl?.isNotEmpty ?? false);

  @override
  Future<QueueSnapshotEvent?> playQueue({
    required String mode,
    required List<Track> tracks,
    int startIndex = 0,
    String playlistId = '',
    bool infiniteRadio = true,
    bool hideExplicit = false,
    bool keepCurrentPlayback = false,
    bool shuffle = false,
    bool alreadyShuffled = false,
    bool playWhenReady = true,
    Set<String> autoplayIds = const {},
  }) async {
    final serialized = tracks.where(_isPlayableTrack).map(_serializeTrack).toList();
    if (serialized.isEmpty) return null;
    final res = await _channel.invokeMapMethod<dynamic, dynamic>('playQueue', {
      'mode': mode,
      'tracks': serialized,
      'startIndex': startIndex,
      'playlistId': playlistId,
      'infiniteRadio': infiniteRadio,
      'hideExplicit': hideExplicit,
      'keepCurrentPlayback': keepCurrentPlayback,
      'shuffle': shuffle,
      'alreadyShuffled': alreadyShuffled,
      'playWhenReady': playWhenReady,
      'autoplayIds': autoplayIds.toList(growable: false),
    });
    return _parseQueueSnapshotMap(res);
  }

  @override
  Future<QueueSnapshotEvent?> playQueueIndex(int index) async {
    final res = await _channel.invokeMapMethod<dynamic, dynamic>('playQueueIndex', {
      'index': index,
    });
    return _parseQueueSnapshotMap(res);
  }

  @override
  Future<void> skipToNext() async {
    try {
      await _channel.invokeMethod<void>('skipToNext');
    } catch (_) {}
  }

  @override
  Future<void> skipToPrevious({bool forcePrevious = false}) async {
    try {
      await _channel.invokeMethod<void>('skipToPrevious', {
        'forcePrevious': forcePrevious,
      });
    } catch (_) {}
  }

  @override
  Future<void> addToQueueNative(List<Track> tracks) async {
    final serialized = tracks.where(_isPlayableTrack).map(_serializeTrack).toList();
    if (serialized.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('addToQueue', {'tracks': serialized});
    } catch (_) {}
  }

  @override
  Future<void> playNextNative(List<Track> tracks) async {
    final serialized = tracks.where(_isPlayableTrack).map(_serializeTrack).toList();
    if (serialized.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('playNext', {'tracks': serialized});
    } catch (_) {}
  }

  @override
  Future<void> removeFromQueueNative(int index) async {
    try {
      await _channel.invokeMethod<void>('removeFromQueue', {'index': index});
    } catch (_) {}
  }

  @override
  Future<void> moveQueueItemNative(int fromIndex, int toIndex) async {
    try {
      await _channel.invokeMethod<void>('moveQueueItem', {
        'fromIndex': fromIndex,
        'toIndex': toIndex,
      });
    } catch (_) {}
  }

  @override
  Future<void> clearUpcomingQueueNative() async {
    try {
      await _channel.invokeMethod<void>('clearUpcomingQueue');
    } catch (_) {}
  }

  @override
  Future<void> reorderUpcomingQueueNative(
    List<Track> tracks, {
    String anchorTrackId = '',
    bool? shuffle,
  }) async {
    final serialized = tracks.where(_isPlayableTrack).map(_serializeTrack).toList();
    try {
      await _channel.invokeMethod<void>('reorderUpcomingQueue', {
        'tracks': serialized,
        if (anchorTrackId.isNotEmpty) 'anchorTrackId': anchorTrackId,
        'shuffle': ?shuffle,
      });
    } catch (_) {}
  }

  @override
  Future<void> setInfiniteRadioNative(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setInfiniteRadio', {'enabled': enabled});
    } catch (_) {}
  }

  @override
  Future<void> setHideExplicitNative(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setHideExplicit', {'enabled': enabled});
    } catch (_) {}
  }

  @override
  Future<QueueSnapshotEvent?> getQueueSnapshot() async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('getQueueSnapshot');
      return _parseQueueSnapshotMap(res);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> setUpcomingQueue(String anchorTrackId, List<Track> tracks) async {
    try {
      await _channel.invokeMethod<void>('setUpcomingQueue', {
        'anchorTrackId': anchorTrackId,
        'tracks': tracks
            .where(_isPlayableTrack)
            .take(10)
            .map(_serializeTrack)
            .toList(),
      });
    } catch (_) {}
  }

  @override
  Future<void> setRepeatMode(RepeatMode mode) async {
    try {
      await _channel.invokeMethod<void>('setRepeatMode', {'mode': mode.name});
    } catch (_) {}
  }

  @override
  Future<void> pause() async {
    try {
      await _channel.invokeMethod<void>('pause');
    } catch (_) {}
  }

  @override
  Future<void> resume() async {
    try {
      await _channel.invokeMethod<void>('resume');
    } catch (_) {}
  }

  @override
  Future<void> seekTo(double positionSec) async {
    try {
      await _channel.invokeMethod<void>('seekTo', {'positionSec': positionSec});
    } catch (_) {}
  }

  @override
  Future<void> setVolume(double volume, {bool muted = false}) async {
    try {
      await _channel.invokeMethod<void>('setVolume', {
        'volume': volume.clamp(0.0, 1.0),
        'muted': muted,
      });
    } catch (_) {}
  }

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }

  @override
  Future<NativePlaybackSnapshot?> getPlaybackState() async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('getPlaybackState');
      return res == null ? null : NativePlaybackSnapshot.fromMap(res);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> minimizeApp() async {
    try {
      await _channel.invokeMethod<void>('minimizeApp');
    } catch (_) {}
  }

  @override
  Future<void> configureAudioEngine({
    required int crossfadeSec,
    required bool gapless,
    required bool skipSilence,
    required bool loudnessNormalization,
    required AudioQuality audioQuality,
    required double playbackSpeed,
    required double pitch,
    required String contentCountry,
    int bassBoostStrength = 0,
    int reverbPreset = 0,
    bool smartCrossfade = false,
  }) async {
    try {
      await _channel.invokeMethod<void>('configureAudioEngine', {
        'crossfadeSec': crossfadeSec,
        'gapless': gapless,
        'skipSilence': skipSilence,
        'loudnessNormalization': loudnessNormalization,
        'audioQuality': audioQuality.name,
        'playbackSpeed': playbackSpeed,
        'pitch': pitch,
        'contentCountry': contentCountry,
        'bassBoostStrength': bassBoostStrength,
        'reverbPreset': reverbPreset,
        'smartCrossfade': smartCrossfade,
      });
    } catch (_) {}
  }

  @override
  Future<AudioOutputRoute> getAudioRoute() async {
    try {
      final raw = await _channel.invokeMethod<String>('getAudioRoute');
      return AudioOutputRoute.fromName(raw);
    } catch (_) {
      return AudioOutputRoute.speaker;
    }
  }

  @override
  Future<bool> openSystemEqualizer() async {
    try {
      final res = await _channel.invokeMethod<bool>('openSystemEqualizer');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> clearStreamCache() async {
    try {
      await _channel.invokeMethod<void>('clearStreamCache');
    } catch (_) {}
  }

  @override
  Future<bool> exportBackupFile({
    required String jsonPayload,
    required String fileName,
  }) async {
    try {
      final res = await _channel.invokeMethod<bool>('exportBackupFile', {
        'jsonPayload': jsonPayload,
        'fileName': fileName,
      });
      return res == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> importBackupFile() async {
    try {
      return await _channel.invokeMethod<String>('importBackupFile');
    } catch (_) {
      return null;
    }
  }

  List<Track> _parseTrackList(dynamic rawTracks) {
    if (rawTracks is! List) return const [];
    return rawTracks
        .whereType<Map<dynamic, dynamic>>()
        .map(normalizeNativeTrackDto)
        .where((t) => (t.youtubeVideoId?.isNotEmpty ?? false) && t.title.isNotEmpty)
        .toList(growable: false);
  }

  @override
  Future<Map<String, dynamic>?> fetchYoutubeMusicLyrics(String videoId) async {
    if (videoId.trim().isEmpty) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>('fetchYoutubeMusicLyrics', {
        'videoId': videoId.trim(),
      });
      if (raw is Map) {
        return Map<String, dynamic>.from(raw);
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<List<ExploreCategory>> fetchExploreCategories({String? countryCode}) async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('fetchExploreCategories', {
        'countryCode': countryCode ?? '',
      });
      final raw = res?['categories'] as List<dynamic>? ?? const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(ExploreCategory.fromMap)
          .where((c) => c.title.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<BrowseCategoryResult> fetchBrowseCategory({
    required String browseId,
    String params = '',
    String fallbackQuery = '',
    int limit = 24,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('fetchBrowseCategory', {
        'browseId': browseId,
        'params': params,
        'fallbackQuery': fallbackQuery,
        'limit': limit,
      });
      final tracks = _parseTrackList(res?['tracks']);
      final rawPlaylists = res?['playlists'] as List<dynamic>? ?? const [];
      final playlists = rawPlaylists
          .whereType<Map<dynamic, dynamic>>()
          .map(RemotePlaylistSummary.fromMap)
          .where((p) => p.title.isNotEmpty)
          .toList(growable: false);
      return BrowseCategoryResult(tracks: tracks, playlists: playlists);
    } catch (_) {
      return const BrowseCategoryResult();
    }
  }

  @override
  Future<List<HomeShelf>> fetchHomeShelves({String? countryCode}) async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('fetchHomeShelves', {
        'countryCode': countryCode ?? '',
      });
      final raw = res?['shelves'] as List<dynamic>? ?? const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(HomeShelf.fromMap)
          .where((s) => s.title.isNotEmpty && s.items.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<RemotePlaylistDetail> fetchPlaylistTracks({
    String playlistId = '',
    String browseId = '',
    int limit = 300,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('fetchPlaylistTracks', {
        'playlistId': playlistId,
        'browseId': browseId,
        'limit': limit,
      });
      return RemotePlaylistDetail(
        title: (res?['title'] ?? '').toString(),
        subtitle: (res?['subtitle'] ?? '').toString(),
        artworkUrl: (res?['artworkUrl'] ?? '').toString(),
        tracks: _parseTrackList(res?['tracks']),
      );
    } catch (_) {
      return const RemotePlaylistDetail();
    }
  }

  List<RemotePlaylistSummary> _parseSummaryList(dynamic rawList) {
    if (rawList is! List) return const [];
    return rawList
        .whereType<Map<dynamic, dynamic>>()
        .map(RemotePlaylistSummary.fromMap)
        .where((item) => item.title.isNotEmpty)
        .toList(growable: false);
  }

  @override
  Future<List<String>> getSearchSuggestions(String query) async {
    if (query.trim().isEmpty) return const [];
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('getSearchSuggestions', {
        'query': query.trim(),
      });
      final raw = res?['suggestions'] as List<dynamic>? ?? const [];
      return raw
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<ArtistProfileInfo?> fetchArtistProfile(String artistName) async {
    if (artistName.trim().isEmpty) return null;
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('fetchArtistProfile', {
        'artistName': artistName.trim(),
      });
      if (res == null) return null;
      final name = (res['name'] ?? artistName).toString().trim();
      final monthlyAudience = (res['monthlyAudience'] ?? '').toString().trim();
      final rawRelated = res['relatedArtists'] as List<dynamic>? ?? const [];
      final related = rawRelated
          .whereType<Map<dynamic, dynamic>>()
          .map(RelatedArtistSummary.fromMap)
          .where((r) => r.name.isNotEmpty)
          .toList(growable: false);
      return ArtistProfileInfo(
        name: name.isNotEmpty ? name : artistName.trim(),
        subtitle: monthlyAudience.isNotEmpty ? monthlyAudience : 'Artist',
        bio: (res['bio'] ?? '').toString(),
        artworkUrl: (res['artworkUrl'] ?? '').toString(),
        genres: const [],
        topTracks: _parseTrackList(res['topTracks']),
        monthlyAudience: monthlyAudience,
        albums: _parseSummaryList(res['albums']),
        singles: _parseSummaryList(res['singles']),
        playlists: _parseSummaryList(res['playlists']),
        relatedArtists: related,
        albumsMoreBrowseId: (res['albumsMoreBrowseId'] ?? '').toString(),
        singlesMoreBrowseId: (res['singlesMoreBrowseId'] ?? '').toString(),
        playlistsMoreBrowseId: (res['playlistsMoreBrowseId'] ?? '').toString(),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> hasLocalAudioPermission() async {
    try {
      return await _channel.invokeMethod<bool>('hasLocalAudioPermission') == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestLocalAudioPermission() async {
    try {
      return await _channel.invokeMethod<bool>('requestLocalAudioPermission') == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<Track>> scanLocalAudio({int limit = 500}) async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('scanLocalAudio', {
        'limit': limit,
      });
      final raw = res?['tracks'] as List<dynamic>? ?? const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map((dto) {
            final title = (dto['title'] ?? 'Unknown Track').toString().trim();
            final artist = (dto['artist'] ?? 'Local Audio').toString().trim();
            final album = (dto['album'] ?? 'On This Device').toString().trim();
            final dur = (dto['durationSec'] as num?)?.round() ?? 180;
            return Track(
              id: (dto['id'] ?? '').toString(),
              title: title.isEmpty ? 'Unknown Track' : title,
              artist: artist.isEmpty ? 'Local Audio' : artist,
              album: album.isEmpty ? 'On This Device' : album,
              artworkUrl: (dto['artworkUrl'] ?? '').toString(),
              audioUrl: (dto['audioUrl'] ?? '').toString(),
              streamType: StreamType.full,
              durationSec: dur > 0 ? dur : 180,
              genres: const ['Local'],
              moods: const ['for-you'],
              source: MusicProviderId.local,
            );
          })
          .where((t) => t.id.isNotEmpty && (t.audioUrl?.isNotEmpty ?? false))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> cacheTrackForOffline(
    Track track, {
    required int playCount,
    required int maxCacheMb,
    bool pinned = false,
  }) async {
    try {
      await _channel.invokeMethod<void>('cacheTrackForOffline', {
        'trackId': track.id,
        'youtubeVideoId': track.youtubeVideoId ?? '',
        'audioUrl': track.audioUrl ?? '',
        'title': track.title,
        'artist': track.artist,
        'album': track.album,
        'artworkUrl': track.artworkUrl,
        'durationSec': track.durationSec,
        'playCount': playCount,
        'maxCacheMb': maxCacheMb,
        'pinned': pinned,
      });
    } catch (_) {}
  }

  @override
  Future<({int totalBytes, List<CachedAudioEntry> entries})> getOfflineCacheSummary() async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('getOfflineCacheSummary');
      final totalBytes = (res?['totalBytes'] as num?)?.toInt() ?? 0;
      final rawTracks = res?['tracks'] as List<dynamic>? ?? const [];
      final entries = rawTracks
          .whereType<Map<dynamic, dynamic>>()
          .map(CachedAudioEntry.fromMap)
          .where((e) => e.trackId.isNotEmpty)
          .toList(growable: false);
      return (totalBytes: totalBytes, entries: entries);
    } catch (_) {
      return (totalBytes: 0, entries: const <CachedAudioEntry>[]);
    }
  }

  @override
  Future<bool> removeCachedTrack(String trackId) async {
    try {
      return await _channel.invokeMethod<bool>('removeCachedTrack', {'trackId': trackId}) == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> setCachedTrackPinned(String trackId, bool pinned) async {
    try {
      return await _channel.invokeMethod<bool>('setCachedTrackPinned', {
        'trackId': trackId,
        'pinned': pinned,
      }) == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> clearOfflineAudioCache() async {
    try {
      await _channel.invokeMethod<void>('clearOfflineAudioCache');
    } catch (_) {}
  }

  @override
  Future<Map<String, dynamic>> getAppBuildInfo() async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('getAppBuildInfo');
      if (res == null) return const {};
      return res.map((k, v) => MapEntry(k.toString(), v));
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<String> downloadAndInstallApk(String downloadUrl) async {
    final status = await _channel.invokeMethod<String>(
      'downloadAndInstallApk',
      {'downloadUrl': downloadUrl},
    );
    return status ?? 'unknown';
  }

  @override
  Future<bool> shareImageFile({required String filePath, String text = ''}) async {
    try {
      return await _channel.invokeMethod<bool>('shareImageFile', {
        'filePath': filePath,
        'text': text,
      }) ==
          true;
    } catch (_) {
      return false;
    }
  }
}
