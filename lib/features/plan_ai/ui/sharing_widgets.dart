import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format.dart';
import '../../../core/picture.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../../auth/people.dart';
import '../../home_owner/data/property_repository.dart';
import '../data/plan.dart';
import '../data/sharing.dart';

/// An invite to someone else's plan, with its answer.
class PlanInviteCard extends ConsumerWidget {
  const PlanInviteCard(this.plan, {super.key});
  final SharedPlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final known = ref.watch(personNameProvider(plan.ownerUid)).value ?? '';
    final owner = known.isEmpty ? nameFromEmail(plan.root.ownerEmail) : known;
    Future<void> answer(bool accept) => guard(context, () {
          final me = ref.read(appUserProvider).value, email = ref.read(emailProvider), sharing = ref.read(sharingRepositoryProvider);
          if (me == null || email == null) throw const AppError('Sign in again to answer this invite.');
          return accept ? sharing.accept(me, email, plan) : sharing.leave(me, email, plan);
        }, done: accept ? '${plan.latest.title} is in your saved plans' : 'Invite declined');
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(width: 72, height: 58, child: AppPicture(plan.latest.imageUrl, label: 'The plan', fit: BoxFit.cover, width: 220)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
              Text('${owner.isEmpty ? 'Someone' : owner} shared ${plan.latest.title}', style: context.text.titleSmall),
              Text('Join to see every version and chat about it.', style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 10, children: [
          FilledButton(onPressed: () => answer(true), child: const Text('Join')),
          TextButton(onPressed: () => answer(false), child: const Text('Decline')),
        ]),
      ]),
    );
  }
}

/// Who a plan is shared with. The owner invites and removes people here; others can leave.
class PlanPeople extends ConsumerWidget {
  const PlanPeople(this.plan, {super.key});
  final SharedPlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(uidProvider), mine = plan.ownerUid == uid, myEmail = ref.watch(emailProvider);
    final joined = ref.watch(membersProvider(plan.groupId)).value ?? const <String, Member>{};
    String name(String email) => joined[email]?.name.isNotEmpty ?? false ? joined[email]!.name : nameFromEmail(email);

    Future<void> remove(String email) async {
      final waiting = plan.waiting.contains(email), who = name(email);
      if (await confirm(context,
              title: waiting ? 'Cancel the invite to $who?' : 'Remove $who?',
              body: waiting ? 'The plan disappears from their notifications.' : 'The plan disappears from their saved plans.',
              action: waiting ? 'Cancel invite' : 'Remove',
              cancel: waiting ? 'Keep invite' : 'Keep') &&
          context.mounted) {
        await guard(context, () => ref.read(sharingRepositoryProvider).remove(plan, email, who), done: waiting ? 'Invite cancelled' : '$who removed');
      }
    }

    Widget row(String email, String role, {Widget? trailing}) => ListTile(
        contentPadding: const EdgeInsets.only(left: 16, right: 4),
        leading: Avatar(joined[email]?.photoUrl ?? '', name(email), radius: 18),
        title: Text(email == myEmail ? 'You' : name(email)),
        subtitle: Text(role),
        trailing: trailing);

    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (plan.shared) ...[
          row(plan.root.ownerEmail, 'Owner'),
          for (final (emails, role) in [(plan.members, 'Can chat and make changes with AI'), (plan.waiting, 'Invited, not joined yet')])
            for (final email in emails)
              row(email, role,
                  trailing: mine
                      ? IconButton(tooltip: 'Remove ${name(email)}', icon: const Icon(Icons.close, size: 20), onPressed: () => remove(email))
                      : null),
        ] else
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Text('Share this plan with family, an architect or a builder to talk about it and change it together.',
                  style: context.text.bodyMedium?.copyWith(color: context.tones.muted))),
        if (mine)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
                onPressed: () => FormSheet.show<void>(context, _InviteSheet(plan)),
                icon: const Icon(Icons.person_add_alt, size: 20),
                label: Text(plan.shared ? 'Invite someone else' : 'Share plan')),
          ),
      ]),
    );
  }
}

class _InviteSheet extends ConsumerStatefulWidget {
  const _InviteSheet(this.plan);
  final SharedPlan plan;
  @override
  ConsumerState<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends ConsumerState<_InviteSheet> {
  final _username = TextEditingController();

  @override
  void dispose() {
    _username.dispose();
    super.dispose();
  }

  Future<void> _invite() async {
    final person = await ref.read(propertyRepositoryProvider).findByUsername(_username.text);
    await ref.read(sharingRepositoryProvider).invite(ref.read(appUserProvider).requireValue!, widget.plan, person);
    if (mounted) toast(context, '${person.displayName} will see the invite in Notifications');
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Share ${widget.plan.latest.title}',
        saveLabel: 'Invite',
        onSave: _invite,
        children: [
          AppField('Username', _username, required: true, hint: 'asha_nair', keyboard: TextInputType.text),
          Text('They can see every version, chat about it, and make changes with the tokens you add for the group.',
              style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
        ],
      );
}

/// Picks one of this person's plans and invites someone they are talking to.
Future<void> sharePlanWith(BuildContext context, WidgetRef ref, {required String uid, required String name}) async {
  final mine = [...?ref.read(allPlansProvider).value?.where((p) => p.ownerUid == ref.read(uidProvider))];
  if (mine.isEmpty) return toast(context, 'Save a plan in Plan AI first, then share it here');
  await FormSheet.show<void>(context, _PickPlanSheet(mine, uid: uid, name: name));
}

class _PickPlanSheet extends ConsumerStatefulWidget {
  const _PickPlanSheet(this.plans, {required this.uid, required this.name});
  final List<SharedPlan> plans;
  final String uid;
  final String name;
  @override
  ConsumerState<_PickPlanSheet> createState() => _PickPlanSheetState();
}

class _PickPlanSheetState extends ConsumerState<_PickPlanSheet> {
  late SharedPlan _plan = widget.plans.first;

  Future<void> _invite() async {
    // Invites go to someone's email, which is found through their username.
    final people = ref.read(peopleProvider), username = (await people.card(widget.uid))?.username ?? '';
    final person = await people.byUsername(username);
    if (person == null) throw AppError("${widget.name} hasn't chosen a username yet, so plans can't be shared with them.");
    await ref.read(sharingRepositoryProvider).invite(ref.read(appUserProvider).requireValue!, _plan, person);
    if (mounted) toast(context, '${widget.name} will see the invite in Notifications');
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'Share a plan with ${widget.name}',
        saveLabel: 'Invite',
        onSave: _invite,
        children: [
          ChoiceField<SharedPlan>(
              label: 'Saved plan', value: _plan, options: widget.plans, text: (p) => p.latest.title, onChanged: (p) => setState(() => _plan = p)),
        ],
      );
}

/// The tokens a group can spend on its plan.
class GroupTokens extends ConsumerWidget {
  const GroupTokens(this.plan, {super.key});
  final SharedPlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mine = plan.ownerUid == ref.watch(uidProvider);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${grouped(plan.tokens)} group tokens', style: context.text.titleSmall),
            Text(mine ? 'Anyone on this plan can use them for changes with AI.' : 'Changes with AI use these, not your own.',
                style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
          ]),
        ),
        if (mine) TextButton(onPressed: () => FormSheet.show<void>(context, AddTokensSheet(plan.group())), child: const Text('Add tokens')),
      ]),
    );
  }
}

class AddTokensSheet extends ConsumerStatefulWidget {
  const AddTokensSheet(this.group, {super.key});
  final PlanGroup group;
  @override
  ConsumerState<AddTokensSheet> createState() => _AddTokensSheetState();
}

class _AddTokensSheetState extends ConsumerState<AddTokensSheet> {
  final _amount = TextEditingController();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  static int? _parse(String text) => int.tryParse(text.replaceAll(',', '').trim());

  @override
  Widget build(BuildContext context) {
    final balance = ref.watch(appUserProvider).value?.tokens ?? 0;
    return FormSheet(
      title: 'Add group tokens',
      saveLabel: 'Add tokens',
      onSave: () => ref.read(sharingRepositoryProvider).addTokens(ref.read(appUserProvider).requireValue!, widget.group, _parse(_amount.text)!),
      children: [
        Text('They come from your own ${grouped(balance)} tokens and can\'t be moved back.',
            style: context.text.bodyMedium?.copyWith(color: context.tones.muted)),
        AppField('Tokens', _amount, required: true, keyboard: TextInputType.number, validator: (v) {
          final n = _parse(v);
          return n == null || n < 1 ? 'Enter a whole number' : n > balance ? 'You have ${grouped(balance)}' : null;
        }),
      ],
    );
  }
}

/// The group can't pay for a change: the owner can add tokens, anyone else can ask for them in the chat.
Future<void> groupNeedsTokens(BuildContext context, WidgetRef ref, PlanGroup group, {required int price, required num balance}) async {
  final mine = group.ownerUid == ref.read(uidProvider);
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Not enough group tokens'),
      content: Text('This needs $price tokens. The group has ${grouped(balance)}.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: Text(mine ? 'Add tokens' : 'Ask the owner')),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  if (mine) return FormSheet.show<void>(context, AddTokensSheet(group));
  await guard(
      context,
      () => ref.read(sharingRepositoryProvider).send(ref.read(appUserProvider).requireValue!, group,
          'Please add tokens to this plan. A change needs $price and the group has ${grouped(balance)}.'),
      done: 'Asked in the plan\'s chat');
}

Future<void> leavePlan(BuildContext context, WidgetRef ref, SharedPlan plan) async {
  final sure = await confirm(context,
      title: 'Leave ${plan.latest.title}?', body: 'You lose the plan and its chat. The owner can invite you again.', action: 'Leave', cancel: 'Stay');
  if (!sure || !context.mounted) return;
  final left = await guard(
      context, () => ref.read(sharingRepositoryProvider).leave(ref.read(appUserProvider).requireValue!, ref.read(emailProvider)!, plan),
      done: 'You left ${plan.latest.title}');
  if (left && context.mounted) context.pop();
}
