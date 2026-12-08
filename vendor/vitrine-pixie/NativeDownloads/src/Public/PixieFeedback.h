#pragma once
#import <Foundation/Foundation.h>

// A one-line result over the current screen, in place of an alert that has only an OK button: a glass
// capsule under the status bar that goes after a few seconds or a tap, and is read out by VoiceOver.
// `failure` picks the warning symbol. Plays the matching vibration (SAPPlayResultFeedback). Any thread.
// Exported: Vitrine finds it with dlsym.
__attribute__((visibility("default"))) void SAPShowBanner(NSString *text, BOOL failure);
// A short vibration for a download or export that ended, through Vitrine's Vibrations > Controls
// switch (SGPlayFeedback). Nothing without Vitrine or while that switch is off.
void SAPPlayResultFeedback(BOOL failure);
