import 'package:libroam/model/messages.dart';
import 'package:libroam/ui/chapters_page.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:material_ui/material_ui.dart';

enum _Choice { start, chapter }

/// Asks where to continue a book whose audio was replaced. The position that was
/// saved stays until the listener plays it.
Future<void> askForPosition(
  BuildContext context,
  AppStore store,
  PositionLost lost,
) async {
  final choice = await showDialog<_Choice>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Where were you?'),
      content: const Text(
        'Libro.fm has other audio of this book now, and your place is not in it.',
      ),
      scrollable: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(_Choice.start),
          child: const Text('Start over'),
        ),
        if (lost.chapters.length > 1)
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_Choice.chapter),
            child: const Text('Choose a chapter'),
          ),
      ],
    ),
  );
  switch (choice) {
    case _Choice.start:
      store.playFrom(lost.isbn, Duration.zero);
    case _Choice.chapter when context.mounted:
      store.forgetLostPosition();
      openChapters(
        context,
        lost.chapters,
        current: null,
        onChosen: (start) => store.playFrom(lost.isbn, start),
      );
    case _Choice.chapter || null:
      store.forgetLostPosition();
  }
}
