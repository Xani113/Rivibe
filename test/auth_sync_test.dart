import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/services/account_db.dart';
import 'package:rivibe/services/auth_sync_service.dart';

void main() {
  test(
    'cloud login with same email as local account migrates ID without FK error and merges local library',
    () async {
      final db = AccountDb.inMemory();

      // 1. User previously created a local-only account on Android and saved a playlist + like.
      final localUser = await db.signUp(
        displayName: 'Listener',
        email: 'listener@rivibe.example',
        password: 'password123',
        preferredId: 'usr-local-1',
      );
      const localTrack = Track(
        id: 'yt-local-1',
        title: 'Local Fav',
        artist: 'Artist A',
        album: '',
        artworkUrl: 'https://i.ytimg.com/vi/local1/hqdefault.jpg',
        audioUrl: '',
        streamType: StreamType.youtube,
        durationSec: 210,
        genres: ['indie'],
        moods: ['chill'],
        source: MusicProviderId.youtube,
      );
      final localPl = Playlist(
        id: 'pl-local',
        name: 'Phone Classics',
        description: '',
        coverUrl: '',
        trackIds: const ['yt-local-1'],
        createdAt: 1000,
      );
      await db.saveSnapshot(
        userId: localUser.id,
        tasteProfile: const TasteProfile(likedTrackIds: ['yt-local-1']),
        playlists: [
          const Playlist(
            id: 'pl-liked',
            name: 'Liked Songs',
            description: '',
            coverUrl: '',
            trackIds: ['yt-local-1'],
            createdAt: 0,
            isSystem: true,
          ),
          localPl,
        ],
        tracks: const [localTrack],
      );

      // 2. Cloud backend has a different UUID for the same email plus a web track/playlist.
      const cloudId = 'cf077cac-c943-489f-a6b5-117827456226';
      final client = MockClient((req) async {
        if (req.url.path == '/api/auth/login') {
          return http.Response(
            jsonEncode({
              'token': 'jwt-token-123',
              'user': {
                'id': cloudId,
                'email': 'listener@rivibe.example',
                'displayName': 'Listener',
                'createdAt': 2000,
              },
            }),
            200,
          );
        }
        if (req.url.path == '/api/library') {
          return http.Response(
            jsonEncode({
              'snapshot': {
                'likedTracks': [
                  {
                    'id': 'yt-web-1',
                    'title': 'Web Hit',
                    'artist': 'Artist B',
                    'album': '',
                    'artworkUrl': 'https://i.ytimg.com/vi/web1/hqdefault.jpg',
                    'durationSec': 195,
                    'streamType': 'youtube',
                    'source': 'youtube',
                  },
                ],
                'genreWeights': {'pop': 2.0},
                'artistWeights': const {},
                'moodWeights': const {},
                'dislikedTrackIds': const [],
                'recentTrackIds': const ['yt-web-1'],
                'seedArtists': const ['Artist B'],
                'preferredMood': 'chill',
              },
              'playlists': [
                {
                  'id': 'pl-web',
                  'name': 'Web Mix',
                  'description': '',
                  'coverUrl': '',
                  'createdAt': 2500,
                  'tracks': [
                    {
                      'id': 'yt-web-1',
                      'title': 'Web Hit',
                      'artist': 'Artist B',
                      'album': '',
                      'artworkUrl': 'https://i.ytimg.com/vi/web1/hqdefault.jpg',
                      'durationSec': 195,
                      'streamType': 'youtube',
                      'source': 'youtube',
                    },
                  ],
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final sync = AuthSyncService(db, client);
      final loggedIn = await sync.login(
        email: 'listener@rivibe.example',
        password: 'password123',
        backendUrl: 'https://rivibe.example.vercel.app',
      );
      expect(loggedIn.id, cloudId);

      // Loading and saving snapshot under cloudId must succeed and preserve both libraries.
      final snap = await sync.loadSnapshot(
        account: loggedIn,
        backendUrl: 'https://rivibe.example.vercel.app',
      );
      expect(snap, isNotNull);
      expect(snap!.tasteProfile.likedTrackIds, containsAll(['yt-web-1', 'yt-local-1']));
      expect(snap.playlists.map((p) => p.id), containsAll(['pl-liked', 'pl-web', 'pl-local']));
      expect(snap.tracks.map((t) => t.id), containsAll(['yt-web-1', 'yt-local-1']));

      await expectLater(
        sync.saveSnapshot(
          account: loggedIn,
          tasteProfile: snap.tasteProfile,
          playlists: snap.playlists,
          catalogTracks: snap.tracks,
          backendUrl: 'https://rivibe.example.vercel.app',
        ),
        completes,
      );
    },
  );

  test('login falls back to local SQLite account when backend is offline or 503', () async {
    final db = AccountDb.inMemory();
    final localUser = await db.signUp(
      displayName: 'Offline Listener',
      email: 'offline@rivibe.app',
      password: 'password123',
    );
    final failingClient = MockClient((req) async {
      return http.Response('Service Unavailable', 503);
    });

    final sync = AuthSyncService(db, failingClient);
    final loggedIn = await sync.login(
      email: 'offline@rivibe.app',
      password: 'password123',
      backendUrl: 'https://rivibe.example.vercel.app',
    );
    expect(loggedIn.id, localUser.id);
    expect(loggedIn.email, 'offline@rivibe.app');
  });

  test('login checks backend when missing from SQLite, mirrors locally, then works offline',
      () async {
    final db = AccountDb.inMemory();
    var backendAvailable = true;
    final client = MockClient((req) async {
      if (!backendAvailable) {
        return http.Response('Down', 503);
      }
      if (req.url.path == '/api/auth/login') {
        return http.Response(
          jsonEncode({
            'token': 'jwt-cloud-1',
            'user': {
              'id': 'cloud-user-9',
              'email': 'recovered@rivibe.app',
              'displayName': 'Recovered',
              'createdAt': 5000,
            },
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final sync = AuthSyncService(db, client);
    // 1. Missing locally -> recovers from backend & mirrors into SQLite.
    final onlineLogin = await sync.login(
      email: 'recovered@rivibe.app',
      password: 'password123',
      backendUrl: 'https://rivibe.example.vercel.app',
    );
    expect(onlineLogin.id, 'cloud-user-9');

    // 2. Subsequent offline login succeeds from mirrored local SQLite.
    backendAvailable = false;
    final offlineLogin = await sync.login(
      email: 'recovered@rivibe.app',
      password: 'password123',
      backendUrl: 'https://rivibe.example.vercel.app',
    );
    expect(offlineLogin.id, 'cloud-user-9');
  });

  test('login reports clear error when account is missing locally and backend is unreachable',
      () async {
    final db = AccountDb.inMemory();
    final downClient = MockClient((req) async => http.Response('Offline', 503));
    final sync = AuthSyncService(db, downClient);

    await expectLater(
      () => sync.login(
        email: 'missing@rivibe.app',
        password: 'password123',
        backendUrl: 'https://rivibe.example.vercel.app',
      ),
      throwsA(
        isA<AccountAuthException>().having(
          (e) => e.message,
          'message',
          contains('Sync Server could not be reached'),
        ),
      ),
    );
  });

  test('signUp falls back to local SQLite when backend is unreachable', () async {
    final db = AccountDb.inMemory();
    final downClient = MockClient((req) async => http.Response('Offline', 503));
    final sync = AuthSyncService(db, downClient);

    final created = await sync.signUp(
      displayName: 'New User',
      email: 'new@rivibe.app',
      password: 'password123',
      backendUrl: 'https://rivibe.example.vercel.app',
    );
    expect(created.email, 'new@rivibe.app');
    expect(created.remoteToken, isNull);
  });
}
