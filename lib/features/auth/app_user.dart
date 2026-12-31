const adminRoles = {'admin', 'activity_admin', 'accounts_admin', 'db_admin'};

final _phoneLike = RegExp(r'^\+?\d{8,15}$');

/// A phone number saved as a display name isn't a name.
String cleanName(String? raw) {
  final name = raw?.trim() ?? '';
  return _phoneLike.hasMatch(name.replaceAll(RegExp(r'[\s-]'), '')) ? '' : name;
}

/// `vaasal-users/{uid}`.
class AppUser {
  AppUser(this.uid, this.data);
  final String uid;
  final Map<String, dynamic> data;

  String _text(String key) => data[key] as String? ?? '';
  String get name => cleanName(data['displayName'] as String?);
  String get displayName => name.isEmpty ? 'User' : name;
  String get firstName => displayName.split(' ').first;
  String get email => _text('email');
  String get phone => _text('phoneNumber');
  String get photoUrl => _text('photoURL');
  String get address => _text('address');
  String get pincode => _text('pincode');
  String get username => _text('username');
  bool get phoneVerified => data['phoneVerified'] == true;
  bool get isAdmin => adminRoles.contains(data['role']);
  bool get agreementAccepted => data['agreementAccepted'] == true;
  List<String> get followedConsultants => [...?(data['followedConsultants'] as List?)?.whereType<String>()];

  /// Accounts from before tokens existed have no balance yet and start from 150.
  num get tokens => data['availablecredits'] as num? ?? 150;
  num get tokensPurchased => data['tokensPurchased'] as num? ?? 0;
  num get tokensConsumed => data['tokensConsumed'] as num? ?? 0;
  int get dailyStreak => (data['dailyStreak'] as num?)?.toInt() ?? 0;
  String get lastDailyReward => _text('lastDailyRewardDate');
  int get storageLimit {
    final limit = (data['storageLimit'] as num?)?.toInt() ?? 0;
    return limit > 0 ? limit : 1024 * 1024 * 1024;
  }

  int get storageUsed => (data['totalStorageUsed'] as num?)?.toInt() ?? 0;
}
