import 'package:material_ui/material_ui.dart';

/// Fills a page that has nothing else to show. Screen readers announce it.
///
/// Has to be in something that scrolls, since large text can need more than the
/// height of the screen.
class Message extends StatelessWidget {
  const Message(this.icon, this.title, this.text, {this.action, super.key});

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 16,
          children: [
            Icon(icon, size: 48, color: colors.primary),
            Semantics(
              liveRegion: true,
              child: Column(
                spacing: 8,
                children: [
                  Text(
                    title,
                    style: textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  Text(
                    text,
                    style: textTheme.bodyLarge?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}
