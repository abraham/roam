import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:libroam/model/bookmark_view.dart';
import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/ui/ask_for_text.dart';
import 'package:libroam/ui/confirm.dart';
import 'package:libroam/ui/loading.dart';
import 'package:libroam/ui/message.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/time.dart';
import 'package:material_ui/material_ui.dart';

void openBookmarks(BuildContext context, AppStore store, String isbn) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (context) => BookmarksPage(store, isbn)),
    );

/// Saves where the player is, and lets the listener write a note about it after
/// that, so the place is the one they heard.
Future<void> addBookmark(BuildContext context, AppStore store) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  final bookmark = await store.addBookmark();
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      bookmark == null
          ? const SnackBar(content: Text("The bookmark couldn't be saved."))
          : SnackBar(
              content: const Text('Bookmark saved'),
              // Otherwise one with an action stays until it is closed.
              persist: false,
              action: SnackBarAction(
                label: 'Add note',
                onPressed: () {
                  if (navigator.mounted) {
                    unawaited(_editNote(navigator.context, store, bookmark));
                  }
                },
              ),
            ),
    );
}

Future<void> _editNote(
  BuildContext context,
  AppStore store,
  BookmarkView bookmark,
) async {
  final note = await askForText(
    context,
    title: 'Note',
    label: _describePlace(bookmark),
    initial: bookmark.note,
    action: 'Save',
  );
  if (note != null) store.bookmarks.edit(bookmark.id, note);
}

String _describePlace(BookmarkView bookmark) => switch (bookmark.time) {
  final time? => '${bookmark.chapter}, ${formatTime(time)}',
  null => '${bookmark.chapter}, after ${formatTime(bookmark.offset)}',
};

/// The places of a book to return to. Closes when one is chosen.
class BookmarksPage extends StatefulWidget {
  const BookmarksPage(this.store, this.isbn, {super.key});

  final AppStore store;
  final String isbn;

  @override
  State<BookmarksPage> createState() => _BookmarksPageState();
}

class _BookmarksPageState extends State<BookmarksPage> {
  late final ValueListenable<Loaded<List<BookmarkView>>> _bookmarks;
  late final _book = widget.store.library.find(widget.isbn);

  @override
  void initState() {
    super.initState();
    _bookmarks = widget.store.bookmarks.books.open(widget.isbn);
  }

  @override
  void dispose() {
    widget.store.bookmarks.books.close(widget.isbn);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Bookmarks')),
    body: ListenableBuilder(
      listenable: Listenable.merge([_bookmarks, _book]),
      builder: (context, _) => switch (_bookmarks.value) {
        Initial() || Pending() => const Loading('Loading bookmarks'),
        Failure() => SingleChildScrollView(
          child: LoadingFailed(
            "The bookmarks couldn't be loaded",
            onRetry: () => widget.store.retry(
              () => widget.store.bookmarks.books.askAgain(widget.isbn),
            ),
          ),
        ),
        Success(data: []) => const SingleChildScrollView(
          child: Message(
            Icons.bookmark_border_rounded,
            'No bookmarks',
            'Save one while the book plays.',
          ),
        ),
        Success(data: final bookmarks) => ListView.builder(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 16,
          ),
          itemCount: bookmarks.length + 1,
          itemBuilder: (context, index) => index < bookmarks.length
              ? _row(context, bookmarks[index])
              : _hint(context),
        ),
      },
    ),
  );

  bool get _isDownloaded => _book?.value.download is Downloaded;

  Widget _row(BuildContext context, BookmarkView bookmark) {
    final BookmarkView(:time, :note, :isSleepStop) = bookmark;
    final place = _describePlace(bookmark);
    final title = isSleepStop
        ? 'Where the sleep timer paused'
        : note.isEmpty
        ? place
        : note;
    final ago = formatAgo(clock.now().difference(bookmark.createdAt));
    return ListTile(
      key: ValueKey(bookmark.id),
      leading: Icon(
        isSleepStop ? Icons.bedtime_outlined : Icons.bookmark_rounded,
      ),
      title: Text(title),
      subtitle: Text(title == place ? ago : '$place, $ago'),
      trailing: PopupMenuButton<VoidCallback>(
        tooltip: 'Change the bookmark at $place',
        onSelected: (action) => action(),
        itemBuilder: (context) => [
          if (!isSleepStop)
            PopupMenuItem(
              value: () => _editNote(this.context, widget.store, bookmark),
              child: Text(note.isEmpty ? 'Add note' : 'Edit note'),
            ),
          PopupMenuItem(
            value: () => _delete(bookmark),
            child: const Text('Delete'),
          ),
        ],
      ),
      onTap: time == null || !_isDownloaded
          ? null
          : () {
              Navigator.of(context).pop();
              widget.store.playFrom(widget.isbn, time);
            },
    );
  }

  Future<void> _delete(BookmarkView bookmark) async {
    final isSure = await confirm(
      context,
      title: 'Delete bookmark?',
      text: bookmark.note.isEmpty ? _describePlace(bookmark) : bookmark.note,
      action: 'Delete',
    );
    if (isSure) widget.store.bookmarks.delete(bookmark.id);
  }

  Widget _hint(BuildContext context) {
    final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        "${_isDownloaded ? '' : 'Download the book to listen from here. '}"
        "Bookmarks from Libro.fm's own apps are here too. What you add or change "
        'stays on this device.',
        style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
      ),
    );
  }
}
