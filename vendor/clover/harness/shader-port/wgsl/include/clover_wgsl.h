#ifndef CLOVER_WGSL_H
#define CLOVER_WGSL_H
#ifdef __cplusplus
extern "C" {
#endif
/* Input: fully assembled, NUL-terminated UTF-8 WGSL, valid for this call.
 * Output: owned NUL-terminated UTF-8 MSL, or NULL on failure.
 * If error != NULL, *error is reset to NULL, then set to an owned diagnostic
 * on failure. Free both kinds of result only with clover_free().
 * error must not alias wgsl. Never pass an already-owned value via *error:
 * free it first. Independent calls are thread-safe.
 */
char *clover_msl(const char *wgsl, char **error);
/* NULL is allowed; other pointers must be unfreed results from this API. */
void clover_free(char *p);
#ifdef __cplusplus
}
#endif
#endif
