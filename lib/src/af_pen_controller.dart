import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Color;
import 'package:flutter/services.dart';
import 'models/af_dot.dart';
import 'models/pen_device.dart';
import 'models/pen_event.dart';
import 'models/paper_size.dart';
import 'models/pen_zone.dart';
import 'models/pen_setting_event.dart';

export 'models/af_dot.dart';
export 'models/pen_device.dart';
export 'models/pen_event.dart';
export 'models/paper_size.dart';
export 'models/pen_zone.dart';
export 'models/pen_setting_event.dart';
export 'models/pen_action.dart';

class AfPenController {
  AfPenController._();
  static final AfPenController instance = AfPenController._();

  static const _channel = MethodChannel('af_pen_flutter');
  static const _dotChannel = EventChannel('af_pen_flutter/dots');
  static const _eventChannel = EventChannel('af_pen_flutter/events');
  static const _scanChannel = EventChannel('af_pen_flutter/scan');

  Stream<PenEvent>? _eventStream;
  Stream<PenDevice>? _scanStream;

  PenConnectionState _connectionState = PenConnectionState.disconnected;
  PenConnectionState get connectionState => _connectionState;

  // ------------------------------------------------------------------
  // Pen zones — printed boxes that change color / line width on tap
  // ------------------------------------------------------------------

  List<PenZone> _penZones = const [];
  Color _currentColor = const Color(0xFF000000);
  int _currentLineLevel = 2;

  final _dotController = StreamController<AfDot>.broadcast();
  final _penSettingController = StreamController<PenSettingEvent>.broadcast();
  bool _dotListenerAttached = false;

  /// Stream of pen-setting changes (ink color / line width) triggered by
  /// tapping a configured [PenZone]. The dot that triggered the change is
  /// swallowed and never appears on [dotStream].
  Stream<PenSettingEvent> get penSettingStream => _penSettingController.stream;

  Color get currentColor => _currentColor;
  int get currentLineLevel => _currentLineLevel;

  /// Configure the printed zones to watch for on incoming dots.
  void setPenZones(List<PenZone> zones) => _penZones = zones;

  /// Sync the controller's notion of "current" color/line-level when the
  /// app changes it manually (e.g. via a toolbar), so a later zone tap and
  /// the app's own UI don't fight over which value is current.
  void setCurrentColor(Color color) => _currentColor = color;
  void setCurrentLineLevel(int level) => _currentLineLevel = level;

  PenZone? _matchPenZone(AfDot dot) {
    for (final zone in _penZones) {
      if (zone.matches(dot.bookNo, dot.page, dot.x, dot.y)) return zone;
    }
    return null;
  }

  /// Returns false if [dot] falls inside a configured [PenZone] — such dots
  /// are never drawing input, regardless of whether they're a pen-down,
  /// move, or pen-up point, so none of them should reach [dotStream].
  bool _handleDot(AfDot dot) {
    final zone = _matchPenZone(dot);
    if (zone == null) return true;

    // Only fire the zone's effect once per tap, on lift — not on every
    // intermediate point that happens to land inside the same zone.
    if (dot.isPenUp) {
      if (zone.color != null) _currentColor = zone.color!;
      if (zone.lineLevel != null) _currentLineLevel = zone.lineLevel!;
      _penSettingController.add(PenSettingEvent(
        color: zone.color,
        lineLevel: zone.lineLevel,
        action: zone.action,
      ));
    }
    return false;
  }

  void _attachDotListener() {
    if (_dotListenerAttached) return;
    _dotListenerAttached = true;
    _dotChannel.receiveBroadcastStream().listen((e) {
      print('[AfPen][DOT raw] $e');
      final dot = AfDot.fromMap(e as Map<dynamic, dynamic>);
      if (_handleDot(dot)) _dotController.add(dot);
    });
  }

  // ------------------------------------------------------------------
  // Logging helper — every call and result goes through here
  // ------------------------------------------------------------------

  Future<T?> _invoke<T>(String method, [dynamic args]) async {
    print('[AfPen][CALL] $method${args != null ? ' args=$args' : ''}');
    try {
      final result = await _channel.invokeMethod<T>(method, args);
      print('[AfPen][RESULT] $method -> $result');
      return result;
    } catch (e) {
      print('[AfPen][ERROR] $method failed: $e');
      rethrow;
    }
  }

  // ------------------------------------------------------------------
  // Streams
  // ------------------------------------------------------------------

  /// Drawing dots from the pen. Dots that land inside a configured
  /// [PenZone] (see [setPenZones]) are filtered out — they surface on
  /// [penSettingStream] instead.
  Stream<AfDot> get dotStream {
    _attachDotListener();
    return _dotController.stream;
  }

  Stream<PenEvent> get eventStream {
    _eventStream ??= _eventChannel.receiveBroadcastStream().map((e) {
      print('[AfPen][EVENT raw] $e');
      return PenEvent.fromMap(e as Map<dynamic, dynamic>);
    });
    return _eventStream!;
  }

  Stream<PenDevice> get scanStream {
    if (_scanStream == null) {
      print('[AfPen] scanStream: creating broadcast stream listener');
      _scanStream = _scanChannel.receiveBroadcastStream().map((e) {
        print('[AfPen][SCAN raw] $e');
        final device = PenDevice.fromMap(e as Map<dynamic, dynamic>);
        return device;
      });
    }
    return _scanStream!;
  }

  // ------------------------------------------------------------------
  // Lifecycle
  // ------------------------------------------------------------------

  Future<void> initialize() async {
    await _invoke('initialize');
    eventStream.listen((event) {
      print('[AfPen][EVENT] ${event.type} data=${event.data}');
      switch (event.type) {
        case 'PEN_CONNECTING':
          _connectionState = PenConnectionState.connecting;
        case 'PEN_CONNECTION_SUCCESS':
          _connectionState = PenConnectionState.connected;
        case 'PEN_DISCONNECTED':
          _connectionState = PenConnectionState.disconnected;
        case 'PEN_DISCONNECTING':
          _connectionState = PenConnectionState.disconnecting;
        case 'PEN_CONNECTION_FAILURE':
          _connectionState = PenConnectionState.failed;
        case 'PEN_CONNECTION_TIMEOUT':
          _connectionState = PenConnectionState.timeout;
      }
    });
  }

  // ------------------------------------------------------------------
  // Scanning
  // ------------------------------------------------------------------

  Future<void> startScan() async {
    final status = await _invoke<int>('startScan');
    print('[AfPen] startScan status=$status'
        ' (0=Succeed, 1=IsConnecting, 2=PowerOff/BT not ready, 3=Unknown)');
  }

  Future<void> stopScan() => _invoke('stopScan');

  // ------------------------------------------------------------------
  // Connection
  // ------------------------------------------------------------------

  Future<bool> connect(String address) async {
    final result = await _invoke<bool>('connect', {'address': address});
    return result ?? false;
  }

  Future<void> disconnect() => _invoke('disconnect');

  Future<int> getPenStatus() async {
    final result = await _invoke<int>('getPenStatus');
    return result ?? 0;
  }

  Future<String> getConnectedDevice() async {
    final result = await _invoke<String>('getConnectedDevice');
    return result ?? '';
  }

  Future<String> getSdkVersion() async {
    final result = await _invoke<String>('getSdkVersion');
    return result ?? '';
  }

  // ------------------------------------------------------------------
  // Device info
  // ------------------------------------------------------------------

  Future<void> requestBattery() => _invoke('requestBattery');

  Future<void> requestFirmwareVersion() => _invoke('requestFirmwareVersion');

  Future<String> getFirmwareVersion() async {
    final result = await _invoke<String>('getFirmwareVersion');
    return result ?? '';
  }

  Future<void> requestRssi() => _invoke('requestRssi');

  // ------------------------------------------------------------------
  // Offline data
  // ------------------------------------------------------------------

  Future<int> getOfflineAvailableCount() async {
    final result = await _invoke<int>('getOfflineAvailableCount');
    return result ?? 0;
  }

  Future<void> requestOfflineDataInfo() => _invoke('requestOfflineDataInfo');

  Future<void> requestAllOfflineData() => _invoke('requestAllOfflineData');

  /// Request a specific range of offline dots. [start] is offset, [count] is number of dots.
  Future<bool> requestOfflineDataWithRange(int start, int count) async {
    final result = await _invoke<bool>(
      'requestOfflineDataWithRange',
      {'start': start, 'count': count},
    );
    return result ?? false;
  }

  Future<void> requestDeleteOfflineData() => _invoke('requestDeleteOfflineData');

  Future<int> getFlashCapacity() async {
    final result = await _invoke<int>('getFlashCapacity');
    return result ?? 0;
  }

  Future<void> getFlashUsedAmount() => _invoke('getFlashUsedAmount');

  // ------------------------------------------------------------------
  // Offline section info
  // ------------------------------------------------------------------

  Future<void> requestOfflineSectionInfo(String macAddress) =>
      _invoke('requestOfflineSectionInfo', {'macAddress': macAddress});

  Future<void> setOfflineSectionInfo(String macAddress, Map<String, dynamic> json) =>
      _invoke('setOfflineSectionInfo', {
        'macAddress': macAddress,
        'json': json,
      });

  // ------------------------------------------------------------------
  // Paper size
  // ------------------------------------------------------------------

  Future<void> setPaperSize(PaperSize paperSize) =>
      _invoke('setPaperSize', paperSize.toMap());

  Future<void> setPaperSizeMillimeter(PaperSize paperSize) =>
      _invoke('setPaperSizeMillimeter', paperSize.toMap());

  // ------------------------------------------------------------------
  // Jitter
  // ------------------------------------------------------------------

  Future<void> enableJitter(bool enabled) =>
      _invoke('enableJitter', {'enabled': enabled});

  // ------------------------------------------------------------------
  // Power management
  // ------------------------------------------------------------------

  Future<void> requestPowerSettings() => _invoke('requestPowerSettings');

  Future<void> setPowerDownTime(int minutes) =>
      _invoke('setPowerDownTime', {'minutes': minutes});

  Future<void> setStandbyTime(int seconds) =>
      _invoke('setStandbyTime', {'seconds': seconds});

  Future<void> setPowerDownAndStandbyTime(int powerDownMinutes, int standbySeconds) =>
      _invoke('setPowerDownAndStandbyTime', {
        'powerDownMinutes': powerDownMinutes,
        'standbySeconds': standbySeconds,
      });

  // ------------------------------------------------------------------
  // Grip detection
  // ------------------------------------------------------------------

  Future<void> enableGripNotify(bool enabled) =>
      _invoke('enableGripNotify', {'enabled': enabled});

  Future<void> requestGripStyle() => _invoke('requestGripStyle');

  // ------------------------------------------------------------------
  // Working mode
  // ------------------------------------------------------------------

  Future<void> setWorkingModeOTA() => _invoke('setWorkingModeOTA');

  Future<void> setWorkingModeNormal() => _invoke('setWorkingModeNormal');

  Future<void> setWorkingModeCalib() => _invoke('setWorkingModeCalib');

  Future<void> startCalibration() => _invoke('startCalibration');

  // ------------------------------------------------------------------
  // OTA firmware update
  // ------------------------------------------------------------------

  Future<void> sendOtaFile(List<int> fileBytes) =>
      _invoke('sendOtaFile', {'fileBytes': Uint8List.fromList(fileBytes)});

  Future<void> requestOtaWriteStart() => _invoke('requestOtaWriteStart');

  Future<void> requestOtaUpgradeStart() => _invoke('requestOtaUpgradeStart');
}
