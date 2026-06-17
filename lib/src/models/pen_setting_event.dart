import 'dart:ui' show Color;
import 'pen_action.dart';

/// Emitted by [AfPenController.penSettingStream] when the pen taps a
/// configured [PenZone]. Only the field(s) that zone defines are non-null.
class PenSettingEvent {
  final Color? color;
  final int? lineLevel;
  final PenAction? action;

  const PenSettingEvent({this.color, this.lineLevel, this.action});
}
