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

abstract class NativeAudioBridge {
  bool get isNativeAvailable;
  Stream<NativeAudioEvent> get events;
  Future<List<Track>> searchCatalog(String query, {int limit = 14});
  Future<List<Track>> getRecommendations({
    String? videoId,
    String? artist,
    String? title,
    String? mood,
    int limit = 45,
  });
  Future<NativePlaybackSnapshot?> playTrack(Track track);
  Future<void> setUpcomingQueue(String anchorTrackId, List<Track> tracks);
  Future<void> setRepeatMode(RepeatMode mode);
  Future<void> pause();
  Future<void> resume();
  Future<void> seekTo(double positionSec);
  Future<void> setVolume(double volume, {bool muted = false});
  Future<void> stop();
  Future<NativePlaybackSnapshot?> getPlaybackState();
  Future<void> minimizeApp();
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
  final rawVid = (dto['youtubeVideoId'] ?? dto['id'] ?? '')
      .toString()
      .replaceFirst(RegExp(r'^yt-'), '')
      .trim();
  final artwork = normalizeArtworkUrl(dto['artworkUrl']?.toString(), rawVid);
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

  return Track(
    id: 'yt-$rawVid',
    title: title.isEmpty ? 'Untitled' : title,
    artist: artist.isEmpty ? 'YouTube Music' : artist,
    album: album.isEmpty ? 'YouTube Music' : album,
    artworkUrl: artwork,
    youtubeVideoId: rawVid,
    streamType: StreamType.youtube,
    durationSec: rawDuration > 0 ? rawDuration : 200,
    genres: genres.isNotEmpty ? genres : const ['YouTube Music'],
    moods: moods.isNotEmpty ? moods : _inferMoods('$title $artist $album').toList(),
    source: MusicProviderId.youtube,
    externalUrl: dto['externalUrl']?.toString() ??
        (rawVid.isNotEmpty ? 'https://music.youtube.com/watch?v=$rawVid' : null),
    explicit: dto['explicit'] == true,
    popularity: 92,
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
            _ => null,
          };
        })
        .where((e) => e != null)
        .cast<NativeAudioEvent>()
        .asBroadcastStream();
  }

  @override
  Future<List<Track>> searchCatalog(String query, {int limit = 14}) async {
    if (query.trim().isEmpty) return const [];
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('searchCatalog', {
        'query': query.trim(),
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

  @override
  Future<void> setUpcomingQueue(String anchorTrackId, List<Track> tracks) async {
    try {
      await _channel.invokeMethod<void>('setUpcomingQueue', {
        'anchorTrackId': anchorTrackId,
        'tracks': tracks
            .where((t) => (t.youtubeVideoId?.isNotEmpty ?? false) || (t.audioUrl?.isNotEmpty ?? false))
            .take(10)
            .map((t) => {
                  'trackId': t.id,
                  'title': t.title,
                  'artist': t.artist,
                  'album': t.album,
                  'artworkUrl': normalizeArtworkUrl(t.artworkUrl, t.youtubeVideoId),
                  'youtubeVideoId': t.youtubeVideoId ?? '',
                  'audioUrl': t.audioUrl ?? '',
                  'isLiveStream': false,
                })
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
}
