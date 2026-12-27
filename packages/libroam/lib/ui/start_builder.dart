import 'package:libroam/model/remote_data.dart';
import 'package:libroam/ui/loading.dart';
import 'package:libroam/ui/stores/playback_store.dart';
import 'package:material_ui/material_ui.dart';

/// Instead of the icon for playing a book that takes a while to start. Doesn't move,
/// since there may be no network to wait for.
const startingIcon = Icons.hourglass_top_rounded;

/// Tells [builder] whether a book is taking a while to start.
class StartBuilder extends StatelessWidget {
  const StartBuilder(this.store, this.isbn, {required this.builder, super.key});

  final PlaybackStore store;
  final String isbn;
  final Widget Function(BuildContext context, bool isStarting) builder;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: store.startState,
    builder: (context, state, _) => SlowBuilder(
      isPending: state is Pending && store.starting == isbn,
      builder: builder,
    ),
  );
}
