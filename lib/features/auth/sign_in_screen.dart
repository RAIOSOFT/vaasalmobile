import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'auth_repository.dart';

enum _Mode { phone, email, register }

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});
  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _form = GlobalKey<FormState>();
  final _phone = TextEditingController(), _code = TextEditingController();
  final _name = TextEditingController(), _email = TextEditingController(), _password = TextEditingController();
  var _mode = AuthRepository.phoneConfigured ? _Mode.phone : _Mode.email;
  String? _verificationId;
  String? _error;
  bool _busy = false;

  AuthRepository get _auth => ref.read(authRepositoryProvider);

  @override
  void dispose() {
    for (final c in [_phone, _code, _name, _email, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fail(Object e) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = errorText(e);
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) setState(() => _busy = false);
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    switch (_mode) {
      case _Mode.phone when _verificationId == null:
        setState(() {
          _busy = true;
          _error = null;
        });
        try {
          await _auth.sendOtp('+91${_phone.text}',
              onFailed: _fail,
              onAutoVerified: () {},
              onSent: (id) {
                if (mounted) {
                  setState(() {
                    _busy = false;
                    _verificationId = id;
                  });
                }
              });
        } catch (e) {
          _fail(e);
        }
      case _Mode.phone:
        await _run(() => _auth.confirmOtp(_verificationId!, _code.text));
      case _Mode.email:
        await _run(() => _auth.signInWithEmail(_email.text, _password.text));
      case _Mode.register:
        await _run(() => _auth.register(_name.text, _email.text, _password.text));
    }
  }

  void _switch(_Mode mode) => setState(() {
        _mode = mode;
        _error = null;
        _verificationId = null;
        _code.clear();
      });

  @override
  Widget build(BuildContext context) {
    final codeStep = _mode == _Mode.phone && _verificationId != null;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: AutofillGroup(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Appear(
                      child: Center(
                        child: StoryRing(width: 3, child: BrandMark(size: 92, label: 'Vaasal')),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(_mode == _Mode.register ? 'Create your account' : 'Sign in to Vaasal',
                        textAlign: TextAlign.center, style: context.text.headlineMedium),
                    const SizedBox(height: 6),
                    Text(
                        codeStep
                            ? 'Enter the 6-digit code sent to +91 ${_phone.text}.'
                            : 'Your homes, bills, rent and documents in one place.',
                        textAlign: TextAlign.center, style: context.text.bodyLarge?.copyWith(color: context.tones.muted)),
                    const SizedBox(height: 24),
                    if (_mode == _Mode.phone && !codeStep)
                      TextFormField(
                        controller: _phone,
                        keyboardType: TextInputType.phone,
                        autofillHints: const [AutofillHints.telephoneNumberNational],
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
                        decoration: const InputDecoration(labelText: 'Mobile number', prefixText: '+91 '),
                        validator: (v) => RegExp(r'^[6-9]\d{9}$').hasMatch(v ?? '') ? null : 'Enter a 10-digit mobile number',
                        onFieldSubmitted: (_) => _submit(),
                      ),
                    if (codeStep)
                      TextFormField(
                        controller: _code,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        autofillHints: const [AutofillHints.oneTimeCode],
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                        decoration: const InputDecoration(labelText: 'Code'),
                        validator: (v) => v?.length == 6 ? null : 'Enter the 6-digit code',
                        onChanged: (v) => v.length == 6 ? _submit() : null,
                      ),
                    if (_mode == _Mode.register) ...[
                      TextFormField(
                          controller: _name,
                          textCapitalization: TextCapitalization.words,
                          autofillHints: const [AutofillHints.name],
                          decoration: const InputDecoration(labelText: 'Full name'),
                          validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your name' : null),
                      const SizedBox(height: 14),
                    ],
                    if (_mode != _Mode.phone) ...[
                      TextFormField(
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          autofillHints: const [AutofillHints.email],
                          decoration: const InputDecoration(labelText: 'Email'),
                          validator: (v) => RegExp(r'^\S+@\S+\.\S+$').hasMatch((v ?? '').trim()) ? null : 'Enter a valid email address'),
                      const SizedBox(height: 14),
                      TextFormField(
                          controller: _password,
                          obscureText: true,
                          autofillHints: [_mode == _Mode.register ? AutofillHints.newPassword : AutofillHints.password],
                          decoration: const InputDecoration(labelText: 'Password'),
                          validator: (v) => (v ?? '').length < 6 ? 'Use at least 6 characters' : null,
                          onFieldSubmitted: (_) => _submit()),
                    ],
                    if (_mode == _Mode.email)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                            onPressed: () => _email.text.trim().isEmpty
                                ? _fail(const AppError('Enter your email first, then tap Forgot password.'))
                                : guard(context, () => _auth.resetPassword(_email.text), done: 'Password reset email sent.'),
                            child: const Text('Forgot password?')),
                      ),
                    if (_error != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Semantics(
                              liveRegion: true, child: Text(_error!, style: TextStyle(color: context.colors.error)))),
                    const SizedBox(height: 18),
                    BusyButton(
                        busy: _busy,
                        onPressed: _submit,
                        label: switch (_mode) {
                          _Mode.phone => codeStep ? 'Verify and sign in' : 'Send code',
                          _Mode.email => 'Sign in',
                          _Mode.register => 'Create account',
                        }),
                    const SizedBox(height: 10),
                    if (codeStep)
                      TextButton(onPressed: () => _switch(_Mode.phone), child: const Text('Change number'))
                    else ...[
                      if (AuthRepository.phoneConfigured) OutlinedButton(
                          onPressed: () => _switch(_mode == _Mode.phone ? _Mode.email : _Mode.phone),
                          child: Text(_mode == _Mode.phone ? 'Use email instead' : 'Use mobile number instead')),
                      if (AuthRepository.googleConfigured) ...[
                        const SizedBox(height: 10),
                        OutlinedButton(
                            onPressed: _busy ? null : () => _run(_auth.signInWithGoogle),
                            child: const Text('Continue with Google')),
                      ],
                      if (_mode != _Mode.phone)
                        TextButton(
                            onPressed: () => _switch(_mode == _Mode.email ? _Mode.register : _Mode.email),
                            child: Text(_mode == _Mode.email ? 'New here? Create an account' : 'Have an account? Sign in')),
                    ],
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
