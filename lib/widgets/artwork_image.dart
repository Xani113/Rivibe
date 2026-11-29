import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import '../core/format_utils.dart';
import '../core/theme.dart';

class ArtworkImage extends StatelessWidget {
  const ArtworkImage({
    super.key,
    required this.src,
    this.youtubeVideoId,
    this.width,
    this.height,
    this.borderRadius = BorderRadius.zero,
    this.fit = BoxFit.cover,
    this.keepPreviousImage = false,
    this.maxCacheDimension,
  });

  final String? src;
  final String? youtubeVideoId;
  final double? width;
  final double? height;
  final BorderRadius borderRadius;
  final BoxFit fit;
  final bool keepPreviousImage;
  final int? maxCacheDimension;

  @override
  Widget build(BuildContext context) {
    final normalized = normalizeArtworkUrl(src, youtubeVideoId);
    final vid = (youtubeVideoId ?? '').replaceFirst(RegExp(r'^yt-'), '').trim();
    final fallbackYt = vid.isNotEmpty ? 'https://i.ytimg.com/vi/$vid/hqdefault.jpg' : '';
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.5);
    final targetDim = maxCacheDimension ??
        ((width != null && width!.isFinite)
            ? (width! * dpr).round().clamp(96, 512)
            : (borderRadius != BorderRadius.zero ? 360 : 720));

    Widget child;
    if (normalized.startsWith('http')) {
      child = CachedNetworkImage(
        imageUrl: normalized,
        width: width,
        height: height,
        memCacheWidth: targetDim,
        memCacheHeight: targetDim,
        maxWidthDiskCache: targetDim,
        maxHeightDiskCache: targetDim,
        fit: fit,
        useOldImageOnUrlChange: keepPreviousImage,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        placeholderFadeInDuration: Duration.zero,
        placeholder: (_, _) => _FallbackArtworkBox(width: width, height: height),
        errorWidget: (_, _, _) {
          if (fallbackYt.isNotEmpty && normalized != fallbackYt) {
            return CachedNetworkImage(
              imageUrl: fallbackYt,
              width: width,
              height: height,
              memCacheWidth: targetDim,
              memCacheHeight: targetDim,
              maxWidthDiskCache: targetDim,
              maxHeightDiskCache: targetDim,
              fit: fit,
              useOldImageOnUrlChange: keepPreviousImage,
              fadeInDuration: Duration.zero,
              fadeOutDuration: Duration.zero,
              placeholderFadeInDuration: Duration.zero,
              placeholder: (_, _) => _FallbackArtworkBox(width: width, height: height),
              errorWidget: (_, _, _) => _FallbackArtworkBox(width: width, height: height),
            );
          }
          return _FallbackArtworkBox(width: width, height: height);
        },
      );
    } else if (!kIsWeb && normalized.startsWith('file://')) {
      child = Image.file(
        File(Uri.parse(normalized).toFilePath()),
        width: width,
        height: height,
        cacheWidth: targetDim,
        cacheHeight: targetDim,
        fit: fit,
        errorBuilder: (_, _, _) => _FallbackArtworkBox(width: width, height: height),
      );
    } else {
      child = _FallbackArtworkBox(width: width, height: height);
    }

    if (borderRadius == BorderRadius.zero) return child;
    return ClipRRect(borderRadius: borderRadius, child: child);
  }
}

class _FallbackArtworkBox extends StatelessWidget {
  const _FallbackArtworkBox({this.width, this.height});
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1D2233), Color(0xFF0D1017)],
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        color: RiVibeColors.accentBright.withValues(alpha: 0.72),
        size: (width != null && width! <= 48) ? 20 : 32,
      ),
    );
  }
}

class EqualizerBars extends StatefulWidget {
  const EqualizerBars({super.key, this.color = Colors.white, this.height = 14});
  final Color color;
  final double height;

  @override
  State<EqualizerBars> createState() => _EqualizerBarsState();
}

class _EqualizerBarsState extends State<EqualizerBars> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 780),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (_, _) {
          final t = _controller.value;
          final h1 = 0.35 + 0.65 * t;
          final h2 = 0.35 + 0.65 * (1 - (t - 0.5).abs() * 2).clamp(0.0, 1.0);
          final h3 = 0.35 + 0.65 * (1 - t);
          return SizedBox(
            height: widget.height,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _Bar(height: widget.height * h1, color: widget.color),
                const SizedBox(width: 2),
                _Bar(height: widget.height * h2, color: widget.color),
                const SizedBox(width: 2),
                _Bar(height: widget.height * h3, color: widget.color),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.height, required this.color});
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 2.5,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}
