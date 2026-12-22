import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saha_elektrik/core/ui/theme.dart';
import 'package:saha_elektrik/features/route/route_service.dart';
import 'package:saha_elektrik/features/route/route_ui.dart';
import 'package:saha_elektrik/features/tkgm/tkgm_overlay.dart';
import 'package:saha_elektrik/features/tkgm/tkgm_parcels.dart';

const _from = LatLng(37.87, 32.49);
const _to = LatLng(37.88, 32.50);

String _ok({double distance = 2500}) => jsonEncode({
  'code': 'Ok',
  'routes': [
    {
      'distance': distance,
      'duration': 300,
      'geometry': {
        'type': 'LineString',
        'coordinates': [
          [32.49, 37.87],
          [32.50, 37.87],
          [32.50, 37.879],
        ],
      },
    },
  ],
});

void main() {
  test('istek adresi boylam,enlem sırasında', () {
    expect(
      RouteService.uri(_from, _to, TravelMode.car).path,
      '/routed-car/route/v1/driving/32.490000,37.870000;32.500000,37.880000',
    );
    expect(RouteService.uri(_from, _to, TravelMode.foot).path, startsWith('/routed-foot/route/v1/foot/'));
  });

  test('yanıt çözümü ve hatalar', () {
    final r = RouteService.parse(200, _ok());
    expect(r.distance, 2500);
    expect(r.points.first, _from);
    Matcher msg(String s) => throwsA(isA<RouteException>().having((e) => e.message, 'message', contains(s)));
    expect(() => RouteService.parse(400, '{"code":"NoRoute"}'), msg('yol bulunamadı'));
    expect(() => RouteService.parse(429, 'Too many'), msg('429'));
    expect(() => RouteService.parse(200, '{"code":"Ok","routes":[]}'), msg('alınamadı'));
  });

  test('kalan yol ve rotadan sapma', () {
    final r = RouteService.parse(200, _ok());
    final start = r.progress(_from);
    expect(start.remaining, closeTo(2500, 1));
    expect(start.offset, closeTo(0, 0.1));
    expect(r.progress(r.points.last).remaining, closeTo(0, 1));
    final mid = r.progress(const LatLng(37.871, 32.495));
    expect(mid.offset, closeTo(111, 1));
    expect(mid.remaining, inInclusiveRange(1800, 2000));
  });

  test('süre yazımı', () {
    expect(fmtDuration(10), '1 dk');
    expect(fmtDuration(300), '5 dk');
    expect(fmtDuration(3600), '1 sa');
    expect(fmtDuration(5400), '1 sa 30 dk');
  });

  test('navigasyon önce Google Haritalar', () {
    expect(navigationUris(_to, TravelMode.car).first.toString(), 'google.navigation:q=37.8800000,32.5000000&mode=d');
    expect(navigationUris(_to, TravelMode.foot).first.toString(), endsWith('mode=w'));
  });

  test('dokunmak internete çıkmaz; eski yanıt yeni hedefi ezmez', () async {
    final gate = Completer<http.Response>();
    var calls = 0;
    final c = RouteController(
      service: RouteService(
        client: MockClient((_) {
          calls++;
          return gate.future;
        }),
      ),
      here: () => _from,
    );
    c.select(_to, 'A');
    expect(calls, 0);
    final f = c.route();
    expect(c.target.value!.loading, isTrue);
    c.select(_from, 'B');
    gate.complete(http.Response(_ok(), 200));
    await f;
    expect(calls, 1);
    expect(c.target.value!.label, 'B');
    expect(c.target.value!.path, isNull);
  });

  test('GPS yoksa ve internet yoksa anlaşılır hata', () async {
    final noGps = RouteController(here: () => null)..select(_to, 'A');
    await noGps.route();
    expect(noGps.target.value!.error, contains('GPS'));
    final offline = RouteController(
      service: RouteService(client: MockClient((_) async => throw http.ClientException('yok'))),
      here: () => _from,
    )..select(_to, 'A');
    await offline.route();
    expect(offline.target.value!.error, contains('internet'));
  });

  Future<void> pump(WidgetTester t, Widget w) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3; // 360 dp: en dar durum
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: w),
      ),
    );
  }

  testWidgets('hedef kartı: rota, süre, kapatma', (t) async {
    final c = RouteController(
      service: RouteService(client: MockClient((_) async => http.Response(_ok(distance: 125400), 200))),
      here: () => _from,
    )..select(_to, 'Y 455.410,67  X 4.193.700,28');
    await pump(
      t,
      Align(
        alignment: Alignment.bottomLeft,
        child: SizedBox(width: 276, child: RouteCard(controller: c)),
      ),
    );
    await t.tap(find.text('Yol tarifi'));
    await t.pumpAndSettle();
    expect(find.text('125,4 km · 5 dk'), findsOneWidget);
    expect(find.textContaining('Yol bitince hedefe 111 m'), findsOneWidget);
    expect(find.text('Navigasyon'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.byTooltip('Kapat'));
    await t.pumpAndSettle();
    expect(find.text('Navigasyon'), findsNothing);
  });

  testWidgets('parsel penceresinde yol tarifi düğmeleri', (t) async {
    final pc = TkgmParcel.fromFeature({
      'type': 'Feature',
      'geometry': {
        'type': 'Polygon',
        'coordinates': [
          [
            [32.49, 37.87],
            [32.50, 37.87],
            [32.50, 37.88],
            [32.49, 37.87],
          ],
        ],
      },
      'properties': {'adaNo': '101', 'parselNo': '5'},
    })!;
    await pump(
      t,
      Builder(
        builder: (ctx) => TextButton(
          onPressed: () => showTkgmParcelSheet(ctx, pc, at: _to),
          child: const Text('aç'),
        ),
      ),
    );
    await t.tap(find.text('aç'));
    await t.pumpAndSettle();
    await t.tap(find.text('Yol tarifi'));
    await t.pumpAndSettle();
    // Pencere kapanır, dokunulan yer hedef olur.
    expect(find.text('Navigasyon'), findsNothing);
    expect(RouteController.instance.target.value!.point, _to);
    expect(RouteController.instance.target.value!.label, contains('101/5'));
    RouteController.instance.clear();
  });
}
