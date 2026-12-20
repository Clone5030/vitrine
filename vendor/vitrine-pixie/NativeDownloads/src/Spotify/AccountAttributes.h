#pragma once
#import <Foundation/Foundation.h>

// Decode the standalone account-attributes map, retaining the original wire
// fields for rewriting. Return nil for malformed or unrecognized input.
NSArray<NSDictionary *> *SAPDecodeAccountAttributes(NSData *data);
