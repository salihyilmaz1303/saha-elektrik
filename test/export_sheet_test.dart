import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saha_elektrik/core/ui/theme.dart';
import 'package:saha_elektrik/features/export/export_sheet.dart';
import 'package:saha_elektrik/features/map/point_models.dart';

void main() {
  testWidgets('kaydet penceresi telefonda taşmadan açılır', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showMapExportSheet(
                context,
                drawings: const [],
                parcels: const [],
                points: [GeoPoint(name: 'D1', lat: 37.846, lon: 32.438)],
                screen: LatLngBounds(const LatLng(37.84, 32.43), const LatLng(37.85, 32.44)),
                baseName: 'deneme',
              ),
              child: const Text('aç'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('aç'));
    await t.pumpAndSettle();
    expect(find.text('Haritayı kaydet'), findsOneWidget);
    expect(find.textContaining('DOM 33'), findsOneWidget);
    expect(find.text('İçerik: 1 nokta'), findsOneWidget);
    await t.tap(find.text('Noktalar'));
    await t.pumpAndSettle();
    expect(find.textContaining('kaydedilecek bir şey yok'), findsOneWidget);
  });
}
