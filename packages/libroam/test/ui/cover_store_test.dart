import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/remote_data.dart';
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
    expect(store.want('a').value.dataOrNull, '/a');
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

  test(
    'says when a cover does not come, until it is asked for again',
    () async {
      final cover = store.want('a');
      expect(cover.value, isA<Initial<String, void>>());
      await pumpEventQueue();
      expect(cover.value, isA<Pending<String, void>>());
      store.fail(const CoverFailed('a'));
      expect(cover.value, isA<Failure<String, void>>());
      store.retry();
      expect(cover.value, isA<Pending<String, void>>());
      store.show(const CoverReady('a', '/a'));
      expect(cover.value.dataOrNull, '/a');
    },
  );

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
    expect(store.want('a').value.dataOrNull, '/a2');
  });
}
