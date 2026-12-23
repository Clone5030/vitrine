// Counts, for every library in the process, the calls a render thread must not make. Loaded with the harness.
#import <stdbool.h>
#import <os/lock.h>
#import <pthread.h>
#import <stdlib.h>

bool sg_rendering;
unsigned sg_forbidden;

#define FORBID(ret, name, params, args) \
    static ret name##Counted params { if (sg_rendering && pthread_main_np()) sg_forbidden++; return name args; } \
    __attribute__((used, section("__DATA,__interpose"))) static const struct { const void *mine, *theirs; } name##Pair = {(const void *)name##Counted, (const void *)name};

FORBID(void *, malloc, (size_t size), (size))
FORBID(void *, calloc, (size_t count, size_t size), (count, size))
FORBID(void *, realloc, (void *block, size_t size), (block, size))
FORBID(void, free, (void *block), (block))
FORBID(int, pthread_mutex_lock, (pthread_mutex_t *lock), (lock))
FORBID(void, os_unfair_lock_lock, (os_unfair_lock_t lock), (lock))
