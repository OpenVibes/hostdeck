// Hostdeck's look on iOS and Android: deep obsidian panels, crisp 1px borders,
// electric lime (#B8FF5C) and cyan (#5CE1FF) instrumentation, tabular numbers.

import 'dart:math' as math;
import 'package:flutter/material.dart';

class C {
  static const bg = Color(0xFF0A0B0F);
  static const bg2 = Color(0xFF0E1016);
  static const panel = Color(0xFF12141B);
  static const panel2 = Color(0xFF181B24);
  static const input = Color(0xFF0B0D12);
  static const line = Color(0x18FFFFFF);
  static const line2 = Color(0x2AFFFFFF);
  static const text = Color(0xFFEEF1F6);
  static const muted = Color(0xFF8B93A7);
  static const lime = Color(0xFFB8FF5C);
  static const cyan = Color(0xFF5CE1FF);
  static const red = Color(0xFFFF6B6B);
  static const amber = Color(0xFFFFBE5C);
}

ThemeData hostdeckTheme() {
  final base = ThemeData(brightness: Brightness.dark, useMaterial3: true);
  final text = base.textTheme.apply(bodyColor: C.text, displayColor: C.text);
  return base.copyWith(
    scaffoldBackgroundColor: C.bg,
    colorScheme: const ColorScheme.dark(
      primary: C.lime,
      onPrimary: Color(0xFF10140A),
      secondary: C.cyan,
      surface: C.panel,
      onSurface: C.text,
      error: C.red,
    ),
    textTheme: text,
    appBarTheme: const AppBarTheme(
      backgroundColor: C.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: C.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: C.line2),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: C.panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: C.input,
      hintStyle: const TextStyle(color: C.muted, fontSize: 14),
      labelStyle: const TextStyle(color: C.muted, fontSize: 13.5),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: C.line2),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: C.line2),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: C.cyan, width: 1.4),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: C.lime,
        foregroundColor: const Color(0xFF10140A),
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: C.text,
        backgroundColor: C.panel2,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        side: const BorderSide(color: C.line2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xFF1C202B),
      contentTextStyle: const TextStyle(color: C.text, fontSize: 13.5),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: C.line2),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? const Color(0xFF10140A) : Colors.white,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? C.lime : const Color(0xFF2A2F3B),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: C.lime,
      inactiveTrackColor: const Color(0x24FFFFFF),
      thumbColor: C.lime,
      overlayColor: C.lime.withValues(alpha: 0.14),
      trackHeight: 5,
    ),
  );
}

// ---------- formatting helpers ----------

String fmtPct(double? f) => f == null ? '…' : '${(f * 100).round()}%';
String fmtDeg(num? t) => t == null ? '…' : '${t.round()}°C';

String fmtBytes(num? b) {
  if (b == null) return '…';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var val = b.toDouble();
  var i = 0;
  while (val >= 1024 && i < units.length - 1) {
    val /= 1024;
    i++;
  }
  final digits = (val >= 100 || i < 2) ? 0 : 1;
  return '${val.toStringAsFixed(digits)} ${units[i]}';
}

String fmtSpeed(num? b) => '${fmtBytes(b ?? 0)}/s';

String fmtDur(num? sec) {
  if (sec == null) return '—';
  final s = math.max(0, sec.round());
  final d = s ~/ 86400;
  final h = (s % 86400) ~/ 3600;
  final m = (s % 3600) ~/ 60;
  if (d > 0) return '${d}d ${h}h';
  if (h > 0) return '${h}h ${m}m';
  if (m > 0) return '${m}m';
  return '${s}s';
}

String fmtWhen(num? ts) {
  if (ts == null || ts <= 0) return '—';
  final dt = DateTime.fromMillisecondsSinceEpoch((ts.toDouble() * 1000).round());
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '${months[dt.month - 1]} ${dt.day}, $hh:$mm';
}

const Map<String, String> browserNames = {
  'default': 'Default browser',
  'brave': 'Brave',
  'firefox': 'Firefox',
  'chrome': 'Chrome',
  'chromium': 'Chromium',
  'edge': 'Edge',
  'safari': 'Safari',
};

void showToast(BuildContext context, String text) {
  final m = ScaffoldMessenger.maybeOf(context);
  if (m == null) return;
  m.hideCurrentSnackBar();
  m.showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
}

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  bool danger = true,
}) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      content: Text(message, style: const TextStyle(color: C.muted, fontSize: 14, height: 1.4)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel', style: TextStyle(color: C.muted)),
        ),
        FilledButton(
          style: danger
              ? FilledButton.styleFrom(
                  backgroundColor: C.red.withValues(alpha: 0.18),
                  foregroundColor: C.red,
                  side: BorderSide(color: C.red.withValues(alpha: 0.45)),
                )
              : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return res == true;
}

// ---------- reusable widgets ----------

class StatusDot extends StatelessWidget {
  final bool? up; // true = green, false = red, null = neutral
  final double size;

  const StatusDot({super.key, required this.up, this.size = 9});

  @override
  Widget build(BuildContext context) {
    final color = up == true
        ? C.lime
        : up == false
            ? C.red
            : const Color(0xFF555B6A);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: up == true
            ? [BoxShadow(color: C.lime.withValues(alpha: 0.45), blurRadius: 7, spreadRadius: 1)]
            : null,
      ),
    );
  }
}

class DeckCard extends StatelessWidget {
  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets padding;

  const DeckCard({
    super.key,
    this.title,
    this.trailing,
    required this.child,
    this.padding = const EdgeInsets.all(15),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [C.panel2, C.panel],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.line),
      ),
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    title!.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                      color: C.muted,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 11),
          ],
          child,
        ],
      ),
    );
  }
}

class StatTile extends StatelessWidget {
  final String label;
  final String value;
  final String detail;
  final double? fraction;
  final bool highIsGood;

  const StatTile({
    super.key,
    required this.label,
    required this.value,
    required this.detail,
    this.fraction,
    this.highIsGood = false,
  });

  @override
  Widget build(BuildContext context) {
    final frac = fraction?.clamp(0.0, 1.0);
    final hot = frac != null && !highIsGood && frac > 0.85;
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [C.panel2, C.panel],
        ),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: C.line),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: C.muted, fontSize: 12)),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 6),
          if (frac != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 5,
                width: double.infinity,
                child: Stack(
                  children: [
                    Container(color: const Color(0x1EFFFFFF)),
                    FractionallySizedBox(
                      widthFactor: frac,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: hot ? const [C.amber, C.red] : const [C.cyan, C.lime],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
          ],
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: C.muted, fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}

class PillBadge extends StatelessWidget {
  final String text;
  final Color? color;

  const PillBadge(this.text, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    final c = color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c != null ? c.withValues(alpha: 0.16) : const Color(0x1AFFFFFF),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: c ?? C.text,
        ),
      ),
    );
  }
}

class KvRow extends StatelessWidget {
  final String label;
  final Widget value;

  const KvRow({super.key, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 116,
            child: Text(label, style: const TextStyle(color: C.muted, fontSize: 13)),
          ),
          const SizedBox(width: 8),
          Expanded(child: value),
        ],
      ),
    );
  }
}

// ---------- 24-hour line chart ----------

class ChartLine {
  final List<(double, double)> points; // (ts, value)
  final Color color;

  const ChartLine(this.points, this.color);
}

class ChartSpan {
  final double startTs;
  final double endTs;
  final Color color;

  const ChartSpan(this.startTs, this.endTs, this.color);
}

class HistoryChart extends StatelessWidget {
  final double t0;
  final double t1;
  final double lo;
  final double hi;
  final List<ChartLine> lines;
  final List<ChartSpan> spans;
  final double? thresholdY;
  final double height;

  const HistoryChart({
    super.key,
    required this.t0,
    required this.t1,
    required this.lo,
    required this.hi,
    required this.lines,
    this.spans = const [],
    this.thresholdY,
    this.height = 120,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _HistoryChartPainter(
          t0: t0,
          t1: math.max(t1, t0 + 60),
          lo: lo,
          hi: hi,
          lines: lines,
          spans: spans,
          thresholdY: thresholdY,
        ),
      ),
    );
  }
}

class _HistoryChartPainter extends CustomPainter {
  final double t0;
  final double t1;
  final double lo;
  final double hi;
  final List<ChartLine> lines;
  final List<ChartSpan> spans;
  final double? thresholdY;

  _HistoryChartPainter({
    required this.t0,
    required this.t1,
    required this.lo,
    required this.hi,
    required this.lines,
    required this.spans,
    this.thresholdY,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final dt = (t1 - t0) <= 0 ? 1.0 : (t1 - t0);
    final dv = (hi - lo) <= 0 ? 1.0 : (hi - lo);
    double xOf(double t) => ((t - t0) / dt).clamp(0.0, 1.0) * size.width;
    double yOf(double v) => size.height - ((v.clamp(lo, hi) - lo) / dv) * size.height;

    for (final s in spans) {
      final x0 = xOf(s.startTs);
      final x1 = math.max(x0 + 2, xOf(s.endTs));
      canvas.drawRect(
        Rect.fromLTRB(x0, 0, math.min(size.width, x1), size.height),
        Paint()..color = s.color,
      );
    }

    if (thresholdY != null) {
      final ty = yOf(thresholdY!);
      final dashPaint = Paint()
        ..color = C.red.withValues(alpha: 0.65)
        ..strokeWidth = 1.2;
      for (double x = 0; x < size.width; x += 10) {
        canvas.drawLine(Offset(x, ty), Offset(math.min(x + 5, size.width), ty), dashPaint);
      }
    }

    for (final line in lines) {
      if (line.points.length < 2) continue;
      final path = Path();
      for (var i = 0; i < line.points.length; i++) {
        final pt = Offset(xOf(line.points[i].$1), yOf(line.points[i].$2));
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = line.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _HistoryChartPainter old) => true;
}
