import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'form_memory.dart';
import 'format.dart';
import 'theme.dart';

/// Türkçe büyük harf (i → İ, ı → I).
String trUpper(String s) => s.replaceAll('i', 'İ').replaceAll('ı', 'I').toUpperCase();

/// Hafif parlayan kenarlıklı kart.
class GlowCard extends StatelessWidget {
  const GlowCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.glow = false,
  });
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          colors: glow
              ? [AppColors.cyan.withValues(alpha: 0.55), AppColors.violet.withValues(alpha: 0.55)]
              : [const Color(0x26FFFFFF), const Color(0x0AFFFFFF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: glow
            ? [BoxShadow(color: AppColors.cyan.withValues(alpha: 0.12), blurRadius: 24, spreadRadius: -4)]
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(19),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
    child: Row(
      children: [
        Container(
          width: 4,
          height: 16,
          decoration: BoxDecoration(gradient: AppColors.accentGradient, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            trUpper(text),
            style: const TextStyle(
              fontSize: 12,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w700,
              color: AppColors.textDim,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Sayı giriş alanı. [memoryKey] verilirse değer bellekte tutulur.
class NumField extends StatefulWidget {
  const NumField({
    super.key,
    required this.label,
    required this.controller,
    this.suffix,
    this.memoryKey,
    this.onChanged,
    this.helper,
  });
  final String label;
  final TextEditingController controller;
  final String? suffix;
  final String? memoryKey;
  final ValueChanged<String>? onChanged;
  final String? helper;

  @override
  State<NumField> createState() => _NumFieldState();
}

class _NumFieldState extends State<NumField> {
  @override
  void initState() {
    super.initState();
    final k = widget.memoryKey;
    if (k != null) {
      final saved = FormMemory.get(k);
      if (saved != null) widget.controller.text = saved;
    }
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\-]'))],
      decoration: InputDecoration(
        labelText: widget.suffix == null ? widget.label : '${widget.label} (${widget.suffix})',
        helperText: widget.helper,
        helperMaxLines: 2,
      ),
      onChanged: (v) {
        if (widget.memoryKey != null) FormMemory.set(widget.memoryKey!, v);
        widget.onChanged?.call(v);
      },
    );
  }
}

/// İki alanı yan yana dizer.
class FieldRow extends StatelessWidget {
  const FieldRow(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(child: children[i]),
        ],
      ],
    ),
  );
}

class ResultLine {
  const ResultLine(this.label, this.value, {this.unit = '', this.highlight = false, this.color});
  final String label;
  final String value;
  final String unit;
  final bool highlight;
  final Color? color;
}

/// Sonuç paneli: büyük ana değer + satırlar + "projeye ekle" düğmesi.
class ResultPanel extends StatelessWidget {
  const ResultPanel({super.key, required this.title, required this.lines, this.notes = const [], this.saveText});
  final String title;
  final List<ResultLine> lines;
  final List<String> notes;

  /// Projeye kaydedilecek metin; verilmezse [asText] kullanılır.
  final String Function()? saveText;

  /// Uygulama açılışında atanır: sonucu bir işe not olarak kaydeder.
  static Future<void> Function(BuildContext context, String text)? saveHandler;

  String asText() {
    final b = StringBuffer('$title\n');
    for (final l in lines) {
      b.writeln('• ${l.label}: ${l.value}${l.unit.isEmpty ? '' : ' ${l.unit}'}');
    }
    for (final n in notes) {
      b.writeln('  ($n)');
    }
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final main = lines.where((l) => l.highlight).toList();
    final rest = lines.where((l) => !l.highlight).toList();
    return GlowCard(
      glow: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.bolt, color: AppColors.cyan, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.textDim, letterSpacing: 0.5),
                ),
              ),
              IconButton(
                tooltip: 'Kopyala',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy_rounded, size: 18),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: asText()));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sonuç kopyalandı')));
                },
              ),
              if (saveHandler != null)
                IconButton(
                  tooltip: 'Projeye not olarak ekle',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.note_add_outlined, size: 18),
                  onPressed: () => saveHandler!(context, (saveText ?? asText)()),
                ),
            ],
          ),
          for (final l in main) ...[
            const SizedBox(height: 6),
            Text(l.label, style: const TextStyle(color: AppColors.textDim, fontSize: 13)),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                ShaderMask(
                  shaderCallback: (r) => AppColors.accentGradient.createShader(r),
                  child: Text(
                    l.value,
                    style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: l.color ?? Colors.white),
                  ),
                ),
                const SizedBox(width: 6),
                Text(l.unit, style: const TextStyle(color: AppColors.textDim, fontSize: 16)),
              ],
            ),
          ],
          if (rest.isNotEmpty) const Divider(height: 22),
          for (final l in rest)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Text(l.label, style: const TextStyle(color: AppColors.textDim)),
                  ),
                  Text(
                    '${l.value}${l.unit.isEmpty ? '' : ' ${l.unit}'}',
                    style: TextStyle(fontWeight: FontWeight.w600, color: l.color ?? AppColors.text),
                  ),
                ],
              ),
            ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final n in notes)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('ⓘ ', style: TextStyle(color: AppColors.amber, fontSize: 12)),
                    Expanded(
                      child: Text(n, style: const TextStyle(color: AppColors.textDim, fontSize: 12)),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class ErrorBox extends StatelessWidget {
  const ErrorBox(this.message, {super.key});
  final String message;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.red.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: AppColors.red.withValues(alpha: 0.4)),
    ),
    child: Text(message, style: const TextStyle(color: AppColors.red)),
  );
}

/// Okunacak sayı; boşsa veya hatalıysa anlaşılır hata fırlatır.
double req(TextEditingController c, String name) {
  final v = parseNum(c.text);
  if (v == null) throw FormatException('"$name" değerini girin.');
  return v;
}

double? opt(TextEditingController c) => parseNum(c.text);
