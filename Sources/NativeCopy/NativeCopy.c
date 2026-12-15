#include "NativeCopy.h"
#include <copyfile.h>
#include <errno.h>
#include <sys/stat.h>
struct fb_context { void *user; fb_copy_observer observer; int error; };
static int fb_status(int what, int stage, copyfile_state_t state, const char *source, const char *destination, void *opaque) {
    (void)destination;
    struct fb_context *context = opaque;
    if (stage == COPYFILE_ERR) {
        context->error = errno ? errno : EIO;
        return COPYFILE_QUIT;
    }
    off_t bytes = -1;
    if (what == COPYFILE_COPY_DATA && stage == COPYFILE_PROGRESS) {
        if (copyfile_state_get(state, COPYFILE_STATE_COPIED, &bytes)) bytes = -1;
    }
    if (context->observer(context->user, source, bytes)) {
        context->error = ECANCELED;
        errno = ECANCELED;
        return COPYFILE_QUIT;
    }
    return COPYFILE_CONTINUE;
}
int fb_copy(const char *source, const char *destination, void *user, fb_copy_observer observer) {
    struct stat existing;
    if (lstat(destination, &existing) == 0) return EEXIST;
    if (errno != ENOENT) return errno;
    copyfile_state_t state = copyfile_state_alloc();
    if (!state) return ENOMEM;
    struct fb_context context = { user, observer, 0 };
    int result = copyfile_state_set(state, COPYFILE_STATE_STATUS_CTX, &context);
    if (!result) result = copyfile_state_set(state, COPYFILE_STATE_STATUS_CB, fb_status);
    if (!result) result = copyfile(source, destination, state, COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_EXCL | COPYFILE_NOFOLLOW);
    int error = result ? (context.error ? context.error : (errno ? errno : EIO)) : 0;
    copyfile_state_free(state);
    return error;
}
