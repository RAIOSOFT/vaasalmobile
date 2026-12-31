// Walks the busiest screens and prints how long each frame took. Start the emulators and add the demo data first:
//   flutter test integration_test/smoothness_test.dart --dart-define-from-file=env/emulator.json -d <simulator>
// A simulator runs a slower debug build, so compare two runs rather than reading the numbers as real ones.
import 'dart:ui';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vaasal_mobile/core/bootstrap.dart';
import 'package:vaasal_mobile/core/env.dart';
import 'package:vaasal_mobile/core/providers.dart';
import 'package:vaasal_mobile/main.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('frames while scrolling and opening pages', (tester) async {
    expect(Env.isProduction, isFalse);
    final prefs = await bootstrap();
    await FirebaseAuth.instance.signInWithEmailAndPassword(email: 'owner@example.test', password: 'local-test-only');
    await tester.pumpWidget(ProviderScope(overrides: [prefsProvider.overrideWithValue(prefs)], child: const VaasalApp()));

    Future<void> wait(int ms) => tester.pump(Duration(milliseconds: ms));
    Future<void> until(Finder f) async {
      for (var i = 0; i < 60 && f.evaluate().isEmpty; i++) {
        await wait(100);
      }
      expect(f, findsWidgets);
    }

    final frames = <FrameTiming>[], worst = <String, List<Duration>>{};
    binding.addTimingsCallback(frames.addAll);
    Future<void> measure(String name, Future<void> Function() walk, {required bool first}) async {
      await wait(1200);
      frames.clear();
      await walk();
      await wait(1200);
      if (first) return;
      final start = frames.first.timestampInMicroseconds(FramePhase.buildStart);
      final slowest = [...frames]..sort((a, b) => b.buildDuration.compareTo(a.buildDuration));
      String ms(Duration d) => (d.inMicroseconds / 1000).toStringAsFixed(1);
      (worst[name] ??= []).add(slowest.first.buildDuration);
      // ignore: avoid_print
      print('SMOOTH $name: slowest ${[for (final f in slowest.take(4)) '${ms(f.buildDuration)} at ${(f.timestampInMicroseconds(FramePhase.buildStart) - start) ~/ 1000}'].join(', ')}; '
          'draw ${ms(frames.map((f) => f.rasterDuration).reduce((a, b) => a > b ? a : b))}; over 8 ms: ${frames.where((f) => f.buildDuration.inMicroseconds > 8000).length} of ${frames.length}');
    }

    Future<void> tab(String label) => tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
    Future<void> scroll(Offset by) async {
      final list = find.byType(CustomScrollView).hitTestable().last;
      for (final d in [by, by, -by, -by]) {
        await tester.fling(list, d, 2500);
        await wait(500);
      }
    }

    await until(find.byType(NavigationBar));
    await wait(1500);
    // The first pass also warms the debug build up, so it is always slower and isn't printed.
    for (final first in [true, false, false, false]) {
      await measure('feed scroll', () => scroll(const Offset(0, -600)), first: first);
      await measure('switch tabs', () async {
        for (final t in ['Properties', 'Explore', 'Chats', 'Home']) {
          await tab(t);
          await wait(500);
        }
      }, first: first);
      await tab('Explore');
      await wait(600);
      await tester.tap(find.text('Marketplace').first);
      await until(find.text('Shops near you'));
      await measure('marketplace scroll', () => scroll(const Offset(0, -500)), first: first);
      await measure('open and close product', () async {
        await tester.tap(find.text('Matte grey floor tile').hitTestable().first);
        await wait(1200);
        await tester.tap(find.byTooltip('Back').hitTestable().first);
      }, first: first);
      await tab('Properties');
      await until(find.text('Lake View House'));
      await wait(600);
      await measure('open and close property', () async {
        await tester.tap(find.text('Lake View House').hitTestable().first);
        await wait(1200);
        await tester.tap(find.byTooltip('Back').hitTestable().first);
      }, first: first);
      await tab('Home');
    }
    for (final MapEntry(:key, :value) in worst.entries) {
      // ignore: avoid_print
      print('SMOOTH $key: middle of the worst frames ${(value..sort())[value.length ~/ 2].inMicroseconds / 1000} ms');
    }
    binding.removeTimingsCallback(frames.addAll);
  });
}
