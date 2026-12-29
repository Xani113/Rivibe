import 'dart:async';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

import '../models/music_models.dart';
import 'artwork_image.dart';

/// Large swipeable artwork cards that lead the Home feed.
/// Auto-advances smoothly on a loop (end -> first) and refreshes order when
/// the app is opened or resumed from the background.
class SpotlightHero extends StatefulWidget {
  const SpotlightHero({
    super.key,
    required this.tracks,
    required this.currentTrackId,
    required this.isPlaying,
    required this.onPlay,
    required this.onAddToQueue,
    required this.onOpenMenu,
    this.autoAdvanceInterval = const Duration(milliseconds: 4500),
  });

  final List<Track> tracks;
  final String? currentTrackId;
  final bool isPlaying;
  final ValueChanged<Track> onPlay;
  final ValueChanged<Track> onAddToQueue;
  final ValueChanged<Track> onOpenMenu;
  final Duration autoAdvanceInterval;

  @override
  State<SpotlightHero> createState() => _SpotlightHeroState();
}

class _SpotlightHeroState extends State<SpotlightHero> with WidgetsBindingObserver {
  final PageController _controller = PageController();
  final math.Random _rng = math.Random();
  Timer? _autoTimer;
  List<Track> _orderedTracks = const [];
  String _trackSignature = '';
  int _page = 0;
  bool _userDragging = false;
  bool _wasBackgrounded = false;
  bool _disableAnimations = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshTracks(resetToStart: false, shuffle: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextDisable = MediaQuery.disableAnimationsOf(context);
    if (nextDisable != _disableAnimations) {
      _disableAnimations = nextDisable;
      _restartAutoTimer();
    } else if (_autoTimer == null) {
      _restartAutoTimer();
    }
  }

  @override
  void didUpdateWidget(covariant SpotlightHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSig = _signatureFor(widget.tracks);
    if (nextSig != _trackSignature) {
      _refreshTracks(resetToStart: true, shuffle: true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _wasBackgrounded = true;
      _autoTimer?.cancel();
      _autoTimer = null;
      return;
    }
    if (state == AppLifecycleState.resumed) {
      if (_wasBackgrounded) {
        _wasBackgrounded = false;
        setState(() {
          _refreshTracks(resetToStart: true, shuffle: true);
        });
      }
      _restartAutoTimer();
    }
  }

  String _signatureFor(List<Track> tracks) => tracks.map((t) => t.id).join('|');

  void _refreshTracks({required bool resetToStart, required bool shuffle}) {
    final source = widget.tracks;
    _trackSignature = _signatureFor(source);
    if (source.isEmpty) {
      _orderedTracks = const [];
      _page = 0;
      _autoTimer?.cancel();
      _autoTimer = null;
      return;
    }

    final nextList = List<Track>.from(source);
    if (shuffle && nextList.length > 1) {
      final previousFirstId = _orderedTracks.isNotEmpty ? _orderedTracks.first.id : null;
      nextList.shuffle(_rng);
      // Guarantee the fresh open/resume starts on a different hero card when possible.
      if (previousFirstId != null && nextList.first.id == previousFirstId) {
        final swapIdx = 1 + _rng.nextInt(nextList.length - 1);
        final tmp = nextList[0];
        nextList[0] = nextList[swapIdx];
        nextList[swapIdx] = tmp;
      }
    }
    _orderedTracks = nextList;

    if (resetToStart) {
      _page = 0;
      if (_controller.hasClients) {
        _controller.jumpToPage(0);
      }
    } else if (_page >= _orderedTracks.length) {
      _page = 0;
    }
    _restartAutoTimer();
  }

  void _restartAutoTimer() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (_disableAnimations || _userDragging || _orderedTracks.length <= 1) {
      return;
    }
    _autoTimer = Timer.periodic(widget.autoAdvanceInterval, (_) {
      if (!mounted || _userDragging || !_controller.hasClients || _orderedTracks.length <= 1) {
        return;
      }
      final nextPage = (_page + 1) % _orderedTracks.length;
      _controller.animateToPage(
        nextPage,
        duration: Duration(milliseconds: nextPage == 0 ? 540 : 620),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _jumpToPage(int index) {
    if (!_controller.hasClients || index < 0 || index >= _orderedTracks.length) {
      return;
    }
    _controller.animateToPage(
      index,
      duration: Duration(milliseconds: _disableAnimations ? 1 : 460),
      curve: Curves.easeOutCubic,
    );
    _restartAutoTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tracks = _orderedTracks;
    if (tracks.isEmpty) return const SizedBox.shrink();

    final height = (MediaQuery.sizeOf(context).height * 0.4).clamp(240.0, 380.0);
    final page = _page < tracks.length ? _page : tracks.length - 1;

    return Column(
      children: [
        SizedBox(
          height: height,
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.metrics.axis != Axis.horizontal) return false;
              if (notification is ScrollStartNotification && notification.dragDetails != null) {
                _userDragging = true;
                _autoTimer?.cancel();
                _autoTimer = null;
              } else if (notification is ScrollEndNotification && _userDragging) {
                _userDragging = false;
                _restartAutoTimer();
              }
              return false;
            },
            child: PageView.builder(
              controller: _controller,
              itemCount: tracks.length,
              onPageChanged: (index) => setState(() => _page = index),
              itemBuilder: (_, index) {
                final track = tracks[index];
                final active = widget.currentTrackId == track.id;
                return _SpotlightCard(
                  track: track,
                  isPlaying: active && widget.isPlaying,
                  onPlay: () => widget.onPlay(track),
                  onAddToQueue: () => widget.onAddToQueue(track),
                  onOpenMenu: () => widget.onOpenMenu(track),
                );
              },
            ),
          ),
        ),
        if (tracks.length > 1) ...[
          const SizedBox(height: 10),
          ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < tracks.length; i++)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _jumpToPage(i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 0, horizontal: 3),
                      child: AnimatedContainer(
                        duration: _disableAnimations
                            ? Duration.zero
                            : const Duration(milliseconds: 280),
                        curve: Curves.easeOutCubic,
                        width: i == page ? 18 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: i == page ? 0.9 : 0.24),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _SpotlightCard extends StatelessWidget {
  const _SpotlightCard({
    required this.track,
    required this.isPlaying,
    required this.onPlay,
    required this.onAddToQueue,
    required this.onOpenMenu,
  });

  final Track track;
  final bool isPlaying;
  final VoidCallback onPlay;
  final VoidCallback onAddToQueue;
  final VoidCallback onOpenMenu;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ArtworkImage(
              src: track.artworkUrl,
              youtubeVideoId: track.youtubeVideoId,
              maxCacheDimension: 720,
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.3, 1.0],
                  colors: [Color(0x00000000), Color(0xF2000000)],
                ),
              ),
            ),
            Positioned(
              left: 20,
              right: 12,
              bottom: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    track.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 25,
                      height: 1.12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, color: Color(0xCCFFFFFF)),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      FilledButton.icon(
                        onPressed: onPlay,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Colors.black,
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                        ),
                        icon: Icon(
                          isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          size: 22,
                        ),
                        label: Text(isPlaying ? 'Pause' : 'Play'),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Add ${track.title} to queue',
                        onPressed: onAddToQueue,
                        icon: const Icon(Icons.playlist_add_rounded, color: Colors.white),
                      ),
                      IconButton(
                        tooltip: 'More options for ${track.title}',
                        onPressed: onOpenMenu,
                        icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
