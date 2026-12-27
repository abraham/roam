import 'dart:async';

import 'package:libroam/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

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
