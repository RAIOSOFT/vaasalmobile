import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/auth_repository.dart';

/// Token purchases, newest first (`vaasal-payments`).
final paymentsProvider = StreamProvider.autoDispose<List<Map<String, dynamic>>>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.warm().watch(firestoreProvider)
      .collection('vaasal-payments')
      .where('userid', isEqualTo: uid)
      .snapshots()
      .map((s) => [for (final d in s.docs) d.data()]
        ..sort((a, b) => (b['cdate'] as num? ?? 0).compareTo(a['cdate'] as num? ?? 0)));
});

/// What tokens were spent on, newest first (`vaasal-usage-history`).
final usageProvider = StreamProvider.autoDispose<List<Map<String, dynamic>>>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.warm().watch(firestoreProvider)
      .collection('vaasal-usage-history')
      .where('userid', isEqualTo: uid)
      .snapshots()
      // What a shared plan's group used came from the group, not from this person.
      .map((s) => [for (final d in s.docs) if (!_groupUse.contains(d.data()['opKey'])) d.data()]
        ..sort((a, b) => (b['cdate'] as num? ?? 0).compareTo(a['cdate'] as num? ?? 0)));
});

const _groupUse = {'group_regeneration', 'group_allocation'};

String usageName(Map<String, dynamic> use) => switch (use['opKey']) {
      'generate_floorplan' => 'Floor plan',
      'modify_floorplan' => 'Floor plan change',
      'describe_floorplan' => 'Floor plan details',
      'generate_roomdesign' || 'generate_interior' => 'Room design',
      'restyle_interior' => 'Room design change',
      'group_refill' => 'Added to a shared plan',
      final String key when key.isNotEmpty => '${key[0].toUpperCase()}${key.substring(1).replaceAll('_', ' ')}',
      _ => use['action'] is String && use['action'] != '' ? '${use['action']}' : 'Tokens used',
    };

class WalletScreen extends ConsumerWidget {
  const WalletScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(appUserProvider).value;
    final usage = ref.watch(usageProvider);
    final used = (usage.value ?? const []).fold<num>(0, (sum, u) => sum + (u['creditsDeducted'] as num? ?? 0));
    final muted = context.text.bodyMedium?.copyWith(color: context.tones.muted);
    return Scaffold(
      appBar: AppBar(title: const Text('Tokens')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
        Appear(
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: const LinearGradient(
                    begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Brand.tealDeep, Color(0xFF0E5C60)])),
            child: DefaultTextStyle(
              style: context.text.bodyMedium!.copyWith(color: Colors.white),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(grouped(user?.tokens ?? 0), style: context.text.displaySmall?.copyWith(color: Colors.white)),
                const Text('tokens available'),
                const SizedBox(height: 14),
                Text('${grouped(user?.tokensPurchased ?? 0)} added · ${grouped(used)} used'),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 22),
        Text('Used for', style: context.text.titleMedium),
        const SizedBox(height: 8),
        ...switch (usage) {
          AsyncValue(hasValue: true, :final value) when value!.isEmpty => [
              Text('Floor plans and room designs you make are listed here.', style: muted),
            ],
          AsyncValue(hasValue: true, :final value) => [
              for (final u in value!.take(30))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const IconTile(Icons.auto_awesome_outlined, size: 40),
                  title: Text(usageName(u)),
                  subtitle: Text(ago((u['cdate'] as num? ?? 0).toInt())),
                  trailing: Text('−${grouped(u['creditsDeducted'] as num? ?? 0)}', style: context.text.titleSmall),
                ),
            ],
          AsyncValue(:final error?) => [Text(errorText(error), style: muted)],
          _ => [const LinearProgressIndicator()],
        },
        const SizedBox(height: 22),
        Text('Purchases', style: context.text.titleMedium),
        const SizedBox(height: 8),
        ...switch (ref.watch(paymentsProvider)) {
          AsyncValue(hasValue: true, :final value) when value!.isEmpty => [
              Text('Token packs you buy are listed here.', style: muted),
            ],
          AsyncValue(hasValue: true, :final value) => [
              for (final p in value!)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const IconTile(Icons.add_card, size: 40),
                  title: Text('${grouped(p['tokens'] as num? ?? 0)} tokens'),
                  subtitle: Text(day(DateTime.fromMillisecondsSinceEpoch((p['cdate'] as num? ?? 0).toInt()))),
                  trailing: Text(money(p['amount'] as num? ?? 0), style: context.text.titleSmall),
                ),
            ],
          AsyncValue(:final error?) => [Text(errorText(error), style: muted)],
          _ => [const LinearProgressIndicator()],
        },
      ]),
    );
  }
}
