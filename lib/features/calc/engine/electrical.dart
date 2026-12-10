/// Genel elektrik hesapları. Tüm fonksiyonlar saf Dart'tır ve test edilir.
library;

import 'dart:math' as math;

import '../data/conductors.dart';

// ---------------------------------------------------------------------------
// Ohm kanunu ve güç
// ---------------------------------------------------------------------------

class OhmResult {
  const OhmResult(this.u, this.i, this.r, this.p);
  final double u, i, r, p;
}

/// U, I, R, P değerlerinden herhangi ikisi verildiğinde diğerlerini bulur.
OhmResult solveOhm({double? u, double? i, double? r, double? p}) {
  final given = [u, i, r, p].where((v) => v != null).length;
  if (given != 2) throw ArgumentError('Tam olarak iki değer girin.');
  if (u != null && i != null) return OhmResult(u, i, u / i, u * i);
  if (u != null && r != null) return OhmResult(u, u / r, r, u * u / r);
  if (u != null && p != null) return OhmResult(u, p / u, u * u / p, p);
  if (i != null && r != null) return OhmResult(i * r, i, r, i * i * r);
  if (i != null && p != null) return OhmResult(p / i, i, p / (i * i), p);
  // r & p
  final uu = math.sqrt(p! * r!);
  return OhmResult(uu, uu / r, r, p);
}

enum Phase { mono, three }

class PowerResult {
  const PowerResult({required this.p, required this.q, required this.s, required this.i});
  final double p, q, s, i; // W, VAr, VA, A
}

/// Aktif güç (W), gerilim (V, 3 fazda fazlar arası) ve cosφ'den akım ve güçler.
PowerResult powerFromP({required double pW, required double uV, required double cosPhi, required Phase phase}) {
  _checkCos(cosPhi);
  final s = pW / cosPhi;
  final q = s * math.sin(math.acos(cosPhi));
  final i = phase == Phase.three ? s / (math.sqrt(3) * uV) : s / uV;
  return PowerResult(p: pW, q: q, s: s, i: i);
}

/// Akımdan güçler.
PowerResult powerFromI({required double iA, required double uV, required double cosPhi, required Phase phase}) {
  _checkCos(cosPhi);
  final s = phase == Phase.three ? math.sqrt(3) * uV * iA : uV * iA;
  return PowerResult(p: s * cosPhi, q: s * math.sin(math.acos(cosPhi)), s: s, i: iA);
}

void _checkCos(double c) {
  if (c <= 0 || c > 1) throw ArgumentError('cosφ 0 ile 1 arasında olmalı.');
}

// ---------------------------------------------------------------------------
// Gerilim düşümü
// ---------------------------------------------------------------------------

class LoadPoint {
  const LoadPoint({required this.powerKw, required this.distanceM});
  final double powerKw;

  /// Kaynaktan (trafodan) uzaklık (m).
  final double distanceM;
}

class VoltageDropResult {
  const VoltageDropResult({
    required this.percent,
    required this.volts,
    required this.currentA,
    required this.lossKw,
    required this.momentKwM,
  });
  final double percent, volts, currentA, lossKw, momentKwM;
}

/// Empedans yöntemi: %e = Σ(P·L)·(r + x·tanφ) / (10·U²)
///  P kW, L km, r,x Ω/km, U kV (3 faz: fazlar arası).
/// Tek fazda gidiş-dönüş için 2 katı alınır ve U faz-nötr gerilimidir.
/// Kayıp: yaklaşık, tüm yükün hat sonunda olduğu varsayımıyla değil, moment
/// üzerinden (ΣP·L / ΣP) eşdeğer uzunluk ile hesaplanır.
VoltageDropResult voltageDrop({
  required List<LoadPoint> loads,
  required double uV,
  required double rOhmPerKm,
  required double xOhmPerKm,
  required double cosPhi,
  required Phase phase,
}) {
  _checkCos(cosPhi);
  if (loads.isEmpty) throw ArgumentError('En az bir yük girin.');
  final tanPhi = math.tan(math.acos(cosPhi));
  final moment = loads.fold(0.0, (s, l) => s + l.powerKw * l.distanceM); // kW·m
  final totalP = loads.fold(0.0, (s, l) => s + l.powerKw);
  final uKv = uV / 1000;
  final factor = phase == Phase.three ? 1.0 : 2.0;
  final percent = factor * (moment / 1000) * (rOhmPerKm + xOhmPerKm * tanPhi) / (10 * uKv * uKv);
  final current = phase == Phase.three ? totalP * 1000 / (math.sqrt(3) * uV * cosPhi) : totalP * 1000 / (uV * cosPhi);
  final leq = totalP > 0 ? moment / totalP : 0.0; // m
  final rLine = rOhmPerKm * leq / 1000;
  final lossW = phase == Phase.three ? 3 * current * current * rLine : 2 * current * current * rLine;
  return VoltageDropResult(
    percent: percent,
    volts: percent / 100 * uV,
    currentA: current,
    lossKw: lossW / 1000,
    momentKwM: moment,
  );
}

/// İç tesis pratiği formülü (yalnız omik): 3 faz %e = 100·L·P/(k·S·U²),
/// 1 faz %e = 200·L·P/(k·S·U²). P W, L m, S mm², U V.
double simpleVoltageDropPercent({
  required double pW,
  required double lengthM,
  required double sectionMm2,
  required double k,
  required double uV,
  required Phase phase,
}) {
  final f = phase == Phase.three ? 100 : 200;
  return f * lengthM * pW / (k * sectionMm2 * uV * uV);
}

// ---------------------------------------------------------------------------
// Kesit seçimi
// ---------------------------------------------------------------------------

class SectionChoice {
  const SectionChoice({
    required this.currentA,
    required this.byAmpacity,
    required this.byDrop,
    required this.selected,
    required this.dropPercentAtSelected,
    required this.ampacityAtSelected,
  });
  final double currentA;
  final double? byAmpacity;
  final double? byDrop;
  final double? selected;
  final double? dropPercentAtSelected;
  final double? ampacityAtSelected;
}

SectionChoice chooseCableSection({
  required double pW,
  required double uV,
  required double cosPhi,
  required double lengthM,
  required double maxDropPercent,
  required bool copper,
  required bool inGround,
  required Phase phase,
}) {
  final i = powerFromP(pW: pW, uV: uV, cosPhi: cosPhi, phase: phase).i;
  final table = inGround ? nyyGroundA : nyyAirA;
  final matFactor = copper ? 1.0 : 0.78;
  final k = copper ? kCu : kAl;

  double? byAmp;
  double? byDrop;
  for (final s in standardSections) {
    if (!copper && s < 16) continue; // Al kablolar pratikte 16 mm² ve üzeri
    final amp = table[s]! * matFactor;
    if (byAmp == null && amp >= i) byAmp = s;
    final drop = simpleVoltageDropPercent(pW: pW, lengthM: lengthM, sectionMm2: s, k: k, uV: uV, phase: phase);
    if (byDrop == null && drop <= maxDropPercent) byDrop = s;
  }
  double? selected;
  if (byAmp != null && byDrop != null) selected = math.max(byAmp, byDrop);
  return SectionChoice(
    currentA: i,
    byAmpacity: byAmp,
    byDrop: byDrop,
    selected: selected,
    dropPercentAtSelected: selected == null
        ? null
        : simpleVoltageDropPercent(pW: pW, lengthM: lengthM, sectionMm2: selected, k: k, uV: uV, phase: phase),
    ampacityAtSelected: selected == null ? null : table[selected]! * matFactor,
  );
}

// ---------------------------------------------------------------------------
// Kısa devre (IEC 60909 yaklaşımı, basitleştirilmiş)
// ---------------------------------------------------------------------------

class Complex {
  const Complex(this.re, this.im);
  final double re, im;
  Complex operator +(Complex o) => Complex(re + o.re, im + o.im);
  Complex scale(double k) => Complex(re * k, im * k);
  double get abs => math.sqrt(re * re + im * im);
}

class ShortCircuitResult {
  const ShortCircuitResult({
    required this.ik3kA,
    required this.ik1kA,
    required this.ipkA,
    required this.zNet,
    required this.zTrafo,
    required this.zLine,
    required this.inTrafoA,
  });
  final double ik3kA, ik1kA, ipkA, inTrafoA;
  final Complex zNet, zTrafo, zLine;
}

/// AG tarafında trafo + hat sonu kısa devre akımları.
///  sKva: trafo gücü, ukPercent: kısa devre gerilimi, pkW: bakır kayıpları (W),
///  skMva: OG şebeke kısa devre gücü, uV: AG fazlar arası gerilim,
///  lengthM, r/x: hat (faz) empedansı Ω/km. Nötr faz ile aynı kesitte kabul.
ShortCircuitResult shortCircuit({
  required double sKva,
  required double ukPercent,
  required double pkW,
  required double skMva,
  double uV = 400,
  double lengthM = 0,
  double rOhmPerKm = 0,
  double xOhmPerKm = 0,
}) {
  final u = uV;
  final sn = sKva * 1000;
  // Şebeke (OG) eşdeğeri AG tarafına indirgenmiş: Z_Q = c·U²/S_kQ, X/R ≈ 10
  final zq = 1.1 * u * u / (skMva * 1e6);
  final xq = 0.995 * zq;
  final zNet = Complex(0.1 * xq, xq);
  // Trafo
  final zt = ukPercent / 100 * u * u / sn;
  final rt = pkW * u * u / (sn * sn);
  final xt = math.sqrt(math.max(zt * zt - rt * rt, 0));
  final zTrafo = Complex(rt, xt);
  // Hat
  final zLine = Complex(rOhmPerKm * lengthM / 1000, xOhmPerKm * lengthM / 1000);

  final z3 = zNet + zTrafo + zLine;
  final ik3 = 1.05 * u / (math.sqrt(3) * z3.abs);
  // Tek faz: Dyn trafoda Z0T ≈ ZT; döngü ≈ 2·Z_Q + 3·Z_T + (Z_L,faz + Z_L,nötr)·...
  // Basit döngü yöntemi: Ik1 = c_min·U0 / |Z_Q + Z_T + 2·Z_L| (c_min = 0,95)
  final zLoop = zNet + zTrafo + zLine.scale(2);
  final ik1 = 0.95 * (u / math.sqrt(3)) / zLoop.abs;
  final rx = z3.im == 0 ? 0 : z3.re / z3.im;
  final kappa = 1.02 + 0.98 * math.exp(-3 * rx);
  final ip = kappa * math.sqrt(2) * ik3;
  return ShortCircuitResult(
    ik3kA: ik3 / 1000,
    ik1kA: ik1 / 1000,
    ipkA: ip / 1000,
    zNet: zNet,
    zTrafo: zTrafo,
    zLine: zLine,
    inTrafoA: sn / (math.sqrt(3) * u),
  );
}

// ---------------------------------------------------------------------------
// Trafo verileri ve yüklenme
// ---------------------------------------------------------------------------

class TrafoData {
  const TrafoData(this.kva, this.ukPercent, this.p0W, this.pkW);
  final double kva, ukPercent, p0W, pkW;
}

/// Dağıtım trafoları için tipik değerler (EN 50464-1 / TS EN 50588, yaklaşık).
const List<TrafoData> standardTrafos = [
  TrafoData(50, 4, 125, 1100),
  TrafoData(100, 4, 210, 1750),
  TrafoData(160, 4, 300, 2350),
  TrafoData(250, 4, 425, 3250),
  TrafoData(400, 4, 610, 4600),
  TrafoData(630, 4, 860, 6500),
  TrafoData(800, 6, 930, 8400),
  TrafoData(1000, 6, 1100, 10500),
  TrafoData(1250, 6, 1350, 13500),
  TrafoData(1600, 6, 1700, 17000),
  TrafoData(2000, 6, 2100, 21000),
  TrafoData(2500, 6, 2500, 26500),
];

class TrafoLoadResult {
  const TrafoLoadResult({
    required this.loadKva,
    required this.loadPercent,
    required this.ratedCurrentA,
    required this.imbalancePercent,
    required this.lossW,
    required this.efficiencyPercent,
  });
  final double loadKva, loadPercent, ratedCurrentA, imbalancePercent, lossW, efficiencyPercent;
}

/// Ölçülen faz akımlarından trafo yüklenmesi. U0 = faz-nötr gerilimi.
TrafoLoadResult trafoLoading({
  required double sKva,
  required List<double> phaseCurrentsA,
  double u0V = 230,
  double cosPhi = 0.9,
  double p0W = 0,
  double pkW = 0,
}) {
  if (phaseCurrentsA.length != 3) throw ArgumentError('Üç faz akımı girin.');
  final sLoad = phaseCurrentsA.fold(0.0, (s, i) => s + i) * u0V / 1000; // kVA
  final ratio = sLoad / sKva;
  final avg = phaseCurrentsA.reduce((a, b) => a + b) / 3;
  final maxDev = phaseCurrentsA.map((i) => (i - avg).abs()).reduce(math.max);
  final imbalance = avg == 0 ? 0.0 : maxDev / avg * 100;
  final loss = p0W + pkW * ratio * ratio;
  final pOut = sLoad * 1000 * cosPhi;
  final eff = pOut + loss == 0 ? 0.0 : pOut / (pOut + loss) * 100;
  return TrafoLoadResult(
    loadKva: sLoad,
    loadPercent: ratio * 100,
    ratedCurrentA: sKva * 1000 / (3 * u0V),
    imbalancePercent: imbalance,
    lossW: loss,
    efficiencyPercent: eff,
  );
}

// ---------------------------------------------------------------------------
// Kompanzasyon
// ---------------------------------------------------------------------------

/// Gerekli kondansatör gücü (kVAr): Qc = P·(tanφ1 − tanφ2)
double compensationKvar({required double pKw, required double cos1, required double cos2}) {
  _checkCos(cos1);
  _checkCos(cos2);
  return pKw * (math.tan(math.acos(cos1)) - math.tan(math.acos(cos2)));
}

/// Kondansatörün farklı gerilimdeki gücü: Q = Qn·(U/Un)²
double capacitorAtVoltage({required double qnKvar, required double unV, required double uV}) =>
    qnKvar * (uV / unV) * (uV / unV);

class ReactiveRatios {
  const ReactiveRatios({
    required this.inductivePercent,
    required this.capacitivePercent,
    required this.inductiveOk,
    required this.capacitiveOk,
    required this.cosPhi,
  });
  final double inductivePercent, capacitivePercent, cosPhi;
  final bool inductiveOk, capacitiveOk;
}

/// Sayaç endekslerinden reaktif oranlar. Sınırlar parametre olarak verilir
/// (güncel EPDK düzenlemesini kontrol edin; varsayılan %20 endüktif, %15 kapasitif).
ReactiveRatios reactiveRatios({
  required double activeKwh,
  required double inductiveKvarh,
  required double capacitiveKvarh,
  double inductiveLimit = 20,
  double capacitiveLimit = 15,
}) {
  if (activeKwh <= 0) throw ArgumentError('Aktif enerji sıfırdan büyük olmalı.');
  final ind = inductiveKvarh / activeKwh * 100;
  final cap = capacitiveKvarh / activeKwh * 100;
  final netQ = inductiveKvarh - capacitiveKvarh;
  final cos = activeKwh / math.sqrt(activeKwh * activeKwh + netQ * netQ);
  return ReactiveRatios(
    inductivePercent: ind,
    capacitivePercent: cap,
    inductiveOk: ind <= inductiveLimit,
    capacitiveOk: cap <= capacitiveLimit,
    cosPhi: cos,
  );
}

// ---------------------------------------------------------------------------
// Topraklama
// ---------------------------------------------------------------------------

enum Electrode { cubuk, serit, levha, halka, gozlu }

extension ElectrodeLabel on Electrode {
  String get label => switch (this) {
    Electrode.cubuk => 'Çubuk (kazık)',
    Electrode.serit => 'Şerit / örgülü iletken',
    Electrode.levha => 'Levha',
    Electrode.halka => 'Halka',
    Electrode.gozlu => 'Gözlü (ağ) topraklayıcı',
  };
  String get dimLabel => switch (this) {
    Electrode.cubuk => 'Çubuk boyu L (m)',
    Electrode.serit => 'Şerit uzunluğu L (m)',
    Electrode.levha => 'Levha kenarı a (m)',
    Electrode.halka => 'Halka çapı D (m)',
    Electrode.gozlu => 'Ağ alanı A (m²)',
  };
}

/// Toprak özgül direnci tipik değerleri (Ω·m) — Topraklama Yönetmeliği.
const Map<String, double> soilResistivity = {
  'Bataklık': 30,
  'Killi toprak, tarla': 100,
  'Nemli kum': 200,
  'Nemli çakıl': 500,
  'Kuru kum veya çakıl': 1000,
  'Taşlık arazi': 3000,
};

/// Yaklaşık yayılma direnci formülleri (Ω).
///  çubuk ρ/L, şerit 2ρ/L, levha ρ/(4,5·a), halka 2ρ/(3D), gözlü ρ/(2D), D = 1,13√A
double earthResistance({required Electrode type, required double rho, required double dim}) {
  if (dim <= 0) throw ArgumentError('Boyut sıfırdan büyük olmalı.');
  return switch (type) {
    Electrode.cubuk => rho / dim,
    Electrode.serit => 2 * rho / dim,
    Electrode.levha => rho / (4.5 * dim),
    Electrode.halka => 2 * rho / (3 * dim),
    Electrode.gozlu => rho / (2 * 1.13 * math.sqrt(dim)),
  };
}

/// Çubuk için Dwight formülü: R = ρ/(2πL)·(ln(8L/d) − 1)
double rodResistanceDwight({required double rho, required double lengthM, required double diameterMm}) {
  final d = diameterMm / 1000;
  return rho / (2 * math.pi * lengthM) * (math.log(8 * lengthM / d) - 1);
}

/// n adet paralel elektrot (aralık ≥ 2L): etkileşim için 1,15 katsayısı.
double parallelElectrodes(double single, int n) => n <= 1 ? single : single / n * 1.15;

/// TT sistemde kaçak akım rölesi ile izin verilen en büyük topraklama direnci.
double maxEarthForRcd({required double iDeltaNmA, double touchV = 50}) => touchV / (iDeltaNmA / 1000);
