#import "SGDJRefusal.h"

@implementation SGDJRefusal {
    NSString *_song, *_context;
    NSString *_after, *_back;     // the uids of the song that followed, and of this one in the queue again
    dispatch_block_t _returns;    // the tap came before the next song
}

- (instancetype)initWithSong:(NSString *)song position:(double)position {
    if (!(self = [super init])) return nil;
    _song = [song copy];
    _position = position;
    return self;
}

- (void)left:(NSString *)song for:(NSString *)uid in:(NSString *)context {
    if (_after || ![song isEqualToString:_song]) return;
    _after = [uid copy];
    _context = [context copy];
    dispatch_block_t returns = _returns;
    _returns = nil;
    if (returns) returns();
}

- (void)undo:(SGDJKeeper *)keeper skip:(void (^)(NSString *))skip {
    _undone = YES;
    if (!_after) {
        __weak SGDJRefusal *weak = self;
        _returns = ^{ [weak undo:keeper skip:skip]; };
        return;
    }
    [keeper bringBack:_song over:_after in:_context done:^(NSString *uid) {
        self->_back = uid;
        if (uid) skip(self->_after);
    }];
}

- (BOOL)isBack:(NSString *)uid { return uid && [uid isEqualToString:_back]; }

@end
