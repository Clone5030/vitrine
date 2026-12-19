// SGDeviceLock.m: the hardware id's SHA256, 16 hex chars, for the debug report's "device" line, so
// the owner lock's hardware gate can be armed from the feed. nil where MobileGestalt won't say.
#import <Foundation/Foundation.h>

NSString *SGDeviceHardwareHash(void);
