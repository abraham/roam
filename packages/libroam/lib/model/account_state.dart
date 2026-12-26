/// Whose books are on this device.
sealed class AccountState {
  const AccountState();
}

/// The engine hasn't said yet.
final class AccountUnknown extends AccountState {
  const AccountUnknown();
}

final class NoAccount extends AccountState {
  const NoAccount();
}

final class HasAccount extends AccountState {
  const HasAccount(this.email, {required this.isSignedIn});

  final String email;

  /// False when Libro.fm no longer accepts the login. Everything on the device
  /// can still be used.
  final bool isSignedIn;
}

enum SignInProblem {
  wrongCredentials,

  /// The books on this device belong to someone else.
  otherAccount,
  unreachable,

  /// Libro.fm doesn't accept this version of the app.
  refused,
  failed,
}
