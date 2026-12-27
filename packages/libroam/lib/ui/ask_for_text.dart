import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Lets the listener write something. Returns null if they don't want to.
Future<String?> askForText(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',

  /// How many digits it can have, if it is a number.
  int? digits,
}) => showDialog<String>(
  context: context,
  builder: (context) => _TextDialog(title, label, action, initial, digits),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog(
    this.title,
    this.label,
    this.action,
    this.initial,
    this.digits,
  );

  final String title;
  final String label;
  final String action;
  final String initial;
  final int? digits;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _finish() => Navigator.of(context).pop(_text.text);

  @override
  Widget build(BuildContext context) {
    final digits = widget.digits;
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: TextField(
        controller: _text,
        autofocus: true,
        decoration: InputDecoration(
          labelText: widget.label,
          // The usual one is the color of the dialog.
          fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        ),
        textCapitalization: TextCapitalization.sentences,
        keyboardType: digits == null
            ? TextInputType.multiline
            : TextInputType.number,
        inputFormatters: [
          if (digits != null) ...[
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(digits),
          ],
        ],
        maxLines: digits == null ? null : 1,
        onSubmitted: (_) => _finish(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _finish, child: Text(widget.action)),
      ],
    );
  }
}
