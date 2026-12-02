import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../core/theme.dart';
import '../services/jam_service.dart';
import '../state/auth_provider.dart';
import '../state/library_provider.dart';

Future<void> showJamHostSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: RiVibeColors.bgElevated,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const JamHostSheet(),
  );
}

class JamHostSheet extends ConsumerWidget {
  const JamHostSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jam = ref.watch(jamProvider);
    final jamNotifier = ref.read(jamProvider.notifier);
    final backendUrl = ref.watch(libraryProvider.select((s) => s.apiVault.backendUrl.trim()));
    final hostName = ref.watch(authProvider.select((s) => s.user?.displayName ?? 'RiVibe Host'));
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(18, 16, 18, bottomInset + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.group_add_rounded, size: 20, color: RiVibeColors.accentBright),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Shared Jam Queue',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const Text(
            'Friends open one link in their browser to see what is playing and queue songs right onto your phone.',
            style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
          ),
          const SizedBox(height: 12),
          if (jam.errorMessage != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.redAccent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
              ),
              child: Text(
                jam.errorMessage!,
                style: const TextStyle(fontSize: 12, color: Colors.redAccent),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (!jam.isActive) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: RiVibeColors.bgCanvas,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: RiVibeColors.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.wifi_rounded, size: 16, color: RiVibeColors.accentBright),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          backendUrl.isEmpty
                              ? 'Works on same Wi-Fi or your hotspot'
                              : 'Cloud + Local Wi-Fi ready',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    '1. Tap Start Jam Room below.\n'
                    '2. Copy & send the link to friends nearby.\n'
                    '3. They pick songs in Chrome/Safari — your queue updates live.',
                    style: TextStyle(fontSize: 11.5, height: 1.45, color: RiVibeColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('start-jam-btn'),
                style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                onPressed: jam.isSyncing ? null : () => jamNotifier.startJam(hostName: hostName),
                icon: const Icon(Icons.wifi_tethering_rounded, size: 18),
                label: Text(jam.isSyncing ? 'Starting Room...' : 'Start Jam Room'),
              ),
            ),
            if (backendUrl.isNotEmpty) ...[
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: jam.isSyncing
                      ? null
                      : () => jamNotifier.startJam(hostName: hostName, forceLocalWifi: true),
                  icon: const Icon(Icons.wifi_rounded, size: 16),
                  label: const Text('Start Same-Wi-Fi Jam Instead', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ] else ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: RiVibeColors.bgCanvas,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: RiVibeColors.accent.withValues(alpha: 0.45)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        jam.isLocalWifiMode ? 'LOCAL WI-FI ROOM' : 'CLOUD ROOM',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: RiVibeColors.textMuted,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${jam.guestTracksAdded} guest queued',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: RiVibeColors.accentBright,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    jam.code!,
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 4,
                      color: RiVibeColors.textPrimary,
                    ),
                  ),
                  if ((jam.shareUrl ?? '').isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      jam.shareUrl!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: RiVibeColors.accentBright),
                    ),
                  ],
                  if (jam.recentGuestNotes.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (final note in jam.recentGuestNotes.take(3))
                      Text(
                        '• $note',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: RiVibeColors.textSecondary),
                      ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: RiVibeColors.accent),
                    onPressed: () async {
                      final url = jam.shareUrl ?? jam.code ?? '';
                      await Clipboard.setData(ClipboardData(text: url));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Jam link copied — send it to friends!')),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy Invite Link'),
                  ),
                ),
                if (!jam.isLocalWifiMode) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: jamNotifier.syncNow,
                    icon: const Icon(Icons.sync_rounded, size: 16),
                    label: const Text('Sync'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: jamNotifier.endJam,
                child: const Text('End Jam Room', style: TextStyle(color: Colors.redAccent)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
