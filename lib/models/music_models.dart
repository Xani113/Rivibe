import 'dart:math' as math;

import 'package:flutter/foundation.dart';

enum MusicProviderId { itunes, audius, youtube, lyricsovh, seed, local }

enum StreamType { full, preview, youtube, none }

enum AppTab { home, search, library, history, stats }

enum RepeatMode { off, all, one }

enum SleepTimerMode { off, m15, m30, m60 }

enum AudioQuality { auto, high, medium, low }

enum AudioOutputRoute {
  speaker('Speaker'),
  bluetooth('Bluetooth'),
  wired('Wired Headset'),
  car('Car Audio');

  const AudioOutputRoute(this.label);
  final String label;

  static AudioOutputRoute fromName(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    return AudioOutputRoute.values.firstWhere(
      (r) => r.name == norm,
      orElse: () => AudioOutputRoute.speaker,
    );
  }
}

enum AudioEffectPreset {
  original('Original', 1.0, 0, 0, 0),
  slowedReverb('Slowed + Reverb', 0.85, -2, 220, 4),
  nightcore('Nightcore', 1.2, 2, 120, 0),
  deepBass('Deep Bass', 1.0, 0, 680, 1),
  vocalBoost('Vocal Focus', 1.05, 0, 0, 0);

  const AudioEffectPreset(
    this.label,
    this.speed,
    this.pitchSemitones,
    this.bassBoostStrength,
    this.reverbPreset,
  );
  final String label;
  final double speed;
  final int pitchSemitones;
  final int bassBoostStrength;
  final int reverbPreset;

  static AudioEffectPreset fromName(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    return AudioEffectPreset.values.firstWhere(
      (p) => p.name.toLowerCase() == norm,
      orElse: () => AudioEffectPreset.original,
    );
  }
}

@immutable
class DeviceAudioProfile {
  const DeviceAudioProfile({
    this.preset = AudioEffectPreset.original,
    this.crossfadeSec = 0,
    this.loudnessNormalization = false,
    this.bassBoostStrength = 0,
    this.reverbPreset = 0,
  });

  final AudioEffectPreset preset;
  final int crossfadeSec;
  final bool loudnessNormalization;
  final int bassBoostStrength;
  final int reverbPreset;

  Map<String, dynamic> toJson() => {
    'preset': preset.name,
    'crossfadeSec': crossfadeSec,
    'loudnessNormalization': loudnessNormalization,
    'bassBoostStrength': bassBoostStrength,
    'reverbPreset': reverbPreset,
  };

  factory DeviceAudioProfile.fromJson(Map<String, dynamic> json) {
    return DeviceAudioProfile(
      preset: AudioEffectPreset.fromName(json['preset']?.toString()),
      crossfadeSec: ((json['crossfadeSec'] as num?)?.round() ?? 0).clamp(0, 12),
      loudnessNormalization: json['loudnessNormalization'] == true,
      bassBoostStrength: ((json['bassBoostStrength'] as num?)?.round() ?? 0).clamp(0, 1000),
      reverbPreset: ((json['reverbPreset'] as num?)?.round() ?? 0).clamp(0, 6),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DeviceAudioProfile &&
        other.preset == preset &&
        other.crossfadeSec == crossfadeSec &&
        other.loudnessNormalization == loudnessNormalization &&
        other.bassBoostStrength == bassBoostStrength &&
        other.reverbPreset == reverbPreset;
  }

  @override
  int get hashCode => Object.hash(
    preset,
    crossfadeSec,
    loudnessNormalization,
    bassBoostStrength,
    reverbPreset,
  );
}

@immutable
class TrackTrimRange {
  const TrackTrimRange({this.startSec = 0.0, this.endSec = 0.0});

  final double startSec;
  final double endSec;

  bool get isActive => startSec > 0.2 || endSec > startSec + 2.0;

  Map<String, dynamic> toJson() => {
    'startSec': startSec,
    'endSec': endSec,
  };

  factory TrackTrimRange.fromJson(Map<String, dynamic> json) {
    final start = ((json['startSec'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 3600.0);
    final end = ((json['endSec'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 3600.0);
    return TrackTrimRange(startSec: start, endSec: end);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TrackTrimRange &&
        other.startSec == startSec &&
        other.endSec == endSec;
  }

  @override
  int get hashCode => Object.hash(startSec, endSec);
}

extension AudioQualityX on AudioQuality {
  String get label => switch (this) {
    AudioQuality.auto => 'Auto',
    AudioQuality.high => 'High (320 kbps)',
    AudioQuality.medium => 'Medium (160 kbps)',
    AudioQuality.low => 'Low (70 kbps)',
  };

  static AudioQuality fromName(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    return AudioQuality.values.firstWhere(
      (q) => q.name == normalized,
      orElse: () => AudioQuality.auto,
    );
  }
}

extension SleepTimerModeX on SleepTimerMode {
  String get label => switch (this) {
    SleepTimerMode.off => 'Off',
    SleepTimerMode.m15 => '15m',
    SleepTimerMode.m30 => '30m',
    SleepTimerMode.m60 => '60m',
  };

  int get minutes => switch (this) {
    SleepTimerMode.off => 0,
    SleepTimerMode.m15 => 15,
    SleepTimerMode.m30 => 30,
    SleepTimerMode.m60 => 60,
  };
}

enum MoodId {
  all('all', 'All'),
  forYou('for-you', 'For You'),
  chill('chill', 'Chill'),
  focus('focus', 'Focus'),
  lateNight('late-night', 'Late Night'),
  workout('workout', 'Workout'),
  indie('indie', 'Indie'),
  jazz('jazz', 'Jazz');

  const MoodId(this.id, this.label);
  final String id;
  final String label;

  static MoodId fromId(String? value) {
    return MoodId.values.firstWhere(
      (m) => m.id == value,
      orElse: () => MoodId.all,
    );
  }
}

@immutable
class Track {
  const Track({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.artworkUrl,
    this.audioUrl,
    this.youtubeVideoId,
    required this.streamType,
    required this.durationSec,
    required this.genres,
    required this.moods,
    this.releaseYear,
    required this.source,
    this.externalUrl,
    this.explicit = false,
    this.popularity,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final String artworkUrl;
  final String? audioUrl;
  final String? youtubeVideoId;
  final StreamType streamType;
  final int durationSec;
  final List<String> genres;
  final List<String> moods;
  final int? releaseYear;
  final MusicProviderId source;
  final String? externalUrl;
  final bool explicit;
  final int? popularity;

  Track copyWith({
    String? id,
    String? title,
    String? artist,
    String? album,
    String? artworkUrl,
    String? audioUrl,
    bool clearAudioUrl = false,
    String? youtubeVideoId,
    bool clearYoutubeVideoId = false,
    StreamType? streamType,
    int? durationSec,
    List<String>? genres,
    List<String>? moods,
    int? releaseYear,
    MusicProviderId? source,
    String? externalUrl,
    bool? explicit,
    int? popularity,
  }) {
    return Track(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      audioUrl: clearAudioUrl ? null : (audioUrl ?? this.audioUrl),
      youtubeVideoId: clearYoutubeVideoId ? null : (youtubeVideoId ?? this.youtubeVideoId),
      streamType: streamType ?? this.streamType,
      durationSec: durationSec ?? this.durationSec,
      genres: genres ?? this.genres,
      moods: moods ?? this.moods,
      releaseYear: releaseYear ?? this.releaseYear,
      source: source ?? this.source,
      externalUrl: externalUrl ?? this.externalUrl,
      explicit: explicit ?? this.explicit,
      popularity: popularity ?? this.popularity,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'album': album,
    'artworkUrl': artworkUrl,
    'audioUrl': audioUrl,
    'youtubeVideoId': youtubeVideoId,
    'streamType': streamType.name,
    'durationSec': durationSec,
    'genres': genres,
    'moods': moods,
    'releaseYear': releaseYear,
    'source': source.name,
    'externalUrl': externalUrl,
    'explicit': explicit,
    'popularity': popularity,
  };

  factory Track.fromJson(Map<String, dynamic> json) {
    return Track(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? 'Untitled').toString(),
      artist: (json['artist'] ?? 'Unknown Artist').toString(),
      album: (json['album'] ?? '').toString(),
      artworkUrl: (json['artworkUrl'] ?? '').toString(),
      audioUrl: json['audioUrl']?.toString(),
      youtubeVideoId: json['youtubeVideoId']?.toString(),
      streamType: StreamType.values.firstWhere(
        (e) => e.name == json['streamType'],
        orElse: () =>
            (json['youtubeVideoId'] != null &&
                json['youtubeVideoId'].toString().isNotEmpty)
            ? StreamType.youtube
            : StreamType.none,
      ),
      durationSec: (json['durationSec'] as num?)?.round() ?? 180,
      genres: (json['genres'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      moods: (json['moods'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      releaseYear: (json['releaseYear'] as num?)?.toInt(),
      source: MusicProviderId.values.firstWhere(
        (e) => e.name == json['source'],
        orElse: () => MusicProviderId.youtube,
      ),
      externalUrl: json['externalUrl']?.toString(),
      explicit: json['explicit'] == true,
      popularity: (json['popularity'] as num?)?.toInt(),
    );
  }
}

@immutable
class ScoredTrack {
  const ScoredTrack({
    required this.track,
    required this.score,
    required this.matchPercent,
    required this.reasons,
  });

  final Track track;
  final double score;
  final int matchPercent;
  final List<String> reasons;
}

@immutable
class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    required this.description,
    required this.coverUrl,
    required this.trackIds,
    this.tracks = const [],
    required this.createdAt,
    this.isSystem = false,
  });

  final String id;
  final String name;
  final String description;
  final String coverUrl;
  final List<String> trackIds;
  final List<Track> tracks;
  final int createdAt;
  final bool isSystem;

  bool get isLikedSongs =>
      id == 'pl-liked' ||
      (isSystem && name.trim().toLowerCase() == 'liked songs');

  Playlist copyWith({
    String? id,
    String? name,
    String? description,
    String? coverUrl,
    List<String>? trackIds,
    List<Track>? tracks,
    int? createdAt,
    bool? isSystem,
  }) {
    return Playlist(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      coverUrl: coverUrl ?? this.coverUrl,
      trackIds: trackIds ?? this.trackIds,
      tracks: tracks ?? this.tracks,
      createdAt: createdAt ?? this.createdAt,
      isSystem: isSystem ?? this.isSystem,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'coverUrl': coverUrl,
    'trackIds': trackIds,
    if (tracks.isNotEmpty) 'tracks': tracks.map((t) => t.toJson()).toList(),
    'createdAt': createdAt,
    'isSystem': isSystem,
  };

  factory Playlist.fromJson(Map<String, dynamic> json) {
    final parsedTracks = <Track>[];
    final rawTracks = json['tracks'];
    if (rawTracks is List) {
      for (final item in rawTracks) {
        if (item is Map<String, dynamic>) {
          final track = Track.fromJson(item);
          if (track.id.isNotEmpty) parsedTracks.add(track);
        } else if (item is Map) {
          final track = Track.fromJson(Map<String, dynamic>.from(item));
          if (track.id.isNotEmpty) parsedTracks.add(track);
        }
      }
    }

    final rawIds = (json['trackIds'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .where((id) => id.isNotEmpty)
        .toList();
    final effectiveIds = rawIds.isNotEmpty
        ? rawIds
        : parsedTracks.map((t) => t.id).toList();

    return Playlist(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Untitled Playlist').toString(),
      description: (json['description'] ?? '').toString(),
      coverUrl: (json['coverUrl'] ?? '').toString(),
      trackIds: effectiveIds,
      tracks: parsedTracks,
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      isSystem: json['isSystem'] == true,
    );
  }
}

@immutable
class TasteProfile {
  const TasteProfile({
    this.version = 1,
    this.displayName = 'Listener',
    this.genreWeights = const {},
    this.artistWeights = const {},
    this.moodWeights = const {},
    this.likedTrackIds = const [],
    this.dislikedTrackIds = const [],
    this.playCounts = const {},
    this.recentTrackIds = const [],
    this.seedArtists = const [],
    this.preferredMood = MoodId.all,
    this.blockedTrackIds = const [],
    this.blockedArtists = const [],
    this.blockedKeywords = const [],
  });

  final int version;
  final String displayName;
  final Map<String, double> genreWeights;
  final Map<String, double> artistWeights;
  final Map<String, double> moodWeights;
  final List<String> likedTrackIds;
  final List<String> dislikedTrackIds;
  final Map<String, int> playCounts;
  final List<String> recentTrackIds;
  final List<String> seedArtists;
  final MoodId preferredMood;
  final List<String> blockedTrackIds;
  final List<String> blockedArtists;
  final List<String> blockedKeywords;

  TasteProfile copyWith({
    Map<String, double>? genreWeights,
    Map<String, double>? artistWeights,
    Map<String, double>? moodWeights,
    List<String>? likedTrackIds,
    List<String>? dislikedTrackIds,
    Map<String, int>? playCounts,
    List<String>? recentTrackIds,
    List<String>? seedArtists,
    MoodId? preferredMood,
    List<String>? blockedTrackIds,
    List<String>? blockedArtists,
    List<String>? blockedKeywords,
  }) {
    return TasteProfile(
      version: version,
      displayName: displayName,
      genreWeights: genreWeights ?? this.genreWeights,
      artistWeights: artistWeights ?? this.artistWeights,
      moodWeights: moodWeights ?? this.moodWeights,
      likedTrackIds: likedTrackIds ?? this.likedTrackIds,
      dislikedTrackIds: dislikedTrackIds ?? this.dislikedTrackIds,
      playCounts: playCounts ?? this.playCounts,
      recentTrackIds: recentTrackIds ?? this.recentTrackIds,
      seedArtists: seedArtists ?? this.seedArtists,
      preferredMood: preferredMood ?? this.preferredMood,
      blockedTrackIds: blockedTrackIds ?? this.blockedTrackIds,
      blockedArtists: blockedArtists ?? this.blockedArtists,
      blockedKeywords: blockedKeywords ?? this.blockedKeywords,
    );
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    'displayName': displayName,
    'genreWeights': genreWeights,
    'artistWeights': artistWeights,
    'moodWeights': moodWeights,
    'likedTrackIds': likedTrackIds,
    'dislikedTrackIds': dislikedTrackIds,
    'playCounts': playCounts,
    'recentTrackIds': recentTrackIds,
    'seedArtists': seedArtists,
    'preferredMood': preferredMood.id,
    'blockedTrackIds': blockedTrackIds,
    'blockedArtists': blockedArtists,
    'blockedKeywords': blockedKeywords,
  };

  factory TasteProfile.fromJson(Map<String, dynamic> json) {
    Map<String, double> toDoubleMap(dynamic raw) {
      if (raw is! Map) return const {};
      return raw.map(
        (k, v) => MapEntry(k.toString(), (v as num?)?.toDouble() ?? 0.0),
      );
    }

    Map<String, int> toIntMap(dynamic raw) {
      if (raw is! Map) return const {};
      return raw.map(
        (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0),
      );
    }

    return TasteProfile(
      version: (json['version'] as num?)?.toInt() ?? 1,
      displayName: (json['displayName'] ?? 'Listener').toString(),
      genreWeights: toDoubleMap(json['genreWeights']),
      artistWeights: toDoubleMap(json['artistWeights']),
      moodWeights: toDoubleMap(json['moodWeights']),
      likedTrackIds: (json['likedTrackIds'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      dislikedTrackIds: (json['dislikedTrackIds'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      playCounts: toIntMap(json['playCounts']),
      recentTrackIds: (json['recentTrackIds'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      seedArtists: (json['seedArtists'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      preferredMood: MoodId.fromId(json['preferredMood']?.toString()),
      blockedTrackIds: (json['blockedTrackIds'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      blockedArtists: (json['blockedArtists'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      blockedKeywords: (json['blockedKeywords'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}

@immutable
class ApiVault {
  const ApiVault({
    this.version = 1,
    this.youtubeApiKey = '',
    this.githubRepoUrl = 'https://github.com/Xani113/Rivibe',
    this.backendUrl = '',
  });

  /// Fixed default backend URL baked into release builds; can still be overridden
  /// via `--dart-define=RIVIBE_BACKEND_URL=https://...` or Settings -> Sync Server URL.
  static const String defaultBackendUrl = String.fromEnvironment(
    'RIVIBE_BACKEND_URL',
    defaultValue: 'https://rivibe-hazel.vercel.app',
  );

  final int version;
  final String youtubeApiKey;
  final String githubRepoUrl;
  final String backendUrl;

  /// Returns the user's saved backend URL if non-empty, otherwise [defaultBackendUrl].
  String get effectiveBackendUrl {
    final custom = backendUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (custom.isNotEmpty) return custom;
    return defaultBackendUrl.trim().replaceAll(RegExp(r'/+$'), '');
  }

  ApiVault copyWith({
    String? youtubeApiKey,
    String? githubRepoUrl,
    String? backendUrl,
  }) {
    return ApiVault(
      version: version,
      youtubeApiKey: youtubeApiKey ?? this.youtubeApiKey,
      githubRepoUrl: githubRepoUrl ?? this.githubRepoUrl,
      backendUrl: backendUrl ?? this.backendUrl,
    );
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    'youtubeApiKey': youtubeApiKey,
    'githubRepoUrl': githubRepoUrl,
    'backendUrl': backendUrl,
  };

  factory ApiVault.fromJson(Map<String, dynamic> json) {
    final repo = (json['githubRepoUrl'] ?? '').toString().trim();
    return ApiVault(
      version: (json['version'] as num?)?.toInt() ?? 1,
      youtubeApiKey: (json['youtubeApiKey'] ?? '').toString(),
      githubRepoUrl: repo.isEmpty ? 'https://github.com/Xani113/Rivibe' : repo,
      backendUrl: (json['backendUrl'] ?? '').toString(),
    );
  }
}

@immutable
class LyricWord {
  const LyricWord({
    required this.timeSec,
    required this.endSec,
    required this.text,
  });

  final double timeSec;
  final double endSec;
  final String text;

  Map<String, dynamic> toJson() => {
        't': timeSec,
        'e': endSec,
        'w': text,
      };

  factory LyricWord.fromJson(Map<String, dynamic> json) => LyricWord(
        timeSec: (json['t'] as num?)?.toDouble() ?? 0.0,
        endSec: (json['e'] as num?)?.toDouble() ?? 0.0,
        text: (json['w'] ?? '').toString(),
      );
}

@immutable
class LyricLine {
  const LyricLine({
    required this.timeSec,
    required this.text,
    this.words,
  });

  final double timeSec;
  final String text;
  final List<LyricWord>? words;

  Map<String, dynamic> toJson() => {
        't': timeSec,
        's': text,
        if (words != null && words!.isNotEmpty)
          'w': words!.map((w) => w.toJson()).toList(growable: false),
      };

  factory LyricLine.fromJson(Map<String, dynamic> json) {
    final rawWords = json['w'];
    List<LyricWord>? parsedWords;
    if (rawWords is List) {
      final list = rawWords
          .whereType<Map>()
          .map((m) => LyricWord.fromJson(Map<String, dynamic>.from(m)))
          .where((w) => w.text.isNotEmpty)
          .toList(growable: false);
      if (list.isNotEmpty) parsedWords = list;
    }
    return LyricLine(
      timeSec: (json['t'] as num?)?.toDouble() ?? 0.0,
      text: (json['s'] ?? '').toString(),
      words: parsedWords,
    );
  }
}

@immutable
class LyricsResult {
  const LyricsResult({
    required this.artist,
    required this.title,
    required this.lyrics,
    this.syncedLines,
    required this.source,
  });

  final String artist;
  final String title;
  final String lyrics;
  final List<LyricLine>? syncedLines;
  final String source; // 'lrclib' | 'lrclib-search' | 'word-sync' | 'ytmusic' | 'lyricsovh' | 'unavailable'

  bool get hasWordSync =>
      syncedLines != null &&
      syncedLines!.any((l) => l.words != null && l.words!.isNotEmpty);

  Map<String, dynamic> toJson() => {
        'artist': artist,
        'title': title,
        'lyrics': lyrics,
        'source': source,
        if (syncedLines != null && syncedLines!.isNotEmpty)
          'syncedLines': syncedLines!.map((l) => l.toJson()).toList(growable: false),
      };

  factory LyricsResult.fromJson(Map<String, dynamic> json) {
    final rawLines = json['syncedLines'];
    List<LyricLine>? lines;
    if (rawLines is List) {
      final parsed = rawLines
          .whereType<Map>()
          .map((m) => LyricLine.fromJson(Map<String, dynamic>.from(m)))
          .where((l) => l.text.isNotEmpty)
          .toList(growable: false);
      if (parsed.isNotEmpty) lines = parsed;
    }
    return LyricsResult(
      artist: (json['artist'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      lyrics: (json['lyrics'] ?? '').toString(),
      syncedLines: lines,
      source: (json['source'] ?? 'unavailable').toString(),
    );
  }
}

@immutable
class RelatedArtistSummary {
  const RelatedArtistSummary({
    required this.name,
    this.subtitle = '',
    this.artworkUrl = '',
    this.browseId = '',
  });

  final String name;
  final String subtitle;
  final String artworkUrl;
  final String browseId;

  factory RelatedArtistSummary.fromMap(Map<dynamic, dynamic> map) {
    return RelatedArtistSummary(
      name: (map['name'] ?? map['title'] ?? '').toString(),
      subtitle: (map['subtitle'] ?? '').toString(),
      artworkUrl: (map['artworkUrl'] ?? '').toString(),
      browseId: (map['browseId'] ?? '').toString(),
    );
  }
}

@immutable
class ArtistProfileInfo {
  const ArtistProfileInfo({
    required this.name,
    required this.subtitle,
    required this.bio,
    required this.artworkUrl,
    required this.genres,
    required this.topTracks,
    this.monthlyAudience = '',
    this.albums = const [],
    this.singles = const [],
    this.playlists = const [],
    this.relatedArtists = const [],
    this.albumsMoreBrowseId = '',
    this.singlesMoreBrowseId = '',
    this.playlistsMoreBrowseId = '',
    this.isVerified = true,
  });

  final String name;
  final String subtitle;
  final String bio;
  final String artworkUrl;
  final List<String> genres;
  final List<Track> topTracks;
  final String monthlyAudience;
  final List<RemotePlaylistSummary> albums;
  final List<RemotePlaylistSummary> singles;
  final List<RemotePlaylistSummary> playlists;
  final List<RelatedArtistSummary> relatedArtists;
  final String albumsMoreBrowseId;
  final String singlesMoreBrowseId;
  final String playlistsMoreBrowseId;
  final bool isVerified;
}

@immutable
class NativePlaybackSnapshot {
  const NativePlaybackSnapshot({
    required this.trackId,
    required this.isPlaying,
    required this.currentTime,
    required this.duration,
    required this.isBuffering,
  });

  final String trackId;
  final bool isPlaying;
  final double currentTime;
  final double duration;
  final bool isBuffering;

  factory NativePlaybackSnapshot.fromMap(Map<dynamic, dynamic> map) {
    return NativePlaybackSnapshot(
      trackId: (map['trackId'] ?? '').toString(),
      isPlaying: map['isPlaying'] == true,
      currentTime: (map['currentTime'] as num?)?.toDouble() ?? 0.0,
      duration: (map['duration'] as num?)?.toDouble() ?? 0.0,
      isBuffering: map['isBuffering'] == true,
    );
  }
}

@immutable
class PlayerSettings {
  const PlayerSettings({
    this.version = 1,
    this.crossfadeSec = 0,
    this.gapless = true,
    this.skipSilence = false,
    this.loudnessNormalization = false,
    this.audioQuality = AudioQuality.auto,
    this.playbackSpeed = 1.0,
    this.pitchSemitones = 0,
    this.dynamicAlbumTint = true,
    this.lyricsAutoLoad = true,
    this.lyricsFontScale = 1.15,
    this.contentCountry = 'AUTO',
    this.hideExplicit = false,
    this.pauseListenHistory = false,
    this.autoCacheMostPlayed = true,
    this.autoCacheMinPlays = 2,
    this.maxOfflineCacheMb = 500,
    this.autoplayEnabled = true,
    this.activePreset = AudioEffectPreset.original,
    this.bassBoostStrength = 0,
    this.reverbPreset = 0,
    this.smartCrossfade = false,
    this.autoSwitchDeviceProfile = true,
    this.deviceProfiles = const {},
    this.trackAudioPresets = const {},
    this.playlistAudioPresets = const {},
    this.trackTrims = const {},
    this.studioAudioOnly = false,
    this.autoplayEnergyBias = 0.0,
    this.preferLocalFiles = true,
    this.pureBlackOled = true,
    this.hapticsEnabled = true,
  });

  final int version;
  final int crossfadeSec;
  final bool gapless;
  final bool skipSilence;
  final bool loudnessNormalization;
  final AudioQuality audioQuality;
  final double playbackSpeed;
  final int pitchSemitones;
  final bool dynamicAlbumTint;
  final bool lyricsAutoLoad;
  final double lyricsFontScale;
  final String contentCountry;
  final bool hideExplicit;
  final bool pauseListenHistory;
  final bool autoCacheMostPlayed;
  final int autoCacheMinPlays;
  final int maxOfflineCacheMb;
  final bool autoplayEnabled;
  final AudioEffectPreset activePreset;
  final int bassBoostStrength;
  final int reverbPreset;
  final bool smartCrossfade;
  final bool autoSwitchDeviceProfile;
  final Map<String, DeviceAudioProfile> deviceProfiles;
  final Map<String, AudioEffectPreset> trackAudioPresets;
  final Map<String, AudioEffectPreset> playlistAudioPresets;
  final Map<String, TrackTrimRange> trackTrims;
  final bool studioAudioOnly;
  final double autoplayEnergyBias;
  final bool preferLocalFiles;
  final bool pureBlackOled;
  final bool hapticsEnabled;

  static int clampAutoCacheMinPlays(int value) => value.clamp(1, 10);

  static int clampMaxOfflineCacheMb(int value) => value.clamp(100, 4096);

  static int clampBassBoost(int value) => value.clamp(0, 1000);

  static int clampReverbPreset(int value) => value.clamp(0, 6);

  static double clampEnergyBias(double value) =>
      value.isFinite ? value.clamp(-1.0, 1.0).toDouble() : 0.0;

  double get pitchRatio => math.pow(2.0, pitchSemitones / 12.0).toDouble();

  static int clampCrossfade(int value) => value.clamp(0, 12);

  static double clampSpeed(double value) {
    if (!value.isFinite) return 1.0;
    return ((value.clamp(0.5, 2.0) * 100).roundToDouble()) / 100.0;
  }

  static int clampPitchSemitones(int value) => value.clamp(-6, 6);

  static double clampLyricsFontScale(double value) {
    if (!value.isFinite) return 1.0;
    return ((value.clamp(0.85, 1.4) * 100).roundToDouble()) / 100.0;
  }

  static String normalizeCountry(String? raw) {
    final trimmed = (raw ?? '').trim().toUpperCase();
    if (trimmed.isEmpty || trimmed == 'AUTO') return 'AUTO';
    if (RegExp(r'^[A-Z]{2}$').hasMatch(trimmed)) return trimmed;
    return 'AUTO';
  }

  PlayerSettings copyWith({
    int? crossfadeSec,
    bool? gapless,
    bool? skipSilence,
    bool? loudnessNormalization,
    AudioQuality? audioQuality,
    double? playbackSpeed,
    int? pitchSemitones,
    bool? dynamicAlbumTint,
    bool? lyricsAutoLoad,
    double? lyricsFontScale,
    String? contentCountry,
    bool? hideExplicit,
    bool? pauseListenHistory,
    bool? autoCacheMostPlayed,
    int? autoCacheMinPlays,
    int? maxOfflineCacheMb,
    bool? autoplayEnabled,
    AudioEffectPreset? activePreset,
    int? bassBoostStrength,
    int? reverbPreset,
    bool? smartCrossfade,
    bool? autoSwitchDeviceProfile,
    Map<String, DeviceAudioProfile>? deviceProfiles,
    Map<String, AudioEffectPreset>? trackAudioPresets,
    Map<String, AudioEffectPreset>? playlistAudioPresets,
    Map<String, TrackTrimRange>? trackTrims,
    bool? studioAudioOnly,
    double? autoplayEnergyBias,
    bool? preferLocalFiles,
    bool? pureBlackOled,
    bool? hapticsEnabled,
  }) {
    return PlayerSettings(
      version: version,
      crossfadeSec: crossfadeSec != null
          ? clampCrossfade(crossfadeSec)
          : this.crossfadeSec,
      gapless: gapless ?? this.gapless,
      skipSilence: skipSilence ?? this.skipSilence,
      loudnessNormalization:
          loudnessNormalization ?? this.loudnessNormalization,
      audioQuality: audioQuality ?? this.audioQuality,
      playbackSpeed: playbackSpeed != null
          ? clampSpeed(playbackSpeed)
          : this.playbackSpeed,
      pitchSemitones: pitchSemitones != null
          ? clampPitchSemitones(pitchSemitones)
          : this.pitchSemitones,
      dynamicAlbumTint: dynamicAlbumTint ?? this.dynamicAlbumTint,
      lyricsAutoLoad: lyricsAutoLoad ?? this.lyricsAutoLoad,
      lyricsFontScale: lyricsFontScale != null
          ? clampLyricsFontScale(lyricsFontScale)
          : this.lyricsFontScale,
      contentCountry: contentCountry != null
          ? normalizeCountry(contentCountry)
          : this.contentCountry,
      hideExplicit: hideExplicit ?? this.hideExplicit,
      pauseListenHistory: pauseListenHistory ?? this.pauseListenHistory,
      autoCacheMostPlayed: autoCacheMostPlayed ?? this.autoCacheMostPlayed,
      autoCacheMinPlays: autoCacheMinPlays != null
          ? clampAutoCacheMinPlays(autoCacheMinPlays)
          : this.autoCacheMinPlays,
      maxOfflineCacheMb: maxOfflineCacheMb != null
          ? clampMaxOfflineCacheMb(maxOfflineCacheMb)
          : this.maxOfflineCacheMb,
      autoplayEnabled: autoplayEnabled ?? this.autoplayEnabled,
      activePreset: activePreset ?? this.activePreset,
      bassBoostStrength: bassBoostStrength != null
          ? clampBassBoost(bassBoostStrength)
          : this.bassBoostStrength,
      reverbPreset: reverbPreset != null
          ? clampReverbPreset(reverbPreset)
          : this.reverbPreset,
      smartCrossfade: smartCrossfade ?? this.smartCrossfade,
      autoSwitchDeviceProfile: autoSwitchDeviceProfile ?? this.autoSwitchDeviceProfile,
      deviceProfiles: deviceProfiles ?? this.deviceProfiles,
      trackAudioPresets: trackAudioPresets ?? this.trackAudioPresets,
      playlistAudioPresets: playlistAudioPresets ?? this.playlistAudioPresets,
      trackTrims: trackTrims ?? this.trackTrims,
      studioAudioOnly: studioAudioOnly ?? this.studioAudioOnly,
      autoplayEnergyBias: autoplayEnergyBias != null
          ? clampEnergyBias(autoplayEnergyBias)
          : this.autoplayEnergyBias,
      preferLocalFiles: preferLocalFiles ?? this.preferLocalFiles,
      pureBlackOled: pureBlackOled ?? this.pureBlackOled,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
    );
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    'crossfadeSec': crossfadeSec,
    'gapless': gapless,
    'skipSilence': skipSilence,
    'loudnessNormalization': loudnessNormalization,
    'audioQuality': audioQuality.name,
    'playbackSpeed': playbackSpeed,
    'pitchSemitones': pitchSemitones,
    'dynamicAlbumTint': dynamicAlbumTint,
    'lyricsAutoLoad': lyricsAutoLoad,
    'lyricsFontScale': lyricsFontScale,
    'contentCountry': contentCountry,
    'hideExplicit': hideExplicit,
    'pauseListenHistory': pauseListenHistory,
    'autoCacheMostPlayed': autoCacheMostPlayed,
    'autoCacheMinPlays': autoCacheMinPlays,
    'maxOfflineCacheMb': maxOfflineCacheMb,
    'autoplayEnabled': autoplayEnabled,
    'activePreset': activePreset.name,
    'bassBoostStrength': bassBoostStrength,
    'reverbPreset': reverbPreset,
    'smartCrossfade': smartCrossfade,
    'autoSwitchDeviceProfile': autoSwitchDeviceProfile,
    'deviceProfiles': deviceProfiles.map((k, v) => MapEntry(k, v.toJson())),
    'trackAudioPresets': trackAudioPresets.map((k, v) => MapEntry(k, v.name)),
    'playlistAudioPresets': playlistAudioPresets.map((k, v) => MapEntry(k, v.name)),
    'trackTrims': trackTrims.map((k, v) => MapEntry(k, v.toJson())),
    'studioAudioOnly': studioAudioOnly,
    'autoplayEnergyBias': autoplayEnergyBias,
    'preferLocalFiles': preferLocalFiles,
    'pureBlackOled': pureBlackOled,
    'hapticsEnabled': hapticsEnabled,
  };

  static int _safeIntRound(dynamic raw, int fallback) {
    if (raw is int) return raw;
    if (raw is num && raw.isFinite) return raw.round();
    return fallback;
  }

  static int _safeIntTrunc(dynamic raw, int fallback) {
    if (raw is int) return raw;
    if (raw is num && raw.isFinite) return raw.toInt();
    return fallback;
  }

  static double _safeDouble(dynamic raw, double fallback) {
    if (raw is num && raw.isFinite) return raw.toDouble();
    return fallback;
  }

  factory PlayerSettings.fromJson(Map<String, dynamic> json) {
    final rawCrossfade = _safeIntRound(json['crossfadeSec'], 0);
    final rawSpeed = _safeDouble(json['playbackSpeed'], 1.0);
    final rawPitch = _safeIntRound(json['pitchSemitones'], 0);
    final rawFontScale = _safeDouble(json['lyricsFontScale'], 1.15);
    final rawQuality = json['audioQuality'];
    final rawCountry = json['contentCountry'];

    return PlayerSettings(
      version: _safeIntTrunc(json['version'], 1),
      crossfadeSec: clampCrossfade(rawCrossfade),
      gapless: json['gapless'] is bool ? json['gapless'] as bool : true,
      skipSilence: json['skipSilence'] is bool
          ? json['skipSilence'] as bool
          : false,
      loudnessNormalization: json['loudnessNormalization'] is bool
          ? json['loudnessNormalization'] as bool
          : false,
      audioQuality: AudioQualityX.fromName(
        rawQuality is String ? rawQuality : null,
      ),
      playbackSpeed: clampSpeed(rawSpeed),
      pitchSemitones: clampPitchSemitones(rawPitch),
      dynamicAlbumTint: json['dynamicAlbumTint'] is bool
          ? json['dynamicAlbumTint'] as bool
          : true,
      lyricsAutoLoad: json['lyricsAutoLoad'] is bool
          ? json['lyricsAutoLoad'] as bool
          : true,
      lyricsFontScale: clampLyricsFontScale(rawFontScale),
      contentCountry: normalizeCountry(
        rawCountry is String ? rawCountry : null,
      ),
      hideExplicit: json['hideExplicit'] is bool
          ? json['hideExplicit'] as bool
          : false,
      pauseListenHistory: json['pauseListenHistory'] is bool
          ? json['pauseListenHistory'] as bool
          : false,
      autoCacheMostPlayed: json['autoCacheMostPlayed'] is bool
          ? json['autoCacheMostPlayed'] as bool
          : true,
      autoCacheMinPlays: clampAutoCacheMinPlays(
        _safeIntRound(json['autoCacheMinPlays'], 2),
      ),
      maxOfflineCacheMb: clampMaxOfflineCacheMb(
        _safeIntRound(json['maxOfflineCacheMb'], 500),
      ),
      autoplayEnabled: json['autoplayEnabled'] is bool
          ? json['autoplayEnabled'] as bool
          : true,
      activePreset: AudioEffectPreset.fromName(json['activePreset']?.toString()),
      bassBoostStrength: clampBassBoost(_safeIntRound(json['bassBoostStrength'], 0)),
      reverbPreset: clampReverbPreset(_safeIntRound(json['reverbPreset'], 0)),
      smartCrossfade: json['smartCrossfade'] == true,
      autoSwitchDeviceProfile: json['autoSwitchDeviceProfile'] is bool
          ? json['autoSwitchDeviceProfile'] as bool
          : true,
      deviceProfiles: _parseDeviceProfiles(json['deviceProfiles']),
      trackAudioPresets: _parsePresetMap(json['trackAudioPresets']),
      playlistAudioPresets: _parsePresetMap(json['playlistAudioPresets']),
      trackTrims: _parseTrackTrims(json['trackTrims']),
      studioAudioOnly: json['studioAudioOnly'] == true,
      autoplayEnergyBias: clampEnergyBias(_safeDouble(json['autoplayEnergyBias'], 0.0)),
      preferLocalFiles: json['preferLocalFiles'] is bool
          ? json['preferLocalFiles'] as bool
          : true,
      pureBlackOled: json['pureBlackOled'] is bool
          ? json['pureBlackOled'] as bool
          : true,
      hapticsEnabled: json['hapticsEnabled'] is bool
          ? json['hapticsEnabled'] as bool
          : true,
    );
  }

  static Map<String, DeviceAudioProfile> _parseDeviceProfiles(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, DeviceAudioProfile>{};
    raw.forEach((k, v) {
      if (v is Map) {
        out[k.toString()] = DeviceAudioProfile.fromJson(Map<String, dynamic>.from(v));
      }
    });
    return out;
  }

  static Map<String, AudioEffectPreset> _parsePresetMap(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, AudioEffectPreset>{};
    raw.forEach((k, v) {
      out[k.toString()] = AudioEffectPreset.fromName(v?.toString());
    });
    return out;
  }

  static Map<String, TrackTrimRange> _parseTrackTrims(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, TrackTrimRange>{};
    raw.forEach((k, v) {
      if (v is Map) {
        final trim = TrackTrimRange.fromJson(Map<String, dynamic>.from(v));
        if (trim.isActive) out[k.toString()] = trim;
      }
    });
    return out;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PlayerSettings &&
        other.version == version &&
        other.crossfadeSec == crossfadeSec &&
        other.gapless == gapless &&
        other.skipSilence == skipSilence &&
        other.loudnessNormalization == loudnessNormalization &&
        other.audioQuality == audioQuality &&
        other.playbackSpeed == playbackSpeed &&
        other.pitchSemitones == pitchSemitones &&
        other.dynamicAlbumTint == dynamicAlbumTint &&
        other.lyricsAutoLoad == lyricsAutoLoad &&
        other.lyricsFontScale == lyricsFontScale &&
        other.contentCountry == contentCountry &&
        other.hideExplicit == hideExplicit &&
        other.pauseListenHistory == pauseListenHistory &&
        other.autoCacheMostPlayed == autoCacheMostPlayed &&
        other.autoCacheMinPlays == autoCacheMinPlays &&
        other.maxOfflineCacheMb == maxOfflineCacheMb &&
        other.autoplayEnabled == autoplayEnabled &&
        other.activePreset == activePreset &&
        other.bassBoostStrength == bassBoostStrength &&
        other.reverbPreset == reverbPreset &&
        other.smartCrossfade == smartCrossfade &&
        other.autoSwitchDeviceProfile == autoSwitchDeviceProfile &&
        mapEquals(other.deviceProfiles, deviceProfiles) &&
        mapEquals(other.trackAudioPresets, trackAudioPresets) &&
        mapEquals(other.playlistAudioPresets, playlistAudioPresets) &&
        mapEquals(other.trackTrims, trackTrims) &&
        other.studioAudioOnly == studioAudioOnly &&
        other.autoplayEnergyBias == autoplayEnergyBias &&
        other.preferLocalFiles == preferLocalFiles &&
        other.pureBlackOled == pureBlackOled &&
        other.hapticsEnabled == hapticsEnabled;
  }

  @override
  int get hashCode => Object.hashAll([
    version,
    crossfadeSec,
    gapless,
    skipSilence,
    loudnessNormalization,
    audioQuality,
    playbackSpeed,
    pitchSemitones,
    dynamicAlbumTint,
    lyricsAutoLoad,
    lyricsFontScale,
    contentCountry,
    hideExplicit,
    pauseListenHistory,
    autoCacheMostPlayed,
    autoCacheMinPlays,
    maxOfflineCacheMb,
    autoplayEnabled,
    activePreset,
    bassBoostStrength,
    reverbPreset,
    smartCrossfade,
    autoSwitchDeviceProfile,
    deviceProfiles.length,
    trackAudioPresets.length,
    playlistAudioPresets.length,
    trackTrims.length,
    studioAudioOnly,
    autoplayEnergyBias,
    preferLocalFiles,
    pureBlackOled,
    hapticsEnabled,
  ]);
}

@immutable
class CachedAudioEntry {
  const CachedAudioEntry({
    required this.trackId,
    required this.youtubeVideoId,
    required this.title,
    required this.artist,
    required this.album,
    required this.artworkUrl,
    required this.durationSec,
    required this.playCount,
    required this.lastPlayedMs,
    required this.byteSize,
    required this.pinned,
    required this.localUri,
  });

  final String trackId;
  final String youtubeVideoId;
  final String title;
  final String artist;
  final String album;
  final String artworkUrl;
  final int durationSec;
  final int playCount;
  final int lastPlayedMs;
  final int byteSize;
  final bool pinned;
  final String localUri;

  Track toTrack() => Track(
        id: trackId,
        title: title,
        artist: artist,
        album: album,
        artworkUrl: artworkUrl,
        audioUrl: localUri.isNotEmpty ? localUri : null,
        youtubeVideoId: youtubeVideoId.isNotEmpty ? youtubeVideoId : null,
        streamType: StreamType.full,
        durationSec: durationSec > 0 ? durationSec : 180,
        genres: const ['Cached'],
        moods: const ['for-you'],
        source: youtubeVideoId.isNotEmpty ? MusicProviderId.youtube : MusicProviderId.audius,
      );

  factory CachedAudioEntry.fromMap(Map<dynamic, dynamic> map) => CachedAudioEntry(
        trackId: (map['trackId'] ?? '').toString(),
        youtubeVideoId: (map['youtubeVideoId'] ?? '').toString(),
        title: (map['title'] ?? 'Track').toString(),
        artist: (map['artist'] ?? 'Unknown Artist').toString(),
        album: (map['album'] ?? '').toString(),
        artworkUrl: (map['artworkUrl'] ?? '').toString(),
        durationSec: (map['durationSec'] as num?)?.toInt() ?? 180,
        playCount: (map['playCount'] as num?)?.toInt() ?? 1,
        lastPlayedMs: (map['lastPlayedMs'] as num?)?.toInt() ?? 0,
        byteSize: (map['byteSize'] as num?)?.toInt() ?? 0,
        pinned: map['pinned'] == true,
        localUri: (map['localUri'] ?? '').toString(),
      );
}

@immutable
class ExploreCategory {
  const ExploreCategory({
    required this.id,
    required this.title,
    required this.colorValue,
    this.browseId = '',
    this.params = '',
    this.artworkUrl = '',
    this.query = '',
  });

  final String id;
  final String title;
  final int colorValue;
  final String browseId;
  final String params;
  final String artworkUrl;
  final String query;

  ExploreCategory copyWith({
    String? id,
    String? title,
    int? colorValue,
    String? browseId,
    String? params,
    String? artworkUrl,
    String? query,
  }) {
    return ExploreCategory(
      id: id ?? this.id,
      title: title ?? this.title,
      colorValue: colorValue ?? this.colorValue,
      browseId: browseId ?? this.browseId,
      params: params ?? this.params,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      query: query ?? this.query,
    );
  }

  factory ExploreCategory.fromMap(
    Map<dynamic, dynamic> map, {
    int fallbackColor = 0xFF7C5CFF,
  }) {
    final rawColor = (map['colorValue'] as num?)?.toInt() ?? 0;
    final safeColor = rawColor != 0
        ? ((rawColor & 0x00FFFFFF) | 0xFF000000)
        : fallbackColor;
    final title = (map['title'] ?? '').toString().trim();
    return ExploreCategory(
      id: (map['id'] ?? title).toString(),
      title: title.isEmpty ? 'Browse' : title,
      colorValue: safeColor,
      browseId: (map['browseId'] ?? '').toString(),
      params: (map['params'] ?? '').toString(),
      artworkUrl: (map['artworkUrl'] ?? '').toString(),
      query: (map['query'] ?? title).toString(),
    );
  }
}

@immutable
class RemotePlaylistSummary {
  const RemotePlaylistSummary({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.artworkUrl = '',
    this.browseId = '',
    this.playlistId = '',
    this.youtubeVideoId = '',
    this.itemType = 'playlist',
    this.collageArtworks = const [],
    this.explicit = false,
  });

  final String id;
  final String title;
  final String subtitle;
  final String artworkUrl;
  final String browseId;
  final String playlistId;
  final String youtubeVideoId;
  final String itemType; // 'playlist' | 'track'
  final List<String> collageArtworks;
  final bool explicit;

  bool get isPlayableTrack => itemType == 'track' && youtubeVideoId.isNotEmpty;

  factory RemotePlaylistSummary.fromMap(Map<dynamic, dynamic> map) {
    final rawCollageArtworks =
        map['collageArtworks'] as List<dynamic>? ??
        map['artworkUrls'] as List<dynamic>? ??
        const <dynamic>[];
    return RemotePlaylistSummary(
      id: (map['id'] ?? '').toString(),
      title: (map['title'] ?? '').toString(),
      subtitle: (map['subtitle'] ?? map['viewCountText'] ?? map['artist'] ?? '')
          .toString(),
      artworkUrl: (map['artworkUrl'] ?? '').toString(),
      browseId: (map['browseId'] ?? '').toString(),
      playlistId: (map['playlistId'] ?? '').toString(),
      youtubeVideoId: (map['youtubeVideoId'] ?? '').toString(),
      itemType: (map['itemType'] ?? 'playlist').toString(),
      collageArtworks: rawCollageArtworks
          .map((e) => e.toString())
          .where((s) => s.isNotEmpty)
          .toList(growable: false),
      explicit: map['explicit'] == true,
    );
  }
}

@immutable
class BrowseCategoryResult {
  const BrowseCategoryResult({
    this.tracks = const [],
    this.playlists = const [],
  });

  final List<Track> tracks;
  final List<RemotePlaylistSummary> playlists;
}

enum HomeShelfKind {
  similarToArtist,
  communityPlaylists,
  editorial,
  newReleases;

  static HomeShelfKind fromName(String? raw) {
    return switch (raw) {
      'similarToArtist' || 'similar_artist' => HomeShelfKind.similarToArtist,
      'communityPlaylists' ||
      'community_playlists' => HomeShelfKind.communityPlaylists,
      'newReleases' || 'new_releases' => HomeShelfKind.newReleases,
      _ => HomeShelfKind.editorial,
    };
  }
}

@immutable
class HomeShelf {
  const HomeShelf({
    required this.id,
    required this.title,
    this.strapline = '',
    required this.kind,
    this.headerArtworkUrl = '',
    this.moreBrowseId = '',
    this.items = const [],
  });

  final String id;
  final String title;
  final String strapline;
  final HomeShelfKind kind;
  final String headerArtworkUrl;
  final String moreBrowseId;
  final List<RemotePlaylistSummary> items;

  factory HomeShelf.fromMap(Map<dynamic, dynamic> map) {
    final rawItems = map['items'] as List<dynamic>? ?? const [];
    return HomeShelf(
      id: (map['id'] ?? '').toString(),
      title: (map['title'] ?? '').toString(),
      strapline: (map['strapline'] ?? map['kicker'] ?? '').toString(),
      kind: HomeShelfKind.fromName((map['kind'] ?? map['type'])?.toString()),
      headerArtworkUrl:
          (map['headerArtworkUrl'] ?? map['artistAvatarUrl'] ?? '').toString(),
      moreBrowseId: (map['moreBrowseId'] ?? '').toString(),
      items: rawItems
          .whereType<Map<dynamic, dynamic>>()
          .map(RemotePlaylistSummary.fromMap)
          .where((item) => item.title.isNotEmpty)
          .toList(growable: false),
    );
  }
}

@immutable
class RemotePlaylistDetail {
  const RemotePlaylistDetail({
    this.title = '',
    this.subtitle = '',
    this.artworkUrl = '',
    this.tracks = const [],
  });

  final String title;
  final String subtitle;
  final String artworkUrl;
  final List<Track> tracks;
}

@immutable
class UserAccount {
  const UserAccount({
    required this.id,
    required this.email,
    required this.displayName,
    required this.createdAtMs,
    this.lastSyncedAtMs,
    this.remoteToken,
  });

  final String id;
  final String email;
  final String displayName;
  final int createdAtMs;
  final int? lastSyncedAtMs;
  final String? remoteToken;

  String get initial {
    final trimmed = displayName.trim();
    if (trimmed.isNotEmpty) return trimmed.substring(0, 1).toUpperCase();
    final e = email.trim();
    return e.isNotEmpty ? e.substring(0, 1).toUpperCase() : 'R';
  }

  UserAccount copyWith({
    String? id,
    String? email,
    String? displayName,
    int? createdAtMs,
    int? lastSyncedAtMs,
    String? remoteToken,
  }) {
    return UserAccount(
      id: id ?? this.id,
      email: email ?? this.email,
      displayName: displayName ?? this.displayName,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      lastSyncedAtMs: lastSyncedAtMs ?? this.lastSyncedAtMs,
      remoteToken: remoteToken ?? this.remoteToken,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'displayName': displayName,
        'createdAtMs': createdAtMs,
        if (lastSyncedAtMs != null) 'lastSyncedAtMs': lastSyncedAtMs,
        if (remoteToken != null) 'remoteToken': remoteToken,
      };

  factory UserAccount.fromJson(Map<String, dynamic> json) => UserAccount(
        id: json['id']?.toString() ?? '',
        email: json['email']?.toString() ?? '',
        displayName: json['displayName']?.toString() ?? 'Listener',
        createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
        lastSyncedAtMs: (json['lastSyncedAtMs'] as num?)?.toInt(),
        remoteToken: json['remoteToken']?.toString(),
      );
}
