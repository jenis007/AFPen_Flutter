import 'dart:math';
import 'package:flutter/material.dart';
import 'package:af_pen_flutter/af_pen_flutter.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Line width levels
// ─────────────────────────────────────────────────────────────────────────────
double _lineWidthByLevel(int level) {
  switch (level) {
    case 1: return 1.0;
    case 2: return 1.5;
    case 3: return 2.0;
    case 4: return 3.0;
    case 5: return 4.5;
    default: return 2.0;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Stroke
// ─────────────────────────────────────────────────────────────────────────────
class _Stroke {
  final List<AfDot> dots;
  final int lineLevel;
  final bool usePressure;
  final Color color;
  _Stroke({
    required this.dots,
    required this.lineLevel,
    required this.usePressure,
    required this.color,
  });
}

class _PressureSegment {
  final Offset p1, p2;
  final double width;
  _PressureSegment(this.p1, this.p2, this.width);
}

// ─────────────────────────────────────────────────────────────────────────────
// Public widget
// ─────────────────────────────────────────────────────────────────────────────
class DrawingCanvas extends StatefulWidget {
  final double paperWidth;
  final double paperHeight;
  final bool usePressure;
  final int lineLevel;
  final Color color;

  const DrawingCanvas({
    super.key,
    this.paperWidth = 3496,
    this.paperHeight = 4961,
    this.usePressure = true,
    this.lineLevel = 3,
    this.color = Colors.black,
  });

  @override
  State<DrawingCanvas> createState() => DrawingCanvasState();
}

class DrawingCanvasState extends State<DrawingCanvas> {
  // ── Per-page stroke storage ───────────────────────────────────────────
  // Key = dot.page (physical notebook page number)
  final Map<int, List<_Stroke>> _pageStrokes = {};
  final Map<int, List<AfDot>> _pageCurrentDots = {};

  // The page currently displayed in the canvas
  int _viewPage = 1;

  // The page the pen is currently writing on (from live dots)
  int _livePage = 1;

  // Pan/zoom state
  Offset _offset = Offset.zero;
  double _scale = 1.0;
  Offset _focalStart = Offset.zero;
  Offset _offsetStart = Offset.zero;
  double _scaleStart = 1.0;

  // ── Public API ────────────────────────────────────────────────────────

  /// Add a dot from the pen. Stores it on its natural page (dot.page).
  /// Zone-tap dots (color/line-width changes) are filtered out upstream by
  /// [AfPenController.dotStream], so every dot here is meant to be drawn.
  void addDot(AfDot dot) {
    final page = dot.page > 0 ? dot.page : 1;
    setState(() {
      _livePage = page;
      // Auto-follow the pen to the current page
      _viewPage = page;

      _pageCurrentDots[page] ??= [];
      _pageCurrentDots[page]!.add(dot);

      if (dot.isPenUp) {
        _pageStrokes[page] ??= [];
        _pageStrokes[page]!.add(_Stroke(
          dots: List.from(_pageCurrentDots[page]!),
          lineLevel: widget.lineLevel,
          usePressure: widget.usePressure,
          color: widget.color,
        ));
        _pageCurrentDots[page] = [];
      }
    });
  }

  /// Clear all pages.
  void clear() {
    setState(() {
      _pageStrokes.clear();
      _pageCurrentDots.clear();
      _viewPage = 1;
      _livePage = 1;
    });
  }

  /// Sorted list of page numbers that have at least one stroke.
  List<int> get pages {
    final set = {..._pageStrokes.keys, ..._pageCurrentDots.keys};
    final list = set.toList()..sort();
    return list.isEmpty ? [1] : list;
  }

  int get viewPage => _viewPage;
  int get livePage => _livePage;

  void goToPage(int page) {
    setState(() {
      _viewPage = page;
      _resetZoom();
    });
  }

  void _resetZoom() {
    _scale = 1.0;
    _offset = Offset.zero;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final canvasW = constraints.maxWidth;
      final canvasH = constraints.maxHeight;
      final scaleX = canvasW / widget.paperWidth;
      final scaleY = canvasH / widget.paperHeight;

      final strokes = _pageStrokes[_viewPage] ?? [];
      final currentDots = _pageCurrentDots[_viewPage] ?? [];

      return GestureDetector(
        onScaleStart: (details) {
          _focalStart = details.focalPoint;
          _offsetStart = _offset;
          _scaleStart = _scale;
        },
        onScaleUpdate: (details) {
          setState(() {
            _scale = (_scaleStart * details.scale).clamp(1.0, 5.0);
            if (details.pointerCount > 1) {
              final focalDelta = details.focalPoint - _focalStart;
              _offset = _offsetStart + focalDelta;
            }
          });
        },
        onDoubleTap: () {
          setState(() => _resetZoom());
        },
        child: ClipRect(
          child: Transform(
            transform: Matrix4.identity()
              ..translate(_offset.dx, _offset.dy)
              ..scale(_scale),
            child: CustomPaint(
              size: Size(canvasW, canvasH),
              painter: _CanvasPainter(
                strokes: strokes,
                currentDots: currentDots,
                scaleX: scaleX,
                scaleY: scaleY,
                lineLevel: widget.lineLevel,
                usePressure: widget.usePressure,
                currentColor: widget.color,
              ),
            ),
          ),
        ),
      );
    });
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Page Navigator overlay — used by HomeScreen to place over the canvas
// ─────────────────────────────────────────────────────────────────────────────
class PageNavigatorOverlay extends StatelessWidget {
  final DrawingCanvasState canvasState;

  const PageNavigatorOverlay({super.key, required this.canvasState});

  @override
  Widget build(BuildContext context) {
    final pages = canvasState.pages;
    final currentPage = canvasState.viewPage;
    final livePage = canvasState.livePage;
    final idx = pages.indexOf(currentPage);

    final hasPrev = idx > 0;
    final hasNext = idx < pages.length - 1;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _NavButton(
          icon: Icons.chevron_left,
          enabled: hasPrev,
          onTap: hasPrev ? () => canvasState.goToPage(pages[idx - 1]) : null,
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.55),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.article_outlined, size: 12, color: Colors.white70),
              const SizedBox(width: 4),
              Text(
                'Page $currentPage',
                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
              ),
              if (currentPage == livePage) ...[
                const SizedBox(width: 4),
                Container(
                  width: 6, height: 6,
                  decoration: const BoxDecoration(color: Colors.greenAccent, shape: BoxShape.circle),
                ),
              ],
              if (pages.length > 1) ...[
                const SizedBox(width: 4),
                Text(
                  '${idx + 1}/${pages.length}',
                  style: const TextStyle(color: Colors.white54, fontSize: 9),
                ),
              ],
            ],
          ),
        ),
        _NavButton(
          icon: Icons.chevron_right,
          enabled: hasNext,
          onTap: hasNext ? () => canvasState.goToPage(pages[idx + 1]) : null,
        ),
      ],
    );
  }
}

class _NavButton extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback? onTap;

  const _NavButton({required this.icon, required this.enabled, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 26,
        height: 26,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: enabled ? Colors.black.withOpacity(0.55) : Colors.transparent,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 16, color: enabled ? Colors.white : Colors.white30),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Painter
// ─────────────────────────────────────────────────────────────────────────────
class _CanvasPainter extends CustomPainter {
  final List<_Stroke> strokes;
  final List<AfDot> currentDots;
  final double scaleX;
  final double scaleY;
  final int lineLevel;
  final bool usePressure;
  final Color currentColor;

  _CanvasPainter({
    required this.strokes,
    required this.currentDots,
    required this.scaleX,
    required this.scaleY,
    required this.lineLevel,
    required this.usePressure,
    required this.currentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      _drawStroke(canvas, stroke.dots, stroke.usePressure, stroke.lineLevel, stroke.color);
    }
    if (currentDots.isNotEmpty) {
      _drawStroke(canvas, currentDots, usePressure, lineLevel, currentColor);
    }
  }

  Offset _toCanvas(AfDot dot) => Offset(dot.x * scaleX, dot.y * scaleY);

  void _drawPressureStroke(Canvas canvas, List<AfDot> dots, double baseSize, Color color) {
    if (dots.length < 2) {
      if (dots.length == 1) {
        canvas.drawCircle(_toCanvas(dots.first), baseSize * 0.3,
            Paint()..color = color);
      }
      return;
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..strokeCap = StrokeCap.round;

    for (int i = 1; i < dots.length; i++) {
      final p1 = _toCanvas(dots[i - 1]);
      final p2 = _toCanvas(dots[i]);
      final pressureNorm = (dots[i].pressure / 2047.0).clamp(0.0, 1.0);
      final w = (baseSize * (0.4 + pressureNorm * 1.6)).clamp(0.3, baseSize * 2.2);
      _drawThickSegment(canvas, p1, p2, w, paint);
    }
  }

  void _drawThickSegment(Canvas canvas, Offset p1, Offset p2, double w, Paint paint) {
    final dx = p2.dx - p1.dx;
    final dy = p2.dy - p1.dy;
    final len = sqrt(dx * dx + dy * dy);
    if (len < 0.01) {
      canvas.drawCircle(p1, w / 2, paint);
      return;
    }
    final nx = -dy / len * (w / 2);
    final ny = dx / len * (w / 2);
    final path = Path()
      ..moveTo(p1.dx + nx, p1.dy + ny)
      ..lineTo(p2.dx + nx, p2.dy + ny)
      ..lineTo(p2.dx - nx, p2.dy - ny)
      ..lineTo(p1.dx - nx, p1.dy - ny)
      ..close();
    canvas.drawPath(path, paint);
    canvas.drawCircle(p1, w / 2, paint);
    canvas.drawCircle(p2, w / 2, paint);
  }

  void _drawBezierStroke(Canvas canvas, List<AfDot> dots, double strokeW, Color color) {
    if (dots.isEmpty) return;
    if (dots.length < 2) {
      canvas.drawCircle(_toCanvas(dots.first), strokeW / 2,
          Paint()..color = color..style = PaintingStyle.fill);
      return;
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path();
    final pts = List<Offset>.filled(4, Offset.zero);
    int ctr = 0;
    bool moved = false;

    for (int i = 0; i < dots.length; i++) {
      final p = _toCanvas(dots[i]);
      if (i == 0) {
        pts[0] = p;
        continue;
      }
      ctr++;
      pts[ctr] = p;

      if (ctr == 3) {
        pts[2] = Offset((pts[1].dx + pts[3].dx) / 2, (pts[1].dy + pts[3].dy) / 2);
        if (!moved) {
          path.moveTo(pts[0].dx, pts[0].dy);
          moved = true;
        }
        path.quadraticBezierTo(pts[1].dx, pts[1].dy, pts[2].dx, pts[2].dy);
        pts[0] = pts[2];
        pts[1] = pts[3];
        ctr = 1;
      }

      final isLast = (i == dots.length - 1) && dots[i].isPenUp;
      if (isLast && ctr > 0 && ctr < 3) {
        if (!moved) path.moveTo(pts[0].dx, pts[0].dy);
        if (ctr == 1) {
          path.lineTo(pts[ctr].dx, pts[ctr].dy);
        } else {
          final c = pts[ctr - 1];
          path.cubicTo(c.dx, c.dy, c.dx, c.dy, pts[ctr].dx, pts[ctr].dy);
        }
      }
    }

    if (!moved && dots.length >= 2) {
      path.moveTo(_toCanvas(dots.first).dx, _toCanvas(dots.first).dy);
      for (int i = 1; i < dots.length; i++) {
        path.lineTo(_toCanvas(dots[i]).dx, _toCanvas(dots[i]).dy);
      }
    }

    canvas.drawPath(path, paint);
  }

  void _drawStroke(Canvas canvas, List<AfDot> dots, bool pressure, int level, Color color) {
    final baseSize = _lineWidthByLevel(level);
    if (pressure) {
      _drawPressureStroke(canvas, dots, baseSize, color);
    } else {
      _drawBezierStroke(canvas, dots, baseSize, color);
    }
  }

  @override
  bool shouldRepaint(_CanvasPainter old) => true;
}
