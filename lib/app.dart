import 'dart:async';
import 'dart:math' as math;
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
import 'widgets/category_browse_sheet.dart';
import 'widgets/now_playing_sheet.dart';
import 'widgets/player_bar.dart';
import 'widgets/remote_playlist_sheet.dart';
import 'widgets/track_action_sheet.dart';

class RiVibeApp extends StatelessWidget {
  const RiVibeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RiVibe',
      debugShowCheckedModeBanner: false,
      theme: buildRiVibeTheme(),
      home: const _RiVibeBootstrapShell(),
    );
  }
}

class _RiVibeBootstrapShell extends ConsumerStatefulWidget {
  const _RiVibeBootstrapShell();

  @override
  ConsumerState<_RiVibeBootstrapShell> createState() => _RiVibeBootstrapShellState();
}

class _RiVibeBootstrapShellState extends ConsumerState<_RiVibeBootstrapShell> {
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

    // Layer 1: Track menu, artist modal, category browse & remote playlist
    if (overlay.trackMenu != null) {
      overlayNotifier.closeTrackMenu();
      return;
    }
    if (overlay.artistInfo != null) {
      overlayNotifier.closeArtistInfo();
      return;
    }
    if (overlay.activeRemotePlaylist != null) {
      overlayNotifier.closeRemotePlaylist();
      return;
    }
    if (overlay.activeCategory != null) {
      overlayNotifier.closeCategory();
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
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleHardwareBack();
        }
      },
      child: Scaffold(
        backgroundColor: RiVibeColors.bgCanvas,
        // Keep root tabs stable during soft-keyboard animations; individual
        // scrollable views apply bottom viewInsets padding cleanly.
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Base App Content Column: Adaptive Safe Top Bar + Lazy Preserved Tabs
            Column(
              children: [
                _ObsidianTopBar(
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
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _TabContentStack(
                        searchFocusNode: _searchFocusNode,
                      ),
                      const _BrowseOverlayLayer(),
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
              child: _BottomDockLayer(onSelectTab: _selectTab),
            ),

            // Full-Screen Now Playing Sheet + Up Next / Lyrics Drawer
            const Positioned.fill(
              child: NowPlayingSheet(),
            ),

            // Modal Stack (Artist Info & Track Menu)
            const Positioned.fill(
              child: _OverlayModalLayer(),
            ),

            // Global Floating Toast Pill
            const _ToastOverlayLayer(),
          ],
        ),
      ),
    );
  }
}

class _TabContentStack extends ConsumerStatefulWidget {
  const _TabContentStack({required this.searchFocusNode});
  final FocusNode searchFocusNode;

  @override
  ConsumerState<_TabContentStack> createState() => _TabContentStackState();
}

class _TabContentStackState extends ConsumerState<_TabContentStack> {
  final Set<int> _activatedTabs = {AppTab.home.index};

  @override
  Widget build(BuildContext context) {
    final activeTab = ref.watch(overlayProvider.select((s) => s.activeTab));
    _activatedTabs.add(activeTab.index);

    return IndexedStack(
      index: activeTab.index,
      children: [
        const HomeScreen(),
        _activatedTabs.contains(AppTab.search.index)
            ? SearchScreen(focusNode: widget.searchFocusNode)
            : const SizedBox.shrink(),
        _activatedTabs.contains(AppTab.library.index)
            ? const LibraryScreen()
            : const SizedBox.shrink(),
        _activatedTabs.contains(AppTab.settings.index)
            ? const SettingsScreen()
            : const SizedBox.shrink(),
      ],
    );
  }
}

class _ObsidianTopBar extends ConsumerWidget {
  const _ObsidianTopBar({required this.onSearchPressed});
  final VoidCallback onSearchPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeTab = ref.watch(overlayProvider.select((s) => s.activeTab));

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: Color(0xEB090B10),
          border: Border(
            bottom: BorderSide(color: RiVibeColors.borderSubtle),
          ),
        ),
        child: SafeArea(
          top: true,
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 12, 6),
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
                  style: brandCursiveStyle(fontSize: 24),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Listening history',
                  onPressed: () =>
                      ref.read(overlayProvider.notifier).selectLibrarySubTab('history'),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.06),
                    minimumSize: const Size(36, 36),
                    padding: EdgeInsets.zero,
                  ),
                  icon: const Icon(
                    Icons.history_rounded,
                    size: 19,
                    color: RiVibeColors.textSecondary,
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Listening stats',
                  onPressed: () =>
                      ref.read(overlayProvider.notifier).selectLibrarySubTab('stats'),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.06),
                    minimumSize: const Size(36, 36),
                    padding: EdgeInsets.zero,
                  ),
                  icon: const Icon(
                    Icons.insights_rounded,
                    size: 19,
                    color: RiVibeColors.textSecondary,
                  ),
                ),
                if (activeTab != AppTab.search) ...[
                  const SizedBox(width: 6),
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomDockLayer extends ConsumerWidget {
  const _BottomDockLayer({required this.onSelectTab});
  final ValueChanged<AppTab> onSelectTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeTab = ref.watch(overlayProvider.select((s) => s.activeTab));
    final nowPlayingOpen = ref.watch(overlayProvider.select((s) => s.nowPlayingOpen));
    final playbackNotice = ref.watch(playerProvider.select((s) => s.playbackNotice));
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 80;
    final hidden = keyboardOpen || nowPlayingOpen;

    return RepaintBoundary(
      child: IgnorePointer(
        ignoring: hidden,
        child: AnimatedSlide(
          offset: hidden ? const Offset(0, 1.15) : Offset.zero,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (playbackNotice != null)
                _PlaybackNoticeBanner(
                  message: playbackNotice,
                  onDismiss: ref.read(playerProvider.notifier).clearNotice,
                ),
              const PlayerBar(),
              _ObsidianBottomNav(
                activeTab: activeTab,
                onSelect: onSelectTab,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrowseOverlayLayer extends ConsumerWidget {
  const _BrowseOverlayLayer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeCategory = ref.watch(overlayProvider.select((s) => s.activeCategory));
    final activeRemotePlaylist =
        ref.watch(overlayProvider.select((s) => s.activeRemotePlaylist));

    if (activeCategory == null && activeRemotePlaylist == null) {
      return const SizedBox.shrink();
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        if (activeCategory != null) CategoryBrowseSheet(category: activeCategory),
        if (activeRemotePlaylist != null) RemotePlaylistSheet(summary: activeRemotePlaylist),
      ],
    );
  }
}

class _OverlayModalLayer extends ConsumerWidget {
  const _OverlayModalLayer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artistInfo = ref.watch(overlayProvider.select((s) => s.artistInfo));
    final trackMenu = ref.watch(overlayProvider.select((s) => s.trackMenu));

    if (artistInfo == null && trackMenu == null) {
      return const SizedBox.shrink();
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        if (artistInfo != null) ArtistInfoModal(target: artistInfo),
        if (trackMenu != null) TrackActionSheet(target: trackMenu),
      ],
    );
  }
}

class _ToastOverlayLayer extends ConsumerWidget {
  const _ToastOverlayLayer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toastMessage = ref.watch(playerProvider.select((s) => s.toastMessage));
    final nowPlayingOpen = ref.watch(overlayProvider.select((s) => s.nowPlayingOpen));
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;

    return Positioned(
      left: 20,
      right: 20,
      bottom: nowPlayingOpen ? safeBottom + 86 : safeBottom + 152,
      child: IgnorePointer(
        child: Center(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: toastMessage == null
                ? const SizedBox.shrink()
                : _ToastPill(
                    key: ValueKey(toastMessage),
                    message: toastMessage,
                  ),
          ),
        ),
      ),
    );
  }
}

class _ObsidianBottomNav extends StatelessWidget {
  const _ObsidianBottomNav({
    required this.activeTab,
    required this.onSelect,
  });

  final AppTab activeTab;
  final ValueChanged<AppTab> onSelect;

  static const _items = [
    (
      tab: AppTab.home,
      icon: Icons.home_outlined,
      activeIcon: Icons.home_rounded,
      label: 'Home',
    ),
    (
      tab: AppTab.search,
      icon: Icons.search_rounded,
      activeIcon: Icons.search_rounded,
      label: 'Search',
    ),
    (
      tab: AppTab.library,
      icon: Icons.library_music_outlined,
      activeIcon: Icons.library_music_rounded,
      label: 'Library',
    ),
    (
      tab: AppTab.settings,
      icon: Icons.settings_outlined,
      activeIcon: Icons.settings_rounded,
      label: 'Settings',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final bottomInset = math.max(2.0, safeBottom - 4.0);

    return Material(
      color: const Color(0xFF0A0D14),
      child: Container(
        decoration: const BoxDecoration(
          border: Border(
            top: BorderSide(color: RiVibeColors.borderSubtle),
          ),
        ),
        padding: EdgeInsets.only(top: 4, bottom: bottomInset),
        child: SizedBox(
          height: 46,
          child: Row(
            children: _items.map((item) {
              final selected = activeTab == item.tab;
              final fg = selected ? RiVibeColors.accentBright : RiVibeColors.textMuted;
              return Expanded(
                child: InkWell(
                  onTap: () => onSelect(item.tab),
                  borderRadius: BorderRadius.circular(12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: 42,
                        height: 24,
                        decoration: BoxDecoration(
                          color: selected ? RiVibeColors.accentSoft : Colors.transparent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          selected ? item.activeIcon : item.icon,
                          size: 20,
                          color: fg,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          color: fg,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(growable: false),
          ),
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
