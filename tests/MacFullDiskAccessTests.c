#include "../native/macos/letsassist_disk_access.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { int system_error, user_error, calls; } Fixture;
static int probe(const char *path, void *context) {
    Fixture *f = context;
    assert(!strcmp(path, f->calls ? "user" : "system"));
    return f->calls++ ? f->user_error : f->system_error;
}
static void check(int system_error, int user_error, int state) {
    Fixture f = {system_error, user_error, 0};
    LADiskAccessResult r = la_disk_access_check("system", "user", probe, &f);
    assert(r.state == state && r.system_error == system_error);
    assert(f.calls == (system_error ? 2 : 1));
    assert(r.user_error == (system_error ? user_error : -1));
}
int main(void) {
    /* macOS 27: absent/blocked user path cannot override usable system access. */
    check(0, ENOENT, 1); check(0, EPERM, 1);
    /* UNIX ACLs on the system path do not invalidate an older usable probe. */
    check(EACCES, 0, 1); check(ENOENT, 0, 1); check(EPERM, 0, 1);
    check(EPERM, ENOENT, 0); check(ENOENT, EPERM, 0);
    check(EPERM, EPERM, 0);
    check(ENOENT, ENOENT, -1); check(EACCES, ENOENT, -1);
    check(EACCES, EACCES, -1); check(EIO, ENOENT, -1);
    check(EMFILE, ENOENT, -1); check(ELOOP, ENOENT, -1);
    /* No cached grant: revocation is observed on the very next check. */
    check(0, 0, 1); check(EPERM, EPERM, 0); check(0, 0, 1);
    char directory[] = "/tmp/LetsAssistDiskAccess.XXXXXX";
    assert(mkdtemp(directory));
    char file[256], link[256];
    snprintf(file, sizeof(file), "%s/protected-fixture", directory);
    snprintf(link, sizeof(link), "%s/link", directory);
    int fd = open(file, O_WRONLY | O_CREAT | O_EXCL, 0600); assert(fd >= 0);
    assert(write(fd, "fixture", 7) == 7); close(fd);
    assert(la_disk_access_probe(file, NULL) == 0);
    assert(la_disk_access_probe(directory, NULL) == EINVAL);
    assert(!symlink(file, link));
    assert(la_disk_access_probe(link, NULL) != 0);
    assert(!unlink(link) && !unlink(file));
    assert(la_disk_access_probe(file, NULL) == ENOENT);
    assert(!rmdir(directory));
    puts("PASS FDA: macOS 27 absent user path, legacy fallback, unknown/denial, revocation, read-only handles and symlink rejection");
    return 0;
}
