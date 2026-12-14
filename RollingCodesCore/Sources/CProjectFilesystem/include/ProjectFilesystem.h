#ifndef ROLLING_CODES_PROJECT_FILESYSTEM_H
#define ROLLING_CODES_PROJECT_FILESYSTEM_H

#include <sys/types.h>

int rc_open_new_file_at(int parent, const char *name, mode_t mode);

#endif
