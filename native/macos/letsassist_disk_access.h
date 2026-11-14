/* Best-effort FDA preflight, not a TCC database query or a permission grant.
 * Keep absence, UNIX permissions and I/O errors distinct from a TCC denial. */
#ifndef LETSASSIST_DISK_ACCESS_H
#define LETSASSIST_DISK_ACCESS_H
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    int state; /* 1 accessible protected file, 0 EPERM, -1 inconclusive */
    int system_error, user_error; /* -1 means not attempted */
} LADiskAccessResult;
typedef int (*LADiskAccessProbe)(const char *path, void *context);

static inline LADiskAccessResult la_disk_access_check(const char *system_path,
        const char *user_path, LADiskAccessProbe probe, void *context) {
    LADiskAccessResult result = {-1, -1, -1};
    result.system_error = probe(system_path, context);
    if (!result.system_error) { result.state = 1; return result; }
    result.user_error = probe(user_path, context);
    if (!result.user_error) result.state = 1;
    else if (result.system_error == EPERM || result.user_error == EPERM)
        result.state = 0;
    return result;
}

/* Open/close only: never read database contents, create files, or follow a
 * replacement symlink. NONBLOCK also avoids hanging on an unexpected FIFO. */
static inline int la_disk_access_probe(const char *path, void *context) {
    (void)context;
    int fd;
    do { fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK); }
    while (fd < 0 && errno == EINTR);
    if (fd < 0) return errno;
    struct stat metadata;
    int status;
    do { status = fstat(fd, &metadata); } while (status < 0 && errno == EINTR);
    int error = status < 0 ? errno : S_ISREG(metadata.st_mode) ? 0 : EINVAL;
    close(fd);
    return error;
}
#endif
