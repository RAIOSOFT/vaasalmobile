import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../home_owner/data/property_repository.dart';
import '../home_owner/data/rent.dart';
import '../plan_ai/data/sharing.dart';
import '../plan_ai/ui/sharing_widgets.dart';

/// Things waiting on the user. Like the web, they stay until acted on, so there is no read state.
final _countProvider = Provider<int>((ref) =>
    (ref.watch(invitesProvider).value?.length ?? 0) +
    (ref.watch(planInvitesProvider).value?.length ?? 0) +
    (ref.watch(rentToPayProvider).value?.where((r) => r.unpaid).length ?? 0) +
    (ref.watch(rentToCollectProvider).value?.where((r) => r.status == RentStatus.paid).length ?? 0));

class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(_countProvider);
    return IconButton(
      tooltip: n == 0 ? 'Notifications' : 'Notifications, $n waiting',
      onPressed: () => context.push('/notifications'),
      icon: Badge(isLabelVisible: n > 0, label: Text('$n'), child: const Icon(Icons.notifications_outlined)),
    );
  }
}

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final invites = ref.watch(invitesProvider).value ?? const <Invite>[];
    final plans = ref.watch(planInvitesProvider).value ?? const <SharedPlan>[];
    final toPay = (ref.watch(rentToPayProvider).value ?? const <RentRequest>[]).where((r) => r.unpaid);
    final toConfirm = (ref.watch(rentToCollectProvider).value ?? const <RentRequest>[]).where((r) => r.status == RentStatus.paid);
    final items = [
      for (final i in invites) (i.invitedAt, _InviteCard(i) as Widget),
      for (final p in plans) (p.latest.savedAt, PlanInviteCard(p)),
      for (final r in toPay)
        (r.updatedAt, _RentCard(r, r.status == RentStatus.notReceived ? '${r.requesterName} says rent did not arrive' : '${r.requesterName} asked for rent')),
      for (final r in toConfirm) (r.updatedAt, _RentCard(r, '${r.payerName} paid. Confirm it reached you')),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: items.isEmpty
          ? const EmptyState(
              icon: Icons.notifications_none, title: 'Nothing waiting', body: 'Rent requests and invites to properties and plans appear here.')
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (_, i) => Appear(index: i, child: items[i].$2)),
    );
  }
}

class _RentCard extends StatelessWidget {
  const _RentCard(this.request, this.title);
  final RentRequest request;
  final String title;
  @override
  Widget build(BuildContext context) => AppCard(
        onTap: () => context.push('/rent'),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
          const IconTile(Icons.payments_outlined),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
              Text(title, style: context.text.titleSmall),
              Text('${money(request.amount)} for ${request.title}\n${request.place} · ${ago(request.updatedAt)}',
                  style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
            ]),
          ),
        ]),
      );
}

class _InviteCard extends ConsumerWidget {
  const _InviteCard(this.invite);
  final Invite invite;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> answer(bool accept) => guard(
        context,
        () => ref.read(propertyRepositoryProvider).answerInvite(ref.read(uidProvider)!, invite.propertyId, accept: accept),
        done: accept ? '${invite.title} added to your properties' : 'Invite declined');
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${invite.inviter} shared ${invite.title}', style: context.text.titleSmall),
        const SizedBox(height: 4),
        Text(invite.editor ? 'You can view and edit it.' : 'You can view it.',
            style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, children: [
          FilledButton(onPressed: () => answer(true), child: const Text('Accept')),
          TextButton(onPressed: () => answer(false), child: const Text('Decline')),
        ]),
      ]),
    );
  }
}
