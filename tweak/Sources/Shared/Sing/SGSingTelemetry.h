// The opt-in debug report for Sing's voice model, in this file alone (and one call from the engine's worker, one from
// its failure path), so it can be taken out by deleting the file and those two calls.
//
// A build made with SG_TELEMETRY_URL (the workflow's telemetry_url input) posts a short text to that address at most
// every 90 s while Sing's worker is running: the build, the song, a summary of the windows since the last post (count,
// time, windows over the 1.5 s hop, failures, the lead), the device (heat, memory), the last window lines and a few
// events (a track change, the lead's clock every 5 s). A build made without the address does nothing here.
#import <Foundation/Foundation.h>
#import "SGSingEngine.h"


// A window separated: its time in seconds and the frames it holds. Called on the engine's worker thread.
void SGSingTelemetryWindow(SGSingEngine *engine, double seconds, int windowFrames);
// A window the model failed, with the reason.
void SGSingTelemetryFailed(NSString *why);
// A flush or a rewind of the held sound, with the reason and the seconds.
void SGSingTelemetryEvent(NSString *text);
// A line of the loader's log (a load starting, finishing, dropped or failed), in the report's Loader: block.
void SGSingTelemetryLoader(NSString *text);
// Starts the reports at launch, so they also post while Karaoke is not running (every 3 minutes, and at once for an event such as a pause).
void SGSingTelemetryBegin(void);
