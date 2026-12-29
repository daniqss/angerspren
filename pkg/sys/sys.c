// The few kernel calls whose C shape Blood cannot express without raw pointers:
// `sendmsg`/`recvmsg` with SCM_RIGHTS, `sockaddr_un`, and fork/exec.
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

#define MAX_FDS 28

static int unix_addr(const uint8_t *path, size_t len, struct sockaddr_un *a, socklen_t *alen) {
    memset(a, 0, sizeof *a);
    a->sun_family = AF_UNIX;
    if (len == 0 || len >= sizeof a->sun_path) { errno = ENAMETOOLONG; return -1; }
    memcpy(a->sun_path, path, len);
    // a leading '@' names the abstract namespace, as dbus and ss print it
    if (path[0] == '@') a->sun_path[0] = 0;
    *alen = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + len + (path[0] == '@' ? 0 : 1));
    return 0;
}

int32_t ang_unix_connect(const uint8_t *path, size_t len) {
    struct sockaddr_un a;
    socklen_t alen;
    if (unix_addr(path, len, &a, &alen) < 0) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return -1;
    if (connect(fd, (struct sockaddr *)&a, alen) < 0 || fcntl(fd, F_SETFL, O_NONBLOCK) < 0) {
        int e = errno;
        close(fd);
        errno = e;
        return -1;
    }
    return fd;
}

int32_t ang_unix_listen(const uint8_t *path, size_t len) {
    struct sockaddr_un a;
    socklen_t alen;
    if (unix_addr(path, len, &a, &alen) < 0) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
    if (fd < 0) return -1;
    if (path[0] != '@') unlink(a.sun_path);
    if (bind(fd, (struct sockaddr *)&a, alen) < 0 || listen(fd, 16) < 0) {
        int e = errno;
        close(fd);
        errno = e;
        return -1;
    }
    return fd;
}

int32_t ang_unix_accept(int32_t fd) { return accept4(fd, NULL, NULL, SOCK_CLOEXEC | SOCK_NONBLOCK); }

int64_t ang_send(int32_t fd, const uint8_t *buf, size_t len, const int32_t *fds, size_t nfds) {
    union { char b[CMSG_SPACE(MAX_FDS * sizeof(int))]; struct cmsghdr align; } ctl;
    if (nfds > MAX_FDS) { errno = EINVAL; return -1; }
    struct iovec iov = { .iov_base = (void *)buf, .iov_len = len };
    struct msghdr m = { .msg_iov = &iov, .msg_iovlen = 1 };
    if (nfds) {
        memset(&ctl, 0, sizeof ctl);
        m.msg_control = ctl.b;
        m.msg_controllen = CMSG_SPACE(nfds * sizeof(int));
        struct cmsghdr *c = CMSG_FIRSTHDR(&m);
        c->cmsg_level = SOL_SOCKET;
        c->cmsg_type = SCM_RIGHTS;
        c->cmsg_len = CMSG_LEN(nfds * sizeof(int));
        memcpy(CMSG_DATA(c), fds, nfds * sizeof(int));
    }
    ssize_t n;
    do n = sendmsg(fd, &m, MSG_NOSIGNAL | MSG_DONTWAIT); while (n < 0 && errno == EINTR);
    return n;
}

int64_t ang_recv(int32_t fd, uint8_t *buf, size_t cap, int32_t *fds, size_t fcap, uint32_t *nfds) {
    union { char b[CMSG_SPACE(MAX_FDS * sizeof(int))]; struct cmsghdr align; } ctl;
    struct iovec iov = { .iov_base = buf, .iov_len = cap };
    struct msghdr m = { .msg_iov = &iov, .msg_iovlen = 1, .msg_control = ctl.b, .msg_controllen = sizeof ctl.b };
    ssize_t n;
    *nfds = 0;
    do n = recvmsg(fd, &m, MSG_DONTWAIT | MSG_CMSG_CLOEXEC); while (n < 0 && errno == EINTR);
    if (n < 0) return -1;
    for (struct cmsghdr *c = CMSG_FIRSTHDR(&m); c; c = CMSG_NXTHDR(&m, c)) {
        if (c->cmsg_level != SOL_SOCKET || c->cmsg_type != SCM_RIGHTS) continue;
        size_t count = (c->cmsg_len - CMSG_LEN(0)) / sizeof(int);
        for (size_t i = 0; i < count; i++) {
            int got;
            memcpy(&got, CMSG_DATA(c) + i * sizeof(int), sizeof got);
            if (*nfds < fcap) fds[(*nfds)++] = got;
            else close(got);
        }
    }
    return n;
}

// Starts `argv` (NUL-terminated strings back to back) in its own session with default signals.
// flags: 1 = return a non-blocking pipe on its stdout, 2 = detach (reparented, never reaped here).
// `stdin_fd` < 0 means /dev/null. Returns the pipe or -2 without one, and the pid through `pid`.
int32_t ang_spawn(const uint8_t *argv, size_t argv_len, const uint8_t *cwd, size_t cwd_len,
                  int32_t stdin_fd, uint32_t flags, int32_t *pid) {
    *pid = -1;
    if (argv_len == 0 || argv[argv_len - 1] != 0 || cwd_len >= 4096) { errno = EINVAL; return -1; }
    size_t argc = 0;
    for (size_t i = 0; i < argv_len; i++) argc += argv[i] == 0;
    char **args = calloc(argc + 1, sizeof *args);
    if (!args) return -1;
    for (size_t i = 0, at = 0; i < argc; i++) {
        args[i] = (char *)argv + at;
        at += strlen(args[i]) + 1;
    }
    char dir[4096];
    memcpy(dir, cwd, cwd_len);
    dir[cwd_len] = 0;
    int out[2] = { -1, -1 };
    if ((flags & 1u) && pipe2(out, O_CLOEXEC) < 0) { free(args); return -1; }
    pid_t p = fork();
    if (p == 0) {
        setsid();
        if ((flags & 2u) && fork() != 0) _exit(0);
        sigset_t none;
        sigemptyset(&none);
        sigprocmask(SIG_SETMASK, &none, NULL);
        signal(SIGPIPE, SIG_DFL);
        int null = open("/dev/null", O_RDWR);
        dup2(stdin_fd >= 0 ? stdin_fd : null, 0);
        if (flags & 1u) dup2(out[1], 1);
        if (cwd_len && chdir(dir) < 0) _exit(126);
        execvp(args[0], args);
        _exit(127);
    }
    int e = errno;
    free(args);
    if (out[1] >= 0) close(out[1]);
    if (p < 0) {
        if (out[0] >= 0) close(out[0]);
        errno = e;
        return -1;
    }
    if (flags & 2u) waitpid(p, NULL, 0);
    else *pid = p;
    if (!(flags & 1u)) return -2;
    fcntl(out[0], F_SETFL, O_NONBLOCK);
    return out[0];
}

// 1 with the exit code in `code` (128 + signal when killed) once `pid` ended, 0 while it runs.
int32_t ang_reap(int32_t pid, int32_t *code) {
    int st;
    pid_t r = waitpid(pid, &st, WNOHANG);
    if (r < 0) return -1;
    if (r == 0) return 0;
    *code = WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
    return 1;
}

int32_t ang_kill(int32_t pid) { return pid > 1 ? kill(-pid, SIGTERM) : 0; }

// SIGINT, SIGTERM and SIGCHLD as a readable fd, so the poll loop sees them like anything else.
int32_t ang_signals(void) {
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, SIGINT);
    sigaddset(&s, SIGTERM);
    sigaddset(&s, SIGCHLD);
    signal(SIGPIPE, SIG_IGN);
    if (sigprocmask(SIG_BLOCK, &s, NULL) < 0) return -1;
    return signalfd(-1, &s, SFD_CLOEXEC | SFD_NONBLOCK);
}
