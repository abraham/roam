import 'dart:async';

import 'package:libroam/ui/message.dart';
import 'package:material_ui/material_ui.dart';

/// Tells [builder] when something is pending for long enough to say so. The engine
/// mostly answers within milliseconds, and showing that would only flicker.
class SlowBuilder extends StatefulWidget {
  const SlowBuilder({
    required this.isPending,
    required this.builder,
    super.key,
  });

  final bool isPending;
  final Widget Function(BuildContext context, bool isSlow) builder;

  @override
  State<SlowBuilder> createState() => _SlowBuilderState();
}

class _SlowBuilderState extends State<SlowBuilder> {
  static const _soon = Duration(milliseconds: 300);

  Timer? _timer;
  var _isSlow = false;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(SlowBuilder old) {
    super.didUpdateWidget(old);
    if (old.isPending != widget.isPending) _wait();
  }

  void _wait() {
    _timer?.cancel();
    _isSlow = false;
    if (widget.isPending) {
      _timer = Timer(_soon, () => setState(() => _isSlow = true));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _isSlow);
}

/// Instead of what the engine was asked for. [label] is for screen readers.
class Loading extends StatelessWidget {
  const Loading(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => SlowBuilder(
    isPending: true,
    builder: (context, isSlow) => isSlow
        ? Center(child: LoadingIndicator(semanticsLabel: label))
        : const SizedBox.shrink(),
  );
}

/// Instead of what the engine couldn't find out.
class LoadingFailed extends StatelessWidget {
  const LoadingFailed(this.title, {required this.onRetry, super.key});

  final String title;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Message(
    Icons.error_outline_rounded,
    title,
    'Something went wrong on this device.',
    action: FilledButton.tonal(
      onPressed: onRetry,
      child: const Text('Try again'),
    ),
  );
}
