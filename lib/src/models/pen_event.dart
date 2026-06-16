enum PenConnectionState {
  disconnected,
  connecting,
  connected,
  disconnecting,
  failed,
  timeout,
}

enum PenGripStyle { unknown, normal, reverse }

class PenEvent {
  final String type;
  final Map<dynamic, dynamic> data;

  const PenEvent({required this.type, required this.data});

  factory PenEvent.fromMap(Map<dynamic, dynamic> map) {
    // Events arrive as flat maps ({type: ..., battery: ...}); some platforms
    // may nest payloads under 'data'. Support both.
    final nested = map['data'];
    return PenEvent(
      type: map['type'] as String? ?? '',
      data: nested is Map ? nested : map,
    );
  }

  // Battery
  int? get battery => data['battery'] as int?;
  int? get chargeStatus => data['chargeStatus'] as int?;

  // Firmware
  String? get firmwareVersion => data['firmwareVersion'] as String?;

  // RSSI
  int? get rssi => data['rssi'] as int?;

  // Offline
  int? get offlineCount => data['offlineCount'] as int?;
  int? get syncProgress => (data['syncProgress'] ?? data['progress']) as int?;
  int? get syncTotal => (data['syncTotal'] ?? data['total']) as int?;

  // Flash
  int? get flashCapacity => data['flashCapacity'] as int?;
  int? get flashUsed => data['flashUsed'] as int?;

  // Scan
  String? get deviceName => data['deviceName'] as String?;
  String? get deviceAddress => data['deviceAddress'] as String?;
  int? get deviceRssi => data['deviceRssi'] as int?;

  // Power settings
  int? get powerDownMinutes => data['powerDownMinutes'] as int?;
  int? get standbySeconds => data['standbySeconds'] as int?;

  // Grip
  PenGripStyle get gripStyle {
    final v = data['gripStyle'];
    if (v == 1 || v == 'normal') return PenGripStyle.normal;
    if (v == 2 || v == 'reverse') return PenGripStyle.reverse;
    return PenGripStyle.unknown;
  }

  // OTA
  int? get otaProgress => data['otaProgress'] as int?;
  int? get otaStatus => data['otaStatus'] as int?;

  // Working mode
  int? get workingMode => data['workingMode'] as int?;

  // Offline section
  String? get offlineSectionJson => data['offlineSectionJson'] as String?;
}
