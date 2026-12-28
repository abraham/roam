import 'package:clock/clock.dart';
import 'package:libroam/model/playback.dart';
import 'package:libroam/ui/ask_for_text.dart';
import 'package:libroam/ui/position_builder.dart';
import 'package:libroam/ui/sheet.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/time.dart';
import 'package:material_ui/material_ui.dart';

/// Lets the player pause by itself.
void openTimer(BuildContext context, AppStore store) => openSheet(
  context,
  title: 'Sleep timer',
  builder: (context) => PositionBuilder(
    store.playback,
    builder: (context, state, _) => _Timer(store, state),
  ),
);

class _Timer extends StatelessWidget {
  const _Timer(this.store, this.state);

  static const _minutes = [5, 10, 15, 30, 45, 60];
  static const _more = Duration(minutes: 5);

  final AppStore store;
  final PlaybackState state;

  @override
  Widget build(BuildContext context) {
    final left = state.timerAt(clock.now());
    return Column(
      spacing: 16,
      children: [
        if (state.timer != null) ...[
          Text(
            left == null
                ? 'Pauses at the end of the chapter'
                : 'Pauses in ${formatTime(left)}',
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            children: [
              if (left != null)
                FilledButton.tonal(
                  onPressed: () => store.player.startTimer(left + _more),
                  child: Text('Add ${_more.inMinutes} minutes'),
                ),
              FilledButton.tonal(
                onPressed: () {
                  store.player.cancelTimer();
                  Navigator.of(context).pop();
                },
                child: const Text('Turn off'),
              ),
            ],
          ),
        ],
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            for (final minutes in _minutes)
              ActionChip(
                label: Text('$minutes min'),
                tooltip: 'Pause after $minutes minutes',
                onPressed: () => _start(context, Duration(minutes: minutes)),
              ),
            if (store.playback.chapters.length > 1)
              ActionChip(
                label: const Text('End of chapter'),
                onPressed: () => _start(context, null),
              ),
            ActionChip(
              label: const Text('Other'),
              tooltip: 'Another number of minutes',
              onPressed: () => _askForMinutes(context),
            ),
          ],
        ),
      ],
    );
  }

  void _start(BuildContext context, Duration? duration) {
    store.player.startTimer(duration);
    Navigator.of(context).pop();
  }

  Future<void> _askForMinutes(BuildContext context) async {
    final text = await askForText(
      context,
      title: 'Sleep timer',
      label: 'Minutes',
      action: 'Start',
      digits: 3,
    );
    final minutes = int.tryParse(text ?? '') ?? 0;
    if (minutes > 0 && context.mounted) {
      _start(context, Duration(minutes: minutes));
    }
  }
}
