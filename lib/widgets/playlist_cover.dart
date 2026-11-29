import 'package:material_ui/material_ui.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import 'artwork_image.dart';

class PlaylistCover extends StatelessWidget {
  const PlaylistCover({
    super.key,
    required this.playlist,
    this.size,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
    this.iconScale = 0.56,
  });

  final Playlist playlist;
  final double? size;
  final BorderRadius borderRadius;
  final double iconScale;

  @override
  Widget build(BuildContext context) {
    if (playlist.isLikedSongs) {
      return ClipRRect(
        borderRadius: borderRadius,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.35, -0.45),
              radius: 1.0,
              colors: [
                RiVibeColors.accentBright.withValues(alpha: 0.30),
                RiVibeColors.rose.withValues(alpha: 0.16),
                const Color(0xFF10131B),
              ],
            ),
          ),
          alignment: Alignment.center,
          child: LayoutBuilder(
            builder: (_, constraints) {
              final dim = size ?? constraints.biggest.shortestSide;
              final heartSize = (dim.isFinite && dim > 0) ? dim * iconScale : 36.0;
              return ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFFC4B5FD), RiVibeColors.accent, RiVibeColors.rose],
                ).createShader(bounds),
                child: Icon(
                  Icons.favorite_rounded,
                  size: heartSize,
                  color: Colors.white,
                ),
              );
            },
          ),
        ),
      );
    }

    return ArtworkImage(
      src: playlist.coverUrl,
      width: size,
      height: size,
      borderRadius: borderRadius,
    );
  }
}
