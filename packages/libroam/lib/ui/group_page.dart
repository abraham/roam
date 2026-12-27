import 'package:flutter/foundation.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/group_view.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/ui/book_grid.dart';
import 'package:libroam/ui/loading.dart';
import 'package:libroam/ui/player_bar.dart';
import 'package:libroam/ui/search_page.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/stores/library_store.dart';
import 'package:libroam/ui/stores/questions.dart';
import 'package:libroam/ui/theme.dart';
import 'package:libroam/ui/time.dart';
import 'package:material_ui/material_ui.dart';

void openGroup(BuildContext context, AppStore store, GroupId group) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (context) => GroupPage(store, group)),
    );

/// The library with only the books of a group, such as an author. It has the archived
/// ones too, since a series would look incomplete otherwise.
class GroupPage extends StatefulWidget {
  const GroupPage(this.store, this.group, {super.key});

  final AppStore store;
  final GroupId group;

  @override
  State<GroupPage> createState() => _GroupPageState();
}

class _GroupPageState extends State<GroupPage> {
  late final ValueListenable<Loaded<GroupView>> _view;
  var _filter = LibraryStore.everything;

  Questions<GroupId, GroupView> get _groups => widget.store.library.groups;

  @override
  void initState() {
    super.initState();
    _view = _groups.open(widget.group);
  }

  @override
  void dispose() {
    _groups.close(widget.group);
    super.dispose();
  }

  void _setFilter(LibraryFilter filter) => setState(() => _filter = filter);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      top: false,
      bottom: false,
      child: ListenableBuilder(
        listenable: Listenable.merge([_view, widget.store.library.state]),
        builder: (context, _) {
          final state = _view.value;
          final library = widget.store.library;
          // One can have been removed from the library a moment ago.
          final books = {
            for (final section
                in state.dataOrNull?.sections ?? const <GroupSection>[])
              for (final GroupEntry(:isbn) in section.entries)
                isbn: ?library.find(isbn),
          };
          return ListenableBuilder(
            listenable: Listenable.merge(books.values),
            builder: (context, _) => CustomScrollView(
              slivers: [
                SliverAppBar.medium(title: Text(widget.group.name)),
                ...switch (state) {
                  Initial() ||
                  Pending() => const [WholePage(Loading('Loading books'))],
                  Failure() => [
                    WholePage(
                      LoadingFailed(
                        "The books couldn't be loaded",
                        onRetry: () => widget.store.retry(
                          () => _groups.askAgain(widget.group),
                        ),
                      ),
                    ),
                  ],
                  Success(data: final view) => _content(context, view, books),
                },
                SliverPadding(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom + 16,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
    bottomNavigationBar: PlayerBar(widget.store),
  );

  List<Widget> _content(
    BuildContext context,
    GroupView view,
    Map<String, ValueListenable<BookView>> books,
  ) {
    final all = [for (final book in books.values) book.value];
    final isFiltered = _filter != LibraryStore.everything;
    final sections = [
      for (final section in view.sections)
        (
          section: section,
          isbns: [
            for (final GroupEntry(:isbn) in section.entries)
              if (books[isbn]?.value case final book?
                  when LibraryStore.fits(_filter, book))
                isbn,
          ],
        ),
    ].where((shown) => shown.isbns.isNotEmpty).toList();
    final count = sections.fold(0, (sum, shown) => sum + shown.isbns.length);
    // A series is always in its own order.
    final canBeSorted =
        widget.group.kind != GroupKind.series &&
        view.sections.every((section) => section.series == null);
    return [
      SliverToBoxAdapter(child: _Summary(widget.group.kind, all)),
      SliverToBoxAdapter(
        child: BookFilters(
          _filter,
          hasArchived: all.any((book) => book.isArchived),
          onChanged: _setFilter,
        ),
      ),
      if (canBeSorted && all.isNotEmpty)
        SliverToBoxAdapter(
          child: BookGridHeader(
            widget.store,
            isFiltered ? BookCount(count) : const SectionTitle('All books'),
          ),
        )
      else if (isFiltered)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 12),
          sliver: SliverToBoxAdapter(child: BookCount(count)),
        ),
      if (isFiltered && sections.isEmpty)
        NoSuchBooks(onShowAll: () => _setFilter(LibraryStore.everything)),
      for (final (:section, :isbns) in sections) ...[
        if (_header(context, view, section) case final header?)
          SliverToBoxAdapter(child: header),
        BookGrid(
          widget.store,
          isbns,
          numbers: {
            for (final GroupEntry(:isbn, :number) in section.entries)
              isbn: ?number,
          },
          saysNotStarted: true,
        ),
      ],
    ];
  }

  /// Leads to the series. One author can have only some of its books.
  Widget? _header(BuildContext context, GroupView view, GroupSection section) {
    if (widget.group.kind == GroupKind.series) return null;
    final series = section.series;
    if (series == null) {
      return view.sections.length == 1
          ? null
          : const Padding(
              padding: EdgeInsets.fromLTRB(pageMargin, 16, pageMargin, 12),
              child: SectionTitle('Other books'),
            );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ListTile(
        title: SectionTitle(series),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => openGroup(context, widget.store, GroupId.series(series)),
      ),
    );
  }
}

/// How many books there are, and how many of them were heard. Also says what the title
/// is, since a name can be of an author and a narrator.
class _Summary extends StatelessWidget {
  const _Summary(this.kind, this.books);

  final GroupKind kind;
  final List<BookView> books;

  @override
  Widget build(BuildContext context) {
    int count(Reading reading) =>
        books.where((book) => book.reading == reading).length;
    final parts = [
      for (final (reading, text) in const [
        (Reading.finished, 'finished'),
        (Reading.inProgress, 'in progress'),
        (Reading.notStarted, 'not started'),
      ])
        if (count(reading) case final count when count > 0) '$count $text',
    ].join(', ');
    final group = switch (kind) {
      GroupKind.author => 'by this author',
      GroupKind.narrator => 'read by this narrator',
      GroupKind.series => 'in this series',
      GroupKind.genre => 'in this genre',
      GroupKind.publisher => 'from this publisher',
    };
    final start = 'You have ${formatCount(books.length, 'book')} $group';
    return Padding(
      padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 12),
      child: Text(
        parts.isEmpty ? '$start.' : '$start: $parts',
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}
