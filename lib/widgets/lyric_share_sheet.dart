import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../core/lyric_romanizer.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import '../state/app_providers.dart';
import 'artwork_image.dart';

Future<void> showLyricShareSheet(
  BuildContext context, {
  required Track track,
  required List<String> lines,
  int initialIndex = 0,
  Color accentColor = RiVibeColors.accent,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: RiVibeColors.bgElevated,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => LyricShareSheet(
      track: track,
      lines: lines,
      initialIndex: initialIndex,
      accentColor: accentColor,
    ),
  );
}

class LyricShareSheet extends ConsumerStatefulWidget {
  const LyricShareSheet({
    super.key,
    required this.track,
    required this.lines,
    this.initialIndex = 0,
    this.accentColor = RiVibeColors.accent,
  });

  final Track track;
  final List<String> lines;
  final int initialIndex;
  final Color accentColor;

  @override
  ConsumerState<LyricShareSheet> createState() => _LyricShareSheetState();
}

enum _CardTheme { obsidian, albumTint, crimson, sunset }

class _LyricShareSheetState extends ConsumerState<LyricShareSheet> {
  final GlobalKey _cardKey = GlobalKey();
  late final Set<int> _selectedIndices;
  _CardTheme _theme = _CardTheme.albumTint;
  bool _showRomanized = false;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    _selectedIndices = <int>{};
    if (widget.lines.isNotEmpty) {
      final start = widget.initialIndex.clamp(0, widget.lines.length - 1);
      _selectedIndices.add(start);
      if (start + 1 < widget.lines.length) _selectedIndices.add(start + 1);
    }
    _showRomanized = LyricRomanizer.hasNonLatinScript(_selectedLinesText());
  }

  List<String> get _selectedLines {
    final sorted = _selectedIndices.toList()..sort();
    return sorted
        .where((idx) => idx >= 0 && idx < widget.lines.length)
        .map((idx) => widget.lines[idx])
        .toList(growable: false);
  }

  String _selectedLinesText() => _selectedLines.join('\n');

  void _toggleIndex(int index) {
    setState(() {
      if (_selectedIndices.contains(index)) {
        if (_selectedIndices.length > 1) _selectedIndices.remove(index);
      } else {
        if (_selectedIndices.length >= 4) {
          final oldest = (_selectedIndices.toList()..sort()).first;
          _selectedIndices.remove(oldest);
        }
        _selectedIndices.add(index);
      }
    });
  }

  List<Color> _cardGradientColors() => switch (_theme) {
        _CardTheme.obsidian => const [Color(0xFF141824), Color(0xFF0A0D14)],
        _CardTheme.albumTint => [
            Color.lerp(const Color(0xFF141826), widget.accentColor, 0.45) ?? const Color(0xFF281D46),
            const Color(0xFF0B0E17),
          ],
        _CardTheme.crimson => const [Color(0xFF53132B), Color(0xFF120B16)],
        _CardTheme.sunset => const [Color(0xFF4A2511), Color(0xFF140D19)],
      };

  Future<void> _shareCard() async {
    if (_sharing || _selectedIndices.isEmpty) return;
    setState(() => _sharing = true);
    try {
      final boundary = _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 2.5);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;

      final cacheDir = await getTemporaryDirectory();
      final cardsDir = Directory(p.join(cacheDir.path, 'shared_cards'));
      if (cardsDir.existsSync()) {
        for (final entity in cardsDir.listSync()) {
          if (entity is File) {
            try {
              entity.deleteSync();
            } catch (_) {}
          }
        }
      } else {
        cardsDir.createSync(recursive: true);
      }

      final outFile = File(
        p.join(cardsDir.path, 'lyric_${DateTime.now().millisecondsSinceEpoch}.png'),
      );
      await outFile.writeAsBytes(byteData.buffer.asUint8List(), flush: true);

      final shareText =
          '"${_selectedLines.join(' / ')}"\n— ${widget.track.title} by ${widget.track.artist}';
      final ok = await ref.read(nativeAudioBridgeProvider).shareImageFile(
            filePath: outFile.path,
            text: shareText,
          );
      if (!mounted) return;
      if (!ok) {
        await Clipboard.setData(ClipboardData(text: shareText));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Card saved & lyric quote copied to clipboard')),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not export lyric card')),
      );
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _copyQuote() async {
    final raw = _selectedLinesText();
    final roman = LyricRomanizer.romanize(raw);
    final quote = _showRomanized && roman != raw ? '$raw\n($roman)' : raw;
    await Clipboard.setData(
      ClipboardData(text: '"$quote"\n— ${widget.track.title} • ${widget.track.artist}'),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Lyrics copied to clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedLines;
    final hasNonLatin = LyricRomanizer.hasNonLatinScript(selected.join(' '));
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(18, 14, 18, bottomInset + 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Share Lyric Card',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              if (hasNonLatin)
                FilterChip(
                  label: const Text('Romanize', style: TextStyle(fontSize: 11.5)),
                  selected: _showRomanized,
                  onSelected: (v) => setState(() => _showRomanized = v),
                ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Exportable RepaintBoundary gradient card
          Center(
            child: RepaintBoundary(
              key: _cardKey,
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxWidth: 360),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: _cardGradientColors(),
                  ),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        ArtworkImage(
                          src: widget.track.artworkUrl,
                          youtubeVideoId: widget.track.youtubeVideoId,
                          width: 40,
                          height: 40,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                              Text(
                                widget.track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.white.withValues(alpha: 0.72),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    for (final line in selected) ...[
                      Text(
                        line,
                        style: const TextStyle(
                          fontSize: 16.5,
                          height: 1.35,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      if (_showRomanized && LyricRomanizer.hasNonLatinScript(line))
                        Padding(
                          padding: const EdgeInsets.only(top: 2, bottom: 4),
                          child: Text(
                            LyricRomanizer.romanize(line),
                            style: TextStyle(
                              fontSize: 12,
                              fontStyle: FontStyle.italic,
                              color: Colors.white.withValues(alpha: 0.72),
                            ),
                          ),
                        ),
                      const SizedBox(height: 6),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          'RiVibe',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: Colors.white.withValues(alpha: 0.65),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Gradient theme picker
          Row(
            children: [
              const Text(
                'Card style:',
                style: TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
              ),
              const SizedBox(width: 8),
              for (final entry in const [
                (_CardTheme.albumTint, 'Tint'),
                (_CardTheme.obsidian, 'Obsidian'),
                (_CardTheme.crimson, 'Crimson'),
                (_CardTheme.sunset, 'Sunset'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(entry.$2, style: const TextStyle(fontSize: 11)),
                    selected: _theme == entry.$1,
                    onSelected: (_) => setState(() => _theme = entry.$1),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),

          // Line selector (1-4 lines)
          SizedBox(
            height: 108,
            child: ListView.builder(
              itemCount: widget.lines.length,
              itemBuilder: (_, idx) {
                final picked = _selectedIndices.contains(idx);
                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _toggleIndex(idx),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    margin: const EdgeInsets.only(bottom: 4),
                    decoration: BoxDecoration(
                      color: picked
                          ? RiVibeColors.accent.withValues(alpha: 0.18)
                          : RiVibeColors.bgCanvas.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          picked ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                          size: 16,
                          color: picked ? RiVibeColors.accentBright : RiVibeColors.textMuted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.lines[idx],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _copyQuote,
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Copy Quote'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                  onPressed: _sharing ? null : _shareCard,
                  icon: const Icon(Icons.ios_share_rounded, size: 16),
                  label: Text(_sharing ? 'Rendering...' : 'Share Card'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
