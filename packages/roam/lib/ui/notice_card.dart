import 'package:material_ui/material_ui.dart';

/// A text above the books, and what to do about it.
class NoticeCard extends StatelessWidget {
  const NoticeCard({required this.text, required this.action, super.key});

  final Widget text;
  final Widget action;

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
          text,
          Align(alignment: AlignmentDirectional.centerEnd, child: action),
        ],
      ),
    ),
  );
}
