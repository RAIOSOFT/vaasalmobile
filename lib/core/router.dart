import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/auth/auth_repository.dart';
import '../features/auth/onboarding_screens.dart';
import '../features/auth/sign_in_screen.dart';
import '../features/chats/chats_screen.dart';
import '../features/chats/chat_list.dart';
import '../features/consultants/ui/consultant_screen.dart';
import '../features/consultants/ui/project_screen.dart';
import '../features/explore/explore_screen.dart';
import '../features/home/home_screen.dart';
import '../features/home_owner/data/property.dart';
import '../features/home_owner/ui/job_chat_screen.dart';
import '../features/home_owner/ui/properties_screen.dart';
import '../features/home_owner/ui/property_screen.dart';
import '../features/home_owner/ui/rent_view.dart';
import '../features/marketplace/data/market.dart';
import '../features/marketplace/ui/product_screen.dart';
import '../features/marketplace/ui/shop_chat_screen.dart';
import '../features/marketplace/ui/shop_screen.dart';
import '../features/notifications/notifications_screen.dart';
import '../features/plan_ai/ui/floor_plan_screen.dart';
import '../features/plan_ai/ui/library_screens.dart';
import '../features/plan_ai/ui/plan_ai_screen.dart';
import '../features/plan_ai/ui/plan_chat_screen.dart';
import '../features/plan_ai/ui/room_design_screen.dart';
import '../features/posts/post_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/wallet/wallet_screen.dart';
import 'motion.dart';
import 'theme.dart';

const _gates = {
  Session.loading: '/loading',
  Session.signedOut: '/sign-in',
  Session.needsUsername: '/username',
  Session.needsAgreement: '/agreement',
  Session.admin: '/admin',
};

/// Sends people to the step they are at. Returns null when they may stay.
String? redirectFor(Session session, String location) {
  final gate = _gates[session];
  if (gate != null) return location == gate ? null : gate;
  return _gates.containsValue(location) || location == '/' ? '/home' : null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final session = ValueNotifier(ref.read(sessionProvider));
  ref
    ..listen(sessionProvider, (_, next) => session.value = next)
    ..onDispose(session.dispose);

  final router = GoRouter(
    initialLocation: '/loading',
    refreshListenable: session,
    redirect: (_, state) => redirectFor(session.value, state.matchedLocation),
    routes: [
      GoRoute(path: '/', redirect: (_, _) => '/home'),
      GoRoute(path: '/loading', builder: (_, _) => const AccountLoadingScreen()),
      GoRoute(path: '/sign-in', builder: (_, _) => const SignInScreen()),
      GoRoute(path: '/username', builder: (_, _) => const UsernameScreen()),
      GoRoute(path: '/agreement', builder: (_, _) => const AgreementScreen()),
      GoRoute(path: '/admin', builder: (_, _) => const AdminScreen()),
      GoRoute(path: '/notifications', builder: (_, _) => const NotificationsScreen()),
      GoRoute(
        path: '/property/:id',
        builder: (_, state) => PropertyScreen(
            id: state.pathParameters['id']!, unitId: state.uri.queryParameters['unit'], tab: state.uri.queryParameters['tab']),
      ),
      GoRoute(path: '/rent', builder: (_, _) => const RentScreen()),
      GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen()),
      GoRoute(path: '/chat/:id', builder: (_, state) => ChatScreen(id: state.pathParameters['id']!)),
      GoRoute(path: '/shop-chat/:id', builder: (_, state) => ShopChatScreen(id: state.pathParameters['id']!)),
      GoRoute(path: '/product/:id', builder: (_, state) => ProductScreen(id: state.pathParameters['id']!, known: switch (state.extra) { final KnownProduct k => k, _ => null })),
      GoRoute(path: '/shop/:id', builder: (_, state) => ShopScreen(id: state.pathParameters['id']!, known: switch (state.extra) { final Shop s => s, _ => null })),
      GoRoute(path: '/plan-chat/:id', builder: (_, state) => PlanChatScreen(id: state.pathParameters['id']!)),
      GoRoute(
        path: '/consultant/:id',
        builder: (_, state) => ConsultantScreen(id: state.pathParameters['id']!),
        routes: [
          GoRoute(
              path: 'project/:projectId',
              builder: (_, state) =>
                  ProjectScreen(consultantId: state.pathParameters['id']!, id: state.pathParameters['projectId']!)),
          GoRoute(
              path: 'post/:postId',
              builder: (_, state) =>
                  PostScreen(consultantId: state.pathParameters['id']!, id: state.pathParameters['postId']!)),
        ],
      ),
      GoRoute(path: '/wallet', builder: (_, _) => const WalletScreen()),
      GoRoute(
          path: '/floor-plan',
          builder: (_, _) => const FloorPlanScreen(),
          routes: [GoRoute(path: 'change', builder: (_, _) => const ChangePlanScreen())]),
      GoRoute(path: '/room-design', builder: (_, _) => const RoomDesignScreen()),
      GoRoute(path: '/plan-history', builder: (_, _) => const PlanHistoryScreen()),
      GoRoute(
          path: '/saved-plans',
          builder: (_, _) => const SavedPlansScreen(),
          routes: [GoRoute(path: ':id', builder: (_, state) => SavedPlanScreen(id: state.pathParameters['id']!))]),
      GoRoute(path: '/job/:id', builder: (_, state) => JobChatScreen(id: state.pathParameters['id']!)),
      StatefulShellRoute(
        builder: (_, _, shell) => _Shell(shell),
        navigatorContainerBuilder: (_, shell, children) => _Tabs(shell.currentIndex, children),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/home', builder: (_, _) => const HomeScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/properties', builder: (_, _) => const PropertiesScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/plan-ai', builder: (_, _) => const PlanAiScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/explore', builder: (_, _) => const ExploreScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/chats', builder: (_, _) => const ChatsScreen())]),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

/// Opens a property, on one unit and section when given.
String propertyPath(String id, {String? unitId, PropertyModule? tab}) =>
    Uri(path: '/property/$id', queryParameters: {'unit': ?unitId, 'tab': ?tab?.name}.nullIfEmpty).toString();

extension on Map<String, String> {
  Map<String, String>? get nullIfEmpty => isEmpty ? null : this;
}

/// Every tab stays alive; the one on show fades in. Pictures only fly to a new page from that one.
class _Tabs extends StatelessWidget {
  const _Tabs(this.current, this.children);
  final int current;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => FadeThrough(
        index: current,
        child: Stack(fit: StackFit.expand, children: [
          for (final (i, child) in children.indexed)
            Offstage(
                offstage: i != current,
                child: TickerMode(enabled: i == current, child: HeroMode(enabled: i == current, child: child))),
        ]),
      );
}

class _Shell extends ConsumerWidget {
  const _Shell(this.shell);
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadChatsProvider);
    Widget chats(IconData icon) => Badge(
        isLabelVisible: unread > 0, label: Text('$unread', semanticsLabel: '$unread unread'), child: Icon(icon));
    NavigationDestination tab(String label, Widget icon, Widget selected) =>
        NavigationDestination(icon: icon, selectedIcon: _Pop(child: selected), label: label);
    return Scaffold(
      body: shell,
      bottomNavigationBar: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(border: Border(top: BorderSide(color: context.colors.outlineVariant, width: .7))),
        child: NavigationBar(
          selectedIndex: shell.currentIndex,
          onDestinationSelected: (i) {
            HapticFeedback.selectionClick();
            shell.goBranch(i, initialLocation: i == shell.currentIndex);
          },
          destinations: [
            tab('Home', const Icon(Icons.home_outlined), const Icon(Icons.home_rounded)),
            tab('Properties', const Icon(Icons.apartment_outlined), const Icon(Icons.apartment)),
            tab('Plan AI', const Icon(Icons.auto_awesome_outlined), const Icon(Icons.auto_awesome)),
            tab('Explore', const Icon(Icons.search), const Icon(Icons.saved_search)),
            tab('Chats', chats(Icons.chat_bubble_outline), chats(Icons.chat_bubble)),
          ],
        ),
      ),
    );
  }
}

/// A small spring when a tab is chosen.
class _Pop extends StatelessWidget {
  const _Pop({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
      tween: Tween(begin: Motion.off(context) ? 1 : .7, end: 1),
      duration: Motion.normal,
      curve: Curves.easeOutBack,
      builder: (_, size, child) => Transform.scale(scale: size, child: child),
      child: child);
}
