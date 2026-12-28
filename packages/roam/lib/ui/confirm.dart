import 'package:material_ui/material_ui.dart';

/// Asks before something that the listener could regret. Returns whether to do it.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  String refusal = 'Cancel',
}) async {
  final isSure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(text),
      scrollable: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(refusal),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(action),
        ),
      ],
    ),
  );
  return isSure ?? false;
}
