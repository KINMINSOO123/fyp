import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/bakery_widgets.dart';
import '../data/password_recovery.dart';

class PasswordRecoveryScreen extends StatefulWidget {
  const PasswordRecoveryScreen({
    this.initialEmail = '',
    this.link,
    this.onLinkRequested,
    this.onPasswordChanged,
    this.recovery,
    super.key,
  });

  final String initialEmail;
  final Uri? link;
  final VoidCallback? onLinkRequested;
  final Future<void> Function(String userId)? onPasswordChanged;
  final PasswordRecovery? recovery;

  @override
  State<PasswordRecoveryScreen> createState() => _PasswordRecoveryScreenState();
}

enum _Step { request, checking, expired, retryLink, reset, done }

class _PasswordRecoveryScreenState extends State<PasswordRecoveryScreen> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.initialEmail.trim());
  final _password = TextEditingController();
  late final _recovery = widget.recovery ?? PasswordRecovery();
  late _Step _step = widget.link == null ? _Step.request : _Step.checking;
  bool _busy = false;
  bool _showPassword = false;
  bool _sent = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.link != null) _checkLink();
  }

  Future<void> _checkLink() async {
    setState(() {
      _step = _Step.checking;
      _busy = true;
    });
    var next = _Step.expired;
    try {
      await _recovery.verifyLink(widget.link!);
      next = _Step.reset;
    } on AuthRetryableFetchException {
      next = _Step.retryLink;
    } on Exception {
      // An invalid, expired or already used link needs a new request.
    } finally {
      _finish(() => _step = next);
    }
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final requesting = _step == _Step.request;
    setState(() {
      _busy = true;
      _error = null;
      _sent = false;
    });
    try {
      if (requesting) {
        await _recovery.requestLink(_email.text);
        if (mounted) widget.onLinkRequested?.call();
        _finish(() => _sent = true);
      } else {
        final userId = await _recovery.setPassword(_password.text);
        if (mounted) await widget.onPasswordChanged?.call(userId);
        _finish(() => _step = _Step.done);
      }
    } on AuthWeakPasswordException {
      _finish(() => _error = 'Choose a stronger password and try again.');
    } on AuthException catch (error) {
      _finish(() {
        if (!requesting &&
            (error.statusCode == '401' || error.code == 'session_expired')) {
          _step = _Step.expired;
        } else if (requesting &&
            (error.statusCode == '429' ||
                error.code == 'over_email_send_rate_limit' ||
                error.code == 'over_request_rate_limit')) {
          _error = 'Too many reset requests. Wait before requesting another link.';
        } else if (requesting && error is AuthRetryableFetchException) {
          _error = 'Couldn’t reach the sign-in service. Try again shortly.';
        } else {
          _error = requesting
              ? 'Couldn’t request a reset link. Please try again later.'
              : 'Couldn’t save your password. Please try again.';
        }
      });
    } on Exception {
      _finish(() => _error = 'Something went wrong. Please try again.');
    }
  }

  void _finish(VoidCallback update) {
    _busy = false;
    if (mounted) {
      setState(update);
    } else {
      _recovery.dispose();
    }
  }

  void _requestNewLink() {
    setState(() {
      _error = null;
      _password.clear();
      _step = _Step.request;
    });
  }

  @override
  void dispose() {
    if (!_busy) _recovery.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final requesting = _step == _Step.request;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(requesting ? 'Reset password' : 'Set new password'),
        ),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_step == _Step.checking)
                          const LinearProgressIndicator(),
                        if (_step == _Step.expired) ...[
                          const Text(
                            'This reset link has expired or is no longer valid. Request a new link on this device.',
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: _requestNewLink,
                            child: const Text('Request a new link'),
                          ),
                        ],
                        if (_step == _Step.retryLink) ...[
                          const Text('Couldn’t verify your reset link.'),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: _checkLink,
                            child: const Text('Try again'),
                          ),
                        ],
                        if (_step == _Step.done) ...[
                          const Text(
                            'Password updated. You can sign in with your new password.',
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Back to Sign In'),
                          ),
                        ],
                        if (requesting || _step == _Step.reset) ...[
                          Form(
                            key: _form,
                            child: Column(
                              children: [
                                if (requesting)
                                  TextFormField(
                                    controller: _email,
                                    enabled: !_busy,
                                    keyboardType: TextInputType.emailAddress,
                                    autofillHints: const [AutofillHints.email],
                                    decoration: const InputDecoration(
                                      labelText: 'Email address',
                                    ),
                                    validator: (value) =>
                                        RegExp(
                                          r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                                        ).hasMatch(value?.trim() ?? '')
                                        ? null
                                        : 'Enter a valid email address.',
                                  )
                                else ...[
                                  TextFormField(
                                    controller: _password,
                                    enabled: !_busy,
                                    obscureText: !_showPassword,
                                    autofillHints: const [
                                      AutofillHints.newPassword,
                                    ],
                                    decoration: InputDecoration(
                                      labelText: 'New password',
                                      helperText: 'At least 8 characters',
                                      suffixIcon: IconButton(
                                        tooltip: _showPassword
                                            ? 'Hide passwords'
                                            : 'Show passwords',
                                        onPressed: () => setState(
                                          () => _showPassword = !_showPassword,
                                        ),
                                        icon: Icon(
                                          _showPassword
                                              ? Icons.visibility_off
                                              : Icons.visibility,
                                        ),
                                      ),
                                    ),
                                    validator: (value) =>
                                        (value?.length ?? 0) < 8
                                        ? 'Enter at least 8 characters.'
                                        : null,
                                  ),
                                  const SizedBox(height: 16),
                                  TextFormField(
                                    enabled: !_busy,
                                    obscureText: !_showPassword,
                                    decoration: const InputDecoration(
                                      labelText: 'Confirm new password',
                                    ),
                                    validator: (value) =>
                                        value == _password.text
                                        ? null
                                        : 'Passwords don’t match.',
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (_sent) ...[
                            const SizedBox(height: 16),
                            const BakeryNotice(PasswordRecovery.sentMessage),
                          ],
                          if (_error case final error?) ...[
                            const SizedBox(height: 16),
                            BakeryNotice(error, kind: BakeryNoticeKind.error),
                          ],
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: _busy ? null : _submit,
                            child: _busy
                                ? const SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(
                                    requesting
                                        ? 'Send reset link'
                                        : 'Save new password',
                                  ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
