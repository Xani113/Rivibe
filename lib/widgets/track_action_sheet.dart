import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/format_utils.dart';
import '../core/theme.dart';
import '../engine/vibe_engine.dart';
import '../models/music_models.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../state/settings_provider.dart';
import 'artwork_image.dart';
import 'swipe_down_dismiss_sheet.dart';

class TrackActionSheet extends ConsumerStatefulWidget {
  const TrackActionSheet({super.key, required this.target});
  final TrackMenuTarget target;

  @override
  ConsumerState<TrackActionSheet> createState() => _TrackActionSheetState();
}

class _TrackActionSheetState extends ConsumerState<TrackActionSheet>
    with SingleTickerProviderStateMixin {
  bool _showPlaylists = false;
  bool _showTrimControls = false;
  bool _showMatchWhy = false;
  bool _isClosing = false;
  late final AnimationController _entryController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 190),
  );
  late final Animation<Offset> _slideAnimation = Tween<Offset>(
    begin: const Offset(0, 1.0),
    end: Offset.zero,
  ).animate(
    CurvedAnimation(
      parent: _entryController,
      curve: Curves.easeOutQuart,
      reverseCurve: Curves.easeInCubic,
    ),
  );
  late final Animation<double> _fadeAnimation = CurvedAnimation(
    parent: _entryController,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  bool _didStartEntry = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didStartEntry) {
      _didStartEntry = true;
      if (MediaQuery.disableAnimationsOf(context)) {
        _entryController.value = 1.0;
      } else {
        _entryController.forward();
      }
    }
  }

  @override
  void dispose() {
    _entryController.dispose();
    super.dispose();
  }

  void _closeSheet() {
    if (_isClosing) return;
    _isClosing = true;
    final close = ref.read(overlayProvider.notifier).closeTrackMenu;
    if (MediaQuery.disableAnimationsOf(context)) {
      close();
      return;
    }
    _entryController.reverse().whenComplete(() {
      if (mounted) close();
    });
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.target;
    final track = target.track;
    final playerState = ref.watch(playerProvider);
    final libraryState = ref.watch(libraryProvider);
    final pureBlack = ref.watch(settingsProvider.select((s) => s.pureBlackOled));
    final playerNotifier = ref.read(playerProvider.notifier);
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    final sheetBg = pureBlack ? Colors.black : Theme.of(context).colorScheme.surface;
    final elevatedBg = pureBlack ? const Color(0xFF0A0A0D) : RiVibeColors.bgElevated;

    final q = playerState.queue;
    final matchedIdx = (target.queueIndex != null &&
            target.queueIndex! >= 0 &&
            target.queueIndex! < q.length &&
            q[target.queueIndex!].id == track.id)
        ? target.queueIndex!
        : q.indexWhere((item) => item.id == track.id);
    final inQueue = matchedIdx >= 0;

    return GestureDetector(
      onTap: _closeSheet,
      child: FadeTransition(
        opacity: _fadeAnimation,
        child: Material(
          color: Colors.black.withValues(alpha: pureBlack ? 0.78 : 0.65),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SlideTransition(
              position: _slideAnimation,
              child: GestureDetector(
                onTap: () {},
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 460,
                    maxHeight: MediaQuery.sizeOf(context).height * 0.78,
                  ),
                  child: Material(
                    color: sheetBg,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(
                            color: Colors.white.withValues(alpha: pureBlack ? 0.16 : 0.12),
                          ),
                        ),
                      ),
                      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 10),
                      child: SwipeDownDismissSheet(
                        onDismiss: _closeSheet,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 8, 12),
                              child: Row(
                                children: [
                                  ArtworkImage(
                                    src: track.artworkUrl,
                                    youtubeVideoId: track.youtubeVideoId,
                                    width: 46,
                                    height: 46,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          track.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w700,
                                            color: RiVibeColors.textPrimary,
                                          ),
                                        ),
                                        Text(
                                          '${track.artist} · ${formatDuration(track.durationSec.toDouble())}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 12, color: RiVibeColors.textSecondary),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Close track menu',
                                    onPressed: _closeSheet,
                                    icon: const Icon(Icons.close_rounded, color: RiVibeColors.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                        const Divider(height: 1, color: RiVibeColors.borderSubtle),
                        Flexible(
                          child: SingleChildScrollView(
                            physics: const ClampingScrollPhysics(),
                            padding: const EdgeInsets.all(8),
                            child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _MenuItem(
                            icon: Icons.play_arrow_rounded,
                            label: 'Play Now',
                            onTap: () {
                              if (target.queueIndex != null && inQueue) {
                                playerNotifier.playQueueIndex(matchedIdx);
                              } else if (target.onPlayOverride != null) {
                                target.onPlayOverride!(track);
                              } else {
                                playerNotifier.playTrack(track, appendSimilar: true);
                              }
                              overlayNotifier.closeTrackMenu();
                            },
                          ),
                          _MenuItem(
                            icon: Icons.playlist_play_rounded,
                            label: 'Play Next',
                            onTap: () {
                              playerNotifier.playNext(track);
                              overlayNotifier.closeTrackMenu();
                            },
                          ),
                          _MenuItem(
                            icon: Icons.playlist_add_rounded,
                            label: 'Add to Queue',
                            onTap: () {
                              playerNotifier.addToQueue(track);
                              overlayNotifier.closeTrackMenu();
                            },
                          ),
                          if (inQueue)
                            _MenuItem(
                              icon: Icons.delete_outline_rounded,
                              label: 'Remove from Queue',
                              color: RiVibeColors.coral,
                              onTap: () {
                                playerNotifier.removeFromQueue(matchedIdx);
                                overlayNotifier.closeTrackMenu();
                              },
                            ),
                          if (target.queueIndex != null && inQueue)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: matchedIdx == 0
                                          ? null
                                          : () {
                                              playerNotifier.moveQueueItem(matchedIdx, matchedIdx - 1);
                                              overlayNotifier.closeTrackMenu();
                                            },
                                      icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 16),
                                      label: const Text('Move Up', style: TextStyle(fontSize: 12)),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: matchedIdx >= q.length - 1
                                          ? null
                                          : () {
                                              playerNotifier.moveQueueItem(matchedIdx, matchedIdx + 1);
                                              overlayNotifier.closeTrackMenu();
                                            },
                                      icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
                                      label: const Text('Move Down', style: TextStyle(fontSize: 12)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          const Divider(height: 12, color: RiVibeColors.borderSubtle),
                          _MenuItem(
                            icon: Icons.person_outline_rounded,
                            label: 'Know About Artist',
                            onTap: () => overlayNotifier.openArtistInfo(track.artist, track),
                          ),
                          _MenuItem(
                            icon: Icons.radio_rounded,
                            label: 'Start Song Radio',
                            onTap: () {
                              playerNotifier.startTrackRadio(track);
                              overlayNotifier.closeTrackMenu();
                            },
                          ),
                          _MenuItem(
                            icon: Icons.content_cut_rounded,
                            label: 'Trim Intro / Outro',
                            trailing: Icon(
                              _showTrimControls
                                  ? Icons.keyboard_arrow_down_rounded
                                  : Icons.chevron_right_rounded,
                              size: 18,
                              color: RiVibeColors.textSecondary,
                            ),
                            onTap: () => setState(() => _showTrimControls = !_showTrimControls),
                          ),
                          if (_showTrimControls)
                            _TrackTrimPanel(
                              track: track,
                              onClose: overlayNotifier.closeTrackMenu,
                            ),
                          _MenuItem(
                            icon: Icons.psychology_alt_outlined,
                            label: 'Why This Track?',
                            trailing: Icon(
                              _showMatchWhy
                                  ? Icons.keyboard_arrow_down_rounded
                                  : Icons.chevron_right_rounded,
                              size: 18,
                              color: RiVibeColors.textSecondary,
                            ),
                            onTap: () => setState(() => _showMatchWhy = !_showMatchWhy),
                          ),
                          if (_showMatchWhy)
                            Container(
                              width: double.infinity,
                              margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: elevatedBg,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: RiVibeColors.borderSubtle),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: explainTrackMatch(
                                  track,
                                  libraryState.tasteProfile,
                                  seedTrack: playerState.queue.firstOrNull ?? playerState.currentTrack,
                                  isAutoplay: playerState.autoplayTrackIds.contains(track.id),
                                  energyBias: ref.read(settingsProvider).autoplayEnergyBias,
                                ).map(
                                  (reason) => Padding(
                                    padding: const EdgeInsets.only(bottom: 3),
                                    child: Text(
                                      '• $reason',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: RiVibeColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                ).toList(growable: false),
                              ),
                            ),
                          _MenuItem(
                            icon: Icons.block_rounded,
                            label: 'Never Suggest ${splitArtistNames(track.artist).firstOrNull ?? track.artist}',
                            color: RiVibeColors.coral,
                            onTap: () {
                              final artistName =
                                  splitArtistNames(track.artist).firstOrNull ?? track.artist;
                              libraryNotifier.blockArtist(artistName);
                              if (inQueue) {
                                playerNotifier.removeFromQueue(matchedIdx);
                              }
                              playerNotifier.showToast('Muted "$artistName" from suggestions');
                              overlayNotifier.closeTrackMenu();
                            },
                          ),
                          _MenuItem(
                            icon: Icons.create_new_folder_outlined,
                            label: 'Add to Playlist',
                            trailing: Icon(
                              _showPlaylists
                                  ? Icons.keyboard_arrow_down_rounded
                                  : Icons.chevron_right_rounded,
                              size: 18,
                              color: RiVibeColors.textSecondary,
                            ),
                            onTap: () => setState(() => _showPlaylists = !_showPlaylists),
                          ),
                          if (_showPlaylists)
                            Padding(
                              padding: const EdgeInsets.only(left: 14, right: 6, bottom: 4),
                              child: Column(
                                children: libraryState.playlists
                                    .map(
                                      (pl) => ListTile(
                                        dense: true,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        title: Text(
                                          pl.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 12.5),
                                        ),
                                        onTap: () {
                                          libraryNotifier.addTrackToPlaylist(pl.id, track);
                                          playerNotifier.showToast('Added to "${pl.name}"');
                                          overlayNotifier.closeTrackMenu();
                                        },
                                      ),
                                    )
                                    .toList(),
                              ),
                            ),
                          if (target.onRemoveFromPlaylist != null)
                            _MenuItem(
                              icon: Icons.remove_circle_outline_rounded,
                              label: 'Remove from Playlist',
                              color: RiVibeColors.coral,
                              onTap: () {
                                target.onRemoveFromPlaylist!(track.id);
                                overlayNotifier.closeTrackMenu();
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  ),
),
),
),
);
  }
}

class _TrackTrimPanel extends ConsumerWidget {
  const _TrackTrimPanel({required this.track, required this.onClose});

  final Track track;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trim = ref.watch(settingsProvider.select((s) => s.trackTrims[track.id])) ??
        const TrackTrimRange();
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final playerNotifier = ref.read(playerProvider.notifier);
    final maxDur = (track.durationSec > 10 ? track.durationSec : 180).toDouble();
    final startVal = trim.startSec.clamp(0.0, maxDur - 5.0);
    final endVal = trim.endSec > startVal + 2.0 ? trim.endSec.clamp(startVal + 2.0, maxDur) : maxDur;

    final pureBlack = ref.watch(settingsProvider.select((s) => s.pureBlackOled));
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: pureBlack ? const Color(0xFF0A0A0D) : RiVibeColors.bgElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: RiVibeColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Range: ${formatDuration(startVal)} – ${endVal < maxDur - 0.5 ? formatDuration(endVal) : "End"}',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              if (trim.isActive)
                TextButton(
                  onPressed: () {
                    settingsNotifier.setTrackTrim(track.id, null);
                    playerNotifier.showToast('Cleared trim for "${track.title}"');
                  },
                  child: const Text('Reset', style: TextStyle(fontSize: 11.5)),
                ),
            ],
          ),
          RangeSlider(
            min: 0,
            max: maxDur,
            values: RangeValues(startVal, endVal),
            onChanged: (rv) {
              final nextEnd = rv.end >= maxDur - 0.5 ? 0.0 : rv.end;
              settingsNotifier.setTrackTrim(
                track.id,
                TrackTrimRange(startSec: rv.start, endSec: nextEnd),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final textColor = color ?? RiVibeColors.textPrimary;
    return ListTile(
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Icon(icon, size: 20, color: color ?? RiVibeColors.accentBright),
      title: Text(
        label,
        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: textColor),
      ),
      trailing: trailing,
      onTap: onTap,
    );
  }
}
