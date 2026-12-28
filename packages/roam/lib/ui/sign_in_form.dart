import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/account_state.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/ui/page_bar.dart';
import 'package:roam/ui/stores/account_store.dart';

/// Has to be in something that scrolls, since the keyboard takes a lot of space.
class SignInForm extends StatefulWidget {
  const SignInForm(this.store, {super.key});

  final AccountStore store;

  @override
  State<SignInForm> createState() => _SignInFormState();
}

class _SignInFormState extends State<SignInForm> {
  late final _email = TextEditingController(
    text: switch (widget.store.account.value) {
      HasAccount(:final email) => email,
      _ => null,
    },
  );
  final _password = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.store.signInState.addListener(_keepPassword);
  }

  @override
  void dispose() {
    widget.store.signInState.removeListener(_keepPassword);
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() => widget.store.signIn(_email.text, _password.text);

  /// Lets password managers save it, now that it is known to be right.
  void _keepPassword() {
    if (widget.store.signInState.value is Success) {
      TextInput.finishAutofillContext();
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.store.signInState,
    builder: (context, state, _) {
      final isPending = state is Pending;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: AutofillGroup(
              // Closing the form says nothing about the password.
              onDisposeAction: AutofillContextAction.cancel,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  Text(
                    'Sign in to Libro.fm',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  TextField(
                    controller: _email,
                    enabled: !isPending,
                    autocorrect: false,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.username],
                    decoration: const InputDecoration(labelText: 'Email'),
                  ),
                  TextField(
                    controller: _password,
                    enabled: !isPending,
                    obscureText: true,
                    textInputAction: TextInputAction.go,
                    autofillHints: const [AutofillHints.password],
                    onSubmitted: (_) => _submit(),
                    decoration: const InputDecoration(labelText: 'Password'),
                  ),
                  if (state case Failure(:final error))
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _describe(error),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  FilledButton(
                    onPressed: isPending ? null : _submit,
                    child: Text(isPending ? 'Signing in…' : 'Sign in'),
                  ),
                  const Text(
                    'Roam is not affiliated with Libro.fm. Your password is '
                    'sent to Libro.fm, and not kept.',
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  static String _describe(SignInProblem problem) => switch (problem) {
    SignInProblem.wrongCredentials => 'The email or password is wrong.',
    SignInProblem.otherAccount =>
      'The books on this device belong to another account. Sign in with that '
          'one.',
    SignInProblem.unreachable =>
      "Libro.fm can't be reached. Check your connection.",
    SignInProblem.refused =>
      "Libro.fm doesn't accept this version of Roam. Look for an update.",
    SignInProblem.failed => 'Signing in failed. Try again later.',
  };
}

/// The form on its own page, which closes after signing in.
class SignInPage extends StatefulWidget {
  const SignInPage(this.store, {super.key});

  final AccountStore store;

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  @override
  void initState() {
    super.initState();
    widget.store.account.addListener(_close);
  }

  @override
  void dispose() {
    widget.store.account.removeListener(_close);
    super.dispose();
  }

  void _close() {
    // The listener can have gone back already, while the page is still closing.
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? false;
    if (widget.store.account.value case HasAccount(isSignedIn: true)
        when isCurrent) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    extendBodyBehindAppBar: true,
    appBar: const PageBar(title: Text('Sign in')),
    body: PageOfOne(SignInForm(widget.store)),
  );
}
