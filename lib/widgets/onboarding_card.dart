import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/haptics.dart';
import '../core/theme.dart';
import '../models/music_models.dart';
import '../state/app_providers.dart';
import '../state/library_provider.dart';
import '../state/overlay_provider.dart';
import 'account_auth_sheet.dart';

class OnboardingCompletedNotifier extends Notifier<bool> {
  @override
  bool build() {
    return ref.read(storageServiceProvider).loadOnboardingCompleted();
  }

  Future<void> complete() async {
    state = true;
    await ref.read(storageServiceProvider).saveOnboardingCompleted(true);
  }

  Future<void> reset() async {
    state = false;
    await ref.read(storageServiceProvider).saveOnboardingCompleted(false);
  }
}

final onboardingCompletedProvider =
    NotifierProvider<OnboardingCompletedNotifier, bool>(OnboardingCompletedNotifier.new);

const _starterMoods = <MoodId>[
  MoodId.forYou,
  MoodId.focus,
  MoodId.chill,
  MoodId.workout,
  MoodId.lateNight,
];

/// Compact, non-blocking inline welcome banner shown on first launch so users
/// can immediately browse/play or tap Quick Setup to pick a vibe.
class OnboardingCard extends ConsumerWidget {
  const OnboardingCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final completed = ref.watch(onboardingCompletedProvider);
    if (completed) return const SizedBox.shrink();

    final accent = Theme.of(context).colorScheme.primary;
    final accentBright = Theme.of(context).colorScheme.secondary;
    final onAccent = Theme.of(context).colorScheme.onPrimary;

    return Semantics(
      container: true,
      label: 'Welcome to RiVibe. Set your starting vibe or skip.',
      child: Container(
        key: const ValueKey('onboarding-card'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              accent.withValues(alpha: 0.22),
              const Color(0xFF121622),
            ],
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: accentBright.withValues(alpha: 0.32)),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.26),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(Icons.auto_awesome_rounded, color: accentBright, size: 20),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Welcome to RiVibe',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: RiVibeColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Pick a starting vibe or sync your library.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: RiVibeColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: onAccent,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                minimumSize: const Size(48, 36),
                shape: const StadiumBorder(),
              ),
              onPressed: () {
                RiVibeHaptics.selection();
                showOnboardingSheet(context);
              },
              child: const Text(
                'Quick Setup',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              tooltip: 'Dismiss welcome tip',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                RiVibeHaptics.light();
                ref.read(onboardingCompletedProvider.notifier).complete();
              },
              icon: const Icon(
                Icons.close_rounded,
                size: 18,
                color: RiVibeColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showOnboardingSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF10131C),
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const _OnboardingSheetBody(),
  );
}

class _OnboardingSheetBody extends ConsumerStatefulWidget {
  const _OnboardingSheetBody();

  @override
  ConsumerState<_OnboardingSheetBody> createState() => _OnboardingSheetBodyState();
}

class _OnboardingSheetBodyState extends ConsumerState<_OnboardingSheetBody> {
  int _step = 0;
  late MoodId _selectedMood;

  @override
  void initState() {
    super.initState();
    _selectedMood = ref.read(libraryProvider).activeMood;
  }

  Future<void> _finish() async {
    RiVibeHaptics.medium();
    ref.read(libraryProvider.notifier).setActiveMood(_selectedMood);
    await ref.read(onboardingCompletedProvider.notifier).complete();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final accentBright = Theme.of(context).colorScheme.secondary;
    final onAccent = Theme.of(context).colorScheme.onPrimary;
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 14, 20, bottomPad + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text(
              _step == 0 ? 'Choose your vibe' : 'Ready to listen',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: RiVibeColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _step == 0
                ? 'We will tune Quick Picks around the mood you pick right now.'
                : 'Sign in for backups, or tweak audio and OLED theme in Settings.',
            style: const TextStyle(
              fontSize: 13,
              color: RiVibeColors.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          if (_step == 0)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _starterMoods.map((mood) {
                final selected = _selectedMood == mood;
                return Semantics(
                  button: true,
                  selected: selected,
                  label: mood.label,
                  child: ChoiceChip(
                    label: Text(mood.label),
                    selected: selected,
                    selectedColor: accent,
                    backgroundColor: const Color(0xFF171C28),
                    labelStyle: TextStyle(
                      color: selected ? onAccent : RiVibeColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                    side: BorderSide(
                      color: selected ? accentBright : RiVibeColors.borderSubtle,
                    ),
                    onSelected: (_) {
                      RiVibeHaptics.selection();
                      setState(() => _selectedMood = mood);
                    },
                  ),
                );
              }).toList(growable: false),
            )
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  tileColor: const Color(0xFF161B26),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  leading: Icon(Icons.person_outline_rounded, color: accentBright),
                  title: const Text('Account & Backup Sync'),
                  subtitle: const Text(
                    'Restore playlists and liked tracks',
                    style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    await ref.read(onboardingCompletedProvider.notifier).complete();
                    if (!context.mounted) return;
                    Navigator.of(context).pop();
                    await showAccountAuthSheet(context);
                  },
                ),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  tileColor: const Color(0xFF161B26),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  leading: Icon(Icons.tune_rounded, color: accentBright),
                  title: const Text('Audio & Theme Settings'),
                  subtitle: const Text(
                    'Pure black OLED mode, accents, equalizer',
                    style: TextStyle(fontSize: 12, color: RiVibeColors.textSecondary),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    await ref.read(onboardingCompletedProvider.notifier).complete();
                    if (!context.mounted) return;
                    Navigator.of(context).pop();
                    ref.read(overlayProvider.notifier).openSettings();
                  },
                ),
              ],
            ),
          const SizedBox(height: 20),
          Row(
            children: [
              TextButton(
                onPressed: () async {
                  await ref.read(onboardingCompletedProvider.notifier).complete();
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: const Text('Skip'),
              ),
              const Spacer(),
              if (_step == 1)
                TextButton(
                  onPressed: () => setState(() => _step = 0),
                  child: const Text('Back'),
                ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: onAccent,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                  shape: const StadiumBorder(),
                ),
                onPressed: () {
                  if (_step == 0) {
                    RiVibeHaptics.selection();
                    setState(() => _step = 1);
                  } else {
                    _finish();
                  }
                },
                child: Text(
                  _step == 0 ? 'Next' : 'Start Listening',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
