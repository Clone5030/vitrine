// The pins of Your Library in the listener's own order: hold one and drag it to its place. The order stays on the phone.
//
//     SGPinOrder.m   the order itself, and Spotify's list put into it before Spotify reads it
//     PinOrder.x     the drag, through Spotify's own list, and the VoiceOver actions
//
// Spotify makes its rows from the list it is answered with, so a row is always the item it opens, in both looks.
#import <Foundation/Foundation.h>

// By account (a part of its hash): the URIs of its pins, from the first drag on.
#define SGKeyPinOrder @"spotifyglass.pinOrder"
