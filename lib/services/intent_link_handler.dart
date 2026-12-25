import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum IntentTargetKind { youtubeTrack, youtubePlaylist, searchQuery }

@immutable
class IntentLinkTarget {
  const IntentLinkTarget({
    required this.kind,
    required this.raw,
    this.videoId,
    this.playlistId,
    this.query,
  });

  final IntentTargetKind kind;
  final String raw;
  final String? videoId;
  final String? playlistId;
  final String? query;
}

final RegExp _urlInTextPattern = RegExp(r'https?://[^\s<>"\x27]+', caseSensitive: false);
final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{6,32}$');
final RegExp _playlistIdPattern = RegExp(r'^[A-Za-z0-9_-]{6,96}$');

/// Parses Android VIEW deep links and SEND text/plain shares into a typed
/// RiVibe navigation/playback target. Returns null if the input is empty or
/// contains no supported link/query.
IntentLinkTarget? parseSharedIntentText(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final urlMatch = _urlInTextPattern.firstMatch(trimmed);
  final candidateUrl = urlMatch?.group(0) ?? trimmed;
  final uri = Uri.tryParse(candidateUrl);

  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty) {
    final host = uri.host.toLowerCase();
    final isYouTubeHost = host == 'youtu.be' ||
        host == 'youtube.com' ||
        host == 'www.youtube.com' ||
        host == 'm.youtube.com' ||
        host == 'music.youtube.com';

    if (isYouTubeHost) {
      final path = uri.path.toLowerCase();
      final queryVideoId = uri.queryParameters['v']?.trim();
      final queryListId = uri.queryParameters['list']?.trim();

      String? videoId;
      if (host == 'youtu.be' && uri.pathSegments.isNotEmpty) {
        final seg = uri.pathSegments.first.trim();
        if (_videoIdPattern.hasMatch(seg)) videoId = seg;
      } else if (path.startsWith('/shorts/') && uri.pathSegments.length >= 2) {
        final seg = uri.pathSegments[1].trim();
        if (_videoIdPattern.hasMatch(seg)) videoId = seg;
      } else if (queryVideoId != null && _videoIdPattern.hasMatch(queryVideoId)) {
        videoId = queryVideoId;
      }

      String? playlistId;
      if (queryListId != null && _playlistIdPattern.hasMatch(queryListId)) {
        playlistId = queryListId;
      }

      if (path.startsWith('/playlist') && playlistId != null) {
        return IntentLinkTarget(
          kind: IntentTargetKind.youtubePlaylist,
          raw: candidateUrl,
          playlistId: playlistId,
        );
      }
      if (videoId != null) {
        return IntentLinkTarget(
          kind: IntentTargetKind.youtubeTrack,
          raw: candidateUrl,
          videoId: videoId,
          playlistId: playlistId,
        );
      }
      if (playlistId != null) {
        return IntentLinkTarget(
          kind: IntentTargetKind.youtubePlaylist,
          raw: candidateUrl,
          playlistId: playlistId,
        );
      }
    }
    return null;
  }

  // Fallback: treat short plain-text shares as a search query.
  final cleanQuery = trimmed.replaceAll(RegExp(r'\s+'), ' ');
  if (cleanQuery.length > 120) {
    return IntentLinkTarget(
      kind: IntentTargetKind.searchQuery,
      raw: trimmed,
      query: cleanQuery.substring(0, 120),
    );
  }
  return IntentLinkTarget(
    kind: IntentTargetKind.searchQuery,
    raw: trimmed,
    query: cleanQuery,
  );
}

class IntentLinkService {
  static const MethodChannel _channel = MethodChannel('com.rivibe.app/intents');

  void Function(String raw)? _listener;

  Future<void> initialize(void Function(String raw) onSharedText) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _listener = onSharedText;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText') {
        final text = call.arguments as String?;
        if (text != null && text.trim().isNotEmpty) {
          _listener?.call(text);
        }
      }
    });
    try {
      final initial = await _channel.invokeMethod<String>('getInitialSharedText');
      if (initial != null && initial.trim().isNotEmpty) {
        onSharedText(initial);
      }
    } catch (_) {
      // Missing plugin in widget tests or unsupported host environments.
    }
  }

  void dispose() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _listener = null;
    _channel.setMethodCallHandler(null);
  }
}
