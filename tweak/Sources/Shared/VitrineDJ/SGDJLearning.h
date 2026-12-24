// What Vitrine DJ learned, kept and at hand: the history file (SGDJNotebook.h), read once in the background when the DJ is first needed, and what is made of
// it (SGDJTaste.h). What the listener said of it is stored with the DJ's memory. Nothing of it leaves the phone. Main queue.
//
// Each account of Spotify's has its own, under the part of its hash that SGDJAccount gives. While none is known nothing is learned or kept.
#import <UIKit/UIKit.h>
#import "SGDJTaste.h"

#define SGKeyVitrineDJLearns @"spotifyglass.vitrineDJ.learns"   // on until switched off

void SGDJLearningBegin(void (^ready)(void));   // `ready` may be nil, and runs at once when the account's file was read
void SGDJLearningTurns(void);                  // another account may be signed in, or none
SGDJTaste *SGDJTasteNow(void);                 // nil until the file was read
NSString *SGDJOutput(void);                    // where the sound goes, as AVAudioSession's port type
// Writes it down and learns from it, unless the switch is off.
void SGDJLearn(SGDJNote *note);
NSDictionary<NSString *, NSDictionary *> *SGDJTold(void);   // as SGDJToldAlso has it
void SGDJTell(NSString *subject, NSString *name, SGDJWord word);
void SGDJForget(NSString *subject);            // what was learned and what was said
void SGDJForgetAll(void);
void SGDJLearningFlush(void);
extern NSString *SGDJLearningFolder;           // where the files are, nil for Vitrine's own folder

// What is stored for the account, empty while none is known: told and forgot as SGDJTaste.h has them, taps as SGDJMemory.h has them, and
// taste, a score by playlist address from before 2026-12-24.
NSDictionary<NSString *, id> *SGDJOwn(void);
void SGDJKeepOwn(NSDictionary<NSString *, id> *changes);   // NSNull takes a key out

// The DJ's memory (VitrineDJ.x), a dictionary under SGKeyVitrineDJMemory.
NSDictionary *SGDJKept(void);
void SGDJKeep(NSDictionary<NSString *, id> *changes);   // NSNull takes a key out

// The page of it (SGDJLearnedPage.m).
UIViewController *SGDJLearnedPage(void);
