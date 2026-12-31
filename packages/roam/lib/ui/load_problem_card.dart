import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/ui/book_actions.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/time.dart';

/// Says why the library isn't updated, and since when.
String describeLoadProblem(AppStore store, LoadProblem problem) {
  final updatedAt = store.library.updatedAt.value;
  return [
    switch (problem) {
      LoadProblem.unreachable => "Libro.fm can't be reached.",
      LoadProblem.signedOut =>
        'You are signed out of Libro.fm. Your library and progress '
            'are not updated.',
      LoadProblem.refused =>
        "Libro.fm doesn't accept this version of Roam. Look for an "
            'update.',
      LoadProblem.failed => "The library couldn't be updated.",
    },
    if (updatedAt != null)
      'Last updated ${formatAgo(clock.now().difference(updatedAt))}.',
  ].join(' ');
}

Widget loadProblemAction(
  BuildContext context,
  AppStore store,
  LoadProblem problem,
) => switch (problem) {
  LoadProblem.signedOut => TextButton(
    onPressed: () => openSignIn(Navigator.of(context), store),
    child: const Text('Sign back in'),
  ),
  _ => TextButton(
    onPressed: store.library.refresh,
    child: const Text('Try again'),
  ),
};

/// Why the library isn't updated, and what to do about it, above the books.
class LoadProblemCard extends StatelessWidget {
  const LoadProblemCard(this.store, this.problem, {super.key});

  final AppStore store;
  final LoadProblem problem;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    borderRadius: BorderRadius.circular(28),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(describeLoadProblem(store, problem)),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: loadProblemAction(context, store, problem),
          ),
        ],
      ),
    ),
  );
}
