import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:roam/ui/theme.dart';

/// Opens a few controls at the bottom of the screen.
void openSheet(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
}) => unawaited(
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    // Otherwise it has at most half of the height, which large text needs more of.
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: maxContentWidth),
    builder: (context) => SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
          ),
          builder(context),
        ],
      ),
    ),
  ),
);

/// Opens a long list at the side of the screen, next to what it belongs to. Closes with
/// a swipe too.
void openSideSheet(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
}) => unawaited(
  showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: const Duration(milliseconds: 300),
    transitionBuilder: (context, animation, _, child) => SlideTransition(
      position: animation.drive(
        Tween(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
      ),
      child: child,
    ),
    pageBuilder: (context, _, _) => _SideSheet(title, builder),
  ),
);

class _SideSheet extends StatelessWidget {
  const _SideSheet(this.title, this.builder);

  /// What stays visible of the page, to tap on.
  static const _beside = 56.0;

  final String title;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
    final width = min(
      360 * textScaleOf(context),
      MediaQuery.sizeOf(context).width - _beside,
    );
    return Align(
      alignment: Alignment.centerRight,
      child: Dismissible(
        key: const ValueKey('side sheet'),
        direction: DismissDirection.startToEnd,
        resizeDuration: null,
        onDismissed: (_) => Navigator.of(context).pop(),
        child: SizedBox(
          width: width,
          height: double.infinity,
          child: Material(
            color: colors.surfaceContainerLow,
            clipBehavior: Clip.antiAlias,
            borderRadius: const BorderRadius.horizontal(
              left: Radius.circular(28),
            ),
            child: MediaQuery.removePadding(
              context: context,
              removeLeft: true,
              child: SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 12, 12, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Semantics(
                              header: true,
                              namesRoute: true,
                              child: Text(title, style: textTheme.titleLarge),
                            ),
                          ),
                          const CloseButton(),
                        ],
                      ),
                    ),
                    Expanded(child: Builder(builder: builder)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
