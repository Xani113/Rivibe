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

String getTimeGreeting([DateTime? now]) {
  final hour = (now ?? DateTime.now()).hour;
  if (hour < 12) return 'Good Morning';
  if (hour < 17) return 'Good Afternoon';
  return 'Good Evening';
}

String normalizeText(String value) => value.trim().toLowerCase();

String normalizeArtworkUrl(String? rawUrl, [String? youtubeVideoId]) {
  final clean = (rawUrl ?? '').trim();
  if (clean.contains('maxresdefault.jpg')) {
    return clean.replaceAll('maxresdefault.jpg', 'hqdefault.jpg');
  }
  if (clean.isNotEmpty) return clean;
  final vid = (youtubeVideoId ?? '').replaceFirst(RegExp(r'^yt-'), '').trim();
  if (vid.isNotEmpty) {
    return 'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
  }
  return '';
}
