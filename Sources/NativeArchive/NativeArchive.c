#include "NativeArchive.h"
#include "vendor/archive.h"
#include "vendor/archive_entry.h"
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

static int parent_for(int root, char *path, char **leaf) {
    int current = dup(root);
    if (current < 0) return -1;
    char *part = path;
    while (1) {
        char *slash = strchr(part, '/');
        if (!slash) { *leaf = part; return current; }
        *slash = 0;
        if (mkdirat(current, part, 0700) != 0 && errno != EEXIST) { close(current); return -1; }
        int next = openat(current, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        close(current);
        if (next < 0) return -1;
        current = next; part = slash + 1;
    }
}
static int safe_path(const char *path) {
    if (!path || !*path || *path == '/' || strlen(path) >= PATH_MAX || strchr(path, '\\') || strchr(path, ':')) return 0;
    const char *part = path;
    for (const char *p = path; ; p++) {
        if (*p == '/' || *p == 0) {
            size_t n = (size_t)(p - part);
            if (n == 0 || (n == 1 && part[0] == '.') || (n == 2 && part[0] == '.' && part[1] == '.')) return 0;
            if (!*p || !p[1]) return 1;
            part = p + 1;
        }
    }
}
int fb_extract_zip(const char *source, const char *staging, int64_t byte_limit,
                   int entry_limit, char *error, size_t error_size) {
    int input = -1, root = -1, output = -1, parent = -1, result = -1;
    char *path = NULL;
    const char *message = "Archive extraction failed";
    struct archive *reader = archive_read_new();
    struct archive_entry *entry = NULL;
    if (!reader) { snprintf(error, error_size, "Unable to allocate Archive reader"); return -1; }
    archive_read_support_format_zip(reader);
    archive_read_support_format_tar(reader);
    // Require built-in decompressors. Do not spawn external filter commands.
    if (archive_read_support_filter_gzip(reader) != ARCHIVE_OK ||
        archive_read_support_filter_bzip2(reader) != ARCHIVE_OK) {
        message = "Required archive filters are unavailable";
        goto cleanup;
    }
    input = open(source, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    root = open(staging, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    struct stat info;
    if (input < 0 || root < 0 || fstat(input, &info) != 0 || !S_ISREG(info.st_mode)) { message = "Archive or staging path is unavailable or unsupported"; goto cleanup; }
    if (archive_read_open_fd(reader, input, 65536) != ARCHIVE_OK) { message = archive_error_string(reader); goto cleanup; }
    int count = 0, status;
    int64_t total = 0;
    while ((status = archive_read_next_header(reader, &entry)) == ARCHIVE_OK) {
        if (archive_filter_count(reader) > 2) { message = "Nested compression is unsupported"; goto cleanup; }
        if (++count > entry_limit) { message = "Archive exceeds the entry limit"; goto cleanup; }
        const char *name = archive_entry_pathname(entry);
        mode_t type = archive_entry_filetype(entry);
        if (name && (archive_format(reader) & ARCHIVE_FORMAT_BASE_MASK) == ARCHIVE_FORMAT_TAR) {
            while (strncmp(name, "./", 2) == 0) name += 2;
            if ((!*name || strcmp(name, ".") == 0) && type == AE_IFDIR &&
                !archive_entry_symlink(entry) && !archive_entry_hardlink(entry)) continue;
        }
        if (!safe_path(name)) { message = "Archive contains an unsafe or unsupported path"; goto cleanup; }
        if (archive_entry_symlink(entry) || archive_entry_hardlink(entry) || (type != AE_IFREG && type != AE_IFDIR)) { message = "Archive contains a link or special item; only regular files and folders are supported"; goto cleanup; }
        if (archive_entry_is_encrypted(entry) > 0) { message = "Encrypted Archive entries are unsupported"; goto cleanup; }
        if (archive_entry_size(entry) > byte_limit - total) { message = "Archive exceeds the expanded byte limit"; goto cleanup; }
        path = strdup(name);
        if (!path) { message = "Unable to allocate Archive path"; goto cleanup; }
        size_t length = strlen(path);
        if (length && path[length - 1] == '/') path[length - 1] = 0;
        char *leaf = NULL;
        parent = parent_for(root, path, &leaf);
        if (parent < 0) { message = "Cannot create Archive parent folders safely"; goto cleanup; }
        if (type == AE_IFDIR) {
            if (mkdirat(parent, leaf, 0700) != 0 && errno != EEXIST) { message = "Cannot create Archive folder"; goto cleanup; }
            output = openat(parent, leaf, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
            if (output < 0) { message = "Archive folder conflicts with another entry"; goto cleanup; }
            if (archive_read_data_skip(reader) != ARCHIVE_OK) { message = archive_error_string(reader); goto cleanup; }
        } else {
            output = openat(parent, leaf, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
            if (output < 0) { message = "Archive repeats a filename or conflicts with another entry"; goto cleanup; }
            char buffer[65536];
            la_ssize_t amount;
            while ((amount = archive_read_data(reader, buffer, sizeof(buffer))) > 0) {
                if (amount > byte_limit - total) { message = "Archive exceeds the expanded byte limit"; goto cleanup; }
                total += amount;
                ssize_t offset = 0;
                while (offset < amount) {
                    ssize_t written = write(output, buffer + offset, (size_t)(amount - offset));
                    if (written < 0 && errno == EINTR) continue;
                    if (written <= 0) { message = "Unable to write extracted data"; goto cleanup; }
                    offset += written;
                }
            }
            if (amount < 0) { message = archive_error_string(reader); goto cleanup; }
        }
        close(output); output = -1; close(parent); parent = -1;
        free(path); path = NULL;
    }
    if (status != ARCHIVE_EOF) { message = archive_error_string(reader); goto cleanup; }
    if (archive_read_close(reader) != ARCHIVE_OK) { message = archive_error_string(reader); goto cleanup; }
    result = 0;
cleanup:
    if (result != 0) snprintf(error, error_size, "%s", message ? message : "Invalid Archive archive");
    if (output >= 0) close(output);
    if (parent >= 0) close(parent);
    free(path);
    archive_read_free(reader);
    if (input >= 0) close(input);
    if (root >= 0) close(root);
    return result;
}
