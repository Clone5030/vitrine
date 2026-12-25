// What Clover's Host.m, which adds its row to Mod Settings, asks of the rest of Clover. No shader runs here.
#define SHADER_HOST_IMPLEMENTATION
#import "Host.h"
#import "Shared/ShaderPort/SGShaderPort.h"

UIImage *SGCloverTile(void) { return shaderHost_SGPageRow ? [UIImage systemImageNamed:SGCloverSymbol] : nil; }
NSArray<SGModSection *> *SGShaderPortSections(void) { return @[]; }
BOOL SGShaderPortOn(void) { return NO; }
void SGShaderPortPreloadLibrary(void) {}
void ShaderHostInstallPlayer(void) {}
void ShaderHostInstallLyrics(void) {}
void ShaderHostInstallLockScreen(void) {}
