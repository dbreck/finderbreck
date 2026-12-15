#ifndef FINDERBRECK_NATIVE_ARCHIVE_H
#define FINDERBRECK_NATIVE_ARCHIVE_H
#include <stdint.h>
#include <stddef.h>
/* ZIP files/directories only. Writes exclusively beneath the supplied staging directory. */
int fb_extract_zip(const char *source, const char *staging, int64_t byte_limit,
                   int entry_limit, char *error, size_t error_size);
#endif
