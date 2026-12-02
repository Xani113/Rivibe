import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../models/music_models.dart';
import '../state/app_providers.dart';
import '../state/library_provider.dart';
import '../state/player_provider.dart';
import 'local_jam_server.dart';

@immutable
class JamContributionEntry {
  const JamContributionEntry({
    required this.id,
    required this.guestName,
    required this.track,
  });

  final String id;
  final String guestName;
  final Track track;
}

@immutable
class JamPollSnapshot {
  const JamPollSnapshot({
    required this.contributions,
  });

  final List<JamContributionEntry> contributions;
}

@immutable
class JamSessionState {
  const JamSessionState({
    this.code,
    this.hostSecret,
    this.shareUrl,
    this.isLocalWifiMode = false,
    this.guestTracksAdded = 0,
    this.recentGuestNotes = const [],
    this.isSyncing = false,
    this.errorMessage,
  });

  final String? code;
  final String? hostSecret;
  final String? shareUrl;
  final bool isLocalWifiMode;
  final int guestTracksAdded;
  final List<String> recentGuestNotes;
  final bool isSyncing;
  final String? errorMessage;

  bool get isActive => code != null && code!.isNotEmpty && (isLocalWifiMode || (hostSecret != null && hostSecret!.isNotEmpty));

  JamSessionState copyWith({
    String? code,
    String? hostSecret,
    String? shareUrl,
    bool? isLocalWifiMode,
    bool clearSession = false,
    int? guestTracksAdded,
    List<String>? recentGuestNotes,
    bool? isSyncing,
    String? errorMessage,
    bool clearError = false,
  }) {
    return JamSessionState(
      code: clearSession ? null : (code ?? this.code),
      hostSecret: clearSession ? null : (hostSecret ?? this.hostSecret),
      shareUrl: clearSession ? null : (shareUrl ?? this.shareUrl),
      isLocalWifiMode: clearSession ? false : (isLocalWifiMode ?? this.isLocalWifiMode),
      guestTracksAdded: clearSession ? 0 : (guestTracksAdded ?? this.guestTracksAdded),
      recentGuestNotes: clearSession ? const [] : (recentGuestNotes ?? this.recentGuestNotes),
      isSyncing: isSyncing ?? this.isSyncing,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class JamService {
  JamService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static String normalizeBaseUrl(String raw) => raw.trim().replaceAll(RegExp(r'/+$'), '');

  static Map<String, dynamic> trackToCloudJson(Track t) {
    final map = <String, dynamic>{
      'id': t.id,
      'title': t.title,
      'artist': t.artist,
      'album': t.album.isNotEmpty ? t.album : 'Single',
      'artworkUrl': t.artworkUrl,
      'audioUrl': t.source == MusicProviderId.local ? null : t.audioUrl,
      'streamType': t.streamType.name,
      'durationSec': t.durationSec < 0 ? 180 : t.durationSec,
      'genres': t.genres.take(10).toList(),
      'moods': t.moods.take(10).toList(),
      'source': t.source.name,
    };
    if ((t.youtubeVideoId ?? '').isNotEmpty) {
      map['youtubeVideoId'] = t.youtubeVideoId;
    }
    if (t.releaseYear != null && t.releaseYear! >= 1900 && t.releaseYear! <= 2100) {
      map['releaseYear'] = t.releaseYear;
    }
    if ((t.externalUrl ?? '').isNotEmpty) {
      map['externalUrl'] = t.externalUrl;
    }
    if (t.popularity != null) {
      map['popularity'] = t.popularity!.clamp(0, 100);
    }
    return map;
  }

  Future<({String code, String hostSecret, String shareUrl})> createSession(
    String backendUrl, {
    required String hostName,
    Track? currentTrack,
    required List<Track> queue,
  }) async {
    final base = normalizeBaseUrl(backendUrl);
    final res = await _client
        .post(
          Uri.parse('$base/api/jam'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'hostName': hostName.trim().isEmpty ? 'RiVibe Host' : hostName.trim(),
            'currentTrack': currentTrack != null ? trackToCloudJson(currentTrack) : null,
            'queue': queue.take(40).map(trackToCloudJson).toList(),
          }),
        )
        .timeout(const Duration(seconds: 10));

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Jam server returned HTTP ${res.statusCode}');
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final code = (decoded['code'] ?? '').toString().trim();
    final secret = (decoded['hostSecret'] ?? '').toString().trim();
    final sharePath = (decoded['sharePath'] ?? '/jam/$code').toString().trim();
    if (code.isEmpty || secret.isEmpty) {
      throw Exception('Invalid Jam creation response');
    }
    return (
      code: code,
      hostSecret: secret,
      shareUrl: '$base$sharePath',
    );
  }

  Future<JamPollSnapshot> pollSession(String backendUrl, String code) async {
    final base = normalizeBaseUrl(backendUrl);
    final res = await _client
        .get(Uri.parse('$base/api/jam/${Uri.encodeComponent(code)}'))
        .timeout(const Duration(seconds: 8));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Jam poll HTTP ${res.statusCode}');
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final session = decoded['session'] as Map<String, dynamic>? ?? const {};
    final rawContribs = session['contributions'] as List<dynamic>? ?? const [];
    final entries = <JamContributionEntry>[];
    for (final item in rawContribs) {
      if (item is! Map<String, dynamic>) continue;
      final id = (item['id'] ?? '').toString();
      final rawTrack = item['track'];
      if (id.isEmpty || rawTrack is! Map<String, dynamic>) continue;
      entries.add(
        JamContributionEntry(
          id: id,
          guestName: (item['guestName'] ?? 'Guest').toString(),
          track: Track.fromJson(rawTrack),
        ),
      );
    }
    return JamPollSnapshot(contributions: entries);
  }

  Future<void> syncHostState(
    String backendUrl, {
    required String code,
    required String hostSecret,
    Track? currentTrack,
    required List<Track> queue,
    List<String> consumedIds = const [],
  }) async {
    final base = normalizeBaseUrl(backendUrl);
    final res = await _client
        .patch(
          Uri.parse('$base/api/jam/${Uri.encodeComponent(code)}'),
          headers: {
            'Content-Type': 'application/json',
            'x-jam-secret': hostSecret,
          },
          body: jsonEncode({
            'hostSecret': hostSecret,
            'currentTrack': currentTrack != null ? trackToCloudJson(currentTrack) : null,
            'queue': queue.take(40).map(trackToCloudJson).toList(),
            'consumedContributionIds': consumedIds,
          }),
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Jam sync HTTP ${res.statusCode}');
    }
  }

  Future<void> endSession(
    String backendUrl, {
    required String code,
    required String hostSecret,
  }) async {
    final base = normalizeBaseUrl(backendUrl);
    await _client
        .delete(
          Uri.parse('$base/api/jam/${Uri.encodeComponent(code)}'),
          headers: {'x-jam-secret': hostSecret},
        )
        .timeout(const Duration(seconds: 6));
  }
}

final jamServiceProvider = Provider<JamService>((ref) => JamService());
final localJamServerProvider = Provider<LocalJamServer>((ref) => LocalJamServer());

class JamNotifier extends Notifier<JamSessionState> {
  Timer? _pollTimer;
  bool _disposed = false;

  @override
  JamSessionState build() {
    _disposed = false;
    final localServer = ref.read(localJamServerProvider);
    ref.onDispose(() {
      _disposed = true;
      _pollTimer?.cancel();
      _pollTimer = null;
      unawaited(localServer.stop());
    });
    return const JamSessionState();
  }

  JamService get _service => ref.read(jamServiceProvider);
  LocalJamServer get _localServer => ref.read(localJamServerProvider);

  Future<bool> startJam({
    String hostName = 'RiVibe Host',
    bool forceLocalWifi = false,
  }) async {
    final backendUrl = ref.read(libraryProvider).apiVault.backendUrl.trim();
    state = state.copyWith(isSyncing: true, clearError: true);

    if (backendUrl.isEmpty || forceLocalWifi) {
      try {
        final started = await _localServer.start(
          api: ref.read(musicApiServiceProvider),
          readSnapshot: () {
            final player = ref.read(playerProvider);
            return (
              hostName: hostName,
              currentTrack: player.currentTrack,
              queue: player.queue,
            );
          },
          onGuestTrack: (guestName, track) {
            if (_disposed || !state.isActive) return;
            ref.read(libraryProvider.notifier).registerTracks([track]);
            ref.read(playerProvider.notifier).addToQueue(track);
            final mergedNotes = ['$guestName: ${track.title}', ...state.recentGuestNotes]
                .take(6)
                .toList();
            state = state.copyWith(
              guestTracksAdded: state.guestTracksAdded + 1,
              recentGuestNotes: mergedNotes,
            );
          },
        );
        if (_disposed) return false;
        _pollTimer?.cancel();
        _pollTimer = null;
        state = state.copyWith(
          code: started.code,
          hostSecret: 'local',
          shareUrl: started.shareUrl,
          isLocalWifiMode: true,
          guestTracksAdded: 0,
          recentGuestNotes: const [],
          isSyncing: false,
          clearError: true,
        );
        return true;
      } catch (e) {
        if (_disposed) return false;
        state = state.copyWith(
          isSyncing: false,
          errorMessage: 'Could not start Wi-Fi Jam server: $e',
        );
        return false;
      }
    }

    try {
      final player = ref.read(playerProvider);
      final created = await _service.createSession(
        backendUrl,
        hostName: hostName,
        currentTrack: player.currentTrack,
        queue: player.queue,
      );
      if (_disposed) return false;
      state = state.copyWith(
        code: created.code,
        hostSecret: created.hostSecret,
        shareUrl: created.shareUrl,
        isLocalWifiMode: false,
        guestTracksAdded: 0,
        recentGuestNotes: const [],
        isSyncing: false,
        clearError: true,
      );
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        unawaited(syncNow());
      });
      return true;
    } catch (e) {
      if (_disposed) return false;
      state = state.copyWith(
        isSyncing: false,
        errorMessage: 'Could not reach cloud server. Tap "Start Jam Room" again or turn on Local Wi-Fi mode.',
      );
      return false;
    }
  }

  Future<void> syncNow() async {
    if (!state.isActive || _disposed || state.isLocalWifiMode) return;
    final backendUrl = ref.read(libraryProvider).apiVault.backendUrl.trim();
    if (backendUrl.isEmpty) return;

    final code = state.code!;
    final secret = state.hostSecret!;
    try {
      final polled = await _service.pollSession(backendUrl, code);
      if (_disposed || !state.isActive) return;

      final playerNotifier = ref.read(playerProvider.notifier);
      final libNotifier = ref.read(libraryProvider.notifier);
      final consumedIds = <String>[];
      final addedNotes = <String>[];

      if (polled.contributions.isNotEmpty) {
        libNotifier.registerTracks(polled.contributions.map((c) => c.track).toList());
        for (final entry in polled.contributions) {
          playerNotifier.addToQueue(entry.track);
          consumedIds.add(entry.id);
          addedNotes.add('${entry.guestName}: ${entry.track.title}');
        }
      }

      final updatedPlayer = ref.read(playerProvider);
      await _service.syncHostState(
        backendUrl,
        code: code,
        hostSecret: secret,
        currentTrack: updatedPlayer.currentTrack,
        queue: updatedPlayer.queue,
        consumedIds: consumedIds,
      );
      if (_disposed) return;

      if (consumedIds.isNotEmpty) {
        final mergedNotes = [...addedNotes, ...state.recentGuestNotes].take(6).toList();
        state = state.copyWith(
          guestTracksAdded: state.guestTracksAdded + consumedIds.length,
          recentGuestNotes: mergedNotes,
          clearError: true,
        );
      }
    } catch (_) {
      // Silent retry on next poll tick so transient mobile signal drops don't kill a Jam.
    }
  }

  Future<void> endJam() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    final wasLocal = state.isLocalWifiMode;
    final backendUrl = ref.read(libraryProvider).apiVault.backendUrl.trim();
    final code = state.code;
    final secret = state.hostSecret;
    state = state.copyWith(clearSession: true, clearError: true);
    if (wasLocal) {
      await _localServer.stop();
      return;
    }
    if (backendUrl.isNotEmpty && code != null && secret != null) {
      try {
        await _service.endSession(backendUrl, code: code, hostSecret: secret);
      } catch (_) {}
    }
  }
}

final jamProvider = NotifierProvider<JamNotifier, JamSessionState>(JamNotifier.new);
