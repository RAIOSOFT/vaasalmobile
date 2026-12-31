# Vaasal mobile

Flutter app (iOS and Android) for Vaasal. It uses the same collections and database rules as the web app in `../gbot`. On live both use the same project, so an account and its data work in both. On staging the app has a database of its own (see below).

What is built and what is still web-only: [docs/parity.md](docs/parity.md).

## Run

```bash
flutter pub get
flutter run --dart-define-from-file=env/staging.json
```

| File | Talks to |
| --- | --- |
| `env/emulator.json` | Local emulators, no real data |
| `env/staging.json` | `house-bot-b4eb3`, database and bucket for Vaasal only |
| `env/production.json` | `vaasalai` |

`env/*.json` holds the same public Firebase web config the website ships. No secrets belong there.

### Local emulators

```bash
tool/emulators.sh ../gbot
```

In a second terminal:

```bash
python3 tool/seed_emulator.py
```

To use Plan AI without paying for it, start its stand-in in a third terminal. It draws simple made-up pictures:

```bash
python3 tool/fake_ai.py
```

```bash
flutter run --dart-define-from-file=env/emulator.json
```

With `env/staging.json` Plan AI calls the real, paid services.

The demo sign-ins are in `tool/seed_emulator.py`. On an Android emulator add `--dart-define=EMULATOR_HOST=10.0.2.2`.

## Vaasal staging

Other products share the staging project `house-bot-b4eb3`, so Vaasal has its own database, `vaasal-staging`, and its own bucket, `house-bot-b4eb3-vaasal-staging`. Logins are still shared by the whole project. The website's staging build uses the same database and bucket.

After the web app's `firestore.rules` change, or the files in `tool/staging/`:

```bash
tool/deploy_staging.sh ../gbot
```

It changes only Vaasal's database and bucket. Do not deploy the web app's rules to the project's main database: that would remove other products' rules.

The bucket has its own `tool/staging/storage.rules`, because file rules can only look things up in a project's main database. It covers the app and the website. Who is an admin for files comes from `tharaai-users` in the main database, so a new staging admin needs `role: admin` there as well as in `vaasal-users`.

### Old staging data

Vaasal's records and files were copied from the project's main database and bucket on 30 December 2026: `tharaai-*` became `vaasal-*` and `admin-*` became `vaasal-admin-*`, with the same record ids. `consult-jobs` and `thaarai-mp*` keep their names because the web app still uses those.

```bash
python3 tool/copy_from_main.py            # preview
python3 tool/copy_from_main.py --apply    # copy what is not there yet
```

It only reads the main database and bucket, and leaves records that already exist as they are. Running it again also brings back copied records that were deleted since. Copying files needs read access to the main bucket (Storage Object Viewer), which was given only for the copy.

## Google and phone sign-in

The app id is `vaasalai.vaasal.app`. Each button shows only when its ids are filled in, in `env/*.json`.

| Project | Apps registered | Google and phone |
| --- | --- | --- |
| Staging | Yes, with one Mac's Android debug key | Ids filled in |
| Live | Not yet | Hidden |

To register the apps in live, sign in with an account that owns `vaasalai`:

1. In the Firebase console add an iOS and an Android app with id `vaasalai.vaasal.app`. For Android add the SHA-1 and SHA-256 of the release signing key, and of Google Play's signing key once the app is there. Google allows one app id and SHA-1 pair in one project only, so the debug key stays with staging.
2. Copy the app ids into `FIREBASE_IOS_APP_ID` and `FIREBASE_ANDROID_APP_ID`, and the OAuth client ids into `GOOGLE_IOS_CLIENT_ID` and `GOOGLE_SERVER_CLIENT_ID` (the web client), in `env/production.json`.
3. Run `python3 tool/native_config.py`. It adds the iOS URL schemes those sign-ins return through.

For another Mac's Android builds, add its debug key to the staging app.

Without an APNs key, phone sign-in on iOS opens a short browser check first. To avoid it, upload an APNs key in Firebase and turn on Push Notifications in Xcode.

A test phone number needs no SMS: Firebase console, Authentication, Sign-in method, Phone, Phone numbers for testing.

## Demo data on staging

Adds the same people, homes, bills, shops and posts as the local demo. It uses the account from `firebase login`, asks you to choose the password, and needs the web app next to this folder.

```bash
python3 tool/demo_data.py add staging --email demo@example.com --tenant-email tenant@example.com
```

Run it again on the day of a demo to refresh the dates. Add `--phone +919999900000` to let the demo login sign in with a test number. To take the demo data out:

```bash
python3 tool/demo_data.py remove staging
```

It never replaces records it did not add, and removes only those it added. Things made by hand in the app with the demo login stay. Everyone who uses Vaasal staging sees the demo shops, consultants and posts.

## Test

```bash
flutter test
```

`integration_test/rules_test.dart` runs the app's own reads and writes against the web app's real `firestore.rules` and `storage.rules`. Start the emulators first. Run it whenever the rules change.

```bash
flutter test integration_test --dart-define-from-file=env/emulator.json
```

## Release

```bash
flutter build appbundle --release --obfuscate --split-debug-info=build/symbols --dart-define-from-file=env/production.json
```

```bash
flutter build ipa --release --obfuscate --split-debug-info=build/symbols --dart-define-from-file=env/production.json
```

Fonts (Outfit, Plus Jakarta Sans) are downloaded from Google Fonts on first launch. Add the `.ttf` files to `assets/` before release so a first launch offline looks right.

Android release signing is not set up yet: `android/app/build.gradle.kts` still signs with the debug key.

## Layout

```
lib/core/       config, theme, router, shared widgets, uploads, document encryption
lib/features/   one folder per feature: data (models, repositories, providers) and screens
tool/           sync from the web app, native config, emulators, demo data
```

- State is Riverpod, navigation is go_router. `sessionProvider` decides which sign-up step a person is at, and the router follows it.
- Screens never call Firestore. They watch providers and call repositories. Each listener is created once and shared.
- After the web app changes its config, terms or blocked usernames, run `python3 tool/sync_from_web.py ../gbot`.
- After the web app changes its Plan AI prompts, run `node tool/plan_prompts.mjs ../gbot`.
- Documents are encrypted on the phone in the web app's exact format. `test/document_crypto_test.dart` opens a file made by the web code.
