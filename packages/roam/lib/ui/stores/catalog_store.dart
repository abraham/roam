import 'package:flutter/foundation.dart';
import 'package:roam/model/catalog_book.dart';
import 'package:roam/model/catalog_state.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/messages.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/model/store_link.dart';
import 'package:roam/ui/stores/questions.dart';

typedef ConnectState = RemoteData<void, ConnectProblem>;

/// Whether an account of Hardcover is connected, connecting one, and correcting which of its
/// books are those in the library.
final class CatalogStore {
  CatalogStore(this._send);

  final void Function(Command) _send;
  final _state = ValueNotifier(CatalogState.unavailable);
  final _connect = ValueNotifier<ConnectState>(const Initial());

  final _count = ValueNotifier<CatalogCounted?>(null);
  final _search = ValueNotifier<MatchSearch>(const Initial());

  /// Where to get the books that the listener looks at, by their ID on Hardcover. Null for
  /// those that weren't found.
  late final links = Questions<int, StoreLink?>(
    (bookId) => _send(FindInStore(bookId)),
  );

  /// What the page that is open looks for.
  SearchCatalog? _searched;

  ValueListenable<CatalogState> get state => _state;

  /// Null until the engine says so.
  ValueListenable<CatalogCounted?> get count => _count;

  /// Not pending while the listener is in the browser, since they can stay there.
  ValueListenable<ConnectState> get connectState => _connect;

  /// The books of Hardcover to choose from. Only one page at a time has them.
  ValueListenable<MatchSearch> get searchState => _search;

  void search(String isbn, String text) {
    _search.value = const Pending();
    _send(_searched = SearchCatalog(isbn, text));
  }

  /// The page was closed.
  void endSearch() {
    _searched = null;
    _search.value = const Initial();
  }

  void showSearch(CatalogSearched event) {
    if (event.isbn == _searched?.isbn && event.text == _searched?.text) {
      _search.value = event.result;
    }
  }

  /// The engine failed, and won't answer anymore.
  void stop(EngineProblem problem) {
    fail(ConnectProblem.failed);
    failSearch();
    links.failAll(problem);
  }

  void failSearch() {
    if (_search.value is Pending) {
      _search.value = const Failure(LoadProblem.failed);
    }
  }

  /// Null if it is none of Hardcover's.
  void choose(String isbn, int? bookId) => _send(ChooseMatch(isbn, bookId));

  /// Lets the engine find it.
  void forget(String isbn) => _send(ForgetMatch(isbn));

  void connect() {
    if (_connect.value is Pending) return;
    _connect.value = const Pending();
    _send(const ConnectCatalog());
  }

  /// The page of Hardcover was opened, or couldn't be.
  void leave({required bool isOpen}) => _connect.value = isOpen
      ? const Initial()
      : const Failure(ConnectProblem.noBrowser);

  /// The browser is back.
  void finish(String redirect) {
    _connect.value = const Pending();
    _send(FinishCatalogSignIn(redirect));
  }

  void disconnect() => _send(const DisconnectCatalog());

  void showCount(CatalogCounted event) => _count.value = event;

  void show(CatalogChanged event) {
    _state.value = event.state;
    if (event.state != CatalogState.connected) _count.value = null;
    if (event.state == CatalogState.connected && _connect.value is Pending) {
      _connect.value = const Success(null);
    }
  }

  void fail(ConnectProblem problem) {
    if (_connect.value is! Pending) return;
    _connect.value = problem == ConnectProblem.cancelled
        ? const Initial()
        : Failure(problem);
  }
}
