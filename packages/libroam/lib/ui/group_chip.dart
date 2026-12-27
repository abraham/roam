import 'package:libroam/model/group_view.dart';
import 'package:libroam/ui/group_page.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:material_ui/material_ui.dart';

/// Something that other books can have too, such as an author. Shows those.
class GroupChip extends StatelessWidget {
  const GroupChip(this.store, this.group, {this.label, super.key});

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
    return ActionChip(
      avatar: Icon(icon),
      // Large text can need more than one line.
      label: Text(
        text,
        semanticsLabel: '$kind, $text',
        softWrap: true,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      onPressed: () => openGroup(context, store, group),
    );
  }
}
