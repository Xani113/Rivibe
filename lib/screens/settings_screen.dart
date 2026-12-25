import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/haptics.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import '../state/app_providers.dart';
import '../state/auth_provider.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';
import '../state/settings_provider.dart';
import '../widgets/artwork_image.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  static const List<({String code, String label})> _countryOptions = [
    (code: 'AUTO', label: 'Auto (Device Region)'),
    (code: 'US', label: 'United States (US)'),
    (code: 'IN', label: 'India (IN)'),
    (code: 'GB', label: 'United Kingdom (GB)'),
    (code: 'JP', label: 'Japan (JP)'),
    (code: 'KR', label: 'South Korea (KR)'),
    (code: 'DE', label: 'Germany (DE)'),
    (code: 'FR', label: 'France (FR)'),
    (code: 'BR', label: 'Brazil (BR)'),
    (code: 'CA', label: 'Canada (CA)'),
    (code: 'AU', label: 'Australia (AU)'),
  ];

  late final TextEditingController _backendCtrl = TextEditingController(
    text: ref.read(libraryProvider).apiVault.backendUrl,
  );

  int _diskCacheBytes = 0;
  bool _loadingCacheStats = false;
  bool _clearingCache = false;
  bool _busyBackup = false;
  bool _checkingUpdate = false;
  bool _installingUpdate = false;
  String _buildLabel = 'v1.0.0';

  @override
  void initState() {
    super.initState();
    _refreshCacheStats();
    _loadBuildInfo();
  }

  Future<void> _loadBuildInfo() async {
    final info = await ref.read(nativeAudioBridgeProvider).getAppBuildInfo();
    final ver = (info['versionName'] ?? '1.0.0').toString();
    final code = (info['versionCode'] as num?)?.toInt();
    if (mounted) {
      setState(() {
        _buildLabel = code != null ? 'v$ver (build $code)' : 'v$ver';
      });
    }
  }

  @override
  void dispose() {
    _backendCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshCacheStats() async {
    if (_loadingCacheStats) return;
    _loadingCacheStats = true;
    var totalBytes = 0;
    try {
      final tempDir = await getTemporaryDirectory();
      if (await tempDir.exists()) {
        await for (final entity in tempDir.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            try {
              totalBytes += await entity.length();
            } catch (_) {}
          }
        }
      }
    } catch (_) {
      totalBytes = 0;
    } finally {
      _loadingCacheStats = false;
    }
    if (mounted) {
      setState(() => _diskCacheBytes = totalBytes);
    }
  }

  Future<void> _clearCaches() async {
    if (_clearingCache) return;
    setState(() => _clearingCache = true);
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      await ref.read(nativeAudioBridgeProvider).clearStreamCache();
      await RiVibeImageCacheManager.emptyAll();
      await _refreshCacheStats();
      if (mounted) {
        ref.read(playerProvider.notifier).showToast('Cleared image & stream cache');
      }
    } finally {
      if (mounted) {
        setState(() => _clearingCache = false);
      }
    }
  }

  Future<void> _checkForUpdates() async {
    if (_checkingUpdate || _installingUpdate) return;
    setState(() => _checkingUpdate = true);
    final playerNotifier = ref.read(playerProvider.notifier);
    try {
      final updater = ref.read(appUpdateServiceProvider);
      final update = await updater.checkForUpdate();
      if (!mounted) return;
      if (!update.hasUpdate || update.downloadUrl.isEmpty) {
        playerNotifier.showToast(
          update.isDebugSigned
              ? 'GitHub CI build is debug-signed; add keystore secrets for OTA'
              : 'RiVibe is up to date (${update.currentVersion})',
        );
        return;
      }

      setState(() {
        _checkingUpdate = false;
        _installingUpdate = true;
      });
      playerNotifier.showToast('Downloading ${update.assetName}...');
      final status = await updater.downloadAndInstall(update);
      if (!mounted) return;
      if (status == 'permission_required') {
        playerNotifier.showToast('Allow "Install unknown apps", then tap Update again');
      } else if (status == 'signature_mismatch') {
        playerNotifier.showToast(
          'Update key differs from installed app; install via USB or add GitHub keystore secrets',
        );
      } else if (status == 'older_version') {
        playerNotifier.showToast('You already have a newer build installed');
      } else if (status == 'invalid_apk') {
        playerNotifier.showToast('Downloaded update package was invalid');
      } else {
        playerNotifier.showToast('Installer opened for ${update.releaseName}');
      }
    } catch (e) {
      if (mounted) {
        playerNotifier.showToast('Update check failed: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _checkingUpdate = false;
          _installingUpdate = false;
        });
      }
    }
  }

  Future<void> _exportBackup() async {
    if (_busyBackup) return;
    setState(() => _busyBackup = true);
    try {
      final storage = ref.read(storageServiceProvider);
      final bridge = ref.read(nativeAudioBridgeProvider);
      final accountsVault = await ref.read(authSyncServiceProvider).exportAccountVaultMap();
      final now = DateTime.now();
      final dateStamp =
          '${now.year.toString().padLeft(4, '0')}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final jsonPayload = storage.exportBackupJson(accountsVault: accountsVault);
      final ok = await bridge.exportBackupFile(
        jsonPayload: jsonPayload,
        fileName: 'rivibe-backup-$dateStamp.json',
      );
      if (mounted) {
        ref.read(playerProvider.notifier).showToast(
              ok ? 'Backup exported successfully' : 'Backup export cancelled',
            );
      }
    } catch (e) {
      if (mounted) {
        ref.read(playerProvider.notifier).showToast('Backup export failed: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _busyBackup = false);
      }
    }
  }

  Future<void> _importBackup() async {
    if (_busyBackup) return;
    setState(() => _busyBackup = true);
    try {
      final bridge = ref.read(nativeAudioBridgeProvider);
      final storage = ref.read(storageServiceProvider);
      final rawJson = await bridge.importBackupFile();
      if (rawJson == null || rawJson.trim().isEmpty) {
        if (mounted) {
          ref.read(playerProvider.notifier).showToast('Backup import cancelled');
        }
        return;
      }
      final summary = await storage.importBackupJson(rawJson);
      try {
        await ref.read(authProvider.notifier).restoreAccountRecoveryJson(rawJson);
      } catch (_) {}
      ref.read(settingsProvider.notifier).reloadFromStorage();
      ref.read(libraryProvider.notifier).reloadFromStorage();
      if (!mounted) return;
      _backendCtrl.text = ref.read(libraryProvider).apiVault.backendUrl;
      ref.read(playerProvider.notifier).showToast(
            'Restored ${summary.playlistCount} playlists & ${summary.trackCount} tracks',
          );
    } on FormatException catch (e) {
      if (mounted) {
        ref.read(playerProvider.notifier).showToast('Invalid backup: ${e.message}');
      }
    } catch (e) {
      if (mounted) {
        ref.read(playerProvider.notifier).showToast('Backup import failed: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _busyBackup = false);
      }
    }
  }

  void _openCountryPicker(String currentCountry) {
    final settingsNotifier = ref.read(settingsProvider.notifier);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF0E121B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.72),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 14, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Content Country',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const Divider(height: 1, color: RiVibeColors.borderSubtle),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: _countryOptions.map((opt) {
                    final selected = opt.code == currentCountry;
                    return ListTile(
                      title: Text(
                        opt.label,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? RiVibeColors.accentBright : RiVibeColors.textPrimary,
                        ),
                      ),
                      trailing: selected
                          ? const Icon(Icons.check_rounded, color: RiVibeColors.accentBright)
                          : null,
                      onTap: () {
                        settingsNotifier.setContentCountry(opt.code);
                        Navigator.pop(ctx);
                      },
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 KB';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _countryLabel(String code) {
    return _countryOptions
            .where((o) => o.code == code)
            .map((o) => o.label)
            .firstOrNull ??
        code;
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final vault = ref.watch(libraryProvider.select((s) => s.apiVault));
    final cachedTotalBytes = ref.watch(libraryProvider.select((s) => s.cachedTotalBytes));
    final cachedCount = ref.watch(libraryProvider.select((s) => s.cachedEntries.length));
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final playerNotifier = ref.read(playerProvider.notifier);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;

    final releasesUrl = '${vault.githubRepoUrl.replaceAll(RegExp(r'/+$'), '')}/releases';
    final imgCache = PaintingBinding.instance.imageCache;
    final totalCacheBytes = imgCache.currentSizeBytes + _diskCacheBytes;

    return Material(
      color: RiVibeColors.bgCanvas,
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 6, 16, 122 + keyboardInset),
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Close settings',
                onPressed: ref.read(overlayProvider.notifier).closeSettings,
                icon: const Icon(Icons.arrow_back_rounded, size: 22),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
              ),
              const SizedBox(width: 6),
              const Text('Settings', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 14),

        // 1. Audio & Playback
        const _SectionHeader(title: 'AUDIO & PLAYBACK', icon: Icons.graphic_eq_rounded),
        const SizedBox(height: 8),
        _SettingsCard(
          children: [
            _SliderSettingRow(
              title: 'Crossfade',
              subtitle: settings.crossfadeSec == 0
                  ? 'Off — instant gapless transition'
                  : '${settings.crossfadeSec}s smooth equal-power overlap',
              valueText: settings.crossfadeSec == 0 ? 'Off' : '${settings.crossfadeSec}s',
              min: 0,
              max: 12,
              divisions: 12,
              value: settings.crossfadeSec.toDouble(),
              onChanged: (v) => settingsNotifier.setCrossfadeSec(v.round()),
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              title: 'Gapless Playback',
              subtitle: settings.crossfadeSec > 0
                  ? 'Crossfade overlap active when set above 0s'
                  : 'Eliminate silence between consecutive tracks',
              value: settings.gapless,
              onChanged: settingsNotifier.setGapless,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              title: 'Skip Silence',
              subtitle: 'Automatically trim silent intros & outros',
              value: settings.skipSilence,
              onChanged: settingsNotifier.setSkipSilence,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              title: 'Loudness Normalization',
              subtitle: 'Keep perceived volume steady across tracks',
              value: settings.loudnessNormalization,
              onChanged: settingsNotifier.setLoudnessNormalization,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              key: const ValueKey('settings-autoplay-toggle'),
              title: 'Autoplay',
              subtitle: 'Autoplay: Keep the music going with similar tracks when your queue ends.',
              value: settings.autoplayEnabled,
              onChanged: settingsNotifier.setAutoplayEnabled,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Audio Quality',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    settings.audioQuality.label,
                    style: const TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: AudioQuality.values.map((q) {
                      final selected = settings.audioQuality == q;
                      final shortLabel = switch (q) {
                        AudioQuality.auto => 'Auto',
                        AudioQuality.high => 'High',
                        AudioQuality.medium => 'Med',
                        AudioQuality.low => 'Low',
                      };
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => settingsNotifier.setAudioQuality(q),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: selected
                                    ? RiVibeColors.accent
                                    : RiVibeColors.bgElevated,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: selected
                                      ? RiVibeColors.accentBright
                                      : RiVibeColors.borderSubtle,
                                ),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                shortLabel,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: selected
                                      ? Colors.white
                                      : RiVibeColors.textSecondary,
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
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SliderSettingRow(
              title: 'Playback Speed',
              subtitle: 'Adjust tempo live without restarting track',
              valueText: '${settings.playbackSpeed.toStringAsFixed(2)}x',
              min: 0.5,
              max: 2.0,
              divisions: 30,
              value: settings.playbackSpeed,
              trailingResetLabel: settings.playbackSpeed != 1.0 ? '1.0x' : null,
              onReset: () => settingsNotifier.setPlaybackSpeed(1.0),
              onChanged: settingsNotifier.setPlaybackSpeed,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SliderSettingRow(
              title: 'Pitch Shift',
              subtitle: 'Shift musical key in semitones',
              valueText:
                  '${settings.pitchSemitones > 0 ? '+${settings.pitchSemitones}' : '${settings.pitchSemitones}'} st',
              min: -6,
              max: 6,
              divisions: 12,
              value: settings.pitchSemitones.toDouble(),
              trailingResetLabel: settings.pitchSemitones != 0 ? '0 st' : null,
              onReset: () => settingsNotifier.setPitchSemitones(0),
              onChanged: (v) => settingsNotifier.setPitchSemitones(v.round()),
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              title: 'Smart Tempo Crossfade',
              subtitle: 'Adjust overlap duration dynamically from track tempo & energy',
              value: settings.smartCrossfade,
              onChanged: settingsNotifier.setSmartCrossfade,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SliderSettingRow(
              title: 'Hardware Bass Boost',
              subtitle: 'Attached directly to active Android AudioSession',
              valueText: '${(settings.bassBoostStrength / 10).round()}%',
              min: 0,
              max: 1000,
              divisions: 20,
              value: settings.bassBoostStrength.toDouble(),
              trailingResetLabel: settings.bassBoostStrength > 0 ? 'Off' : null,
              onReset: () => settingsNotifier.setBassBoostStrength(0),
              onChanged: (v) => settingsNotifier.setBassBoostStrength(v.round()),
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              title: 'Per-Device Audio Profiles',
              subtitle: 'Auto-switch saved FX for Bluetooth, Wired & Speaker (${ref.watch(playerProvider.select((s) => s.activeAudioRoute.label))} active)',
              value: settings.autoSwitchDeviceProfile,
              onChanged: settingsNotifier.setAutoSwitchDeviceProfile,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: AudioOutputRoute.values.map((route) {
                    final saved = settings.deviceProfiles.containsKey(route.name);
                    return ActionChip(
                      label: Text(
                        saved ? 'Save to ${route.label} ✓' : 'Save current for ${route.label}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      backgroundColor: saved
                          ? RiVibeColors.accent.withValues(alpha: 0.2)
                          : RiVibeColors.bgElevated,
                      side: BorderSide(
                        color: saved ? RiVibeColors.accentBright : RiVibeColors.borderSubtle,
                      ),
                      onPressed: () {
                        settingsNotifier.saveDeviceProfile(
                          route,
                          DeviceAudioProfile(
                            preset: settings.activePreset,
                            crossfadeSec: settings.crossfadeSec,
                            loudnessNormalization: settings.loudnessNormalization,
                            bassBoostStrength: settings.bassBoostStrength,
                            reverbPreset: settings.reverbPreset,
                          ),
                        );
                        playerNotifier.showToast('Saved current FX to ${route.label} profile');
                      },
                    );
                  }).toList(growable: false),
                ),
              ),
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: const Icon(Icons.equalizer_rounded, color: RiVibeColors.accentBright),
              title: const Text(
                'System Equalizer',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Open Android audio effects panel',
                style: TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
              ),
              trailing: const Icon(Icons.chevron_right_rounded, color: RiVibeColors.textMuted),
              onTap: () async {
                final opened = await ref.read(nativeAudioBridgeProvider).openSystemEqualizer();
                if (!opened && mounted) {
                  playerNotifier.showToast('System Equalizer is unavailable on this device');
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 18),

        // 2. Content & Discovery
        const _SectionHeader(title: 'CONTENT & DISCOVERY', icon: Icons.explore_outlined),
        const SizedBox(height: 8),
        _SettingsCard(
          children: [
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: const Icon(Icons.public_rounded, color: RiVibeColors.accentBright),
              title: const Text(
                'Content Country',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                _countryLabel(settings.contentCountry),
                style: const TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
              ),
              trailing: const Icon(Icons.expand_more_rounded, color: RiVibeColors.textMuted),
              onTap: () => _openCountryPicker(settings.contentCountry),
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              title: 'Hide Explicit Tracks',
              subtitle: 'Filter explicit songs from Home, Search & Radio',
              value: settings.hideExplicit,
              onChanged: settingsNotifier.setHideExplicit,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              title: 'Studio Audio Enforcer',
              subtitle: 'Filter out 8D, slowed, live & reaction uploads in Radio & Home',
              value: settings.studioAudioOnly,
              onChanged: settingsNotifier.setStudioAudioOnly,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SliderSettingRow(
              title: 'Autoplay Energy Drift',
              subtitle: settings.autoplayEnergyBias < -0.15
                  ? 'Drifting calmer / chill'
                  : settings.autoplayEnergyBias > 0.15
                      ? 'Drifting higher energy'
                      : 'Faithful to active seed',
              valueText: settings.autoplayEnergyBias == 0
                  ? 'Seed'
                  : '${settings.autoplayEnergyBias > 0 ? '+' : ''}${settings.autoplayEnergyBias.toStringAsFixed(1)}',
              min: -1.0,
              max: 1.0,
              divisions: 10,
              value: settings.autoplayEnergyBias,
              trailingResetLabel: settings.autoplayEnergyBias.abs() > 0.05 ? 'Reset' : null,
              onReset: () => settingsNotifier.setAutoplayEnergyBias(0.0),
              onChanged: settingsNotifier.setAutoplayEnergyBias,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _BlockedRulesTile(),
          ],
        ),
        const SizedBox(height: 18),

        // 3. Appearance & Lyrics
        const _SectionHeader(title: 'APPEARANCE & LYRICS', icon: Icons.palette_outlined),
        const SizedBox(height: 8),
        _SettingsCard(
          children: [
            _SwitchSettingRow(
              key: const ValueKey('settings-pure-black-switch'),
              title: 'Pure Black (OLED)',
              subtitle: 'Use true #000000 background for deeper contrast & battery savings',
              value: settings.pureBlackOled,
              onChanged: (v) {
                RiVibeHaptics.selection();
                settingsNotifier.setPureBlackOled(v);
              },
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Accent Color',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: RiVibeColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Customize primary buttons, sliders, and active highlights',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: RiVibeColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: RiVibeAccentPreset.values.map((preset) {
                      final selected = settings.accentPreset == preset.name;
                      return Semantics(
                        button: true,
                        selected: selected,
                        label: '${preset.label} accent color',
                        child: InkWell(
                          key: ValueKey('settings-accent-${preset.name}'),
                          borderRadius: BorderRadius.circular(999),
                          onTap: () {
                            RiVibeHaptics.selection();
                            settingsNotifier.setAccentPreset(preset.name);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              color: selected
                                  ? preset.accent.withValues(alpha: 0.18)
                                  : Colors.white.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: selected ? preset.accentBright : RiVibeColors.borderSubtle,
                                width: selected ? 1.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 14,
                                  height: 14,
                                  decoration: BoxDecoration(
                                    color: preset.accent,
                                    shape: BoxShape.circle,
                                  ),
                                  alignment: Alignment.center,
                                  child: selected
                                      ? const Icon(Icons.check_rounded, size: 10, color: Colors.white)
                                      : null,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  preset.label,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                    color: selected
                                        ? RiVibeColors.textPrimary
                                        : RiVibeColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }).toList(growable: false),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              key: const ValueKey('settings-haptics-switch'),
              title: 'Haptic Feedback',
              subtitle: 'Subtle touch ticks on playback controls, tabs, and lyrics',
              value: settings.hapticsEnabled,
              onChanged: (v) {
                settingsNotifier.setHapticsEnabled(v);
                if (v) RiVibeHaptics.selection();
              },
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              title: 'Dynamic Album Tint',
              subtitle: 'Adapt Now Playing & progress accent to cover art',
              value: settings.dynamicAlbumTint,
              onChanged: settingsNotifier.setDynamicAlbumTint,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              title: 'Auto-Load Lyrics',
              subtitle: 'Automatically fetch synced lyrics when tracks start',
              value: settings.lyricsAutoLoad,
              onChanged: settingsNotifier.setLyricsAutoLoad,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SliderSettingRow(
              title: 'Lyrics Font Scale',
              subtitle: 'Preview: "Lost in the obsidian echo"',
              valueText: '${(settings.lyricsFontScale * 100).round()}%',
              min: 0.85,
              max: 1.4,
              divisions: 11,
              value: settings.lyricsFontScale,
              trailingResetLabel: settings.lyricsFontScale != 1.0 ? '100%' : null,
              onReset: () => settingsNotifier.setLyricsFontScale(1.0),
              onChanged: settingsNotifier.setLyricsFontScale,
            ),
          ],
        ),
        const SizedBox(height: 18),

        // 4. Privacy & Cache
        const _SectionHeader(title: 'PRIVACY & CACHE', icon: Icons.shield_outlined),
        const SizedBox(height: 8),
        _SettingsCard(
          children: [
            _SwitchSettingRow(
              title: 'Pause Listening History',
              subtitle: 'Temporarily stop recording plays to history',
              value: settings.pauseListenHistory,
              onChanged: settingsNotifier.setPauseListenHistory,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            _SwitchSettingRow(
              title: 'Auto-Cache Most Played Songs',
              subtitle: 'Store your most listened songs on device for offline playback',
              value: settings.autoCacheMostPlayed,
              onChanged: settingsNotifier.setAutoCacheMostPlayed,
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          'Offline Cache Rules',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '$cachedCount songs • ${_formatBytes(cachedTotalBytes)} / ${settings.maxOfflineCacheMb} MB',
                        style: const TextStyle(fontSize: 11.5, color: RiVibeColors.accentBright),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('After plays:', style: TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary)),
                      for (final plays in [2, 3, 5])
                        ChoiceChip(
                          label: Text('$plays+', style: const TextStyle(fontSize: 11.5)),
                          selected: settings.autoCacheMinPlays == plays,
                          selectedColor: RiVibeColors.accent,
                          onSelected: (_) => settingsNotifier.setAutoCacheMinPlays(plays),
                        ),
                      const SizedBox(width: 6),
                      const Text('Cap:', style: TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary)),
                      for (final cap in [250, 500, 1024])
                        ChoiceChip(
                          label: Text(cap >= 1024 ? '1 GB' : '$cap MB', style: const TextStyle(fontSize: 11.5)),
                          selected: settings.maxOfflineCacheMb == cap,
                          selectedColor: RiVibeColors.accent,
                          onSelected: (_) => settingsNotifier.setMaxOfflineCacheMb(cap),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Image & Stream Cache',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${imgCache.currentSize} memory images • ${_formatBytes(totalCacheBytes)} used',
                          style: const TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: _clearingCache ? null : _clearCaches,
                    icon: const Icon(Icons.cleaning_services_outlined, size: 15),
                    label: Text(
                      _clearingCache ? 'Clearing...' : 'Clear Cache',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // 5. Backup, Sync & About
        const _SectionHeader(title: 'BACKUP, SYNC & ABOUT', icon: Icons.backup_outlined),
        const SizedBox(height: 8),
        _SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'App Updates',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Installed: $_buildLabel • In-place APK updates',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: RiVibeColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                    onPressed: (_checkingUpdate || _installingUpdate) ? null : _checkForUpdates,
                    icon: const Icon(Icons.system_update_rounded, size: 16),
                    label: Text(
                      _installingUpdate
                          ? 'Downloading...'
                          : (_checkingUpdate ? 'Checking...' : 'Check Updates'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'JSON Backup & Restore',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 3),
                  const Text(
                    'Export or restore settings, playlists, liked songs & taste profile.',
                    style: TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                          onPressed: _busyBackup ? null : _exportBackup,
                          icon: const Icon(Icons.upload_file_rounded, size: 16),
                          label: const Text('Export Backup', style: TextStyle(fontSize: 12)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busyBackup ? null : _importBackup,
                          icon: const Icon(Icons.download_rounded, size: 16),
                          label: const Text('Import Backup', style: TextStyle(fontSize: 12)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: RiVibeColors.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'OPTIONAL BACKEND SYNC URL',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      color: RiVibeColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _backendCtrl,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'https://your-rivibe-backend.example.com',
                      filled: true,
                      fillColor: RiVibeColors.bgElevated,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () {
                          _backendCtrl.clear();
                          libraryNotifier.clearApiVault();
                          playerNotifier.showToast('Cleared custom settings');
                        },
                        icon: const Icon(Icons.refresh_rounded, size: 15),
                        label: const Text('Reset', style: TextStyle(fontSize: 12)),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                        onPressed: () {
                          libraryNotifier.updateApiVault(
                            vault.copyWith(backendUrl: _backendCtrl.text.trim()),
                          );
                          playerNotifier.showToast('Settings saved');
                        },
                        child: const Text('Save', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF121620),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: RiVibeColors.borderSubtle),
          ),
          child: const Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Android Native Media3 + Keyless Innertube',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Full-length YouTube Music streaming, lock-screen controls & recommendations run natively with zero API keys.',
                      style: TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
                    ),
                  ],
                ),
              ),
              SizedBox(width: 10),
              Icon(Icons.check_circle_outline_rounded, color: RiVibeColors.accentBright),
            ],
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => launchUrl(Uri.parse(releasesUrl), mode: LaunchMode.externalApplication),
          style: OutlinedButton.styleFrom(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          ),
          icon: const Icon(Icons.open_in_new_rounded, size: 17, color: RiVibeColors.accentBright),
          label: const Text('Android APK Releases (GitHub)'),
        ),
        const SizedBox(height: 10),
        const Text(
          'RiVibe Flutter • Licensed under GNU GPLv3 (with TeamNewPipe/NewPipeExtractor & AndroidX Media3).',
          style: TextStyle(fontSize: 11.5, color: RiVibeColors.textMuted),
        ),
      ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.icon});

  final String title;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 14, color: RiVibeColors.accentBright),
        const SizedBox(width: 6),
        Text(
          title,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
            color: RiVibeColors.textMuted,
          ),
        ),
      ],
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF121620),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: RiVibeColors.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

class _SwitchSettingRow extends StatelessWidget {
  const _SwitchSettingRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile.adaptive(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      title: Text(
        title,
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
      ),
      value: value,
      activeTrackColor: RiVibeColors.accent,
      onChanged: onChanged,
    );
  }
}

class _SliderSettingRow extends StatelessWidget {
  const _SliderSettingRow({
    required this.title,
    required this.subtitle,
    required this.valueText,
    required this.min,
    required this.max,
    required this.divisions,
    required this.value,
    required this.onChanged,
    this.trailingResetLabel,
    this.onReset,
  });

  final String title;
  final String subtitle;
  final String valueText;
  final double min;
  final double max;
  final int divisions;
  final double value;
  final ValueChanged<double> onChanged;
  final String? trailingResetLabel;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
                    ),
                  ],
                ),
              ),
              if (trailingResetLabel != null && onReset != null) ...[
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: onReset,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: RiVibeColors.bgElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: RiVibeColors.borderSubtle),
                    ),
                    child: Text(
                      'Reset $trailingResetLabel',
                      style: const TextStyle(fontSize: 11, color: RiVibeColors.accentBright),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Text(
                valueText,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: RiVibeColors.accentBright,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3.5,
              activeTrackColor: RiVibeColors.accent,
              inactiveTrackColor: Colors.white.withValues(alpha: 0.14),
              thumbColor: RiVibeColors.accentBright,
              overlayColor: RiVibeColors.accent.withValues(alpha: 0.2),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            ),
            child: Slider(
              min: min,
              max: max,
              divisions: divisions,
              value: value.clamp(min, max),
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _BlockedRulesTile extends ConsumerWidget {
  const _BlockedRulesTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final taste = ref.watch(libraryProvider.select((s) => s.tasteProfile));
    final artistCount = taste.blockedArtists.length;
    final kwCount = taste.blockedKeywords.length;
    final total = artistCount + kwCount;

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: RiVibeColors.bgElevated,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        builder: (_) => const _BlockedRulesSheet(),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Blocked Artists & Keywords',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    total == 0
                        ? 'Filter out specific artists or title keywords from Home & Radio'
                        : '$artistCount artist${artistCount == 1 ? '' : 's'} • $kwCount keyword${kwCount == 1 ? '' : 's'} hidden',
                    style: const TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
                  ),
                ],
              ),
            ),
            if (total > 0) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: RiVibeColors.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$total',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: RiVibeColors.accentBright,
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            const Icon(Icons.chevron_right_rounded, color: RiVibeColors.textMuted),
          ],
        ),
      ),
    );
  }
}

class _BlockedRulesSheet extends ConsumerStatefulWidget {
  const _BlockedRulesSheet();

  @override
  ConsumerState<_BlockedRulesSheet> createState() => _BlockedRulesSheetState();
}

class _BlockedRulesSheetState extends ConsumerState<_BlockedRulesSheet> {
  final TextEditingController _keywordCtrl = TextEditingController();

  @override
  void dispose() {
    _keywordCtrl.dispose();
    super.dispose();
  }

  void _addKeyword([String? preset]) {
    final text = (preset ?? _keywordCtrl.text).trim();
    if (text.isEmpty) return;
    ref.read(libraryProvider.notifier).addBlockedKeyword(text);
    if (preset == null) _keywordCtrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final taste = ref.watch(libraryProvider.select((s) => s.tasteProfile));
    final libNotifier = ref.read(libraryProvider.notifier);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(18, 16, 18, bottomInset + 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Blocked Artists & Keywords',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _keywordCtrl,
                  style: const TextStyle(fontSize: 13.5),
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _addKeyword(),
                  decoration: InputDecoration(
                    hintText: 'Add keyword to hide (e.g. Slowed, 8D, Remix)',
                    isDense: true,
                    filled: true,
                    fillColor: RiVibeColors.bgElevated,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                onPressed: _addKeyword,
                child: const Text('Add'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final preset in const ['Slowed', '8D Audio', 'Cover', 'Sped Up', 'Remix'])
                ActionChip(
                  label: Text('+ $preset', style: const TextStyle(fontSize: 11.5)),
                  onPressed: () => _addKeyword(preset),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (taste.blockedArtists.isNotEmpty) ...[
            const Text(
              'BLOCKED ARTISTS',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.9,
                color: RiVibeColors.textMuted,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final artist in taste.blockedArtists)
                  InputChip(
                    label: Text(artist, style: const TextStyle(fontSize: 12)),
                    onDeleted: () => libNotifier.unblockArtist(artist),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (taste.blockedKeywords.isNotEmpty) ...[
            const Text(
              'BLOCKED KEYWORDS',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.9,
                color: RiVibeColors.textMuted,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final kw in taste.blockedKeywords)
                  InputChip(
                    label: Text(kw, style: const TextStyle(fontSize: 12)),
                    onDeleted: () => libNotifier.removeBlockedKeyword(kw),
                  ),
              ],
            ),
          ] else if (taste.blockedArtists.isEmpty) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No artists or keywords blocked yet. You can also choose "Never Suggest Artist" from any song menu.',
                style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
