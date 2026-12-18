import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import 'package:saha_elektrik/core/geo/crs.dart';
import 'package:saha_elektrik/core/ui/format.dart';
import 'package:saha_elektrik/features/map/compass.dart';
import 'package:saha_elektrik/features/map/location_service.dart';
import 'package:saha_elektrik/features/map/stakeout_page.dart';

Position pos(double lat, double lon, double acc) => Position(
  latitude: lat,
  longitude: lon,
  timestamp: DateTime(2026),
  accuracy: acc,
  altitude: 1000,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

void main() {
  test('fmtAcc cm/m', () {
    expect(fmtAcc(0.15), '15 cm');
    expect(fmtAcc(2.34), '2,3 m');
    expect(fmtDist(0.42), '42 cm');
    expect(fmtDist(12.345), '12,35 m');
  });

  test('hassasiyet bekledikçe iyileşir, alt sınırın altına inmez', () {
    final rnd = math.Random(1);
    final ps = [for (var i = 0; i < 240; i++) pos(37.87 + (rnd.nextDouble() - 0.5) * 2e-5, 32.49, 3)];
    final short = PrecisionStats.compute(ps.sublist(0, 10), const Duration(seconds: 5), const [])!;
    final long = PrecisionStats.compute(ps, const Duration(minutes: 2), const [])!;
    expect(long.estimate, lessThan(short.estimate));
    expect(long.estimate, greaterThanOrEqualTo(PrecisionStats.floor));
    expect(short.estimate, lessThanOrEqualTo(3));
    final veryLong = PrecisionStats.compute(ps, const Duration(hours: 2), const [])!;
    expect(veryLong.estimate, PrecisionStats.floor);
  });

  test('aplikasyon farkı TM üzerinden', () {
    final me = Crs.toTm(37.87, 32.49, zone: 33);
    final t = StakeoutTarget(name: 'T', y: me.easting + 3, x: me.northing + 4, zone: 33);
    final d = StakeoutDelta.between(t, 37.87, 32.49);
    expect(d.distance, closeTo(5, 1e-6));
    expect(d.bearing, closeTo(math.atan2(3, 4) * 180 / math.pi, 1e-6));
  });

  test('pusula: düz tutulan telefon', () {
    // Telefon masada (z yukarı), üst kenar kuzeye: manyetik alan +y yönünde.
    expect(Compass.azimuth([0, 0, 9.8], [0, 30, -40]), closeTo(0, 1e-6));
    // Üst kenar doğuya bakıyorsa kuzey telefonun solunda (-x).
    expect(Compass.azimuth([0, 0, 9.8], [-30, 0, -40]), closeTo(90, 1e-6));
  });

  testWidgets('aplikasyon ekranı ve hassas ölçüm paneli çizilir', (tester) async {
    final me = Crs.toTm(37.87, 32.49, zone: 33);
    LocationService.instance.position.value = pos(37.87, 32.49, 2);
    final t = StakeoutTarget(name: 'D7', y: me.easting + 3, x: me.northing + 4, zone: 33);
    await tester.pumpWidget(MaterialApp(home: StakeoutPage(target: t)));
    await tester.pump();
    expect(find.text('5,00 m'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Hassas kontrol ölçümü'), 200);
    await tester.tap(find.text('Hassas kontrol ölçümü'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Tahmini hassasiyet'), findsOneWidget);
    final bitir = find.ancestor(
      of: find.text('Ölçümü bitir'),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    );
    tester.widget<ButtonStyleButton>(bitir).onPressed!();
    await tester.pump();
    expect(find.text('Tahmini hassasiyet'), findsNothing);
    expect(find.text('Yeniden kontrol ölç'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
