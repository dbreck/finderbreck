#ifndef FINDERBRECK_NATIVE_COPY_H
#define FINDERBRECK_NATIVE_COPY_H
#include <stdint.h>
typedef int (*fb_copy_observer)(void *context, const char *path, int64_t bytes);
/* Returns zero or a POSIX error. Observer returns nonzero to cancel. */
int fb_copy(const char *source, const char *destination, void *context, fb_copy_observer observer);
#endif
