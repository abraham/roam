import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/ui/app.dart';
import 'package:libroam/ui/stores/app_store.dart';

void main() {
  /// What the UI asked of the engine.
  late List<int> asked;
  late int restarts;
  late AppStore store;

  setUp(() {
    asked = [];
    restarts = 0;
    store = AppStore(
      (command) => asked.add((command as OpenLibrary).viewId),
      restartEngine: () => restarts++,
    )..start();
  });

  Future<void> pumpApp(WidgetTester tester) =>
      tester.pumpWidget(LibroamApp(store));

  const book = BookView(isbn: '1', title: 'A Book', authors: 'An Author');

  testWidgets('waits for the library, then shows its books', (tester) async {
    await pumpApp(tester);
    expect(find.bySemanticsLabel('Loading library'), findsOne);

    store.handle(LibraryLoaded(asked.single, const [book]));
    await tester.pump();

    expect(find.text('A Book'), findsOne);
    expect(find.text('An Author'), findsOne);
    expect(find.bySemanticsLabel('Loading library'), findsNothing);
  });

  testWidgets('says when there are no books', (tester) async {
    await pumpApp(tester);
    store.handle(LibraryLoaded(asked.single, const []));
    await tester.pump();
    expect(find.text('No books yet'), findsOne);
  });

  testWidgets('restarts an engine that failed, and ignores its late answers', (
    tester,
  ) async {
    await pumpApp(tester);
    store.handle(const EngineFailed('Stopped'));
    await tester.pump();
    expect(find.text('LibroAM stopped working'), findsOne);

    await tester.tap(find.text('Restart'));
    await tester.pump();
    expect(restarts, 1);
    expect(asked, hasLength(2));

    store.handle(LibraryLoaded(asked.first, const []));
    await tester.pump();
    expect(find.bySemanticsLabel('Loading library'), findsOne);

    store.handle(LibraryLoaded(asked.last, const [book]));
    await tester.pump();
    expect(find.text('A Book'), findsOne);
  });

  testWidgets('settings can be opened with a keyboard, and closed', (
    tester,
  ) async {
    store.handle(LibraryLoaded(asked.single, const []));
    await pumpApp(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.textContaining('not affiliated'), findsOne);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('No books yet'), findsOne);
  });

  group('is accessible:', () {
    final pages = <String, Future<void> Function(WidgetTester)>{
      'books': (tester) async =>
          store.handle(LibraryLoaded(asked.single, const [book])),
      'no books': (tester) async =>
          store.handle(LibraryLoaded(asked.single, const [])),
      'a failure': (tester) async =>
          store.handle(const EngineFailed('Stopped')),
      'settings': (tester) async {
        store.handle(LibraryLoaded(asked.single, const []));
        await tester.pump();
        await tester.tap(find.byTooltip('Settings'));
      },
    };

    for (final MapEntry(key: name, value: open) in pages.entries) {
      testWidgets(name, (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpApp(tester);
        await open(tester);
        await tester.pumpAndSettle();

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        semantics.dispose();
      });

      testWidgets('$name with large text on a small screen', (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 480);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        // Overflowing would fail the test.
        await pumpApp(tester);
        await open(tester);
        await tester.pumpAndSettle();
      });
    }
  });
}
