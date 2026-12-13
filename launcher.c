/*
 * activity-archive launcher
 * =========================
 * Part of ~/Local/activity-archive. Read archive.sh first: its header explains
 * the whole system. This file is only the small program that launchd starts.
 *
 * Why a compiled launcher instead of letting launchd run archive.sh directly:
 *   archive.sh reads knowledgeC.db, ~/Library/Biome and Safari's history,
 *   which macOS privacy protection (TCC) only lets a process read if it has
 *   Full Disk Access. For a launchd job, TCC checks the program launchd
 *   started (the "responsible process"), and every child it spawns is checked
 *   the same way. If launchd ran /bin/zsh directly, Full Disk Access would
 *   have to be given to /bin/zsh, and so to every zsh script that any
 *   background job runs. Instead it is given to this one binary, which starts
 *   `/bin/zsh -f archive.sh` as a child and waits for it. (It must spawn and
 *   wait, not exec: after an exec TCC would see /bin/zsh again.)
 *
 * Consequences worth knowing:
 *   - All logic lives in archive.sh, so archive.sh can be edited freely
 *     without touching the Full Disk Access setting.
 *   - This binary is ad-hoc signed, so rebuilding it changes its signature
 *     and macOS silently stops honouring the old Full Disk Access entry.
 *     After any rebuild: System Settings > Privacy & Security > Full Disk
 *     Access, remove "activity-archive", then add bin/activity-archive again.
 *     There is normally no reason to rebuild it.
 *   - Trade-off: any program running as this user that can edit archive.sh
 *     could get Full Disk Access at the next run. Chosen on 2026-11-03 as
 *     smaller than the alternative of giving Full Disk Access to /bin/zsh.
 *
 * Build (from the activity-archive folder):
 *   clang -O2 -Wall -Wextra -o bin/activity-archive launcher.c
 */

#include <errno.h>
#include <libgen.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>

extern char **environ;

int main(int argc, char *argv[]) {
    char exe[PATH_MAX], resolved[PATH_MAX], script[PATH_MAX];
    uint32_t size = sizeof exe;

    /* archive.sh sits one level above bin/, wherever the folder is moved. */
    if (_NSGetExecutablePath(exe, &size) != 0 || realpath(exe, resolved) == NULL) {
        fprintf(stderr, "activity-archive: cannot locate own executable\n");
        return 70;
    }
    snprintf(script, sizeof script, "%s/../archive.sh", dirname(resolved));

    /* /bin/zsh -f archive.sh [any arguments given to the launcher] */
    char **args = calloc((size_t)argc + 3, sizeof *args);
    if (args == NULL) {
        return 70;
    }
    args[0] = "/bin/zsh";
    args[1] = "-f"; /* skip the user's zsh startup files */
    args[2] = script;
    for (int i = 1; i < argc; i++) {
        args[i + 2] = argv[i];
    }

    pid_t pid;
    int err = posix_spawn(&pid, "/bin/zsh", NULL, NULL, args, environ);
    if (err != 0) {
        fprintf(stderr, "activity-archive: cannot start %s: %s\n", script, strerror(err));
        return 71;
    }

    int status;
    while (waitpid(pid, &status, 0) == -1) {
        if (errno != EINTR) {
            perror("activity-archive: waitpid");
            return 72;
        }
    }
    if (WIFEXITED(status)) {
        return WEXITSTATUS(status);
    }
    return 128 + WTERMSIG(status);
}
