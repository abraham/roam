import 'package:librofm/librofm.dart';
import 'package:test/test.dart';

import 'fake_libro_fm.dart';

void main() {
  late FakeLibroFm libroFm;
  late LibroFmStore store;

  setUp(() {
    libroFm = FakeLibroFm();
    store = LibroFmStore(libroFm.dio, config: config);
  });

  test('says what is for sale, without an account', () async {
    libroFm.answer({
      'user_info': {'signed_in': false},
      'data': {
        'audiobook': {
          'isbn': 9780000000001,
          'title': 'A Book',
          'authors': ['An Author'],
        },
        'purchase_info': {
          'owned': false,
          'purchase_available': true,
          'preorder_available': false,
        },
      },
    });
    final found = (await store.book('9780000000001'))!;
    expect(found.book.title, 'A Book');
    expect((found.canBuy, found.canPreorder), (true, false));
    expect('${found.page}', 'https://libro.fm/audiobooks/9780000000001');
    final request = libroFm.requests.single;
    expect(request.uri.path, endsWith('/audiobook_details/9780000000001'));
    expect(request.headers, isNot(contains('Authorization')));
    // Every book is a 404 without this.
    expect(request.headers, contains('X-LibroFm-AppVer'));
  });

  test('is the same book until something about it changes', () {
    StoreBook found({String title = 'A Book', bool canBuy = true}) => StoreBook(
      Book(isbn: '1', title: title, authors: ['An Author']),
      page: Uri.parse('https://libro.fm/audiobooks/1'),
      canBuy: canBuy,
    );
    expect(found(), found());
    expect(found().hashCode, found().hashCode);
    expect(found(title: 'Another'), isNot(found()));
    expect(found(canBuy: false), isNot(found()));
  });

  test('has no book for an ISBN that Libro.fm does not know', () async {
    libroFm.answer({
      'data': {'audiobook': null},
    }, status: 404);
    expect(await store.book('1'), isNull);
  });

  test('throws when it could not find out', () {
    libroFm.answer({}, status: 500);
    expect(store.book('1'), throwsA(isA<LibroFmServerException>()));
    libroFm.fail(const FormatException());
    expect(store.book('1'), throwsA(isA<LibroFmNetworkException>()));
    expect(
      store.book('1', cancelToken: CancelToken()..cancel()),
      throwsA(isA<LibroFmCancelledException>()),
    );
  });

  test('has the page of Libro.fm, also with a proxy', () async {
    libroFm.answer({
      'data': {
        'audiobook': {'isbn': 1, 'title': 'A Book'},
      },
    });
    final proxied = LibroFmStore(
      libroFm.dio,
      config: const LibroFmConfig(
        userAgent: 'test',
        baseUrl: 'https://a.test/libro/',
      ),
    );
    final page = (await proxied.book('1'))!.page;
    expect('$page', 'https://libro.fm/audiobooks/1');
    expect(
      '${libroFm.requests.single.uri}',
      'https://a.test/libro/api/v12/explore/audiobook_details/1',
    );
  });

  test('can be searched in the browser', () {
    expect(
      '${LibroFmStore.searchPage('Guards! Guards! & Co')}',
      'https://libro.fm/search?q=Guards%21+Guards%21+%26+Co',
    );
  });
}
