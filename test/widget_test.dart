import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saha_elektrik/core/ui/theme.dart';
import 'package:saha_elektrik/features/calc/data/pole_repository.dart';
import 'package:saha_elektrik/features/calc/data/poles.dart';
import 'package:saha_elektrik/core/ui/widgets.dart';
import 'package:saha_elektrik/features/calc/ui/calc_hub_page.dart';
import 'package:saha_elektrik/features/calc/ui/misc_pages.dart';
import 'package:saha_elektrik/features/calc/ui/pole_force_page.dart';
import 'package:saha_elektrik/features/calc/ui/power_pages.dart';
import 'package:saha_elektrik/features/calc/ui/voltage_pages.dart';
import 'package:saha_elektrik/features/map/map_page.dart';

void main() {
  setUp(() {
    var id = 1;
    PoleRepository.instance.poles.value = [for (final p in samplePoles()) p.copyWith(id: id++)];
  });

  Future<void> pump(WidgetTester t, Widget w) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: w),
      ),
    );
    await t.pumpAndSettle();
  }

  final pages = <String, Widget Function()>{
    'Direk tepe kuvveti': () => const PoleForcePage(),
    'Gerilim düşümü': () => const VoltageDropPage(),
    'Kesit seçimi': () => const CableSectionPage(),
    'Kısa devre': () => const ShortCircuitPage(),
    'Trafo yüklenmesi': () => const TrafoLoadPage(),
    'Kompanzasyon': () => const CompensationPage(),
    'Topraklama': () => const GroundingPage(),
    'Ohm ve güç': () => const OhmPowerPage(),
    'Sehim': () => const SagPage(),
  };

  pages.forEach((title, build) {
    testWidgets('hesap sayfası sonuç üretir: $title', (t) async {
      await pump(t, build());
      for (var i = 0; i < 20 && find.byIcon(Icons.bolt).evaluate().isEmpty; i++) {
        await t.drag(find.byType(Scrollable).first, const Offset(0, -300));
        await t.pumpAndSettle();
      }
      expect(find.byIcon(Icons.bolt), findsWidgets);
      expect(find.byType(ErrorBox), findsNothing, reason: 'varsayılan değerlerle hata olmamalı');
    });
  });

  testWidgets('iletken tablosu', (t) async {
    await pump(t, const ConductorTablePage());
    expect(find.textContaining('Raven'), findsWidgets);
  });

  testWidgets('hesap merkezi: sayfa açılır, kapanır, bellekte kalır', (t) async {
    await pump(t, const CalcHubPage());
    await t.tap(find.text('Kısa devre'));
    await t.pumpAndSettle();
    expect(find.text('Kısa devre akımı'), findsOneWidget);
    await t.tap(find.byIcon(Icons.arrow_back_rounded));
    await t.pumpAndSettle();
    expect(find.text('● açık'), findsOneWidget);
  });

  testWidgets('tepe kuvveti: uygun direk listelenir', (t) async {
    await pump(t, const PoleForcePage());
    await t.scrollUntilVisible(find.text('UYGUN EN KÜÇÜK DİREKLER'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.byIcon(Icons.check_circle_outline), findsWidgets);
  });

  testWidgets('harita sayfası', (t) async {
    await pump(t, const MapPage());
    expect(find.text('Nokta al'), findsOneWidget);
  });
}
