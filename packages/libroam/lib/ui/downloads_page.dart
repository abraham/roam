import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/download_view.dart';
import 'package:libroam/ui/book_actions.dart';
import 'package:libroam/ui/cover.dart';
import 'package:libroam/ui/message.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:material_ui/material_ui.dart';

void openDownloads(BuildContext context, AppStore store) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (context) => DownloadsPage(store)));

/// What takes space on this device, and how to get it back.
class DownloadsPage extends StatefulWidget {
  const DownloadsPage(this.store, {super.key});

  final AppStore store;

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  late final _downloads = widget.store.library.openDownloads();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Downloads')),
    body: ValueListenableBuilder(
      valueListenable: _downloads,
      builder: (context, event, _) => switch (event) {
        // This takes a moment that isn't worth showing.
        null => const SizedBox.shrink(),
        final event when event.downloads.isEmpty => SingleChildScrollView(
          child: Message(
            Icons.download_done_rounded,
            'No downloads',
            event.summary,
          ),
        ),
        final event => ListView.builder(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 16,
          ),
          itemCount: event.downloads.length + 1,
          itemBuilder: (context, index) => index == 0
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Text(event.summary),
                )
              : _row(event.downloads[index - 1]),
        ),
      },
    ),
  );

  Widget _row(DownloadView download) {
    final book = widget.store.library.find(download.isbn);
    if (book == null) return const SizedBox.shrink();
    return ValueListenableBuilder(
      key: ValueKey(download.isbn),
      valueListenable: book,
      builder: (context, book, _) {
        final isDone = book.download is Downloaded;
        final status = isDone ? download.size : describeDownload(book.download);
        return ListTile(
          leading: Cover(widget.store.covers, book, size: 48),
          title: Text(book.title),
          subtitle: status == null ? null : Text(status),
          trailing: IconButton(
            icon: Icon(isDone ? Icons.delete_outline : Icons.close_rounded),
            tooltip: isDone
                ? 'Remove download of ${book.title}'
                : 'Cancel download of ${book.title}',
            onPressed: () => isDone
                ? confirmRemoveDownload(context, widget.store, book.isbn)
                : widget.store.removeDownload(book.isbn),
          ),
        );
      },
    );
  }
}
