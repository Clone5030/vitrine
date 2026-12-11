// The list player's mixer thread hands its sound to the driver through a token bucket: 10 s of frames up front,
// then sample rate x 1.2 / 1000 frames for each millisecond that passes. Speed through SpeedPitch.x drains the
// mixer faster than that, so at 1.5x the bucket is empty after about 30 s and from then on the core delivers
// 1.2x; the player reports buffering, and the sound pauses and resumes (issue #103, notes/speed-rebuffer.md).
// No driver or buffer setting changes the refill.
//
// The bucket's clock is a std::function whose target tail-calls std::chrono::steady_clock::now, so the
// return address that call sees is in the bucket itself. Its two reads are told by the code they return to
// (one of each in 9.1.78 to 9.2.4; 9.1.90 at 0x104cfea50 and 0x104cfea94):
//
//   elapsed:  bl clock; ldp x9, x8, [bucket, #0x30]; sub; mov w10, #0x4240; movk w10, #0xf, lsl #16; sdiv
//   last:     add x0, bucket, #0x10; bl clock; str x0, [bucket, #0x38]
//
// Those two reads get a timeline that runs max(1, speed) times as fast, so the bucket refills at 1.2x the
// chosen speed. Every other caller gets the real time. The warped timeline starts equal to the real one and is
// never behind it; it is used only once both reads have been seen, so the bucket never subtracts a real time
// from a warped one, and the first warped elapsed read at most refills a little early.
//
// Threading: now() runs on any thread and takes no lock and allocates nothing. The timeline changes on the
// main thread only, under a sequence count.
#import "SGMixerLimit.h"
#import <dlfcn.h>
#import <stdatomic.h>
#import "Core/SGCore.h"
#import "Core/SGRebind.h"

static const char *const kSteadyNow = "_ZNSt3__16chrono12steady_clock3nowEv";

// The time_point's nanoseconds, returned in x0.
typedef int64_t (*SteadyNow)(void);
static SteadyNow sg_realNow;
static BOOL sg_inline;   // hooked in place: every caller in the process comes through

// warped = warpedBase + (real - base) * rate. Odd sequence: being written.
static atomic_uint sg_seq;
static _Atomic int64_t sg_base, sg_warpedBase;
static _Atomic float sg_rate = 1;

enum { kElapsedRead = 1, kLastRead = 2, kBothReads = kElapsedRead | kLastRead };
static atomic_uint sg_readsSeen;
// Until the speed first leaves 1x the warped timeline is the real one, and no call is looked at.
static atomic_bool sg_warping;

static int64_t warped(int64_t real) {
    for (;;) {
        unsigned seq = atomic_load_explicit(&sg_seq, memory_order_acquire);
        if (seq & 1) continue;
        int64_t base = atomic_load_explicit(&sg_base, memory_order_relaxed);
        int64_t warpedBase = atomic_load_explicit(&sg_warpedBase, memory_order_relaxed);
        float rate = atomic_load_explicit(&sg_rate, memory_order_relaxed);
        atomic_thread_fence(memory_order_acquire);
        if (atomic_load_explicit(&sg_seq, memory_order_relaxed) == seq) return warpedBase + (int64_t)((double)(real - base) * rate);
    }
}

// Which of the bucket's reads returns to `ret`, 0 for neither. Mask out the registers, keep the opcode and
// the immediates.
static unsigned bucketRead(const uint32_t *ret) {
    uint32_t next = ret[0];
    // ldp xA, xB, [xN, #0x30], then within four: mov wN, #0x4240; movk wN, #0xf, lsl #16 (1,000,000)
    if ((next & 0xFFC00000) == 0xA9400000 && ((next >> 15) & 0x7F) == 0x30 / 8) {
        for (int i = 1; i < 5; i++) {
            if ((ret[i] & 0x7FFFFFE0) == 0x52884800 && (ret[i + 1] & 0x7FFFFFE0) == 0x72A001E0) return kElapsedRead;
        }
        return 0;
    }
    // str x0, [xN, #0x38], with add x0, xN, #0x10 (the clock) before the call
    if ((next & 0xFFFFFC1F) == 0xF9000000 + ((0x38 / 8) << 10)) {
        uint32_t add = ret[-2];
        BOOL sameBucket = ((add >> 5) & 31) == ((next >> 5) & 31);
        return (add & 0xFFFFFC1F) == 0x91000000 + (0x10 << 10) && sameBucket ? kLastRead : 0;
    }
    return 0;
}

static int64_t now(void) {
    void *returnAddress = __builtin_return_address(0);
    int64_t real = sg_realNow();
    if (!atomic_load_explicit(&sg_warping, memory_order_relaxed)) return real;
    if (sg_inline && !SGCalledFromMainExecutable(returnAddress)) return real;
    unsigned read = bucketRead(returnAddress);
    if (!read) return real;
    unsigned seen = atomic_fetch_or_explicit(&sg_readsSeen, read, memory_order_relaxed) | read;
    return seen == kBothReads ? warped(real) : real;
}

BOOL SGMixerLimitInstall(void) {
    BOOL taken = SGRebindImport(kSteadyNow, (void *)now, (void **)&sg_realNow);
    if (!taken) {
        void *function = dlsym(RTLD_DEFAULT, kSteadyNow);
        // Set first: once hooked, a call can arrive before the hook returns.
        sg_inline = YES;
        taken = function && SGHookFunctionInline(function, (void *)now, (void **)&sg_realNow);
    }
    if (!taken) {
        SGLog(@"mixer limit: Spotify's steady_clock::now could be neither rebound nor hooked; above 1.2x the sound pauses");
        return NO;
    }
    int64_t start = sg_realNow();
    atomic_store(&sg_base, start);
    atomic_store(&sg_warpedBase, start);
    return YES;
}

void SGMixerLimitSetSpeed(float speed) {
    if (!sg_realNow) return;
    float rate = fmaxf(1, speed);
    if (rate == atomic_load(&sg_rate)) return;
    atomic_store(&sg_warping, true);
    // Rebased where the old rate has it, so the timeline never jumps.
    int64_t real = sg_realNow();
    int64_t at = warped(real);
    atomic_fetch_add_explicit(&sg_seq, 1, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);
    atomic_store_explicit(&sg_base, real, memory_order_relaxed);
    atomic_store_explicit(&sg_warpedBase, at, memory_order_relaxed);
    atomic_store_explicit(&sg_rate, rate, memory_order_relaxed);
    atomic_fetch_add_explicit(&sg_seq, 1, memory_order_release);
    unsigned seen = atomic_load(&sg_readsSeen);
    SGLog(@"mixer limit: follows %.2fx (Spotify's bucket %@)", rate,
          seen == kBothReads ? @"seen" : seen ? @"half seen, so it stays at 1.2x" : @"not seen yet");
}
