import 'package:intl/intl.dart';

/// Sayıyı Türkçe ondalık virgülle yazar.
String fmt(num? v, [int digits = 2]) {
  if (v == null || v.isNaN || v.isInfinite) return '—';
  final s = v.toStringAsFixed(digits);
  final parts = s.split('.');
  final neg = parts[0].startsWith('-');
  final intPart = neg ? parts[0].substring(1) : parts[0];
  final buf = StringBuffer();
  for (var i = 0; i < intPart.length; i++) {
    if (i > 0 && (intPart.length - i) % 3 == 0) buf.write('.');
    buf.write(intPart[i]);
  }
  final out = parts.length > 1 ? '$buf,${parts[1]}' : buf.toString();
  return neg ? '-$out' : out;
}

/// Virgüllü veya noktalı girdiyi sayıya çevirir.
double? parseNum(String? s) {
  if (s == null) return null;
  final t = s.trim().replaceAll(' ', '');
  if (t.isEmpty) return null;
  // "1.234,5" → 1234.5 ; "12,5" → 12.5 ; "12.5" → 12.5
  String norm;
  if (t.contains(',') && t.contains('.')) {
    norm = t.replaceAll('.', '').replaceAll(',', '.');
  } else {
    norm = t.replaceAll(',', '.');
  }
  return double.tryParse(norm);
}

final _date = DateFormat('dd.MM.yyyy');
final _dateTime = DateFormat('dd.MM.yyyy HH:mm');
String fmtDate(DateTime? d) => d == null ? '—' : _date.format(d);
String fmtDateTime(DateTime? d) => d == null ? '—' : _dateTime.format(d);

/// Doğruluk/hassasiyet: 1 m altı santimetre, üstü metre.
String fmtAcc(num? m) {
  if (m == null || m.isNaN || m.isInfinite) return '—';
  if (m < 1) return '${(m * 100).round()} cm';
  return '${fmt(m, m < 10 ? 1 : 0)} m';
}

/// Mesafe: 1 m altı cm, 1 km altı m (2 hane), üstü km.
String fmtDist(num? m) {
  if (m == null || m.isNaN || m.isInfinite) return '—';
  if (m < 1) return '${(m * 100).round()} cm';
  if (m < 1000) return '${fmt(m, 2)} m';
  return '${fmt(m / 1000, 2)} km';
}
