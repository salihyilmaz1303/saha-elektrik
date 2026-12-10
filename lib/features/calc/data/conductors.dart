/// İletken kataloğu.
///
/// ACSR değerleri ASTM B232 tablolarından alınmıştır (TEDAŞ şartnamelerinde
/// kullanılan kod isimleri). ABC/AER (kapalı, demet) kablo değerleri tipik
/// üretici kataloglarından YAKLAŞIK değerlerdir; [approximate] = true olanlar
/// hesaplamada kullanılmadan önce kendi kataloğunuzla kontrol edilmelidir.
/// Tüm değerler hesap ekranlarında düzenlenebilir.
library;

enum ConductorKind { acsr, abcAg, abcOg }

extension ConductorKindLabel on ConductorKind {
  String get label => switch (this) {
    ConductorKind.acsr => 'Çıplak ACSR',
    ConductorKind.abcAg => 'AG kapalı (AER/ABC)',
    ConductorKind.abcOg => 'OG kapalı (ABC)',
  };
}

class Conductor {
  const Conductor({
    required this.code,
    required this.name,
    required this.kind,
    required this.diameterMm,
    required this.areaMm2,
    required this.weightKgPerM,
    required this.breakingLoadDaN,
    required this.r20OhmPerKm,
    required this.xOhmPerKm,
    required this.ampacityA,
    this.approximate = false,
  });

  final String code;
  final String name;
  final ConductorKind kind;

  /// Rüzgar hesabında kullanılan dış çap (demet kablolarda demet çapı).
  final double diameterMm;

  /// Faz iletkeni alüminyum kesiti (mm²).
  final double areaMm2;
  final double weightKgPerM;

  /// Anma kopma yükü (daN). Demet kablolarda taşıyıcı (neutral) iletkenin.
  final double breakingLoadDaN;
  final double r20OhmPerKm;
  final double xOhmPerKm;
  final double ampacityA;
  final bool approximate;

  /// EKAT Yön. Md.46: en büyük çekme gerilmesi kopma yükünün %45'ini geçemez.
  double get maxTensionDaN => breakingLoadDaN * 0.45;

  String get display => approximate ? '$name (≈)' : name;
}

const List<Conductor> conductors = [
  // --- Çıplak ACSR (ASTM B232) ---
  Conductor(
    code: 'swan',
    name: 'Swan 4 AWG',
    kind: ConductorKind.acsr,
    diameterMm: 6.36,
    areaMm2: 21.15,
    weightKgPerM: 0.0854,
    breakingLoadDaN: 827,
    r20OhmPerKm: 1.3535,
    xOhmPerKm: 0.40,
    ampacityA: 140,
  ),
  Conductor(
    code: 'swallow',
    name: 'Swallow 3 AWG',
    kind: ConductorKind.acsr,
    diameterMm: 7.14,
    areaMm2: 26.67,
    weightKgPerM: 0.1076,
    breakingLoadDaN: 1050,
    r20OhmPerKm: 1.0742,
    xOhmPerKm: 0.39,
    ampacityA: 160,
  ),
  Conductor(
    code: 'sparrow',
    name: 'Sparrow 2 AWG',
    kind: ConductorKind.acsr,
    diameterMm: 8.03,
    areaMm2: 33.62,
    weightKgPerM: 0.1359,
    breakingLoadDaN: 1268,
    r20OhmPerKm: 0.8507,
    xOhmPerKm: 0.38,
    ampacityA: 184,
  ),
  Conductor(
    code: 'raven',
    name: 'Raven 1/0 AWG',
    kind: ConductorKind.acsr,
    diameterMm: 10.11,
    areaMm2: 53.49,
    weightKgPerM: 0.2161,
    breakingLoadDaN: 1948,
    r20OhmPerKm: 0.5351,
    xOhmPerKm: 0.37,
    ampacityA: 242,
  ),
  Conductor(
    code: 'quail',
    name: 'Quail 2/0 AWG',
    kind: ConductorKind.acsr,
    diameterMm: 11.35,
    areaMm2: 67.43,
    weightKgPerM: 0.2727,
    breakingLoadDaN: 2357,
    r20OhmPerKm: 0.4245,
    xOhmPerKm: 0.36,
    ampacityA: 276,
  ),
  Conductor(
    code: 'pigeon',
    name: 'Pigeon 3/0 AWG',
    kind: ConductorKind.acsr,
    diameterMm: 12.75,
    areaMm2: 85.01,
    weightKgPerM: 0.3432,
    breakingLoadDaN: 2945,
    r20OhmPerKm: 0.3367,
    xOhmPerKm: 0.35,
    ampacityA: 315,
  ),
  Conductor(
    code: 'penguin',
    name: 'Penguin 4/0 AWG',
    kind: ConductorKind.acsr,
    diameterMm: 14.30,
    areaMm2: 107.2,
    weightKgPerM: 0.4332,
    breakingLoadDaN: 3714,
    r20OhmPerKm: 0.2671,
    xOhmPerKm: 0.35,
    ampacityA: 357,
  ),
  Conductor(
    code: 'partridge',
    name: 'Partridge 266,8 MCM',
    kind: ConductorKind.acsr,
    diameterMm: 16.31,
    areaMm2: 135.2,
    weightKgPerM: 0.5436,
    breakingLoadDaN: 5027,
    r20OhmPerKm: 0.2137,
    xOhmPerKm: 0.34,
    ampacityA: 457,
  ),
  Conductor(
    code: 'hawk',
    name: 'Hawk 477 MCM',
    kind: ConductorKind.acsr,
    diameterMm: 21.79,
    areaMm2: 241.7,
    weightKgPerM: 0.9746,
    breakingLoadDaN: 8674,
    r20OhmPerKm: 0.1196,
    xOhmPerKm: 0.32,
    ampacityA: 659,
  ),
  Conductor(
    code: 'drake',
    name: 'Drake 795 MCM',
    kind: ConductorKind.acsr,
    diameterMm: 28.14,
    areaMm2: 402.8,
    weightKgPerM: 1.6266,
    breakingLoadDaN: 13878,
    r20OhmPerKm: 0.0718,
    xOhmPerKm: 0.31,
    ampacityA: 907,
  ),
  Conductor(
    code: 'cardinal',
    name: 'Cardinal 954 MCM',
    kind: ConductorKind.acsr,
    diameterMm: 30.38,
    areaMm2: 483.4,
    weightKgPerM: 1.8290,
    breakingLoadDaN: 15213,
    r20OhmPerKm: 0.0597,
    xOhmPerKm: 0.30,
    ampacityA: 996,
  ),

  // --- AG kapalı (AER / ABC demet) — YAKLAŞIK ---
  Conductor(
    code: 'aer_2x16',
    name: 'AER 2x16 mm²',
    kind: ConductorKind.abcAg,
    diameterMm: 15.0,
    areaMm2: 16,
    weightKgPerM: 0.14,
    breakingLoadDaN: 450,
    r20OhmPerKm: 1.91,
    xOhmPerKm: 0.10,
    ampacityA: 75,
    approximate: true,
  ),
  Conductor(
    code: 'aer_4x16',
    name: 'AER 4x16 mm²',
    kind: ConductorKind.abcAg,
    diameterMm: 18.5,
    areaMm2: 16,
    weightKgPerM: 0.28,
    breakingLoadDaN: 900,
    r20OhmPerKm: 1.91,
    xOhmPerKm: 0.10,
    ampacityA: 75,
    approximate: true,
  ),
  Conductor(
    code: 'aer_3x35',
    name: 'AER 3x35+54,6+16 mm²',
    kind: ConductorKind.abcAg,
    diameterMm: 30.0,
    areaMm2: 35,
    weightKgPerM: 0.66,
    breakingLoadDaN: 1660,
    r20OhmPerKm: 0.868,
    xOhmPerKm: 0.10,
    ampacityA: 125,
    approximate: true,
  ),
  Conductor(
    code: 'aer_3x50',
    name: 'AER 3x50+54,6+16 mm²',
    kind: ConductorKind.abcAg,
    diameterMm: 33.0,
    areaMm2: 50,
    weightKgPerM: 0.78,
    breakingLoadDaN: 1660,
    r20OhmPerKm: 0.641,
    xOhmPerKm: 0.10,
    ampacityA: 150,
    approximate: true,
  ),
  Conductor(
    code: 'aer_3x70',
    name: 'AER 3x70+54,6+16 mm²',
    kind: ConductorKind.abcAg,
    diameterMm: 36.0,
    areaMm2: 70,
    weightKgPerM: 0.98,
    breakingLoadDaN: 1660,
    r20OhmPerKm: 0.443,
    xOhmPerKm: 0.10,
    ampacityA: 190,
    approximate: true,
  ),
  Conductor(
    code: 'aer_3x95',
    name: 'AER 3x95+70+16 mm²',
    kind: ConductorKind.abcAg,
    diameterMm: 41.0,
    areaMm2: 95,
    weightKgPerM: 1.27,
    breakingLoadDaN: 2050,
    r20OhmPerKm: 0.320,
    xOhmPerKm: 0.10,
    ampacityA: 230,
    approximate: true,
  ),
  Conductor(
    code: 'aer_3x150',
    name: 'AER 3x150+70+16 mm²',
    kind: ConductorKind.abcAg,
    diameterMm: 48.0,
    areaMm2: 150,
    weightKgPerM: 1.85,
    breakingLoadDaN: 2050,
    r20OhmPerKm: 0.206,
    xOhmPerKm: 0.10,
    ampacityA: 305,
    approximate: true,
  ),

  // --- OG kapalı (ABC) — YAKLAŞIK ---
  Conductor(
    code: 'og_3x50',
    name: 'OG 3x(1x50/16)+50 mm²',
    kind: ConductorKind.abcOg,
    diameterMm: 62.0,
    areaMm2: 50,
    weightKgPerM: 2.40,
    breakingLoadDaN: 1500,
    r20OhmPerKm: 0.641,
    xOhmPerKm: 0.14,
    ampacityA: 160,
    approximate: true,
  ),
  Conductor(
    code: 'og_3x95',
    name: 'OG 3x(1x95/16)+120 mm²',
    kind: ConductorKind.abcOg,
    diameterMm: 72.0,
    areaMm2: 95,
    weightKgPerM: 3.60,
    breakingLoadDaN: 3500,
    r20OhmPerKm: 0.320,
    xOhmPerKm: 0.13,
    ampacityA: 240,
    approximate: true,
  ),
];

Conductor conductorByCode(String code) => conductors.firstWhere((c) => c.code == code, orElse: () => conductors.first);

/// Bakır/alüminyum kablolar için iletkenlik (m/Ω·mm²) — Türk iç tesis pratiği.
const double kCu = 56;
const double kAl = 35;

/// Standart kablo kesitleri (mm²).
const List<double> standardSections = [1.5, 2.5, 4, 6, 10, 16, 25, 35, 50, 70, 95, 120, 150, 185, 240];

/// NYY (0,6/1 kV, 3 yüklü damar) bakır akım taşıma kapasitesi, A (VDE 0298-4,
/// 30 °C hava / 20 °C toprak). Alüminyum için yaklaşık 0,78 katı alınır.
final Map<double, double> nyyGroundA = {
  1.5: 27,
  2.5: 36,
  4: 47,
  6: 59,
  10: 79,
  16: 102,
  25: 133,
  35: 159,
  50: 188,
  70: 232,
  95: 280,
  120: 318,
  150: 359,
  185: 406,
  240: 473,
};
final Map<double, double> nyyAirA = {
  1.5: 19.5,
  2.5: 25,
  4: 34,
  6: 43,
  10: 59,
  16: 79,
  25: 106,
  35: 129,
  50: 157,
  70: 199,
  95: 246,
  120: 285,
  150: 326,
  185: 374,
  240: 445,
};
