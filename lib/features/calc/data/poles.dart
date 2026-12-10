/// Direk kataloğu modeli ve ilk açılışta yüklenen ÖRNEK kayıtlar.
///
/// Örnek kayıtlardaki tepe kuvveti / yükseklik / rüzgar alanı değerleri
/// yalnızca başlangıç içindir. Uygulamadaki "Direk kataloğu" ekranından
/// kendi kullandığınız (TEDAŞ / üretici) değerlerle düzenleyin.
library;

enum PoleFamily { orme, parcaliKaynakli, kaynakli, musterekAg, og, beton, diger }

extension PoleFamilyLabel on PoleFamily {
  String get label => switch (this) {
    PoleFamily.orme => 'Örme (kafes) direk',
    PoleFamily.parcaliKaynakli => 'Parçalı kaynaklı direk',
    PoleFamily.kaynakli => 'Kaynaklı direk',
    PoleFamily.musterekAg => 'Müşterek AG direk',
    PoleFamily.og => 'OG direk',
    PoleFamily.beton => 'Beton direk',
    PoleFamily.diger => 'Diğer',
  };

  /// EKAT Yön. Çizelge-10 rüzgar şekil katsayısı (varsayılan).
  double get defaultDragCoeff => switch (this) {
    PoleFamily.beton => 0.7,
    _ => 2.8, // kare/dikdörtgen kesitli profil kafes
  };
}

class Pole {
  const Pole({
    this.id,
    required this.family,
    required this.name,
    required this.heightM,
    required this.nominalForceDaN,
    required this.windAreaM2,
    required this.dragCoeff,
    this.note = '',
    this.isSample = false,
  });

  final int? id;
  final PoleFamily family;
  final String name;

  /// Toprak üstü yükseklik (m).
  final double heightM;

  /// Anma tepe kuvveti (daN).
  final double nominalForceDaN;

  /// Rüzgar alan net yüzey (m²) — direğin kendi rüzgar yükü için.
  final double windAreaM2;
  final double dragCoeff;
  final String note;
  final bool isSample;

  Pole copyWith({int? id}) => Pole(
    id: id ?? this.id,
    family: family,
    name: name,
    heightM: heightM,
    nominalForceDaN: nominalForceDaN,
    windAreaM2: windAreaM2,
    dragCoeff: dragCoeff,
    note: note,
    isSample: isSample,
  );

  Map<String, Object?> toMap() => {
    if (id != null) 'id': id,
    'family': family.name,
    'name': name,
    'height_m': heightM,
    'nominal_force_dan': nominalForceDaN,
    'wind_area_m2': windAreaM2,
    'drag_coeff': dragCoeff,
    'note': note,
    'is_sample': isSample ? 1 : 0,
  };

  static Pole fromMap(Map<String, Object?> m) => Pole(
    id: m['id'] as int?,
    family: PoleFamily.values.firstWhere((f) => f.name == m['family'], orElse: () => PoleFamily.diger),
    name: m['name'] as String,
    heightM: (m['height_m'] as num).toDouble(),
    nominalForceDaN: (m['nominal_force_dan'] as num).toDouble(),
    windAreaM2: (m['wind_area_m2'] as num).toDouble(),
    dragCoeff: (m['drag_coeff'] as num).toDouble(),
    note: (m['note'] as String?) ?? '',
    isSample: (m['is_sample'] as int? ?? 0) == 1,
  );
}

List<Pole> samplePoles() {
  final out = <Pole>[];
  void add(PoleFamily f, double h, List<double> forces) {
    for (final F in forces) {
      out.add(
        Pole(
          family: f,
          name:
              '${f.label.split(' ').first} ${h.toStringAsFixed(1).replaceAll('.', ',')} m / ${F.toStringAsFixed(0)} daN',
          heightM: h,
          nominalForceDaN: F,
          windAreaM2: double.parse((h * 0.09).toStringAsFixed(2)),
          dragCoeff: f.defaultDragCoeff,
          note: 'Örnek kayıt – kataloğunuza göre düzenleyin',
          isSample: true,
        ),
      );
    }
  }

  add(PoleFamily.kaynakli, 9.3, [250, 400, 600, 800, 1000]);
  add(PoleFamily.parcaliKaynakli, 10.0, [400, 600, 800, 1200, 1600]);
  add(PoleFamily.orme, 12.0, [600, 1000, 1500, 2000, 3000]);
  add(PoleFamily.musterekAg, 12.0, [800, 1200, 1600, 2400]);
  add(PoleFamily.og, 14.0, [1000, 1500, 2000, 3000, 4500, 6000]);
  add(PoleFamily.beton, 9.3, [350, 600, 1000]);
  return out;
}
