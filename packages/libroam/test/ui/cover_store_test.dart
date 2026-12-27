import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/ui/stores/cover_store.dart';

void main() {
  late List<WantCovers> sent;
  late CoverStore store;

  setUp(() {
    sent = [];
    store = CoverStore((command) => sent.add(command as WantCovers));
  });

  test('asks for the covers of a frame at once, the latest first', () async {
    store
      ..want('a')
      ..want('b')
      ..want('a');
    expect(sent, isEmpty);
    await pumpEventQueue();
    expect(sent.single.urls, ['a', 'b']);
  });

  test('says which covers were shown again', () async {
    store.want('a');
    await pumpEventQueue();
    store.show(const CoverReady('a', '/a'));
    expect(store.want('a').value, '/a');
    store.want('b');
    await pumpEventQueue();
    expect(sent.last.urls, ['b']);
    expect(sent.last.used, ['a']);
  });

  test('asks again for what did not come', () async {
    store
      ..want('a')
      ..want('b');
    await pumpEventQueue();
    store
      ..show(const CoverReady('a', '/a'))
      ..retry();
    expect(sent.last.urls, ['b']);
  });

  test('asks once for a file that is gone', () async {
    store
      ..show(const CoverReady('a', '/a'))
      ..lose('a', '/a')
      ..lose('a', '/a');
    await pumpEventQueue();
    expect(sent.single.urls, ['a']);
    // Someone else saw that the file before this one was gone.
    store
      ..show(const CoverReady('a', '/a2'))
      ..lose('a', '/a');
    expect(store.want('a').value, '/a2');
  });
}
