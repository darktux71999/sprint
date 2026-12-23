/*
 * ccwrap: envoltorio mínimo de compilador para perfilado y distcc.
 *
 * Uso:
 *   ccwrap <compilador-real> [argumentos...]
 *
 * Se puede usar como lanzador de CMake (CMAKE_C_COMPILER_LAUNCHER) o en
 * variables como CC="ccwrap clang". Pasa argv al compilador real y, si
 * CCWRAP_LOG está definido, agrega una línea TSV por invocación:
 *
 *   tag  kind  compiler  wall_ms  user_ms  sys_ms  maxrss_kb  exit
 *
 * CCWRAP_TAG identifica el paquete/lote (por defecto "-").
 * kind es compile | preprocess | link | other. Se usa fork + execvp + wait4
 * para obtener ru_utime, ru_stime y ru_maxrss (KB en Linux) sin depender de
 * herramientas externas.
 *
 * Modo distcc:
 *   CCWRAP_DISTCC=/ruta/a/distcc
 *   CCWRAP_DISTCC_TARGET=x86_64-pc-linux-musl   (opcional)
 *
 * Si CCWRAP_DISTCC está definido, las compilaciones (-c) que no sean PGO,
 * LTO ni -march/-mtune=native se envían a distcc. Los response files @archivo
 * se expanden antes de llamar a distcc (distcc compilado sin libiberty no
 * los entiende); los enlaces, preprocesado y flags de perfilado/LTO quedan
 * locales. Si se indica CCWRAP_DISTCC_TARGET y el compilador no lleva ya
 * -target/--target, se agrega el target explícito para que clang no quede
 * con el triple GNU que distcc agrega por defecto.
 */

#define _GNU_SOURCE
#include <ctype.h>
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

struct argvec {
    char **v;
    size_t n;
    size_t cap;
};

static void oom(void)
{
    fprintf(stderr, "ccwrap: sin memoria\n");
    exit(1);
}

static void av_push(struct argvec *a, char *s)
{
    if (a->n + 2 > a->cap) {
        size_t ncap = a->cap ? a->cap * 2 : 32;
        char **nv = realloc(a->v, ncap * sizeof(*nv));
        if (!nv)
            oom();
        a->v = nv;
        a->cap = ncap;
    }
    a->v[a->n++] = s;
    a->v[a->n] = NULL;
}

static void av_push_dup(struct argvec *a, const char *s)
{
    char *d = strdup(s);
    if (!d)
        oom();
    av_push(a, d);
}

static int is_flag(const char *arg, const char *flag)
{
    return strcmp(arg, flag) == 0;
}

static int arg_is_local_only(const char *arg)
{
    if (strncmp(arg, "-fprofile-", 10) == 0)
        return 1;
    if (strncmp(arg, "-flto", 5) == 0)
        return 1;
    if (is_flag(arg, "--coverage") || is_flag(arg, "-ftest-coverage"))
        return 1;
    if (is_flag(arg, "-march=native") || is_flag(arg, "-mtune=native"))
        return 1;
    if (is_flag(arg, "-E") || is_flag(arg, "-S"))
        return 1;
    return 0;
}

static int has_target_arg(int n, char **args)
{
    for (int i = 0; i < n; i++) {
        if (is_flag(args[i], "-target") ||
            strncmp(args[i], "--target=", 9) == 0 ||
            strncmp(args[i], "-target=", 8) == 0)
            return 1;
    }
    return 0;
}

static int read_response_tokens(const char *path, struct argvec *out,
                                int depth);

static void push_token_or_response(struct argvec *out, const char *tok,
                                   int depth)
{
    if (tok[0] == '@' && tok[1] != '\0' && depth < 4) {
        if (read_response_tokens(tok + 1, out, depth + 1) == 0)
            return;
    }
    av_push_dup(out, tok);
}

static int read_response_tokens(const char *path, struct argvec *out,
                                int depth)
{
    FILE *f = fopen(path, "r");
    if (!f)
        return -1;

    char *buf = NULL;
    size_t len = 0, cap = 0;
    int in_token = 0, in_single = 0, in_double = 0, esc = 0;
    int c;

    while ((c = fgetc(f)) != EOF) {
        if (esc) {
            if (len + 2 > cap) {
                cap = cap ? cap * 2 : 64;
                buf = realloc(buf, cap);
                if (!buf)
                    oom();
            }
            buf[len++] = (char)c;
            in_token = 1;
            esc = 0;
            continue;
        }
        if (c == '\\' && !in_single) {
            esc = 1;
            in_token = 1;
            continue;
        }
        if (in_single) {
            if (c == '\'')
                in_single = 0;
            else {
                if (len + 2 > cap) {
                    cap = cap ? cap * 2 : 64;
                    buf = realloc(buf, cap);
                    if (!buf)
                        oom();
                }
                buf[len++] = (char)c;
            }
            in_token = 1;
            continue;
        }
        if (in_double) {
            if (c == '"')
                in_double = 0;
            else {
                if (len + 2 > cap) {
                    cap = cap ? cap * 2 : 64;
                    buf = realloc(buf, cap);
                    if (!buf)
                        oom();
                }
                buf[len++] = (char)c;
            }
            in_token = 1;
            continue;
        }
        if (isspace(c)) {
            if (in_token) {
                if (len + 1 > cap) {
                    cap = cap ? cap * 2 : 64;
                    buf = realloc(buf, cap);
                    if (!buf)
                        oom();
                }
                buf[len] = '\0';
                push_token_or_response(out, buf, depth);
                len = 0;
                in_token = 0;
            }
            continue;
        }
        if (c == '\'') {
            in_single = 1;
            in_token = 1;
            continue;
        }
        if (c == '"') {
            in_double = 1;
            in_token = 1;
            continue;
        }
        if (len + 2 > cap) {
            cap = cap ? cap * 2 : 64;
            buf = realloc(buf, cap);
            if (!buf)
                oom();
        }
        buf[len++] = (char)c;
        in_token = 1;
    }

    if (in_token) {
        if (len + 1 > cap) {
            cap = cap ? cap * 2 : 64;
            buf = realloc(buf, cap);
            if (!buf)
                oom();
        }
        buf[len] = '\0';
        push_token_or_response(out, buf, depth);
    }

    free(buf);
    fclose(f);
    return 0;
}

/* Expande los @archivo de argv[2..]. Devuelve 0 si pudo con todos. */
static int expand_args(int argc, char **argv, struct argvec *out)
{
    int ok = 1;
    for (int i = 2; i < argc; i++) {
        if (argv[i][0] == '@' && argv[i][1] != '\0') {
            if (read_response_tokens(argv[i] + 1, out, 0) == 0)
                continue;
            ok = 0;
        }
        av_push_dup(out, argv[i]);
    }
    return ok;
}

static const char *classify_args(int n, char **args)
{
    int has_compile = 0, has_preprocess = 0, has_output = 0;

    for (int i = 0; i < n; i++) {
        const char *arg = args[i];
        if (is_flag(arg, "-c") || is_flag(arg, "-S"))
            has_compile = 1;
        else if (is_flag(arg, "-E"))
            has_preprocess = 1;
        else if (is_flag(arg, "-o"))
            has_output = 1;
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
    const char *compiler = base_name(argv[1]);

    struct argvec expanded = {0};
    int expanded_ok = expand_args(argc, argv, &expanded);
    const char *kind = classify_args((int)expanded.n, expanded.v);

    const char *distcc_path = getenv("CCWRAP_DISTCC");
    int use_distcc = 0;
    if (distcc_path && *distcc_path && expanded_ok &&
        strcmp(kind, "compile") == 0) {
        use_distcc = 1;
        for (size_t i = 0; i < expanded.n; i++) {
            if (arg_is_local_only(expanded.v[i])) {
                use_distcc = 0;
                break;
            }
        }
    }

    char **distcc_argv = NULL;
    if (use_distcc) {
        const char *target = getenv("CCWRAP_DISTCC_TARGET");
        int inject_target = target && *target &&
                            !has_target_arg((int)expanded.n, expanded.v);
        size_t total = 2 + (inject_target ? 2 : 0) + expanded.n + 1;
        distcc_argv = calloc(total, sizeof(*distcc_argv));
        if (!distcc_argv)
            oom();
        size_t k = 0;
        distcc_argv[k++] = (char *)distcc_path;
        distcc_argv[k++] = (char *)compiler;
        if (inject_target) {
            distcc_argv[k++] = "-target";
            distcc_argv[k++] = (char *)target;
        }
        for (size_t i = 0; i < expanded.n; i++)
            distcc_argv[k++] = expanded.v[i];
        distcc_argv[k] = NULL;
    }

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
        if (use_distcc)
            execvp(distcc_path, distcc_argv);
        else
            execvp(argv[1], &argv[1]);
        fprintf(stderr, "ccwrap: %s: %s\n",
                use_distcc ? distcc_path : argv[1], strerror(errno));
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

    for (size_t i = 0; i < expanded.n; i++)
        free(expanded.v[i]);
    free(expanded.v);
    free(distcc_argv);
    return code;
}
