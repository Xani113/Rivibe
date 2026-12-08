import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import '../models/music_models.dart';
import '../widgets/artwork_image.dart';
import 'format_utils.dart';
import 'theme.dart';

@immutable
class TrackTintPalette {
  const TrackTintPalette({
    required this.cardBg,
    required this.cardBorder,
    required this.subtextColor,
    required this.accentColor,
    required this.deepSurface,
    required this.drawerSurface,
    required this.glowColor,
  });

  final Color cardBg;
  final Color cardBorder;
  final Color subtextColor;
  final Color accentColor;
  final Color deepSurface;
  final Color drawerSurface;
  final Color glowColor;
}

const TrackTintPalette obsidianDefaultTint = TrackTintPalette(
  cardBg: Color(0x6B7C5CFF),
  cardBorder: Color(0x3DA78BFA),
  subtextColor: RiVibeColors.accentBright,
  accentColor: RiVibeColors.accent,
  deepSurface: RiVibeColors.bgCanvas,
  drawerSurface: RiVibeColors.bgSurface,
  glowColor: Color(0x8C7C5CFF),
);

const List<List<int>> _fallbackRgbPalettes = [
  [148, 58, 66],  // Deep rose / burgundy
  [38, 128, 118], // Obsidian teal
  [68, 88, 162],  // Cobalt sapphire
  [142, 92, 48],  // Warm amber bronze
  [108, 68, 148], // Twilight plum
  [52, 118, 86],  // Emerald slate
];

final Map<String, TrackTintPalette> _tintCache = <String, TrackTintPalette>{};

TrackTintPalette buildPaletteFromRgb(num r, num g, num b) {
  final maxC = math.max(r, math.max(g, math.max(b, 1)));
  final double boost = maxC < 110
      ? 135 / maxC
      : maxC > 195
          ? 180 / maxC
          : 1.0;

  final br = (r * boost).round().clamp(42, 200);
  final bg = (g * boost).round().clamp(38, 200);
  final bb = (b * boost).round().clamp(44, 200);

  final sr = (br + ((255 - br) * 0.56)).round().clamp(0, 248);
  final sg = (bg + ((255 - bg) * 0.56)).round().clamp(0, 248);
  final sb = (bb + ((255 - bb) * 0.56)).round().clamp(0, 248);

  final dr = math.max(10, (br * 0.25).round());
  final dg = math.max(10, (bg * 0.25).round());
  final db = math.max(14, (bb * 0.27).round());

  final shr = math.max(12, (br * 0.3).round());
  final shg = math.max(12, (bg * 0.3).round());
  final shb = math.max(16, (bb * 0.32).round());

  return TrackTintPalette(
    cardBg: Color.fromRGBO(br, bg, bb, 0.42),
    cardBorder: Color.fromRGBO(sr, sg, sb, 0.24),
    subtextColor: Color.fromRGBO(sr, sg, sb, 1),
    accentColor: Color.fromRGBO(sr, sg, sb, 1),
    deepSurface: Color.fromRGBO(dr, dg, db, 1.0),
    drawerSurface: Color.fromRGBO(shr, shg, shb, 1.0),
    glowColor: Color.fromRGBO(br, bg, bb, 0.55),
  );
}

List<int> _hashSeed(String input) {
  var h = 2166136261;
  for (var i = 0; i < input.length; i++) {
    h ^= input.codeUnitAt(i);
    h = (h * 16777619) & 0xFFFFFFFF;
  }
  return _fallbackRgbPalettes[h % _fallbackRgbPalettes.length];
}

TrackTintPalette getTrackFallbackTint(Track? track) {
  final key = normalizeArtworkUrl(track?.artworkUrl, track?.youtubeVideoId);
  if (key.isNotEmpty && _tintCache.containsKey(key)) {
    return _tintCache[key]!;
  }
  final seed = _hashSeed('${track?.id ?? ''}:${track?.title ?? ''}:${track?.artworkUrl ?? ''}');
  return buildPaletteFromRgb(seed[0], seed[1], seed[2]);
}

Future<TrackTintPalette> extractTrackTint(Track? track) async {
  final fallback = getTrackFallbackTint(track);
  final art = normalizeArtworkUrl(track?.artworkUrl, track?.youtubeVideoId);
  if (!art.startsWith('http')) return fallback;
  if (_tintCache.containsKey(art)) return _tintCache[art]!;

  try {
    final provider = ResizeImage(
      CachedNetworkImageProvider(
        art,
        cacheManager: RiVibeImageCacheManager.instance,
        maxWidth: 48,
        maxHeight: 48,
      ),
      width: 12,
      height: 12,
    );
    final image = await _loadUiImage(provider).timeout(const Duration(seconds: 4));
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (bytes == null) return fallback;

    final data = bytes.buffer.asUint8List();
    var rSum = 0.0;
    var gSum = 0.0;
    var bSum = 0.0;
    var weightSum = 0.0;

    for (var i = 0; i + 3 < data.length; i += 4) {
      final r = data[i];
      final g = data[i + 1];
      final b = data[i + 2];
      final maxC = math.max(r, math.max(g, b));
      final minC = math.min(r, math.min(g, b));
      final sat = maxC == 0 ? 0.0 : (maxC - minC) / maxC;
      final weight = 0.35 + sat * 1.65;
      rSum += r * weight;
      gSum += g * weight;
      bSum += b * weight;
      weightSum += weight;
    }

    if (weightSum <= 0) return fallback;
    final sampled = buildPaletteFromRgb(rSum / weightSum, gSum / weightSum, bSum / weightSum);
    if (_tintCache.length > 150) _tintCache.clear();
    _tintCache[art] = sampled;
    return sampled;
  } catch (_) {
    return fallback;
  }
}

Future<ui.Image> _loadUiImage(ImageProvider provider) {
  final completer = Completer<ui.Image>();
  final stream = provider.resolve(const ImageConfiguration());
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (ImageInfo info, bool _) {
      stream.removeListener(listener);
      if (!completer.isCompleted) {
        completer.complete(info.image);
      }
    },
    onError: (Object err, StackTrace? st) {
      stream.removeListener(listener);
      if (!completer.isCompleted) {
        completer.completeError(err, st);
      }
    },
  );
  stream.addListener(listener);
  return completer.future;
}
