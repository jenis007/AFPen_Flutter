class PaperSize {
  final double width;
  final double height;
  final int pageFrom;
  final int pageTo;
  final int bookNum;
  final int flipmode;
  final int offsetX;
  final int offsetY;

  const PaperSize({
    required this.width,
    required this.height,
    this.pageFrom = 1,
    this.pageTo   = 1000000,
    this.bookNum  = 1,
    this.flipmode = 0,
    this.offsetX  = 0,
    this.offsetY  = 0,
  });

  // ── Standard paper size constants ──────────────────────────────────────────
  static const PaperSize a4 = PaperSize(width: 4970,  height: 7040);
  static const PaperSize a5 = PaperSize(width: 3496,  height: 4961);
  static const PaperSize a6 = PaperSize(width: 2480,  height: 3496);
  static const PaperSize b4 = PaperSize(width: 6070,  height: 8598);
  static const PaperSize b5 = PaperSize(width: 4299,  height: 6070);

  static PaperSize fromMm(double widthMm, double heightMm) => PaperSize(
    width:  widthMm  / 25.4 * 600,
    height: heightMm / 25.4 * 600,
  );

  Map<String, dynamic> toMap() => {
    'width':    width,
    'height':   height,
    'pageFrom': pageFrom,
    'pageTo':   pageTo,
    'bookNum':  bookNum,
    'flipmode': flipmode,
    'offsetX':  offsetX,
    'offsetY':  offsetY,
  };
}
