import 'dart:ui' show Color, Offset;
import 'pen_action.dart';

/// A printed box on a specific notebook page that changes a pen setting
/// (ink color and/or line width level) or triggers a [PenAction] when
/// tapped. [polygon] is in raw dot coordinates (same units as AfDot.x /
/// AfDot.y), given in order around the perimeter. Leave [color], [lineLevel]
/// or [action] null to leave that aspect alone.
class PenZone {
  final int bookNo;
  final int page;
  final List<Offset> polygon;
  final Color? color;
  final int? lineLevel;
  final PenAction? action;

  const PenZone({
    required this.bookNo,
    required this.page,
    required this.polygon,
    this.color,
    this.lineLevel,
    this.action,
  });

  bool matches(int dotBookNo, int dotPage, double x, double y) {
    if (dotBookNo != bookNo || dotPage != page) return false;
    return _pointInPolygon(Offset(x, y), polygon);
  }
}

bool _pointInPolygon(Offset point, List<Offset> polygon) {
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final pi = polygon[i];
    final pj = polygon[j];
    final crosses = (pi.dy > point.dy) != (pj.dy > point.dy) &&
        point.dx < (pj.dx - pi.dx) * (point.dy - pi.dy) / (pj.dy - pi.dy) + pi.dx;
    if (crosses) inside = !inside;
  }
  return inside;
}
