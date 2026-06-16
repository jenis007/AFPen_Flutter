#import "AfPenFlutterPlugin.h"
#import <AFPenSDK/AFPenSDK.h>
#import <CoreBluetooth/CoreBluetooth.h>
#import <objc/message.h>

// ─── Channel names ────────────────────────────────────────────────────────────
static NSString *const kMethodChannel = @"af_pen_flutter";
static NSString *const kDotChannel    = @"af_pen_flutter/dots";
static NSString *const kEventChannel  = @"af_pen_flutter/events";
static NSString *const kScanChannel   = @"af_pen_flutter/scan";

// Known AFPen device name prefixes
static BOOL IsAFPenDevice(NSString *name) {
    if (name.length == 0) return NO;
    NSArray *prefixes = @[@"60BP", @"AFP", @"AF-", @"BT-AF", @"AFPEN", @"NeoSmartpen", @"Neo"];
    NSString *upper = name.uppercaseString;
    for (NSString *p in prefixes) {
        if ([upper hasPrefix:p.uppercaseString]) return YES;
    }
    return NO;
}

// ─── StreamHandler ────────────────────────────────────────────────────────────
@interface _AFStreamHandler : NSObject <FlutterStreamHandler>
@property (nonatomic, copy) void (^onListen)(FlutterEventSink sink);
@property (nonatomic, copy) void (^onCancel)(void);
@end
@implementation _AFStreamHandler
- (FlutterError *)onListenWithArguments:(id)arguments eventSink:(FlutterEventSink)events {
    if (self.onListen) self.onListen(events); return nil;
}
- (FlutterError *)onCancelWithArguments:(id)arguments {
    if (self.onCancel) self.onCancel(); return nil;
}
@end

// ─── Plugin ───────────────────────────────────────────────────────────────────
@interface AfPenFlutterPlugin ()
@property (nonatomic, strong) FlutterMethodChannel *methodChannel;
@property (nonatomic, strong) FlutterEventChannel  *dotEventChannel;
@property (nonatomic, strong) FlutterEventChannel  *eventEventChannel;
@property (nonatomic, strong) FlutterEventChannel  *scanEventChannel;

@property (nonatomic, copy) FlutterEventSink dotSink;
@property (nonatomic, copy) FlutterEventSink eventSink;
@property (nonatomic, copy) FlutterEventSink scanSink;

// Offline sync
@property (nonatomic, assign) NSInteger offlineSyncTotal;
@property (nonatomic, assign) NSInteger offlineSyncReceived;
@property (nonatomic, assign) BOOL      penIsDown;

// Our CBCentralManager for scan (no service-UUID filter, finds all devices)
@property (nonatomic, strong) CBCentralManager *cbManager;
@property (nonatomic, assign) BOOL              scanRequested;

// Peripheral cache: name → CBPeripheral
@property (nonatomic, strong) NSMutableDictionary<NSString*, CBPeripheral*> *peripheralsByName;

// Active connection state
@property (nonatomic, strong) CBPeripheral     *connectedPeripheral;
@property (nonatomic, copy)   NSString         *connectedName;
@property (nonatomic, strong) CBCharacteristic *txCharacteristic;
@property (nonatomic, strong) CBCharacteristic *rxCharacteristic;

// Whether the SDK took over the connection natively
@property (nonatomic, assign) BOOL sdkOwnsConnection;

// Whether setAFBLEDataDelegate: is available at runtime
@property (nonatomic, assign) BOOL bleBridgeActive;

// Handshake bookkeeping (per connection)
@property (nonatomic, assign) BOOL handshakePollStarted;
@property (nonatomic, assign) BOOL didDirectInject;
@end

@implementation AfPenFlutterPlugin

// ─── Registration ─────────────────────────────────────────────────────────────
+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
    AfPenFlutterPlugin *instance = [[AfPenFlutterPlugin alloc] init];
    instance.peripheralsByName  = [NSMutableDictionary dictionary];
    instance.sdkOwnsConnection  = NO;
    instance.bleBridgeActive    = NO;

    instance.methodChannel = [FlutterMethodChannel
        methodChannelWithName:kMethodChannel binaryMessenger:registrar.messenger];
    [registrar addMethodCallDelegate:instance channel:instance.methodChannel];

    __weak typeof(instance) weak = instance;

    _AFStreamHandler *dotH = [_AFStreamHandler new];
    dotH.onListen = ^(FlutterEventSink s) { weak.dotSink   = s; };
    dotH.onCancel  = ^{ weak.dotSink   = nil; };
    instance.dotEventChannel = [FlutterEventChannel eventChannelWithName:kDotChannel binaryMessenger:registrar.messenger];
    [instance.dotEventChannel setStreamHandler:dotH];

    _AFStreamHandler *evtH = [_AFStreamHandler new];
    evtH.onListen = ^(FlutterEventSink s) { weak.eventSink = s; };
    evtH.onCancel  = ^{ weak.eventSink = nil; };
    instance.eventEventChannel = [FlutterEventChannel eventChannelWithName:kEventChannel binaryMessenger:registrar.messenger];
    [instance.eventEventChannel setStreamHandler:evtH];

    _AFStreamHandler *scanH = [_AFStreamHandler new];
    scanH.onListen = ^(FlutterEventSink s) { weak.scanSink  = s; };
    scanH.onCancel  = ^{ weak.scanSink  = nil; };
    instance.scanEventChannel = [FlutterEventChannel eventChannelWithName:kScanChannel binaryMessenger:registrar.messenger];
    [instance.scanEventChannel setStreamHandler:scanH];

    NSLog(@"[AfPenFlutterPlugin] registered");
}

// ─── Method dispatcher ────────────────────────────────────────────────────────
- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
    AFPenCommManager *pen = [AFPenCommManager sharedInstance];
    NSString *method = call.method;
    NSLog(@"[AfPenFlutterPlugin] >> %@", method);

    // ── Initialize ────────────────────────────────────────────────────────────
    if ([method isEqualToString:@"initialize"]) {
        [pen setAFPenCommParserStrokeHandler:self];
        [pen setAFPenCommManagerNewPeripheral:self];
        [pen setAFOfflineDataDelegate:self];
        [pen setAFBLEUpdaterDelegate:self];

        // Try to set BLE data delegate via protocol cast (method is in protocol but not
        // in the public class header — it IS implemented in the binary at runtime).
        id<AFPenCommManagerProtocol> penProto = (id<AFPenCommManagerProtocol>)pen;
        if ([penProto respondsToSelector:@selector(setAFBLEDataDelegate:)]) {
            [penProto setAFBLEDataDelegate:self];
            self.bleBridgeActive = YES;
            NSLog(@"[AfPenFlutterPlugin] initialize: TX bridge ACTIVE (setAFBLEDataDelegate succeeded)");
        } else {
            NSLog(@"[AfPenFlutterPlugin] initialize: TX bridge INACTIVE (setAFBLEDataDelegate not available)");
        }
        result(nil);

    // ── Scan ──────────────────────────────────────────────────────────────────
    } else if ([method isEqualToString:@"startScan"]) {
        [self.peripheralsByName removeAllObjects];
        self.scanRequested = YES;

        if (!self.cbManager) {
            self.cbManager = [[CBCentralManager alloc] initWithDelegate:self queue:nil options:nil];
        } else if (self.cbManager.state == CBManagerStatePoweredOn) {
            [self _startCBScan];
        }
        result(@((int)AFPenCommManStartStatusSucceed));

    } else if ([method isEqualToString:@"stopScan"]) {
        self.scanRequested = NO;
        if (self.cbManager.state == CBManagerStatePoweredOn) [self.cbManager stopScan];
        result(nil);

    // ── Connect ───────────────────────────────────────────────────────────────
    } else if ([method isEqualToString:@"connect"]) {
        NSString *name = call.arguments[@"address"];
        NSLog(@"[AfPenFlutterPlugin] connect: '%@'", name);
        CBPeripheral *peripheral = self.peripheralsByName[name];
        if (!peripheral) {
            NSLog(@"[AfPenFlutterPlugin] connect: peripheral not found! Known=%@", self.peripheralsByName.allKeys);
            result(@NO);
            return;
        }
        self.sdkOwnsConnection    = NO;
        self.connectedName        = name;
        self.connectedPeripheral  = nil;
        self.txCharacteristic     = nil;
        self.rxCharacteristic     = nil;
        self.handshakePollStarted = NO;
        self.didDirectInject      = NO;

        // Always connect via our own CBCentralManager. The SDK's connect: routes
        // into its internal BabyBluetooth central, which never discovered the pen
        // (iOS service-UUID scan misses scan-response-only advertisers) and cannot
        // use a peripheral from a foreign central. After our connection completes
        // and characteristics are discovered, we inject the connected state into
        // the SDK so all its commands run over our link.
        [self emitEvent:@{ @"type": @"PEN_CONNECTING" }];
        [self.cbManager connectPeripheral:peripheral options:nil];
        result(@YES);

    // ── Disconnect ────────────────────────────────────────────────────────────
    } else if ([method isEqualToString:@"disconnect"]) {
        if (self.connectedPeripheral) {
            [self.cbManager cancelPeripheralConnection:self.connectedPeripheral];
        }
        result(nil);

    // ── Status ────────────────────────────────────────────────────────────────
    } else if ([method isEqualToString:@"getPenStatus"]) {
        // SDK status if it owns the connection, otherwise our own tracking
        if (self.sdkOwnsConnection) {
            result(@((int)[pen getConnectionStatus]));
        } else if (self.connectedPeripheral) {
            result(@((int)AFPenCommManPenConnectionStatusConnected));
        } else if (self.connectedName) {
            result(@((int)AFPenCommManPenConnectionStatusScanStarted));
        } else {
            result(@((int)AFPenCommManPenConnectionStatusNone));
        }

    } else if ([method isEqualToString:@"getConnectedDevice"]) {
        if (self.sdkOwnsConnection) {
            result([pen getConnectedDevice] ?: @"");
        } else {
            result(self.connectedName ?: @"");
        }

    } else if ([method isEqualToString:@"getSdkVersion"]) {
        result([pen getSDKVerStr] ?: @"");

    // ── Battery ───────────────────────────────────────────────────────────────
    } else if ([method isEqualToString:@"requestBattery"]) {
        NSLog(@"[AfPenFlutterPlugin] requestBattery | sdkOwns=%@", self.sdkOwnsConnection ? @"YES" : @"NO");
        __weak typeof(self) w = self;
        [pen requestReadBatt:^(uint16_t val) {
            NSLog(@"[AfPenFlutterPlugin] battery callback: 0x%04X", val);
            int level = (int)(val & 0x00FF);
            int chargeStatus = 0;
            if (val == 32767) { level = 0; chargeStatus = 1; }
            else if ((val & 0xFF00) == 0x1100) { chargeStatus = 2; }
            else if ((val & 0xFF00) == 0x1000) { chargeStatus = 1; }
            dispatch_async(dispatch_get_main_queue(), ^{
                [w emitEvent:@{ @"type": @"PEN_BATTERY", @"battery": @(level), @"chargeStatus": @(chargeStatus) }];
            });
        }];
        result(nil);

    } else if ([method isEqualToString:@"requestFirmwareVersion"]) {
        // requestFWVer: only returns the SDK's cached fwString/penBLEString
        // (normally filled during its connect handshake). If the cache is empty,
        // actively queue the same FW/BLE-version queries the handshake uses,
        // wait for the pen's reply, then read the cache again.
        __weak typeof(self) w = self;
        NSString *cached = [pen getFWVer];
        BOOL cacheValid = cached.length > 0 && ![cached containsString:@"(null)"];
        if (cacheValid) {
            [self emitEvent:@{ @"type": @"PEN_FIRMWARE", @"firmwareVersion": cached }];
            result(nil);
            return;
        }
        BOOL q1 = [self _queueSDKCmd:@"CmdStringReadFWVer" type:0xC1 retType:3];
        BOOL q2 = [self _queueSDKCmd:@"CmdStringGetBLEVer" type:0xC8 retType:10];
        NSLog(@"[AfPenFlutterPlugin] FW query queued: fw=%d ble=%d", q1, q2);
        [self _sdkSendNextCmd];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            NSString *fw = [[AFPenCommManager sharedInstance] getFWVer] ?: @"";
            NSLog(@"[AfPenFlutterPlugin] FW after active query: '%@'", fw);
            [w emitEvent:@{ @"type": @"PEN_FIRMWARE", @"firmwareVersion": fw }];
        });
        result(nil);

    } else if ([method isEqualToString:@"getFirmwareVersion"]) {
        NSString *fw = [pen getFWVer] ?: @"";
        if ([fw containsString:@"(null)"]) fw = @"";
        result(fw);

    } else if ([method isEqualToString:@"requestRssi"]) {
        [self emitEvent:@{ @"type": @"PEN_RSSI", @"rssi": @0 }]; result(nil);

    } else if ([method isEqualToString:@"getOfflineAvailableCount"]) {
        result(@([pen getOfflineAvailableCnt]));

    } else if ([method isEqualToString:@"requestOfflineDataInfo"]) {
        [pen requestOfflineDataInfo]; result(nil);

    } else if ([method isEqualToString:@"requestAllOfflineData"]) {
        self.offlineSyncTotal = 0; self.offlineSyncReceived = 0; self.penIsDown = NO;
        [pen requestAllOfflineData]; result(nil);

    } else if ([method isEqualToString:@"requestOfflineDataWithRange"]) {
        result(@([pen requestOfflineDataWithRange:(UInt32)[call.arguments[@"start"] intValue]
                                           count:(uint64_t)[call.arguments[@"count"] intValue]]));

    } else if ([method isEqualToString:@"requestDeleteOfflineData"]) {
        __weak typeof(self) w = self;
        [pen requestDeleteOfflineData:^(BOOL ok) {
            dispatch_async(dispatch_get_main_queue(), ^{ [w emitEvent:@{ @"type": @"OFFLINE_DELETED" }]; });
        }];
        result(nil);

    } else if ([method isEqualToString:@"getFlashCapacity"]) {
        result(@([pen GetFlashCapacity]));

    } else if ([method isEqualToString:@"getFlashUsedAmount"]) {
        __weak typeof(self) w = self;
        [pen GetFlashUsedAmount:^(uint64_t b) {
            dispatch_async(dispatch_get_main_queue(), ^{ [w emitEvent:@{ @"type": @"PEN_FLASH_USED", @"flashUsed": @(b) }]; });
        }];
        result(nil);

    } else if ([method isEqualToString:@"requestOfflineSectionInfo"]) {
        [pen requestOfflineSectionInfoAsync:call.arguments[@"macAddress"] ?: @""]; result(nil);

    } else if ([method isEqualToString:@"setOfflineSectionInfo"]) {
        NSString *mac = call.arguments[@"macAddress"] ?: @"";
        id jsonArg = call.arguments[@"json"];
        NSString *jsonStr = @"{}";
        if ([jsonArg isKindOfClass:[NSDictionary class]]) {
            NSData *d = [NSJSONSerialization dataWithJSONObject:jsonArg options:0 error:nil];
            if (d) jsonStr = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"{}";
        } else if ([jsonArg isKindOfClass:[NSString class]]) { jsonStr = jsonArg; }
        [pen setOfflineSectionInfoAsync:mac withData:jsonStr]; result(nil);

    } else if ([method isEqualToString:@"setPaperSize"]) {
        [pen SetPaperSize:[self paperSizeListFromArgs:call.arguments]]; result(nil);
    } else if ([method isEqualToString:@"setPaperSizeMillimeter"]) {
        [pen SetPaperSizeMilimeter:[self paperSizeListFromArgs:call.arguments]]; result(nil);
    } else if ([method isEqualToString:@"enableJitter"]) {
        [pen enableDejitter:[call.arguments[@"enabled"] boolValue]]; result(nil);

    } else if ([method isEqualToString:@"requestPowerSettings"]) {
        __weak typeof(self) w = self;
        [pen requestGetStandbyTime:^(uint16_t sb, uint16_t pd) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [w emitEvent:@{ @"type": @"PEN_POWER_SETTINGS", @"powerDownMinutes": @(pd), @"standbySeconds": @(sb) }];
            });
        }];
        result(nil);

    } else if ([method isEqualToString:@"setPowerDownTime"]) {
        __weak typeof(self) w = self;
        [pen requestSetPowerDownTime:(uint16_t)[call.arguments[@"minutes"] intValue] result:^(BOOL b) {
            if (b) dispatch_async(dispatch_get_main_queue(), ^{ [w emitEvent:@{ @"type": @"PEN_POWER_DOWN_SET" }]; });
        }];
        result(nil);

    } else if ([method isEqualToString:@"setStandbyTime"]) {
        __weak typeof(self) w = self;
        [pen requestSetStandbyTime:(uint16_t)[call.arguments[@"seconds"] intValue] result:^(BOOL b) {
            if (b) dispatch_async(dispatch_get_main_queue(), ^{ [w emitEvent:@{ @"type": @"PEN_STANDBY_SET" }]; });
        }];
        result(nil);

    } else if ([method isEqualToString:@"setPowerDownAndStandbyTime"]) {
        uint16_t pd = (uint16_t)[call.arguments[@"powerDownMinutes"] intValue];
        uint16_t sb = (uint16_t)[call.arguments[@"standbySeconds"] intValue];
        __weak typeof(self) w = self;
        [pen requestSetPowerDownTime:pd AndStandbyTime:sb result:^(BOOL b) {
            if (b) dispatch_async(dispatch_get_main_queue(), ^{
                [w emitEvent:@{ @"type": @"PEN_POWER_DOWN_SET" }];
                [w emitEvent:@{ @"type": @"PEN_STANDBY_SET" }];
            });
        }];
        result(nil);

    } else if ([method isEqualToString:@"enableGripNotify"]) {
        [pen requestEnablePenGripNotify:[call.arguments[@"enabled"] boolValue] callback:^(bool ok){}]; result(nil);

    } else if ([method isEqualToString:@"requestGripStyle"]) {
        __weak typeof(self) w = self;
        [pen requestGetPenGripNotify:^(bool grip) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [w emitEvent:@{ @"type": @"PEN_GRIP_STYLE", @"gripStyle": grip ? @"normal" : @"unknown" }];
            });
        }];
        result(nil);

    } else if ([method isEqualToString:@"setWorkingModeOTA"]) {
        __weak typeof(self) w = self;
        [pen requestSetWorkingModeOTA:^(uint16_t s) {
            dispatch_async(dispatch_get_main_queue(), ^{ [w emitEvent:@{ @"type": @"PEN_WORKING_MODE", @"workingMode": @(s) }]; });
        }];
        result(nil);

    } else if ([method isEqualToString:@"setWorkingModeNormal"]) {
        __weak typeof(self) w = self;
        [pen requestSetWorkingModeNormal:^(uint16_t s) {
            dispatch_async(dispatch_get_main_queue(), ^{ [w emitEvent:@{ @"type": @"PEN_WORKING_MODE", @"workingMode": @(s) }]; });
        }];
        result(nil);

    } else if ([method isEqualToString:@"setWorkingModeCalib"]) {
        __weak typeof(self) w = self;
        [pen requestSetWorkingModeCalib:^(uint16_t s) {
            dispatch_async(dispatch_get_main_queue(), ^{ [w emitEvent:@{ @"type": @"PEN_WORKING_MODE", @"workingMode": @(s) }]; });
        }];
        result(nil);

    } else if ([method isEqualToString:@"startCalibration"]) {
        __weak typeof(self) w = self;
        [pen requestCalibrate:^(uint16_t s) {
            dispatch_async(dispatch_get_main_queue(), ^{ [w emitEvent:@{ @"type": @"PEN_WORKING_MODE", @"workingMode": @(s) }]; });
        }];
        result(nil);

    } else if ([method isEqualToString:@"sendOtaFile"]) {
        FlutterStandardTypedData *d = call.arguments[@"fileBytes"];
        if (d) [pen sendOTAFile:d.data];
        result(nil);

    } else if ([method isEqualToString:@"requestOtaWriteStart"]) {
        [pen requestOTAWriteStart]; result(nil);

    } else if ([method isEqualToString:@"requestOtaUpgradeStart"]) {
        __weak typeof(self) w = self;
        [pen requestOTAUpgradeStart:^(uint8_t s, uint8_t p) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [w emitEvent:@{ @"type": @"OTA_FW_PROGRESS", @"otaProgress": @(p), @"otaStatus": @(s) }];
            });
        }];
        result(nil);

    } else {
        result(FlutterMethodNotImplemented);
    }
}

// ─── Our CBCentralManager scan (no service UUID filter) ───────────────────────
- (void)_startCBScan {
    NSLog(@"[AfPenFlutterPlugin] CB scan started (no service UUID filter)");
    [self.cbManager scanForPeripheralsWithServices:nil
                                           options:@{ CBCentralManagerScanOptionAllowDuplicatesKey: @NO }];
}

- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    NSLog(@"[AfPenFlutterPlugin] CBManager state: %ld", (long)central.state);
    if (central.state == CBManagerStatePoweredOn && self.scanRequested) {
        [self _startCBScan];
    }
}

- (void)centralManager:(CBCentralManager *)central
 didDiscoverPeripheral:(CBPeripheral *)peripheral
     advertisementData:(NSDictionary *)advertisementData
                  RSSI:(NSNumber *)RSSI {
    NSString *name = peripheral.name
                  ?: advertisementData[CBAdvertisementDataLocalNameKey]
                  ?: @"";

    if (!IsAFPenDevice(name)) {
        NSLog(@"[AfPenFlutterPlugin] skip non-AFPen: '%@'", name);
        return;
    }
    NSLog(@"[AfPenFlutterPlugin] AFPen found: '%@' rssi=%@", name, RSSI);
    self.peripheralsByName[name] = peripheral;

    if (!self.scanSink) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.scanSink) {
            self.scanSink(@{
                @"address": name,
                @"name":    name,
                @"rssi":    RSSI ?: @0,
                @"mac":     peripheral.identifier.UUIDString ?: @""
            });
        }
    });
}

// ─── CB connection callbacks ──────────────────────────────────────────────────
- (void)centralManager:(CBCentralManager *)central
  didConnectPeripheral:(CBPeripheral *)peripheral {
    NSLog(@"[AfPenFlutterPlugin] didConnectPeripheral: '%@' — discovering services", peripheral.name);
    self.connectedPeripheral = peripheral;
    peripheral.delegate = self;
    [peripheral discoverServices:nil];
    // PEN_CONNECTION_SUCCESS is emitted once TX+RX characteristics are found
    // and the SDK state has been injected (see didDiscoverCharacteristics).
}

- (void)centralManager:(CBCentralManager *)central
didFailToConnectPeripheral:(CBPeripheral *)peripheral
                 error:(NSError *)error {
    NSLog(@"[AfPenFlutterPlugin] didFailToConnect: %@", error);
    self.connectedPeripheral = nil;
    self.connectedName       = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self emitEvent:@{ @"type": @"PEN_DISCONNECTED" }];
    });
}

- (void)centralManager:(CBCentralManager *)central
didDisconnectPeripheral:(CBPeripheral *)peripheral
                  error:(NSError *)error {
    NSLog(@"[AfPenFlutterPlugin] didDisconnect: %@ error=%@", peripheral.name, error);
    self.connectedPeripheral  = nil;
    self.txCharacteristic     = nil;
    self.rxCharacteristic     = nil;
    self.connectedName        = nil;
    self.handshakePollStarted = NO;
    self.didDirectInject      = NO;
    // Revert the injected SDK state so its commands fail fast instead of hanging.
    @try {
        AFPenCommManager *pen = [AFPenCommManager sharedInstance];
        [pen setValue:@(0) forKey:@"phaseConnect"];
        [pen setValue:nil  forKey:@"currPeripheral"];
    } @catch (NSException *e) {}
    dispatch_async(dispatch_get_main_queue(), ^{
        [self emitEvent:@{ @"type": @"PEN_DISCONNECTED" }];
    });
}

// ─── CBPeripheralDelegate ─────────────────────────────────────────────────────
- (void)peripheral:(CBPeripheral *)peripheral didDiscoverServices:(NSError *)error {
    if (error) { NSLog(@"[AfPenFlutterPlugin] didDiscoverServices error: %@", error); return; }
    NSLog(@"[AfPenFlutterPlugin] didDiscoverServices: %lu services", (unsigned long)peripheral.services.count);
    for (CBService *svc in peripheral.services) {
        NSLog(@"[AfPenFlutterPlugin]   service: %@", svc.UUID);
        [peripheral discoverCharacteristics:nil forService:svc];
    }
}

- (void)peripheral:(CBPeripheral *)peripheral
didDiscoverCharacteristicsForService:(CBService *)service
             error:(NSError *)error {
    if (error) { NSLog(@"[AfPenFlutterPlugin] didDiscoverCharacteristics error: %@", error); return; }

    // Enable notify on every notify-capable characteristic — the SDK's device
    // table decides which one it actually listens on, and missing one means no
    // command responses. Track a notify+write pair per service for our bridge.
    CBCharacteristic *notifyCh = nil, *writeCh = nil;
    for (CBCharacteristic *ch in service.characteristics) {
        NSLog(@"[AfPenFlutterPlugin]   svc %@ char: %@  props=0x%02lX",
              service.UUID, ch.UUID, (unsigned long)ch.properties);
        if (ch.properties & CBCharacteristicPropertyNotify) {
            [peripheral setNotifyValue:YES forCharacteristic:ch];
            if (!notifyCh) notifyCh = ch;
        }
        if (!writeCh && (ch.properties & (CBCharacteristicPropertyWrite | CBCharacteristicPropertyWriteWithoutResponse))) writeCh = ch;
    }

    // Keep the first complete pair as our fallback bridge chars.
    if (notifyCh && writeCh && !(self.rxCharacteristic && self.txCharacteristic)) {
        self.rxCharacteristic = notifyCh;
        self.txCharacteristic = writeCh;
        NSLog(@"[AfPenFlutterPlugin] bridge pair: service %@ — RX=%@ TX=%@",
              service.UUID, notifyCh.UUID, writeCh.UUID);
    }

    // Offer every service to the SDK handshake; determinedService:Service: only
    // accepts the service matching the device table, so wrong ones are ignored.
    [self _startSDKHandshakeForPeripheral:peripheral service:service];
}

// Queue a command on the SDK's internal pipeline, exactly as its handshake does:
// [[AFPenBLECmd1 alloc] initWithType:type String:<cmd hex> Timeoutsms:300 retType:@[@ret]]
// → pkcmdList → send_next_cmd → writeString → pen. The ack is parsed by
// process_packet:, which updates the SDK's cached state (fwString etc.).
- (BOOL)_queueSDKCmd:(NSString *)cmdSelector type:(NSInteger)type retType:(NSInteger)ret {
    AFPenCommManager *pen = [AFPenCommManager sharedInstance];
    @try {
        SEL cmdSel = NSSelectorFromString(cmdSelector);
        if (![pen respondsToSelector:cmdSel]) {
            NSLog(@"[AfPenFlutterPlugin] _queueSDKCmd: %@ not available", cmdSelector);
            return NO;
        }
        NSString *cmdStr = ((NSString *(*)(id, SEL))objc_msgSend)(pen, cmdSel);
        if (cmdStr.length == 0) return NO;

        Class cmdClass = NSClassFromString(@"AFPenBLECmd1");
        SEL initSel = NSSelectorFromString(@"initWithType:String:Timeoutsms:retType:");
        id cmdObj = [cmdClass alloc];
        NSMethodSignature *sig = [cmdObj methodSignatureForSelector:initSel];
        if (!sig) return NO;

        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = cmdObj;
        inv.selector = initSel;
        NSInteger typeArg = type, timeoutArg = 300;
        NSString *strArg = cmdStr;
        NSArray *retArg = @[@(ret)];
        [inv setArgument:&typeArg    atIndex:2];
        [inv setArgument:&strArg     atIndex:3];
        [inv setArgument:&timeoutArg atIndex:4];
        [inv setArgument:&retArg     atIndex:5];
        [inv invoke];
        __unsafe_unretained id initialized = nil;
        [inv getReturnValue:&initialized];
        if (!initialized) return NO;

        NSMutableArray *queue = [pen valueForKey:@"pkcmdList"];
        if (![queue isKindOfClass:[NSMutableArray class]]) return NO;
        [queue addObject:initialized];
        NSLog(@"[AfPenFlutterPlugin] queued %@ (type=0x%lX) cmd='%@'", cmdSelector, (long)type, cmdStr);
        return YES;
    } @catch (NSException *e) {
        NSLog(@"[AfPenFlutterPlugin] _queueSDKCmd exception: %@", e);
        return NO;
    }
}

- (void)_sdkSendNextCmd {
    AFPenCommManager *pen = [AFPenCommManager sharedInstance];
    SEL s = NSSelectorFromString(@"send_next_cmd");
    if ([pen respondsToSelector:s]) {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [pen performSelector:s];
        #pragma clang diagnostic pop
    }
}

// Match the device name against the SDK's supported-device table to find the
// key it uses for per-model settings. Keys are regex patterns (e.g. "^60BP-.*").
- (NSString *)_sdkSettingKeyForName:(NSString *)name {
    AFPenCommManager *pen = [AFPenCommManager sharedInstance];
    @try {
        NSDictionary *dic = [pen valueForKey:@"dicSupportDevice"];
        NSLog(@"[AfPenFlutterPlugin] dicSupportDevice keys: %@", dic.allKeys);
        for (NSString *key in dic.allKeys) {
            NSRegularExpression *re =
                [NSRegularExpression regularExpressionWithPattern:key
                                                          options:NSRegularExpressionCaseInsensitive
                                                            error:nil];
            if (re && [re numberOfMatchesInString:name options:0
                                            range:NSMakeRange(0, name.length)] > 0) {
                NSLog(@"[AfPenFlutterPlugin] settingKey regex matched: '%@' for '%@'", key, name);
                return key;
            }
        }
        NSLog(@"[AfPenFlutterPlugin] no settingKey regex matched for '%@'", name);
    } @catch (NSException *e) {
        NSLog(@"[AfPenFlutterPlugin] dicSupportDevice unavailable: %@", e);
    }
    return nil;
}

// Run the SDK's own post-connect handshake on our connection.
// determinedService:Service: matches the peripheral in currPeripherals, assigns
// currPeripheral/currPeripheralName + characteristics from its device table,
// sets phase 3, queues ReadFWVer/GetBLEVer/ReadDotsCount/... and pumps them.
// The pen's ACKs (fed in via DataFromPen:) advance the phases and finish with
// setConnectAuthEnd (phase 8). That populates fwString, battery ADC support,
// dot counts — everything the request* APIs read.
- (void)_startSDKHandshakeForPeripheral:(CBPeripheral *)peripheral service:(CBService *)service {
    AFPenCommManager *pen = [AFPenCommManager sharedInstance];
    NSString *name = self.connectedName ?: peripheral.name ?: @"";
    NSString *settingKey = [self _sdkSettingKeyForName:name];
    NSLog(@"[AfPenFlutterPlugin] handshake start: name='%@' settingKey='%@' service=%@",
          name, settingKey, service.UUID);

    @try {
        // Register the peripheral with the SDK once per connection.
        NSMutableDictionary *curr = [pen valueForKey:@"currPeripherals"];
        if (![curr isKindOfClass:[NSMutableDictionary class]]) {
            curr = curr ? [curr mutableCopy] : [NSMutableDictionary dictionary];
            [pen setValue:curr forKey:@"currPeripherals"];
        }
        if (!curr[name]) {
            Class afcbClass = NSClassFromString(@"AFCBPeripheral");
            id afPeripheral = [[afcbClass alloc] init];
            [afPeripheral setValue:peripheral forKey:@"mCBPeripheral"];
            [afPeripheral setValue:@YES       forKey:@"bShouldConnected"];
            [afPeripheral setValue:(settingKey ?: name) forKey:@"keyForSetting"];
            curr[name] = afPeripheral;
        }

        [self emitEvent:@{ @"type": @"PEN_DEBUG",
                           @"message": [NSString stringWithFormat:@"handshake try: settingKey='%@' service=%@",
                                        settingKey ?: @"(none)", service.UUID.UUIDString] }];
        SEL det = NSSelectorFromString(@"determinedService:Service:");
        if ([pen respondsToSelector:det] && settingKey) {
            #pragma clang diagnostic push
            #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [pen performSelector:det withObject:peripheral withObject:service];
            #pragma clang diagnostic pop
            NSLog(@"[AfPenFlutterPlugin] determinedService called for service %@", service.UUID);
        } else if (!self.didDirectInject) {
            NSLog(@"[AfPenFlutterPlugin] no settingKey — direct inject");
            self.didDirectInject = YES;
            [self _injectSDKConnectionForPeripheral:peripheral];
            return;
        } else {
            return;
        }
    } @catch (NSException *e) {
        NSLog(@"[AfPenFlutterPlugin] handshake exception: %@", e);
        if (!self.didDirectInject) {
            self.didDirectInject = YES;
            [self _injectSDKConnectionForPeripheral:peripheral];
        }
        return;
    }

    // Watch for handshake completion (isConnected == phase 8). If it stalls
    // (unknown model / missing ack), fall back to direct injection so drawing
    // + offline keep working. Started once per connection.
    if (!self.handshakePollStarted) {
        self.handshakePollStarted = YES;
        [self _checkHandshakeDone:0];
    }
}

- (void)_checkHandshakeDone:(int)attempt {
    __weak typeof(self) w = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!w || !w.connectedPeripheral) return;
        AFPenCommManager *p = [AFPenCommManager sharedInstance];
        if ([p isConnected]) {
            NSString *fw = [p getFWVer] ?: @"";
            NSLog(@"[AfPenFlutterPlugin] native handshake COMPLETE (%.1fs) — fw='%@'",
                  (attempt + 1) * 0.5, fw);
            [w emitEvent:@{ @"type": @"PEN_DEBUG",
                            @"message": [NSString stringWithFormat:@"handshake complete in %.1fs, fw='%@'",
                                         (attempt + 1) * 0.5, fw] }];
            [w emitEvent:@{ @"type": @"PEN_CONNECTION_SUCCESS" }];
        } else if (attempt < 12) { // up to 6s
            [w _checkHandshakeDone:attempt + 1];
        } else {
            id phase = [p valueForKey:@"phaseConnect"];
            NSLog(@"[AfPenFlutterPlugin] handshake stalled (phase=%@) — direct inject fallback", phase);
            [w emitEvent:@{ @"type": @"PEN_DEBUG",
                            @"message": [NSString stringWithFormat:@"handshake STALLED at phase=%@ — using fallback inject", phase] }];
            [w _injectSDKConnectionForPeripheral:w.connectedPeripheral];
        }
    });
}

// Inject our connected CBPeripheral + characteristics into the SDK so it treats
// the pen as connected and sends all its commands over our link.
//
// Verified against the SDK binary (otool):
//  - writeString: (the SDK's universal command writer) reads
//    currPeripherals[currPeripheralName].writeCharacteristics/.writeType and
//    writes via [currPeripheral writeValue:forCharacteristic:type:].
//    A CBPeripheral writes over its own connection, so our peripheral works here.
//  - isConnected checks currPeripheral.state == connected && phaseConnect == 8.
//  - writeType convention: 1 = without response, 2 = with response.
//  - We must NOT call [pen connect:] — that routes into ConnectInternal: which
//    uses the SDK's internal BabyBluetooth central and stalls on a foreign peripheral.
- (void)_injectSDKConnectionForPeripheral:(CBPeripheral *)peripheral {
    NSLog(@"[AfPenFlutterPlugin] _injectSDKConnection: TX=%@ RX=%@",
          self.txCharacteristic.UUID, self.rxCharacteristic.UUID);
    AFPenCommManager *pen = [AFPenCommManager sharedInstance];
    NSString *name = self.connectedName ?: peripheral.name ?: @"";

    @try {
        Class afcbClass = NSClassFromString(@"AFCBPeripheral");
        if (afcbClass) {
            id afPeripheral = [[afcbClass alloc] init];
            [afPeripheral setValue:peripheral            forKey:@"mCBPeripheral"];
            [afPeripheral setValue:self.txCharacteristic forKey:@"writeCharacteristics"];
            [afPeripheral setValue:self.rxCharacteristic forKey:@"readCharacteristics"];
            // SDK convention: 1 = WriteWithoutResponse, 2 = WriteWithResponse
            int writeType = (self.txCharacteristic.properties & CBCharacteristicPropertyWriteWithoutResponse) ? 1 : 2;
            [afPeripheral setValue:@(writeType) forKey:@"writeType"];
            [afPeripheral setValue:name         forKey:@"keyForSetting"];
            [afPeripheral setValue:@YES         forKey:@"bShouldConnected"];

            NSMutableDictionary *curr = [pen valueForKey:@"currPeripherals"];
            if (![curr isKindOfClass:[NSMutableDictionary class]]) {
                curr = curr ? [curr mutableCopy] : [NSMutableDictionary dictionary];
                [pen setValue:curr forKey:@"currPeripherals"];
            }
            curr[name] = afPeripheral;

            [pen setValue:peripheral forKey:@"currPeripheral"];
            [pen setValue:name       forKey:@"currPeripheralName"];
            NSLog(@"[AfPenFlutterPlugin] injected AFCBPeripheral '%@' writeType=%d", name, writeType);
        } else {
            NSLog(@"[AfPenFlutterPlugin] AFCBPeripheral class not found — commands will use DataToPen bridge only");
        }
        // Run the SDK's own connection-complete routine. It verifies
        // currPeripheral.state == connected (true — our injected peripheral),
        // then sets phaseConnect=8, connectionStatus=Connected, and resets the
        // online/offline pen-action controllers — arming the command pipeline.
        SEL authEnd = NSSelectorFromString(@"setConnectAuthEnd");
        if ([pen respondsToSelector:authEnd]) {
            #pragma clang diagnostic push
            #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [pen performSelector:authEnd];
            #pragma clang diagnostic pop
            NSLog(@"[AfPenFlutterPlugin] setConnectAuthEnd executed");
        } else {
            [pen setValue:@(8) forKey:@"phaseConnect"];
            NSLog(@"[AfPenFlutterPlugin] setConnectAuthEnd unavailable — forced phaseConnect=8");
        }
        self.sdkOwnsConnection = NO; // we keep ownership; SDK rides on our connection
        NSLog(@"[AfPenFlutterPlugin] SDK state injected — isConnected=%d", [pen isConnected]);
    } @catch (NSException *e) {
        NSLog(@"[AfPenFlutterPlugin] inject exception: %@", e);
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        [self emitEvent:@{ @"type": @"PEN_CONNECTION_SUCCESS" }];
    });
}

static NSString *HexFromData(NSData *data) {
    const unsigned char *b = data.bytes;
    NSMutableString *hex = [NSMutableString stringWithCapacity:data.length * 2];
    for (NSUInteger i = 0; i < data.length; i++) [hex appendFormat:@"%02X", b[i]];
    return hex;
}

- (void)peripheral:(CBPeripheral *)peripheral
didUpdateValueForCharacteristic:(CBCharacteristic *)characteristic
             error:(NSError *)error {
    if (error || !characteristic.value.length) return;
    NSLog(@"[AfPenFlutterPlugin] RX %lu bytes [%@] <- %@",
          (unsigned long)characteristic.value.length,
          HexFromData(characteristic.value), characteristic.UUID);
    [[AFPenCommManager sharedInstance] DataFromPen:characteristic.value];
}

- (void)peripheral:(CBPeripheral *)peripheral
didWriteValueForCharacteristic:(CBCharacteristic *)characteristic
             error:(NSError *)error {
    NSLog(@"[AfPenFlutterPlugin] TX write to %@ %@", characteristic.UUID,
          error ? [NSString stringWithFormat:@"FAILED: %@", error] : @"OK");
}

- (void)peripheral:(CBPeripheral *)peripheral
didUpdateNotificationStateForCharacteristic:(CBCharacteristic *)characteristic
             error:(NSError *)error {
    NSLog(@"[AfPenFlutterPlugin] notify state for %@: %@ error=%@",
          characteristic.UUID, characteristic.isNotifying ? @"ON" : @"OFF", error);
}

// ─── AFPenBLEDataDelegate — SDK TX → pen ─────────────────────────────────────
- (void)DataToPen:(NSData *)data {
    NSLog(@"[AfPenFlutterPlugin] DataToPen: %lu bytes", (unsigned long)data.length);
    if (!self.connectedPeripheral || !self.txCharacteristic) {
        NSLog(@"[AfPenFlutterPlugin] DataToPen: no peripheral/characteristic — dropping");
        return;
    }
    CBCharacteristicWriteType type =
        (self.txCharacteristic.properties & CBCharacteristicPropertyWrite)
            ? CBCharacteristicWriteWithResponse
            : CBCharacteristicWriteWithoutResponse;
    [self.connectedPeripheral writeValue:data forCharacteristic:self.txCharacteristic type:type];
}

// ─── AFPenCommManagerNewPeripheral ────────────────────────────────────────────
- (void)processConnectionStatus:(AFPenCommManPenConnectionStatus)connectionStatus {
    // Log only. Our own CBCentralManager owns the connection lifecycle, so SDK
    // status callbacks (from its internal central that never connects) are noise.
    NSLog(@"[AfPenFlutterPlugin] processConnectionStatus(SDK, ignored): %ld", (long)connectionStatus);
}

- (void)AFPenCommDidReceivePeripheralList:(NSArray<AFDevice*>*)penList {
    NSLog(@"[AfPenFlutterPlugin] AFPenCommDidReceivePeripheralList: %lu devices (SDK scan)", (unsigned long)penList.count);
}

// ─── AFPenCommParserStrokeHandler ─────────────────────────────────────────────
- (void)processNode:(NSArray<AFNode*>*)arrAFNode {
    if (!self.dotSink || arrAFNode.count == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{ [self emitNodes:arrAFNode]; });
}

- (void)onReceiveGripStyle:(PenGripStyle)penGripStyle {
    NSString *style;
    switch (penGripStyle) {
        case PenGripStyleNormal:  style = @"normal";  break;
        case PenGripStyleReverse: style = @"reverse"; break;
        default:                  style = @"unknown"; break;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [self emitEvent:@{ @"type": @"PEN_GRIP_STYLE", @"gripStyle": style }];
    });
}

// Raw parsed packets from the SDK — useful for spotting fields (e.g. color)
// that the AFNode struct doesn't expose.
- (void)rawResponse:(NSData *)data {
    if (data.length) NSLog(@"[AfPenFlutterPlugin] rawResponse [%@]", HexFromData(data));
}

// ─── AFOfflineDataDelegate ────────────────────────────────────────────────────
- (void)offlineDataDidReceiveDataInfo:(NSDictionary *)infoDictionary {
    NSInteger count = ((NSNumber*)infoDictionary[@"count"]).integerValue;
    self.offlineSyncTotal = count; self.offlineSyncReceived = 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self emitEvent:@{ @"type": @"PEN_OFFLINE_INFO", @"offlineCount": @(count) }];
    });
}

- (void)offlineDataDidReceivePenData:(NSDictionary *)dataDictionary {
    NSInteger readedCnt = ((NSNumber*)dataDictionary[@"readedCnt"]).integerValue;
    NSInteger totalCnt  = ((NSNumber*)dataDictionary[@"totalCnt"]).integerValue;
    NSArray<AFNode*> *nodes = dataDictionary[@"list"];
    self.offlineSyncReceived = readedCnt;
    if (totalCnt > 0) self.offlineSyncTotal = totalCnt;
    BOOL isDone = (readedCnt > 0 && readedCnt == totalCnt);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (nodes.count > 0 && self.dotSink) [self emitNodes:nodes];
        if (isDone && self.penIsDown && nodes.count > 0) {
            AFNode *last = nodes.lastObject, *up = [[AFNode alloc] init];
            up.X = last.X; up.Y = last.Y; up.type = PenActionPenUp;
            up.page = last.page; up.book_no = last.book_no;
            up.book_width = last.book_width; up.book_height = last.book_height;
            if (self.dotSink) self.dotSink([self nodeToMap:up]);
            self.penIsDown = NO;
        }
        [self emitEvent:@{ @"type": @"OFFLINE_PROGRESS", @"syncProgress": @(readedCnt), @"syncTotal": @(totalCnt) }];
        if (isDone) [self emitEvent:@{ @"type": @"OFFLINE_DONE" }];
    });
}

- (void)offlineSectionDidReceive:(NSString *)jsonstr {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self emitEvent:@{ @"type": @"PEN_OFFLINE_SECTION_INFO", @"offlineSectionJson": jsonstr ?: @"" }];
    });
}

- (void)offlineSectionDidSet:(NSString *)penName {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self emitEvent:@{ @"type": @"PEN_OFFLINE_SECTION_SET" }];
    });
}

// ─── AFPenCommManagerUpdaterDelegate ─────────────────────────────────────────
- (void)AFPenCommManagerUpdaterDelegateReport:(AFPenCommManagerUpdaterStatus)status
                                      progress:(int)progress {
    dispatch_async(dispatch_get_main_queue(), ^{
        switch (status) {
            case AFPenCommManagerUpdaterWriteOTAReady:
                [self emitEvent:@{ @"type": @"OTA_WRITE_READY" }];
                [[AFPenCommManager sharedInstance] requestOTAWriteStart];
                break;
            case AFPenCommManagerUpdaterWriteOTAReport:
                [self emitEvent:@{ @"type": @"OTA_WRITE_PROGRESS", @"otaProgress": @(progress), @"otaStatus": @((int)status) }];
                break;
            case AFPenCommManagerUpdaterWriteOTADone:
                [self emitEvent:@{ @"type": @"OTA_WRITE_DONE", @"otaProgress": @100 }];
                break;
            case AFPenCommManagerUpdaterFWWriteReport:
                [self emitEvent:@{ @"type": @"OTA_FW_PROGRESS", @"otaProgress": @(progress), @"otaStatus": @((int)status) }];
                break;
            case AFPenCommManagerUpdaterWokringModeChanged:
                [self emitEvent:@{ @"type": @"OTA_MODE_CHANGED" }];
                break;
            default:
                [self emitEvent:@{ @"type": @"OTA_ERROR", @"otaStatus": @((int)status), @"otaProgress": @(progress) }];
                break;
        }
    });
}

// ─── Helpers ──────────────────────────────────────────────────────────────────
- (void)emitEvent:(NSDictionary *)event {
    if (self.eventSink) self.eventSink(event);
}

- (void)emitNodes:(NSArray<AFNode*>*)nodes {
    if (!self.dotSink || !nodes.count) return;
    for (AFNode *node in nodes) {
        if (self.dotSink) self.dotSink([self nodeToMap:node]);
        if (node.type == PenActionPenDown) self.penIsDown = YES;
        else if (node.type == PenActionPenUp) self.penIsDown = NO;
    }
}

- (NSDictionary *)nodeToMap:(AFNode *)node {
    return @{
        @"type":       @((int)node.type),
        @"x":          @(node.X),
        @"y":          @(node.Y),
        @"pressure":   @(node.reserved1),
        @"page":       @((long long)node.page),
        @"bookNo":     @(node.book_no),
        @"bookWidth":  @((float)node.book_width),
        @"bookHeight": @((float)node.book_height),
        @"offset":     @0,
    };
}

- (NSArray<PaperSize*>*)paperSizeListFromArgs:(NSDictionary *)args {
    NSMutableArray<PaperSize*> *list = [NSMutableArray array];
    NSArray *sizesArr = args[@"sizes"];
    if ([sizesArr isKindOfClass:[NSArray class]] && sizesArr.count > 0) {
        for (NSDictionary *s in sizesArr) [list addObject:[self paperSizeFromDict:s]];
        return list;
    }
    [list addObject:[self paperSizeFromDict:args]];
    return list;
}

- (PaperSize *)paperSizeFromDict:(NSDictionary *)d {
    PaperSize *pa    = [[PaperSize alloc] init];
    pa.width         = [d[@"width"]    intValue];
    pa.height        = [d[@"height"]   intValue];
    pa.pageFrom      = d[@"pageFrom"]  ? [d[@"pageFrom"]  intValue] : 1;
    pa.pageTo        = d[@"pageTo"]    ? [d[@"pageTo"]    intValue] : 1000000;
    pa.bookNum       = d[@"bookNum"]   ? [d[@"bookNum"]   intValue] : 1;
    pa.flipmode      = d[@"flipmode"]  ? [d[@"flipmode"]  intValue] : 0;
    pa.offsetX       = d[@"offsetX"]   ? [d[@"offsetX"]   intValue] : 0;
    pa.offsetY       = d[@"offsetY"]   ? [d[@"offsetY"]   intValue] : 0;
    return pa;
}

@end
