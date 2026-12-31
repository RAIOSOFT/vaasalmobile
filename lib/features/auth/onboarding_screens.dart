import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../main.dart';
import 'auth_repository.dart';
import 'username_guard.dart';

final termsProvider = FutureProvider<List<String>>(
    (ref) async => (await rootBundle.loadString('assets/legal/terms.txt')).trim().split('\n'));

/// Shown while the account loads. If that takes too long, offers a way out instead of a dead splash.
class AccountLoadingScreen extends ConsumerStatefulWidget {
  const AccountLoadingScreen({super.key});
  @override
  ConsumerState<AccountLoadingScreen> createState() => _AccountLoadingScreenState();
}

class _AccountLoadingScreenState extends ConsumerState<AccountLoadingScreen> {
  late final Timer _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 8), () => setState(() => _slow = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !_slow
      ? const SplashScreen()
      : Scaffold(
          appBar: AppBar(actions: const [_SignOutButton()]),
          body: EmptyState(
              icon: Icons.cloud_off_outlined,
              title: "Your account hasn't loaded",
              body: 'Check your connection and try again.',
              action: 'Try again',
              onAction: () => guard(context, ref.read(authRepositoryProvider).retryAccount)));
}

class UsernameScreen extends ConsumerStatefulWidget {
  const UsernameScreen({super.key});
  @override
  ConsumerState<UsernameScreen> createState() => _UsernameScreenState();
}

class _UsernameScreenState extends ConsumerState<UsernameScreen> {
  final _name = TextEditingController();
  Timer? _debounce;
  String? _problem;
  bool _free = false, _busy = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _name.dispose();
    super.dispose();
  }

  void _changed(String value) {
    _debounce?.cancel();
    setState(() {
      _free = false;
      _problem = value.isEmpty ? null : usernameError(value);
    });
    if (value.isEmpty || _problem != null) return;
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      try {
        final free = await ref.read(authRepositoryProvider).isUsernameFree(value);
        if (!mounted || _name.text != value) return;
        setState(() {
          _free = free;
          _problem = free ? null : 'That username is taken. Try another.';
        });
      } catch (e) {
        if (mounted) setState(() => _problem = errorText(e));
      }
    });
  }

  Future<void> _claim() async {
    setState(() => _busy = true);
    await guard(context, () => ref.read(authRepositoryProvider).claimUsername(ref.read(uidProvider)!, _name.text));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(actions: const [_SignOutButton()]),
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(24), children: [
            Text('Choose your username', style: context.text.headlineMedium),
            const SizedBox(height: 6),
            Text('People use it to share properties and send rent to you. It stays reserved for you once claimed.',
                style: context.text.bodyLarge?.copyWith(color: context.tones.muted)),
            const SizedBox(height: 24),
            TextField(
              controller: _name,
              autocorrect: false,
              onChanged: _changed,
              inputFormatters: [
                LengthLimitingTextInputFormatter(30),
                FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9_]')),
                TextInputFormatter.withFunction((_, v) => v.copyWith(text: v.text.toLowerCase())),
              ],
              decoration: InputDecoration(
                  labelText: 'Username', prefixText: '@', errorText: _problem, helperText: _free ? 'Available' : ' '),
            ),
            const SizedBox(height: 16),
            BusyButton(label: 'Claim username', busy: _busy, onPressed: _free ? _claim : null),
          ]),
        ),
      );
}

class AgreementScreen extends ConsumerStatefulWidget {
  const AgreementScreen({super.key});
  @override
  ConsumerState<AgreementScreen> createState() => _AgreementScreenState();
}

class _AgreementScreenState extends ConsumerState<AgreementScreen> {
  bool _agreed = false, _busy = false;

  Future<void> _accept() async {
    setState(() => _busy = true);
    await guard(context, () => ref.read(authRepositoryProvider).acceptAgreement(ref.read(uidProvider)!));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Terms of Service'), actions: const [_SignOutButton()]),
        body: AsyncView(value: ref.watch(termsProvider), builder: TermsText.new),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              CheckboxListTile(
                  value: _agreed,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('I have read and agree to these terms'),
                  onChanged: (v) => setState(() => _agreed = v ?? false)),
              BusyButton(label: 'Accept and continue', busy: _busy, onPressed: _agreed ? _accept : null),
            ]),
          ),
        ),
      );
}

/// Terms text: `#` lines are headings.
class TermsText extends StatelessWidget {
  const TermsText(this.lines, {super.key});
  final List<String> lines;

  @override
  Widget build(BuildContext context) => ListView.builder(
        padding: const EdgeInsets.all(20),
        itemCount: lines.length,
        itemBuilder: (context, i) {
          final heading = lines[i].startsWith('# ');
          return Padding(
            padding: EdgeInsets.only(top: heading ? 16 : 0, bottom: 8),
            child: Text(heading ? lines[i].substring(2) : lines[i],
                style: heading ? context.text.titleMedium : context.text.bodyMedium),
          );
        },
      );
}

class AdminScreen extends StatelessWidget {
  const AdminScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(actions: const [_SignOutButton()]),
        body: const EmptyState(
            icon: Icons.admin_panel_settings_outlined,
            title: 'Admin accounts use the web console',
            body: 'Sign in with a regular account to use the mobile app.'),
      );
}

class _SignOutButton extends ConsumerWidget {
  const _SignOutButton();
  @override
  Widget build(BuildContext context, WidgetRef ref) => TextButton(
      onPressed: () => guard(context, ref.read(authRepositoryProvider).signOut), child: const Text('Sign out'));
}
