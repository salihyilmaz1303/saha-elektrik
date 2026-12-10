import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/ui/app_nav.dart';
import 'core/ui/theme.dart';
import 'core/update/update_ui.dart';
import 'features/calc/ui/calc_hub_page.dart';
import 'features/map/map_page.dart';
import 'features/projects/projects_page.dart';

class SahaApp extends StatelessWidget {
  const SahaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Saha Elektrik',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      darkTheme: buildTheme(),
      themeMode: ThemeMode.dark,
      locale: const Locale('tr', 'TR'),
      supportedLocales: const [Locale('tr', 'TR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const HomeShell(),
    );
  }
}

/// Ana iskelet. Sekmeler IndexedStack ile hep bellekte durur; sekme
/// değiştirmek yeniden yükleme yapmaz, anında açılır.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int get _index => AppNav.tab.value;

  @override
  void initState() {
    super.initState();
    AppNav.tab.addListener(_onTab);
    // Açılışı yavaşlatmadan, birkaç saniye sonra sessizce güncelleme denetle.
    Future<void>.delayed(const Duration(seconds: 3), () {
      if (mounted) checkForUpdateOnStart(context);
    });
  }

  @override
  void dispose() {
    AppNav.tab.removeListener(_onTab);
    super.dispose();
  }

  void _onTab() => setState(() {});

  // Her sekmenin kendi Navigator'ı var: iş detayına girip sekme değiştirseniz
  // de döndüğünüzde kaldığınız yerde olursunuz.
  final _navKeys = List.generate(3, (_) => GlobalKey<NavigatorState>());

  static const _roots = <Widget>[ProjectsPage(), CalcHubPage(), MapPage()];

  Widget _tab(int i) => Navigator(
    key: _navKeys[i],
    onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => _roots[i]),
  );

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarContrastEnforced: false,
      ),
      child: NavigatorPopHandler(
        onPopWithResult: (_) => _navKeys[_index].currentState?.maybePop(),
        child: Scaffold(
          // Gövde alt çubuğun arkasına uzanmaz: sayfa düğmeleri, FAB'lar ve
          // alttan açılan pencereler çubuğun üstünde kalır.
          extendBody: false,
          body: IndexedStack(
            index: _index,
            children: [for (var i = 0; i < 3; i++) TickerMode(enabled: i == _index, child: _tab(i))],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _index,
            animationDuration: const Duration(milliseconds: 250),
            onDestinationSelected: (i) {
              HapticFeedback.selectionClick();
              if (i == _index) {
                _navKeys[i].currentState?.popUntil((r) => r.isFirst);
              } else {
                AppNav.tab.value = i;
              }
            },
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.folder_outlined),
                selectedIcon: Icon(Icons.folder_rounded),
                label: 'Projeler',
              ),
              NavigationDestination(
                icon: Icon(Icons.calculate_outlined),
                selectedIcon: Icon(Icons.calculate_rounded),
                label: 'Hesaplamalar',
              ),
              NavigationDestination(
                icon: Icon(Icons.map_outlined),
                selectedIcon: Icon(Icons.map_rounded),
                label: 'Harita',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
