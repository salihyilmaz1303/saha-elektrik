/// Direk tepe kuvveti hesabı.
///
/// Dayanak: Elektrik Kuvvetli Akım Tesisleri Yönetmeliği (EKAT)
///  - Md.48 / Çizelge-11: rüzgar basıncı (iletken 0–15 m: 44, 15–40 m: 53;
///    direk 0–15 m: 55, 15–40 m: 70 kg/m² ≈ daN/m²)
///  - Çizelge-10: şekil katsayısı c (iletken ≤12,5 mm 1,2; ≤15,8 mm 1,1; >15,8 mm 1,0)
///  - Md.48-b: W = c·p·d·a (a ≤ 200 m), W = c·p·d·(80 + 0,6·a) (a > 200 m)
///  - Md.49: yükleme durumları (taşıyıcıda %2 tek taraflı çekme, kopma 1/3;
///    durdurucuda Çizelge-12 azaltma katsayıları; nihayette tam çekme)
///  - Md.45 / Çizelge-9: buz yükü k·√d (kg/m)
/// Kuvvetler, bağlantı yüksekliği / direk yüksekliği oranı ile direk tepesine
/// indirgenir. kgf ≈ daN kabul edilmiştir.
library;

import 'dart:math' as math;

enum PoleFunction { tasiyici, kose, durdurucu, nihayet }

extension PoleFunctionLabel on PoleFunction {
  String get label => switch (this) {
    PoleFunction.tasiyici => 'Taşıyıcı (düz hat)',
    PoleFunction.kose => 'Köşe (taşıyıcı köşe)',
    PoleFunction.durdurucu => 'Durdurucu / köşe durdurucu',
    PoleFunction.nihayet => 'Nihayet (hat sonu)',
  };
}

class ConductorGroup {
  const ConductorGroup({
    required this.label,
    required this.count,
    required this.diameterMm,
    required this.weightKgPerM,
    required this.tensionDaN,
    required this.attachHeightM,
  });

  final String label;

  /// Bu gruptaki iletken (veya demet kablo) sayısı.
  final int count;
  final double diameterMm;
  final double weightKgPerM;

  /// İletken başına en büyük çekme kuvveti (daN).
  final double tensionDaN;

  /// Bağlantı noktasının toprak üstü yüksekliği (m).
  final double attachHeightM;
}

class PoleForceInput {
  const PoleForceInput({
    required this.function,
    required this.groups,
    required this.span1M,
    required this.span2M,
    required this.angleDeg,
    required this.poleHeightM,
    this.poleWindAreaM2 = 0,
    this.poleDragCoeff = 2.8,
    this.includePoleWind = false,
    this.iceZone = 1,
  });

  final PoleFunction function;
  final List<ConductorGroup> groups;
  final double span1M;
  final double span2M;

  /// Hat sapma açısı (derece). Düz hatta 0.
  final double angleDeg;
  final double poleHeightM;
  final double poleWindAreaM2;
  final double poleDragCoeff;
  final bool includePoleWind;

  /// Buz bölgesi 1..5.
  final int iceZone;
}

class LoadCase {
  const LoadCase(this.title, this.forceDaN, {this.abnormal = false, this.detail = ''});
  final String title;
  final double forceDaN;
  final bool abnormal;
  final String detail;
}

class PoleForceResult {
  const PoleForceResult({
    required this.cases,
    required this.governing,
    required this.verticalLoadDaN,
    required this.poleWindTopDaN,
    required this.notes,
  });

  final List<LoadCase> cases;

  /// Normal yükleme durumlarının en büyüğü (gerekli tepe kuvveti).
  final LoadCase governing;
  final double verticalLoadDaN;
  final double poleWindTopDaN;
  final List<String> notes;

  double get requiredDaN => governing.forceDaN;
}

/// Çizelge-11: iletkenlere etkiyen rüzgar basıncı (daN/m²).
double conductorWindPressure(double heightM) {
  if (heightM <= 15) return 44;
  if (heightM <= 40) return 53;
  if (heightM <= 100) return 68;
  return 86;
}

/// Çizelge-11: direk, travers, izolatöre etkiyen rüzgar basıncı (daN/m²).
double poleWindPressure(double heightM) {
  if (heightM <= 15) return 55;
  if (heightM <= 40) return 70;
  if (heightM <= 100) return 90;
  return 115;
}

/// Çizelge-10: iletken şekil katsayısı.
double conductorDragCoeff(double diameterMm) {
  if (diameterMm <= 12.5) return 1.2;
  if (diameterMm <= 15.8) return 1.1;
  return 1.0;
}

/// Md.48-b: bir iletkene gelen rüzgar kuvveti (daN).
double conductorWindForce({required double diameterMm, required double windSpanM, required double heightM}) {
  final c = conductorDragCoeff(diameterMm);
  final p = conductorWindPressure(heightM);
  final d = diameterMm / 1000;
  final a = windSpanM <= 200 ? windSpanM : 80 + 0.6 * windSpanM;
  return c * p * d * a;
}

/// Çizelge-12: durdurucu direkte tek taraflı çekme azaltma katsayısı.
double deadEndReduction(int conductorCount) {
  if (conductorCount <= 2) return 1.0;
  if (conductorCount == 3) return 0.75;
  if (conductorCount == 4) return 0.60;
  if (conductorCount == 5) return 0.50;
  return 0.40;
}

/// Çizelge-9: buz yükü katsayısı k.
double iceK(int zone) => switch (zone) {
  2 => 0.2,
  3 => 0.3,
  4 => 0.5,
  5 => 1.2,
  _ => 0.0,
};

PoleForceResult calculatePoleForce(PoleForceInput i) {
  if (i.groups.isEmpty) {
    throw ArgumentError('En az bir iletken grubu girilmelidir.');
  }
  if (i.poleHeightM <= 0) throw ArgumentError('Direk yüksekliği sıfırdan büyük olmalı.');

  final half = i.angleDeg * math.pi / 360; // α/2 (radyan)
  final sinH = math.sin(half);
  final cosH = math.cos(half);
  final windSpan = i.function == PoleFunction.nihayet ? i.span1M / 2 : (i.span1M + i.span2M) / 2;
  final weightSpan = i.function == PoleFunction.nihayet ? i.span1M / 2 : (i.span1M + i.span2M) / 2;

  double k(ConductorGroup g) => (g.attachHeightM / i.poleHeightM).clamp(0.0, 1.5);
  double w(ConductorGroup g) =>
      conductorWindForce(diameterMm: g.diameterMm, windSpanM: windSpan, heightM: g.attachHeightM);

  // Direğin kendi rüzgar yükü; alan merkezi ~ H/2 → tepeye indirgenmiş = F/2.
  final poleWindTop = i.includePoleWind
      ? i.poleDragCoeff * poleWindPressure(i.poleHeightM) * i.poleWindAreaM2 * 0.5
      : 0.0;

  double sumOver(double Function(ConductorGroup g) f) => i.groups.fold(0.0, (s, g) => s + f(g));

  final transverseWind = sumOver((g) => g.count * w(g) * k(g));
  final cases = <LoadCase>[];
  final notes = <String>[];

  switch (i.function) {
    case PoleFunction.tasiyici:
      final angleResultant = sumOver((g) => g.count * 2 * g.tensionDaN * sinH * k(g));
      cases.add(
        LoadCase('Hatta dik rüzgar', transverseWind * cosH + angleResultant + poleWindTop, detail: 'Σ n·c·p·d·a·(h/H)'),
      );
      cases.add(
        LoadCase(
          'Hat yönünde %2 tek taraflı çekme',
          sumOver((g) => g.count * 0.02 * g.tensionDaN * k(g)) + poleWindTop,
          detail: 'Σ n·0,02·T·(h/H)',
        ),
      );
      final maxBreak = i.groups.map((g) => g.tensionDaN / 3 * k(g)).reduce(math.max);
      cases.add(
        LoadCase(
          'İletken kopması (T/3, anormal)',
          maxBreak,
          abnormal: true,
          detail: 'Burulma momenti de kontrol edilmeli',
        ),
      );
      if (i.angleDeg > 0) {
        notes.add('Taşıyıcı direkte sapma açısı girildi; büyük açılarda köşe direk seçin.');
      }
    case PoleFunction.kose:
      cases.add(
        LoadCase(
          'Bileşke çekme + açıortay rüzgarı',
          sumOver((g) => g.count * k(g) * (2 * g.tensionDaN * sinH + w(g) * cosH)) + poleWindTop,
          detail: 'Σ n·(h/H)·(2T·sin(α/2) + W·cos(α/2))',
        ),
      );
      cases.add(
        LoadCase(
          '+5 °C, buzsuz bileşke çekme',
          sumOver((g) => g.count * k(g) * 2 * g.tensionDaN * sinH),
          detail: 'Σ n·(h/H)·2T·sin(α/2) (güvenli tarafta en büyük T)',
        ),
      );
      final maxBreak = i.groups.map((g) => g.tensionDaN / 3 * k(g)).reduce(math.max);
      cases.add(LoadCase('İletken kopması (T/3, anormal)', maxBreak, abnormal: true));
    case PoleFunction.durdurucu:
      cases.add(
        LoadCase(
          'Tek taraflı çekme (Çizelge-12 azaltmalı)',
          sumOver((g) => g.count * g.tensionDaN * deadEndReduction(g.count) * k(g)) + poleWindTop,
          detail: 'Σ n·T·r(n)·(h/H)',
        ),
      );
      cases.add(
        LoadCase(
          'Bileşke çekme + rüzgar',
          sumOver((g) => g.count * k(g) * (2 * g.tensionDaN * sinH + w(g) * cosH)) + poleWindTop,
          detail: 'Σ n·(h/H)·(2T·sin(α/2) + W·cos(α/2))',
        ),
      );
      final maxBreak = i.groups.map((g) => 0.75 * g.tensionDaN * k(g)).reduce(math.max);
      cases.add(LoadCase('İletken kopması (%75, anormal)', maxBreak, abnormal: true));
    case PoleFunction.nihayet:
      final pull = sumOver((g) => g.count * g.tensionDaN * k(g));
      final wind = transverseWind;
      cases.add(
        LoadCase(
          'Tek taraflı tam çekme + yarım açıklık rüzgarı',
          math.sqrt(pull * pull + wind * wind) + poleWindTop,
          detail: '√[(Σ n·T·h/H)² + (Σ n·W·h/H)²]',
        ),
      );
      cases.add(LoadCase('Tek taraflı tam çekme', pull, detail: 'Σ n·T·(h/H)'));
  }

  final normal = cases.where((c) => !c.abnormal).toList();
  final governing = normal.reduce((a, b) => a.forceDaN >= b.forceDaN ? a : b);

  final ice = iceK(i.iceZone);
  final vertical = sumOver((g) => g.count * (g.weightKgPerM + ice * math.sqrt(g.diameterMm)) * weightSpan);

  if (i.includePoleWind) {
    notes.add('Direğin kendi rüzgar yükü tepe kuvvetine eklendi (alan merkezi H/2).');
  } else {
    notes.add('Direğin kendi rüzgar yükü eklenmedi (katalog tepe kuvveti bunu karşılıyor kabul edildi).');
  }
  notes.add(
    'Çekme kuvvetleri iletken başına girilen en büyük çekme değeridir; '
    'yönetmelik üst sınırı kopma yükünün %45\'idir (Md.46).',
  );

  return PoleForceResult(
    cases: cases,
    governing: governing,
    verticalLoadDaN: vertical,
    poleWindTopDaN: poleWindTop,
    notes: notes,
  );
}

/// Basit sehim (parabol yaklaşımı): f = g·a² / (8·T)  [m]
/// g: birim ağırlık (daN/m), a: açıklık (m), T: yatay çekme (daN)
double sagM({required double weightDaNPerM, required double spanM, required double tensionDaN}) {
  if (tensionDaN <= 0) throw ArgumentError('Çekme kuvveti sıfırdan büyük olmalı.');
  return weightDaNPerM * spanM * spanM / (8 * tensionDaN);
}
