// Compares version 12 of Libro.fm's API, which the client uses, with another one, for a real
// account, without changing anything in it:
//
//     dart run tool/compare_versions.dart [version]
//
// Prints which fields are different, but not what is in them. The saved answers have that.
import 'dart:io';

import 'src/account.dart';

const _used = 12;

Future<void> main(List<String> arguments) async {
  final version = arguments.isEmpty ? 13 : int.tryParse(arguments.first);
  if (arguments.length > 1 || version == null) {
    stderr.writeln('Usage: dart run tool/compare_versions.dart [version]');
    exitCode = 64;
    return;
  }
  await withAccount((account) => compareVersions(account, version));
}

Future<void> compareVersions(Account account, int version) async {
  final isbn = (await account.client.library()).firstOrNull?.isbn;
  for (final (path, query) in [
    ('library', {'page': 1}),
    ('explore/wishlist', {'page': 1}),
    if (isbn != null) ...[
      ('users/metadata/by_isbn/$isbn', const <String, Object?>{}),
      ('download-manifest', {'isbn': isbn}),
      ('download-manifest', {'isbn': isbn, 'format': 'm4b'}),
    ],
  ]) {
    final name = path.replaceAll(RegExp(r'\d{13}'), '{isbn}');
    final format = query.containsKey('format') ? ' as M4B' : '';
    await check('\n$name$format, $_used and $version', () async {
      final before = await account.get('/api/v$_used/$path', query);
      final after = await account.get('/api/v$version/$path', query);
      final differences = compare(before, after);
      return differences.isEmpty ? 'the same' : '\n${differences.join('\n')}';
    });
  }
}

/// The fields that only one of them has, or that have something else.
List<String> compare(Object? before, Object? after) {
  final (old, now) = (_fieldsOf(before), _fieldsOf(after));
  return [
    for (final field in {...old.keys, ...now.keys}.toList()..sort())
      if ((old[field], now[field]) case (final was, final isNow))
        if (was == null)
          '  + $field, ${_typesOf(isNow!)}'
        else if (isNow == null)
          '  - $field, ${_typesOf(was)}'
        else if (_typesOf(was) != _typesOf(isNow))
          '  ! $field, ${_typesOf(was)} is now ${_typesOf(isNow)}'
        else if ((was.map((v) => '$v').toList()..sort()).join('\n') !=
            (isNow.map((v) => '$v').toList()..sort()).join('\n'))
          '  ~ $field, ${was.length} and ${isNow.length} values',
  ];
}

/// Every value by where it is, such as `.audiobooks[].title`.
Map<String, List<Object?>> _fieldsOf(Object? json) {
  final fields = <String, List<Object?>>{};
  void add(String field, Object? value) {
    switch (value) {
      case final Map<String, Object?> map:
        for (final MapEntry(:key, :value) in map.entries) {
          add('$field.$key', value);
        }
      case final List<Object?> list:
        for (final value in list) {
          add('$field[]', value);
        }
      default:
        (fields[field] ??= []).add(value);
    }
  }

  add('', json);
  return fields;
}

String _typesOf(List<Object?> values) => ({
  for (final value in values)
    switch (value) {
      null => 'null',
      bool() => 'boolean',
      num() => 'number',
      _ => 'text',
    },
}.toList()..sort()).join(' or ');
