import 'dart:async';
import 'package:flutter/material.dart';
import 'package:af_pen_flutter/af_pen_flutter.dart';

class DeviceListScreen extends StatefulWidget {
  const DeviceListScreen({super.key});

  @override
  State<DeviceListScreen> createState() => _DeviceListScreenState();
}

class _DeviceListScreenState extends State<DeviceListScreen> {
  final _controller = AfPenController.instance;
  final List<PenDevice> _devices = [];
  bool _isScanning = false;
  StreamSubscription<PenDevice>? _scanSub;
  String? _connectingAddress;

  @override
  void initState() {
    super.initState();
    _startScan();
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _controller.stopScan();
    super.dispose();
  }

  void _startScan() {
    print('[DeviceListScreen] _startScan() called');
    _devices.clear();
    _isScanning = true;
    setState(() {});

    _scanSub?.cancel();
    _scanSub = _controller.scanStream.listen(
      (device) {
        print('[DeviceListScreen] scanStream onData: name=${device.name} address=${device.address} rssi=${device.rssi}');
        setState(() {
          final idx = _devices.indexWhere((d) => d.address == device.address);
          if (idx >= 0) {
            _devices[idx] = device;
          } else {
            _devices.add(device);
          }
        });
      },
      onError: (e) => print('[DeviceListScreen] scanStream onError: $e'),
      onDone: () => print('[DeviceListScreen] scanStream onDone'),
    );
    print('[DeviceListScreen] scanStream listener attached — calling startScan');

    _controller.startScan();

    Future.delayed(const Duration(seconds: 15), () {
      if (mounted && _isScanning) {
        print('[DeviceListScreen] 15s timeout — stopping scan. Devices found: ${_devices.length}');
        _controller.stopScan();
        setState(() => _isScanning = false);
      }
    });
  }

  Future<void> _connect(PenDevice device) async {
    setState(() => _connectingAddress = device.address);
    _controller.stopScan();
    _scanSub?.cancel();

    final ok = await _controller.connect(device.address);
    if (mounted) {
      if (ok) {
        Navigator.pop(context, device);
      } else {
        setState(() => _connectingAddress = null);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Connection failed')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Select AFPen Device'),
        actions: [
          if (_isScanning)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: _startScan,
              tooltip: 'Rescan',
            ),
        ],
      ),
      body: _devices.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.bluetooth_searching, size: 64, color: Colors.blue),
                  const SizedBox(height: 16),
                  Text(
                    _isScanning ? 'Scanning for devices...' : 'No devices found',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (!_isScanning) ...[
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      onPressed: _startScan,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Scan Again'),
                    ),
                  ],
                ],
              ),
            )
          : ListView.builder(
              itemCount: _devices.length,
              itemBuilder: (context, index) {
                final device = _devices[index];
                final isConnecting = _connectingAddress == device.address;
                return ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFF1565C0),
                    child: Icon(Icons.edit, color: Colors.white, size: 20),
                  ),
                  title: Text(
                    device.name.isNotEmpty ? device.name : 'Unknown Device',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(device.address),
                  trailing: isConnecting
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.signal_cellular_alt,
                              size: 16,
                              color: _rssiColor(device.rssi),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${device.rssi} dBm',
                              style: TextStyle(
                                fontSize: 12,
                                color: _rssiColor(device.rssi),
                              ),
                            ),
                          ],
                        ),
                  onTap: isConnecting ? null : () => _connect(device),
                );
              },
            ),
    );
  }

  Color _rssiColor(int rssi) {
    if (rssi >= -60) return Colors.green;
    if (rssi >= -80) return Colors.orange;
    return Colors.red;
  }
}
