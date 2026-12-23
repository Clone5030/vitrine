#pragma once

#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Draft.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/Lyrics/KaraokeLines.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/ShaderPort/SGPortHost.h"
#import <objc/runtime.h>

// Bound against the loaded host image before any companion callback is installed.
#define SHADER_HOST_API(X) \
    X(SGFlag) X(SGPrefsChanged) X(SGRedesignedUI) X(SGTopController) \
    X(SGURIString) X(SGPlayerState) X(SGMotionMadeFile) \
    X(SGKaraokeDelayMs) X(SGKaraokeLeadLine) X(SGKaraokeLinesForTrack) X(SGKaraokeLinesTiming) \
    X(SGKaraokeLineText) X(SGKaraokeLooking) X(SGKaraokePlayingTrack) X(SGKaraokePositionMs) \
    X(SGKaraokeRequestLyrics) X(SGKaraokeSungEnd) \
    X(SGActionRow) X(SGColorRGB) X(SGMenuRow) X(SGNotedSection) X(SGOptionRow) \
    X(SGPageRow) X(SGPickColor) X(SGSection) X(SGSliderRow) X(SGStatActionRow)

#define HOST_DECLARE(name) extern __typeof__(&name) shaderHost_##name;
SHADER_HOST_API(HOST_DECLARE)
#undef HOST_DECLARE

void *ShaderHostSymbol(const char *name);
BOOL ShaderHostHook(Class cls, SEL selector, IMP replacement, IMP *previous);
id ShaderHostObject(id object, const char *name);
NSInteger ShaderHostInteger(id object, const char *name, NSInteger fallback);
CGFloat ShaderHostFloat(id object, const char *name, CGFloat fallback);
BOOL ShaderHostBool(id object, const char *name);
NSString *ShaderHostPreferenceString(NSString *key);
SGModPage *ShaderHostPage(NSString *title, NSString *intro, NSArray *sections, NSString *footer);
void ShaderHostInstallPlayer(void);
void ShaderHostInstallLyrics(void);
void ShaderHostInstallLockScreen(void);
void ShaderHostRefreshFeed(void);
void ShaderHostCoverChanged(UIView *field);
void ShaderHostOwnField(UIView *shader, UIView *field);
BOOL ShaderHostIsFullLyrics(UIView *page);

#ifndef SHADER_HOST_IMPLEMENTATION
#define SGFlag shaderHost_SGFlag
#define SGTopController shaderHost_SGTopController
#define SGString ShaderHostPreferenceString
#define SGPrefsChanged shaderHost_SGPrefsChanged
#define SGRedesignedUI shaderHost_SGRedesignedUI
#define SGURIString shaderHost_SGURIString
#define SGPlayerState shaderHost_SGPlayerState
#define SGMotionMadeFile shaderHost_SGMotionMadeFile
#define SGKaraokeDelayMs shaderHost_SGKaraokeDelayMs
#define SGKaraokeLeadLine shaderHost_SGKaraokeLeadLine
#define SGKaraokeLinesForTrack shaderHost_SGKaraokeLinesForTrack
#define SGKaraokeLinesTiming shaderHost_SGKaraokeLinesTiming
#define SGKaraokeLineText shaderHost_SGKaraokeLineText
#define SGKaraokeLooking shaderHost_SGKaraokeLooking
#define SGKaraokePlayingTrack shaderHost_SGKaraokePlayingTrack
#define SGKaraokePositionMs shaderHost_SGKaraokePositionMs
#define SGKaraokeRequestLyrics shaderHost_SGKaraokeRequestLyrics
#define SGKaraokeSungEnd shaderHost_SGKaraokeSungEnd
#define SGActionRow shaderHost_SGActionRow
#define SGColorRGB shaderHost_SGColorRGB
#define SGMenuRow shaderHost_SGMenuRow
#define SGNotedSection shaderHost_SGNotedSection
#define SGOptionRow shaderHost_SGOptionRow
#define SGPageRow shaderHost_SGPageRow
#define SGPickColor shaderHost_SGPickColor
#define SGSection shaderHost_SGSection
#define SGSliderRow shaderHost_SGSliderRow
#define SGStatActionRow shaderHost_SGStatActionRow
#endif
