import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../core/theme.dart';
import '../state/app_providers.dart';
import '../state/auth_provider.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import '../state/player_provider.dart';

Future<void> showAccountAuthSheet(BuildContext context) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss account drawer',
    barrierColor: Colors.black.withValues(alpha: 0.62),
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (ctx, _, _) {
      final drawerWidth = math.min(MediaQuery.sizeOf(ctx).width * 0.84, 340.0);
      return Align(
        alignment: Alignment.centerLeft,
        child: Material(
          color: const Color(0xFF10131C),
          elevation: 16,
          clipBehavior: Clip.antiAlias,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.horizontal(right: Radius.circular(24)),
          ),
          child: SizedBox(
            width: drawerWidth,
            height: double.infinity,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragEnd: (details) {
                if ((details.primaryVelocity ?? 0) < -280) {
                  Navigator.of(ctx).maybePop();
                }
              },
              child: const _AccountAuthSheet(),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(-1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

class _AccountAuthSheet extends ConsumerStatefulWidget {
  const _AccountAuthSheet();

  @override
  ConsumerState<_AccountAuthSheet> createState() => _AccountAuthSheetState();
}

class _AccountAuthSheetState extends ConsumerState<_AccountAuthSheet> {
  bool _isSignUp = false;
  bool _obscurePassword = true;
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final authNotifier = ref.read(authProvider.notifier);
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (_isSignUp) {
      final ok = await authNotifier.signUp(
        displayName: _nameCtrl.text.trim(),
        email: email,
        password: password,
      );
      if (ok && mounted) {
        ref.read(playerProvider.notifier).showToast('Account created & library synced');
      }
    } else {
      final ok = await authNotifier.login(email: email, password: password);
      if (ok && mounted) {
        ref.read(playerProvider.notifier).showToast('Signed in & restored playlists/likes');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final playlistsCount = ref.watch(libraryProvider.select((s) => s.playlists.length));
    final likedCount = ref.watch(
      libraryProvider.select((s) => s.tasteProfile.likedTrackIds.length),
    );
    final overlayNotifier = ref.read(overlayProvider.notifier);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: 'Close account drawer',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: RiVibeColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if (auth.user != null) ...[
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: Color(0xFFC5A3E0),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        auth.user!.initial,
                        style: const TextStyle(
                          color: Color(0xFF0A0D14),
                          fontWeight: FontWeight.w800,
                          fontSize: 20,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            auth.user!.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            auth.user!.email,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: RiVibeColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0x1F93E8AE),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0x6693E8AE)),
                      ),
                      child: const Text(
                        'Synced',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF93E8AE),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '$playlistsCount playlists • $likedCount liked songs saved to your account',
                  style: const TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                        onPressed: auth.isSyncing
                            ? null
                            : () async {
                                await ref.read(authProvider.notifier).syncNow();
                                if (context.mounted) {
                                  ref.read(playerProvider.notifier).showToast('Library synced to account');
                                }
                              },
                        icon: const Icon(Icons.sync_rounded, size: 17),
                        label: Text(
                          auth.isSyncing ? 'Syncing...' : 'Sync Now',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          await ref.read(authProvider.notifier).signOut();
                          if (context.mounted) {
                            ref.read(playerProvider.notifier).showToast('Signed out');
                          }
                        },
                        icon: const Icon(Icons.logout_rounded, size: 17, color: RiVibeColors.coral),
                        label: const Text(
                          'Sign Out',
                          style: TextStyle(fontSize: 12.5, color: RiVibeColors.coral),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final playerNotifier = ref.read(playerProvider.notifier);
                      try {
                        final bridge = ref.read(nativeAudioBridgeProvider);
                        final payload =
                            await ref.read(authProvider.notifier).exportAccountRecoveryJson();
                        final ok = await bridge.exportBackupFile(
                          jsonPayload: payload,
                          fileName: 'rivibe-account-vault.json',
                        );
                        if (context.mounted) {
                          playerNotifier.showToast(
                            ok
                                ? 'Recovery file saved (survives uninstall)'
                                : 'Save cancelled',
                          );
                        }
                      } catch (e) {
                        if (context.mounted) {
                          playerNotifier.showToast('Failed to save recovery file: $e');
                        }
                      }
                    },
                    icon: const Icon(
                      Icons.save_alt_rounded,
                      size: 16,
                      color: RiVibeColors.accentBright,
                    ),
                    label: const Text(
                      'Save Recovery File (Survives Uninstall)',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Tip: Without a Sync Server URL, local accounts live in app storage. Save a recovery file before uninstalling; future app updates keep data automatically.',
                  style: TextStyle(fontSize: 10.5, color: RiVibeColors.textMuted),
                ),
              ] else ...[
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: Color(0xFFC5A3E0),
                        shape: BoxShape.circle,
                      ),
                      child: const Text(
                        'R',
                        style: TextStyle(
                          color: Color(0xFF0A0D14),
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Your RiVibe Account',
                            style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            'Save playlists & liked songs across logins',
                            style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Sign In', style: TextStyle(fontSize: 12)),
                      selected: !_isSignUp,
                      selectedColor: RiVibeColors.accent,
                      onSelected: (_) {
                        ref.read(authProvider.notifier).clearError();
                        setState(() => _isSignUp = false);
                      },
                    ),
                    ChoiceChip(
                      label: const Text('Create Account', style: TextStyle(fontSize: 12)),
                      selected: _isSignUp,
                      selectedColor: RiVibeColors.accent,
                      onSelected: (_) {
                        ref.read(authProvider.notifier).clearError();
                        setState(() => _isSignUp = true);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_isSignUp) ...[
                  TextField(
                    key: const ValueKey('auth-name-field'),
                    controller: _nameCtrl,
                    textInputAction: TextInputAction.next,
                    style: const TextStyle(fontSize: 13.5),
                    decoration: InputDecoration(
                      labelText: 'Display name',
                      filled: true,
                      fillColor: const Color(0xFF0B0E16),
                      isDense: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  key: const ValueKey('auth-email-field'),
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  style: const TextStyle(fontSize: 13.5),
                  decoration: InputDecoration(
                    labelText: 'Email',
                    filled: true,
                    fillColor: const Color(0xFF0B0E16),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('auth-password-field'),
                  controller: _passwordCtrl,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  style: const TextStyle(fontSize: 13.5),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    filled: true,
                    fillColor: const Color(0xFF0B0E16),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                        size: 18,
                      ),
                      onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                    ),
                  ),
                ),
                if (auth.error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    auth.error!,
                    style: const TextStyle(fontSize: 12, color: RiVibeColors.coral),
                  ),
                ],
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const ValueKey('auth-submit-btn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: RiVibeColors.accent,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: auth.isBusy ? null : _submit,
                    child: Text(
                      auth.isBusy
                          ? 'Please wait...'
                          : (_isSignUp ? 'Sign Up & Save Library' : 'Sign In & Restore Library'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: auth.isBusy
                        ? null
                        : () async {
                            final playerNotifier = ref.read(playerProvider.notifier);
                            try {
                              final raw = await ref
                                  .read(nativeAudioBridgeProvider)
                                  .importBackupFile();
                              if (raw == null || raw.trim().isEmpty) return;
                              final restored = await ref
                                  .read(authProvider.notifier)
                                  .restoreAccountRecoveryJson(raw);
                              if (!context.mounted) return;
                              ref.read(authProvider.notifier).clearError();
                              if (restored > 0 &&
                                  _emailCtrl.text.trim().isNotEmpty &&
                                  _passwordCtrl.text.isNotEmpty) {
                                final loggedIn = await ref.read(authProvider.notifier).login(
                                      email: _emailCtrl.text.trim(),
                                      password: _passwordCtrl.text,
                                    );
                                if (loggedIn && context.mounted) {
                                  playerNotifier.showToast('Restored account & signed in');
                                  return;
                                }
                              }
                              if (context.mounted) {
                                playerNotifier.showToast(
                                  restored > 0
                                      ? 'Restored $restored account(s) — tap Sign In now'
                                      : 'No accounts found in selected file',
                                );
                              }
                            } catch (e) {
                              if (context.mounted) {
                                playerNotifier.showToast('Restore failed: $e');
                              }
                            }
                          },
                    icon: const Icon(Icons.restore_rounded, size: 16, color: RiVibeColors.accentBright),
                    label: const Text(
                      'Restore Account Backup (.json)',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              const Divider(height: 1, color: RiVibeColors.borderSubtle),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.settings_outlined, color: RiVibeColors.accentBright),
                title: const Text('Settings', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text(
                  'Audio, crossfade, equalizer, offline cache & backup',
                  style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, color: RiVibeColors.textMuted),
                onTap: () {
                  Navigator.of(context).pop();
                  overlayNotifier.openSettings();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
