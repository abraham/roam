import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/ui/stores/cover_store.dart';
import 'package:material_ui/material_ui.dart';

double coverRadius(double size) => switch (size) {
  < 100 => 12,
  < 200 => 16,
  _ => 28,
};

/// The cover of a book, decoded at the size it is shown. Has the same size before
/// it is there, so nothing moves.
///
/// Screen readers skip it, since the title is always next to it.
class Cover extends StatefulWidget {
  const Cover(
    this.store,
    this.book, {
    required this.size,
    this.heroTag,
    this.overlay,
    super.key,
  });

  final CoverStore store;
  final BookView book;
  final double size;

  /// Moves the cover to the one with the same tag on another page.
  final String? heroTag;

  /// Drawn on top of it, inside of its corners.
  final Widget? overlay;

  @override
  State<Cover> createState() => _CoverState();
}

class _CoverState extends State<Cover> {
  /// Asked for once, and not again whenever this is built.
  ValueListenable<CoverState>? _cover;

  @override
  void initState() {
    super.initState();
    _want();
  }

  @override
  void didUpdateWidget(Cover old) {
    super.didUpdateWidget(old);
    if (old.book.coverUrl != widget.book.coverUrl) _want();
  }

  void _want() {
    final url = widget.book.coverUrl;
    _cover = url == null ? null : widget.store.want(url);
  }

  @override
  Widget build(BuildContext context) {
    final Cover(:size, :heroTag, :overlay) = widget;
    final cover = ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(coverRadius(size)),
        child: SizedBox.square(
          dimension: size,
          child: overlay == null
              ? _image(context)
              : Stack(
                  fit: StackFit.expand,
                  children: [_image(context), overlay],
                ),
        ),
      ),
    );
    if (heroTag != null) {
      return HeroMode(
        enabled: !MediaQuery.disableAnimationsOf(context),
        child: Hero(
          tag: heroTag,
          // Moves right away. The default starts slowly, which looks like a delay.
          curve: Curves.easeOutCubic,
          // The page that closes is a picture with the cover still on it. Leaving that
          // as fast would show both.
          reverseCurve: const FlippedCurve(Curves.fastOutSlowIn),
          flightShuttleBuilder: _inFlight,
          child: cover,
        ),
      );
    }
    return cover;
  }

  /// The cover at its new size takes a moment to decode. The one that was there is
  /// below it until then.
  static Widget _inFlight(
    BuildContext context,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext from,
    BuildContext to,
  ) => ClipRRect(
    // The corners of the one below would stick out.
    borderRadius: BorderRadius.circular(
      coverRadius(to.findAncestorWidgetOfExactType<Cover>()!.size),
    ),
    child: Stack(
      fit: StackFit.expand,
      children: [
        (from.widget as Hero).child,
        _AboveOther(child: (to.widget as Hero).child),
      ],
    ),
  );

  Widget _image(BuildContext context) {
    final placeholder = _Placeholder(widget.book.color);
    final none = _Placeholder(
      widget.book.color,
      icon: Icon(
        Icons.menu_book_rounded,
        size: widget.size * 0.3,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    final cover = _cover;
    if (cover == null) return none;
    final pixels = (widget.size * MediaQuery.devicePixelRatioOf(context))
        .round();
    return ValueListenableBuilder(
      valueListenable: cover,
      builder: (context, cover, _) => switch (cover) {
        Initial() || Pending() => placeholder,
        Failure() => none,
        Success(data: final path) => Image(
          image: ResizeImage(FileImage(File(path)), width: pixels),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          frameBuilder: (_, image, frame, _) =>
              frame == null ? placeholder : image,
          errorBuilder: (_, error, _) {
            // Asking again only helps if it is gone, not if it can't be decoded.
            if (error is PathNotFoundException) {
              // Not while widgets are being built.
              final (store, url) = (widget.store, widget.book.coverUrl!);
              scheduleMicrotask(() => store.lose(url, path));
            }
            return none;
          },
        ),
      },
    );
  }
}

/// Shows what is below a cover until that is decoded.
class _AboveOther extends InheritedWidget {
  const _AboveOther({required super.child});

  @override
  bool updateShouldNotify(_AboveOther old) => false;
}

class _Placeholder extends StatelessWidget {
  const _Placeholder(this.color, {this.icon});

  final int? color;

  /// For a cover that won't come.
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    if (context.dependOnInheritedWidgetOfExactType<_AboveOther>() != null) {
      return const SizedBox.expand();
    }
    return ColoredBox(
      color: switch (color) {
        final color? => Color(color),
        null => Theme.of(context).colorScheme.surfaceContainerHighest,
      },
      child: icon == null ? null : Center(child: icon),
    );
  }
}
