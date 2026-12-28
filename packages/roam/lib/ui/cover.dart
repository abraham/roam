import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/ui/stores/cover_store.dart';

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
  Cover(
    this.store,
    BookView book, {
    required this.size,
    this.heroTag,
    this.movesWithPage = false,
    this.overlay,
    super.key,
  }) : url = book.coverUrl,
       color = book.color,
       isWhole = false;

  /// One that can be of a paperback, which is higher than wide. All of it is visible.
  const Cover.other(
    this.store,
    this.url, {
    required this.size,
    this.overlay,
    super.key,
  }) : color = null,
       heroTag = null,
       movesWithPage = false,
       isWhole = true;

  final CoverStore store;

  /// What to ask the engine for, or null if there is none.
  final String? url;

  /// See [BookView.color].
  final int? color;

  /// Whether to leave space next to it instead of cutting it off.
  final bool isWhole;
  final double size;

  /// Moves the cover to the one with the same tag on another page.
  final String? heroTag;

  /// Whether it moves exactly as its page or the player bar does, also while the listener
  /// swipes back. Others move on their own, once a page opens or closes.
  final bool movesWithPage;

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
    if (old.url != widget.url) _want();
  }

  void _want() {
    final url = widget.url;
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
        child: Builder(
          builder: (context) => Hero(
            tag: heroTag,
            // A page above can shrink into it, but its own page doesn't.
            transitionOnUserGestures:
                widget.movesWithPage ||
                ModalRoute.isCurrentOf(context) == false,
            // Moves right away. The default starts slowly, which looks like a delay.
            curve: widget.movesWithPage ? Curves.linear : Curves.easeOutCubic,
            // The usual one moves the corners apart, so it wouldn't stay square.
            createRectTween: (from, to) => RectTween(begin: from, end: to),
            flightShuttleBuilder: _inFlight,
            child: cover,
          ),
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
  ) {
    final before = from.findAncestorWidgetOfExactType<Cover>()!.size;
    final after = to.findAncestorWidgetOfExactType<Cover>()!.size;
    return LayoutBuilder(
      builder: (context, constraints) => ClipRRect(
        // They change with the size. Those of each cover alone would stay the same.
        borderRadius: BorderRadius.circular(
          lerpDouble(
            coverRadius(before),
            coverRadius(after),
            before == after
                ? 1
                : ((constraints.maxWidth - before) / (after - before)).clamp(
                    0,
                    1,
                  ),
          )!,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            (from.widget as Hero).child,
            _AboveOther(child: (to.widget as Hero).child),
          ],
        ),
      ),
    );
  }

  Widget _image(BuildContext context) {
    final placeholder = _Placeholder(widget.color);
    final none = _Placeholder(
      widget.color,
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
        Success(data: final path) => _Backed(
          isBacked: widget.isWhole,
          child: Image(
            image: ResizeImage(FileImage(File(path)), width: pixels),
            fit: widget.isWhole ? BoxFit.contain : BoxFit.cover,
            gaplessPlayback: true,
            frameBuilder: (_, image, frame, _) =>
                frame == null ? placeholder : image,
            errorBuilder: (_, error, _) {
              // Asking again only helps if it is gone, not if it can't be decoded.
              if (error is PathNotFoundException) {
                // Not while widgets are being built.
                final (store, url) = (widget.store, widget.url!);
                scheduleMicrotask(() => store.lose(url, path));
              }
              return none;
            },
          ),
        ),
      },
    );
  }
}

/// Something behind an image that doesn't fill its square.
class _Backed extends StatelessWidget {
  const _Backed({required this.isBacked, required this.child});

  final bool isBacked;
  final Widget child;

  @override
  Widget build(BuildContext context) => isBacked
      ? ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: child,
        )
      : child;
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
