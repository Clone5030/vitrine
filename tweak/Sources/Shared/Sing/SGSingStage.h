// The stage's sound: the parts the voice model gives (the voice, the drums, the bass, everything else) put at places
// around the listener, in a venue, turned as the head turns.
//
// Each part has a home, where it is left exactly as the song has it, whatever its home's angle is drawn at. Moved, its
// middle (left plus right, halved) is panned at equal power, reaches the far ear up to 0.65 ms later and duller, and is
// louder near and quieter far. The sides of the part draw in as it is moved to one side, their power handed to the middle.
// What lies under about 150 Hz stays in the middle for every part but the voice, so the bass sums to mono. The voice's
// place and distance are Spatial voice's, which the stage took over.
//
// The venue is of this file's own making: early reflections off a delay line, then a tail from eight damped delay lines
// that feed each other (a feedback delay network). It hears every part, more of the farther ones, or the voice alone.
//
// Threading: Acts, Run and Reset on the render thread only, allocation and lock free; the setters from any thread. All
// of what they set glides over some 50 ms, so it can follow a finger. With every part home, the head ahead, the width 1 and no venue,
// SGSingStageActs is false and there is nothing to run: the song is untouched, to the bit.
#import <stdbool.h>

typedef enum {
    SGStageVoice, SGStageDrums, SGStageBass, SGStageOther,
    SGStageParts,
    SGStageBand = SGStageParts,   // all but the voice, from a model that gives no more: a place of its own, in Other's part
    SGStagePlaces,
} SGStagePlace;

typedef struct {
    float degrees;   // to the listener's right of straight ahead, -90 to 90
    float meters;    // SGStageNearest to SGStageFarthest
} SGStageSpot;

static const float SGStageNearest = 1, SGStageFarthest = 6.5f;

// Stored by number (SGKeyStageVenue): add at the end.
typedef enum {
    SGStageVenueOff,
    SGStageVenueVoice,    // the studio's room for the voice alone, as Spatial voice had one
    SGStageVenueStudio,
    SGStageVenueClub,
    SGStageVenueHall,
    SGStageVenueOpenAir,
    SGStageVenueCount,
} SGStageVenue;

enum { kSGStageFrames = 512 };   // the most Run takes at a time

typedef struct SGSingStage SGSingStage;

SGSingStage *SGSingStageCreate(void);
void SGSingStageFree(SGSingStage *stage);

SGStageSpot SGStageHome(SGStagePlace place);
// The angle a part at `spot` is heard at, in radians: none at home, the spot's own from some way off it.
float SGStageHeardAngle(SGStagePlace place, SGStageSpot spot);
void SGSingStageSetPlace(SGSingStage *stage, SGStagePlace place, SGStageSpot spot);
// What the whole stage is turned by, in radians to the listener's right (the head turned left).
void SGSingStageSetHead(SGSingStage *stage, float radians);
// The stereo width of all but the voice, 0 to 2, 1 as the song has it.
void SGSingStageSetWidth(SGSingStage *stage, float width);
// `room`, 0 to 1: how much of the venue is heard.
void SGSingStageSetVenue(SGSingStage *stage, SGStageVenue venue, float room);

// Whether there is anything to do: something is off its neutral place, on its way there, or still ringing.
bool SGSingStageActs(SGSingStage *stage);
// Where Run takes each part's sound from, kSGStageFrames a channel: written before each Run.
float *SGSingStageInput(SGSingStage *stage, SGStagePlace part, int channel);
// `left` and `right` hold the song and leave as heard: faded to the parts where they are placed by `amount` (0 to 1), and the
// venue's ringing added. Never past 1: loud moments are turned down over a few milliseconds rather than cut.
void SGSingStageRun(SGSingStage *stage, float rate, float *left, float *right, const float *amount, int frames);
// The sound jumps (a seek, a new rate): nothing of the old rings on.
void SGSingStageReset(SGSingStage *stage);
