import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saha_elektrik/core/geo/tm_projection.dart';
import 'package:saha_elektrik/features/calc/engine/electrical.dart';
import 'package:saha_elektrik/features/calc/engine/pole_force.dart';

void main() {
  group('Tepe kuvveti', () {
    const raven = ConductorGroup(
      label: 'Raven',
      count: 3,
      diameterMm: 10.11,
      weightKgPerM: 0.2161,
      tensionDaN: 500,
      attachHeightM: 10,
    );

    test('rüzgar kuvveti Md.48 formülü', () {
      // c=1,2 p=44 d=0,01011 a=100 → 53,4 daN
      expect(conductorWindForce(diameterMm: 10.11, windSpanM: 100, heightM: 10), closeTo(53.38, 0.05));
      // a > 200 m: 80 + 0,6a
      expect(
        conductorWindForce(diameterMm: 21.79, windSpanM: 300, heightM: 10),
        closeTo(1.0 * 44 * 0.02179 * 260, 0.01),
      );
    });

    test('taşıyıcı: enine rüzgar belirleyici', () {
      final r = calculatePoleForce(
        const PoleForceInput(
          function: PoleFunction.tasiyici,
          groups: [raven],
          span1M: 100,
          span2M: 100,
          angleDeg: 0,
          poleHeightM: 10,
        ),
      );
      expect(r.governing.title, contains('dik rüzgar'));
      expect(r.requiredDaN, closeTo(3 * 53.38, 0.2));
    });

    test('köşe: 2T·sin(α/2) + W·cos(α/2)', () {
      final r = calculatePoleForce(
        const PoleForceInput(
          function: PoleFunction.kose,
          groups: [raven],
          span1M: 100,
          span2M: 100,
          angleDeg: 30,
          poleHeightM: 10,
        ),
      );
      final expected = 3 * (2 * 500 * math.sin(15 * math.pi / 180) + 53.38 * math.cos(15 * math.pi / 180));
      expect(r.requiredDaN, closeTo(expected, 0.5));
    });

    test('durdurucu: 3 iletkende %75', () {
      final r = calculatePoleForce(
        const PoleForceInput(
          function: PoleFunction.durdurucu,
          groups: [raven],
          span1M: 100,
          span2M: 100,
          angleDeg: 0,
          poleHeightM: 10,
        ),
      );
      expect(r.requiredDaN, closeTo(3 * 500 * 0.75, 0.1));
    });

    test('nihayet: tam çekme ve yükseklik indirgemesi', () {
      final r = calculatePoleForce(
        const PoleForceInput(
          function: PoleFunction.nihayet,
          groups: [
            ConductorGroup(
              label: 'x',
              count: 3,
              diameterMm: 10.11,
              weightKgPerM: 0.2,
              tensionDaN: 500,
              attachHeightM: 8,
            ),
          ],
          span1M: 100,
          span2M: 0,
          angleDeg: 0,
          poleHeightM: 10,
        ),
      );
      expect(r.requiredDaN, greaterThan(3 * 500 * 0.8));
      expect(r.requiredDaN, lessThan(3 * 500 * 0.8 * 1.01));
    });

    test('sehim', () {
      expect(sagM(weightDaNPerM: 0.2161, spanM: 100, tensionDaN: 500), closeTo(0.54, 0.01));
    });
  });

  group('Elektrik', () {
    test('Ohm', () {
      final r = solveOhm(u: 230, p: 2300);
      expect(r.i, closeTo(10, 1e-9));
      expect(r.r, closeTo(23, 1e-9));
    });

    test('3 faz akım', () {
      final r = powerFromP(pW: 10000, uV: 400, cosPhi: 0.8, phase: Phase.three);
      expect(r.i, closeTo(18.04, 0.01));
    });

    test('gerilim düşümü moment yöntemi', () {
      // 50 kW, 500 m, Raven r=0,5351 x=0,37, cos=1, 0,4 kV → %e = 25·0,5351/(10·0,16)
      final r = voltageDrop(
        loads: const [LoadPoint(powerKw: 50, distanceM: 500)],
        uV: 400,
        rOhmPerKm: 0.5351,
        xOhmPerKm: 0.37,
        cosPhi: 1,
        phase: Phase.three,
      );
      expect(r.percent, closeTo(25 * 0.5351 / 1.6, 0.001));
    });

    test('iç tesis formülü', () {
      expect(
        simpleVoltageDropPercent(pW: 10000, lengthM: 50, sectionMm2: 6, k: 56, uV: 400, phase: Phase.three),
        closeTo(100 * 50 * 10000 / (56 * 6 * 160000), 1e-9),
      );
    });

    test('kesit seçimi', () {
      final c = chooseCableSection(
        pW: 30000,
        uV: 400,
        cosPhi: 0.9,
        lengthM: 100,
        maxDropPercent: 3,
        copper: true,
        inGround: true,
        phase: Phase.three,
      );
      expect(c.selected, isNotNull);
      expect(c.ampacityAtSelected! >= c.currentA, isTrue);
      expect(c.dropPercentAtSelected! <= 3, isTrue);
    });

    test('kısa devre 400 kVA trafo', () {
      final r = shortCircuit(sKva: 400, ukPercent: 4, pkW: 4600, skMva: 500);
      // Sonsuz şebeke yaklaşımı ≈ 1,05·577/0,04 ≈ 15,2 kA; şebeke empedansıyla biraz düşük
      expect(r.ik3kA, inInclusiveRange(13.5, 15.2));
      expect(r.inTrafoA, closeTo(577.4, 0.5));
    });

    test('kompanzasyon', () {
      expect(compensationKvar(pKw: 100, cos1: 0.8, cos2: 1.0), closeTo(75, 1e-6));
      expect(capacitorAtVoltage(qnKvar: 25, unV: 440, uV: 400), closeTo(20.66, 0.01));
    });

    test('reaktif oranlar', () {
      final r = reactiveRatios(activeKwh: 1000, inductiveKvarh: 250, capacitiveKvarh: 10);
      expect(r.inductiveOk, isFalse);
      expect(r.capacitiveOk, isTrue);
    });

    test('trafo yüklenmesi', () {
      final r = trafoLoading(sKva: 400, phaseCurrentsA: const [400, 400, 400]);
      expect(r.loadKva, closeTo(276, 0.01));
      expect(r.imbalancePercent, 0);
    });

    test('topraklama', () {
      expect(earthResistance(type: Electrode.cubuk, rho: 100, dim: 2), 50);
      expect(rodResistanceDwight(rho: 100, lengthM: 2, diameterMm: 16), closeTo(47.01, 0.05));
      expect(maxEarthForRcd(iDeltaNmA: 30), closeTo(1666.7, 0.1));
    });
  });

  group('ITRF96 3° TM', () {
    test('ileri-geri dönüşüm tutarlı', () {
      const lat = 37.8746, lon = 32.4932; // Konya
      final tm = TmProjection.itrf96(33).forward(lat, lon);
      expect(tm.easting, closeTo(500000 - 44000, 2000));
      final back = TmProjection.itrf96(33).inverse(tm.easting, tm.northing);
      expect(back.lat, closeTo(lat, 1e-8));
      expect(back.lon, closeTo(lon, 1e-8));
    });

    test('merkez boylamda kuzey değeri meridyen yayına eşit', () {
      final tm = TmProjection.itrf96(33).forward(38, 33);
      expect(tm.easting, closeTo(500000, 1e-6));
      expect(tm.northing, closeTo(4207498.02, 0.01)); // GRS80 38° meridyen yayı (sayısal integral)
    });
  });
}
