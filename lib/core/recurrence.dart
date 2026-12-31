import 'format.dart';

/// Most occurrences created in one catch-up, so a long-ignored series can't create hundreds.
const maxCatchUp = 24;

enum Frequency { weekly, monthly }

/// How a bill or rent request repeats. Same stored shape as the web app.
class Recurrence {
  const Recurrence(this.frequency, {this.anchorDay, this.endDate});

  /// Starts a series on [due]. Monthly series remember the day, so a 31st doesn't drift to the 28th.
  factory Recurrence.from(Frequency frequency, DateTime due, {DateTime? until}) => Recurrence(
        frequency,
        anchorDay: frequency == Frequency.monthly ? due.day : null,
        endDate: until == null ? null : isoDate(until),
      );

  static Recurrence? tryParse(Object? value) {
    if (value is! Map) return null;
    final frequency = Frequency.values.asNameMap()[value['frequency']];
    if (frequency == null) return null;
    return Recurrence(frequency,
        anchorDay: (value['anchorDay'] as num?)?.toInt(), endDate: value['endDate'] as String?);
  }

  final Frequency frequency;
  final int? anchorDay;
  final String? endDate;

  String get label => frequency == Frequency.weekly ? 'Weekly' : 'Monthly';

  Map<String, dynamic> toMap() => {
        'frequency': frequency.name,
        'anchorDay': ?anchorDay,
        'endDate': ?endDate,
      };

  /// The due date after [dueDate], or null once the series has reached its end.
  String? next(String dueDate) {
    final current = parseIsoDate(dueDate);
    if (current == null) return null;
    final DateTime next;
    if (frequency == Frequency.weekly) {
      next = DateTime(current.year, current.month, current.day + 7);
    } else {
      final anchor = anchorDay ?? current.day;
      final lastDay = DateTime(current.year, current.month + 2, 0).day;
      next = DateTime(current.year, current.month + 1, anchor < lastDay ? anchor : lastDay);
    }
    final iso = isoDate(next);
    return endDate != null && iso.compareTo(endDate!) > 0 ? null : iso;
  }
}

/// Occurrences due on or before this date should already exist.
String horizonIso(int leadDays) {
  final t = today();
  return isoDate(DateTime(t.year, t.month, t.day + leadDays));
}
