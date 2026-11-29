import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:rivibe/app.dart';
import 'package:rivibe/models/music_models.dart';
import 'package:rivibe/services/storage_service.dart';
import 'package:rivibe/state/app_providers.dart';
import 'package:rivibe/state/player_provider.dart';
import 'package:rivibe/widgets/player_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel kNativeMusicChannel = MethodChannel('com.rivibe.app/native_music');
const EventChannel kNativeMusicEventChannel = EventChannel('com.rivibe.app/native_music_events');
const MethodChannel kPathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
const MethodChannel kUrlLauncherChannel = MethodChannel('plugins.flutter.io/url_launcher');

List<Map<String, dynamic>> defaultE2eNativeTracks() => [
      {
        'id': 'yt-vid-1',
        'youtubeVideoId': 'vid-1',
        'title': 'Kesariya',
        'artist': 'Arijit Singh',
        'album': 'Brahmastra',
        'artworkUrl': '',
        'durationSec': 268,
        'genres': ['Bollywood', 'Romance'],
        'moods': ['chill', 'for-you'],
        'explicit': false,
      },
      {
        'id': 'yt-vid-2',
        'youtubeVideoId': 'vid-2',
        'title': 'Rakhlo Tum Chupaake',
        'artist': 'Arpit Bala, Adil',
        'album': 'Keychain Laalu',
        'artworkUrl': '',
        'durationSec': 205,
        'genres': ['Indie'],
        'moods': ['chill', 'indie'],
        'explicit': false,
      },
      {
        'id': 'yt-vid-3',
        'youtubeVideoId': 'vid-3',
        'title': '11K',
        'artist': 'Seedhe Maut',
        'album': 'Lunch Break',
        'artworkUrl': '',
        'durationSec': 174,
        'genres': ['Indian Hip-Hop', 'Hip-Hop'],
        'moods': ['workout'],
        'explicit': true,
      },
      {
        'id': 'yt-vid-4',
        'youtubeVideoId': 'vid-4',
        'title': 'Softly',
        'artist': 'Karan Aujla',
        'album': 'Making Memories',
        'artworkUrl': '',
        'durationSec': 155,
        'genres': ['Punjabi', 'Pop'],
        'moods': ['workout', 'for-you'],
        'explicit': false,
      },
      {
        'id': 'yt-vid-5',
        'youtubeVideoId': 'vid-5',
        'title': 'Shaayar',
        'artist': 'Bharat Chauhan, Seedhe Maut',
        'album': 'Single',
        'artworkUrl': '',
        'durationSec': 275,
        'genres': ['Indie', 'Lo-Fi'],
        'moods': ['late-night', 'focus'],
        'explicit': false,
      },
      {
        'id': 'yt-vid-6',
        'youtubeVideoId': 'vid-6',
        'title': 'So What',
        'artist': 'Miles Davis',
        'album': 'Kind of Blue',
        'artworkUrl': '',
        'durationSec': 562,
        'genres': ['Jazz'],
        'moods': ['jazz', 'focus'],
        'explicit': false,
      },
      {
        'id': 'yt-vid-7',
        'youtubeVideoId': 'vid-7',
        'title': 'Midnight Explicit Cut',
        'artist': 'Karan Aujla',
        'album': 'Explicit Tape',
        'artworkUrl': '',
        'durationSec': 190,
        'genres': ['Hip-Hop'],
        'moods': ['late-night'],
        'explicit': true,
      },
      {
        'id': 'yt-vid-8',
        'youtubeVideoId': 'vid-8',
        'title': 'Short Interlude',
        'artist': 'Soo Jin',
        'album': 'Moments',
        'artworkUrl': '',
        'durationSec': 8,
        'genres': ['Lo-Fi'],
        'moods': ['chill'],
        'explicit': false,
      },
      {
        'id': 'yt-vid-9',
        'youtubeVideoId': 'vid-9',
        'title': 'Tum Hi Ho',
        'artist': 'Arijit Singh',
        'album': 'Aashiqui 2',
        'artworkUrl': '',
        'durationSec': 262,
        'genres': ['Bollywood', 'Romance'],
        'moods': ['chill', 'for-you'],
        'explicit': false,
      },
      {
        'id': 'yt-vid-10',
        'youtubeVideoId': 'vid-10',
        'title': 'Nadaan Parinde',
        'artist': 'A.R. Rahman',
        'album': 'Rockstar',
        'artworkUrl': '',
        'durationSec': 385,
        'genres': ['Rock', 'Bollywood'],
        'moods': ['indie', 'for-you'],
        'explicit': false,
      },
      {
        'id': 'yt-vid-11',
        'youtubeVideoId': 'vid-11',
        'title': 'Pehla Nasha',
        'artist': 'Udit Narayan',
        'album': 'Jo Jeeta Wohi Sikandar',
        'artworkUrl': '',
        'durationSec': 290,
        'genres': ['90s', 'Romance'],
        'moods': ['chill'],
        'explicit': false,
      },
      {
        'id': 'yt-vid-12',
        'youtubeVideoId': 'vid-12',
        'title': 'Lofi Rain',
        'artist': 'Soo Jin',
        'album': 'Night Study',
        'artworkUrl': '',
        'durationSec': 184,
        'genres': ['Lo-Fi', 'Focus'],
        'moods': ['focus', 'chill'],
        'explicit': false,
      },
    ];

List<Map<String, dynamic>> defaultE2eExploreCategories() => [
      {
        'id': 'cat-hindi',
        'title': 'Hindi',
        'browseId': 'FEmusic_moods_and_genres_category_hindi',
        'params': 'hindi_p',
        'colorHex': '#E11D48',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-1/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-punjabi',
        'title': 'Punjabi',
        'browseId': 'FEmusic_moods_and_genres_category_punjabi',
        'params': 'punjabi_p',
        'colorHex': '#D97706',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-4/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-ihh',
        'title': 'Indian Hip-Hop',
        'browseId': 'FEmusic_moods_and_genres_category_ihh',
        'params': 'ihh_p',
        'colorHex': '#7C3AED',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-3/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-charts',
        'title': 'Charts',
        'browseId': 'FEmusic_moods_and_genres_category_charts',
        'params': 'charts_p',
        'colorHex': '#0284C7',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-9/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-chill',
        'title': 'Chill',
        'browseId': 'FEmusic_moods_and_genres_category_chill',
        'params': 'chill_p',
        'colorHex': '#0D9488',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-2/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-workout',
        'title': 'Workout',
        'browseId': 'FEmusic_moods_and_genres_category_workout',
        'params': 'workout_p',
        'colorHex': '#DC2626',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-3/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-focus',
        'title': 'Focus',
        'browseId': 'FEmusic_moods_and_genres_category_focus',
        'params': 'focus_p',
        'colorHex': '#2563EB',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-12/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-love',
        'title': 'Love',
        'browseId': 'FEmusic_moods_and_genres_category_love',
        'params': 'love_p',
        'colorHex': '#DB2777',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-9/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-sleep',
        'title': 'Sleep',
        'browseId': 'FEmusic_moods_and_genres_category_sleep',
        'params': 'sleep_p',
        'colorHex': '#4F46E5',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-8/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-party',
        'title': 'Party',
        'browseId': 'FEmusic_moods_and_genres_category_party',
        'params': 'party_p',
        'colorHex': '#EA580C',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-4/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-90s',
        'title': '90s',
        'browseId': 'FEmusic_moods_and_genres_category_90s',
        'params': '90s_p',
        'colorHex': '#65A30D',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-11/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-rock',
        'title': 'Rock',
        'browseId': 'FEmusic_moods_and_genres_category_rock',
        'params': 'rock_p',
        'colorHex': '#B91C1C',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-10/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-lofi',
        'title': 'Lo-Fi',
        'browseId': 'FEmusic_moods_and_genres_category_lofi',
        'params': 'lofi_p',
        'colorHex': '#0891B2',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-12/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
      {
        'id': 'cat-indie',
        'title': 'Indie',
        'browseId': 'FEmusic_moods_and_genres_category_indie',
        'params': 'indie_p',
        'colorHex': '#9333EA',
        'artworkUrl': 'https://i.ytimg.com/vi/vid-2/hqdefault.jpg',
        'sectionTitle': 'Moods & Genres',
      },
    ];

List<Map<String, dynamic>> defaultE2eHomeShelves() => [
      {
        'id': 'shelf-similar-arijit',
        'type': 'similar_artist',
        'title': 'Similar to Arijit Singh',
        'kicker': 'SIMILAR TO',
        'artistName': 'Arijit Singh',
        'artistAvatarUrl': 'https://i.ytimg.com/vi/vid-1/hqdefault.jpg',
        'items': [
          {
            'id': 'mix-arijit-1',
            'title': 'Arijit & Pritam Radio',
            'subtitle': 'YouTube Music',
            'playlistId': 'RDCLAK5uy_arijit_1',
            'browseId': 'VLRDCLAK5uy_arijit_1',
            'artworkUrl': 'https://i.ytimg.com/vi/vid-1/hqdefault.jpg',
          },
          {
            'id': 'mix-arijit-2',
            'title': 'Soulful Bollywood Ballads',
            'subtitle': 'YouTube Music',
            'playlistId': 'RDCLAK5uy_arijit_2',
            'browseId': 'VLRDCLAK5uy_arijit_2',
            'artworkUrl': 'https://i.ytimg.com/vi/vid-9/hqdefault.jpg',
          },
        ],
      },
      {
        'id': 'shelf-community-playlists',
        'type': 'community_playlists',
        'title': 'Trending community playlists',
        'kicker': '',
        'artistName': '',
        'artistAvatarUrl': '',
        'items': [
          {
            'id': 'comm-pl-1',
            'title': 'Late Night Indie & Hindi',
            'subtitle': '572K views',
            'viewCountText': '572K views',
            'playlistId': 'PL_comm_1',
            'browseId': 'VLPL_comm_1',
            'artworkUrl': 'https://i.ytimg.com/vi/vid-2/hqdefault.jpg',
            'artworkUrls': [
              'https://i.ytimg.com/vi/vid-1/hqdefault.jpg',
              'https://i.ytimg.com/vi/vid-2/hqdefault.jpg',
              'https://i.ytimg.com/vi/vid-5/hqdefault.jpg',
              'https://i.ytimg.com/vi/vid-9/hqdefault.jpg',
            ],
          },
          {
            'id': 'comm-pl-2',
            'title': 'Desi Hip-Hop Essentials',
            'subtitle': '5.4M views',
            'viewCountText': '5.4M views',
            'playlistId': 'PL_comm_2',
            'browseId': 'VLPL_comm_2',
            'artworkUrl': 'https://i.ytimg.com/vi/vid-3/hqdefault.jpg',
            'artworkUrls': [
              'https://i.ytimg.com/vi/vid-3/hqdefault.jpg',
              'https://i.ytimg.com/vi/vid-4/hqdefault.jpg',
            ],
          },
        ],
      },
      {
        'id': 'shelf-editorial-romance',
        'type': 'editorial',
        'title': 'Romance Right Now',
        'kicker': 'BACKGROUND SCORE TO YOUR LOVE STORY',
        'artistName': '',
        'artistAvatarUrl': '',
        'items': [
          {
            'id': 'ed-rom-1',
            'title': 'Bollywood Acoustic Love',
            'subtitle': 'Arijit Singh, Pritam',
            'playlistId': 'PL_ed_rom_1',
            'browseId': 'VLPL_ed_rom_1',
            'artworkUrl': 'https://i.ytimg.com/vi/vid-9/hqdefault.jpg',
          },
        ],
      },
      {
        'id': 'shelf-editorial-90s',
        'type': 'editorial',
        'title': '90s Throwback Fun',
        'kicker': 'RELIVE THE MAGIC OF THE 90S',
        'artistName': '',
        'artistAvatarUrl': '',
        'items': [
          {
            'id': 'ed-90s-1',
            'title': '90s Golden Classics',
            'subtitle': 'Udit Narayan, Alka Yagnik',
            'playlistId': 'PL_ed_90s_1',
            'browseId': 'VLPL_ed_90s_1',
            'artworkUrl': 'https://i.ytimg.com/vi/vid-11/hqdefault.jpg',
          },
        ],
      },
      {
        'id': 'shelf-new-releases',
        'type': 'new_releases',
        'title': 'New releases',
        'kicker': '',
        'artistName': '',
        'artistAvatarUrl': '',
        'items': [
          {
            'id': 'nr-1',
            'title': 'Making Memories (Deluxe)',
            'subtitle': 'Karan Aujla',
            'playlistId': 'OLAK5uy_nr_1',
            'browseId': 'MPREb_nr_1',
            'artworkUrl': 'https://i.ytimg.com/vi/vid-4/hqdefault.jpg',
          },
        ],
      },
    ];

class MockNativeMusicBridge {
  MockNativeMusicBridge({
    List<Map<String, dynamic>>? catalogTracks,
    List<Map<String, dynamic>>? exploreCategories,
    List<Map<String, dynamic>>? homeShelves,
    Map<String, Map<String, dynamic>>? browseCategoryResponses,
    Map<String, List<Map<String, dynamic>>>? playlistTracksById,
    this.openEqualizerResult = true,
    this.throwOnOpenEqualizer = false,
    this.throwOnClearStreamCache = false,
    this.exportBackupResult = true,
    this.importBackupPayload,
    this.throwOnExploreCategories = false,
    this.throwOnBrowseCategory = false,
    this.throwOnHomeShelves = false,
    this.throwOnPlaylistTracks = false,
    this.returnEmptyExplore = false,
    this.returnEmptyHomeShelves = false,
    this.playTrackReturnsPlaying = true,
  })  : catalogTracks = catalogTracks ?? defaultE2eNativeTracks(),
        exploreCategories = exploreCategories ?? defaultE2eExploreCategories(),
        homeShelves = homeShelves ?? defaultE2eHomeShelves(),
        browseCategoryResponses = browseCategoryResponses ?? {},
        playlistTracksById = playlistTracksById ?? {};

  final List<Map<String, dynamic>> catalogTracks;
  List<Map<String, dynamic>> exploreCategories;
  List<Map<String, dynamic>> homeShelves;
  final Map<String, Map<String, dynamic>> browseCategoryResponses;
  final Map<String, List<Map<String, dynamic>>> playlistTracksById;

  bool openEqualizerResult;
  bool throwOnOpenEqualizer;
  bool throwOnClearStreamCache;
  bool exportBackupResult;
  String? importBackupPayload;
  bool throwOnImportBackup = false;
  bool throwOnExportBackup = false;
  bool throwOnExploreCategories;
  bool throwOnBrowseCategory;
  bool throwOnHomeShelves;
  bool throwOnPlaylistTracks;
  bool returnEmptyExplore;
  bool returnEmptyHomeShelves;
  bool playTrackReturnsPlaying;
  Duration browseDelay = Duration.zero;

  final List<MethodCall> calls = [];
  final List<String> launchedUrls = [];
  String? lastExportedBackupJson;
  String? lastExportedFileName;
  MockStreamHandlerEventSink? _eventSink;
  bool _installed = false;

  void install() {
    if (_installed) return;
    _installed = true;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(kNativeMusicChannel, _handleNativeCall);
    messenger.setMockStreamHandler(
      kNativeMusicEventChannel,
      MockStreamHandler.inline(
        onListen: (_, events) {
          _eventSink = events;
        },
        onCancel: (_) {
          _eventSink = null;
        },
      ),
    );
    // Leave plugins.flutter.io/path_provider unmocked to match test/widget_test.dart
    // (google_fonts & flutter_cache_manager handle MissingPluginException cleanly).
    messenger.setMockMethodCallHandler(kUrlLauncherChannel, (call) async {
      if (call.method == 'launch' || call.method == 'launchUrl') {
        final args = call.arguments;
        if (args is Map && args['url'] != null) {
          launchedUrls.add(args['url'].toString());
        }
        return true;
      }
      if (call.method == 'canLaunch') {
        return true;
      }
      return null;
    });
  }

  void dispose() {
    if (!_installed) return;
    _installed = false;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(kNativeMusicChannel, null);
    messenger.setMockStreamHandler(kNativeMusicEventChannel, null);
    messenger.setMockMethodCallHandler(kPathProviderChannel, null);
    messenger.setMockMethodCallHandler(kUrlLauncherChannel, null);
    _eventSink = null;
  }

  List<MethodCall> callsFor(String method) =>
      calls.where((c) => c.method == method).toList(growable: false);

  Map<String, dynamic>? lastArgs(String method) {
    final matches = callsFor(method);
    if (matches.isEmpty) return null;
    final raw = matches.last.arguments;
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    return null;
  }

  void clearCalls() => calls.clear();

  void emitPlaybackState({
    required String trackId,
    required bool isPlaying,
    required double currentTime,
    required double duration,
    bool isBuffering = false,
  }) {
    _eventSink?.success({
      'type': 'playbackState',
      'trackId': trackId,
      'isPlaying': isPlaying,
      'currentTime': currentTime,
      'duration': duration,
      'isBuffering': isBuffering,
    });
  }

  void emitTrackAutoAdvanced({
    required String trackId,
    String? previousTrackId,
  }) {
    _eventSink?.success({
      'type': 'trackAutoAdvanced',
      'trackId': trackId,
      'previousTrackId': ?previousTrackId,
    });
  }

  void emitPlaybackEnded(String trackId) {
    _eventSink?.success({
      'type': 'playbackEnded',
      'trackId': trackId,
    });
  }

  void emitPlaybackError({
    required String trackId,
    required String message,
    String? code,
  }) {
    _eventSink?.success({
      'type': 'playbackError',
      'trackId': trackId,
      'message': message,
      'code': ?code,
    });
  }

  void emitMediaNext() {
    _eventSink?.success({'type': 'mediaNext'});
  }

  void emitMediaPrevious() {
    _eventSink?.success({'type': 'mediaPrevious'});
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    calls.add(call);
    final args = call.arguments is Map ? call.arguments as Map<dynamic, dynamic> : const {};

    switch (call.method) {
      case 'getRecommendations':
        final mood = (args['mood'] ?? 'all').toString();
        final limit = (args['limit'] as num?)?.toInt() ?? 45;
        final filtered = mood == 'all' || mood == 'for-you'
            ? catalogTracks
            : catalogTracks.where((t) {
                final moods = (t['moods'] as List<dynamic>? ?? const []).map((e) => e.toString());
                return moods.contains(mood);
              }).toList();
        final result = (filtered.isNotEmpty ? filtered : catalogTracks).take(limit).toList();
        return {'tracks': result};

      case 'searchCatalog':
        final query = (args['query'] ?? '').toString().trim().toLowerCase();
        final limit = (args['limit'] as num?)?.toInt() ?? 14;
        if (query.isEmpty) return {'tracks': const []};
        final matches = catalogTracks.where((t) {
          final hay = '${t['title']} ${t['artist']} ${t['album']} ${(t['genres'] as List).join(' ')}'
              .toLowerCase();
          return hay.contains(query);
        }).toList();
        final result = (matches.isNotEmpty ? matches : catalogTracks).take(limit).toList();
        return {'tracks': result};

      case 'playTrack':
        final trackId = (args['trackId'] ?? '').toString();
        final matched = catalogTracks.cast<Map<String, dynamic>?>().firstWhere(
              (t) => t?['id'] == trackId || 'yt-${t?['youtubeVideoId']}' == trackId,
              orElse: () => null,
            );
        final dur = ((matched?['durationSec'] as num?)?.toDouble()) ?? 200.0;
        return {
          'trackId': trackId,
          'isPlaying': playTrackReturnsPlaying,
          'currentTime': 0.0,
          'duration': dur,
          'isBuffering': false,
        };

      case 'setUpcomingQueue':
      case 'setRepeatMode':
      case 'pause':
      case 'resume':
      case 'seekTo':
      case 'setVolume':
      case 'stop':
      case 'minimizeApp':
      case 'configureAudioEngine':
        return null;

      case 'getPlaybackState':
        return null;

      case 'openSystemEqualizer':
        if (throwOnOpenEqualizer) {
          throw PlatformException(code: 'EQ_UNAVAILABLE', message: 'Equalizer not found');
        }
        return openEqualizerResult;

      case 'clearStreamCache':
        if (throwOnClearStreamCache) {
          throw PlatformException(code: 'CACHE_ERROR', message: 'Failed to clear cache');
        }
        return null;

      case 'exportBackupFile':
        if (throwOnExportBackup) {
          throw PlatformException(code: 'EXPORT_ERROR', message: 'SAF export failed');
        }
        lastExportedBackupJson = args['jsonPayload']?.toString();
        lastExportedFileName = args['fileName']?.toString();
        return exportBackupResult;

      case 'importBackupFile':
        if (throwOnImportBackup) {
          throw PlatformException(code: 'IMPORT_ERROR', message: 'SAF import failed');
        }
        return importBackupPayload;

      case 'fetchExploreCategories':
        if (throwOnExploreCategories) {
          throw PlatformException(code: 'EXPLORE_ERROR', message: 'Offline explore');
        }
        if (returnEmptyExplore) {
          return {'categories': const <Map<String, dynamic>>[]};
        }
        return {'categories': exploreCategories};

      case 'fetchBrowseCategory':
        if (browseDelay > Duration.zero) {
          await Future<void>.delayed(browseDelay);
        }
        if (throwOnBrowseCategory) {
          throw PlatformException(code: 'BROWSE_ERROR', message: 'Offline browse');
        }
        final browseId = (args['browseId'] ?? '').toString();
        if (browseCategoryResponses.containsKey(browseId)) {
          return browseCategoryResponses[browseId];
        }
        final cat = exploreCategories.cast<Map<String, dynamic>?>().firstWhere(
              (c) => c?['browseId'] == browseId,
              orElse: () => null,
            );
        final catTitle = (cat?['title'] ?? 'Mood Mix').toString();
        return {
          'title': catTitle,
          'tracks': catalogTracks.take(6).toList(),
          'playlists': [
            {
              'id': 'cat-pl-$browseId',
              'title': '$catTitle Essentials',
              'subtitle': 'Curated Mix',
              'playlistId': 'PL_cat_$browseId',
              'browseId': 'VLPL_cat_$browseId',
              'artworkUrl': cat?['artworkUrl'] ?? 'https://i.ytimg.com/vi/vid-1/hqdefault.jpg',
            },
          ],
        };

      case 'fetchHomeShelves':
        if (throwOnHomeShelves) {
          throw PlatformException(code: 'HOME_SHELVES_ERROR', message: 'Offline shelves');
        }
        if (returnEmptyHomeShelves) {
          return {'shelves': const <Map<String, dynamic>>[]};
        }
        return {'shelves': homeShelves};

      case 'fetchPlaylistTracks':
        if (throwOnPlaylistTracks) {
          throw PlatformException(code: 'PLAYLIST_ERROR', message: 'Playlist fetch failed');
        }
        final pid = (args['playlistId'] ?? '').toString();
        final bid = (args['browseId'] ?? '').toString();
        if (playlistTracksById.containsKey(pid)) {
          return {'tracks': playlistTracksById[pid]};
        }
        if (playlistTracksById.containsKey(bid)) {
          return {'tracks': playlistTracksById[bid]};
        }
        return {'tracks': catalogTracks.take(5).toList()};

      default:
        return null;
    }
  }
}

class E2eAppHandle {
  E2eAppHandle({
    required this.container,
    required this.bridge,
    required this.prefs,
  });

  final ProviderContainer container;
  final MockNativeMusicBridge bridge;
  final SharedPreferences prefs;
}

Future<E2eAppHandle> pumpRiVibeE2eApp(
  WidgetTester tester, {
  Map<String, Object>? initialPrefs,
  SharedPreferences? existingPrefs,
  MockNativeMusicBridge? bridge,
  Size viewportSize = const Size(412, 915),
  double devicePixelRatio = 1.0,
  FakeViewPadding viewPadding = const FakeViewPadding(top: 37, bottom: 24),
  bool seedQueue = true,
  List<Track>? customSeedTracks,
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;

  tester.view.physicalSize = Size(
    viewportSize.width * devicePixelRatio,
    viewportSize.height * devicePixelRatio,
  );
  tester.view.devicePixelRatio = devicePixelRatio;
  tester.view.padding = viewPadding;
  tester.view.viewPadding = viewPadding;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.view.resetViewPadding);

  final activeBridge = bridge ?? MockNativeMusicBridge();
  activeBridge.install();
  addTearDown(activeBridge.dispose);

  late final SharedPreferences prefs;
  if (existingPrefs != null) {
    prefs = existingPrefs;
  } else {
    // Harness runs outside test/ so analyzer flags @visibleForTesting on SharedPreferences.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues(initialPrefs ?? <String, Object>{});
    prefs = await SharedPreferences.getInstance();
  }

  final storage = StorageService(prefs);
  if (seedQueue && storage.loadSavedQueue() == null) {
    final queueTracks = customSeedTracks ??
        activeBridge.catalogTracks
            .take(4)
            .map(
              (m) => Track(
                id: (m['id'] ?? '').toString(),
                title: (m['title'] ?? '').toString(),
                artist: (m['artist'] ?? '').toString(),
                album: (m['album'] ?? '').toString(),
                artworkUrl: (m['artworkUrl'] ?? '').toString(),
                youtubeVideoId: (m['youtubeVideoId'] ?? '').toString(),
                streamType: StreamType.youtube,
                durationSec: (m['durationSec'] as num?)?.toInt() ?? 200,
                genres: (m['genres'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
                moods: (m['moods'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
                source: MusicProviderId.youtube,
                explicit: m['explicit'] == true,
              ),
            )
            .toList();
    if (queueTracks.isNotEmpty) {
      await storage.saveQueueState(queueTracks, 0);
    }
  }

  if (tester.allWidgets.isNotEmpty) {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  }

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        storageServiceProvider.overrideWithValue(storage),
      ],
      child: const RiVibeApp(),
    ),
  );
  await pumpFrames(tester, count: 8, step: const Duration(milliseconds: 60));

  final element = tester.element(find.byType(RiVibeApp));
  final container = ProviderScope.containerOf(element);

  addTearDown(() async {
    try {
      container.read(playerProvider.notifier).setSleepTimer(SleepTimerMode.off);
      container.read(playerProvider.notifier).clearToast();
    } catch (_) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  return E2eAppHandle(container: container, bridge: activeBridge, prefs: prefs);
}

Future<void> pumpFrames(
  WidgetTester tester, {
  int count = 6,
  Duration step = const Duration(milliseconds: 60),
}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(step);
  }
}

Future<void> tapBottomTab(WidgetTester tester, String tabLabel) async {
  final finder = find.text(tabLabel);
  expect(finder, findsWidgets, reason: 'Bottom nav tab "$tabLabel" should exist');
  await tester.tap(finder.last);
  await pumpFrames(tester, count: 6, step: const Duration(milliseconds: 50));
}

Future<void> triggerHardwareBack(WidgetTester tester) async {
  final data = const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute'));
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    data,
    (_) {},
  );
  await pumpFrames(tester, count: 6, step: const Duration(milliseconds: 60));
}

Finder findTextContaining(String substring, {bool caseSensitive = false}) {
  return find.byWidgetPredicate((widget) {
    if (widget is Text) {
      final data = widget.data ?? widget.textSpan?.toPlainText() ?? '';
      return caseSensitive
          ? data.contains(substring)
          : data.toLowerCase().contains(substring.toLowerCase());
    }
    return false;
  });
}

Finder findVerticalScrollable() {
  return find.byWidgetPredicate(
    (widget) => widget is Scrollable && widget.axisDirection == AxisDirection.down,
  );
}

double _logicalViewportHeight(WidgetTester tester) {
  return tester.view.physicalSize.height / tester.view.devicePixelRatio;
}

bool _isInSafeCenterZone(WidgetTester tester, Finder target, {double bottomMargin = 145.0}) {
  if (target.evaluate().isEmpty) return false;
  final hit = target.hitTestable();
  if (hit.evaluate().isEmpty) return false;
  final rect = tester.getRect(hit.first);
  final maxBottom = _logicalViewportHeight(tester) - bottomMargin;
  return rect.top >= 40.0 && rect.bottom <= maxBottom;
}

Future<bool> scrollUntilVisible(
  WidgetTester tester,
  Finder target, {
  Finder? scrollable,
  double stepDy = -240,
  int maxScrolls = 24,
  double bottomMargin = 145.0,
}) async {
  if (_isInSafeCenterZone(tester, target, bottomMargin: bottomMargin)) {
    return true;
  }
  final scrollFinder = scrollable ?? findVerticalScrollable().first;
  if (scrollFinder.evaluate().isEmpty) {
    return target.evaluate().isNotEmpty && target.hitTestable().evaluate().isNotEmpty;
  }

  for (var i = 0; i < maxScrolls; i++) {
    if (_isInSafeCenterZone(tester, target, bottomMargin: bottomMargin)) {
      return true;
    }
    if (target.evaluate().isNotEmpty) {
      final rect = tester.getRect(target.first);
      final maxBottom = _logicalViewportHeight(tester) - bottomMargin;
      if (rect.top < 40.0) {
        await tester.drag(scrollFinder, const Offset(0, 220));
        await pumpFrames(tester, count: 4, step: const Duration(milliseconds: 40));
        if (_isInSafeCenterZone(tester, target, bottomMargin: bottomMargin)) return true;
        continue;
      }
      if (rect.bottom > maxBottom && target.hitTestable().evaluate().isNotEmpty) {
        await tester.drag(scrollFinder, const Offset(0, -180));
        await pumpFrames(tester, count: 4, step: const Duration(milliseconds: 40));
        if (_isInSafeCenterZone(tester, target, bottomMargin: bottomMargin)) return true;
        continue;
      }
      if (target.hitTestable().evaluate().isNotEmpty) {
        return true;
      }
    }
    await tester.drag(scrollFinder, Offset(0, stepDy));
    await pumpFrames(tester, count: 4, step: const Duration(milliseconds: 40));
    if (_isInSafeCenterZone(tester, target, bottomMargin: bottomMargin)) {
      return true;
    }
  }
  return target.evaluate().isNotEmpty && target.hitTestable().evaluate().isNotEmpty;
}

Future<void> simulatePlayForSeconds(
  WidgetTester tester,
  MockNativeMusicBridge bridge, {
  required String trackId,
  required double seconds,
  double duration = 200.0,
}) async {
  bridge.emitPlaybackState(
    trackId: trackId,
    isPlaying: true,
    currentTime: seconds,
    duration: duration,
  );
  await Future<void>.microtask(() {});
  await pumpFrames(tester, count: 4, step: const Duration(milliseconds: 50));
}

Map<String, dynamic> decodePrefsJson(SharedPreferences prefs, String key) {
  final raw = prefs.getString(key);
  if (raw == null || raw.isEmpty) return const {};
  final decoded = jsonDecode(raw);
  if (decoded is Map<String, dynamic>) return decoded;
  return const {};
}

Future<bool> toggleSettingControl(
  WidgetTester tester,
  String labelFragment, {
  Finder? scrollable,
}) async {
  final labelFinder = findTextContaining(labelFragment);
  final visible = await scrollUntilVisible(tester, labelFinder, scrollable: scrollable);
  if (!visible || labelFinder.evaluate().isEmpty) return false;

  final labelElement = labelFinder.first;
  final ancestorSwitchListTile = find.ancestor(
    of: labelElement,
    matching: find.byType(SwitchListTile),
  );
  if (ancestorSwitchListTile.evaluate().isNotEmpty) {
    await tester.tap(ancestorSwitchListTile.first);
    await pumpFrames(tester, count: 5, step: const Duration(milliseconds: 50));
    return true;
  }

  for (final containerType in [Row, ListTile, InkWell, GestureDetector, Container]) {
    final containerFinder = find.ancestor(
      of: labelElement,
      matching: find.byType(containerType),
    );
    for (final candidate in containerFinder.evaluate()) {
      final singleContainer = find.byWidget(candidate.widget);
      final nestedSwitches = find.descendant(of: singleContainer, matching: find.byType(Switch));
      if (nestedSwitches.evaluate().length == 1) {
        await tester.tap(nestedSwitches.first);
        await pumpFrames(tester, count: 5, step: const Duration(milliseconds: 50));
        return true;
      }
    }
  }

  await tester.tap(labelElement);
  await pumpFrames(tester, count: 5, step: const Duration(milliseconds: 50));
  return true;
}

Future<bool> adjustSettingSlider(
  WidgetTester tester,
  String labelFragment, {
  required double fraction,
  Finder? scrollable,
}) async {
  final labelFinder = findTextContaining(labelFragment);
  final visible = await scrollUntilVisible(tester, labelFinder, scrollable: scrollable, bottomMargin: 195.0);
  if (!visible || labelFinder.evaluate().isEmpty) return false;

  final labelElement = labelFinder.first;
  Finder? targetSlider;
  for (final containerType in [Column, Card, Container]) {
    final containerFinder = find.ancestor(
      of: labelElement,
      matching: find.byType(containerType),
    );
    for (final candidate in containerFinder.evaluate()) {
      final singleContainer = find.byWidget(candidate.widget);
      final nestedSliders = find.descendant(of: singleContainer, matching: find.byType(Slider));
      if (nestedSliders.evaluate().length == 1) {
        targetSlider = nestedSliders.first;
        break;
      }
    }
    if (targetSlider != null) break;
  }

  targetSlider ??= find.byType(Slider).first;
  if (targetSlider.evaluate().isEmpty) return false;

  await scrollUntilVisible(tester, targetSlider, scrollable: scrollable, bottomMargin: 145.0);
  final rect = tester.getRect(targetSlider);
  final clamped = fraction.clamp(0.0, 1.0);
  final tapX = rect.left + 24.0 + (rect.width - 48.0) * clamped;
  await tester.tapAt(Offset(tapX, rect.center.dy));
  await pumpFrames(tester, count: 5, step: const Duration(milliseconds: 50));
  return true;
}

Future<bool> selectSettingOption(
  WidgetTester tester,
  String settingLabel,
  String optionLabel, {
  Finder? scrollable,
}) async {
  final settingFinder = findTextContaining(settingLabel);
  final visible = await scrollUntilVisible(tester, settingFinder, scrollable: scrollable, bottomMargin: 210.0);
  if (!visible || settingFinder.evaluate().isEmpty) return false;

  final directLabels = <String>[
    optionLabel,
    if (optionLabel.toLowerCase() == 'medium') 'Med',
  ];
  for (final candidate in directLabels) {
    final directOption = find.text(candidate);
    if (directOption.evaluate().isNotEmpty) {
      await scrollUntilVisible(tester, directOption.first, scrollable: scrollable, bottomMargin: 145.0);
      if (directOption.hitTestable().evaluate().isNotEmpty) {
        await tester.tap(directOption.first);
        await pumpFrames(tester, count: 5, step: const Duration(milliseconds: 50));
        return true;
      }
    }
  }

  await tester.tap(settingFinder.first);
  await pumpFrames(tester, count: 6, step: const Duration(milliseconds: 50));

  for (final finder in <Finder>[
    find.text(optionLabel),
    findTextContaining('($optionLabel)', caseSensitive: true),
    findTextContaining(optionLabel, caseSensitive: true),
    findTextContaining(optionLabel),
  ]) {
    if (finder.evaluate().isNotEmpty) {
      await tester.ensureVisible(finder.last);
      await pumpFrames(tester, count: 3, step: const Duration(milliseconds: 40));
      await tester.tap(finder.last);
      await pumpFrames(tester, count: 5, step: const Duration(milliseconds: 50));
      return true;
    }
  }
  return false;
}

Future<void> openLibrarySubTab(WidgetTester tester, String label) async {
  await tapBottomTab(tester, 'Library');
  final tabFinder = findTextContaining(label);
  expect(tabFinder, findsWidgets, reason: 'Library sub-tab "$label" must exist');
  await tester.ensureVisible(tabFinder.first);
  await pumpFrames(tester, count: 2, step: const Duration(milliseconds: 30));
  await tester.tap(tabFinder.first);
  await pumpFrames(tester, count: 6, step: const Duration(milliseconds: 50));
}

Future<void> openNowPlayingFromPlayerBar(WidgetTester tester) async {
  final barTexts = find.descendant(
    of: find.byType(PlayerBar),
    matching: find.byType(Text),
  );
  if (barTexts.evaluate().isNotEmpty) {
    await tester.tap(barTexts.first);
    await pumpFrames(tester, count: 8, step: const Duration(milliseconds: 60));
    return;
  }
  final barFinder = find.byTooltip('Next track');
  expect(barFinder, findsOneWidget);
  final nextRect = tester.getRect(barFinder);
  await tester.tapAt(Offset(nextRect.left - 140, nextRect.center.dy));
  await pumpFrames(tester, count: 8, step: const Duration(milliseconds: 60));
}

Set<String> findPersistedSettingsKeys(SharedPreferences prefs) {
  const knownExisting = {
    'rivibe_taste_profile_v1',
    'rivibe_api_vault_v1',
    'rivibe_playlists_v1',
    'rivibe_saved_tracks_v1',
    'rivibe_queue_v1',
    'rivibe_recent_searches_v1',
  };
  return prefs.getKeys().where((k) => !knownExisting.contains(k)).toSet();
}
