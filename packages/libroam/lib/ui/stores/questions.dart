import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:libroam/model/remote_data.dart';

/// What the open pages asked the engine for, by what that is about. Forgets the answer
/// when the last page that asked is closed.
///
/// An answer stays while the same is asked again, since that is about data on this device
/// and takes milliseconds.
final class Questions<K, V> {
  Questions(this._ask);

  /// Has to lead to [answer] or [fail].
  final void Function(K key) _ask;
  final _open = <K, ({ValueNotifier<Loaded<V>> answer, int pages})>{};

  bool isOpen(K key) => _open.containsKey(key);

  /// Asks for a page that opens, which has to [close] it again.
  ValueListenable<Loaded<V>> open(K key) {
    final (:answer, :pages) =
        _open[key] ?? (answer: ValueNotifier<Loaded<V>>(Initial()), pages: 0);
    _open[key] = (answer: answer, pages: pages + 1);
    if (pages == 0) {
      askAgain(key);
    } else {
      // The other page can't change while this one is being built.
      scheduleMicrotask(() => askAgain(key));
    }
    return answer;
  }

  void close(K key) {
    final (:answer, :pages) = _open[key]!;
    if (pages > 1) {
      _open[key] = (answer: answer, pages: pages - 1);
    } else {
      _open.remove(key);
      answer.dispose();
    }
  }

  /// Does nothing if no page is open.
  void askAgain(K key) {
    final answer = _open[key]?.answer;
    if (answer == null) return;
    if (answer.value is! Success) answer.value = Pending();
    _ask(key);
  }

  void askAllAgain() => [..._open.keys].forEach(askAgain);

  void answer(K key, V value) => _open[key]?.answer.value = Success(value);

  void fail(K key, EngineProblem problem) {
    final answer = _open[key]?.answer;
    if (answer != null && answer.value is! Success) {
      answer.value = Failure(problem);
    }
  }

  /// Nothing will answer anymore.
  void failAll(EngineProblem problem) {
    for (final key in [..._open.keys]) {
      fail(key, problem);
    }
  }
}
