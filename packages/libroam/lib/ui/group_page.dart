import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/group_view.dart';
import 'package:libroam/ui/book_row.dart';
import 'package:libroam/ui/player_bar.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/theme.dart';
import 'package:libroam/ui/time.dart';
import 'package:material_ui/material_ui.dart';

void openGroup(BuildContext context, AppStore store, GroupId group) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (context) => GroupPage(store, group)),
    );

/// The books of an author or a series that the listener has.
class GroupPage extends StatefulWidget {
  const GroupPage(this.store, this.group, {super.key});

  final AppStore store;
  final GroupId group;

  @override
  State<GroupPage> createState() => _GroupPageState();
}

class _GroupPageState extends State<GroupPage> {
  late final _view = widget.store.library.openGroup(widget.group);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      top: false,
      bottom: false,
      child: ValueListenableBuilder(
        valueListenable: _view,
        builder: (context, view, _) => CustomScrollView(
          slivers: [
            SliverAppBar.medium(title: Text(widget.group.name)),
            // Without a view, this takes a moment that isn't worth showing.
            if (view != null) ...[
              SliverToBoxAdapter(child: _Summary(widget.store, view)),
              for (final section in view.sections) ...[
                if (_header(context, view, section) case final header?)
                  SliverToBoxAdapter(child: header),
                _books(section),
              ],
            ],
            SliverPadding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 16,
              ),
            ),
          ],
        ),
      ),
    ),
    bottomNavigationBar: PlayerBar(widget.store),
  );

  /// Leads to the series. One author can have only some of its books.
  Widget? _header(BuildContext context, GroupView view, GroupSection section) {
    if (widget.group.kind == GroupKind.series) return null;
    final series = section.series;
    if (series == null) {
      return view.sections.length == 1
          ? null
          : const Padding(
              padding: EdgeInsets.fromLTRB(pageMargin, 16, pageMargin, 4),
              child: _Title('Other books'),
            );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ListTile(
        title: _Title(series),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => openGroup(context, widget.store, GroupId.series(series)),
      ),
    );
  }

  Widget _books(GroupSection section) => SliverList.builder(
    itemCount: section.entries.length,
    itemBuilder: (context, index) {
      final GroupEntry(:isbn, :number) = section.entries[index];
      final book = widget.store.library.find(isbn);
      return book == null
          ? const SizedBox.shrink()
          : BookRow(
              widget.store,
              book,
              number: number,
              saysNotStarted: true,
              key: ValueKey(isbn),
            );
    },
  );
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(text, style: Theme.of(context).textTheme.titleMediumEmphasized),
  );
}

/// How many books there are, and how many of them were heard.
class _Summary extends StatelessWidget {
  const _Summary(this.store, this.view);

  final AppStore store;
  final GroupView view;

  @override
  Widget build(BuildContext context) {
    final books = [
      for (final section in view.sections)
        for (final entry in section.entries) ?store.library.find(entry.isbn),
    ];
    return ListenableBuilder(
      listenable: Listenable.merge(books),
      builder: (context, _) {
        int count(Reading reading) =>
            books.where((book) => book.value.reading == reading).length;
        final parts = [
          for (final (reading, text) in const [
            (Reading.finished, 'finished'),
            (Reading.inProgress, 'in progress'),
            (Reading.notStarted, 'not started'),
          ])
            if (count(reading) case final count when count > 0) '$count $text',
        ];
        return Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 8),
          child: Text(
            '${formatCount(books.length, 'book')} in your library: '
            '${parts.join(', ')}',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        );
      },
    );
  }
}
