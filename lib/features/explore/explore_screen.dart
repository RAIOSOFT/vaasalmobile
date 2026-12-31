import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../consultants/ui/consultants_tab.dart';
import '../marketplace/ui/market_tab.dart';

/// Which part of Explore is showing. Other screens set it before opening Explore.
class ExploreTab extends Notifier<int> {
  static const consultants = 0, marketplace = 1;
  @override
  int build() => consultants;
  void show(int tab) => state = tab;
}

final exploreTabProvider = NotifierProvider<ExploreTab, int>(ExploreTab.new);

/// People and products outside one's own property. Events join them here.
class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});
  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this, initialIndex: ref.read(exploreTabProvider));

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) ref.read(exploreTabProvider.notifier).show(_tabs.index);
    });
    ref.listenManual(exploreTabProvider, (_, tab) {
      if (tab != _tabs.index) _tabs.animateTo(tab);
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Explore'),
          bottom: TabBar(controller: _tabs, tabs: const [Tab(text: 'Consultants'), Tab(text: 'Marketplace')]),
        ),
        body: TabBarView(controller: _tabs, children: const [ConsultantsTab(), MarketTab()]),
      );
}
