# af_pen_flutter

Flutter plugin for the **AFPen Smart Pen SDK** (Android). Wraps the native `afpensdk-internal-release.aar` via Method Channels and Event Channels.

---

## Platform Support

| Android | iOS |
|---------|-----|
| ✅ Min SDK 21 | ❌ |

---

## Installation

In your `pubspec.yaml`:

```yaml
dependencies:
  af_pen_flutter:
    path: ../AFPenFlutter   # adjust path as needed
```

Copy `afpensdk-internal-release.aar` into your app's `android/app/libs/` folder and add to your `build.gradle.kts`:

```kotlin
dependencies {
    implementation(fileTree(mapOf("dir" to "libs", "include" to listOf("*.aar", "*.jar"))))
}
```

---

## Quick Start

```dart
import 'package:af_pen_flutter/af_pen_flutter.dart';

final pen = AfPenController.instance;

// 1. Initialize once at app startup
await pen.initialize();

// 2. Listen for dots (real-time drawing)
pen.dotStream.listen((dot) {
  print('x=${dot.x} y=${dot.y} pressure=${dot.pressure} type=${dot.type}');
});

// 3. Listen for events (connection, battery, etc.)
pen.eventStream.listen((event) {
  print('${event.type}: ${event.data}');
});

// 4. Listen for scanned BLE devices
pen.scanStream.listen((device) {
  print('Found: ${device.name}  ${device.address}  ${device.rssi} dBm');
});

// 5. Scan → Connect → Use
await pen.startScan();
await pen.connect('AA:BB:CC:DD:EE:FF');
```

---

## AfPenController API

All methods are available on the singleton `AfPenController.instance`.

---

### Streams

| Stream | Type | Description |
|--------|------|-------------|
| `dotStream` | `Stream<AfDot>` | Real-time pen dots while writing. Fires on every point the pen reports (~200 Hz). Also fires during offline data sync. |
| `eventStream` | `Stream<PenEvent>` | All SDK events — connection state changes, battery, firmware, offline sync progress, OTA progress, power settings, grip style, working mode, etc. |
| `scanStream` | `Stream<PenDevice>` | BLE devices found during a scan. Each device appears as it is discovered. |

---

### Initialization

| Method | Returns | Description |
|--------|---------|-------------|
| `initialize()` | `Future<void>` | **Must be called once** at app startup (before any other method). Sets up the SDK singleton, registers all listeners, and starts tracking connection state internally. |

---

### Scanning

| Method | Returns | Description |
|--------|---------|-------------|
| `startScan()` | `Future<void>` | Start BLE scan. Discovered pens appear in `scanStream`. Scan runs until you call `stopScan()` or connect. |
| `stopScan()` | `Future<void>` | Stop the active BLE scan. Call this when you no longer need scan results or when the user has selected a device. |

---

### Connection

| Method | Returns | Description |
|--------|---------|-------------|
| `connect(address)` | `Future<bool>` | Connect to a pen by its BLE MAC address (e.g., `"AA:BB:CC:DD:EE:FF"`). Returns `true` if the connection request was accepted. Wait for `PEN_CONNECTION_SUCCESS` event for full confirmation. |
| `disconnect()` | `Future<void>` | Disconnect from the currently connected pen. Fires `PEN_DISCONNECTED` event. |
| `getPenStatus()` | `Future<int>` | Returns raw pen status integer. **4 = fully connected and streaming.** Other values: 0 = idle, 2 = connecting. |
| `getConnectedDevice()` | `Future<String>` | Returns the MAC address of the currently connected pen, or empty string if not connected. |
| `getSdkVersion()` | `Future<String>` | Returns the AFPen SDK version string. |

---

### Device Info

| Method | Returns | Description |
|--------|---------|-------------|
| `requestBattery()` | `Future<void>` | Request battery level from pen. Listen for `PEN_BATTERY` event → `event.battery` (0–100%) and `event.chargeStatus`. |
| `requestFirmwareVersion()` | `Future<void>` | Request firmware version. Listen for `PEN_FIRMWARE` event → `event.firmwareVersion` (e.g., `"33LC 2025-04-14"`). |
| `getFirmwareVersion()` | `Future<String>` | Synchronously read the cached firmware version string (available after first `requestFirmwareVersion()` call). |
| `requestRssi()` | `Future<void>` | Request current BLE signal strength. Listen for `PEN_RSSI` event → `event.rssi` (dBm, e.g., `-65`). |

---

### Offline Data

Offline data = dots recorded by the pen when it was not connected to a device (pen has internal flash memory).

| Method | Returns | Description |
|--------|---------|-------------|
| `getOfflineAvailableCount()` | `Future<int>` | Returns the number of offline dot records stored in pen flash. |
| `requestOfflineDataInfo()` | `Future<void>` | Request offline data summary. Fires `PEN_OFFLINE_INFO` event → `event.offlineCount`. |
| `requestAllOfflineData()` | `Future<void>` | Download **all** offline dots from the pen. Dots arrive in `dotStream`. Progress events fire as `OFFLINE_PROGRESS` (→ `event.syncProgress`, `event.syncTotal`). Fires `OFFLINE_DONE` when complete. |
| `requestOfflineDataWithRange(start, count)` | `Future<bool>` | Download a specific range of offline dots. `start` = starting offset index, `count` = number of dots to retrieve. Returns `true` if accepted. Dots arrive in `dotStream`. |
| `requestDeleteOfflineData()` | `Future<void>` | Delete all offline data from pen flash memory. Fires `OFFLINE_DELETED` event on completion. |
| `getFlashCapacity()` | `Future<int>` | Returns total pen flash size in bytes. |
| `getFlashUsedAmount()` | `Future<void>` | Request how many bytes of flash are in use. Fires `PEN_FLASH_USED` event → `event.flashUsed`. |

---

### Offline Section Info

Section info is metadata stored alongside offline data (e.g., notebook/page mapping JSON).

| Method | Returns | Description |
|--------|---------|-------------|
| `requestOfflineSectionInfo(macAddress)` | `Future<void>` | Fetch offline section metadata for the given pen MAC address. Fires `PEN_OFFLINE_SECTION_INFO` event → `event.offlineSectionJson`. |
| `setOfflineSectionInfo(macAddress, json)` | `Future<void>` | Write offline section metadata. `json` is a `Map<String, dynamic>`. Fires `PEN_OFFLINE_SECTION_SET` event on completion. |

---

### Paper Size

Paper size tells the SDK how large the physical paper is so it can correctly map raw pen coordinates to your canvas.

| Method | Returns | Description |
|--------|---------|-------------|
| `setPaperSize(PaperSize)` | `Future<void>` | Set paper size in **pen units** (raw dot-coordinate space). Use the `PaperSize` constants. |
| `setPaperSizeMillimeter(PaperSize)` | `Future<void>` | Set paper size in **millimetres**. The plugin automatically converts mm → pen units (÷ 25.4 × 600). |

**PaperSize constants:**

```dart
PaperSize.a4   // 4970 × 7040 units
PaperSize.a5   // 3496 × 4961 units  ← default
PaperSize.a6   // 2480 × 3496 units
PaperSize.b4   // 6070 × 8598 units
PaperSize.b5   // 4299 × 6070 units
PaperSize.fromMm(widthMm, heightMm)   // custom
```

---

### Drawing Settings

| Method | Returns | Description |
|--------|---------|-------------|
| `enableJitter(bool)` | `Future<void>` | Enable (`true`) or disable (`false`) the SDK-level jitter/noise filter. When enabled, the SDK smooths out tiny hand tremors before sending dots. |

---

### Power Management

| Method | Returns | Description |
|--------|---------|-------------|
| `requestPowerSettings()` | `Future<void>` | Fetch current power settings from pen. Fires `PEN_POWER_SETTINGS` event → `event.powerDownMinutes`, `event.standbySeconds`. |
| `setPowerDownTime(minutes)` | `Future<void>` | Set how many minutes of inactivity before the pen powers off completely. |
| `setStandbyTime(seconds)` | `Future<void>` | Set how many seconds of inactivity before the pen enters standby (sleep) mode. |
| `setPowerDownAndStandbyTime(powerDownMinutes, standbySeconds)` | `Future<void>` | Set both power-down and standby times in a single command. More efficient than two separate calls. |

---

### Grip Detection

| Method | Returns | Description |
|--------|---------|-------------|
| `enableGripNotify(bool)` | `Future<void>` | Enable or disable grip orientation detection. When enabled, the pen reports whether it is held normally or in reverse. |
| `requestGripStyle()` | `Future<void>` | Request current grip orientation. Fires `PEN_GRIP_STYLE` event → `event.gripStyle` (`PenGripStyle.normal` or `PenGripStyle.reverse`). |

---

### Working Mode

| Method | Returns | Description |
|--------|---------|-------------|
| `setWorkingModeNormal()` | `Future<void>` | Switch pen to **normal writing mode** (default). Pen streams dots in real time. |
| `setWorkingModeOTA()` | `Future<void>` | Switch pen to **OTA firmware update mode**. Pen stops writing and waits for firmware data. Call this before `sendOtaFile()`. |
| `setWorkingModeCalib()` | `Future<void>` | Switch pen to **calibration mode**. Used for factory/field calibration of pen sensors. |
| `startCalibration()` | `Future<void>` | Begin the calibration sequence (call after `setWorkingModeCalib()`). |

---

### OTA Firmware Update

Full flow: `setWorkingModeOTA()` → `sendOtaFile(bytes)` → SDK auto-calls `requestOtaWriteStart()` on `OTA_WRITE_READY` → `requestOtaUpgradeStart()` → monitor `OTA_FW_PROGRESS` → `OTA_WRITE_DONE`.

| Method | Returns | Description |
|--------|---------|-------------|
| `sendOtaFile(bytes)` | `Future<void>` | Send the firmware binary to the pen. `bytes` is a `List<int>` (read from a `.bin` file). The SDK will fire `OTA_WRITE_READY` when it is ready to begin writing. |
| `requestOtaWriteStart()` | `Future<void>` | Begin writing firmware to pen flash. Normally called automatically by the plugin when `OTA_WRITE_READY` fires. Only call manually if you need custom control. |
| `requestOtaUpgradeStart()` | `Future<void>` | After write is complete (`OTA_WRITE_DONE`), call this to start the actual firmware upgrade/reboot. |

---

## PenEvent Types

All events arrive on `eventStream` as `PenEvent` objects with a `.type` string and `.data` map.

### Connection Events

| `event.type` | Meaning | Useful fields |
|--------------|---------|---------------|
| `PEN_CONNECTION_TRY` | SDK is attempting to reach the pen | — |
| `PEN_CONNECTING` | BLE connection in progress | — |
| `PEN_CONNECTION_SUCCESS` | Pen fully connected and ready | — |
| `PEN_CONNECTION_FAILURE` | Connection attempt failed | `event.data['failureReason']` (int) |
| `PEN_CONNECTION_TIMEOUT` | Connection attempt timed out | — |
| `PEN_DISCONNECTING` | Disconnection in progress | — |
| `PEN_DISCONNECTED` | Pen is disconnected | — |

### Device Info Events

| `event.type` | Meaning | Useful fields |
|--------------|---------|---------------|
| `PEN_BATTERY` | Battery info received | `event.battery` (0–100), `event.chargeStatus` (0=discharging, 1=charging) |
| `PEN_FIRMWARE` | Firmware version received | `event.firmwareVersion` (String) |
| `PEN_RSSI` | Signal strength received | `event.rssi` (dBm, negative int) |

### Offline Data Events

| `event.type` | Meaning | Useful fields |
|--------------|---------|---------------|
| `PEN_OFFLINE_INFO` | Offline dot count received | `event.offlineCount` (int) |
| `OFFLINE_PROGRESS` | Sync progress update | `event.syncProgress`, `event.syncTotal` |
| `OFFLINE_DONE` | All offline data synced | — |
| `OFFLINE_DELETED` | Offline data deleted from pen | — |
| `PEN_FLASH_USED` | Flash usage received | `event.flashUsed` (bytes) |
| `PEN_OFFLINE_SECTION_INFO` | Section metadata received | `event.offlineSectionJson` (String) |
| `PEN_OFFLINE_SECTION_SET` | Section metadata written | — |

### Power Events

| `event.type` | Meaning | Useful fields |
|--------------|---------|---------------|
| `PEN_POWER_SETTINGS` | Power settings received | `event.powerDownMinutes`, `event.standbySeconds` |
| `PEN_POWER_DOWN_SET` | Power-down time was set | — |
| `PEN_STANDBY_SET` | Standby time was set | — |

### Grip & Mode Events

| `event.type` | Meaning | Useful fields |
|--------------|---------|---------------|
| `PEN_GRIP_STYLE` | Grip orientation received | `event.gripStyle` → `PenGripStyle.normal` / `.reverse` / `.unknown` |
| `PEN_WORKING_MODE` | Working mode changed | `event.workingMode` (int) |

### OTA Events

| `event.type` | Meaning | Useful fields |
|--------------|---------|---------------|
| `OTA_WRITE_READY` | Pen ready to receive firmware | — (plugin auto-starts write) |
| `OTA_WRITE_PROGRESS` | Firmware write progress | `event.otaProgress` (0–100) |
| `OTA_WRITE_DONE` | Firmware write complete | — |
| `OTA_FW_PROGRESS` | Firmware upgrade progress | `event.otaProgress` (0–100) |
| `OTA_MODE_CHANGED` | Working mode changed (OTA flow) | — |
| `OTA_ERROR` | OTA error occurred | `event.otaStatus` (int) |

---

## AfDot Model

Each dot received in `dotStream`:

| Field | Type | Description |
|-------|------|-------------|
| `type` | `int` | `1` = pen down, `2` = pen up, `0` = hover |
| `x` | `double` | X coordinate in paper units |
| `y` | `double` | Y coordinate in paper units |
| `pressure` | `int` | Pen pressure (0–2047) |
| `page` | `int` | Page number on the physical notebook |
| `bookNo` | `int` | Notebook/book identifier |
| `bookWidth` | `double` | Paper width (pen units) for this dot |
| `bookHeight` | `double` | Paper height (pen units) for this dot |

**Convenience getters:**
```dart
dot.isPenDown  // type == 1
dot.isPenUp    // type == 2
dot.isHover    // type == 0
```

---

## PenDevice Model

Each device found in `scanStream`:

| Field | Type | Description |
|-------|------|-------------|
| `address` | `String` | BLE MAC address (e.g., `"60BP-C06000029DD2"`) |
| `name` | `String` | Device name (e.g., `"AFPen-xxxx"`) |
| `rssi` | `int` | Signal strength in dBm (stronger = closer to 0, e.g., `-55` is strong) |

---

## Permissions (Android)

Add to your `AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.BLUETOOTH" />
<uses-permission android:name="android.permission.BLUETOOTH_ADMIN" />
<uses-permission android:name="android.permission.BLUETOOTH_SCAN"
    android:usesPermissionFlags="neverForLocation" />
<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
```

Request at runtime using `permission_handler`:

```dart
await [
  Permission.bluetooth,
  Permission.bluetoothScan,
  Permission.bluetoothConnect,
  Permission.locationWhenInUse,
].request();
```

---

## Complete Usage Example

```dart
final pen = AfPenController.instance;
await pen.initialize();

// Request permissions first
await [Permission.bluetoothScan, Permission.bluetoothConnect,
       Permission.locationWhenInUse].request();

// Listen for dots → draw on canvas
pen.dotStream.listen((dot) {
  canvasKey.currentState?.addDot(dot);
});

// Listen for all events
pen.eventStream.listen((event) {
  switch (event.type) {
    case 'PEN_CONNECTION_SUCCESS':
      print('Connected!');
      pen.requestBattery();
      pen.requestFirmwareVersion();
      pen.setPaperSize(PaperSize.a5);
    case 'PEN_BATTERY':
      print('Battery: ${event.battery}%');
    case 'PEN_FIRMWARE':
      print('FW: ${event.firmwareVersion}');
    case 'OFFLINE_PROGRESS':
      print('Sync: ${event.syncProgress}/${event.syncTotal}');
    case 'OFFLINE_DONE':
      print('Sync complete!');
  }
});

// Scan and connect
pen.scanStream.listen((device) async {
  await pen.stopScan();
  await pen.connect(device.address);
});
await pen.startScan();
```
