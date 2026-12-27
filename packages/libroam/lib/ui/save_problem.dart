import 'package:libroam/ui/stores/app_store.dart';
import 'package:material_ui/material_ui.dart';

/// Says that the listener would lose their place. Takes no space otherwise.
class SaveProblem extends StatelessWidget {
  const SaveProblem(this.store, {required this.builder, super.key});

  final AppStore store;

  /// Puts the text where it belongs.
  final Widget Function(BuildContext context, Widget text) builder;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: store.canSaveProgress,
    builder: (context, canSave, _) => canSave
        ? const SizedBox.shrink()
        : builder(
            context,
            Semantics(
              liveRegion: true,
              child: const Text(
                "Your place can't be saved. Check that this device has free "
                'space.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
  );
}
