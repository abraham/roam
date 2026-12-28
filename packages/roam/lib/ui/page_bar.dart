import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/ui/theme.dart';

/// The bar at the top of a page. It has no color of its own: what scrolls under it stays
/// visible, only darker, so that the title and the buttons can be read on any cover.
///
/// For that, the `Scaffold` needs `extendBodyBehindAppBar`. What is in the page then gets
/// the height of this as the padding at the top.
class PageBar extends StatefulWidget implements PreferredSizeWidget {
  const PageBar({
    this.title,
    this.actions = const [],
    this.color,
    this.isTitleInPage = false,
    super.key,
  });

  static const _height = 64.0;

  final Widget? title;
  final List<Widget> actions;

  /// What the page has at its top, or null for the usual background.
  final Color? color;

  /// Whether the page starts with a [PageTitle]. Then it is only here once that is gone.
  final bool isTitleInPage;

  @override
  Size get preferredSize => const Size.fromHeight(_height);

  @override
  State<PageBar> createState() => _PageBarState();
}

class _PageBarState extends State<PageBar> {
  /// How far to scroll until the shade is all there, and until a [PageTitle] is gone.
  static const _shadeAfter = 24.0;
  static const _titleAfter = 40.0;

  /// From 0 to 1.
  final _shade = ValueNotifier(0.0);
  final _isTitleGone = ValueNotifier(false);
  ScrollNotificationObserverState? _observer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _observer?.removeListener(_follow);
    _observer = ScrollNotificationObserver.maybeOf(context)
      ?..addListener(_follow);
  }

  @override
  void dispose() {
    _observer?.removeListener(_follow);
    _shade.dispose();
    _isTitleGone.dispose();
    super.dispose();
  }

  void _follow(ScrollNotification notification) {
    final ScrollNotification(:depth, :metrics) = notification;
    // Not the rows that scroll sideways.
    if (depth != 0 || metrics.axis != Axis.vertical) return;
    _shade.value = (metrics.extentBefore / _shadeAfter).clamp(0, 1);
    _isTitleGone.value = metrics.extentBefore > _titleAfter;
  }

  @override
  Widget build(BuildContext context) => AppBar(
    toolbarHeight: PageBar._height,
    backgroundColor: Colors.transparent,
    scrolledUnderElevation: 0,
    flexibleSpace: CustomPaint(
      size: Size.infinite,
      painter: _Shade(
        _shade,
        widget.color ?? Theme.of(context).colorScheme.surface,
      ),
    ),
    title: widget.isTitleInPage
        ? ValueListenableBuilder(
            valueListenable: _isTitleGone,
            builder: (context, isGone, title) => AnimatedOpacity(
              opacity: isGone ? 1 : 0,
              duration: const Duration(milliseconds: 150),
              child: title,
            ),
            child: widget.title,
          )
        : widget.title,
    actions: widget.actions,
  );
}

/// Darker at the top, where the clock is, and gone a bit below the bar, so there is no
/// edge.
class _Shade extends CustomPainter {
  _Shade(this.strength, this.color) : super(repaint: strength);

  final ValueListenable<double> strength;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (strength.value == 0) return;
    final area = Offset.zero & Size(size.width, size.height * 1.25);
    Color at(double opacity) =>
        color.withValues(alpha: opacity * strength.value);
    canvas.drawRect(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          // Enough for the title to be readable over other text, down to its end. That
          // needs more than a cover does.
          stops: const [0, 0.7, 1],
          colors: [at(0.9), at(0.82), at(0)],
        ).createShader(area),
    );
  }

  @override
  bool shouldRepaint(_Shade old) =>
      old.color != color || old.strength != strength;
}

/// The space behind the [PageBar], which every page starts with. It is pinned, so what a
/// keyboard or a screen reader goes to is never scrolled to behind the bar.
class PageStart extends StatelessWidget {
  const PageStart({super.key});

  @override
  Widget build(BuildContext context) => PinnedHeaderSliver(
    child: SizedBox(height: MediaQuery.paddingOf(context).top),
  );
}

/// The large title of a page, after its [PageStart].
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 16),
      // What the bar says too, once this is gone.
      child: Semantics(
        header: true,
        namesRoute: true,
        child: Text(text, style: Theme.of(context).textTheme.headlineMedium),
      ),
    ),
  );
}

/// A page that is only a list.
class PageList extends StatelessWidget {
  const PageList(this.list, {super.key});

  /// A sliver.
  final Widget list;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    slivers: [
      const PageStart(),
      list,
      SliverPadding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom + 16,
        ),
      ),
    ],
  );
}

/// A page that is only one thing, such as a message. It scrolls if there is no space for it.
class PageOfOne extends StatelessWidget {
  const PageOfOne(this.child, {super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.only(
      top: MediaQuery.paddingOf(context).top,
      bottom: MediaQuery.paddingOf(context).bottom,
    ),
    child: child,
  );
}
