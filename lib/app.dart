import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/haptics.dart';
import 'core/theme.dart';
import 'models/music_models.dart';
import 'services/app_update_service.dart';
import 'services/intent_link_handler.dart';
import 'screens/history_screen.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/search_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/stats_screen.dart';
import 'state/app_providers.dart';
import 'state/auth_provider.dart';
import 'state/library_provider.dart';
import 'state/overlay_provider.dart';
import 'state/player_provider.dart';
import 'state/settings_provider.dart';
import 'widgets/frosted.dart';
import 'widgets/account_auth_sheet.dart';
import 'widgets/artist_info_modal.dart';
import 'widgets/category_browse_sheet.dart';
import 'widgets/now_playing_sheet.dart';
import 'widgets/player_bar.dart';
import 'widgets/remote_playlist_sheet.dart';
import 'widgets/track_action_sheet.dart';

class RiVibeApp extends ConsumerWidget {
  const RiVibeApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pureBlack = ref.watch(
      settingsProvider.select((s) => s.pureBlackOled),
    );
    return MaterialApp(
      title: 'RiVibe',
      debugShowCheckedModeBanner: false,
      theme: buildRiVibeTheme(pureBlack: pureBlack),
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
  final IntentLinkService _intentLinkService = IntentLinkService();
  DateTime? _lastBackPressedAt;
  Timer? _updateCheckTimer;

  @override
  void initState() {
    super.initState();
    _updateCheckTimer = Timer(const Duration(seconds: 3), _checkForUpdateOnLaunch);
    if (!kIsWeb) {
      unawaited(_intentLinkService.initialize(_handleSharedIntent));
    }
  }

  @override
  void dispose() {
    _updateCheckTimer?.cancel();
    _intentLinkService.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _handleSharedIntent(String raw) {
    if (!mounted) return;
    final target = parseSharedIntentText(raw);
    if (target == null) return;

    final playerNotifier = ref.read(playerProvider.notifier);
    final overlayNotifier = ref.read(overlayProvider.notifier);
    final libraryNotifier = ref.read(libraryProvider.notifier);

    switch (target.kind) {
      case IntentTargetKind.youtubeTrack:
        final videoId = target.videoId!;
        final sharedTrack = Track(
          id: 'yt-$videoId',
          title: 'Shared Track',
          artist: 'YouTube Music',
          album: 'Shared Link',
          artworkUrl: 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
          youtubeVideoId: videoId,
          streamType: StreamType.youtube,
          durationSec: 0,
          genres: const ['YouTube Music'],
          moods: const ['for-you'],
          source: MusicProviderId.youtube,
        );
        playerNotifier.showToast('Playing shared track...');
        unawaited(
          playerNotifier.playTrack(
            sharedTrack,
            contextTracks: [sharedTrack],
            appendSimilar: true,
          ),
        );
      case IntentTargetKind.youtubePlaylist:
        final playlistId = target.playlistId!;
        playerNotifier.showToast('Opening shared playlist...');
        overlayNotifier.openRemotePlaylist(
          RemotePlaylistSummary(
            id: playlistId,
            title: 'Shared Playlist',
            playlistId: playlistId,
            itemType: 'playlist',
          ),
        );
      case IntentTargetKind.searchQuery:
        final query = target.query!;
        overlayNotifier.selectTab(AppTab.search);
        libraryNotifier.setSearchQuery(query);
        playerNotifier.showToast('Searching "$query"...');
    }
  }

  Future<void> _checkForUpdateOnLaunch() async {
    try {
      final bridge = ref.read(nativeAudioBridgeProvider);
      if (!bridge.isNativeAvailable) return;
      final buildInfo = await bridge.getAppBuildInfo();
      if (((buildInfo['lastUpdateTimeMs'] as num?)?.toInt() ?? 0) <= 0) return;

      final updater = ref.read(appUpdateServiceProvider);
      final update = await updater.checkForUpdate();
      if (!mounted || !update.hasUpdate || update.downloadUrl.isEmpty) return;

      final isOled = Theme.of(context).scaffoldBackgroundColor == Colors.black;
      await showDialog<void>(
        context: context,
        barrierColor: isOled ? const Color(0xB8000000) : null,
        builder: (ctx) => AlertDialog(
          backgroundColor: isOled ? const Color(0xFF000000) : const Color(0xFF10131C),
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
              color: isOled ? const Color(0x28FFFFFF) : Colors.transparent,
            ),
          ),
          title: const Text('Update Available'),
          content: Text(
            'A newer RiVibe build (${update.releaseName}) is ready. Install it now without losing your playlists or cache?',
            style: const TextStyle(fontSize: 13.5, color: RiVibeColors.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Later'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
              onPressed: () {
                Navigator.of(ctx).pop();
                _installLaunchUpdate(updater, update);
              },
              child: const Text('Update Now'),
            ),
          ],
        ),
      );
    } catch (_) {}
  }

  Future<void> _installLaunchUpdate(AppUpdateService updater, AppReleaseUpdate update) async {
    final playerNotifier = ref.read(playerProvider.notifier);
    try {
      playerNotifier.showToast('Downloading ${update.assetName}...');
      final status = await updater.downloadAndInstall(update);
      if (!mounted) return;
      if (status == 'permission_required') {
        playerNotifier.showToast('Allow "Install unknown apps", then open Settings -> Check Updates');
      } else if (status == 'signature_mismatch') {
        playerNotifier.showToast(
          'Update key differs from installed app; install via USB or add GitHub keystore secrets',
        );
      } else if (status == 'older_version') {
        playerNotifier.showToast('You already have this build or newer installed');
      }
    } catch (e) {
      if (mounted) {
        playerNotifier.showToast('Update failed: $e');
      }
    }
  }

  void _selectTab(AppTab tab) {
    RiVibeHaptics.selection();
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

    // Layer 4: Focused search keyboard/input or open Settings
    if (_searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
      return;
    }
    if (overlay.settingsOpen) {
      overlayNotifier.closeSettings();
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
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        // Keep root tabs stable during soft-keyboard animations; individual
        // scrollable views apply bottom viewInsets padding cleanly.
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Base App Content Column: Adaptive Safe Top Bar + Lazy Preserved Tabs
            Column(
              children: [
                const _ObsidianTopBar(),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _TabContentStack(
                        searchFocusNode: _searchFocusNode,
                      ),
                      const _BrowseOverlayLayer(),
                      const _SettingsOverlayLayer(),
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

    return RepaintBoundary(
      child: IndexedStack(
        index: activeTab.index,
        children: [
          const HomeScreen(),
          _activatedTabs.contains(AppTab.search.index)
              ? SearchScreen(focusNode: widget.searchFocusNode)
              : const SizedBox.shrink(),
          _activatedTabs.contains(AppTab.library.index)
              ? const LibraryScreen()
              : const SizedBox.shrink(),
          _activatedTabs.contains(AppTab.history.index)
              ? const HistoryScreen()
              : const SizedBox.shrink(),
          _activatedTabs.contains(AppTab.stats.index)
              ? const StatsScreen()
              : const SizedBox.shrink(),
        ],
      ),
    );
  }
}

class _ObsidianTopBar extends ConsumerWidget {
  const _ObsidianTopBar();

  static const _homeMoods = [
    MoodId.all,
    MoodId.chill,
    MoodId.focus,
    MoodId.lateNight,
    MoodId.workout,
    MoodId.indie,
    MoodId.jazz,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeTab = ref.watch(overlayProvider.select((s) => s.activeTab));
    final settingsOpen = ref.watch(overlayProvider.select((s) => s.settingsOpen));
    final browseOpen = ref.watch(
      overlayProvider.select(
        (s) => s.activeCategory != null || s.activeRemotePlaylist != null,
      ),
    );
    final activeMood = ref.watch(libraryProvider.select((s) => s.activeMood));
    final authUser = ref.watch(authProvider.select((s) => s.user));
    final showHomePills = activeTab == AppTab.home && !settingsOpen && !browseOpen;

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
        ),
        child: SafeArea(
          top: true,
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
            child: Row(
              children: [
                Semantics(
                  button: true,
                  label: 'Open profile and settings',
                  child: InkWell(
                    key: const ValueKey('profile-avatar-btn'),
                    onTap: () => showAccountAuthSheet(context),
                    borderRadius: BorderRadius.circular(999),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
                            color: Color(0xFFC5A3E0),
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            authUser?.initial ?? 'R',
                            style: const TextStyle(
                              color: Color(0xFF0A0D14),
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        if (authUser != null)
                          Positioned(
                            right: -1,
                            bottom: -1,
                            child: Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: const Color(0xFF93E8AE),
                                shape: BoxShape.circle,
                                border: Border.all(color: const Color(0xFF090B10), width: 1.5),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                if (showHomePills)
                  Expanded(
                    child: SizedBox(
                      height: 34,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _homeMoods.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) {
                          final mood = _homeMoods[idx];
                          final active = activeMood == mood;
                          final animMs = MediaQuery.disableAnimationsOf(context) ? 0 : 180;
                          return Semantics(
                            button: true,
                            selected: active,
                            label: '${mood.label} mood filter',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(999),
                              onTap: () {
                                RiVibeHaptics.selection();
                                ref.read(libraryProvider.notifier).setActiveMood(mood);
                              },
                              child: AnimatedContainer(
                                duration: Duration(milliseconds: animMs),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 15,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? Theme.of(context).colorScheme.primary
                                      : const Color(0xFF121620),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: active
                                        ? Theme.of(context).colorScheme.secondary
                                        : RiVibeColors.borderSubtle,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  mood.label,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: active
                                        ? Theme.of(context).colorScheme.onPrimary
                                        : RiVibeColors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Text(
                      settingsOpen
                          ? 'Settings'
                          : switch (activeTab) {
                              AppTab.home => 'Discover',
                              AppTab.search => 'Search',
                              AppTab.library => 'Your Library',
                              AppTab.history => 'Your History',
                              AppTab.stats => 'Your Stats',
                            },
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        color: RiVibeColors.textPrimary,
                      ),
                    ),
                  ),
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
    final settingsOpen = ref.watch(overlayProvider.select((s) => s.settingsOpen));
    final browseOpen = ref.watch(
      overlayProvider.select(
        (s) => s.activeCategory != null || s.activeRemotePlaylist != null,
      ),
    );
    final playbackNotice = ref.watch(playerProvider.select((s) => s.playbackNotice));
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 80;
    final hidden = keyboardOpen || nowPlayingOpen;
    final showShuffleFab = !settingsOpen && !browseOpen;
    final slideMs = MediaQuery.disableAnimationsOf(context) ? 0 : 220;

    return RepaintBoundary(
      child: IgnorePointer(
        ignoring: hidden,
        child: AnimatedSlide(
          offset: hidden ? const Offset(0, 1.15) : Offset.zero,
          duration: Duration(milliseconds: slideMs),
          curve: Curves.easeOutCubic,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (showShuffleFab)
                Padding(
                  padding: const EdgeInsets.only(right: 18, bottom: 10),
                  child: _GlobalShuffleFab(activeTab: activeTab),
                ),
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

class _GlobalShuffleFab extends ConsumerWidget {
  const _GlobalShuffleFab({required this.activeTab});
  final AppTab activeTab;

  Future<void> _onShufflePressed(WidgetRef ref) async {
    final lib = ref.read(libraryProvider);
    final playerNotifier = ref.read(playerProvider.notifier);
    final overlay = ref.read(overlayProvider);
    final catalogById = {for (final t in lib.catalog) t.id: t};

    List<Track> candidates = const [];
    switch (activeTab) {
      case AppTab.home:
        candidates = lib.homeTracks.isNotEmpty ? lib.homeTracks : lib.catalog;
      case AppTab.search:
        final fromSearch = <Track>[
          ...?lib.matchedArtistProfile?.topTracks,
          ...lib.searchResults,
        ];
        candidates = fromSearch.isNotEmpty
            ? fromSearch
            : (lib.homeTracks.isNotEmpty ? lib.homeTracks : lib.catalog);
      case AppTab.library:
        final activePlaylistId = overlay.activePlaylistId;
        if (activePlaylistId != null) {
          final pl = lib.playlists.where((p) => p.id == activePlaylistId).firstOrNull;
          if (pl != null) {
            candidates = pl.trackIds.map((id) => catalogById[id]).whereType<Track>().toList();
          }
        } else {
          candidates = switch (overlay.librarySubTab) {
            'liked' => lib.likedTracks,
            'local' => lib.localTracks,
            'cached' => lib.cachedEntries.map((e) => e.toTrack()).toList(),
            _ => <Track>[
                for (final p in lib.playlists)
                  ...p.trackIds.map((id) => catalogById[id]).whereType<Track>(),
                ...lib.likedTracks,
              ],
          };
        }
        if (candidates.isEmpty) {
          candidates = lib.homeTracks.isNotEmpty ? lib.homeTracks : lib.catalog;
        }
      case AppTab.history:
        final rawEntries = await ref.read(historyStorageProvider).fetchAll(limit: 500);
        final filtered = applyHistoryFilters(
          rawEntries,
          localOnly: ref.read(historyLocalOnlyProvider),
          query: ref.read(historyQueryProvider),
        );
        candidates = filtered
            .map((e) => trackFromHistoryEntry(e, catalogById))
            .toList(growable: false);
      case AppTab.stats:
        final rawEntries = await ref.read(historyStorageProvider).fetchAll(limit: 500);
        candidates = rawEntries.isNotEmpty
            ? rawEntries.map((e) => trackFromHistoryEntry(e, catalogById)).toList(growable: false)
            : (lib.homeTracks.isNotEmpty ? lib.homeTracks : lib.catalog);
    }

    final seen = <String>{};
    final unique = <Track>[
      for (final t in candidates)
        if (seen.add(t.id)) t,
    ];
    if (unique.isEmpty) {
      playerNotifier.showToast('No tracks available to shuffle');
      return;
    }

    unique.shuffle(math.Random());
    await playerNotifier.playTrack(unique.first, contextTracks: unique);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return FloatingActionButton.small(
      key: const ValueKey('global-shuffle-fab'),
      heroTag: 'global_shuffle_fab',
      tooltip: 'Shuffle play',
      backgroundColor: scheme.primary,
      onPressed: () {
        RiVibeHaptics.light();
        _onShufflePressed(ref);
      },
      child: Icon(Icons.shuffle_rounded, color: scheme.onPrimary),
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

class _SettingsOverlayLayer extends ConsumerWidget {
  const _SettingsOverlayLayer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsOpen = ref.watch(overlayProvider.select((s) => s.settingsOpen));
    if (!settingsOpen) return const SizedBox.shrink();
    return const SettingsScreen();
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
    final switchMs = MediaQuery.disableAnimationsOf(context) ? 0 : 220;

    return Positioned(
      left: 20,
      right: 20,
      bottom: nowPlayingOpen ? safeBottom + 86 : safeBottom + 164,
      child: IgnorePointer(
        child: Center(
          child: AnimatedSwitcher(
            duration: Duration(milliseconds: switchMs),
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
      tab: AppTab.history,
      icon: Icons.history_rounded,
      activeIcon: Icons.history_rounded,
      label: 'History',
    ),
    (
      tab: AppTab.stats,
      icon: Icons.bar_chart_outlined,
      activeIcon: Icons.bar_chart_rounded,
      label: 'Stats',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final bottomInset = math.max(6.0, safeBottom - 2.0);
    final animMs = MediaQuery.disableAnimationsOf(context) ? 0 : 200;
    final navBase = Theme.of(context).scaffoldBackgroundColor;

    return Container(
      key: const ValueKey('bottom-nav-bar'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            navBase.withValues(alpha: 0.0),
            navBase.withValues(alpha: 0.86),
          ],
        ),
      ),
      padding: EdgeInsets.fromLTRB(12, 2, 12, bottomInset),
      child: Frosted(
        radius: 25,
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _items.map((item) {
                final selected = activeTab == item.tab;
                final fg = selected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.58);
                return Expanded(
                  child: Semantics(
                    button: true,
                    selected: selected,
                    label: item.label,
                    child: InkWell(
                      onTap: () => onSelect(item.tab),
                      customBorder: const StadiumBorder(),
                      child: AnimatedContainer(
                        duration: Duration(milliseconds: animMs),
                        curve: Curves.easeOutCubic,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: selected ? 0.13 : 0.0),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              selected ? item.activeIcon : item.icon,
                              size: 20,
                              color: fg,
                            ),
                            Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textScaler: MediaQuery.textScalerOf(context)
                                  .clamp(maxScaleFactor: 1.2),
                              style: TextStyle(
                                fontSize: 10,
                                height: 1.2,
                                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                color: fg,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(growable: false),
            ),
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
    return Semantics(
      liveRegion: true,
      container: true,
      label: message,
      child: Container(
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
            IconButton(
              tooltip: 'Dismiss notice',
              visualDensity: VisualDensity.compact,
              onPressed: onDismiss,
              icon: const Icon(Icons.close_rounded, size: 16, color: RiVibeColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToastPill extends StatelessWidget {
  const _ToastPill({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: message,
      child: Container(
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
      ),
    );
  }
}
