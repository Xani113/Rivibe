import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rivibe/services/lyrics_cache.dart';
import 'package:rivibe/services/music_apis.dart';
import 'package:rivibe/services/native_audio_bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLyricsBridge implements NativeAudioBridge {
  _FakeLyricsBridge({this.native = true, this.ytLyrics});

  final bool native;
  final Map<String, dynamic>? ytLyrics;
  int ytLyricsCalls = 0;

  @override
  bool get isNativeAvailable => native;

  @override
  Future<Map<String, dynamic>?> fetchYoutubeMusicLyrics(String videoId) async {
    ytLyricsCalls++;
    return ytLyrics;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LyricsCache.instance.clear();
  });

  test('fetchLyrics parses enhanced word-synced LRC tags from LRCLIB /api/get and caches result',
      () async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      if (req.url.path == '/api/get') {
        expect(req.url.queryParameters['duration'], '210');
        return http.Response(
          jsonEncode({
            'plainLyrics': 'Hello world',
            'syncedLyrics': '[00:01.00]<00:01.00>Hello <00:01.60>world',
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });
    final api = MusicApiService(_FakeLyricsBridge(native: false), client);

    final first = await api.fetchLyrics('Artist', 'Song', durationSec: 210);
    expect(first.source, 'lrclib');
    expect(first.hasWordSync, isTrue);
    expect(first.syncedLines!.first.words!.map((w) => w.text).toList(), ['Hello', 'world']);
    expect(calls, 1);

    // Second fetch returns straight from persistent LyricsCache with zero HTTP calls.
    final second = await api.fetchLyrics('Artist', 'Song', durationSec: 210);
    expect(second.source, 'lrclib');
    expect(second.hasWordSync, isTrue);
    expect(calls, 1);
  });

  test('fetchLyrics falls back to LRCLIB /api/search when /api/get has no synced lines',
      () async {
    final client = MockClient((req) async {
      if (req.url.path == '/api/get') {
        return http.Response(
          jsonEncode({'plainLyrics': 'Plain only line'}),
          200,
        );
      }
      if (req.url.path == '/api/search') {
        return http.Response(
          jsonEncode([
            {
              'trackName': 'Bairan',
              'artistName': 'Banjaare',
              'duration': 200,
              'syncedLyrics': '[00:02.00]Ho manne sambh sambh rakhe',
            },
          ]),
          200,
        );
      }
      return http.Response('{}', 404);
    });
    final api = MusicApiService(_FakeLyricsBridge(native: false), client);

    final res = await api.fetchLyrics('Banjaare', 'Bairan', durationSec: 202);
    expect(res.source, 'lrclib-search');
    expect(res.syncedLines, isNotNull);
    expect(res.syncedLines!.first.text, 'Ho manne sambh sambh rakhe');
  });

  test('fetchLyrics falls back to YouTube Music lyricsBrowseId when LRCLIB misses',
      () async {
    final client = MockClient((req) async {
      if (req.url.path == '/api/search') return http.Response('[]', 200);
      return http.Response('{}', 404);
    });
    final bridge = _FakeLyricsBridge(
      native: true,
      ytLyrics: {
        'lyrics': 'Line one\nLine two',
        'source': 'ytmusic',
        'syncedLines': [
          {'timeSec': 1.5, 'text': 'Line one'},
          {'timeSec': 4.0, 'text': 'Line two'},
        ],
      },
    );
    final api = MusicApiService(bridge, client);

    final res = await api.fetchLyrics(
      'Indie Artist',
      'Regional Song',
      youtubeVideoId: 'yt-abc123',
    );
    expect(res.source, 'ytmusic');
    expect(res.syncedLines!.length, 2);
    expect(bridge.ytLyricsCalls, 1);
  });

  test('fetchLyrics supports optional word-sync provider and trips circuit breaker after failures',
      () async {
    var wordSyncCalls = 0;
    var ok = true;
    final client = MockClient((req) async {
      if (req.url.host == 'wordsync.example.com') {
        wordSyncCalls++;
        if (!ok) return http.Response('err', 500);
        return http.Response(
          jsonEncode({
            'lyrics': [
              {
                'time': 1000,
                'text': 'Feel the beat',
                'syllabus': [
                  {'text': 'Feel', 'time': 1000, 'duration': 300},
                  {'text': 'the', 'time': 1300, 'duration': 200},
                  {'text': 'beat', 'time': 1500, 'duration': 400},
                ],
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path == '/api/search') return http.Response('[]', 200);
      return http.Response('{}', 404);
    });
    final api = MusicApiService(_FakeLyricsBridge(native: false), client);

    final hit = await api.fetchLyrics(
      'DJ',
      'Track',
      forceRefresh: true,
      wordSyncEndpointOverride: 'https://wordsync.example.com/v2',
    );
    expect(hit.source, 'word-sync');
    expect(hit.hasWordSync, isTrue);
    expect(hit.syncedLines!.first.words!.length, 3);

    // 3 consecutive failures open the word-sync circuit breaker.
    ok = false;
    await api.fetchLyrics('A', '1', forceRefresh: true, wordSyncEndpointOverride: 'https://wordsync.example.com/v2');
    await api.fetchLyrics('A', '2', forceRefresh: true, wordSyncEndpointOverride: 'https://wordsync.example.com/v2');
    await api.fetchLyrics('A', '3', forceRefresh: true, wordSyncEndpointOverride: 'https://wordsync.example.com/v2');
    final beforeOpen = wordSyncCalls;
    await api.fetchLyrics('A', '4', forceRefresh: true, wordSyncEndpointOverride: 'https://wordsync.example.com/v2');
    expect(wordSyncCalls, beforeOpen);
  });
}
