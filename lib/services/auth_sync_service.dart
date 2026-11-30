import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/music_models.dart';
import 'account_db.dart';
import 'seed_catalog.dart';

class AuthSyncService {
  AuthSyncService(this._db, [http.Client? client]) : _client = client ?? http.Client();

  final AccountDb _db;
  final http.Client _client;

  Future<UserAccount> signUp({
    required String displayName,
    required String email,
    required String password,
    String backendUrl = '',
  }) async {
    final cleanBackend = backendUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleanBackend.isNotEmpty) {
      final remote = await _remoteAuth(
        '$cleanBackend/api/auth/register',
        {
          'displayName': displayName.trim(),
          'email': email.trim(),
          'password': password,
        },
      );
      await _db.upsertMirrorUser(account: remote, password: password);
      return remote;
    }

    return _db.signUp(
      displayName: displayName,
      email: email,
      password: password,
    );
  }

  Future<UserAccount> login({
    required String email,
    required String password,
    String backendUrl = '',
  }) async {
    final cleanBackend = backendUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleanBackend.isNotEmpty) {
      final remote = await _remoteAuth(
        '$cleanBackend/api/auth/login',
        {'email': email.trim(), 'password': password},
      );
      await _db.upsertMirrorUser(account: remote, password: password);
      return remote;
    }

    return _db.login(email: email, password: password);
  }

  Future<void> saveSnapshot({
    required UserAccount account,
    required TasteProfile tasteProfile,
    required List<Playlist> playlists,
    required List<Track> catalogTracks,
    String backendUrl = '',
  }) async {
    final relevantIds = <String>{
      ...tasteProfile.likedTrackIds,
      for (final pl in playlists) ...pl.trackIds,
    };
    final trackMap = {for (final t in catalogTracks) t.id: t};
    final savedTracks = relevantIds
        .map((id) => trackMap[id])
        .whereType<Track>()
        .toList(growable: false);

    await _db.saveSnapshot(
      userId: account.id,
      tasteProfile: tasteProfile,
      playlists: playlists,
      tracks: savedTracks,
    );

    final cleanBackend = backendUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final token = account.remoteToken;
    if (cleanBackend.isEmpty || token == null || token.isEmpty) return;

    try {
      final likedTracks = tasteProfile.likedTrackIds
          .map((id) => trackMap[id])
          .whereType<Track>()
          .take(250)
          .map(_trackToCloudJson)
          .toList(growable: false);

      final cloudPlaylists = playlists
          .where((p) => !p.isSystem && p.id != 'pl-liked')
          .map((p) => {
                'id': p.id,
                'name': p.name,
                'description': p.description,
                'coverUrl': p.coverUrl,
                'createdAt': p.createdAt,
                'tracks': p.trackIds
                    .map((id) => trackMap[id])
                    .whereType<Track>()
                    .take(500)
                    .map(_trackToCloudJson)
                    .toList(growable: false),
              })
          .toList(growable: false);

      await _client
          .put(
            Uri.parse('$cleanBackend/api/library'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'displayName': account.displayName,
              'genreWeights': tasteProfile.genreWeights,
              'artistWeights': tasteProfile.artistWeights,
              'moodWeights': tasteProfile.moodWeights,
              'likedTracks': likedTracks,
              'dislikedTrackIds': tasteProfile.dislikedTrackIds.take(200).toList(),
              'recentTrackIds': tasteProfile.recentTrackIds.take(60).toList(),
              'seedArtists': tasteProfile.seedArtists.take(30).toList(),
              'preferredMood': 'all',
              'playlists': cloudPlaylists,
            }),
          )
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      // Offline mutations remain persisted safely in local AccountDb.
    }
  }

  Future<AccountSnapshot?> loadSnapshot({
    required UserAccount account,
    String backendUrl = '',
  }) async {
    final cleanBackend = backendUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final token = account.remoteToken;
    if (cleanBackend.isNotEmpty && token != null && token.isNotEmpty) {
      try {
        final res = await _client
            .get(
              Uri.parse('$cleanBackend/api/library'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200) {
          final parsed = jsonDecode(res.body) as Map<String, dynamic>;
          final snapshot = _decodeRemoteLibrary(parsed);
          if (snapshot != null) {
            await _db.saveSnapshot(
              userId: account.id,
              tasteProfile: snapshot.tasteProfile,
              playlists: snapshot.playlists,
              tracks: snapshot.tracks,
            );
            return snapshot;
          }
        }
      } catch (_) {}
    }

    return _db.loadSnapshot(account.id);
  }

  Future<UserAccount> _remoteAuth(String url, Map<String, dynamic> body) async {
    final res = await _client
        .post(
          Uri.parse(url),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 10));
    final decoded = jsonDecode(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300 && decoded is Map<String, dynamic>) {
      final userMap = decoded['user'] as Map<String, dynamic>? ?? const {};
      return UserAccount(
        id: userMap['id']?.toString() ?? '',
        email: userMap['email']?.toString() ?? body['email'].toString(),
        displayName: userMap['displayName']?.toString() ?? 'Listener',
        createdAtMs: (userMap['createdAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
        remoteToken: decoded['token']?.toString(),
      );
    }
    final msg = decoded is Map<String, dynamic>
        ? ((decoded['error'] as Map?)?['message']?.toString() ?? 'Authentication failed')
        : 'Authentication failed';
    throw AccountAuthException(msg);
  }

  static Map<String, dynamic> _trackToCloudJson(Track t) => {
        'id': t.id,
        'title': t.title,
        'artist': t.artist,
        'album': t.album,
        'artworkUrl': t.artworkUrl,
        'audioUrl': t.audioUrl,
        if (t.youtubeVideoId != null) 'youtubeVideoId': t.youtubeVideoId,
        'streamType': t.streamType.name,
        'durationSec': t.durationSec,
        'genres': t.genres,
        'moods': t.moods,
        if (t.releaseYear != null) 'releaseYear': t.releaseYear,
        'source': t.source.name,
        if (t.externalUrl != null) 'externalUrl': t.externalUrl,
        if (t.popularity != null) 'popularity': t.popularity,
      };

  static AccountSnapshot? _decodeRemoteLibrary(Map<String, dynamic> payload) {
    final rawSnap = payload['snapshot'] as Map<String, dynamic>?;
    final rawPlaylists = payload['playlists'] as List<dynamic>? ?? const [];
    final tracks = <Track>[];
    final seenTrackIds = <String>{};

    void addTrack(Track t) {
      if (t.id.isNotEmpty && seenTrackIds.add(t.id)) {
        tracks.add(t);
      }
    }

    final likedIds = <String>[];
    final rawLiked = rawSnap?['likedTracks'] as List<dynamic>? ?? const [];
    for (final entry in rawLiked.whereType<Map>()) {
      final t = Track.fromJson(Map<String, dynamic>.from(entry));
      if (t.id.isNotEmpty) {
        likedIds.add(t.id);
        addTrack(t);
      }
    }

    final customPlaylists = <Playlist>[];
    for (final entry in rawPlaylists.whereType<Map>()) {
      final m = Map<String, dynamic>.from(entry);
      final rawTracks = m['tracks'] as List<dynamic>? ?? const [];
      final plTrackIds = <String>[];
      for (final te in rawTracks.whereType<Map>()) {
        final t = Track.fromJson(Map<String, dynamic>.from(te));
        if (t.id.isNotEmpty) {
          plTrackIds.add(t.id);
          addTrack(t);
        }
      }
      customPlaylists.add(
        Playlist(
          id: m['id']?.toString() ?? 'pl-${DateTime.now().millisecondsSinceEpoch}',
          name: m['name']?.toString() ?? 'Playlist',
          description: m['description']?.toString() ?? '',
          coverUrl: m['coverUrl']?.toString() ?? '',
          trackIds: plTrackIds,
          createdAt: (m['createdAt'] as num?)?.toInt() ?? 0,
          isSystem: m['isSystem'] as bool? ?? false,
        ),
      );
    }

    final likedPlaylist = Playlist(
      id: 'pl-liked',
      name: 'Liked Songs',
      description: 'Tracks you hearted',
      coverUrl: tracks.firstOrNull?.artworkUrl ?? '',
      trackIds: likedIds,
      createdAt: 0,
      isSystem: true,
    );

    final taste = TasteProfile(
      genreWeights: ((rawSnap?['genreWeights'] as Map?) ?? const {})
          .map((k, v) => MapEntry(k.toString(), (v as num?)?.toDouble() ?? 1.0)),
      artistWeights: ((rawSnap?['artistWeights'] as Map?) ?? const {})
          .map((k, v) => MapEntry(k.toString(), (v as num?)?.toDouble() ?? 1.0)),
      moodWeights: ((rawSnap?['moodWeights'] as Map?) ?? const {})
          .map((k, v) => MapEntry(k.toString(), (v as num?)?.toDouble() ?? 1.0)),
      likedTrackIds: likedIds,
      dislikedTrackIds: ((rawSnap?['dislikedTrackIds'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      recentTrackIds: ((rawSnap?['recentTrackIds'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
      seedArtists: ((rawSnap?['seedArtists'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
    );

    return AccountSnapshot(
      tasteProfile: taste,
      playlists: [
        likedPlaylist,
        ...customPlaylists.where((p) => p.id != 'pl-liked'),
      ],
      tracks: tracks.isNotEmpty ? tracks : defaultPlaylists.expand((_) => const <Track>[]).toList(),
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<Map<String, dynamic>> exportAccountVaultMap() => _db.exportVaultMap();

  Future<String> exportAccountVaultJson() async {
    final map = await _db.exportVaultMap();
    return jsonEncode(map);
  }

  Future<int> importAccountVaultJson(String rawJson) async {
    final dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      throw const AccountAuthException('Invalid JSON recovery file.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const AccountAuthException('Invalid recovery file format.');
    }
    return _db.importVaultMap(decoded);
  }
}
