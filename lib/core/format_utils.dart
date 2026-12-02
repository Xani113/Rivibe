String formatDuration(double seconds) {
  if (!seconds.isFinite || seconds < 0) return '0:00';
  final whole = seconds.floor();
  final mins = whole ~/ 60;
  final secs = whole % 60;
  return '$mins:${secs.toString().padLeft(2, '0')}';
}

String formatTotalDuration(double seconds) {
  if (!seconds.isFinite || seconds <= 0) return '0s';
  final whole = seconds.floor();
  final hrs = whole ~/ 3600;
  final mins = (whole % 3600) ~/ 60;
  final secs = whole % 60;
  if (hrs > 0) return '${hrs}h ${mins}m ${secs}s';
  if (mins > 0) return '${mins}m ${secs}s';
  return '${secs}s';
}

final RegExp _artistSplitPattern = RegExp(
  r'\s*,\s*|\s*&\s*|\s*/\s*|\s+(?:feat\.?|ft\.?|featuring|with|x)\s+',
  caseSensitive: false,
);

List<String> splitArtistNames(String artist) {
  final parts = artist
      .split(_artistSplitPattern)
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty);
  final seen = <String>{};
  final unique = <String>[];
  for (final part in parts) {
    final key = part.toLowerCase();
    if (seen.add(key)) {
      unique.add(part);
    }
  }
  if (unique.isNotEmpty) return unique;
  final trimmed = artist.trim();
  return trimmed.isEmpty ? const [] : [trimmed];
}

String normalizeText(String value) => value.trim().toLowerCase();

String normalizeArtworkUrl(String? rawUrl, [String? youtubeVideoId]) {
  var clean = (rawUrl ?? '').trim();
  if (clean.startsWith('//')) {
    clean = 'https:$clean';
  } else if (clean.startsWith('http://')) {
    clean = 'https://${clean.substring(7)}';
  }
  if (clean.contains('googleusercontent.com')) {
    final eqIdx = clean.indexOf('=');
    if (eqIdx > 0) {
      final suffix = clean.substring(eqIdx);
      final isPortrait = suffix.contains('-p-');
      return '${clean.substring(0, eqIdx)}${isPortrait ? '=w800-h800-p-l95-rj' : '=w800-h800-l95-rj'}';
    }
    return '$clean=w800-h800-l95-rj';
  }
  if (clean.contains('i.ytimg.com/vi/')) {
    final qIdx = clean.indexOf('?');
    final base = qIdx > 0 ? clean.substring(0, qIdx) : clean;
    if (base.endsWith('/default.jpg') || base.endsWith('/mqdefault.jpg')) {
      return '${base.substring(0, base.lastIndexOf('/') + 1)}hqdefault.jpg';
    }
    return base;
  }
  if (clean.isNotEmpty) return clean;
  final vid = (youtubeVideoId ?? '').replaceFirst(RegExp(r'^yt-'), '').trim();
  if (vid.isNotEmpty) {
    return 'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
  }
  return '';
}
