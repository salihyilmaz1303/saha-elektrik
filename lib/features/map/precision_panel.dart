import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/ui/format.dart';
import '../../core/ui/theme.dart';
import 'location_service.dart';

Color precisionColor(double m) => m <= 0.3
    ? AppColors.lime
    : m <= 1
    ? AppColors.cyan
    : m <= 5
    ? AppColors.amber
    : AppColors.red;

/// Hassas ölçüm sürerken: tahmini hassasiyet, süre, örnekler, dağılım grafiği.
class PrecisionPanel extends StatelessWidget {
  const PrecisionPanel({super.key, required this.session, required this.onFinish});
  final PrecisionSession session;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PrecisionStats?>(
      valueListenable: session.stats,
      builder: (context, s, _) {
        if (s == null) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Text('GPS konumu bekleniyor…', textAlign: TextAlign.center),
          );
        }
        final c = precisionColor(s.estimate);
        final sec = s.elapsed.inSeconds;
        final time = '${(sec ~/ 60).toString().padLeft(2, '0')}:${(sec % 60).toString().padLeft(2, '0')}';
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF0A1120),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 120,
                    height: 120,
                    child: CustomPaint(painter: ScatterPainter(s.offsets, s.estimate, c)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Tahmini hassasiyet', style: TextStyle(fontSize: 11, color: AppColors.textDim)),
                        Text(
                          '±${fmtAcc(s.estimate)}',
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w900,
                            color: c,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 4),
                        _line('Süre', time),
                        _line('Örnek', '${s.samples}'),
                        _line('Anlık GPS', '±${fmtAcc(s.current)}'),
                        _line('Dağılım', fmtAcc(s.spread)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    s.settled ? Icons.check_circle_rounded : Icons.hourglass_top_rounded,
                    size: 16,
                    color: s.settled ? AppColors.lime : AppColors.textDim,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      s.settled
                          ? 'Konum oturdu (son 5 sn kayma ${fmtAcc(s.drift)}). Beklemek hâlâ iyileştirir.'
                          : 'Telefonu sabit tutun. Bekledikçe hassasiyet artar.',
                      style: TextStyle(fontSize: 11.5, color: s.settled ? AppColors.lime : AppColors.textDim),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                onPressed: onFinish,
                icon: const Icon(Icons.stop_circle_outlined),
                label: const Text('Ölçümü bitir'),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _line(String k, String v) => Padding(
    padding: const EdgeInsets.only(top: 1),
    child: Row(
      children: [
        SizedBox(
          width: 74,
          child: Text(k, style: const TextStyle(fontSize: 11.5, color: AppColors.textDim)),
        ),
        Text(v, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
      ],
    ),
  );
}

/// Örneklerin ortalamaya göre dağılımı; çember tahmini hassasiyet.
class ScatterPainter extends CustomPainter {
  ScatterPainter(this.offsets, this.estimate, this.color);
  final List<({double e, double n})> offsets;
  final double estimate;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 4;
    var maxD = estimate * 1.5;
    for (final o in offsets) {
      maxD = math.max(maxD, math.sqrt(o.e * o.e + o.n * o.n));
    }
    final k = r / maxD;
    final grid = Paint()
      ..color = AppColors.cyan.withValues(alpha: 0.15)
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(c, r, grid);
    canvas.drawLine(Offset(c.dx - r, c.dy), Offset(c.dx + r, c.dy), grid);
    canvas.drawLine(Offset(c.dx, c.dy - r), Offset(c.dx, c.dy + r), grid);
    final n = offsets.length;
    for (var i = 0; i < n; i++) {
      final o = offsets[i];
      final a = 0.25 + 0.75 * (i + 1) / n;
      canvas.drawCircle(c + Offset(o.e * k, -o.n * k), 2, Paint()..color = AppColors.text.withValues(alpha: a * 0.7));
    }
    canvas.drawCircle(
      c,
      estimate * k,
      Paint()
        ..color = color.withValues(alpha: 0.18)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      c,
      estimate * k,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    canvas.drawCircle(c, 3, Paint()..color = color);
    final tp = TextPainter(
      text: TextSpan(
        text: fmtAcc(maxD),
        style: const TextStyle(fontSize: 9, color: AppColors.textDim),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(c.dx + r - tp.width, c.dy + 2));
  }

  @override
  bool shouldRepaint(ScatterPainter old) => true;
}
