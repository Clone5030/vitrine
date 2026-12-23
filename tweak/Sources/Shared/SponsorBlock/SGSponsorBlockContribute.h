// Submitting and voting on SponsorBlock: the private user id, the drafts and the two requests. Foundation
// only, so harness/sponsorblock builds it for the Mac against a mock server.
// Request shapes adapted from EeveeSpotify Reincarnated's SponsorBlockReporter (GPL-3.0); the rules are
// SponsorBlockServer's (postSkipSegments.ts, voteOnSponsorTime.ts).
#import <Foundation/Foundation.h>

#define SGKeySponsorBlockContribute @"spotifyglass.sponsorblock.contribute"   // off until switched on
// Both are this install's (SGPrefsKeyIsInstallState): no export carries them and no import sets them.
#define SGKeySponsorBlockUserIDServer @"spotifyglass.sponsorblock.userIDServer"  // where an id was last set
#define SGKeySponsorBlockDrafts     @"spotifyglass.sponsorblock.drafts"

typedef NS_ENUM(NSInteger, SGSponsorBlockVote) {
    SGSponsorBlockVoteWrong = 0,
    SGSponsorBlockVoteRight = 1,
    SGSponsorBlockVoteUndo = 20,
};

// A segment marked and not yet sent. A time below 0 is not marked yet.
@interface SGSponsorBlockDraft : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic) double start, end;
@property (nonatomic, copy) NSString *category, *action;   // action: skip, mute or full
@end

// The actions the server takes for a category; the first is the usual one.
NSArray<NSString *> *SGSponsorBlockActions(NSString *category);

// A private id controls everything sent with it, so it belongs to one server (scheme, host, port) and is never
// sent to another. An imported setting can change the server address, so it is looked up by that address.
// The ids are in the Keychain (Core/SGKeychain.h), one to a server.
NSString *SGSponsorBlockServerName(NSString *server);   // the host, with a port that is not the scheme's own
// Never logged or shown. Nil until this server has one.
NSString *SGSponsorBlockUserID(NSString *server);
// When this server has no id and another one does, that one's name; ask before making or copying one. Else nil.
NSString *SGSponsorBlockOtherUserIDServer(NSString *server);
NSString *SGSponsorBlockMakeUserID(NSString *server);   // this server's, or a new one stored now; nil if it cannot be kept
void SGSponsorBlockUseOtherUserID(NSString *server);    // only on the user's choice
BOOL SGSponsorBlockUserIDIsValid(NSString *text);
BOOL SGSponsorBlockSetUserID(NSString *text, NSString *server);   // NO, and nothing stored, for an invalid one
void SGSponsorBlockResetUserID(NSString *server);
void SGSponsorBlockForgetUserIDs(void);   // every server's (About > Clear Keychain)

// Oldest first. Saving replaces the draft with the same identifier.
NSArray<SGSponsorBlockDraft *> *SGSponsorBlockDrafts(NSString *episodeID);
void SGSponsorBlockSaveDraft(SGSponsorBlockDraft *draft, NSString *episodeID);
void SGSponsorBlockDeleteDraft(SGSponsorBlockDraft *draft, NSString *episodeID);
// Why the server would refuse the draft, in English, or nil. `duration` 0 is unknown.
NSString *SGSponsorBlockDraftProblem(SGSponsorBlockDraft *draft, double duration);

// Both carry the server's own id, and are nil while it has none.
NSURLRequest *SGSponsorBlockSubmitRequest(NSString *server, NSString *episodeID, SGSponsorBlockDraft *draft,
                                          double duration, NSString *userAgent);
// A vote of `type`, or, with a category, a vote to move the segment there.
NSURLRequest *SGSponsorBlockVoteRequest(NSString *server, NSString *uuid, SGSponsorBlockVote type, NSString *category,
                                        NSString *userAgent);

// Sends once, with no retry and following no redirect. On the main queue: a nil `problem` when the server accepted it,
// else why not. `answered` is NO when it is not known whether it arrived (no answer, or a gateway that gave up).
void SGSponsorBlockSend(NSURLRequest *request, void (^completion)(NSString *problem, BOOL answered));
