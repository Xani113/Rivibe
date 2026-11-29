import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/theme.dart';
import 'models/music_models.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/search_screen.dart';
import 'screens/settings_screen.dart';
import 'state/app_providers.dart';
import 'state/overlay_provider.dart';
import 'state/player_provider.dart';
import 'widgets/artist_info_modal.dart';
import 'widgets/now_playing_sheet.dart';
import 'widgets/player_bar.dart';
import 'widgets/track_action_sheet.dart';

class RiVibeApp extends StatelessWidget {
  const RiVibeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RiVibe',
      debugShowCheckedModeBanner: false,
      theme: buildRiVibeTheme(),
      home: const _RiVibeShell(),
    );
  }
}

class _RiVibeShell extends ConsumerStatefulWidget {
  const _RiVibeShell();

  @override
  ConsumerState<_RiVibeShell> createState() => _RiVibeShellState();
}

class _RiVibeShellState extends ConsumerState<_RiVibeShell> {
  final FocusNode _searchFocusNode = FocusNode();
  DateTime? _lastBackPressedAt;

  @override
  void dispose() {
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _selectTab(AppTab tab) {
    if (tab != AppTab.search && _searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    }
    ref.read(overlayProvider.notifier).selectTab(tab);
  }

  void _handleHardwareBack() {
    final overlay = ref.read(overlayProvider);
    final overlayNotifier = ref.read(overlayProvider.notifier);

    // Layer 1: Track menu and artist modal
    if (overlay.trackMenu != null) {
      overlayNotifier.closeTrackMenu();
      return;
    }
    if (overlay.artistInfo != null) {
      overlayNotifier.closeArtistInfo();
      return;
    }

    // Layer 2: Expanded Queue / Lyrics drawer inside Now Playing
    if (overlay.nowPlayingOpen && overlay.nowPlayingExpanded) {
      overlayNotifier.setNowPlayingExpanded(false);
      return;
    }

    // Layer 3: Full-screen Now Playing sheet
    if (overlay.nowPlayingOpen) {
      overlayNotifier.closeNowPlaying();
      return;
    }

    // Layer 4: Focused search keyboard/input
    if (_searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
      return;
    }

    // Layer 5: Playlist detail -> Library -> Home
    if (overlay.activePlaylistId != null) {
      overlayNotifier.selectPlaylist(null);
      return;
    }
    if (overlay.activeTab != AppTab.home) {
      overlayNotifier.selectTab(AppTab.home);
      return;
    }

    // Layer 6: Double-back press to minimize app (preserve background audio)
    final now = DateTime.now();
    if (_lastBackPressedAt != null &&
        now.difference(_lastBackPressedAt!) < const Duration(seconds: 2)) {
      _lastBackPressedAt = null;
      ref.read(playerProvider.notifier).clearToast();
      unawaited(ref.read(nativeAudioBridgeProvider).minimizeApp());
      return;
    }

    _lastBackPressedAt = now;
    ref.read(playerProvider.notifier).showToast('Press back again to exit');
  }

  @override
  Widget build(BuildContext context) {
    final overlayState = ref.watch(overlayProvider);
    final playerState = ref.watch(playerProvider);
    final playerNotifier = ref.read(playerProvider.notifier);

    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 80;
    final safeTop = MediaQuery.paddingOf(context).top;
    final safeBottom = MediaQuery.paddingOf(context).bottom;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleHardwareBack();
        }
      },
      child: Scaffold(
        backgroundColor: RiVibeColors.bgCanvas,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Base App Content Column: Obsidian Top Bar + Active Screen
            Column(
              children: [
                _ObsidianTopBar(
                  safeTop: safeTop,
                  activeTab: overlayState.activeTab,
                  onSearchPressed: () {
                    _selectTab(AppTab.search);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) {
                        _searchFocusNode.requestFocus();
                      }
                    });
                  },
                ),
                Expanded(
                  child: IndexedStack(
                    index: overlayState.activeTab.index,
                    children: [
                      const HomeScreen(),
                      SearchScreen(focusNode: _searchFocusNode),
                      const LibraryScreen(),
                      const SettingsScreen(),
                    ],
                  ),
                ),
              ],
            ),

            // Playback Notice + Floating Mini-Player + Bottom Nav Dock
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: AnimatedSlide(
                offset: (keyboardOpen || overlayState.nowPlayingOpen)
                    ? const Offset(0, 1.15)
                    : Offset.zero,
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (playerState.playbackNotice != null)
                      _PlaybackNoticeBanner(
                        message: playerState.playbackNotice!,
                        onDismiss: playerNotifier.clearNotice,
                      ),
                    const PlayerBar(),
                    _ObsidianBottomNav(
                      activeTab: overlayState.activeTab,
                      safeBottom: safeBottom,
                      onSelect: _selectTab,
                    ),
                  ],
                ),
              ),
            ),

            // Full-Screen Now Playing Sheet + Up Next / Lyrics Drawer
            const Positioned.fill(
              child: NowPlayingSheet(),
            ),

            // Know About Artist Modal
            if (overlayState.artistInfo != null)
              Positioned.fill(
                child: ArtistInfoModal(target: overlayState.artistInfo!),
              ),

            // Track Action Menu Sheet
            if (overlayState.trackMenu != null)
              Positioned.fill(
                child: TrackActionSheet(target: overlayState.trackMenu!),
              ),

            // Global Floating Toast Pill
            Positioned(
              left: 20,
              right: 20,
              bottom: overlayState.nowPlayingOpen
                  ? safeBottom + 86
                  : safeBottom + 152,
              child: IgnorePointer(
                child: Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: playerState.toastMessage == null
                        ? const SizedBox.shrink()
                        : _ToastPill(
                            key: ValueKey(playerState.toastMessage),
                            message: playerState.toastMessage!,
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ObsidianTopBar extends StatelessWidget {
  const _ObsidianTopBar({
    required this.safeTop,
    required this.activeTab,
    required this.onSearchPressed,
  });

  final double safeTop;
  final AppTab activeTab;
  final VoidCallback onSearchPressed;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(16, safeTop + 8, 12, 10),
      decoration: const BoxDecoration(
        color: Color(0xEB090B10),
        border: Border(
          bottom: BorderSide(color: RiVibeColors.borderSubtle),
        ),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset(
              'assets/images/rivibe-logo.png',
              width: 28,
              height: 28,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'R',
                  style: TextStyle(
                    color: Colors.black,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            'RiVibe',
            style: brandCursiveStyle(fontSize: 25),
          ),
          const Spacer(),
          if (activeTab != AppTab.search)
            IconButton(
              tooltip: 'Quick search',
              onPressed: onSearchPressed,
              style: IconButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.06),
                minimumSize: const Size(36, 36),
                padding: EdgeInsets.zero,
              ),
              icon: const Icon(
                Icons.search_rounded,
                size: 20,
                color: RiVibeColors.textSecondary,
              ),
            ),
        ],
      ),
    );
  }
}

class _ObsidianBottomNav extends StatelessWidget {
  const _ObsidianBottomNav({
    required this.activeTab,
    required this.safeBottom,
    required this.onSelect,
  });

  final AppTab activeTab;
  final double safeBottom;
  final ValueChanged<AppTab> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(bottom: safeBottom),
      decoration: const BoxDecoration(
        color: Color(0xF50B0E14),
        border: Border(
          top: BorderSide(color: RiVibeColors.borderSubtle),
        ),
      ),
      child: NavigationBarTheme(
        data: NavigationBarThemeData(
          backgroundColor: Colors.transparent,
          elevation: 0,
          height: 62,
          indicatorColor: RiVibeColors.accentSoft,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? RiVibeColors.accentBright : RiVibeColors.textMuted,
            );
          }),
          iconTheme: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return IconThemeData(
              size: 22,
              color: selected ? RiVibeColors.accentBright : RiVibeColors.textMuted,
            );
          }),
        ),
        child: NavigationBar(
          selectedIndex: activeTab.index,
          onDestinationSelected: (idx) => onSelect(AppTab.values[idx]),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.search_rounded),
              selectedIcon: Icon(Icons.search_rounded),
              label: 'Search',
            ),
            NavigationDestination(
              icon: Icon(Icons.library_music_outlined),
              selectedIcon: Icon(Icons.library_music_rounded),
              label: 'Library',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings_rounded),
              label: 'Settings',
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaybackNoticeBanner extends StatelessWidget {
  const _PlaybackNoticeBanner({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xEC1A1424),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: RiVibeColors.accent.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline_rounded, size: 16, color: RiVibeColors.accentBright),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: RiVibeColors.textPrimary),
            ),
          ),
          GestureDetector(
            onTap: onDismiss,
            child: const Padding(
              padding: EdgeInsets.only(left: 8),
              child: Icon(Icons.close_rounded, size: 16, color: RiVibeColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToastPill extends StatelessWidget {
  const _ToastPill({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xF0151A26),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.48),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: RiVibeColors.textPrimary,
        ),
      ),
    );
  }
}
