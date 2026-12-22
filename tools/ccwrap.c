/*
 * ccwrap: envoltorio mínimo de compilador para perfilado de builds.
 *
 * Uso:
 *   ccwrap <compilador-real> [argumentos...]
 *
 * Se puede usar como lanzador de CMake (CMAKE_C_COMPILER_LAUNCHER) o en
 * variables como CC="ccwrap clang". Pasa argv sin tocarlo (incluidos los
 * response files @archivo) al compilador real y, si CCWRAP_LOG está definido,
 * agrega una línea TSV por invocación:
 *
 *   tag  kind  compiler  wall_ms  user_ms  sys_ms  maxrss_kb  exit
 *
 * CCWRAP_TAG identifica el paquete/lote (por defecto "-").
 * kind es compile | preprocess | link | other. Se usa fork + execvp + wait4
 * para obtener ru_utime, ru_stime y ru_maxrss (KB en Linux) sin depender de
 * herramientas externas.
 */

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int is_flag(const char *arg, const char *flag)
{
    return strcmp(arg, flag) == 0;
}

/* Revisa un response file @archivo buscando -c/-S/-E/-o sin expandir argv. */
static void scan_response_file(const char *path, int *has_compile,
                               int *has_preprocess, int *has_output)
{
    FILE *f = fopen(path, "r");
    if (!f)
        return;

    char line[4096];
    while (fgets(line, sizeof(line), f)) {
        char *save = NULL;
        for (char *tok = strtok_r(line, " \t\r\n", &save); tok;
             tok = strtok_r(NULL, " \t\r\n", &save)) {
            if (is_flag(tok, "-c") || is_flag(tok, "-S"))
                *has_compile = 1;
            else if (is_flag(tok, "-E"))
                *has_preprocess = 1;
            else if (is_flag(tok, "-o"))
                *has_output = 1;
        }
    }
    fclose(f);
}

static const char *classify(int argc, char **argv)
{
    int has_compile = 0, has_preprocess = 0, has_output = 0;

    for (int i = 2; i < argc; i++) {
        const char *arg = argv[i];
        if (is_flag(arg, "-c") || is_flag(arg, "-S"))
            has_compile = 1;
        else if (is_flag(arg, "-E"))
            has_preprocess = 1;
        else if (is_flag(arg, "-o"))
            has_output = 1;
        else if (arg[0] == '@' && arg[1] != '\0')
            scan_response_file(arg + 1, &has_compile, &has_preprocess,
                               &has_output);
    }

    if (has_compile)
        return "compile";
    if (has_preprocess)
        return "preprocess";
    if (has_output)
        return "link";
    return "other";
}

static long long elapsed_ms(const struct timespec *start,
                            const struct timespec *end)
{
    long long sec = (long long)end->tv_sec - (long long)start->tv_sec;
    long long nsec = (long long)end->tv_nsec - (long long)start->tv_nsec;
    return sec * 1000LL + nsec / 1000000LL;
}

static long long tv_ms(const struct timeval *tv)
{
    return (long long)tv->tv_sec * 1000LL + (long long)tv->tv_usec / 1000LL;
}

static const char *base_name(const char *path)
{
    const char *slash = strrchr(path, '/');
    return slash ? slash + 1 : path;
}

static void write_log(const char *tag, const char *kind, const char *compiler,
                      long long wall_ms, const struct rusage *ru, int code)
{
    const char *path = getenv("CCWRAP_LOG");
    if (!path || !*path)
        return;

    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd < 0) {
        fprintf(stderr, "ccwrap: no se pudo abrir %s: %s\n", path,
                strerror(errno));
        return;
    }

    dprintf(fd, "%s\t%s\t%s\t%lld\t%lld\t%lld\t%ld\t%d\n", tag, kind,
            compiler, wall_ms, tv_ms(&ru->ru_utime), tv_ms(&ru->ru_stime),
            ru->ru_maxrss, code);
    close(fd);
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        fprintf(stderr, "uso: %s <compilador-real> [argumentos...]\n",
                argv[0]);
        return 2;
    }

    const char *tag = getenv("CCWRAP_TAG");
    if (!tag || !*tag)
        tag = "-";
    const char *kind = classify(argc, argv);
    const char *compiler = base_name(argv[1]);

    struct timespec start, end;
    if (clock_gettime(CLOCK_MONOTONIC, &start) != 0) {
        perror("ccwrap: clock_gettime");
        return 1;
    }

    pid_t pid = fork();
    if (pid < 0) {
        perror("ccwrap: fork");
        return 1;
    }
    if (pid == 0) {
        execvp(argv[1], &argv[1]);
        fprintf(stderr, "ccwrap: %s: %s\n", argv[1], strerror(errno));
        _exit(127);
    }

    int status = 0;
    struct rusage ru;
    memset(&ru, 0, sizeof(ru));
    while (wait4(pid, &status, 0, &ru) < 0) {
        if (errno == EINTR)
            continue;
        perror("ccwrap: wait4");
        return 1;
    }

    if (clock_gettime(CLOCK_MONOTONIC, &end) != 0) {
        perror("ccwrap: clock_gettime");
        return 1;
    }

    int code = 1;
    if (WIFEXITED(status))
        code = WEXITSTATUS(status);
    else if (WIFSIGNALED(status))
        code = 128 + WTERMSIG(status);

    write_log(tag, kind, compiler, elapsed_ms(&start, &end), &ru, code);
    return code;
}
