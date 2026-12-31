import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/env.dart';
import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/picture.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/uploads.dart';
import '../../core/widgets.dart';
import '../auth/app_user.dart';
import '../auth/auth_repository.dart';
import '../auth/onboarding_screens.dart';
import '../consultants/data/consultant_repository.dart';
import '../explore/explore_screen.dart';
import '../home_owner/data/property_repository.dart';
import '../plan_ai/data/sharing.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  Future<void> _changePhoto(BuildContext context, WidgetRef ref, AppUser user) => guard(context, () async {
        final uploader = ref.read(uploaderProvider);
        final photo = (await uploader.pickPhotos(limit: 1)).firstOrNull;
        if (photo == null) return;
        final stored =
            await uploader.upload('profile_avatars', photo, fileName: 'avatar_${user.uid}_${nowMs()}.${photo.extension}');
        await ref.read(authRepositoryProvider).updateProfile(user, photoUrl: stored.url);
      });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(appUserProvider).value;
    if (user == null) return const Scaffold(body: LoadingList());
    final used = user.storageUsed / user.storageLimit;
    final homes = (ref.watch(propertiesProvider).value ?? const []).where((p) => !p.isArchived).length;
    final following = ref.watch(followedProvider).length, plans = ref.watch(allPlansProvider).value?.length ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
        Row(spacing: 18, children: [
          Semantics(
            button: true,
            label: 'Change profile photo',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => _changePhoto(context, ref, user),
              child: Stack(alignment: Alignment.bottomRight, children: [
                StoryRing(child: Avatar(user.photoUrl, user.displayName, radius: 40)),
                CircleAvatar(
                    radius: 14,
                    backgroundColor: context.colors.primary,
                    foregroundColor: context.colors.onPrimary,
                    child: const Icon(Icons.photo_camera, size: 15)),
              ]),
            ),
          ),
          Expanded(child: StatRow([(grouped(homes), homes == 1 ? 'Property' : 'Properties'), (grouped(following), 'Following'), (grouped(plans), plans == 1 ? 'Plan' : 'Plans')])),
        ]),
        const SizedBox(height: 12),
        Text(user.displayName, style: context.text.titleLarge),
        Text('@${user.username}', style: context.text.bodyMedium?.copyWith(color: context.tones.muted)),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: () => FormSheet.show<void>(context, _ProfileForm(user)), child: const Text('Edit profile')),
        const SizedBox(height: 18),
        const _Features(),
        const SizedBox(height: 18),
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(children: [
            for (final (label, value) in [
              ('Mobile', user.phone.isEmpty ? 'Not added' : '${user.phone}${user.phoneVerified ? ' (verified)' : ''}'),
              ('Email', user.email.isEmpty ? 'Not added' : user.email),
              ('Address', [user.address, user.pincode].where((s) => s.isNotEmpty).join(' ').orNotAdded),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 84, child: Text(label, style: TextStyle(color: context.tones.muted))),
                  Expanded(child: Text(value)),
                ]),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Document storage', style: context.text.titleSmall),
            const SizedBox(height: 10),
            LinearProgressIndicator(value: used.clamp(0, 1).toDouble(), borderRadius: BorderRadius.circular(4), minHeight: 6),
            const SizedBox(height: 8),
            Text('${fileSize(user.storageUsed)} of ${fileSize(user.storageLimit)} used',
                style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
          ]),
        ),
        const SizedBox(height: 12),
        ListTile(
          leading: IconTile(Icons.toll_outlined, color: context.colors.secondary, size: 40),
          title: const Text('Tokens'),
          subtitle: Text('${grouped(user.tokens)} available'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/wallet'),
        ),
        ListTile(
          leading: const IconTile(Icons.gavel_outlined, size: 40),
          title: const Text('Terms of Service'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('Terms of Service')),
              body: Consumer(builder: (_, ref, _) => AsyncView(value: ref.watch(termsProvider), builder: TermsText.new)),
            ),
          )),
        ),
        ListTile(
          leading: IconTile(Icons.logout, color: context.colors.error, size: 40),
          title: Text('Sign out', style: TextStyle(color: context.colors.error)),
          onTap: () => guard(context, ref.read(authRepositoryProvider).signOut),
        ),
        if (!Env.isProduction)
          Center(child: Text(Env.useEmulator ? 'Local emulator' : 'Staging', style: context.text.bodySmall)),
      ]),
    );
  }
}

/// Everything the app does, one tap away.
class _Features extends ConsumerWidget {
  const _Features();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void explore(int tab) {
      ref.read(exploreTabProvider.notifier).show(tab);
      context.go('/explore');
    }

    final accent = context.colors.secondary;
    final items = <(IconData, String, Color?, VoidCallback)>[
      (Icons.apartment, 'Homes', null, () => context.go('/properties')),
      (Icons.payments_outlined, 'Rent', null, () => context.push('/rent')),
      (Icons.engineering_outlined, 'Consultants', accent, () => explore(ExploreTab.consultants)),
      (Icons.storefront_outlined, 'Shops', accent, () => explore(ExploreTab.marketplace)),
      (Icons.auto_awesome_outlined, 'Plan AI', null, () => context.go('/plan-ai')),
      (Icons.bookmark_border, 'Saved plans', null, () => context.push('/saved-plans')),
    ];
    return LayoutBuilder(builder: (context, box) {
      final columns = MediaQuery.textScalerOf(context).scale(10) > 14 ? 2 : 3, width = (box.maxWidth - 10 * (columns - 1)) / columns;
      return Wrap(spacing: 10, runSpacing: 10, children: [
        for (final (i, (icon, label, color, onTap)) in items.indexed)
          SizedBox(
            width: width,
            child: Appear(
              index: i,
              child: AppCard(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
                onTap: onTap,
                child: Column(spacing: 8, children: [
                  IconTile(icon, color: color),
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.labelLarge),
                ]),
              ),
            ),
          ),
      ]);
    });
  }
}

extension on String {
  String get orNotAdded => isEmpty ? 'Not added' : this;
}

class _ProfileForm extends ConsumerStatefulWidget {
  const _ProfileForm(this.user);
  final AppUser user;
  @override
  ConsumerState<_ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends ConsumerState<_ProfileForm> {
  late final _name = TextEditingController(text: widget.user.name);
  late final _phone = TextEditingController(text: widget.user.phone);
  late final _email = TextEditingController(text: widget.user.email);
  late final _address = TextEditingController(text: widget.user.address);
  late final _pincode = TextEditingController(text: widget.user.pincode);

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _address, _pincode]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Edit profile',
        onSave: () => ref.read(authRepositoryProvider).updateProfile(widget.user,
            name: _name.text.trim(),
            phone: _phone.text.trim(),
            email: _email.text.trim(),
            address: _address.text.trim(),
            pincode: _pincode.text.trim()),
        children: [
          AppField('Name', _name, required: true),
          AppField('Mobile', _phone,
              keyboard: TextInputType.phone,
              validator: (v) => v.isEmpty || v.replaceAll(RegExp(r'\D'), '').length >= 10 ? null : 'Enter a 10-digit mobile number'),
          AppField('Email', _email,
              keyboard: TextInputType.emailAddress,
              validator: (v) => v.isEmpty || RegExp(r'^\S+@\S+\.\S+$').hasMatch(v) ? null : 'Enter a valid email address'),
          AppField('Address', _address, lines: 3),
          AppField('Pincode', _pincode,
              keyboard: TextInputType.number,
              validator: (v) => v.isEmpty || RegExp(r'^\d{6}$').hasMatch(v) ? null : 'Enter a 6-digit pincode'),
        ],
      );
}
