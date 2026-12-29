import 'dart:async';
import 'dart:ui' show ImageFilter, LineMetrics;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/dominant_color.dart';
import '../core/format_utils.dart';
import '../core/haptics.dart';
import '../core/lyric_romanizer.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../state/settings_provider.dart';
import 'artwork_image.dart';
import 'jam_host_sheet.dart';
import 'lyric_share_sheet.dart';
import 'queue_list.dart';
import 'swipe_down_dismiss_sheet.dart';

class NowPlayingSheet extends ConsumerStatefulWidget {
  const NowPlayingSheet({super.key});

  @override
  ConsumerState<NowPlayingSheet> createState() => _NowPlayingSheetState();
}

class _NowPlayingSheetState extends ConsumerState<NowPlayingSheet>
    with TickerProviderStateMixin {
  final ValueNotifier<double> _dragYNotifier = ValueNotifier<double>(0);
  final ValueNotifier<double> _dragXNotifier = ValueNotifier<double>(0);
  double _swipeStartX = 0;
  double _swipeTargetX = 0;
  VoidCallback? _pendingSwipeCommit;
  bool _isDraggingY = false;
  bool _isDraggingX = false;
  bool _isDraggingDrawer = false;
  double _drawerDragStartVal = 1.0;
  double _drawerDragStartY = 0;
  bool _lastExpanded = false;
  bool _showBottomSleepMenu = false;
  bool _pullingFromScrollTop = false;
  double _scrollDragStartY = 0;
  DateTime _pointerDownAt = DateTime.fromMillisecondsSinceEpoch(0);

  late final AnimationController _drawerController;

  @override
  void initState() {
    super.initState();
    _drawerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      value: ref.read(overlayProvider).nowPlayingExpanded ? 1.0 : 0.0,
    );
  }
  late final AnimationController _swipeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 145),
  )
    ..addListener(() {
      final t = Curves.easeOutCubic.transform(_swipeController.value);
      _dragXNotifier.value = _swipeStartX + (_swipeTargetX - _swipeStartX) * t;
    })
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        final commit = _pendingSwipeCommit;
        _pendingSwipeCommit = null;
        if (commit != null) {
          commit();
          _dragXNotifier.value = 0;
        }
      }
    });

  final ScrollController _queueScrollController = ScrollController();
  final ScrollController _lyricsScrollController = ScrollController();

  void _animateSwipeTo(double targetX, {VoidCallback? onComplete}) {
    _pendingSwipeCommit = onComplete;
    _swipeStartX = _dragXNotifier.value;
    _swipeTargetX = targetX;
    if ((_swipeTargetX - _swipeStartX).abs() < 0.5) {
      final commit = _pendingSwipeCommit;
      _pendingSwipeCommit = null;
      commit?.call();
      _dragXNotifier.value = commit != null ? 0 : targetX;
      return;
    }
    _swipeController.forward(from: 0);
  }

  Widget _buildDissolvedCover(Track coverTrack) {
    return RepaintBoundary(
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.0, 0.08, 0.20, 0.34, 0.56, 0.72, 0.87, 1.0],
          colors: [
            Color(0x00FFFFFF),
            Color(0x2EFFFFFF),
            Color(0x9EFFFFFF),
            Color(0xFFFFFFFF),
            Color(0xFFFFFFFF),
            Color(0xB3FFFFFF),
            Color(0x38FFFFFF),
            Color(0x00FFFFFF),
          ],
        ).createShader(rect),
        child: ArtworkImage(
          src: coverTrack.artworkUrl,
          youtubeVideoId: coverTrack.youtubeVideoId,
          fit: BoxFit.cover,
          keepPreviousImage: true,
          maxCacheDimension: 1080,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _dragYNotifier.dispose();
    _dragXNotifier.dispose();
    _swipeController.dispose();
    _drawerController.dispose();
    _queueScrollController.dispose();
    _lyricsScrollController.dispose();
    super.dispose();
  }

  void _openMenuDialog(
    BuildContext context,
    Track track,
    List<Playlist> playlists,
  ) {
    final overlayNotifier = ref.read(overlayProvider.notifier);
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final playerNotifier = ref.read(playerProvider.notifier);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0E121B),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
      ),
      builder: (ctx) => Consumer(
        builder: (ctx, modalRef, _) {
          final currentPlayer = modalRef.watch(
            playerProvider.select(
              (s) => (infiniteRadio: s.infiniteRadio, sleepTimerMode: s.sleepTimerMode),
            ),
          );
          final audioTuning = modalRef.watch(
            settingsProvider.select(
              (s) => (
                speed: s.playbackSpeed,
                pitch: s.pitchSemitones,
                preset: s.activePreset,
                pinnedPreset: s.trackAudioPresets[track.id],
              ),
            ),
          );
          final settingsNotifier = modalRef.read(settingsProvider.notifier);

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.84,
              ),
              child: SwipeDownDismissSheet(
                onDismiss: () => Navigator.of(ctx).pop(),
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'ADD TO PLAYLIST',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: RiVibeColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (playlists.length <= 4)
                        ...playlists.map(
                          (pl) => ListTile(
                            dense: true,
                            title: Text(pl.name, style: const TextStyle(fontSize: 13)),
                            onTap: () {
                              libraryNotifier.addTrackToPlaylist(pl.id, track);
                              playerNotifier.showToast('Added to "${pl.name}"');
                              Navigator.pop(ctx);
                            },
                          ),
                        )
                      else
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 160),
                          child: ListView(
                            shrinkWrap: true,
                            physics: const ClampingScrollPhysics(),
                            children: playlists
                                .map(
                                  (pl) => ListTile(
                                    dense: true,
                                    title: Text(pl.name, style: const TextStyle(fontSize: 13)),
                                    onTap: () {
                                      libraryNotifier.addTrackToPlaylist(pl.id, track);
                                      playerNotifier.showToast('Added to "${pl.name}"');
                                      Navigator.pop(ctx);
                                    },
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                    const Divider(color: RiVibeColors.borderSubtle),
                    SwitchListTile.adaptive(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Autoplay similar',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                      ),
                      value: currentPlayer.infiniteRadio,
                      activeTrackColor: RiVibeColors.accent,
                      onChanged: playerNotifier.setInfiniteRadio,
                    ),
                    const Divider(color: RiVibeColors.borderSubtle),
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Icon(Icons.auto_fix_high_rounded, size: 15, color: RiVibeColors.accentBright),
                          SizedBox(width: 6),
                          Text(
                            'AUDIO FX PRESET',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                              color: RiVibeColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: AudioEffectPreset.values.map((preset) {
                        final effectivePreset = audioTuning.pinnedPreset ?? audioTuning.preset;
                        final selected = effectivePreset == preset;
                        return ChoiceChip(
                          label: Text(preset.label, style: const TextStyle(fontSize: 11.5)),
                          selected: selected,
                          selectedColor: RiVibeColors.accent,
                          onSelected: (_) {
                            settingsNotifier.applyAudioPreset(preset);
                            if (audioTuning.pinnedPreset != null) {
                              settingsNotifier.setTrackAudioPreset(track.id, preset);
                            }
                          },
                        );
                      }).toList(growable: false),
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                        onPressed: () {
                          final isPinned = audioTuning.pinnedPreset != null;
                          settingsNotifier.setTrackAudioPreset(
                            track.id,
                            isPinned ? null : audioTuning.preset,
                          );
                        },
                        icon: Icon(
                          audioTuning.pinnedPreset != null ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                          size: 15,
                          color: RiVibeColors.accentBright,
                        ),
                        label: Text(
                          audioTuning.pinnedPreset != null
                              ? 'Pinned "${audioTuning.pinnedPreset!.label}" to this song'
                              : 'Pin preset specifically for this song',
                          style: const TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
                        ),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Icon(Icons.speed_rounded, size: 15, color: RiVibeColors.accentBright),
                          SizedBox(width: 6),
                          Text(
                            'PLAYBACK SPEED & PITCH',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                              color: RiVibeColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [0.75, 1.0, 1.25, 1.5].map((speedOpt) {
                        final selected = (audioTuning.speed - speedOpt).abs() < 0.01;
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => settingsNotifier.setPlaybackSpeed(speedOpt),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: selected ? RiVibeColors.accent : RiVibeColors.bgElevated,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  '${speedOpt}x',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: selected ? Colors.white : RiVibeColors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Text(
                          'Pitch shift',
                          style: TextStyle(fontSize: 12.5, color: RiVibeColors.textSecondary),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Decrease pitch',
                          visualDensity: VisualDensity.compact,
                          onPressed: audioTuning.pitch > -6
                              ? () => settingsNotifier.setPitchSemitones(audioTuning.pitch - 1)
                              : null,
                          icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => settingsNotifier.setPitchSemitones(0),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: RiVibeColors.bgElevated,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${audioTuning.pitch > 0 ? '+${audioTuning.pitch}' : '${audioTuning.pitch}'} st',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Increase pitch',
                          visualDensity: VisualDensity.compact,
                          onPressed: audioTuning.pitch < 6
                              ? () => settingsNotifier.setPitchSemitones(audioTuning.pitch + 1)
                              : null,
                          icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
                        ),
                      ],
                    ),
                    const Divider(color: RiVibeColors.borderSubtle),
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Icon(Icons.dark_mode_rounded, size: 15, color: RiVibeColors.accentBright),
                          SizedBox(width: 6),
                          Text(
                            'SLEEP TIMER',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                              color: RiVibeColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: SleepTimerMode.values.map((mode) {
                        final selected = currentPlayer.sleepTimerMode == mode;
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () {
                                playerNotifier.setSleepTimer(mode);
                                Navigator.pop(ctx);
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: selected ? RiVibeColors.accent : RiVibeColors.bgElevated,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  mode.label,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: selected ? Colors.white : RiVibeColors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.person_outline_rounded, color: RiVibeColors.accentBright),
                      title: Text('Know about ${track.artist}', style: const TextStyle(fontSize: 13)),
                      onTap: () {
                        Navigator.pop(ctx);
                        overlayNotifier.openArtistInfo(track.artist, track);
                      },
                    ),
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.group_add_rounded, color: RiVibeColors.accentBright),
                      title: const Text('Host Shared Jam Queue', style: TextStyle(fontSize: 13)),
                      onTap: () {
                        Navigator.pop(ctx);
                        showJamHostSheet(context);
                      },
                    ),
                  ],
                ),
              ),
              ),
            ),
          );
        },
      ),
    );
  }

  double _drawerHeight(double screenH, double safeTop) =>
      (screenH - (safeTop + 48)).clamp(200.0, screenH);

  void _startDrawerDrag(
    double globalDy, {
    bool dismissSleepMenu = false,
    OverlayNotifier? selectQueueNotifier,
  }) {
    _drawerController.stop();
    _isDraggingDrawer = true;
    _drawerDragStartVal = _drawerController.value;
    _drawerDragStartY = globalDy;
    if (dismissSleepMenu && _showBottomSleepMenu) {
      setState(() => _showBottomSleepMenu = false);
    }
    selectQueueNotifier?.setNowPlayingTab('queue');
  }

  void _updateDrawerDrag(double globalDy, double drawerH) {
    if (!_isDraggingDrawer) return;
    final delta = _drawerDragStartY - globalDy;
    _drawerController.value = (_drawerDragStartVal + delta / drawerH).clamp(0.0, 1.0);
  }

  void _endDrawerDrag({
    required double velocity,
    required double drawerH,
    required bool opening,
    required OverlayNotifier overlayNotifier,
  }) {
    _isDraggingDrawer = false;
    if (opening) {
      final draggedPx = (_drawerController.value - _drawerDragStartVal) * drawerH;
      final shouldOpen =
          draggedPx >= 52 || _drawerController.value >= 0.22 || (velocity < -320 && draggedPx >= 10);
      if (shouldOpen) {
        _lastExpanded = true;
        overlayNotifier.setNowPlayingTab('queue');
        overlayNotifier.setNowPlayingExpanded(true);
        _drawerController.animateTo(1.0, curve: Curves.easeOutCubic);
      } else {
        _lastExpanded = false;
        _drawerController.animateTo(0.0, curve: Curves.easeOutCubic);
      }
      return;
    }

    final draggedPx = (_drawerDragStartVal - _drawerController.value) * drawerH;
    final shouldClose = draggedPx >= 72 || (velocity > 450 && draggedPx >= 16);
    if (shouldClose) {
      _lastExpanded = false;
      overlayNotifier.setNowPlayingExpanded(false);
      _drawerController.animateTo(0.0, curve: Curves.easeOutCubic);
    } else {
      _drawerController.animateTo(1.0, curve: Curves.easeOutCubic);
    }
  }

  void _cancelDrawerDrag(bool expanded) {
    _isDraggingDrawer = false;
    _drawerController.animateTo(
      expanded ? 1.0 : 0.0,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      overlayProvider.select((s) => s.nowPlayingExpanded),
      (previous, next) {
        if (_isDraggingDrawer || _lastExpanded == next) return;
        _lastExpanded = next;
        _drawerController.animateTo(
          next ? 1.0 : 0.0,
          curve: Curves.easeOutCubic,
        );
      },
    );
    final overlaySlice = ref.watch(
      overlayProvider.select(
        (s) => (
          nowPlayingOpen: s.nowPlayingOpen,
          nowPlayingExpanded: s.nowPlayingExpanded,
          nowPlayingTab: s.nowPlayingTab,
        ),
      ),
    );
    final playerSlice = ref.watch(
      playerProvider.select(
        (s) {
          final q = s.queue;
          final idx = s.queueIndex;
          final hasPrev = idx > 0 || s.repeatMode == RepeatMode.all;
          final prevTrack = (q.length > 1 && hasPrev)
              ? q[idx > 0 ? idx - 1 : q.length - 1]
              : null;
          final nextTrack = (q.length > 1 && (idx + 1 < q.length || s.repeatMode == RepeatMode.all))
              ? q[(idx + 1) % q.length]
              : null;
          return (
            currentTrack: s.currentTrack,
            prevAdjacentTrack: prevTrack,
            nextAdjacentTrack: nextTrack,
            activeTint: s.activeTint,
            isPlaying: s.isPlaying,
            shuffle: s.shuffle,
            repeatMode: s.repeatMode,
            infiniteRadio: s.infiniteRadio,
            sleepTimerMode: s.sleepTimerMode,
            queueLength: q.length,
          );
        },
      ),
    );
    final track = playerSlice.currentTrack;
    if (track == null) return const SizedBox.shrink();

    final liked = ref.watch(
      libraryProvider.select((s) => s.tasteProfile.likedTrackIds.contains(track.id)),
    );
    final playlists = ref.watch(libraryProvider.select((s) => s.playlists));
    final playerNotifier = ref.read(playerProvider.notifier);
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    final isOpen = overlaySlice.nowPlayingOpen;
    final expanded = overlaySlice.nowPlayingExpanded;
    final activeTab = overlaySlice.nowPlayingTab;
    final dynamicTint = ref.watch(settingsProvider.select((s) => s.dynamicAlbumTint));
    final audioQuality = ref.watch(settingsProvider.select((s) => s.audioQuality));
    final tint = dynamicTint ? playerSlice.activeTint : obsidianDefaultTint;
    final screenW = MediaQuery.sizeOf(context).width;
    final screenH = MediaQuery.sizeOf(context).height;
    final isLandscape = screenW >= 680 && screenW > screenH;
    final safeTop = MediaQuery.viewPaddingOf(context).top;
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final slideSpan = (screenW * 0.72).clamp(240.0, 360.0);
    final formatBadge = formatBadgeLabelForTrack(track, audioQuality);
    // Keep the full-screen Player UI on its original rich album-tinted obsidian
    // canvas even when Pure Black OLED is enabled for the rest of the app.
    final sheetSurface = tint.deepSurface;
    final currentCover = _buildDissolvedCover(track);
    final prevCover = playerSlice.prevAdjacentTrack != null
        ? _buildDissolvedCover(playerSlice.prevAdjacentTrack!)
        : null;
    final nextCover = playerSlice.nextAdjacentTrack != null
        ? _buildDissolvedCover(playerSlice.nextAdjacentTrack!)
        : null;

    return RepaintBoundary(
      child: IgnorePointer(
        ignoring: !isOpen,
        child: AnimatedSlide(
          offset: isOpen ? Offset.zero : const Offset(0, 1),
          duration: disableAnimations ? Duration.zero : const Duration(milliseconds: 340),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: isOpen ? 1.0 : 0.0,
            duration: disableAnimations ? Duration.zero : const Duration(milliseconds: 280),
            child: ValueListenableBuilder<double>(
              valueListenable: _dragYNotifier,
              builder: (context, dragY, child) {
                final dragOpacity = dragY > 0 ? (1.0 - dragY / 620.0).clamp(0.45, 1.0) : 1.0;
                return Opacity(
                  opacity: dragOpacity,
                  child: Transform.translate(
                    offset: Offset(0, dragY),
                    child: child,
                  ),
                );
              },
              child: Material(
                color: sheetSurface,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Ambient Synced Surface Backdrop Behind Artwork & Controls
                    Positioned.fill(
                      child: AnimatedContainer(
                        duration: disableAnimations
                            ? Duration.zero
                            : const Duration(milliseconds: 650),
                        curve: Curves.easeOut,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0.0, 0.34, 0.70, 1.0],
                            colors: [
                              sheetSurface,
                              Color.lerp(
                                    sheetSurface,
                                    tint.glowColor,
                                    (playerSlice.isPlaying && dynamicTint) ? 0.28 : 0.14,
                                  ) ??
                                  sheetSurface,
                              sheetSurface,
                              sheetSurface,
                            ],
                          ),
                        ),
                      ),
                    ),

                    // Seamless Spotify-Style Artwork Carousel (Portrait only; Landscape uses split pane)
                    if (!isLandscape)
                      Positioned(
                        top: safeTop * 0.35,
                        left: 0,
                        right: 0,
                        bottom: 248 + safeBottom,
                        child: ValueListenableBuilder<double>(
                          valueListenable: _dragXNotifier,
                          builder: (context, dragX, _) {
                            final progress = (dragX.abs() / slideSpan).clamp(0.0, 1.0);
                            final activeOpacity = (1.0 - progress).clamp(0.0, 1.0);
                            final activeScale = 1.0 - progress * 0.06;
                            final incomingCover =
                                dragX < 0 ? nextCover : (dragX > 0 ? prevCover : null);
                            final incomingDx = dragX < 0 ? dragX + slideSpan : dragX - slideSpan;
                            final incomingScale = 0.94 + progress * 0.06;

                            return Stack(
                              fit: StackFit.expand,
                              children: [
                                if (incomingCover != null && progress > 0.005)
                                  Opacity(
                                    opacity: progress,
                                    child: Transform.translate(
                                      offset: Offset(incomingDx, 0),
                                      child: Transform.scale(
                                        scale: incomingScale,
                                        child: incomingCover,
                                      ),
                                    ),
                                  ),
                                Opacity(
                                  opacity: activeOpacity,
                                  child: Transform.translate(
                                    offset: Offset(dragX, 0),
                                    child: Transform.scale(
                                      scale: activeScale,
                                      child: currentCover,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),

                    // Soft Upper Shade Sync Veil Under Status & Pill Bar
                    if (!isLandscape)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: safeTop + 96,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: const [0.0, 0.42, 1.0],
                                colors: [
                                  sheetSurface.withValues(alpha: 0.84),
                                  sheetSurface.withValues(alpha: 0.38),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                    if (isLandscape)
                      SafeArea(
                        key: const ValueKey('now-playing-landscape-split'),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                          child: Row(
                            children: [
                              // Left Pane: Controls + Framed Artwork + Format Badge
                              Expanded(
                                flex: 48,
                                child: Column(
                                  children: [
                                    Row(
                                      children: [
                                        _FrostedIconButton(
                                          tooltip: 'Close now playing',
                                          icon: Icons.keyboard_arrow_down_rounded,
                                          onTap: () {
                                            RiVibeHaptics.light();
                                            overlayNotifier.closeNowPlaying();
                                          },
                                        ),
                                        const SizedBox(width: 8),
                                        _AudioFormatBadge(
                                          label: formatBadge,
                                          accentColor: tint.accentColor,
                                        ),
                                        const Spacer(),
                                        _FrostedIconButton(
                                          tooltip: 'Build radio queue from track',
                                          icon: Icons.radio_rounded,
                                          onTap: () {
                                            RiVibeHaptics.light();
                                            playerNotifier.startTrackRadio(track);
                                          },
                                        ),
                                        const SizedBox(width: 8),
                                        _FrostedIconButton(
                                          tooltip: 'Playlist options',
                                          icon: Icons.more_horiz_rounded,
                                          badgeActive:
                                              playerSlice.sleepTimerMode != SleepTimerMode.off,
                                          onTap: () => _openMenuDialog(context, track, playlists),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Expanded(
                                      child: Center(
                                        child: AspectRatio(
                                          aspectRatio: 1,
                                          child: Container(
                                            decoration: BoxDecoration(
                                              borderRadius: BorderRadius.circular(20),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black.withValues(alpha: 0.55),
                                                  blurRadius: 30,
                                                  offset: const Offset(0, 12),
                                                ),
                                              ],
                                            ),
                                            child: ArtworkImage(
                                              src: track.artworkUrl,
                                              youtubeVideoId: track.youtubeVideoId,
                                              borderRadius: BorderRadius.circular(20),
                                              keepPreviousImage: true,
                                              maxCacheDimension: 720,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                track.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 19,
                                                  fontWeight: FontWeight.w700,
                                                  color: RiVibeColors.textPrimary,
                                                ),
                                              ),
                                              InkWell(
                                                onTap: () => overlayNotifier.openArtistInfo(
                                                  track.artist,
                                                  track,
                                                ),
                                                child: Text(
                                                  track.artist,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 13.5,
                                                    color: Color(0xD1F4F5F7),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        _FrostedSquircleButton(
                                          tooltip: liked ? 'Unlike track' : 'Like track',
                                          backgroundColor: liked ? tint.cardBg : null,
                                          borderColor: liked ? tint.cardBorder : null,
                                          onTap: () {
                                            RiVibeHaptics.selection();
                                            libraryNotifier.toggleLike(track);
                                          },
                                          child: Icon(
                                            liked
                                                ? Icons.favorite_rounded
                                                : Icons.favorite_border_rounded,
                                            size: 20,
                                            color: liked
                                                ? tint.subtextColor
                                                : RiVibeColors.textPrimary,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    const _NowPlayingSeekSection(),
                                    const SizedBox(height: 8),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        _TransportIconButton(
                                          tooltip: 'Toggle shuffle',
                                          icon: Icons.shuffle_rounded,
                                          active: playerSlice.shuffle,
                                          activeBg: tint.cardBg,
                                          activeBorder: tint.cardBorder,
                                          activeColor: tint.subtextColor,
                                          onTap: () {
                                            RiVibeHaptics.selection();
                                            playerNotifier.toggleShuffle();
                                          },
                                        ),
                                        _TransportIconButton(
                                          tooltip: 'Previous',
                                          icon: Icons.skip_previous_rounded,
                                          size: 26,
                                          boxSize: 44,
                                          bgOpacity: 0.08,
                                          onTap: () {
                                            RiVibeHaptics.light();
                                            playerNotifier.prevTrack();
                                          },
                                        ),
                                        InkWell(
                                          customBorder: const CircleBorder(),
                                          onTap: () {
                                            RiVibeHaptics.medium();
                                            playerNotifier.togglePlay();
                                          },
                                          child: Container(
                                            width: 54,
                                            height: 54,
                                            decoration: const BoxDecoration(
                                              color: RiVibeColors.textPrimary,
                                              shape: BoxShape.circle,
                                            ),
                                            alignment: Alignment.center,
                                            child: Icon(
                                              playerSlice.isPlaying
                                                  ? Icons.pause_rounded
                                                  : Icons.play_arrow_rounded,
                                              color: RiVibeColors.bgCanvas,
                                              size: 28,
                                            ),
                                          ),
                                        ),
                                        _TransportIconButton(
                                          tooltip: 'Next',
                                          icon: Icons.skip_next_rounded,
                                          size: 26,
                                          boxSize: 44,
                                          bgOpacity: 0.08,
                                          onTap: () {
                                            RiVibeHaptics.light();
                                            playerNotifier.nextTrack(userSkipped: true);
                                          },
                                        ),
                                        _TransportIconButton(
                                          tooltip:
                                              'Repeat mode: ${playerSlice.repeatMode.name}',
                                          icon: playerSlice.repeatMode == RepeatMode.one
                                              ? Icons.repeat_one_rounded
                                              : Icons.repeat_rounded,
                                          active: playerSlice.repeatMode != RepeatMode.off,
                                          activeBg: tint.cardBg,
                                          activeBorder: tint.cardBorder,
                                          activeColor: tint.subtextColor,
                                          onTap: () {
                                            RiVibeHaptics.selection();
                                            playerNotifier.cycleRepeatMode();
                                          },
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 18),
                              // Right Pane: Always-Visible Up Next / Glow Lyrics Panel
                              Expanded(
                                flex: 52,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: tint.drawerSurface.withValues(alpha: 0.90),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.09),
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Column(
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
                                        child: Row(
                                          children: [
                                            _DrawerTabPill(
                                              icon: Icons.queue_music_rounded,
                                              label: 'Up Next (${playerSlice.queueLength})',
                                              selected: activeTab == 'queue',
                                              onTap: () {
                                                RiVibeHaptics.selection();
                                                overlayNotifier.setNowPlayingTab('queue');
                                              },
                                            ),
                                            const SizedBox(width: 8),
                                            _DrawerTabPill(
                                              icon: Icons.mic_rounded,
                                              label: 'Lyrics',
                                              selected: activeTab == 'lyrics',
                                              onTap: () {
                                                RiVibeHaptics.selection();
                                                overlayNotifier.setNowPlayingTab('lyrics');
                                              },
                                            ),
                                            const Spacer(),
                                            if (activeTab == 'queue' &&
                                                playerSlice.queueLength > 1)
                                              TextButton.icon(
                                                onPressed: playerNotifier.clearUpcomingQueue,
                                                style: TextButton.styleFrom(
                                                  padding: const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 6,
                                                  ),
                                                  minimumSize: Size.zero,
                                                  backgroundColor:
                                                      Colors.white.withValues(alpha: 0.06),
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius: BorderRadius.circular(10),
                                                  ),
                                                ),
                                                icon: const Icon(
                                                  Icons.delete_outline_rounded,
                                                  size: 14,
                                                  color: RiVibeColors.textSecondary,
                                                ),
                                                label: const Text(
                                                  'Clear',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    color: RiVibeColors.textSecondary,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      const Divider(height: 1, color: RiVibeColors.borderSubtle),
                                      Expanded(
                                        child: AnimatedSwitcher(
                                          duration: disableAnimations
                                              ? Duration.zero
                                              : const Duration(milliseconds: 220),
                                          child: activeTab == 'queue'
                                              ? QueueList(
                                                  key: const ValueKey('ls-queue-tab'),
                                                  scrollController: _queueScrollController,
                                                )
                                              : _LyricsBody(
                                                  key: const ValueKey('ls-lyrics-tab'),
                                                  scrollController: _lyricsScrollController,
                                                ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      // Primary Foreground Shell & 120fps Gesture Surface (Portrait)
                      Semantics(
                        container: true,
                        label: 'Now playing controls',
                        customSemanticsActions: {
                          const CustomSemanticsAction(label: 'Close now playing'):
                              overlayNotifier.closeNowPlaying,
                          const CustomSemanticsAction(label: 'Next track'):
                              () => playerNotifier.nextTrack(userSkipped: true),
                          const CustomSemanticsAction(label: 'Previous track'):
                              () => playerNotifier.prevTrack(forcePrevious: true),
                          const CustomSemanticsAction(label: 'Open up next queue'): () {
                            overlayNotifier.setNowPlayingTab('queue');
                            overlayNotifier.setNowPlayingExpanded(true);
                          },
                          const CustomSemanticsAction(label: 'Open lyrics'): () {
                            overlayNotifier.setNowPlayingTab('lyrics');
                            overlayNotifier.setNowPlayingExpanded(true);
                          },
                        },
                        child: GestureDetector(
                      key: const ValueKey('now-playing-gesture-area'),
                      behavior: HitTestBehavior.translucent,
                      onVerticalDragStart: expanded
                          ? null
                          : (_) {
                              _isDraggingY = true;
                              _dragYNotifier.value = 0;
                            },
                      onVerticalDragUpdate: expanded
                          ? null
                          : (d) {
                              if (!_isDraggingY) return;
                              _dragYNotifier.value =
                                  (_dragYNotifier.value + d.delta.dy).clamp(0.0, screenH);
                            },
                      onVerticalDragEnd: expanded
                          ? null
                          : (d) {
                              final v = d.primaryVelocity ?? 0;
                              final dragY = _dragYNotifier.value;
                              final shouldClose = dragY >= 72 || (v > 380 && dragY >= 16);
                              _isDraggingY = false;
                              _dragYNotifier.value = 0;
                              if (shouldClose) overlayNotifier.closeNowPlaying();
                            },
                      onVerticalDragCancel: () {
                        _isDraggingY = false;
                        _dragYNotifier.value = 0;
                      },
                      onHorizontalDragStart: expanded
                          ? null
                          : (_) {
                              _swipeController.stop();
                              final commit = _pendingSwipeCommit;
                              _pendingSwipeCommit = null;
                              if (commit != null) {
                                commit();
                                _dragXNotifier.value = 0;
                              }
                              _isDraggingX = true;
                            },
                      onHorizontalDragUpdate: expanded
                          ? null
                          : (d) {
                              if (!_isDraggingX) return;
                              _dragXNotifier.value =
                                  (_dragXNotifier.value + d.delta.dx).clamp(-slideSpan, slideSpan);
                            },
                      onHorizontalDragEnd: expanded
                          ? null
                          : (d) {
                              _isDraggingX = false;
                              final v = d.primaryVelocity ?? 0;
                              final deltaX = _dragXNotifier.value;
                              if (v < -180 || deltaX < -52) {
                                // Swipe Left -> Next track sliding in from right
                                _animateSwipeTo(
                                  -slideSpan,
                                  onComplete: () => playerNotifier.nextTrack(userSkipped: true),
                                );
                              } else if (v > 180 || deltaX > 52) {
                                // Swipe Right -> Previous track if available, otherwise restart cleanly
                                if (playerSlice.prevAdjacentTrack == null) {
                                  _animateSwipeTo(0);
                                  playerNotifier.prevTrack(forcePrevious: true);
                                } else {
                                  _animateSwipeTo(
                                    slideSpan,
                                    onComplete: () => playerNotifier.prevTrack(forcePrevious: true),
                                  );
                                }
                              } else {
                                _animateSwipeTo(0);
                              }
                            },
                      onHorizontalDragCancel: () {
                        _isDraggingX = false;
                        _animateSwipeTo(0);
                      },
                      child: Column(
                        children: [
                          // Top Floating Bar
                          Padding(
                            padding: EdgeInsets.fromLTRB(16, safeTop + 4, 16, 4),
                            child: Row(
                              children: [
                                _FrostedIconButton(
                                  tooltip: 'Close now playing',
                                  icon: Icons.keyboard_arrow_down_rounded,
                                  onTap: overlayNotifier.closeNowPlaying,
                                ),
                                Expanded(
                                  child: Center(
                                    child: Container(
                                      constraints: const BoxConstraints(maxWidth: 220),
                                      padding:
                                          const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                                      decoration: BoxDecoration(
                                        color: const Color(0x940E121B),
                                        borderRadius: BorderRadius.circular(999),
                                        border:
                                            Border.all(color: Colors.white.withValues(alpha: 0.14)),
                                      ),
                                      child: Text(
                                        track.album.isNotEmpty ? track.album : 'Now Playing',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: RiVibeColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                _FrostedIconButton(
                                  tooltip: 'Playlist options',
                                  icon: Icons.more_horiz_rounded,
                                  badgeActive: playerSlice.sleepTimerMode != SleepTimerMode.off,
                                  onTap: () => _openMenuDialog(
                                    context,
                                    track,
                                    playlists,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const Expanded(child: SizedBox.expand()),

                          // Title, Artist, Stacked Radio Above Like, Seekbar & Transport
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                'PLAYING FROM · ${(track.album.isNotEmpty ? track.album : 'Single').toUpperCase()}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w600,
                                                  letterSpacing: 1.2,
                                                  color: Color(0xB3F4F5F7),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            _AudioFormatBadge(
                                              label: formatBadge,
                                              accentColor: tint.accentColor,
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          track.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 26,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: -0.5,
                                            height: 1.15,
                                            color: RiVibeColors.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        InkWell(
                                          onTap: () =>
                                              overlayNotifier.openArtistInfo(track.artist, track),
                                          child: Text(
                                            track.artist,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              color: Color(0xD1F4F5F7),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  // Stacked Radio Icon Directly Above Like Heart Button
                                  Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _FrostedSquircleButton(
                                        tooltip: 'Build radio queue from track',
                                        onTap: () {
                                          RiVibeHaptics.light();
                                          playerNotifier.startTrackRadio(track);
                                        },
                                        child: Icon(
                                          Icons.radio_rounded,
                                          size: 20,
                                          color: tint.accentColor,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      _FrostedSquircleButton(
                                        tooltip: liked ? 'Unlike track' : 'Like track',
                                        backgroundColor: liked ? tint.cardBg : null,
                                        borderColor: liked ? tint.cardBorder : null,
                                        onTap: () {
                                          RiVibeHaptics.selection();
                                          libraryNotifier.toggleLike(track);
                                        },
                                        child: Icon(
                                          liked
                                              ? Icons.favorite_rounded
                                              : Icons.favorite_border_rounded,
                                          size: 20,
                                          color: liked ? tint.subtextColor : RiVibeColors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),

                              // Dedicated vertical swipe-up zone directly above the SeekBar
                              GestureDetector(
                                key: const ValueKey('now-playing-seekbar-swipe-zone'),
                                behavior: HitTestBehavior.opaque,
                                onVerticalDragStart: expanded
                                    ? null
                                    : (d) => _startDrawerDrag(
                                          d.globalPosition.dy,
                                          dismissSleepMenu: true,
                                          selectQueueNotifier: overlayNotifier,
                                        ),
                                onVerticalDragUpdate: expanded
                                    ? null
                                    : (d) => _updateDrawerDrag(
                                          d.globalPosition.dy,
                                          _drawerHeight(screenH, safeTop),
                                        ),
                                onVerticalDragEnd: expanded
                                    ? null
                                    : (d) => _endDrawerDrag(
                                          velocity: d.primaryVelocity ?? 0,
                                          drawerH: _drawerHeight(screenH, safeTop),
                                          opening: true,
                                          overlayNotifier: overlayNotifier,
                                        ),
                                onVerticalDragCancel: expanded
                                    ? null
                                    : () => _cancelDrawerDrag(expanded),
                                child: const SizedBox(
                                  width: double.infinity,
                                  height: 22,
                                ),
                              ),

                              // Album-Synced Seek Slider & Timestamps (isolated from parent ticks)
                              const _NowPlayingSeekSection(),

                              const SizedBox(height: 12),

                              // Transport Controls
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  _TransportIconButton(
                                    tooltip: 'Toggle shuffle',
                                    icon: Icons.shuffle_rounded,
                                    active: playerSlice.shuffle,
                                    activeBg: tint.cardBg,
                                    activeBorder: tint.cardBorder,
                                    activeColor: tint.subtextColor,
                                    onTap: () {
                                      RiVibeHaptics.selection();
                                      playerNotifier.toggleShuffle();
                                    },
                                  ),
                                  _TransportIconButton(
                                    tooltip: 'Previous',
                                    icon: Icons.skip_previous_rounded,
                                    size: 28,
                                    boxSize: 48,
                                    bgOpacity: 0.08,
                                    onTap: () {
                                      RiVibeHaptics.light();
                                      playerNotifier.prevTrack();
                                    },
                                  ),
                                  InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: () {
                                      RiVibeHaptics.medium();
                                      playerNotifier.togglePlay();
                                    },
                                    child: Container(
                                      width: 64,
                                      height: 64,
                                      decoration: BoxDecoration(
                                        color: RiVibeColors.textPrimary,
                                        shape: BoxShape.circle,
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(alpha: 0.45),
                                            blurRadius: 24,
                                            offset: const Offset(0, 10),
                                          ),
                                        ],
                                      ),
                                      alignment: Alignment.center,
                                      child: Icon(
                                        playerSlice.isPlaying
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                        color: RiVibeColors.bgCanvas,
                                        size: 32,
                                      ),
                                    ),
                                  ),
                                  _TransportIconButton(
                                    tooltip: 'Next',
                                    icon: Icons.skip_next_rounded,
                                    size: 28,
                                    boxSize: 48,
                                    bgOpacity: 0.08,
                                    onTap: () {
                                      RiVibeHaptics.light();
                                      playerNotifier.nextTrack(userSkipped: true);
                                    },
                                  ),
                                  _TransportIconButton(
                                    tooltip: 'Repeat mode: ${playerSlice.repeatMode.name}',
                                    icon: playerSlice.repeatMode == RepeatMode.one
                                        ? Icons.repeat_one_rounded
                                        : Icons.repeat_rounded,
                                    active: playerSlice.repeatMode != RepeatMode.off,
                                    activeBg: tint.cardBg,
                                    activeBorder: tint.cardBorder,
                                    activeColor: tint.subtextColor,
                                    onTap: () {
                                      RiVibeHaptics.selection();
                                      playerNotifier.cycleRepeatMode();
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 10),

                        // Minimal 3-Action Bottom Bar (Queue · Moon Sleep Timer · Lyrics)
                        // Transparent + RepaintBoundary sits cleanly on the continuous ambient
                        // backdrop gradient so there is no color seam or flicker on transitions.
                        RepaintBoundary(
                          child: Material(
                            key: const ValueKey('now-playing-bottom-bar'),
                            type: MaterialType.transparency,
                            child: Padding(
                            padding: EdgeInsets.fromLTRB(26, 4, 26, safeBottom + 14),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () {
                                    setState(() => _showBottomSleepMenu = false);
                                    overlayNotifier.setNowPlayingTab('queue');
                                    overlayNotifier.setNowPlayingExpanded(true);
                                  },
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.queue_music_rounded,
                                          size: 20,
                                          color: Color(0xD6F4F5F7),
                                        ),
                                        SizedBox(width: 8),
                                        Text(
                                          'Queue',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xD6F4F5F7),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () => setState(
                                    () => _showBottomSleepMenu = !_showBottomSleepMenu,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    child: Row(
                                      children: [
                                        Icon(
                                          playerSlice.sleepTimerMode != SleepTimerMode.off
                                              ? Icons.nightlight_round
                                              : Icons.dark_mode_outlined,
                                          size: 20,
                                          color: playerSlice.sleepTimerMode != SleepTimerMode.off
                                              ? tint.subtextColor
                                              : const Color(0xD6F4F5F7),
                                        ),
                                        if (playerSlice.sleepTimerMode != SleepTimerMode.off) ...[
                                          const SizedBox(width: 4),
                                          Text(
                                            playerSlice.sleepTimerMode.label,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: tint.subtextColor,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                                InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () {
                                    setState(() => _showBottomSleepMenu = false);
                                    overlayNotifier.setNowPlayingTab('lyrics');
                                    overlayNotifier.setNowPlayingExpanded(true);
                                  },
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                    child: Row(
                                      children: [
                                        _LyricsBarsIcon(color: Color(0xD6F4F5F7)),
                                        SizedBox(width: 8),
                                        Text(
                                          'Lyrics',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xD6F4F5F7),
                                          ),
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
                      ],
                    ),
                  ),
                  ),

                  // Inline Album-Synced Sleep Timer Popover
                  if (!isLandscape && _showBottomSleepMenu && !expanded)
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: () => setState(() => _showBottomSleepMenu = false),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: EdgeInsets.only(bottom: safeBottom + 66),
                            child: GestureDetector(
                              onTap: () {},
                              child: Container(
                                width: 224,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: tint.drawerSurface,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(color: tint.cardBorder),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.62),
                                      blurRadius: 34,
                                      offset: const Offset(0, 12),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'SLEEP TIMER',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.0,
                                        color: Color(0x9FF4F5F7),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Row(
                                      children: SleepTimerMode.values.map((mode) {
                                        final selected = playerSlice.sleepTimerMode == mode;
                                        return Expanded(
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 2),
                                            child: InkWell(
                                              borderRadius: BorderRadius.circular(10),
                                              onTap: () {
                                                playerNotifier.setSleepTimer(mode);
                                                setState(() => _showBottomSleepMenu = false);
                                              },
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(vertical: 7),
                                                decoration: BoxDecoration(
                                                  color: selected
                                                      ? tint.cardBg
                                                      : Colors.white.withValues(alpha: 0.08),
                                                  borderRadius: BorderRadius.circular(10),
                                                  border: Border.all(
                                                    color: selected
                                                        ? tint.cardBorder
                                                        : Colors.transparent,
                                                  ),
                                                ),
                                                alignment: Alignment.center,
                                                child: Text(
                                                  mode.label,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: selected
                                                        ? tint.subtextColor
                                                        : const Color(0xC7F4F5F7),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Expanded Queue & Lyrics Bottom Sheet (Smooth 60fps Drag-to-Close from Anywhere in Header or ScrollTop=0)
                  if (!isLandscape)
                    Positioned(
                      top: safeTop + 48,
                      left: 0,
                      right: 0,
                      bottom: 0,
                    child: RepaintBoundary(
                      child: AnimatedBuilder(
                        animation: _drawerController,
                        builder: (context, child) {
                          final val = _drawerController.value;
                          return Offstage(
                            offstage: val == 0.0 && !expanded && !_isDraggingDrawer,
                            child: IgnorePointer(
                              ignoring: !expanded && val < 0.05,
                              child: FractionalTranslation(
                                translation: Offset(0.0, 1.0 - val),
                                child: child,
                              ),
                            ),
                          );
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: tint.drawerSurface,
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                            border: Border(top: BorderSide(color: tint.cardBorder)),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.65),
                                blurRadius: 40,
                                offset: const Offset(0, -14),
                              ),
                            ],
                          ),
                          padding: EdgeInsets.only(bottom: safeBottom),
                          child: Column(
                            children: [
                              // Entire Header Block Supports Smooth Vertical Drag Down to Dismiss
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onVerticalDragStart: (d) => _startDrawerDrag(d.globalPosition.dy),
                                onVerticalDragUpdate: (d) => _updateDrawerDrag(
                                  d.globalPosition.dy,
                                  _drawerHeight(screenH, safeTop),
                                ),
                                onVerticalDragEnd: (d) => _endDrawerDrag(
                                  velocity: d.primaryVelocity ?? 0,
                                  drawerH: _drawerHeight(screenH, safeTop),
                                  opening: false,
                                  overlayNotifier: overlayNotifier,
                                ),
                                onVerticalDragCancel: () => _cancelDrawerDrag(expanded),
                                child: Column(
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.only(top: 10, bottom: 6),
                                          child: Container(
                                            width: 38,
                                            height: 4,
                                            decoration: BoxDecoration(
                                              color: Colors.white.withValues(alpha: 0.30),
                                              borderRadius: BorderRadius.circular(2),
                                            ),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(16, 2, 12, 10),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: SingleChildScrollView(
                                                  scrollDirection: Axis.horizontal,
                                                  child: Row(
                                                    children: [
                                                      _DrawerTabPill(
                                                        icon: Icons.queue_music_rounded,
                                                        label: 'Up Next (${playerSlice.queueLength})',
                                                        selected: activeTab == 'queue',
                                                        onTap: () => overlayNotifier
                                                            .setNowPlayingTab('queue'),
                                                      ),
                                                      const SizedBox(width: 8),
                                                      _DrawerTabPill(
                                                        icon: Icons.mic_rounded,
                                                        label: 'Lyrics',
                                                        selected: activeTab == 'lyrics',
                                                        onTap: () => overlayNotifier
                                                            .setNowPlayingTab('lyrics'),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              if (activeTab == 'queue' && playerSlice.queueLength > 1)
                                                TextButton.icon(
                                                  onPressed: playerNotifier.clearUpcomingQueue,
                                                  style: TextButton.styleFrom(
                                                    padding: const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 6,
                                                    ),
                                                    minimumSize: Size.zero,
                                                    backgroundColor:
                                                        Colors.white.withValues(alpha: 0.06),
                                                    shape: RoundedRectangleBorder(
                                                      borderRadius: BorderRadius.circular(10),
                                                    ),
                                                  ),
                                                  icon: const Icon(
                                                    Icons.delete_outline_rounded,
                                                    size: 14,
                                                    color: RiVibeColors.textSecondary,
                                                  ),
                                                  label: const Text(
                                                    'Clear',
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      color: RiVibeColors.textSecondary,
                                                    ),
                                                  ),
                                                ),
                                              const SizedBox(width: 6),
                                              IconButton(
                                                tooltip: 'Minimize panel',
                                                visualDensity: VisualDensity.compact,
                                                onPressed: () =>
                                                    overlayNotifier.setNowPlayingExpanded(false),
                                                style: IconButton.styleFrom(
                                                  backgroundColor:
                                                      Colors.white.withValues(alpha: 0.06),
                                                ),
                                                icon: const Icon(
                                                  Icons.keyboard_arrow_down_rounded,
                                                  size: 20,
                                                  color: RiVibeColors.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const Divider(height: 1, color: RiVibeColors.borderSubtle),
                                      ],
                                    ),
                                  ),

                                  // Scrollable Body with Native Pull-Down-to-Close from ScrollTop == 0
                                  Expanded(
                                    child: Listener(
                                        onPointerDown: (ev) {
                                          _pointerDownAt = DateTime.now();
                                          final controller = activeTab == 'queue'
                                              ? _queueScrollController
                                              : _lyricsScrollController;
                                          if (!controller.hasClients || controller.offset <= 2) {
                                            _pullingFromScrollTop = true;
                                            _scrollDragStartY = ev.position.dy;
                                            _drawerDragStartVal = _drawerController.value;
                                          } else {
                                            _pullingFromScrollTop = false;
                                          }
                                        },
                                        onPointerMove: (ev) {
                                          if (!_pullingFromScrollTop) return;
                                          final dy = ev.position.dy - _scrollDragStartY;
                                          final drawerH = _drawerHeight(screenH, safeTop);
                                          if (!_isDraggingDrawer) {
                                            // Defer to long-press queue reordering rather than closing the drawer.
                                            if (activeTab == 'queue' &&
                                                DateTime.now().difference(_pointerDownAt).inMilliseconds >
                                                    260) {
                                              _pullingFromScrollTop = false;
                                              return;
                                            }
                                            final controller = activeTab == 'queue'
                                                ? _queueScrollController
                                                : _lyricsScrollController;
                                            if (controller.hasClients && controller.offset > 2) {
                                              _pullingFromScrollTop = false;
                                              return;
                                            }
                                            if (dy > 14) {
                                              _drawerController.stop();
                                              _isDraggingDrawer = true;
                                              _drawerController.value =
                                                  (_drawerDragStartVal - (dy - 14) / drawerH)
                                                      .clamp(0.0, 1.0);
                                            } else if (dy < -6) {
                                              _pullingFromScrollTop = false;
                                            }
                                          } else {
                                            _drawerController.value =
                                                (_drawerDragStartVal - (dy - 14) / drawerH)
                                                    .clamp(0.0, 1.0);
                                          }
                                        },
                                        onPointerUp: (_) {
                                          _pullingFromScrollTop = false;
                                          if (_isDraggingDrawer) {
                                            _endDrawerDrag(
                                              velocity: 0,
                                              drawerH: _drawerHeight(screenH, safeTop),
                                              opening: false,
                                              overlayNotifier: overlayNotifier,
                                            );
                                          }
                                        },
                                        onPointerCancel: (_) {
                                          _pullingFromScrollTop = false;
                                          if (_isDraggingDrawer) {
                                            _cancelDrawerDrag(expanded);
                                          }
                                        },
                                      child: AnimatedSwitcher(
                                        duration: const Duration(milliseconds: 220),
                                        child: activeTab == 'queue'
                                            ? QueueList(
                                                key: const ValueKey('queue-tab'),
                                                scrollController: _queueScrollController,
                                              )
                                            : _LyricsBody(
                                                key: const ValueKey('lyrics-tab'),
                                                scrollController: _lyricsScrollController,
                                              ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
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
    );
  }
}

class _NowPlayingSeekSection extends ConsumerStatefulWidget {
  const _NowPlayingSeekSection();

  @override
  ConsumerState<_NowPlayingSeekSection> createState() => _NowPlayingSeekSectionState();
}

class _NowPlayingSeekSectionState extends ConsumerState<_NowPlayingSeekSection> {
  bool _isScrubbing = false;
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final isOpen = ref.watch(overlayProvider.select((s) => s.nowPlayingOpen));
    if (!isOpen) {
      return const SizedBox(height: 66);
    }

    final bar = ref.watch(
      playerProvider.select(
        (s) => (
          trackId: s.currentTrack?.id,
          currentTime: s.currentTime,
          duration: s.duration,
          accentColor: s.activeTint.accentColor,
        ),
      ),
    );
    final dynamicTint = ref.watch(settingsProvider.select((s) => s.dynamicAlbumTint));
    final accentColor = dynamicTint ? bar.accentColor : RiVibeColors.accent;
    final playerNotifier = ref.read(playerProvider.notifier);
    final canSeek = bar.duration.isFinite && bar.duration > 0;
    final effectiveMax = canSeek ? bar.duration : 1.0;
    final clampedTime = canSeek ? bar.currentTime.clamp(0.0, bar.duration) : 0.0;
    final displayedTime = (_isScrubbing && _dragValue != null)
        ? _dragValue!.clamp(0.0, effectiveMax)
        : clampedTime;

    return RepaintBoundary(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            // Prevent slight diagonal finger wobble on the seek thumb from triggering vertical swipe-to-close
            onVerticalDragStart: canSeek ? (_) {} : null,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4.5,
                activeTrackColor: accentColor,
                inactiveTrackColor: Colors.white.withValues(alpha: 0.18),
                thumbColor: accentColor,
                overlayColor: accentColor.withValues(alpha: 0.2),
                thumbShape: RoundSliderThumbShape(
                  enabledThumbRadius: _isScrubbing ? 9.0 : 7.0,
                ),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
                trackShape: const RoundedRectSliderTrackShape(),
              ),
              child: Slider(
                min: 0,
                max: effectiveMax,
                value: canSeek ? displayedTime : 0,
                onChangeStart: canSeek
                    ? (val) {
                        setState(() {
                          _isScrubbing = true;
                          _dragValue = val.clamp(0.0, effectiveMax);
                        });
                      }
                    : null,
                onChanged: canSeek
                    ? (val) {
                        final target = val.clamp(0.0, effectiveMax);
                        if (_isScrubbing) {
                          setState(() => _dragValue = target);
                        } else {
                          playerNotifier.seekTo(target);
                        }
                      }
                    : null,
                onChangeEnd: canSeek
                    ? (val) {
                        final target = val.clamp(0.0, effectiveMax);
                        setState(() {
                          _isScrubbing = false;
                          _dragValue = null;
                        });
                        playerNotifier.seekTo(target);
                      }
                    : null,
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatDuration(displayedTime),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: _isScrubbing ? FontWeight.w700 : FontWeight.w400,
                  color: _isScrubbing ? RiVibeColors.textPrimary : RiVibeColors.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                canSeek ? formatDuration(bar.duration) : '0:00',
                style: const TextStyle(
                  fontSize: 12,
                  color: RiVibeColors.textSecondary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LyricsBody extends ConsumerStatefulWidget {
  const _LyricsBody({
    super.key,
    required this.scrollController,
  });

  final ScrollController scrollController;

  @override
  ConsumerState<_LyricsBody> createState() => _LyricsBodyState();
}

class _LyricsBodyState extends ConsumerState<_LyricsBody> {
  static final ImageFilter _blurFilterLight = ImageFilter.blur(sigmaX: 1.2, sigmaY: 1.2);
  static final ImageFilter _blurFilterMid = ImageFilter.blur(sigmaX: 2.2, sigmaY: 2.2);
  static final ImageFilter _blurFilterFar = ImageFilter.blur(sigmaX: 3.2, sigmaY: 3.2);

  double _syncOffsetSec = 0.0;
  String? _lastTrackId;
  int _lastAutoScrollIdx = -1;
  bool _userPausedAutoScroll = false;
  Timer? _autoScrollResumeTimer;
  final Map<int, GlobalKey> _lineKeys = {};

  @override
  void dispose() {
    _autoScrollResumeTimer?.cancel();
    super.dispose();
  }

  void _pauseAutoScrollTemporarily() {
    if (!_userPausedAutoScroll && mounted) {
      setState(() => _userPausedAutoScroll = true);
    }
    _autoScrollResumeTimer?.cancel();
    _autoScrollResumeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() {
          _userPausedAutoScroll = false;
          _lastAutoScrollIdx = -1;
        });
      }
    });
  }

  void _scheduleAutoScroll({
    required int activeIdx,
    required int totalCount,
    required bool disableAnimations,
    bool force = false,
  }) {
    if (activeIdx < 0 || totalCount <= 0) return;
    if (!force && (_userPausedAutoScroll || activeIdx == _lastAutoScrollIdx)) return;
    _lastAutoScrollIdx = activeIdx;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = widget.scrollController;
      if (!controller.hasClients) return;
      final lineCtx = _lineKeys[activeIdx]?.currentContext;
      if (lineCtx != null) {
        Scrollable.ensureVisible(
          lineCtx,
          alignment: 0.36,
          duration: disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 460),
          curve: Curves.easeOutQuart,
        );
      } else {
        final maxExtent = controller.position.maxScrollExtent;
        if (maxExtent <= 0) return;
        final ratio = totalCount <= 1 ? 0.0 : activeIdx / (totalCount - 1);
        final target = (maxExtent * ratio).clamp(0.0, maxExtent);
        if (disableAnimations) {
          controller.jumpTo(target);
        } else {
          controller.animateTo(
            target,
            duration: const Duration(milliseconds: 460),
            curve: Curves.easeOutQuart,
          );
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final slice = ref.watch(
      playerProvider.select(
        (s) => (
          lyrics: s.lyrics,
          isLoading: s.isLoadingLyrics,
          track: s.currentTrack,
          accentColor: s.activeTint.accentColor,
          isPlaying: s.isPlaying,
        ),
      ),
    );
    final currentTrackId = slice.track?.id;
    if (currentTrackId != _lastTrackId) {
      _lastTrackId = currentTrackId;
      _syncOffsetSec = 0.0;
      _lastAutoScrollIdx = -1;
      _userPausedAutoScroll = false;
      _lineKeys.clear();
    }

    final lyricsSettings = ref.watch(
      settingsProvider.select(
        (s) => (
          fontScale: s.lyricsFontScale,
          autoLoad: s.lyricsAutoLoad,
        ),
      ),
    );
    if (slice.isLoading) {
      return const Center(
        child: Text(
          'Loading lyrics...',
          style: TextStyle(fontSize: 13, color: RiVibeColors.textSecondary),
        ),
      );
    }
    final lyrics = slice.lyrics;
    if (lyrics == null && !lyricsSettings.autoLoad) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lyrics_outlined, size: 32, color: RiVibeColors.textMuted),
              const SizedBox(height: 10),
              const Text(
                'Auto-load lyrics is paused',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: RiVibeColors.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Load lyrics on demand for this track.',
                style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
              ),
              const SizedBox(height: 14),
              FilledButton.tonal(
                onPressed: () =>
                    ref.read(playerProvider.notifier).loadLyricsForCurrentTrack(force: true),
                child: const Text('Load Lyrics'),
              ),
            ],
          ),
        ),
      );
    }
    final synced = lyrics?.syncedLines;
    final plainText = lyrics?.lyrics;
    final plainLines = (plainText ?? '')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList(growable: false);
    final shareLines = (synced != null && synced.isNotEmpty)
        ? synced.map((l) => l.text).toList(growable: false)
        : plainLines;
    final fontScale = lyricsSettings.fontScale;

    String romanizedFor(String text) {
      if (!LyricRomanizer.hasNonLatinScript(text)) return '';
      final r = LyricRomanizer.romanize(text).trim();
      return (r.isNotEmpty && r != text.trim()) ? r : '';
    }

    Widget buildHeaderBar(int defaultShareIdx, {bool showSyncControls = false}) {
      if (shareLines.isEmpty || slice.track == null) return const SizedBox.shrink();
      final offsetLabel = _syncOffsetSec == 0.0
          ? 'Sync 0s'
          : '${_syncOffsetSec > 0 ? '+' : ''}${_syncOffsetSec.toStringAsFixed(1)}s';
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Row(
          key: const ValueKey('lyrics-header-row'),
          children: [
            if (showSyncControls)
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Container(
                    key: const ValueKey('lyrics-sync-controls'),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: RiVibeColors.borderSubtle),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () {
                            RiVibeHaptics.selection();
                            setState(() {
                              _syncOffsetSec = (_syncOffsetSec - 0.5).clamp(-5.0, 5.0);
                              _lastAutoScrollIdx = -1;
                            });
                          },
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                            child: Text(
                              '−0.5',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () {
                            if (_syncOffsetSec == 0.0) return;
                            RiVibeHaptics.selection();
                            setState(() {
                              _syncOffsetSec = 0.0;
                              _lastAutoScrollIdx = -1;
                            });
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                            child: Text(
                              offsetLabel,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: _syncOffsetSec == 0.0
                                    ? RiVibeColors.textSecondary
                                    : RiVibeColors.textPrimary,
                              ),
                            ),
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () {
                            RiVibeHaptics.selection();
                            setState(() {
                              _syncOffsetSec = (_syncOffsetSec + 0.5).clamp(-5.0, 5.0);
                              _lastAutoScrollIdx = -1;
                            });
                          },
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                            child: Text(
                              '+0.5',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const Spacer(),
            const SizedBox(width: 8),
            ActionChip(
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              avatar: const Icon(Icons.ios_share_rounded, size: 15),
              label: const Text('Share Card', style: TextStyle(fontSize: 11.5)),
              onPressed: () => showLyricShareSheet(
                context,
                track: slice.track!,
                lines: shareLines,
                initialIndex: defaultShareIdx,
                accentColor: slice.accentColor,
              ),
            ),
          ],
        ),
      );
    }

    if (synced != null && synced.isNotEmpty) {
      final size = MediaQuery.sizeOf(context);
      final isLandscapeSplit = size.width >= 680 && size.width > size.height;
      final disableAnimations = MediaQuery.disableAnimationsOf(context);
      final isOpen = ref.watch(
        overlayProvider.select(
          (s) => s.nowPlayingOpen && (s.nowPlayingExpanded || isLandscapeSplit),
        ),
      );
      final currentTime = isOpen
          ? ref.watch(playerProvider.select((s) => s.currentTime))
          : 0.0;
      final onSeek = ref.read(playerProvider.notifier).seekTo;
      var activeIdx = -1;
      for (var i = 0; i < synced.length; i++) {
        if (currentTime + 0.25 + _syncOffsetSec >= synced[i].timeSec) {
          activeIdx = i;
        } else {
          break;
        }
      }
      if (isOpen) {
        _scheduleAutoScroll(
          activeIdx: activeIdx,
          totalCount: synced.length,
          disableAnimations: disableAnimations,
        );
      }
      final glowColor = slice.accentColor;
      final animDuration = disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 340);
      return Column(
        children: [
          buildHeaderBar(activeIdx >= 0 ? activeIdx : 0, showSyncControls: true),
          Expanded(
            child: Stack(
              children: [
                NotificationListener<ScrollStartNotification>(
                  onNotification: (notification) {
                    // Only pause auto-scroll on actual user finger drags, never
                    // on programmatic ensureVisible/animateTo glides.
                    if (notification.dragDetails != null &&
                        notification.metrics.axis == Axis.vertical) {
                      _pauseAutoScrollTemporarily();
                    }
                    return false;
                  },
                  child: ShaderMask(
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.0, 0.08, 0.88, 1.0],
                      colors: [
                        Colors.transparent,
                        Colors.white,
                        Colors.white,
                        Colors.transparent,
                      ],
                    ).createShader(bounds),
                    blendMode: BlendMode.dstIn,
                    child: ListView.builder(
                      controller: widget.scrollController,
                      padding: const EdgeInsets.fromLTRB(22, 20, 26, 96),
                      itemCount: synced.length + (activeIdx < 0 ? 1 : 0),
                      itemBuilder: (_, rawIdx) {
                        if (activeIdx < 0 && rawIdx == 0) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(6, 4, 0, 14),
                            child: _InterludeDots(
                              animate: slice.isPlaying && !disableAnimations,
                            ),
                          );
                        }
                        final idx = activeIdx < 0 ? rawIdx - 1 : rawIdx;
                        final line = synced[idx];
                        final nextLineTime = idx + 1 < synced.length
                            ? synced[idx + 1].timeSec
                            : line.timeSec + 4.5;
                        final lineDurationSec = (nextLineTime - line.timeSec)
                            .clamp(0.8, 12.0) * 0.94;
                        final lineKey = _lineKeys.putIfAbsent(idx, GlobalKey.new);
                        final active = idx == activeIdx;
                        final isPast = activeIdx >= 0 && idx < activeIdx;
                        final distance = activeIdx < 0 ? 1 : (idx - activeIdx).abs();
                        // Mochy / Apple Music depth curve: active line crisp & prominent,
                        // upcoming lines softly visible, past lines recede gently.
                        final lineAlpha = active
                            ? 1.0
                            : isPast
                                ? (distance == 1 ? 0.28 : 0.16)
                                : distance == 1
                                    ? 0.50
                                    : distance == 2
                                        ? 0.30
                                        : 0.18;
                        // Scale inactive lines down slightly while active stays at 1.0
                        // so active lyrics never expand past the right edge and get clipped.
                        final targetScale = active
                            ? 1.0
                            : isPast
                                ? 0.94
                                : 0.97;
                        final ImageFilter? blurFilter = (disableAnimations ||
                                _userPausedAutoScroll ||
                                active ||
                                activeIdx < 0 ||
                                distance <= 1)
                            ? null
                            : distance == 2
                                ? _blurFilterLight
                                : distance == 3
                                    ? _blurFilterMid
                                    : _blurFilterFar;
                        final romanized = romanizedFor(line.text);
                        final effectiveSec = currentTime + _syncOffsetSec + 0.25;
                        final sweepProgress = active
                            ? (line.words != null && line.words!.isNotEmpty
                                ? _wordSyncedProgress(line, effectiveSec)
                                : ((effectiveSec - line.timeSec) / lineDurationSec)
                                    .clamp(0.0, 1.0))
                            : 0.0;

                        final activeLineStyle = TextStyle(
                          fontSize: (active ? 16.0 : 15.0) * fontScale,
                          height: 1.30,
                          letterSpacing: active ? -0.15 : 0.0,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w700,
                          color: RiVibeColors.textPrimary,
                          shadows: active
                              ? [
                                  Shadow(
                                    color: glowColor.withValues(alpha: 0.55),
                                    blurRadius: 16,
                                  ),
                                  Shadow(
                                    color: Colors.white.withValues(alpha: 0.22),
                                    blurRadius: 24,
                                  ),
                                ]
                              : null,
                        );

                        final lineTextWidget = AnimatedDefaultTextStyle(
                          duration: animDuration,
                          curve: Curves.easeOutCubic,
                          style: activeLineStyle,
                          child: Text(
                            line.text,
                            softWrap: true,
                          ),
                        );

                        Widget styledLine = active && !disableAnimations
                            ? _MochyKaraokeSweep(
                                key: ValueKey('mochy-sweep-$idx-${line.timeSec}'),
                                targetProgress: sweepProgress,
                                isPlaying: slice.isPlaying,
                                remainingSec: ((1.0 - sweepProgress) * lineDurationSec)
                                    .clamp(0.0, 12.0),
                                text: line.text,
                                style: activeLineStyle,
                                textScaler: MediaQuery.textScalerOf(context),
                                textDirection: Directionality.of(context),
                                child: lineTextWidget,
                              )
                            : lineTextWidget;

                        if (blurFilter != null) {
                          styledLine = ImageFiltered(
                            imageFilter: blurFilter,
                            child: styledLine,
                          );
                        }

                        return InkWell(
                          key: lineKey,
                          borderRadius: BorderRadius.circular(16),
                          splashColor: Colors.white.withValues(alpha: 0.10),
                          highlightColor: Colors.white.withValues(alpha: 0.08),
                          onTap: () {
                            RiVibeHaptics.selection();
                            _autoScrollResumeTimer?.cancel();
                            if (_userPausedAutoScroll) {
                              setState(() => _userPausedAutoScroll = false);
                            }
                            final targetSec =
                                (line.timeSec - _syncOffsetSec).clamp(0.0, double.infinity);
                            onSeek(targetSec);
                            _scheduleAutoScroll(
                              activeIdx: idx,
                              totalCount: synced.length,
                              disableAnimations: disableAnimations,
                              force: true,
                            );
                          },
                          onLongPress: slice.track == null
                              ? null
                              : () {
                                  RiVibeHaptics.light();
                                  showLyricShareSheet(
                                    context,
                                    track: slice.track!,
                                    lines: shareLines,
                                    initialIndex: idx,
                                    accentColor: slice.accentColor,
                                  );
                                },
                          child: SizedBox(
                            width: double.infinity,
                            child: AnimatedContainer(
                              duration: animDuration,
                              curve: Curves.easeOutCubic,
                              // Constant vertical padding keeps ListView layout steady during auto-scroll.
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 11,
                              ),
                              transform: Matrix4.translationValues(
                                0,
                                active
                                    ? 0.0
                                    : isPast
                                        ? -2.0
                                        : 3.0,
                                0,
                              ),
                              child: AnimatedOpacity(
                                duration: animDuration,
                                curve: Curves.easeOutCubic,
                                opacity: lineAlpha,
                                child: AnimatedScale(
                                  scale: targetScale,
                                  alignment: Alignment.centerLeft,
                                  duration: disableAnimations
                                      ? Duration.zero
                                      : const Duration(milliseconds: 380),
                                  curve: Curves.easeOutCubic,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      styledLine,
                                      if (romanized.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 5),
                                          child: Text(
                                            romanized,
                                            style: TextStyle(
                                              fontSize: 12.0 * fontScale,
                                              fontWeight: FontWeight.w500,
                                              height: 1.25,
                                              color: active
                                                  ? const Color(0xC2FFFFFF)
                                                  : Colors.white.withValues(alpha: 0.42),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                if (_userPausedAutoScroll && activeIdx >= 0)
                  Positioned(
                    right: 16,
                    bottom: 14,
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xE6171C28),
                        foregroundColor: RiVibeColors.textPrimary,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: () {
                        RiVibeHaptics.selection();
                        _autoScrollResumeTimer?.cancel();
                        setState(() => _userPausedAutoScroll = false);
                        _scheduleAutoScroll(
                          activeIdx: activeIdx,
                          totalCount: synced.length,
                          disableAnimations: disableAnimations,
                          force: true,
                        );
                      },
                      icon: const Icon(Icons.my_location_rounded, size: 15),
                      label: const Text('Follow sync', style: TextStyle(fontSize: 12)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    }

    if (plainLines.isEmpty) {
      return ListView(
        controller: widget.scrollController,
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            plainText ?? 'Lyrics are not available for this track right now.',
            style: TextStyle(
              fontSize: 14.0 * fontScale,
              height: 1.65,
              color: const Color(0xD6F4F5F7),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        buildHeaderBar(0),
        Expanded(
          child: ListView.builder(
            controller: widget.scrollController,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            itemCount: plainLines.length,
            itemBuilder: (_, idx) {
              final line = plainLines[idx];
              final romanized = romanizedFor(line);
              return InkWell(
                borderRadius: BorderRadius.circular(8),
                onLongPress: slice.track == null
                    ? null
                    : () => showLyricShareSheet(
                          context,
                          track: slice.track!,
                          lines: shareLines,
                          initialIndex: idx,
                          accentColor: slice.accentColor,
                        ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        line,
                        style: TextStyle(
                          fontSize: 14.0 * fontScale,
                          height: 1.55,
                          color: const Color(0xD6F4F5F7),
                        ),
                      ),
                      if (romanized.isNotEmpty)
                        Text(
                          romanized,
                          style: TextStyle(
                            fontSize: 11.5 * fontScale,
                            fontStyle: FontStyle.italic,
                            color: const Color(0x8AF4F5F7),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DrawerTabPill extends StatelessWidget {
  const _DrawerTabPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? RiVibeColors.accent : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: selected ? Colors.white : RiVibeColors.textSecondary),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : RiVibeColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FrostedIconButton extends StatelessWidget {
  const _FrostedIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.badgeActive = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final bool badgeActive;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Stack(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: const Color(0x940E121B),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 22, color: RiVibeColors.textPrimary),
            ),
            if (badgeActive)
              Positioned(
                top: 9,
                right: 9,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: RiVibeColors.accentBright,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FrostedSquircleButton extends StatelessWidget {
  const _FrostedSquircleButton({
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.backgroundColor,
    this.borderColor,
  });

  final String tooltip;
  final VoidCallback onTap;
  final Widget child;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: backgroundColor ?? const Color(0x990E121B),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor ?? Colors.white.withValues(alpha: 0.16)),
          ),
          alignment: Alignment.center,
          child: child,
        ),
      ),
    );
  }
}

class _TransportIconButton extends StatelessWidget {
  const _TransportIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.size = 19,
    this.boxSize = 44,
    this.bgOpacity = 0.06,
    this.active = false,
    this.activeBg,
    this.activeBorder,
    this.activeColor,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double boxSize;
  final double bgOpacity;
  final bool active;
  final Color? activeBg;
  final Color? activeBorder;
  final Color? activeColor;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          width: boxSize,
          height: boxSize,
          decoration: BoxDecoration(
            color: active
                ? (activeBg ?? RiVibeColors.accent.withValues(alpha: 0.22))
                : Colors.white.withValues(alpha: bgOpacity),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: active ? (activeBorder ?? Colors.transparent) : Colors.transparent,
            ),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: size,
            color: active ? (activeColor ?? const Color(0xFFC4B5FD)) : RiVibeColors.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _InterludeDots extends StatefulWidget {
  const _InterludeDots({required this.animate});
  final bool animate;

  @override
  State<_InterludeDots> createState() => _InterludeDotsState();
}

class _InterludeDotsState extends State<_InterludeDots>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void initState() {
    super.initState();
    _syncController();
  }

  @override
  void didUpdateWidget(covariant _InterludeDots oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate != oldWidget.animate) {
      _syncController();
    }
  }

  void _syncController() {
    if (widget.animate) {
      _controller ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1400),
      )..repeat();
    } else {
      _controller?.stop();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (!widget.animate || c == null) {
      return const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _InterludeDot(opacity: 0.72, scale: 1.0),
          SizedBox(width: 10),
          _InterludeDot(opacity: 0.48, scale: 0.92),
          SizedBox(width: 10),
          _InterludeDot(opacity: 0.30, scale: 0.85),
        ],
      );
    }
    return AnimatedBuilder(
      animation: c,
      builder: (_, _) {
        final t = c.value;
        double pulse(double phase) {
          final d = ((t - phase) % 1.0).abs();
          final wave = (1.0 - (d < 0.5 ? d : 1.0 - d) * 2.0).clamp(0.0, 1.0);
          return wave * wave;
        }
        final p0 = pulse(0.0);
        final p1 = pulse(0.2);
        final p2 = pulse(0.4);
        return Row(
          key: const ValueKey('lyrics-interlude-dots'),
          mainAxisSize: MainAxisSize.min,
          children: [
            _InterludeDot(opacity: 0.32 + 0.68 * p0, scale: 0.82 + 0.24 * p0),
            const SizedBox(width: 10),
            _InterludeDot(opacity: 0.32 + 0.68 * p1, scale: 0.82 + 0.24 * p1),
            const SizedBox(width: 10),
            _InterludeDot(opacity: 0.32 + 0.68 * p2, scale: 0.82 + 0.24 * p2),
          ],
        );
      },
    );
  }
}

class _InterludeDot extends StatelessWidget {
  const _InterludeDot({required this.opacity, required this.scale});
  final double opacity;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return Transform.scale(
      scale: scale,
      child: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: opacity),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

class _MochyKaraokeSweep extends StatefulWidget {
  const _MochyKaraokeSweep({
    super.key,
    required this.targetProgress,
    required this.isPlaying,
    required this.remainingSec,
    required this.text,
    required this.style,
    required this.textScaler,
    required this.textDirection,
    required this.child,
  });

  final double targetProgress;
  final bool isPlaying;
  final double remainingSec;
  final String text;
  final TextStyle style;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final Widget child;

  @override
  State<_MochyKaraokeSweep> createState() => _MochyKaraokeSweepState();
}

class _MochyKaraokeSweepState extends State<_MochyKaraokeSweep>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.targetProgress.clamp(0.0, 1.0),
  );

  @override
  void initState() {
    super.initState();
    _syncSweep();
  }

  @override
  void didUpdateWidget(covariant _MochyKaraokeSweep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.targetProgress - _controller.value).abs() > 0.18 ||
        widget.isPlaying != oldWidget.isPlaying ||
        (widget.remainingSec - oldWidget.remainingSec).abs() > 0.8) {
      _syncSweep();
    }
  }

  void _syncSweep() {
    final target = widget.targetProgress.clamp(0.0, 1.0);
    if (!widget.isPlaying || widget.remainingSec <= 0.05 || target >= 0.99) {
      _controller.stop();
      _controller.value = target;
      return;
    }
    if ((_controller.value - target).abs() > 0.12) {
      _controller.value = target;
    }
    final ms = (widget.remainingSec * 1000).round().clamp(120, 12000);
    _controller.animateTo(1.0, duration: Duration(milliseconds: ms), curve: Curves.linear);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (_, child) => _MultiLineKaraokeMask(
        progress: _controller.value.clamp(0.0, 1.0),
        text: widget.text,
        style: widget.style,
        textScaler: widget.textScaler,
        textDirection: widget.textDirection,
        child: child!,
      ),
    );
  }
}

/// Paints a single child Text widget twice (dim translucent base + bright sung layer
/// masked line-by-line with a soft feathered sweep) so wrapped multi-line lyrics fill
/// sequentially like Apple Music / the reference screen recording while preserving
/// exact Devanagari/Latin shaping and keeping a single Text node in the widget tree.
class _MultiLineKaraokeMask extends SingleChildRenderObjectWidget {
  const _MultiLineKaraokeMask({
    required this.progress,
    required this.text,
    required this.style,
    required this.textScaler,
    required this.textDirection,
    required super.child,
  });

  final double progress;
  final String text;
  final TextStyle style;
  final TextScaler textScaler;
  final TextDirection textDirection;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderMultiLineKaraokeMask(
      progress: progress,
      text: text,
      style: style,
      textScaler: textScaler,
      textDirection: textDirection,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderMultiLineKaraokeMask renderObject,
  ) {
    renderObject
      ..progress = progress
      ..text = text
      ..style = style
      ..textScaler = textScaler
      ..textDirection = textDirection;
  }
}

class _RenderMultiLineKaraokeMask extends RenderProxyBox {
  _RenderMultiLineKaraokeMask({
    required this._progress,
    required this._text,
    required this._style,
    required this._textScaler,
    required this._textDirection,
  });

  double _progress;
  String _text;
  TextStyle _style;
  TextScaler _textScaler;
  TextDirection _textDirection;

  double? _cachedWidth;
  List<LineMetrics> _cachedLines = const [];
  double _cachedTotalWidth = 0.0;

  static const double _glowPad = 24.0;
  static const double _featherPx = 28.0;
  static final Paint _dimLayerPaint = Paint()
    ..colorFilter = const ColorFilter.mode(Color(0x6BFFFFFF), BlendMode.modulate);
  static final Paint _solidMaskPaint = Paint()..blendMode = BlendMode.dstIn;
  static final Paint _whiteMaskPaint = Paint()..color = Colors.white;

  set progress(double value) {
    if (_progress == value) return;
    _progress = value;
    markNeedsPaint();
  }

  set text(String value) {
    if (_text == value) return;
    _text = value;
    _cachedWidth = null;
    markNeedsPaint();
  }

  set style(TextStyle value) {
    if (_style == value) return;
    _style = value;
    _cachedWidth = null;
    markNeedsPaint();
  }

  set textScaler(TextScaler value) {
    if (_textScaler == value) return;
    _textScaler = value;
    _cachedWidth = null;
    markNeedsPaint();
  }

  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    _cachedWidth = null;
    markNeedsPaint();
  }

  void _ensureLineMetrics(double maxWidth) {
    if (_cachedWidth != null && (_cachedWidth! - maxWidth).abs() < 0.5) {
      return;
    }
    _cachedWidth = maxWidth;
    final painter = TextPainter(
      text: TextSpan(text: _text, style: _style),
      textDirection: _textDirection,
      textScaler: _textScaler,
    )..layout(maxWidth: maxWidth);
    final lines = painter.computeLineMetrics();
    painter.dispose();
    _cachedLines = lines;
    double total = 0.0;
    for (final lm in lines) {
      total += lm.width;
    }
    _cachedTotalWidth = total;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final canvas = context.canvas;
    final p = _progress.clamp(0.0, 1.0);
    if (p >= 0.999) {
      super.paint(context, offset);
      return;
    }

    final layerBounds = Rect.fromLTWH(
      offset.dx - _glowPad,
      offset.dy - _glowPad,
      size.width + _glowPad * 2,
      size.height + _glowPad * 2,
    );

    // 1. Base dim layer (unsung lyrics at ~42% white).
    canvas.saveLayer(layerBounds, _dimLayerPaint);
    super.paint(context, offset);
    canvas.restore();

    if (p <= 0.001) return;

    _ensureLineMetrics(size.width);
    final lines = _cachedLines;
    if (lines.isEmpty || _cachedTotalWidth <= 0.5) {
      super.paint(context, offset);
      return;
    }

    // 2. Bright sung layer masked by ONE combined alpha mask (completed lines + active feather)
    // composited with BlendMode.dstIn so earlier lines are never erased by subsequent draws.
    canvas.saveLayer(layerBounds, Paint());
    super.paint(context, offset);

    canvas.saveLayer(layerBounds, _solidMaskPaint);
    final isRtl = _textDirection == TextDirection.rtl;
    final targetDist = p * (_cachedTotalWidth + _featherPx);
    double consumed = 0.0;

    for (var i = 0; i < lines.length; i++) {
      final lm = lines[i];
      if (lm.width <= 0.0) continue;

      final lineTop = lm.baseline - lm.ascent;
      final lineBottom = lm.baseline + lm.descent;
      final top = i == 0
          ? offset.dy - _glowPad
          : offset.dy + ((lines[i - 1].baseline + lines[i - 1].descent) + lineTop) * 0.5;
      final bottom = i == lines.length - 1
          ? offset.dy + size.height + _glowPad
          : offset.dy + (lineBottom + (lines[i + 1].baseline - lines[i + 1].ascent)) * 0.5;
      final leftEdge = offset.dx + lm.left - _glowPad;
      final rightEdge = offset.dx + lm.left + lm.width + _glowPad;

      final lineDist = targetDist - consumed;
      if (lineDist >= lm.width + _featherPx) {
        // Fully sung line.
        canvas.drawRect(
          Rect.fromLTRB(leftEdge, top, rightEdge, bottom),
          _whiteMaskPaint,
        );
      } else if (lineDist > 0.0) {
        // Active line currently sweeping with a soft feathered leading edge.
        final leadX = offset.dx +
            (isRtl ? (lm.left + lm.width - lineDist) : (lm.left + lineDist));
        final gradStart = isRtl ? leadX + _featherPx : leadX - _featherPx;
        final gradEnd = leadX;
        final gradRect = isRtl
            ? Rect.fromLTRB(gradEnd, top, gradStart, bottom)
            : Rect.fromLTRB(gradStart, top, gradEnd, bottom);
        if (isRtl) {
          if (gradStart < rightEdge) {
            canvas.drawRect(
              Rect.fromLTRB(gradStart, top, rightEdge, bottom),
              _whiteMaskPaint,
            );
          }
        } else {
          if (gradStart > leftEdge) {
            canvas.drawRect(
              Rect.fromLTRB(leftEdge, top, gradStart, bottom),
              _whiteMaskPaint,
            );
          }
        }
        final featherPaint = Paint()
          ..shader = LinearGradient(
            begin: isRtl ? Alignment.centerRight : Alignment.centerLeft,
            end: isRtl ? Alignment.centerLeft : Alignment.centerRight,
            colors: const [Colors.white, Colors.transparent],
          ).createShader(gradRect);
        canvas.drawRect(gradRect, featherPaint);
        break;
      } else {
        // Remaining lines are unsung (stay dim).
        break;
      }

      consumed += lm.width;
    }

    canvas.restore(); // Applies combined mask once via dstIn.
    canvas.restore(); // Composites bright sung layer over dim base.
  }
}

class _LyricsBarsIcon extends StatelessWidget {
  const _LyricsBarsIcon({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(18, 18),
      painter: _LyricsBarsPainter(color),
    );
  }
}

class _LyricsBarsPainter extends CustomPainter {
  const _LyricsBarsPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    void bar(double yFrac, double widthFrac) {
      final y = size.height * yFrac;
      final pad = (size.width * (1 - widthFrac)) / 2;
      canvas.drawLine(Offset(pad, y), Offset(size.width - pad, y), paint);
    }

    bar(0.24, 0.42);
    bar(0.41, 0.78);
    bar(0.58, 0.56);
    bar(0.76, 0.28);
  }

  @override
  bool shouldRepaint(covariant _LyricsBarsPainter oldDelegate) => oldDelegate.color != color;
}

/// Derives a concise live format/source badge label from real track & quality metadata.
String formatBadgeLabelForTrack(Track track, AudioQuality quality) {
  final rawPath = (track.audioUrl ?? track.externalUrl ?? '').toLowerCase();
  String? extCodec() {
    final clean = rawPath.split('?').first;
    if (clean.endsWith('.flac')) return 'FLAC';
    if (clean.endsWith('.m4a') || clean.endsWith('.mp4')) return 'M4A';
    if (clean.endsWith('.mp3')) return 'MP3';
    if (clean.endsWith('.wav')) return 'WAV';
    if (clean.endsWith('.opus')) return 'OPUS';
    if (clean.endsWith('.ogg')) return 'OGG';
    if (clean.endsWith('.aac')) return 'AAC';
    return null;
  }

  if (track.source == MusicProviderId.local) {
    return '${extCodec() ?? 'AUDIO'} · LOCAL';
  }
  if (track.streamType == StreamType.preview) {
    return '${extCodec() ?? 'AAC'} · PREVIEW';
  }
  if (track.streamType == StreamType.youtube || track.source == MusicProviderId.youtube) {
    return switch (quality) {
      AudioQuality.high => 'OPUS · YT HQ',
      AudioQuality.low => 'AAC · YT LOW',
      AudioQuality.medium => 'OPUS · YT',
      AudioQuality.auto => 'OPUS · YT',
    };
  }
  return '${extCodec() ?? 'AUDIO'} · STREAM';
}

class _AudioFormatBadge extends StatelessWidget {
  const _AudioFormatBadge({
    required this.label,
    required this.accentColor,
  });

  final String label;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Audio format $label',
      child: Container(
        key: const ValueKey('now-playing-format-badge'),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
        decoration: BoxDecoration(
          color: accentColor.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: accentColor.withValues(alpha: 0.38)),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: Color.lerp(Colors.white, accentColor, 0.35) ?? Colors.white,
          ),
        ),
      ),
    );
  }
}

double _wordSyncedProgress(LyricLine line, double effectiveTimeSec) {
  final words = line.words;
  if (words == null || words.isEmpty) return 0.0;
  final totalWeight =
      words.fold<int>(0, (sum, w) => sum + w.text.length + 1).clamp(1, 9999);
  var consumed = 0.0;
  for (final w in words) {
    final weight = (w.text.length + 1).toDouble();
    if (effectiveTimeSec < w.timeSec) {
      break;
    }
    final dur = w.endSec - w.timeSec;
    if (effectiveTimeSec >= w.endSec || dur <= 0.01) {
      consumed += weight;
    } else {
      final frac = ((effectiveTimeSec - w.timeSec) / dur).clamp(0.0, 1.0);
      consumed += weight * frac;
      break;
    }
  }
  return (consumed / totalWeight).clamp(0.0, 1.0);
}
