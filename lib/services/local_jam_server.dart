import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import '../models/music_models.dart';
import 'music_apis.dart';

typedef JamSnapshotReader = ({
  String hostName,
  Track? currentTrack,
  List<Track> queue,
});

typedef JamGuestTrackCallback = void Function(String guestName, Track track);

/// Lightweight embedded HTTP Jam server running on the host device so friends on
/// the same Wi-Fi or mobile hotspot can view Now Playing and queue songs from
/// any phone browser with zero backend server setup.
class LocalJamServer {
  HttpServer? _server;
  String? _code;
  String? _shareUrl;
  MusicApiService? _api;
  JamSnapshotReader Function()? _readSnapshot;
  JamGuestTrackCallback? _onGuestTrack;
  final List<({String id, String guestName, Track track, int addedAt})> _recentRequests = [];

  bool get isRunning => _server != null && _code != null;
  String? get code => _code;
  String? get shareUrl => _shareUrl;
  int get port => _server?.port ?? 0;

  static const String _codeChars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static String _generateCode() {
    final rng = math.Random();
    return List.generate(6, (_) => _codeChars[rng.nextInt(_codeChars.length)]).join();
  }

  static Future<String> detectLanIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? privateFallback;
      for (final iface in interfaces) {
        final lowerName = iface.name.toLowerCase();
        final isWifiOrHotspot = lowerName.contains('wlan') ||
            lowerName.contains('ap') ||
            lowerName.contains('wifi') ||
            lowerName.contains('wi-fi') ||
            lowerName.contains('eth') ||
            lowerName.contains('en');
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (addr.isLoopback || ip.startsWith('169.254.')) continue;
          if (ip.startsWith('192.168.') && isWifiOrHotspot) return ip;
          privateFallback ??= ip;
          if (isWifiOrHotspot && (ip.startsWith('10.') || ip.startsWith('172.'))) {
            privateFallback = ip;
          }
        }
      }
      if (privateFallback != null && privateFallback.isNotEmpty) {
        return privateFallback;
      }
    } catch (_) {}
    return '127.0.0.1';
  }

  Future<({String code, String shareUrl})> start({
    required MusicApiService api,
    required JamSnapshotReader Function() readSnapshot,
    required JamGuestTrackCallback onGuestTrack,
    InternetAddress? bindAddress,
  }) async {
    await stop();
    final server = await HttpServer.bind(bindAddress ?? InternetAddress.anyIPv4, 0, shared: false);
    final code = _generateCode();
    final hostIp = bindAddress == InternetAddress.loopbackIPv4 ? '127.0.0.1' : await detectLanIpv4();

    _server = server;
    _code = code;
    _api = api;
    _readSnapshot = readSnapshot;
    _onGuestTrack = onGuestTrack;
    _recentRequests.clear();
    _shareUrl = 'http://$hostIp:${server.port}/jam/$code';

    server.listen(_handleRequest, onError: (_) {});
    return (code: code, shareUrl: _shareUrl!);
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _code = null;
    _shareUrl = null;
    _recentRequests.clear();
    if (s != null) {
      await s.close(force: true);
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    res.headers.set('Access-Control-Allow-Headers', 'Content-Type');
    res.headers.set('Cache-Control', 'no-store');

    if (req.method == 'OPTIONS') {
      res.statusCode = HttpStatus.noContent;
      await res.close();
      return;
    }

    try {
      final path = req.uri.path;
      if (path == '/' || path == '/jam/$_code') {
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.html;
        res.write(_buildGuestHtml(_code ?? ''));
        await res.close();
        return;
      }

      if (path == '/api/jam/state' && req.method == 'GET') {
        final reqCode = (req.uri.queryParameters['code'] ?? '').trim().toUpperCase();
        if (reqCode.isNotEmpty && reqCode != _code) {
          await _sendJson(res, HttpStatus.notFound, {'error': 'Room not found'});
          return;
        }
        final snap = _readSnapshot?.call();
        if (snap == null) {
          await _sendJson(res, HttpStatus.serviceUnavailable, {'error': 'Host unavailable'});
          return;
        }
        await _sendJson(res, HttpStatus.ok, {
          'code': _code,
          'hostName': snap.hostName,
          'currentTrack': snap.currentTrack?.toJson(),
          'queue': snap.queue.take(25).map((t) => t.toJson()).toList(),
          'recentRequests': _recentRequests
              .map((r) => {'id': r.id, 'guestName': r.guestName, 'track': r.track.toJson()})
              .toList(),
        });
        return;
      }

      if (path == '/api/jam/search' && req.method == 'GET') {
        final q = (req.uri.queryParameters['q'] ?? '').trim();
        if (q.length < 2 || _api == null) {
          await _sendJson(res, HttpStatus.ok, {'tracks': const <dynamic>[]});
          return;
        }
        final results = await _api!.searchAllMusic(q).catchError((_) => const <Track>[]);
        await _sendJson(res, HttpStatus.ok, {
          'tracks': results.take(10).map((t) => t.toJson()).toList(),
        });
        return;
      }

      if (path == '/api/jam/add' && req.method == 'POST') {
        final rawBody = await utf8.decoder.bind(req).join();
        final body = jsonDecode(rawBody) as Map<String, dynamic>;
        final reqCode = (body['code'] ?? _code ?? '').toString().trim().toUpperCase();
        if (reqCode != _code) {
          await _sendJson(res, HttpStatus.notFound, {'error': 'Invalid room code'});
          return;
        }
        final guestName = ((body['guestName'] ?? 'Friend').toString().trim()).isEmpty
            ? 'Friend'
            : (body['guestName'] ?? 'Friend').toString().trim();
        final rawTrack = body['track'];
        if (rawTrack is! Map<String, dynamic>) {
          await _sendJson(res, HttpStatus.badRequest, {'error': 'Missing track payload'});
          return;
        }
        final track = Track.fromJson(rawTrack);
        if (track.title.trim().isEmpty) {
          await _sendJson(res, HttpStatus.badRequest, {'error': 'Missing track title'});
          return;
        }

        _recentRequests.insert(0, (
          id: 'loc-${DateTime.now().millisecondsSinceEpoch}',
          guestName: guestName,
          track: track,
          addedAt: DateTime.now().millisecondsSinceEpoch,
        ));
        if (_recentRequests.length > 20) {
          _recentRequests.removeLast();
        }
        _onGuestTrack?.call(guestName, track);
        await _sendJson(res, HttpStatus.created, {'ok': true, 'track': track.toJson()});
        return;
      }

      await _sendJson(res, HttpStatus.notFound, {'error': 'Not found'});
    } catch (_) {
      await _sendJson(res, HttpStatus.badRequest, {'error': 'Malformed request'});
    }
  }

  Future<void> _sendJson(HttpResponse res, int statusCode, Map<String, dynamic> payload) async {
    res.statusCode = statusCode;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(payload));
    await res.close();
  }

  static String _buildGuestHtml(String code) {
    final safeCodeJson = jsonEncode(code);
    return '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>RiVibe Jam · $code</title>
<style>
  body { margin: 0; font-family: system-ui, -apple-system, sans-serif; background: #0d0c14; color: #f4f4f8; }
  main { max-width: 540px; margin: 0 auto; padding: 20px 16px 56px; }
  header { display: flex; justify-content: space-between; align-items: center; margin-bottom: 18px; }
  .pill { background: #1e1933; border: 1px solid #5b3fd4; border-radius: 999px; padding: 6px 12px; font-family: monospace; font-weight: 700; letter-spacing: 1.5px; }
  .card { background: #161423; border: 1px solid #2c2642; border-radius: 16px; padding: 14px; margin-bottom: 16px; }
  input { width: 100%; box-sizing: border-box; padding: 10px 12px; border-radius: 10px; border: 1px solid #2e2945; background: #0e0d16; color: #fff; margin-bottom: 8px; }
  button { background: #7c3aed; color: #fff; border: none; border-radius: 10px; padding: 10px 14px; font-weight: 600; cursor: pointer; }
  .row { display: flex; justify-content: space-between; align-items: center; gap: 10px; padding: 8px 10px; background: #11101b; border-radius: 10px; margin-top: 8px; }
  .sub { font-size: 12px; color: #a19cb8; }
</style>
</head>
<body>
<main>
  <header>
    <div>
      <div style="font-size:11px;letter-spacing:1.3px;color:#a78bfa;font-weight:700;">RIVIBE LOCAL JAM</div>
      <h2 id="hostTitle" style="margin:4px 0 0;font-size:20px;">Party Queue</h2>
    </div>
    <span class="pill" id="roomCode">$code</span>
  </header>
  <div class="card" id="nowCard">
    <div class="sub">NOW PLAYING</div>
    <div id="nowTitle" style="font-size:17px;font-weight:700;margin-top:4px;">Loading...</div>
    <div id="nowArtist" class="sub" style="margin-top:2px;"></div>
  </div>
  <div class="card">
    <div style="font-weight:700;font-size:14px;margin-bottom:8px;">Queue a Song</div>
    <input id="guestInput" placeholder="Your name" value="Friend">
    <div style="display:flex;gap:8px;align-items:stretch;">
      <input id="searchInput" style="margin-bottom:0;flex:1;" placeholder="Search song or type Title - Artist">
      <button id="reqBtn" type="button">Request</button>
    </div>
    <div id="notice" class="sub" style="color:#c4b5fd;margin-top:8px;"></div>
    <div id="results"></div>
  </div>
  <div class="card">
    <div class="sub" style="margin-bottom:6px;">UP NEXT</div>
    <div id="queueList"></div>
  </div>
</main>
<script>
const CODE = $safeCodeJson;
const hostTitleEl = document.getElementById('hostTitle');
const nowTitleEl = document.getElementById('nowTitle');
const nowArtistEl = document.getElementById('nowArtist');
const guestEl = document.getElementById('guestInput');
const searchEl = document.getElementById('searchInput');
const resultsEl = document.getElementById('results');
const queueEl = document.getElementById('queueList');
const noticeEl = document.getElementById('notice');
let searchTimer = null;

async function refreshState() {
  try {
    const res = await fetch('/api/jam/state?code=' + encodeURIComponent(CODE));
    if (!res.ok) return;
    const data = await res.json();
    hostTitleEl.textContent = (data.hostName || 'RiVibe') + "'s Jam";
    if (data.currentTrack) {
      nowTitleEl.textContent = data.currentTrack.title || '';
      nowArtistEl.textContent = data.currentTrack.artist || '';
    } else {
      nowTitleEl.textContent = 'Nothing playing yet';
      nowArtistEl.textContent = '';
    }
    queueEl.replaceChildren();
    (data.queue || []).forEach((t, idx) => {
      const row = document.createElement('div');
      row.className = 'row';
      const info = document.createElement('div');
      const tDiv = document.createElement('div');
      tDiv.style.fontWeight = '600';
      tDiv.style.fontSize = '13.5px';
      tDiv.textContent = (idx + 1) + '. ' + (t.title || '');
      const aDiv = document.createElement('div');
      aDiv.className = 'sub';
      aDiv.textContent = t.artist || '';
      info.appendChild(tDiv);
      info.appendChild(aDiv);
      row.appendChild(info);
      queueEl.appendChild(row);
    });
  } catch (_) {}
}

async function addTrack(track) {
  noticeEl.textContent = 'Adding "' + track.title + '"...';
  try {
    const res = await fetch('/api/jam/add', {
      method: 'POST',
      headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({ code: CODE, guestName: guestEl.value || 'Friend', track })
    });
    if (res.ok) {
      noticeEl.textContent = 'Queued "' + track.title + '"!';
      searchEl.value = '';
      resultsEl.replaceChildren();
      refreshState();
    }
  } catch (_) {
    noticeEl.textContent = 'Could not reach host phone.';
  }
}

document.getElementById('reqBtn').addEventListener('click', () => {
  const raw = searchEl.value.trim();
  if (raw.length < 2) return;
  const parts = raw.split(/\\s+-\\s+/);
  addTrack({
    id: 'req-' + Date.now().toString(36),
    title: parts[0].trim(),
    artist: (parts[1] || 'Requested Song').trim(),
    album: 'Jam Request',
    artworkUrl: '',
    streamType: 'none',
    durationSec: 200,
    genres: ['Music'],
    moods: ['all'],
    source: 'youtube'
  });
});

searchEl.addEventListener('input', () => {
  clearTimeout(searchTimer);
  const q = searchEl.value.trim();
  if (q.length < 2) { resultsEl.replaceChildren(); return; }
  searchTimer = setTimeout(async () => {
    try {
      const res = await fetch('/api/jam/search?q=' + encodeURIComponent(q));
      if (!res.ok) return;
      const data = await res.json();
      resultsEl.replaceChildren();
      (data.tracks || []).forEach((t) => {
        const row = document.createElement('div');
        row.className = 'row';
        const info = document.createElement('div');
        const tDiv = document.createElement('div');
        tDiv.style.fontWeight = '600';
        tDiv.style.fontSize = '13.5px';
        tDiv.textContent = t.title || '';
        const aDiv = document.createElement('div');
        aDiv.className = 'sub';
        aDiv.textContent = t.artist || '';
        info.appendChild(tDiv);
        info.appendChild(aDiv);
        const btn = document.createElement('button');
        btn.textContent = '+ Queue';
        btn.style.padding = '6px 12px';
        btn.style.fontSize = '12px';
        btn.addEventListener('click', () => addTrack(t));
        row.appendChild(info);
        row.appendChild(btn);
        resultsEl.appendChild(row);
      });
    } catch (_) {}
  }, 300);
});

refreshState();
setInterval(refreshState, 2500);
</script>
</body>
</html>''';
  }
}
