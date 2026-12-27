import 'package:flutter/foundation.dart';
import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/remote_data.dart';

typedef SignInState = RemoteData<void, SignInProblem>;

/// Whose library it is, and signing in to it.
final class AccountStore {
  AccountStore(this._send);

  final void Function(Command) _send;
  final _account = ValueNotifier<AccountState>(const AccountUnknown());
  final _signIn = ValueNotifier<SignInState>(const Initial());

  ValueListenable<AccountState> get account => _account;
  ValueListenable<SignInState> get signInState => _signIn;

  void signIn(String email, String password) {
    if (_signIn.value is Pending) return;
    _signIn.value = const Pending();
    _send(SignIn(email, password));
  }

  void signOut() => _send(const SignOut());

  void show(AccountChanged event) {
    _account.value = event.account;
    // Whatever went wrong before was about the account that is gone.
    if (event.account is NoAccount) reset();
    if (event.account case HasAccount(isSignedIn: true)
        when _signIn.value is Pending) {
      _signIn.value = const Success(null);
    }
  }

  void failSignIn(SignInFailed event) {
    if (_signIn.value is Pending) _signIn.value = Failure(event.problem);
  }

  /// Nothing will answer anymore.
  void reset() => _signIn.value = const Initial();
}
