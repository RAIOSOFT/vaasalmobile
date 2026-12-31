import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaasal_mobile/core/format.dart';
import 'package:vaasal_mobile/core/recurrence.dart';
import 'package:vaasal_mobile/core/router.dart';
import 'package:vaasal_mobile/features/auth/auth_repository.dart';
import 'package:vaasal_mobile/features/auth/username_guard.dart';
import 'package:vaasal_mobile/features/home_owner/data/bills.dart';
import 'package:vaasal_mobile/features/home_owner/data/jobs.dart';
import 'package:vaasal_mobile/features/home_owner/data/property.dart';
import 'package:vaasal_mobile/features/wallet/rewards_repository.dart';

void main() {
  group('repeating dates', () {
    test('a monthly series on the 31st uses short months and then returns to the 31st', () {
      final r = Recurrence.from(Frequency.monthly, DateTime(2027, 1, 31));
      expect(r.next('2027-01-31'), '2027-02-28');
      expect(r.next('2027-02-28'), '2027-03-31');
      expect(r.next('2028-01-31'), '2028-02-29');
      expect(r.next('2026-12-31'), '2027-01-31');
    });
    test('weekly crosses the year, and a series stops at its end date', () {
      expect(const Recurrence(Frequency.weekly).next('2026-12-29'), '2027-01-05');
      final r = Recurrence.from(Frequency.monthly, DateTime(2027, 1, 5), until: DateTime(2027, 2, 5));
      expect(r.next('2027-01-05'), '2027-02-05');
      expect(r.next('2027-02-05'), isNull);
    });
    test('unknown stored values do not repeat', () {
      expect(Recurrence.tryParse({'frequency': 'yearly'}), isNull);
      expect(Recurrence.tryParse('monthly'), isNull);
    });
  });

  group('usernames', () {
    test('accepts ordinary names', () {
      for (final name in ['mahesh_iyer', 'priya21', 'lakeview']) {
        expect(usernameError(name), isNull, reason: name);
      }
    });
    test('refuses what the web refuses', () {
      for (final name in ['ab', '12345', 'has space', 'dash-ed', 'admin', 'vaasal_support', 'a' * 31]) {
        expect(usernameError(name), isNotNull, reason: name);
      }
    });
  });

  group('router', () {
    test('holds people at the step they have not finished', () {
      expect(redirectFor(Session.signedOut, '/home'), '/sign-in');
      expect(redirectFor(Session.needsUsername, '/rent'), '/username');
      expect(redirectFor(Session.needsAgreement, '/username'), '/agreement');
      expect(redirectFor(Session.admin, '/home'), '/admin');
      expect(redirectFor(Session.signedOut, '/sign-in'), isNull);
    });
    test('moves on once ready, and leaves other pages alone', () {
      expect(redirectFor(Session.ready, '/agreement'), '/home');
      expect(redirectFor(Session.ready, '/property/abc'), isNull);
    });
    test('property links', () {
      expect(propertyPath('p1'), '/property/p1');
      expect(propertyPath('p1', unitId: 'u1', tab: PropertyModule.jobs), '/property/p1?unit=u1&tab=jobs');
    });
  });

  test('daily streak', () {
    final on = DateTime(2027, 1, 1);
    expect(nextStreak('2026-12-31', 4, on), 5);
    expect(nextStreak('2026-12-29', 4, on), 1);
    expect(nextStreak('', 0, on), 1);
  });

  test('job totals: received payments count as income, expenses as money paid', () {
    expect(entryTotals({'type': 'material', 'material': {'cost': 500}}), {'totalMaterialCost': 500});
    expect(entryTotals({'type': 'payment', 'payment': {'amount': 90, 'direction': 'received'}}), {'totalIncomeAmount': 90});
    expect(entryTotals({'type': 'expense', 'expense': {'amount': 70}, 'attachments': [{'size': 12}]}),
        {'totalPaymentAmount': 70, 'totalAttachmentBytes': 12});
    expect(entryTotals({'type': 'text', 'text': 'hi'}), isEmpty);
  });

  test('editing a tenant keeps fields only the web knows, and clears what was emptied', () {
    final before = Tenant.tryParse({'name': 'Ravi', 'phone': '1', 'agreementTerms': {'notice': 2}})!;
    final after = Tenant(name: 'Ravi K', raw: {...before.raw}..remove('phone')).toMap();
    expect(after, {'name': 'Ravi K', 'agreementTerms': {'notice': 2}});
  });

  test('a viewer sees only what was shared', () {
    final a = Access.fromIndex({'role': 'viewer', 'permissions': {'bills': true, 'unitIds': ['u1'], 'mainProperty': false}});
    expect(a.canView(PropertyModule.bills), isTrue);
    expect(a.canEdit(PropertyModule.bills), isFalse);
    expect(a.canView(PropertyModule.jobs), isFalse);
    expect(a.canSeeUnit('u1'), isTrue);
    expect(a.canSeeUnit('u2'), isFalse);
    expect(a.mainProperty, isFalse);
  });

  test('repeating bills catch up once, and only the last one keeps repeating', () async {
    final db = FakeFirebaseFirestore();
    final bills = BillRepository(db);
    final now = today(), start = DateTime(now.year, now.month, now.day - 21);
    await bills.add({
      'userId': 'me', 'title': 'Water', 'amount': 100, 'status': 'Pending', 'dueDate': isoDate(start),
      'recurrence': Recurrence.from(Frequency.weekly, start).toMap(),
    });
    expect(await bills.ensureUpcoming('me'), 4); // 14 and 7 days ago, today, and next week
    expect(await bills.ensureUpcoming('me'), 0);
    final all = await db.collection('vaasal-bills').get();
    expect(all.docs, hasLength(5));
    expect(all.docs.where((QueryDocumentSnapshot<Map<String, dynamic>> d) => d['isSeriesHead'] == true), hasLength(1));
  });
}
