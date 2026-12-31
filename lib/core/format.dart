import 'package:intl/intl.dart';

final _inr = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
final _inrPaise = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
final _count = NumberFormat.decimalPattern('en_IN');

String money(num value) => value == value.roundToDouble() ? _inr.format(value) : _inrPaise.format(value);
String grouped(num value) => _count.format(value);

String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// YYYY-MM-DD read as a local date. `DateTime.parse` on a full timestamp could shift the day.
DateTime? parseIsoDate(String? iso) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso ?? '');
  if (m == null) return null;
  return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
}

DateTime today() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

String day(DateTime d) => DateFormat('d MMM yyyy').format(d);
String dayFromIso(String? iso) {
  final d = parseIsoDate(iso);
  return d == null ? '—' : day(d);
}

String month(DateTime d) => DateFormat('MMMM yyyy').format(d);
String clock(int ms) => DateFormat('h:mm a').format(DateTime.fromMillisecondsSinceEpoch(ms));

/// "Today", "Tomorrow", "3 days overdue" — how due dates read across the app.
String dueLabel(String? iso) {
  final d = parseIsoDate(iso);
  if (d == null) return 'No due date';
  final days = DateTime.utc(d.year, d.month, d.day)
      .difference(DateTime.utc(today().year, today().month, today().day))
      .inDays;
  return switch (days) {
    0 => 'Due today',
    1 => 'Due tomorrow',
    -1 => '1 day overdue',
    < 0 => '${-days} days overdue',
    < 8 => 'Due in $days days',
    _ => 'Due ${day(d)}',
  };
}

String ago(int ms) {
  final diff = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inHours < 1) return '${diff.inMinutes}m ago';
  if (diff.inDays < 1) return '${diff.inHours}h ago';
  if (diff.inDays == 1) return 'Yesterday';
  return DateFormat('d MMM').format(DateTime.fromMillisecondsSinceEpoch(ms));
}

String fileSize(num bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble(), i = 0;
  while (value >= 1024 && i < units.length - 1) {
    value /= 1024;
    i++;
  }
  return '${value.toStringAsFixed(value >= 10 || i == 0 ? 0 : 1)} ${units[i]}';
}
