import 'dart:async';
import 'package:flutter/material.dart';
import 'package:af_pen_flutter/af_pen_flutter.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import '../widgets/drawing_canvas.dart';
import '../widgets/default_pen_zones.dart';
import 'device_list_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _pen = AfPenController.instance;
  final GlobalKey<DrawingCanvasState> _canvasKey = GlobalKey();

  StreamSubscription<AfDot>? _dotSub;
  StreamSubscription<PenEvent>? _eventSub;
  StreamSubscription<PenSettingEvent>? _penSettingSub;

  // ── State ──────────────────────────────────────────────────────────
  int _currentPage = 1;   // page the pen is currently writing on
  PenConnectionState _state = PenConnectionState.disconnected;
  String _connectedDevice = '';
  int _battery = -1;
  int _chargeStatus = 0;
  String _firmware = '';
  int _rssi = 0;
  int _offlineCount = 0;
  int _syncProgress = 0;
  int _syncTotal = 0;
  int _flashCapacity = 0;
  int _powerDownMin = 0;
  int _standbyS = 0;
  PenGripStyle _gripStyle = PenGripStyle.unknown;
  String _workingMode = '';
  int _otaProgress = 0;
  String _otaStatus = '';

  // ── Settings ───────────────────────────────────────────────────────
  bool _usePressure = true;
  int _lineLevel = 2; // 1-5  (default thin)
  bool _jitter = false;
  PaperSize _paperSize = PaperSize.a5;
  String _paperLabel = 'A5';
  bool _showDotLog = false;
  Color _penColor = Colors.black; // updated when a printed color zone is tapped

  // ── Audio recording (triggered by printed action zones or the mic button) ──
  final _recorder = AudioRecorder();
  RecordState _recordState = RecordState.stop;

  static const List<Color> _colorOptions = [Colors.black, Colors.red, Colors.blue];

  // ── Lifecycle ──────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();
    _pen.setPenZones(defaultPenZones);
    _pen.setCurrentColor(_penColor);
    _pen.setCurrentLineLevel(_lineLevel);
    _listenEvents();
    _requestPermissions();
    // Trigger a rebuild after the canvas key is mounted so PageNavigatorOverlay can access the state
    WidgetsBinding.instance.addPostFrameCallback((_) => setState(() {}));
  }

  @override
  void dispose() {
    _dotSub?.cancel();
    _eventSub?.cancel();
    _penSettingSub?.cancel();
    _recorder.dispose();
    super.dispose();
  }

  void _listenEvents() {
    _dotSub = _pen.dotStream.listen((dot) {
      final page = dot.page > 0 ? dot.page : 1;
      // Track page changes and update state
      if (page != _currentPage) {
        setState(() => _currentPage = page);
        _addLog('↷ Page changed → $page (book=${dot.bookNo})');
      }
      _canvasKey.currentState?.addDot(dot);
      if (_showDotLog) {
        _addLog(
          'X=${dot.x.toInt()} Y=${dot.y.toInt()} t=${dot.type} '
          'pg=$page pr=${dot.pressure} bn=${dot.bookNo} '
          'bh=${dot.bookHeight.toInt()} bw=${dot.bookWidth.toInt()}',
        );
      }
    });

    _penSettingSub = _pen.penSettingStream.listen((setting) {
      if (setting.color != null || setting.lineLevel != null) {
        setState(() {
          if (setting.color != null) _penColor = setting.color!;
          if (setting.lineLevel != null) _lineLevel = setting.lineLevel!;
        });
        _addLog('Pen zone tapped: color=${setting.color} lineLevel=${setting.lineLevel}');
      }
      if (setting.action != null) _handlePenAction(setting.action!);
    });

    _eventSub = _pen.eventStream.listen((event) {
      setState(() {
        switch (event.type) {
          case 'PEN_CONNECTING':
            _state = PenConnectionState.connecting;
            _addLog('Connecting...');
          case 'PEN_CONNECTION_SUCCESS':
            _state = PenConnectionState.connected;
            _addLog('Connected!');
            _loadConnectedInfo();
          case 'PEN_DISCONNECTED':
            _state = PenConnectionState.disconnected;
            _connectedDevice = '';
            _battery = -1;
            _firmware = '';
            _addLog('Disconnected');
          case 'PEN_DISCONNECTING':
            _state = PenConnectionState.disconnecting;
            _addLog('Disconnecting...');
          case 'PEN_CONNECTION_FAILURE':
            _state = PenConnectionState.disconnected;
            _addLog('Connection failed (reason=${event.data['failureReason']})');
          case 'PEN_CONNECTION_TIMEOUT':
            _state = PenConnectionState.disconnected;
            _addLog('Connection timeout');
          case 'PEN_BATTERY':
            _battery = event.battery ?? _battery;
            _chargeStatus = event.chargeStatus ?? _chargeStatus;
            _addLog('Battery: $_battery% charge=$_chargeStatus');
          case 'PEN_FIRMWARE':
            _firmware = event.firmwareVersion ?? _firmware;
            _addLog('Firmware: $_firmware');
          case 'PEN_RSSI':
            _rssi = event.rssi ?? _rssi;
            _addLog('RSSI: $_rssi dBm');
          case 'PEN_OFFLINE_INFO':
            _offlineCount = event.offlineCount ?? _offlineCount;
            _addLog('Offline dots: $_offlineCount');
          case 'OFFLINE_PROGRESS':
            _syncProgress = event.syncProgress ?? _syncProgress;
            _syncTotal = event.syncTotal ?? _syncTotal;
            _addLog('Sync: $_syncProgress/$_syncTotal');
          case 'OFFLINE_DONE':
            _addLog('Offline sync complete ($_syncProgress dots)');
          case 'OFFLINE_DELETED':
            _offlineCount = 0;
            _syncProgress = 0;
            _addLog('Offline data deleted');
          case 'PEN_FLASH_USED':
            _addLog('Flash used: ${event.flashUsed} bytes');
          case 'PEN_POWER_SETTINGS':
            _powerDownMin = event.powerDownMinutes ?? _powerDownMin;
            _standbyS = event.standbySeconds ?? _standbyS;
            _addLog('Power: down=$_powerDownMin min, standby=$_standbyS s');
          case 'PEN_POWER_DOWN_SET':
            _addLog('Power-down time set');
          case 'PEN_STANDBY_SET':
            _addLog('Standby time set');
          case 'PEN_GRIP_STYLE':
            _gripStyle = event.gripStyle;
            _addLog('Grip style: ${_gripStyle.name}');
          case 'PEN_WORKING_MODE':
            _workingMode = '${event.workingMode}';
            _addLog('Working mode: $_workingMode');
          case 'OTA_WRITE_READY':
            _otaStatus = 'Write ready';
            _addLog('OTA write ready – starting write...');
          case 'OTA_WRITE_PROGRESS':
            _otaProgress = event.otaProgress ?? _otaProgress;
            _otaStatus = 'Writing $_otaProgress%';
            _addLog('OTA write: $_otaProgress%');
          case 'OTA_WRITE_DONE':
            _otaStatus = 'Write done';
            _addLog('OTA write done');
          case 'OTA_FW_PROGRESS':
            _otaProgress = event.otaProgress ?? _otaProgress;
            _otaStatus = 'FW update $_otaProgress%';
            _addLog('OTA FW update: $_otaProgress%');
          case 'OTA_MODE_CHANGED':
            _otaStatus = 'Mode changed';
            _addLog('OTA: working mode changed');
          case 'OTA_ERROR':
            _otaStatus = 'Error';
            _addLog('OTA error: status=${event.otaStatus}');
          case 'PEN_OFFLINE_SECTION_INFO':
            _addLog('Offline section info: ${event.offlineSectionJson}');
          case 'PEN_OFFLINE_SECTION_SET':
            _addLog('Offline section info set');
          case 'PEN_DEBUG':
            _addLog('DEBUG: ${event.data['message']}');
          default:
            _addLog('Event: ${event.type} data=${event.data}');
        }
      });
    });
  }

  // ── Recording (driven by printed action zones) ───────────────────────
  Future<void> _handlePenAction(PenAction action) async {
    switch (action) {
      case PenAction.startRecording:
        if (_recordState == RecordState.pause) {
          await _recorder.resume();
          setState(() => _recordState = RecordState.record);
          _addLog('Recording resumed');
        } else if (_recordState == RecordState.stop) {
          await _startRecording();
        }
      case PenAction.pauseRecording:
        if (_recordState == RecordState.record) {
          await _recorder.pause();
          setState(() => _recordState = RecordState.pause);
          _addLog('Recording paused');
        }
      case PenAction.stopRecording:
        if (_recordState != RecordState.stop) {
          final path = await _recorder.stop();
          setState(() => _recordState = RecordState.stop);
          _addLog('Recording stopped → $path');
        }
    }
  }

  Future<void> _startRecording() async {
    if (!await _recorder.hasPermission()) {
      _addLog('Microphone permission denied');
      return;
    }
    final dir = await getApplicationDocumentsDirectory();
    final path =
        '${dir.path}/afpen_recording_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _recorder.start(const RecordConfig(), path: path);
    setState(() => _recordState = RecordState.record);
    _addLog('Recording started → $path');
  }

  Future<void> _loadConnectedInfo() async {
    final device = await _pen.getConnectedDevice();
    final fw = await _pen.getFirmwareVersion();
    setState(() {
      _connectedDevice = device;
      if (fw.isNotEmpty) _firmware = fw;
    });
    _addLog('Connected device: $device  FW: $fw');
  }

  void _addLog(String msg) {
    final now = TimeOfDay.now();
    debugPrint('[${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}] $msg');
  }

  Future<void> _requestPermissions() async {
    await [
      Permission.bluetooth,
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
      Permission.microphone,
    ].request();
  }

  // ── Navigation ─────────────────────────────────────────────────────
  Future<void> _openDeviceList() async {
    final device = await Navigator.push<PenDevice>(
      context,
      MaterialPageRoute(builder: (_) => const DeviceListScreen()),
    );
    if (device != null) {
      setState(() {
        _connectedDevice = device.name.isNotEmpty ? device.name : device.address;
      });
    }
  }

  // ── Settings sheet ─────────────────────────────────────────────────
  void _openSettings() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _SettingsSheet(
        paperLabel: _paperLabel,
        lineLevel: _lineLevel,
        usePressure: _usePressure,
        jitter: _jitter,
        showDotLog: _showDotLog,
        onPaperSize: (label, size) {
          setState(() { _paperLabel = label; _paperSize = size; });
          _pen.setPaperSize(size);
          _addLog('Paper size: $label');
        },
        onLineLevel: (v) {
          setState(() => _lineLevel = v);
          _pen.setCurrentLineLevel(v);
        },
        onPressure: (v) => setState(() => _usePressure = v),
        onJitter: (v) {
          setState(() => _jitter = v);
          _pen.enableJitter(v);
          _addLog('Jitter: ${v ? "on" : "off"}');
        },
        onDotLog: (v) => setState(() => _showDotLog = v),
      ),
    );
  }

  // ── Menu handlers ──────────────────────────────────────────────────
  void _handleMenu(String value) async {
    switch (value) {
      // Offline
      case 'offline_available_cnt':
        final cnt = await _pen.getOfflineAvailableCount();
        _addLog('getOfflineAvailableCnt = $cnt');
      case 'sync_all_offline':
        _pen.requestAllOfflineData();
        _addLog('Syncing all offline data...');
      case 'offline_range':
        _showOfflineRangeDialog();
      case 'offline_info':
        _pen.requestOfflineDataInfo();
        _addLog('Requesting offline data info...');
      case 'delete_offline':
        _confirm('Delete all offline data from pen?', () {
          _pen.requestDeleteOfflineData();
          _addLog('Deleting offline data...');
        });

      // Device info
      case 'get_status':
        final s = await _pen.getPenStatus();
        _addLog('Pen status: $s');
      case 'get_connected':
        final d = await _pen.getConnectedDevice();
        _addLog('Connected device: $d');
      case 'get_fw':
        _pen.requestFirmwareVersion();
      case 'get_battery':
        _pen.requestBattery();
      case 'get_rssi':
        _pen.requestRssi();
      case 'flash_capacity':
        final cap = await _pen.getFlashCapacity();
        _addLog('Flash capacity: $cap bytes');
      case 'flash_used':
        _pen.getFlashUsedAmount();
        _addLog('Requesting flash used amount...');

      // Offline section
      case 'req_offline_section':
        final mac = await _pen.getConnectedDevice();
        _pen.requestOfflineSectionInfo(mac);
        _addLog('Requesting offline section info...');
      case 'set_offline_section':
        _showOfflineSectionDialog();

      // Working mode
      case 'mode_ota':
        _pen.setWorkingModeOTA();
        _addLog('Set working mode: OTA');
      case 'mode_normal':
        _pen.setWorkingModeNormal();
        _addLog('Set working mode: Normal');
      case 'mode_calib':
        _pen.setWorkingModeCalib();
        _addLog('Set working mode: Calib');
      case 'start_calib':
        _pen.startCalibration();
        _addLog('Start calibration');

      // OTA
      case 'send_ota_file':
        _showOtaFilePicker();
      case 'ota_write_start':
        _pen.requestOtaWriteStart();
        _addLog('OTA write start');
      case 'ota_upgrade_start':
        _pen.requestOtaUpgradeStart();
        _addLog('OTA upgrade start');

      // Power
      case 'get_power':
        _pen.requestPowerSettings();
        _addLog('Requesting power settings...');
      case 'set_power_down':
        _showNumberInput('Power-down time (minutes)', 'minutes', (v) {
          _pen.setPowerDownTime(v);
          _addLog('Power-down set to $v min');
        });
      case 'set_standby':
        _showNumberInput('Standby time (seconds)', 'seconds', (v) {
          _pen.setStandbyTime(v);
          _addLog('Standby set to $v s');
        });
      case 'set_power_both':
        _showPowerBothDialog();

      // Grip
      case 'get_grip':
        _pen.requestGripStyle();
        _addLog('Requesting grip style...');

      // Canvas
      case 'clear':
        _canvasKey.currentState?.clear();
        _addLog('Canvas cleared');
      case 'disconnect':
        _pen.disconnect();
    }
  }

  // ── Dialogs ────────────────────────────────────────────────────────
  void _confirm(String msg, VoidCallback onConfirm) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm'),
        content: Text(msg),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () { Navigator.pop(ctx); onConfirm(); },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _showNumberInput(String title, String hint, void Function(int) onOk) {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(hintText: hint),
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final v = int.tryParse(ctrl.text);
              Navigator.pop(ctx);
              if (v != null) onOk(v);
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _showOfflineRangeDialog() {
    final startCtrl = TextEditingController(text: '0');
    final countCtrl = TextEditingController(text: '100');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Request Offline Data Range'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: startCtrl, decoration: const InputDecoration(labelText: 'Start offset'), keyboardType: TextInputType.number),
            TextField(controller: countCtrl, decoration: const InputDecoration(labelText: 'Count'), keyboardType: TextInputType.number),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final start = int.tryParse(startCtrl.text) ?? 0;
              final count = int.tryParse(countCtrl.text) ?? 100;
              Navigator.pop(ctx);
              _pen.requestOfflineDataWithRange(start, count);
              _addLog('Offline range: start=$start count=$count');
            },
            child: const Text('Request'),
          ),
        ],
      ),
    );
  }

  void _showPowerBothDialog() {
    final pdCtrl = TextEditingController(text: '30');
    final sbCtrl = TextEditingController(text: '10');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Set Power-down & Standby'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: pdCtrl, decoration: const InputDecoration(labelText: 'Power-down (minutes)'), keyboardType: TextInputType.number),
            TextField(controller: sbCtrl, decoration: const InputDecoration(labelText: 'Standby (seconds)'), keyboardType: TextInputType.number),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final pd = int.tryParse(pdCtrl.text) ?? 30;
              final sb = int.tryParse(sbCtrl.text) ?? 10;
              Navigator.pop(ctx);
              _pen.setPowerDownAndStandbyTime(pd, sb);
              _addLog('Power-down=$pd min, standby=$sb s');
            },
            child: const Text('Set'),
          ),
        ],
      ),
    );
  }

  void _showOfflineSectionDialog() {
    final ctrl = TextEditingController(text: '{"key":"value"}');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Set Offline Section Info (JSON)'),
        content: TextField(
          controller: ctrl,
          maxLines: 4,
          decoration: const InputDecoration(hintText: '{"key":"value"}'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final jsonStr = ctrl.text.trim();
              Navigator.pop(ctx);
              final mac = await _pen.getConnectedDevice();
              try {
                // minimal JSON validation
                final Map<String, dynamic> parsed = {};
                _pen.setOfflineSectionInfo(mac, parsed);
                _addLog('Set offline section: $jsonStr');
              } catch (e) {
                _addLog('Invalid JSON: $e');
              }
            },
            child: const Text('Set'),
          ),
        ],
      ),
    );
  }

  void _showOtaFilePicker() {
    _addLog('OTA: Select a .bin file using a file picker plugin. Calling requestOTAWriteStart for demo.');
    // In a real integration add file_picker dependency and pass the bytes:
    // final result = await FilePicker.platform.pickFiles(type: FileType.any);
    // if (result != null) {
    //   final bytes = await File(result.files.single.path!).readAsBytes();
    //   await _pen.sendOtaFile(bytes);
    // }
    _pen.setWorkingModeOTA();
    _addLog('Set to OTA mode. Load firmware file to continue.');
  }

  // ── Build ──────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final isConnected = _state == PenConnectionState.connected;
    final isConnecting = _state == PenConnectionState.connecting;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AFPen Demo'),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: _handleMenu,
            itemBuilder: (_) => [
              _menuHeader('Offline Data'),
              _item('offline_available_cnt', 'getOfflineAvailableCnt'),
              _item('sync_all_offline', 'Sync all offline data'),
              _item('offline_range', 'Request offline range'),
              _item('offline_info', 'requestOfflineDataInfo'),
              _item('delete_offline', 'requestDeleteOfflineData'),
              const PopupMenuDivider(),
              _menuHeader('Device Info'),
              _item('get_status', 'Get pen status'),
              _item('get_connected', 'getConnectedDevice'),
              _item('get_fw', 'Get FW version'),
              _item('get_battery', 'Get battery'),
              _item('get_rssi', 'Get RSSI'),
              _item('flash_capacity', 'GetFlashCapacity'),
              _item('flash_used', 'GetFlashUsedAmount'),
              const PopupMenuDivider(),
              _menuHeader('Offline Section'),
              _item('req_offline_section', 'requestOfflineSectionInfo'),
              _item('set_offline_section', 'setOfflineSectionInfo'),
              const PopupMenuDivider(),
              _menuHeader('Working Mode'),
              _item('mode_ota', 'requestSetWorkingModeOTA'),
              _item('mode_normal', 'requestSetWorkingModeNormal'),
              _item('mode_calib', 'change to calib mode'),
              _item('start_calib', 'start calib'),
              const PopupMenuDivider(),
              _menuHeader('OTA Update'),
              _item('send_ota_file', 'sendOTAFile'),
              _item('ota_write_start', 'requestOTAWriteStart'),
              _item('ota_upgrade_start', 'requestOTAUpgradeStart'),
              const PopupMenuDivider(),
              _menuHeader('Power'),
              _item('get_power', 'Get power setting'),
              _item('set_power_down', 'Set power-down time'),
              _item('set_standby', 'Set standby time'),
              _item('set_power_both', 'Set power-down & standby'),
              const PopupMenuDivider(),
              _menuHeader('Grip'),
              _item('get_grip', 'requestGetPenGripNotify'),
              const PopupMenuDivider(),
              _item('disconnect', 'Disconnect'),
              _item('clear', 'Clear canvas'),
            ],
          ),
          IconButton(icon: const Icon(Icons.settings), onPressed: _openSettings, tooltip: 'Settings'),
        ],
      ),
      body: Column(
        children: [
          _buildStatusBar(isConnected, isConnecting),
          if (_otaStatus.isNotEmpty) _buildOtaBar(),
          if (isConnected && _syncTotal > 0 && _syncProgress < _syncTotal)
            _buildSyncBar(),
          _buildToolbar(),
          Expanded(
            flex: 3,
            child: Container(
              margin: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: Colors.grey.shade300),
                borderRadius: BorderRadius.circular(8),
                boxShadow: [BoxShadow(color: Colors.grey.shade200, blurRadius: 4)],
              ),
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: DrawingCanvas(
                      key: _canvasKey,
                      paperWidth: _paperSize.width,
                      paperHeight: _paperSize.height,
                      usePressure: _usePressure,
                      lineLevel: _lineLevel,
                      color: _penColor,
                    ),
                  ),
                  // Page navigator — bottom-centre
                  Positioned(
                    bottom: 8,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: _canvasKey.currentState != null
                          ? PageNavigatorOverlay(canvasState: _canvasKey.currentState!)
                          : _pageChip(),
                    ),
                  ),
                  // Paper label — bottom-right
                  Positioned(
                    right: 8, bottom: 8,
                    child: Text(
                      _paperLabel,
                      style: TextStyle(fontSize: 10, color: Colors.grey.shade400),
                    ),
                  ),
                ],
              ),
            ),
          ),
          _buildBottomBar(),
        ],
      ),
    );
  }

  // ── Bottom bar — color swatches + mic ─────────────────────────────
  Widget _buildBottomBar() {
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Row(
        children: [
          ..._colorOptions.map((c) => Padding(
                padding: const EdgeInsets.only(right: 12),
                child: _colorSwatch(c),
              )),
          const Spacer(),
          _buildMicButton(),
        ],
      ),
    );
  }

  Widget _colorSwatch(Color c) {
    final selected = _penColor == c;
    return GestureDetector(
      onTap: () {
        setState(() => _penColor = c);
        _pen.setCurrentColor(c);
        _addLog('Ink color set to $c');
      },
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: c,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? Colors.blueAccent : Colors.grey.shade400,
            width: selected ? 3 : 1,
          ),
        ),
      ),
    );
  }

  // Shares _handlePenAction with the printed paper zones, so the button and
  // the paper always agree on what "start/pause/stop" means.
  Widget _buildMicButton() {
    late IconData icon;
    late Color color;
    late String tooltip;
    switch (_recordState) {
      case RecordState.record:
        icon = Icons.pause;
        color = Colors.red;
        tooltip = 'Recording — tap to pause, long-press to stop';
      case RecordState.pause:
        icon = Icons.mic;
        color = Colors.orange;
        tooltip = 'Paused — tap to resume, long-press to stop';
      default:
        icon = Icons.mic_none;
        color = Colors.grey.shade700;
        tooltip = 'Tap to start recording';
    }

    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () {
          switch (_recordState) {
            case RecordState.stop:
              _handlePenAction(PenAction.startRecording);
            case RecordState.record:
              _handlePenAction(PenAction.pauseRecording);
            case RecordState.pause:
              _handlePenAction(PenAction.startRecording);
          }
        },
        onLongPress: () {
          if (_recordState != RecordState.stop) {
            _handlePenAction(PenAction.stopRecording);
          }
        },
        child: CircleAvatar(
          radius: 18,
          backgroundColor: color.withOpacity(0.15),
          child: Icon(icon, color: color),
        ),
      ),
    );
  }

  // Fallback chip shown before the canvas state is mounted
  Widget _pageChip() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: Colors.black.withOpacity(0.45),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      'Page $_currentPage',
      style: const TextStyle(color: Colors.white, fontSize: 11),
    ),
  );

  // ── Sub-widgets ────────────────────────────────────────────────────
  Widget _buildStatusBar(bool isConnected, bool isConnecting) {
    Color color;
    String label;
    IconData icon;

    if (isConnected) {
      color = Colors.green;
      label = _connectedDevice.isNotEmpty ? 'Connected: $_connectedDevice' : 'Connected';
      icon = Icons.bluetooth_connected;
    } else if (isConnecting) {
      color = Colors.orange;
      label = 'Connecting...';
      icon = Icons.bluetooth_searching;
    } else {
      color = Colors.red;
      label = 'Disconnected';
      icon = Icons.bluetooth_disabled;
    }

    return Container(
      color: color.withOpacity(0.08),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13)),
                if (isConnected)
                  Text(
                    [
                      if (_firmware.isNotEmpty) 'FW: $_firmware',
                      if (_battery >= 0) 'Bat: $_battery%${_chargeStatus > 0 ? " ⚡" : ""}',
                      if (_rssi != 0) 'RSSI: $_rssi',
                      'Pg: $_currentPage',
                      if (_gripStyle != PenGripStyle.unknown) 'Grip: ${_gripStyle.name}',
                    ].join('   '),
                    style: const TextStyle(fontSize: 10, color: Colors.black54),
                  ),
              ],
            ),
          ),
          isConnected
              ? TextButton(
                  onPressed: _pen.disconnect,
                  style: TextButton.styleFrom(foregroundColor: Colors.red, padding: EdgeInsets.zero),
                  child: const Text('Disconnect', style: TextStyle(fontSize: 12)),
                )
              : ElevatedButton.icon(
                  onPressed: isConnecting ? null : _openDeviceList,
                  icon: const Icon(Icons.bluetooth, size: 14),
                  label: Text(isConnecting ? 'Connecting...' : 'Connect', style: const TextStyle(fontSize: 12)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1565C0),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    minimumSize: Size.zero,
                  ),
                ),
        ],
      ),
    );
  }

  Widget _buildOtaBar() {
    return Container(
      color: Colors.purple.shade50,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          const Icon(Icons.system_update, size: 14, color: Colors.purple),
          const SizedBox(width: 6),
          Expanded(child: Text('OTA: $_otaStatus', style: const TextStyle(fontSize: 12, color: Colors.purple))),
          if (_otaProgress > 0 && _otaProgress < 100)
            SizedBox(
              width: 60,
              child: LinearProgressIndicator(value: _otaProgress / 100, color: Colors.purple),
            ),
        ],
      ),
    );
  }

  Widget _buildSyncBar() {
    final pct = _syncTotal > 0 ? _syncProgress / _syncTotal : 0.0;
    return Container(
      color: Colors.blue.shade50,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          const Icon(Icons.sync, size: 14, color: Colors.blue),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Syncing offline data: $_syncProgress/$_syncTotal',
                    style: const TextStyle(fontSize: 11, color: Colors.blue)),
                LinearProgressIndicator(value: pct.clamp(0.0, 1.0), color: Colors.blue),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Row(
        children: [
          Tooltip(
            message: 'Current ink color',
            child: Container(
              width: 16,
              height: 16,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: _penColor,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.grey.shade400),
              ),
            ),
          ),
          if (_recordState != RecordState.stop)
            Tooltip(
              message: _recordState == RecordState.record ? 'Recording' : 'Recording paused',
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(
                  Icons.fiber_manual_record,
                  size: 14,
                  color: _recordState == RecordState.record ? Colors.red : Colors.orange,
                ),
              ),
            ),
          const Text('W:', style: TextStyle(fontSize: 11)),
          Expanded(
            child: Slider(
              value: _lineLevel.toDouble(),
              min: 1,
              max: 5,
              divisions: 4,
              label: 'L$_lineLevel',
              onChanged: (v) {
                setState(() => _lineLevel = v.round());
                _pen.setCurrentLineLevel(_lineLevel);
              },
            ),
          ),
          ToggleButtons(
            borderRadius: BorderRadius.circular(6),
            constraints: const BoxConstraints(minWidth: 38, minHeight: 28),
            isSelected: [_usePressure, !_usePressure],
            onPressed: (i) => setState(() => _usePressure = i == 0),
            children: const [
              Tooltip(message: 'Pressure', child: Icon(Icons.brush, size: 16)),
              Tooltip(message: 'Flat', child: Icon(Icons.horizontal_rule, size: 16)),
            ],
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: 'Jitter filter',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Jitter', style: TextStyle(fontSize: 11)),
                Switch(
                  value: _jitter,
                  onChanged: (v) {
                    setState(() => _jitter = v);
                    _pen.enableJitter(v);
                    _addLog('Jitter: ${v ? "on" : "off"}');
                  },
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 18),
            tooltip: 'Clear canvas',
            padding: EdgeInsets.zero,
            onPressed: () {
              _canvasKey.currentState?.clear();
              _addLog('Canvas cleared');
            },
          ),
        ],
      ),
    );
  }

  // ── Menu helpers ───────────────────────────────────────────────────
  PopupMenuItem<String> _item(String value, String label) =>
      PopupMenuItem(value: value, child: Text(label, style: const TextStyle(fontSize: 13)));

  PopupMenuItem<String> _menuHeader(String label) => PopupMenuItem(
    enabled: false,
    height: 28,
    child: Text(label.toUpperCase(),
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey)),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Settings bottom sheet (mirrors SettingsActivity)
// ─────────────────────────────────────────────────────────────────────────────
class _SettingsSheet extends StatefulWidget {
  final String paperLabel;
  final int lineLevel;
  final bool usePressure;
  final bool jitter;
  final bool showDotLog;
  final void Function(String, PaperSize) onPaperSize;
  final void Function(int) onLineLevel;
  final void Function(bool) onPressure;
  final void Function(bool) onJitter;
  final void Function(bool) onDotLog;

  const _SettingsSheet({
    required this.paperLabel,
    required this.lineLevel,
    required this.usePressure,
    required this.jitter,
    required this.showDotLog,
    required this.onPaperSize,
    required this.onLineLevel,
    required this.onPressure,
    required this.onJitter,
    required this.onDotLog,
  });

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  late String _paperLabel;
  late int _lineLevel;
  late bool _usePressure;
  late bool _jitter;
  late bool _showDotLog;

  final _papers = {
    'A4': PaperSize.a4,
    'A5': PaperSize.a5,
    'A6': PaperSize.a6,
    'B4': PaperSize.b4,
    'B5': PaperSize.b5,
  };

  @override
  void initState() {
    super.initState();
    _paperLabel = widget.paperLabel;
    _lineLevel = widget.lineLevel;
    _usePressure = widget.usePressure;
    _jitter = widget.jitter;
    _showDotLog = widget.showDotLog;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Settings', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),

          const Text('Paper Size', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: _papers.entries.map((e) => ChoiceChip(
              label: Text(e.key),
              selected: _paperLabel == e.key,
              onSelected: (_) {
                setState(() => _paperLabel = e.key);
                widget.onPaperSize(e.key, e.value);
              },
            )).toList(),
          ),
          const SizedBox(height: 16),

          Row(children: [
            const Text('Line Width Level', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(width: 8),
            Text('L$_lineLevel (${_px(_lineLevel).toStringAsFixed(0)}px)',
                style: const TextStyle(color: Colors.blue)),
          ]),
          Slider(
            value: _lineLevel.toDouble(),
            min: 1,
            max: 5,
            divisions: 4,
            label: 'L$_lineLevel',
            onChanged: (v) {
              setState(() => _lineLevel = v.round());
              widget.onLineLevel(_lineLevel);
            },
          ),
          const SizedBox(height: 4),

          SwitchListTile(
            title: const Text('Pressure-sensitive stroke'),
            subtitle: const Text('Fill mode (matches AFStrokeBuilder)'),
            value: _usePressure,
            onChanged: (v) {
              setState(() => _usePressure = v);
              widget.onPressure(v);
            },
          ),
          SwitchListTile(
            title: const Text('Jitter filter (SDK)'),
            value: _jitter,
            onChanged: (v) {
              setState(() => _jitter = v);
              widget.onJitter(v);
            },
          ),
          SwitchListTile(
            title: const Text('Show dot log'),
            subtitle: const Text('X/Y/type/pressure in log panel'),
            value: _showDotLog,
            onChanged: (v) {
              setState(() => _showDotLog = v);
              widget.onDotLog(v);
            },
          ),
        ],
      ),
    );
  }

  double _px(int level) {
    switch (level) {
      case 1: return 4;
      case 2: return 5;
      case 3: return 6;
      case 4: return 8;
      case 5: return 10;
      default: return 6;
    }
  }
}
