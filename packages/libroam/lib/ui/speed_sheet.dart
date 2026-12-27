import 'package:libroam/model/settings.dart';
import 'package:libroam/ui/sheet.dart';
import 'package:libroam/ui/time.dart';
import 'package:material_ui/material_ui.dart';

/// Lets the listener choose a speed in percent. [text] says what it is for.
void openSpeed(
  BuildContext context, {
  required int speed,
  required String text,
  required ValueChanged<int> onChanged,
}) => openSheet(
  context,
  title: 'Speed',
  builder: (context) => _Speed(speed, text, onChanged),
);

class _Speed extends StatefulWidget {
  const _Speed(this.initial, this.text, this.onChanged);

  final int initial;
  final String text;
  final ValueChanged<int> onChanged;

  @override
  State<_Speed> createState() => _SpeedState();
}

class _SpeedState extends State<_Speed> {
  static const _step = 5;
  static const _common = [100, 125, 150, 175, 200];

  late var _speed = widget.initial;

  void _choose(int speed) {
    setState(() => _speed = speed);
    widget.onChanged(speed);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
    return Column(
      spacing: 16,
      children: [
        // The slider says the same to screen readers.
        ExcludeSemantics(
          child: Text(formatSpeed(_speed), style: textTheme.displaySmall),
        ),
        Row(
          children: [
            IconButton(
              icon: const Icon(Icons.remove_rounded),
              tooltip: 'Slower',
              onPressed: _speed > Settings.minSpeed
                  ? () => _choose(_speed - _step)
                  : null,
            ),
            Expanded(
              child: Slider(
                min: Settings.minSpeed.toDouble(),
                max: Settings.maxSpeed.toDouble(),
                divisions: (Settings.maxSpeed - Settings.minSpeed) ~/ _step,
                value: _speed.toDouble(),
                semanticFormatterCallback: (value) =>
                    '${value.round() / 100} times',
                onChanged: (value) => setState(() => _speed = value.round()),
                onChangeEnd: (value) => _choose(value.round()),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.add_rounded),
              tooltip: 'Faster',
              onPressed: _speed < Settings.maxSpeed
                  ? () => _choose(_speed + _step)
                  : null,
            ),
          ],
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            for (final speed in _common)
              ChoiceChip(
                label: Text(formatSpeed(speed)),
                selected: speed == _speed,
                onSelected: (_) => _choose(speed),
              ),
          ],
        ),
        Text(
          widget.text,
          style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
