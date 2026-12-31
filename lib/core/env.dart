/// Build-time configuration, supplied with `--dart-define-from-file=env/<name>.json`.
abstract final class Env {
  static const name = String.fromEnvironment('APP_ENV', defaultValue: 'staging');

  /// Talks to the local Firebase emulators instead of a real project.
  static const useEmulator = bool.fromEnvironment('USE_EMULATOR');
  static const emulatorHost = String.fromEnvironment('EMULATOR_HOST', defaultValue: 'localhost');

  static const apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  /// Staging shares its project with other products, so Vaasal has its own database and bucket there.
  static const databaseId = String.fromEnvironment('FIRESTORE_DATABASE_ID', defaultValue: '(default)');
  static const authDomain = String.fromEnvironment('FIREBASE_AUTH_DOMAIN');
  static const storageBucket = String.fromEnvironment('FIREBASE_STORAGE_BUCKET');
  static const senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const iosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');
  static const androidAppId = String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
  static const googleIosClientId = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');
  static const googleServerClientId = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');

  /// Plan AI services. Each takes the signed-in person's Firebase ID token.
  static const relevantPlansUrl = String.fromEnvironment('RELEVANT_PLANS_URL');
  static const generatePlanUrl = String.fromEnvironment('GENERATE_PLAN_URL');
  static const describePlanUrl = String.fromEnvironment('DESCRIBE_PLAN_URL');
  static const comparePlansUrl = String.fromEnvironment('COMPARE_PLANS_URL');
  static const roomDesignUrl = String.fromEnvironment('VIMANA_URL');

  /// The iOS SDK stops the whole app if phone sign-in starts before the app is registered in Firebase.
  static bool phoneConfigured({required bool ios}) => useEmulator || (ios ? iosAppId : androidAppId).isNotEmpty;

  static bool get isProduction => name == 'production';
  static bool get isConfigured => apiKey.isNotEmpty && projectId.isNotEmpty;
}
