import 'package:material_ui/material_ui.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/ui/group_page.dart';
import 'package:roam/ui/stores/app_store.dart';

/// Something that other books can have too, such as an author. Shows those.
class GroupChip extends StatelessWidget {
  const GroupChip(this.store, this.group, {this.label, super.key});

  static const _iconSize = 18.0;

  /// Around the icon and the label, at most.
  static const _padding = 34.0;

  final AppStore store;
  final GroupId group;

  /// The name if this is null.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final (icon, kind) = switch (group.kind) {
      GroupKind.author => (Icons.person_outline_rounded, 'Author'),
      GroupKind.narrator => (Icons.mic_none_rounded, 'Narrator'),
      GroupKind.series => (Icons.auto_stories_outlined, 'Series'),
      GroupKind.genre => (Icons.sell_outlined, 'Genre'),
      GroupKind.publisher => (Icons.business_rounded, 'Publisher'),
    };
    final text = label ?? group.name;
    // A chip gets its height before it knows how much of the width is left for the label,
    // so the last line of a long one would be cut off. That needs an icon that doesn't
    // grow with the lines too.
    return LayoutBuilder(
      builder: (context, constraints) => ActionChip(
        avatar: Icon(icon),
        avatarBoxConstraints: const BoxConstraints.tightFor(width: _iconSize),
        // Large text can need more than one line.
        label: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: (constraints.maxWidth - _iconSize - _padding).clamp(
              0,
              double.infinity,
            ),
          ),
          child: Text(
            text,
            semanticsLabel: '$kind, $text',
            softWrap: true,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        onPressed: () => openGroup(context, store, group),
      ),
    );
  }
}
