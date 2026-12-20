import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The Bitcoin Mode backdrop: deep OLED black with the Satonero artwork's
/// luminous orange/gold details — coin glows, digital circuit traces, a
/// dotted world map and big ₿ marks.
///
/// Only rendered while Bitcoin Mode is active (see `SatoneroApp`). Every
/// screen sits on top of it, so it must stay quiet enough to keep text
/// readable: all artwork is low-opacity and lives behind the content.
class BitcoinBackdrop extends StatelessWidget {
  const BitcoinBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF1A0C00),
              Color(0xFF0B0703),
              Color(0xFF030303),
            ],
            stops: [0.0, 0.42, 1.0],
          ),
        ),
        child: CustomPaint(painter: _BitcoinArtPainter()),
      ),
    );
  }
}

class _BitcoinArtPainter extends CustomPainter {
  const _BitcoinArtPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Warm orange glow behind the top-right corner (the coin highlight).
    _glow(canvas, Offset(w * 0.92, h * 0.10), w * 0.95,
        const Color(0xFFFF7A00), 0.42);
    // 2. A softer gold glow low-left.
    _glow(canvas, Offset(w * 0.05, h * 0.72), w * 0.80,
        const Color(0xFFFFB300), 0.22);

    // 3. Dotted world-map / network texture (top-left quadrant, subtle).
    _dottedGrid(canvas, w, h);

    // 4. Digital circuit traces with nodes.
    _circuit(canvas, w, h);

    // 5. Big embossed ₿ marks.
    _bitcoinMark(canvas, Offset(w * 0.82, h * 0.20), w * 0.52, 0.16);
    _bitcoinMark(canvas, Offset(w * 0.16, h * 0.86), w * 0.62, 0.10);

    // 6. Two coin discs with a ₿ inside, edge-lit.
    _coin(canvas, Offset(w * 0.88, h * 0.42), w * 0.30, 0.85);
    _coin(canvas, Offset(w * 0.12, h * 0.58), w * 0.20, 0.55);
  }

  void _glow(Canvas canvas, Offset c, double radius, Color color, double a) {
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [color.withValues(alpha: a), color.withValues(alpha: 0)],
      ).createShader(Rect.fromCircle(center: c, radius: radius));
    canvas.drawCircle(c, radius, paint);
  }

  void _dottedGrid(Canvas canvas, double w, double h) {
    final dot = Paint()..color = const Color(0xFFFFC24A).withValues(alpha: 0.13);
    const step = 9.0;
    // A soft elliptical mask suggests continents instead of a full grid.
    final cx = w * 0.36, cy = h * 0.22, rx = w * 0.42, ry = h * 0.16;
    for (double y = cy - ry; y <= cy + ry; y += step) {
      for (double x = cx - rx; x <= cx + rx; x += step) {
        final dx = (x - cx) / rx, dy = (y - cy) / ry;
        final d = dx * dx + dy * dy;
        // Only dots inside the ellipse, with a little noise so the edge is
        // irregular like a map.
        final n = math.sin(x * 0.11) * math.cos(y * 0.09) * 0.12;
        if (d < 0.80 + n) {
          canvas.drawCircle(Offset(x, y), 1.1, dot);
        }
      }
    }
  }

  void _circuit(Canvas canvas, double w, double h) {
    final line = Paint()
      ..color = const Color(0xFFFFB02E).withValues(alpha: 0.14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final node = Paint()..color = const Color(0xFFFFD24A).withValues(alpha: 0.30);

    final paths = <List<Offset>>[
      [Offset(0, h * 0.16), Offset(w * 0.22, h * 0.16), Offset(w * 0.22, h * 0.24)],
      [Offset(w * 0.10, h * 0.34), Offset(w * 0.34, h * 0.34), Offset(w * 0.34, h * 0.44)],
      [Offset(w * 0.62, h * 0.52), Offset(w * 0.86, h * 0.52), Offset(w * 0.86, h * 0.62)],
      [Offset(0, h * 0.78), Offset(w * 0.28, h * 0.78), Offset(w * 0.28, h * 0.70)],
      [Offset(w * 0.70, h * 0.86), Offset(w, h * 0.86)],
      [Offset(w * 0.52, h * 0.06), Offset(w * 0.52, h * 0.18), Offset(w * 0.68, h * 0.18)],
      [Offset(w * 0.05, h * 0.50), Offset(w * 0.20, h * 0.50)],
      [Offset(w * 0.40, h * 0.62), Offset(w * 0.58, h * 0.62), Offset(w * 0.58, h * 0.70)],
    ];
    for (final p in paths) {
      final path = Path()..moveTo(p.first.dx, p.first.dy);
      for (final o in p.skip(1)) {
        path.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(path, line);
      canvas.drawCircle(p.last, 2.2, node);
      canvas.drawCircle(p.first, 1.8, node);
    }
  }

  void _bitcoinMark(Canvas canvas, Offset c, double fontSize, double alpha) {
    final tp = TextPainter(
      text: TextSpan(
        text: '\u20BF',
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w900,
          color: const Color(0xFFFFB02E).withValues(alpha: alpha),
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
  }

  void _coin(Canvas canvas, Offset c, double r, double alpha) {
    // Outer rim
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.06
      ..color = const Color(0xFFFFD24A).withValues(alpha: 0.30 * alpha);
    canvas.drawCircle(c, r, rim);
    // Inner disc with a radial gold gradient
    final disc = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFFFFB02E).withValues(alpha: 0.22 * alpha),
          const Color(0xFF7A3B00).withValues(alpha: 0.10 * alpha),
        ],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(c, r * 0.92, disc);
    // The ₿ on the coin face
    _bitcoinMark(canvas, c, r * 1.15, 0.30 * alpha);
  }

  @override
  bool shouldRepaint(covariant _BitcoinArtPainter oldDelegate) => false;
}
