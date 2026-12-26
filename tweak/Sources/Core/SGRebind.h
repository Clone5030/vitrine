// Hooks a C function Spotify's binary imports, by pointing the binary's own import slot for it
// (its __got, or __la_symbol_ptr in an older build) at a replacement. Only calls Spotify's own code
// makes go through the new function; the system's frameworks keep calling the original. This is the
// fishhook technique, kept to Spotify's binary, for the few places no Objective-C method stands
// between Spotify and a system call (the audio output unit Music Haptics listens to). The binary is
// the image named Spotify (or named as the bundle's executable): the main executable, or under
// LiveContainer a dylib it dlopens. There it is expected to be loaded and bound before any %ctor runs
// (not yet confirmed by a LiveContainer log); if it is not, the log says so and nothing is rebound.
//
// Threading: call from a %ctor, before Spotify has run; the slots are written without a lock.
#import <Foundation/Foundation.h>

// Returns YES when at least one slot named `symbol` (without the leading underscore) was repointed.
// `original` receives what the first slot held, which is what the replacement calls on.
BOOL SGRebindImport(const char *symbol, void *replacement, void **original);
// The same for a function whose name is not in the binary's symbol table: Spotify's build strips the Swift names there, so
// SGRebindImport says NO to them. It is looked up among what the loaded libraries export, and the slots that hold its
// address are repointed. `original` receives that address.
BOOL SGRebindStrippedImport(const char *symbol, void *replacement, void **original);

// Where the import page cannot be written (a jailbreak that makes Spotify's __DATA_CONST unchangeable: an iPhone 11 on
// Dopamine, iOS 17.5.1), the function itself is hooked with the jailbreak's own hooker, ElleKit's (Substrate's)
// MSHookFunction, when it is in the process or can be loaded. Every caller then goes through `replacement`, the
// system's frameworks too, so a replacement tells Spotify's calls by SGCalledFromMainExecutable and hands the rest to
// `original`, which must be NULL before the call. NO unless SGJailbroken().
BOOL SGHookFunctionInline(void *function, void *replacement, void **original);
// Whether the hooker found is the jailbreak's, not one the app brought inside its bundle: a jailbroken phone, whatever
// way Vitrine came onto it.
BOOL SGJailbroken(void);
// Runs `then` on main, a moment after launch, on a jailbroken phone only. The first answer loads the hooker from four
// places, 4 to 7 ms where none has it, so it is found off main. It is not looked for before the constructors are done:
// they can run inside a dlopen (LiveContainer), whose lock the other thread would wait for while main waited for it.
void SGIfJailbroken(void (^then)(void));
// Whether `returnAddress` (__builtin_return_address(0) of a hooked function) is in the code of Spotify's binary, the
// one SGRebindImport rebinds.
BOOL SGCalledFromMainExecutable(void *returnAddress);
