#include "ProjectFilesystem.h"

#include <fcntl.h>

int rc_open_new_file_at(int parent, const char *name, mode_t mode) {
    return openat(parent, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode);
}
