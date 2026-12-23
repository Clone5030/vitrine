// Submitting and voting, against mock.py (the Keychain is keychain-stub.m here; sim.m has the real one): the id rules, the drafts, the two requests and the refusals.
// The server addresses are build.sh's local mocks, never a real server.
#import <Foundation/Foundation.h>
#import "Shared/SponsorBlock/SGSponsorBlockContribute.h"

static int failures;
#define CHECK(condition) do { if (!(condition)) { failures++; printf("FAIL line %d: %s\n", __LINE__, #condition); } } while (0)

static NSString *server;

static BOOL answered;   // of the last send

static NSString *send(NSURLRequest *request) {
    __block BOOL done = NO;
    __block NSString *result = nil;
    SGSponsorBlockSend(request, ^(NSString *problem, BOOL heard) { result = problem; answered = heard; done = YES; });
    while (!done) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    return result;
}

static NSDictionary *lastPostAt(NSString *base) {
    NSData *data = [NSData dataWithContentsOfURL:[NSURL URLWithString:[base stringByAppendingString:@"/_last"]]];
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
}

static NSDictionary *lastPost(void) {
    return lastPostAt(server);
}

static SGSponsorBlockDraft *draft(NSString *category, NSString *action, double start, double end) {
    SGSponsorBlockDraft *made = [SGSponsorBlockDraft new];
    made.category = category;
    made.action = action;
    made.start = start;
    made.end = end;
    return made;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        server = @(argv[1]);
        if (![server hasPrefix:@"http://127.0.0.1:"]) return 2;
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSArray *keys = @[SGKeySponsorBlockUserIDServer, SGKeySponsorBlockDrafts];
        for (NSString *key in keys) [defaults removeObjectForKey:key];
        NSString *there = @(argv[2]);   // a second mock: another server
        if (![there hasPrefix:@"http://127.0.0.1:"]) return 2;

        // The id: none until asked for, then one that stays; what may be pasted.
        CHECK(SGSponsorBlockUserID(server) == nil && SGSponsorBlockOtherUserIDServer(server) == nil);
        NSString *made = SGSponsorBlockMakeUserID(server);
        CHECK(made.length == 36 && [made isEqualToString:SGSponsorBlockMakeUserID(server)]);
        CHECK(!SGSponsorBlockSetUserID(@"too short", server) && !SGSponsorBlockSetUserID(@"abcdefghijklmnopqrstuvwxyz abcdef", server));
        CHECK(!SGSponsorBlockSetUserID([@"" stringByPaddingToLength:64 withString:@"0f" startingAtIndex:0], server));   // a public id
        CHECK([SGSponsorBlockUserID(server) isEqualToString:made]);
        CHECK(SGSponsorBlockSetUserID(@"  abcdefghijklmnopqrstuvwxyz1234\n", server) && [SGSponsorBlockUserID(server) isEqualToString:@"abcdefghijklmnopqrstuvwxyz1234"]);
        CHECK(![defaults.dictionaryRepresentation.description containsString:@"abcdefghijklmnopqrstuvwxyz1234"]);   // Keychain only
        SGSponsorBlockResetUserID(server);
        CHECK(SGSponsorBlockUserID(server) == nil && ![SGSponsorBlockMakeUserID(server) isEqualToString:made]);

        // One server is scheme, host and port: the path and the case do not matter.
        CHECK([SGSponsorBlockServerName(@"https://Sponsor.Ajay.app:443/api") isEqualToString:@"sponsor.ajay.app"]);
        CHECK(SGSponsorBlockSetUserID(@"public-server-id-000000000000000", @"https://sponsor.ajay.app"));
        CHECK(SGSponsorBlockUserID(@"https://SPONSOR.ajay.app:443/api/") != nil);
        CHECK(SGSponsorBlockUserID(@"http://sponsor.ajay.app") == nil && SGSponsorBlockUserID(@"https://sponsor.ajay.app:444") == nil);
        CHECK(SGSponsorBlockUserID(@"https://sponsor.ajay.app.example") == nil);
        SGSponsorBlockResetUserID(@"https://sponsor.ajay.app");

        // Drafts: several to an episode, replaced by identifier, gone only when deleted.
        SGSponsorBlockDraft *first = draft(@"sponsor", @"skip", 10, -1), *second = draft(@"intro", @"mute", 0, 5);
        SGSponsorBlockSaveDraft(first, @"ep");
        SGSponsorBlockSaveDraft(second, @"ep");
        first.end = 20;
        SGSponsorBlockSaveDraft(first, @"ep");
        NSArray<SGSponsorBlockDraft *> *stored = SGSponsorBlockDrafts(@"ep");
        CHECK(stored.count == 2 && [stored[0].identifier isEqualToString:first.identifier] && stored[0].end == 20);
        CHECK([[defaults dictionaryForKey:SGKeySponsorBlockDrafts][@"ep"] count] == 2);
        CHECK(SGSponsorBlockDrafts(@"other").count == 0);
        SGSponsorBlockDeleteDraft(first, @"ep");
        CHECK(SGSponsorBlockDrafts(@"ep").count == 1);
        SGSponsorBlockDeleteDraft(second, @"ep");
        CHECK([defaults dictionaryForKey:SGKeySponsorBlockDrafts][@"ep"] == nil);

        // What the server would refuse.
        CHECK(!SGSponsorBlockDraftProblem(draft(@"sponsor", @"skip", 1, 2), 100));
        CHECK(!SGSponsorBlockDraftProblem(draft(@"sponsor", @"full", -1, -1), 100));
        CHECK(!SGSponsorBlockDraftProblem(draft(@"intro", @"skip", 1, 1.2), 0));
        CHECK(SGSponsorBlockDraftProblem(draft(@"sponsor", @"skip", 1, 1.2), 100));
        CHECK(SGSponsorBlockDraftProblem(draft(@"intro", @"skip", -1, 5), 100));
        CHECK(SGSponsorBlockDraftProblem(draft(@"intro", @"skip", 5, -1), 100));
        CHECK(SGSponsorBlockDraftProblem(draft(@"intro", @"skip", 5, 5), 100));
        CHECK(SGSponsorBlockDraftProblem(draft(@"intro", @"full", 1, 5), 100));
        CHECK(SGSponsorBlockDraftProblem(draft(@"intro", @"skip", 1, 101), 100));
        CHECK(SGSponsorBlockDraftProblem(draft(@"intro", @"skip", 1, 100.3), 100));
        CHECK(!SGSponsorBlockDraftProblem(draft(@"intro", @"skip", 1, 100), 100));

        // A submission as the server reads it. A custom address ending in /api is not doubled.
        NSString *user = SGSponsorBlockUserID(server), *slashApi = [server stringByAppendingString:@"/api"];
        CHECK(send(SGSponsorBlockSubmitRequest(slashApi, @"ep", draft(@"sponsor", @"skip", 1.23456, 9), 100, @"Vitrine/test")) == nil);
        NSDictionary *post = lastPost(), *body = post[@"body"];
        CHECK([post[@"path"] isEqualToString:@"/api/skipSegments"] && [post[@"agent"] isEqualToString:@"Vitrine/test"]);
        CHECK([body[@"service"] isEqualToString:@"Spotify"] && [body[@"videoID"] isEqualToString:@"ep"]);
        CHECK([body[@"userID"] isEqualToString:user] && [body[@"userAgent"] isEqualToString:@"Vitrine/test"]);
        CHECK([body[@"videoDuration"] doubleValue] == 100);
        NSDictionary *segment = [body[@"segments"] firstObject];
        CHECK(([segment[@"segment"] isEqualToArray:@[@1.235, @9]]));
        CHECK([segment[@"category"] isEqualToString:@"sponsor"] && [segment[@"actionType"] isEqualToString:@"skip"]);
        CHECK(send(SGSponsorBlockSubmitRequest(server, @"ep", draft(@"sponsor", @"full", 3, 4), 0, @"Vitrine/test")) == nil);
        body = lastPost()[@"body"];
        CHECK(body[@"videoDuration"] == nil && ([[body[@"segments"] firstObject][@"segment"] isEqualToArray:@[@0, @0]]));

        // Votes go in the query: a type, or a category and no type.
        CHECK(send(SGSponsorBlockVoteRequest(server, @"uuid", SGSponsorBlockVoteUndo, nil, @"Vitrine/test")) == nil);
        post = lastPost();
        CHECK(([post[@"query"] isEqualToDictionary:@{@"UUID": @"uuid", @"userID": user, @"type": @"20"}]));
        CHECK(send(SGSponsorBlockVoteRequest(server, @"uuid", SGSponsorBlockVoteWrong, @"intro", @"Vitrine/test")) == nil);
        CHECK(([lastPost()[@"query"] isEqualToDictionary:@{@"UUID": @"uuid", @"userID": user, @"category": @"intro"}]));

        // A pasted id with a + or an & arrives as it is.
        NSString *plus = @"abcdefghij+klmnopqrst&uvwxyz=123456";
        CHECK(SGSponsorBlockSetUserID(plus, server));
        CHECK(send(SGSponsorBlockVoteRequest(server, @"uuid", SGSponsorBlockVoteRight, nil, @"Vitrine/test")) == nil);
        CHECK([lastPost()[@"query"][@"userID"] isEqualToString:plus]);
        CHECK(SGSponsorBlockSetUserID(user, server));

        // Refusals carry the server's own words and the status.
        SGSponsorBlockDraft *fine = draft(@"sponsor", @"skip", 1, 9);
        NSString *refusal = send(SGSponsorBlockSubmitRequest(server, @"refuse-409", fine, 100, @"Vitrine/test"));
        CHECK([refusal isEqualToString:@"Segment has already been submitted before. (409)"] && answered);
        CHECK([send(SGSponsorBlockSubmitRequest(server, @"refuse-403", fine, 100, @"Vitrine/test")) containsString:@"mock reason (403)"]);
        CHECK([send(SGSponsorBlockVoteRequest(server, @"refuse-429", SGSponsorBlockVoteRight, nil, @"Vitrine/test")) hasSuffix:@"(429)"]);
        refusal = send(SGSponsorBlockVoteRequest(server, @"refuse-502", SGSponsorBlockVoteRight, nil, @"Vitrine/test"));
        CHECK([refusal hasSuffix:@"(502)"] && ![refusal containsString:@"<"] && !answered);
        CHECK(send(SGSponsorBlockSubmitRequest(server, @"drop-ep", fine, 100, @"Vitrine/test")) != nil && !answered);
        NSString *nobody = @"http://127.0.0.1:1";
        SGSponsorBlockMakeUserID(nobody);
        CHECK(send(SGSponsorBlockVoteRequest(nobody, @"uuid", SGSponsorBlockVoteRight, nil, @"Vitrine/test")) != nil && !answered);
        SGSponsorBlockResetUserID(nobody);
        SGSponsorBlockSetUserID(user, server);

        // The server changed, then a vote: there is nothing to send until the user chooses.
        CHECK(SGSponsorBlockVoteRequest(there, @"uuid", SGSponsorBlockVoteRight, nil, @"Vitrine/test") == nil);
        CHECK([SGSponsorBlockOtherUserIDServer(there) isEqualToString:SGSponsorBlockServerName(server)]);
        // An import changes the address and cannot touch the ids, then a submission: still nothing for that server.
        CHECK(send(SGSponsorBlockSubmitRequest(there, @"ep", fine, 100, @"Vitrine/test")) != nil);
        CHECK(lastPostAt(there).count == 0);
        // A new id there is another one, and leaves the first alone.
        NSString *otherID = SGSponsorBlockMakeUserID(there);
        CHECK(![otherID isEqualToString:user]);
        CHECK(send(SGSponsorBlockSubmitRequest(there, @"ep", fine, 100, @"Vitrine/test")) == nil);
        CHECK([lastPostAt(there)[@"body"][@"userID"] isEqualToString:otherID]);
        // Back to the first server: its own id again.
        CHECK(send(SGSponsorBlockVoteRequest(server, @"uuid", SGSponsorBlockVoteRight, nil, @"Vitrine/test")) == nil);
        CHECK([lastPost()[@"query"][@"userID"] isEqualToString:user]);
        // The existing one, only when chosen.
        SGSponsorBlockResetUserID(there);
        SGSponsorBlockUseOtherUserID(there);
        CHECK([SGSponsorBlockUserID(there) isEqualToString:user]);

        // A redirect to another server is refused, for the id in a body and in a URL.
        SGSponsorBlockResetUserID(there);
        SGSponsorBlockMakeUserID(there);
        NSDictionary *untouched = lastPostAt(there);
        NSString *elsewhere = [@"redirect:" stringByAppendingString:there];
        CHECK([send(SGSponsorBlockSubmitRequest(server, elsewhere, fine, 100, @"Vitrine/test")) hasSuffix:@"(307)"]);
        CHECK([send(SGSponsorBlockVoteRequest(server, elsewhere, SGSponsorBlockVoteRight, nil, @"Vitrine/test")) hasSuffix:@"(307)"]);
        CHECK([lastPostAt(there) isEqualToDictionary:untouched]);

        SGSponsorBlockForgetUserIDs();
        CHECK(SGSponsorBlockUserID(server) == nil && SGSponsorBlockUserID(there) == nil && SGSponsorBlockOtherUserIDServer(there) == nil);

        for (NSString *key in keys) [defaults removeObjectForKey:key];
        printf(failures ? "%d failed\n" : "all passed\n", failures);
        return failures != 0;
    }
}
