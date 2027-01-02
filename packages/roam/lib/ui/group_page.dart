import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/ui/book_actions.dart';
import 'package:roam/ui/book_grid.dart';
import 'package:roam/ui/loading.dart';
import 'package:roam/ui/match_page.dart';
import 'package:roam/ui/page_bar.dart';
import 'package:roam/ui/page_route.dart';
import 'package:roam/ui/player_bar.dart';
import 'package:roam/ui/search_page.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/stores/library_store.dart';
import 'package:roam/ui/stores/questions.dart';
import 'package:roam/ui/theme.dart';
import 'package:roam/ui/time.dart';

void openGroup(BuildContext context, AppStore store, GroupId group) =>
    openPage(context, (context) => GroupPage(store, group));

/// The library with only the books of a group, such as an author. It has the archived
/// ones too, since a series would look incomplete otherwise. Series and authors also have
/// the books that the listener doesn't have, if Hardcover knows them.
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
    extendBodyBehindAppBar: true,
    appBar: PageBar(title: Text(widget.group.name), isTitleInPage: true),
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
              for (final OwnBook(:isbn) in section.entries.whereType())
                isbn: ?library.find(isbn),
          };
          return ListenableBuilder(
            listenable: Listenable.merge(books.values),
            builder: (context, _) => CustomScrollView(
              slivers: [
                const PageStart(),
                PageTitle(widget.group.name),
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
    extendBody: true,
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
          entries: [
            for (final entry in section.entries)
              if (switch (entry) {
                OwnBook(:final isbn) => switch (books[isbn]?.value) {
                  final book? => LibraryStore.fits(_filter, book),
                  null => false,
                },
                // They have none of what can be filtered.
                MissingBook() || WishedBook() => !isFiltered,
              })
                entry,
          ],
        ),
    ].where((shown) => shown.entries.isNotEmpty).toList();
    final count = sections.fold(0, (sum, shown) => sum + shown.entries.length);
    // A series is always in its own order, and so is what Hardcover knows.
    final canBeSorted =
        widget.group.kind != GroupKind.series &&
        view.whole is! Success &&
        view.sections.every((section) => section.series == null);
    return [
      SliverToBoxAdapter(child: _Summary(widget.group.kind, view, all)),
      if (widget.group.kind == GroupKind.series)
        if (all.where(_canDownload).toList() case final missing
            when missing.isNotEmpty)
          SliverToBoxAdapter(child: _downloadAll(context, missing)),
      // A series on the page of an author can be one without any of their books.
      if (all.isNotEmpty)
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
      if (view.whole case Pending() || Failure())
        SliverToBoxAdapter(child: _others(view.whole)),
      for (final (:section, :entries) in sections) ...[
        if (_header(context, view, section) case final header?)
          SliverToBoxAdapter(child: header),
        BookGrid(widget.store, entries, saysNotStarted: true),
      ],
      if (view.whole case Success(data: final source))
        SliverToBoxAdapter(child: _source(context, source)),
    ];
  }

  /// Not what is archived, since the listener is done with that, and not what would only
  /// fail again.
  static bool _canDownload(BookView book) =>
      !book.isArchived &&
      switch (book.download) {
        NotDownloaded() => true,
        DownloadFailed(:final problem) => problem != DownloadProblem.noM4b,
        DownloadWaiting() || Downloading() || Downloaded() => false,
      };

  /// Of the whole series, whatever the filter is.
  Widget _downloadAll(BuildContext context, List<BookView> books) => Padding(
    padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 12),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: FilledButton.tonalIcon(
        onPressed: () => startDownloads(context, widget.store, [
          for (final book in books) book.isbn,
        ]),
        icon: const Icon(Icons.download_rounded),
        label: const Text('Download all'),
      ),
    ),
  );

  /// How it is going with the books that the listener doesn't have.
  Widget _others(WholeGroup whole) => Padding(
    padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 12),
    child: switch (whole) {
      Failure(:final error) => Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            error == LoadProblem.unreachable
                ? "Hardcover can't be reached for the other books."
                : "The other books couldn't be loaded.",
          ),
          TextButton(
            onPressed: () =>
                widget.store.retry(() => _groups.askAgain(widget.group)),
            child: const Text('Try again'),
          ),
        ],
      ),
      _ => SlowBuilder(
        isPending: whole is Pending,
        builder: (context, isSlow) => isSlow
            ? const Text('Looking up the other books…')
            : const SizedBox.shrink(),
      ),
    },
  );

  /// Says whose data it is, and leads to where it can be corrected.
  Widget _source(BuildContext context, CatalogSource source) => Padding(
    padding: const EdgeInsets.only(top: 24),
    child: ListTile(
      leading: const Icon(Icons.auto_stories_outlined),
      title: const Text('From Hardcover'),
      subtitle: Text(source.name),
      trailing: const Icon(Icons.open_in_new_rounded),
      onTap: () => openOnHardcover(context, widget.store, source.page),
    ),
  );

  /// Leads to the series. One author can have only some of its books.
  Widget? _header(BuildContext context, GroupView view, GroupSection section) {
    if (widget.group.kind == GroupKind.series) {
      final title = switch (section.part) {
        SeriesPart.main || null => null,
        SeriesPart.others => 'Also in this series',
        SeriesPart.upcoming => 'Not out yet',
        SeriesPart.collections => 'Collections',
      };
      return title == null ? null : _title(title);
    }
    final series = section.series;
    if (section.part == SeriesPart.upcoming) return _title('Not out yet');
    if (series == null) {
      return view.sections.length == 1 ? null : _title('Other books');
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

Widget _title(String text) => Padding(
  padding: const EdgeInsets.fromLTRB(pageMargin, 16, pageMargin, 12),
  child: SectionTitle(text),
);

/// How many books there are, and how many of them were heard. Also says what the title
/// is, since a name can be of an author and a narrator.
class _Summary extends StatelessWidget {
  const _Summary(this.kind, this.view, this.books);

  final GroupKind kind;
  final GroupView view;
  final List<BookView> books;

  /// For a whole series, how many of its main books. What isn't out yet doesn't count.
  String _count() {
    final all = formatCount(books.length, 'book');
    if (view.whole is! Success) return all;
    final main = [
      for (final section in view.sections)
        if (section.part == SeriesPart.main) ...section.entries,
    ];
    if (main.isEmpty) return all;
    final own = main.whereType<OwnBook>().length;
    final inCollections = main
        .whereType<MissingBook>()
        .where((book) => book.status == MissingStatus.inCollection)
        .length;
    final count = '${own + inCollections} of ${main.length}';
    final others = books.length - own;
    // One can have been removed a moment ago.
    return others <= 0
        ? '$count books'
        : '$count main books, and ${formatCount(others, 'other')},';
  }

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
    final start = 'You have ${_count()} $group';
    return Padding(
      padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 12),
      child: Text(
        parts.isEmpty ? '$start.' : '$start: $parts',
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}
