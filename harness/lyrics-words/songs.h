// Two made-up songs in the same plain English, for the checks of another song's words (SGLyricsAreOtherSongs).
#import <Foundation/Foundation.h>
static inline NSArray<NSString *> *SGMadeUpSong(void) {
    return @[@"I left the kettle on the stove and you were at the door", @"We counted all the paper boats along the kitchen floor",
             @"And if the rain is coming in then let it find the bed", @"You said the roof would hold for now and this is what you said",
             @"Oh carry me across the yard before the lamps go out", @"There is a ladder in the shed that no one talks about",
             @"I know the baker has a bell he only rings for you", @"So take the bread and take the salt and take the window too",
             @"My little brother keeps a wooden fish that never saw the sea", @"It has a hook, it has a name, it always looks at me"];
}
static inline NSArray<NSString *> *SGMadeUpOtherSong(void) {
    return @[@"The tractor in the morning field is painted like the sky", @"You wave at me with both your gloves and never tell me why",
             @"I have a pocket full of nails, a hammer and a plan", @"To build a bridge for all the geese and one for every man",
             @"And you can keep the yellow coat, it is too small for two", @"The mayor wants it on the hill, the hill wants something new",
             @"So let me drive you to the lake, the lake is made of tin", @"We park beside the orange tree and let the evening in",
             @"Now if you hear the engine cough, that is the way it sings", @"It says the road is what it is and so are other things"];
}
// The first song as an explicit version has it: one word for one at a line's start, inside it and at its end, two for one, one for two,
// and a word the clean one leaves out.
static inline NSArray<NSString *> *SGMadeUpExplicitSong(void) {
    NSMutableArray<NSString *> *song = [SGMadeUpSong() mutableCopy];
    song[1] = @"We counted all the paper boats along the kitchen shit";
    song[3] = @"Bitch said the roof would hold for now and this is what you said";
    song[4] = @"Oh carry this shit across the yard before the lamps go out";
    song[6] = @"I know the baker has a weed he only rings for you";
    song[7] = @"So take the bread and take the salt and take the fucking window too";
    song[8] = @"My bitch keeps a wooden fish that never saw the sea";
    return song;
}
