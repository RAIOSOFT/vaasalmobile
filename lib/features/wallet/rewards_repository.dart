import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../auth/app_user.dart';

final rewardsRepositoryProvider = Provider<RewardsRepository>((ref) => RewardsRepository(ref.watch(firestoreProvider)));

/// Tokens in today's gift, or 0 when the gift is switched off. Set by admins on the web.
final dailyGiftProvider = FutureProvider<int>((ref) => ref.watch(rewardsRepositoryProvider).dailyTokens());

int nextStreak(String lastDate, int streak, DateTime on) {
  final last = parseIsoDate(lastDate);
  if (last == null) return 1;
  final days = DateTime.utc(on.year, on.month, on.day).difference(DateTime.utc(last.year, last.month, last.day)).inDays;
  return switch (days) { 1 => streak > 0 ? streak + 1 : 2, 0 => streak > 0 ? streak : 1, _ => 1 };
}

/// Every token added is written together with a one-time log entry; firestore.rules checks the amount
/// against the admin settings and refuses the credit without it.
class RewardsRepository {
  RewardsRepository(this._db);
  final FirebaseFirestore _db;

  Future<Map<String, dynamic>?> _config(String id) async => (await _db.doc('vaasal-admin-config/$id').get()).data();

  Future<int> dailyTokens() async {
    final config = await _config('daily-gift');
    if (config?['isEnabled'] == false) return 0;
    return (config?['dailyTokens'] as num?)?.toInt() ?? 5;
  }

  Future<void> applyWelcomeBonus(String uid) async {
    final tokens = (await _config('welcome-bonus'))?['bonusTokens'] as num? ?? 0;
    if (tokens > 0) {
      await _grant('${uid}_welcome', uid, tokens, 'welcome_bonus', 'Welcome bonus of $tokens tokens applied on sign-up');
    }
    await _db.doc('vaasal-users/$uid').update(
        {'welcomeBonusApplied': true, 'rewardAppliedAt': DateTime.now().toUtc().toIso8601String()});
  }

  /// Returns the tokens added.
  Future<int> claimDaily(AppUser user) async {
    final date = isoDate(today());
    final tokens = await dailyTokens();
    if (tokens <= 0 || user.lastDailyReward.startsWith(date)) return 0;
    final streak = nextStreak(user.lastDailyReward, user.dailyStreak, today());
    await _grant('${user.uid}_daily_$date', user.uid, tokens, 'daily_gift',
        'Daily gift of $tokens tokens for using Vaasal (Day $streak streak)',
        log: {'date': date},
        user: {
          'lastDailyRewardDate': date,
          'lastDailyRewardAt': DateTime.now().toUtc().toIso8601String(),
          'dailyStreak': streak,
        });
    return tokens;
  }

  Future<void> _grant(String logId, String uid, num tokens, String type, String note,
      {Map<String, dynamic> log = const {}, Map<String, dynamic> user = const {}}) {
    final batch = _db.batch()
      ..set(_db.doc('vaasal-reward-log/$logId'), {
        'type': type,
        'userId': uid,
        'tokens': tokens,
        'note': note,
        ...log,
        'appliedAt': DateTime.now().toUtc().toIso8601String(),
      })
      ..update(_db.doc('vaasal-users/$uid'), {
        ...user,
        'availablecredits': FieldValue.increment(tokens),
        'tokensPurchased': FieldValue.increment(tokens),
        'lastCreditKind': 'reward',
        'lastCreditId': logId,
      });
    return batch.commit();
  }
}
