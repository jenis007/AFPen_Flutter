class PenDevice {
  /// The identifier to pass to `connect()`.
  /// - Android: BLE MAC address (e.g. "AA:BB:CC:DD:EE:FF")
  /// - iOS: device name (e.g. "AFPen-1234") — iOS SDK connects by name
  final String address;

  /// Human-readable device name
  final String name;

  /// Signal strength in dBm (e.g. -65). Stronger = closer to 0.
  final int rssi;

  /// MAC address — available on iOS as a separate field.
  /// On Android this is the same as [address].
  final String mac;

  const PenDevice({
    required this.address,
    required this.name,
    required this.rssi,
    this.mac = '',
  });

  factory PenDevice.fromMap(Map<dynamic, dynamic> map) {
    return PenDevice(
      address: map['address'] as String? ?? '',
      name:    map['name']    as String? ?? 'Unknown',
      rssi:    map['rssi']    as int?    ?? -100,
      mac:     map['mac']     as String? ?? '',
    );
  }

  @override
  String toString() => 'PenDevice($name addr=$address rssi=$rssi dBm)';
}
