#!/usr/bin/env python3
"""Small pieces of source for each rule of scripts/check-mistakes.py, and how many mistakes it finds in them. Run by scripts/check.sh."""
import importlib.util
import pathlib
import sys
import tempfile

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('mistakes', pathlib.Path(__file__).resolve().parent.parent / 'check-mistakes.py')
mistakes = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mistakes)

PIECES = {}
# --- weak
PIECES['weak'] = [
    ('__weak P *w = self; go(^{ P *me = w; me->_a = 1; });', 1),
    ('__weak P *w = self; go(^{ P *me = w; SGLog(@"%@", me); me->_a = 1; });', 1),
    ('__weak P *w = self; go(^{ P *me = w; if (busy()) [me rest]; if (!me->_a) [me go]; });', 1),
    ('P *o = self.owner; o->_a = 1;', 1),
    ('__weak P *w = self; go(^{ P *me = w; if (!me) return; me->_a = 1; });', 0),
    ('__weak P *w = self; go(^{ P *me = w; if (!me || me.done) return; me->_a = 1; });', 0),
    ('__weak P *w = self; go(^{ P *me = w; if (![me isOn]) return; me->_a = 1; });', 0),
    ('__weak P *w = self; go(^{ P *me = w; if (me) { me->_a = 1; } });', 0),
    ('P *item = other; P *x = item; x->_a = 3;', 0),
]
# --- english
PIECES['english'] = [
    ('b.accessibilityLabel = @"Volume";', 1),
    ('b.accessibilityLabel = SGL(@"Volume");', 0),
    ('g.accessibilityLabel = g.largeContentTitle = up ? @"Lyrics" : @"Transcript";', 2),
    ('SGShowNotice(self, @"Not an image", nil);', 1),
    ('[UIMenu menuWithTitle:@"Lyrics Source" children:x];', 1),
    ('[l setText:@"Hello there"];', 1),
    ('l.text = @"Spotify";', 0),
    ('l.text = @"Spotify %@";', 0),
    ('l.text = @"%.0f kHz";', 0),
    ('l.text = @"%ld kbps";', 0),
    ('l.text = @"Apple Intelligence";', 0),
    ('[N initWithName:@"A Thing" object:nil];', 0),
    ('l.text = @"Open Spotify";', 1),
    ('l.text = @"Spotify\'s options did not load";', 1),
    ('l.title = @"%@"; #pragma "', 0),
    ('row.title = @"Known";', 0),
    ('row.accessibilityLabel = @"Known";', 1),
]
# --- direction
PIECES['direction'] = [
    ('l.frame = CGRectMake(16, 0, 200, 20);', 1),
    ('l.frame = CGRectMake(0, 0, 200, 20);', 0),
    ('l.frame = CGRectMake(16.f, 0, w - 40, 20);', 1),
    ('l.frame = CGRectMake(kInset, 0, w - kInset * 2, 20);', 0),
    ('l.frame = CGRectMake(kInset, 0, w - 2 * kInset, 20);', 0),
    ('l.frame = CGRectMake(kInset, 0, w - kInset - kInset, 20);', 0),
    ('l.frame = CGRectMake(16.0, 0, w - 32.0, 20);', 0),
    ('i.frame = CGRectMake(12, 12, 24, 24);', 0),
    ('i.frame = CGRectMake(centerX, 0, 24, 24);', 0),
    ('[l setFrame:CGRectMake(16, 0, 200, 20)];', 1),
    ('BOOL rtl = 0; l.frame = CGRectMake(16, 0, 200, 20);', 0),
]
# --- repeats
PIECES['repeats'] = [
    ('_t = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:b];', 1),
    ('_t = [NSTimer scheduledTimerWithTimeInterval:1 repeats:NO block:b];', 0),
    ('_t = [NSTimer scheduledTimerWithTimeInterval:1 repeats:false block:b];', 0),
    ('_t = [[NSTimer alloc] initWithFireDate:d interval:1 repeats:YES block:b];', 1),
    ('// repeats: no report tells it; ends with the song\n    // timer: exact (x)\n    _t = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:b];', 0),
    ('dispatch_source_set_timer(_t, dispatch_time(DISPATCH_TIME_NOW, 5), DISPATCH_TIME_FOREVER, 1);', 0),
    ('dispatch_source_set_timer(_t, dispatch_time(DISPATCH_TIME_NOW, 5), NSEC_PER_SEC, 1);', 1),
]
# --- end

wrong = 0
with tempfile.TemporaryDirectory() as folder:
    path = pathlib.Path(folder) / 'T.m'
    for name, pieces in PIECES.items():
        rule = getattr(mistakes, name)
        for code, count in pieces:
            path.write_text('@interface P\n@property (nonatomic, weak) P *owner;\n@end\n@implementation P\n'
                            '- (void)a {\n    __weak P *item = self;\n}\n- (void)b {\n    ' + code + '\n}\n@end\n', encoding='utf-8')
            source = mistakes.Source(path, 'T.m')
            found = len(list(rule(source, {'Known'}) if name == 'english' else rule(source)))
            if found != count:
                print(f'{name}: {found} found and not {count} in: {code}', file=sys.stderr)
                wrong += 1
sys.exit(1 if wrong else 0)
