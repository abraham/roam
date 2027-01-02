// Saves what every known GET request of Libro.fm's API says about a real account, without
// changing anything in it:
//
//     dart run tool/save_answers.dart [version…]
//
// Without versions, it asks 12, which the client uses, and 13. The answers are in a new folder in
// `~/librofm-answers`, without tokens and link signatures. They do have the listener's books,
// bookmarks, and account ID, so keep them private.
import 'dart:io';

import 'src/account.dart';
import 'src/recorder.dart';

Future<void> main(List<String> arguments) async {
  final versions = [...arguments.map(int.tryParse).nonNulls];
  if (versions.length != arguments.length) {
    stderr.writeln('Usage: dart run tool/save_answers.dart [version…]');
    exitCode = 64;
    return;
  }
  await withAccount(
    (account) => saveAnswers(account, versions.isEmpty ? [12, 13] : versions),
    recorder: Recorder.inHome(),
  );
}

Future<void> saveAnswers(Account account, List<int> versions) async {
  /// Asks for every page. A failure is saved too, and doesn't stop the others.
  Future<List<Map<String, Object?>>> save(
    String path, [
    Map<String, Object?> query = const {},
  ]) async {
    final answers = <Map<String, Object?>>[];
    await check('$path${query.isEmpty ? '' : ' $query'}', () async {
      answers.add(await account.get(path, query));
      if (query['page'] case final int first) {
        final last = _pagesOf(answers.first);
        for (var page = first + 1; page <= last; page++) {
          answers.add(await account.get(path, {...query, 'page': page}));
        }
      }
      return 'ok, ${answers.length} saved';
    });
    return answers;
  }

  await save('/oauth/token/info');

  final books = <Map<String, Object?>>[];
  for (final version in versions) {
    for (final answer in await save('/api/v$version/library', {'page': 1})) {
      // Version 13 has another name for the list.
      if (answer['audiobooks'] ?? answer['items'] case final List<Object?> b) {
        books.addAll(b.whereType());
      }
    }
  }
  // One that has bookmarks has more to see, but not all versions say so.
  final isbns = {
    for (final book in [
      ...books.where(_hasBookmarks).take(1),
      ...books.where(_isPlayed).take(1),
      ...books.take(1),
    ])
      '${book['isbn']}',
  };
  if (isbns.isEmpty) print('No books, so nothing about one is saved.');

  for (final version in versions) {
    final api = '/api/v$version';
    final details = version < 13 ? 'audiobook_details' : 'book_details';
    await save('$api/explore');
    await save('$api/explore/search', {'q': 'dune'});
    await save('$api/explore/wishlist', {'page': 1});
    for (final isbn in isbns) {
      await save('$api/users/metadata/by_isbn/$isbn');
      await save('$api/explore/$details/$isbn');
      await save('$api/download-manifest', {'isbn': isbn});
      await save('$api/download-manifest', {'isbn': isbn, 'format': 'm4b'});
      await save('$api/audiobooks/$isbn/packaged_m4b');
    }
  }
}

/// The number is next to the list, which can be in another object.
int _pagesOf(Map<String, Object?> answer) =>
    [
      answer,
      ...answer.values.whereType<Map<String, Object?>>(),
    ].map((json) => json['total_pages']).whereType<int>().firstOrNull ??
    1;

bool _hasBookmarks(Map<String, Object?> book) => switch (book) {
  {'user_metadata': {'bookmarks': [_, ...]}} => true,
  _ => false,
};

bool _isPlayed(Map<String, Object?> book) => switch (book) {
  {'user_metadata': {'track_index': int()}} ||
  {'user_metadata': {'audiobook': {'track_index': int()}}} => true,
  _ => false,
};
