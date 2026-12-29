import 'package:material_ui/material_ui.dart';
import '../core/theme.dart';

/// Displays an AlertDialog asking the user to confirm before deleting data.
Future<bool> showDeleteConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
}) async {
  final isOled = Theme.of(context).scaffoldBackgroundColor == Colors.black;
  final confirmed = await showDialog<bool>(
    context: context,
    barrierColor: isOled ? const Color(0xB8000000) : null,
    builder: (ctx) => AlertDialog(
      backgroundColor: isOled ? const Color(0xFF000000) : RiVibeColors.bgElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isOled ? const Color(0x28FFFFFF) : Colors.transparent,
        ),
      ),
      title: Text(
        title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
      content: Text(
        message,
        style: const TextStyle(fontSize: 13, color: RiVibeColors.textSecondary),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return confirmed == true;
}
