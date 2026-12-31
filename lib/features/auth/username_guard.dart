import 'username_words.g.dart';

const _inappropriate = 'This username contains inappropriate language. Please choose another.';
const _leet = {'0': 'o', '1': 'i', '3': 'e', '4': 'a', '5': 's', '7': 't', '8': 'b', '9': 'g'};

/// The web app's instant username checks. Returns what is wrong, or null.
String? usernameError(String input) {
  final name = input.trim().toLowerCase();
  if (!RegExp(r'^[a-z0-9_]{3,30}$').hasMatch(name)) {
    return 'Use 3 to 30 letters, numbers or underscores.';
  }
  if (RegExp(r'^\d+$').hasMatch(name)) return 'Username cannot be purely numbers.';
  if (reservedHandles.contains(name)) return 'This username is reserved and cannot be used.';
  if (['vaasal', 'tharaai', 'grihamantra'].any(name.contains) &&
      ['admin', 'official', 'support', 'team'].any(name.contains)) {
    return 'This username is reserved for platform staff.';
  }
  final plain = name
      .replaceAll('_', '')
      .split('')
      .map((c) => _leet[c] ?? c)
      .join()
      .replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
  final blocked = severeTerms.followedBy(regionalTerms);
  return blocked.any((w) => name.contains(w) || plain.contains(w)) ? _inappropriate : null;
}
