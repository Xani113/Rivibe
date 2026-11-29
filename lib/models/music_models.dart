import 'package:flutter/foundation.dart';

enum MusicProviderId { itunes, audius, youtube, lyricsovh, seed }

enum StreamType { full, preview, youtube, none }

enum AppTab { home, search, library, settings }

enum RepeatMode { off, all, one }

enum SleepTimerMode { off, m15, m30, m60 }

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
    String? youtubeVideoId,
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
      audioUrl: audioUrl ?? this.audioUrl,
      youtubeVideoId: youtubeVideoId ?? this.youtubeVideoId,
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
        orElse: () => (json['youtubeVideoId'] != null && json['youtubeVideoId'].toString().isNotEmpty)
            ? StreamType.youtube
            : StreamType.none,
      ),
      durationSec: (json['durationSec'] as num?)?.round() ?? 180,
      genres: (json['genres'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
      moods: (json['moods'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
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
    required this.createdAt,
    this.isSystem = false,
  });

  final String id;
  final String name;
  final String description;
  final String coverUrl;
  final List<String> trackIds;
  final int createdAt;
  final bool isSystem;

  bool get isLikedSongs =>
      id == 'pl-liked' || (isSystem && name.trim().toLowerCase() == 'liked songs');

  Playlist copyWith({
    String? id,
    String? name,
    String? description,
    String? coverUrl,
    List<String>? trackIds,
    int? createdAt,
    bool? isSystem,
  }) {
    return Playlist(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      coverUrl: coverUrl ?? this.coverUrl,
      trackIds: trackIds ?? this.trackIds,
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
        'createdAt': createdAt,
        'isSystem': isSystem,
      };

  factory Playlist.fromJson(Map<String, dynamic> json) {
    return Playlist(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Untitled Playlist').toString(),
      description: (json['description'] ?? '').toString(),
      coverUrl: (json['coverUrl'] ?? '').toString(),
      trackIds: (json['trackIds'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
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
      };

  factory TasteProfile.fromJson(Map<String, dynamic> json) {
    Map<String, double> toDoubleMap(dynamic raw) {
      if (raw is! Map) return const {};
      return raw.map((k, v) => MapEntry(k.toString(), (v as num?)?.toDouble() ?? 0.0));
    }

    Map<String, int> toIntMap(dynamic raw) {
      if (raw is! Map) return const {};
      return raw.map((k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0));
    }

    return TasteProfile(
      version: (json['version'] as num?)?.toInt() ?? 1,
      displayName: (json['displayName'] ?? 'Listener').toString(),
      genreWeights: toDoubleMap(json['genreWeights']),
      artistWeights: toDoubleMap(json['artistWeights']),
      moodWeights: toDoubleMap(json['moodWeights']),
      likedTrackIds: (json['likedTrackIds'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
      dislikedTrackIds: (json['dislikedTrackIds'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
      playCounts: toIntMap(json['playCounts']),
      recentTrackIds: (json['recentTrackIds'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
      seedArtists: (json['seedArtists'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
      preferredMood: MoodId.fromId(json['preferredMood']?.toString()),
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

  final int version;
  final String youtubeApiKey;
  final String githubRepoUrl;
  final String backendUrl;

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
class LyricLine {
  const LyricLine({required this.timeSec, required this.text});
  final double timeSec;
  final String text;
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
  final String source; // 'lyricsovh' | 'lrclib' | 'unavailable'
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
  });

  final String name;
  final String subtitle;
  final String bio;
  final String artworkUrl;
  final List<String> genres;
  final List<Track> topTracks;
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
