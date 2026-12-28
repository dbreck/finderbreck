#include "NativeCopy.h"
#include <copyfile.h>
#include <errno.h>
#include <libgen.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <sys/stat.h>
struct fb_context { void *user; fb_copy_observer observer; int error; int remote; };
/* Many file servers can't store extended attributes. Everything else about the file still copies, as it does in
   Finder. A resource fork is part of the file's contents, so losing one is still an error. */
static int fb_can_skip(int what, copyfile_state_t state, const struct fb_context *context) {
    if (!context->remote || what != COPYFILE_COPY_XATTR) return 0;
    if (errno != EPERM && errno != EACCES && errno != ENOTSUP && errno != EOPNOTSUPP && errno != EINVAL && errno != ENOATTR && errno != E2BIG) return 0;
    const char *name = NULL;
    return copyfile_state_get(state, COPYFILE_STATE_XATTRNAME, &name) == 0 && name && strcmp(name, "com.apple.ResourceFork") != 0;
}
static int fb_is_remote(const char *destination) {
    char path[PATH_MAX], parent[MAXPATHLEN];
    struct statfs volume;
    if (strlcpy(path, destination, sizeof path) >= sizeof path || !dirname_r(path, parent)) return 0;
    return statfs(parent, &volume) == 0 && !(volume.f_flags & MNT_LOCAL);
}
static int fb_status(int what, int stage, copyfile_state_t state, const char *source, const char *destination, void *opaque) {
    (void)destination;
    struct fb_context *context = opaque;
    if (stage == COPYFILE_ERR) {
        if (fb_can_skip(what, state, context)) return COPYFILE_CONTINUE;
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
    struct fb_context context = { user, observer, 0, fb_is_remote(destination) };
    int result = copyfile_state_set(state, COPYFILE_STATE_STATUS_CTX, &context);
    if (!result) result = copyfile_state_set(state, COPYFILE_STATE_STATUS_CB, fb_status);
    if (!result) result = copyfile(source, destination, state, COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_EXCL | COPYFILE_NOFOLLOW);
    int error = result ? (context.error ? context.error : (errno ? errno : EIO)) : 0;
    copyfile_state_free(state);
    return error;
}
