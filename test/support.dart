import 'package:shared_preferences/shared_preferences.dart';

/// The phone's own small storage, empty.
Future<SharedPreferences> emptyPrefs() {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}
