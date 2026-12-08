#pragma once
#import <Foundation/Foundation.h>

// Pixie's text in Vitrine's app language (Mod Settings > App language). Vitrine's SGL holds the tables,
// so a string shows translated only once it has a line in tweak/Sources/Core/Languages/. Without Vitrine
// (the host fixtures) the English comes back. Look a format string up before filling it in.
NSString *SAPT(NSString *english);
// The older paired form: the Russian is no longer shown.
NSString *SAPL(NSString *russian,NSString *english);
