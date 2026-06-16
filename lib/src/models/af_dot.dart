class AfDot {
  final int type; // 0 = hover, 1 = pen_down, 2 = pen_up
  final double x;
  final double y;
  final int pressure;
  final int page;
  final int bookNo;
  final double bookWidth;
  final double bookHeight;
  final int offset;

  const AfDot({
    required this.type,
    required this.x,
    required this.y,
    required this.pressure,
    required this.page,
    required this.bookNo,
    required this.bookWidth,
    required this.bookHeight,
    required this.offset,
  });

  factory AfDot.fromMap(Map<dynamic, dynamic> map) {
    return AfDot(
      type: map['type'] as int? ?? 0,
      x: (map['x'] as num?)?.toDouble() ?? 0.0,
      y: (map['y'] as num?)?.toDouble() ?? 0.0,
      pressure: map['pressure'] as int? ?? 0,
      page: map['page'] as int? ?? 0,
      bookNo: map['bookNo'] as int? ?? 0,
      bookWidth: (map['bookWidth'] as num?)?.toDouble() ?? 4970.0,
      bookHeight: (map['bookHeight'] as num?)?.toDouble() ?? 7040.0,
      offset: map['offset'] as int? ?? 0,
    );
  }

  bool get isPenDown => type == 1;
  bool get isPenUp => type == 2;
  bool get isHover => type == 0;
}
