#import <Flutter/Flutter.h>
#import <AFPenSDK/AFPenSDK.h>
#import <CoreBluetooth/CoreBluetooth.h>

@interface AfPenFlutterPlugin : NSObject <FlutterPlugin,
                                          AFPenCommParserStrokeHandler,
                                          AFPenCommManagerNewPeripheral,
                                          AFOfflineDataDelegate,
                                          AFPenCommManagerUpdaterDelegate,
                                          CBCentralManagerDelegate,
                                          CBPeripheralDelegate,
                                          AFPenBLEDataDelegate>
@end
