import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/theme.dart';
import '../state/library_provider.dart';
import '../state/player_provider.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _backendCtrl = TextEditingController(
    text: ref.read(libraryProvider).apiVault.backendUrl,
  );

  @override
  void dispose() {
    _backendCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vault = ref.watch(libraryProvider.select((s) => s.apiVault));
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final playerNotifier = ref.read(playerProvider.notifier);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;

    final releasesUrl = '${vault.githubRepoUrl.replaceAll(RegExp(r'/+$'), '')}/releases';

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 6, 16, 122 + keyboardInset),
      children: [
        const Text('Settings', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
        const SizedBox(height: 16),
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
        const SizedBox(height: 18),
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
            fillColor: const Color(0xFF121620),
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
                libraryNotifier.updateApiVault(vault.copyWith(backendUrl: _backendCtrl.text.trim()));
                playerNotifier.showToast('Settings saved');
              },
              child: const Text('Save', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 20),
        const Divider(color: RiVibeColors.borderSubtle),
        const SizedBox(height: 14),
        const Text(
          'APP & LICENSE',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
            color: RiVibeColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),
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
    );
  }
}
