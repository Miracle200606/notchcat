#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#define MAX_PAYLOAD_BYTES (256 * 1024)
#define TOTAL_TIMEOUT_MS  200

static int64_t monotonic_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + (int64_t)(ts.tv_nsec / 1000000);
}

static void finish_ok(void) {
    fputs("{}\n", stdout);
    fflush(stdout);
}

static void drain_stdin(void) {
    unsigned char sink[8192];
    for (;;) {
        ssize_t n = read(STDIN_FILENO, sink, sizeof(sink));
        if (n > 0) continue;
        if (n < 0 && errno == EINTR) continue;
        break;
    }
}

static int send_all_with_deadline(int fd, const unsigned char *buf, size_t len, int64_t deadline_ms) {
    size_t sent = 0;
    while (sent < len) {
        int64_t rem = deadline_ms - monotonic_ms();
        if (rem <= 0) return -1;
        ssize_t n = send(fd, buf + sent, len - sent, 0);
        if (n > 0) {
            sent += (size_t)n;
            continue;
        }
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            struct pollfd pfd;
            pfd.fd = fd;
            pfd.events = POLLOUT;
            pfd.revents = 0;
            int pr = poll(&pfd, 1, (int)rem);
            if (pr > 0) continue;
            if (pr < 0 && errno == EINTR) continue;
            return -1;
        }
        return -1;
    }
    return 0;
}

int main(void) {
    signal(SIGPIPE, SIG_IGN);

    unsigned char *buf = malloc(MAX_PAYLOAD_BYTES);
    if (!buf) {
        drain_stdin();
        finish_ok();
        return 0;
    }

    size_t len = 0;
    int overflow = 0;
    for (;;) {
        size_t space = MAX_PAYLOAD_BYTES - len;
        if (space == 0) {
            unsigned char probe;
            ssize_t p = read(STDIN_FILENO, &probe, 1);
            if (p > 0) {
                overflow = 1;
                drain_stdin();
                break;
            }
            if (p < 0) {
                if (errno == EINTR) continue;
                free(buf);
                finish_ok();
                return 0;
            }
            break;
        }
        ssize_t n = read(STDIN_FILENO, buf + len, space);
        if (n > 0) {
            len += (size_t)n;
        } else if (n == 0) {
            break;
        } else if (errno == EINTR) {
            continue;
        } else {
            free(buf);
            finish_ok();
            return 0;
        }
    }

    if (overflow || len == 0) {
        free(buf);
        finish_ok();
        return 0;
    }

    const char *home = getenv("HOME");
    if (!home || home[0] == '\0') {
        free(buf);
        finish_ok();
        return 0;
    }

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    int path_len = snprintf(addr.sun_path, sizeof(addr.sun_path),
                            "%s/Library/Application Support/NotchCat/notchcat.sock", home);
    if (path_len < 0 || (size_t)path_len >= sizeof(addr.sun_path)) {
        free(buf);
        finish_ok();
        return 0;
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        free(buf);
        finish_ok();
        return 0;
    }

    int one = 1;
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) {
        (void)fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    }

    int64_t deadline_ms = monotonic_ms() + TOTAL_TIMEOUT_MS;
    int connected = 0;
    for (;;) {
        int cr = connect(fd, (struct sockaddr *)&addr, sizeof(addr));
        if (cr == 0) {
            connected = 1;
            break;
        }
        if (errno == EINTR) continue;
        if (errno == EINPROGRESS) {
            int64_t rem = deadline_ms - monotonic_ms();
            if (rem <= 0) break;
            struct pollfd pfd;
            pfd.fd = fd;
            pfd.events = POLLOUT;
            pfd.revents = 0;
            int pr = poll(&pfd, 1, (int)rem);
            if (pr > 0) {
                int so_err = 0;
                socklen_t so_len = sizeof(so_err);
                if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &so_len) == 0 && so_err == 0) {
                    connected = 1;
                }
            }
            break;
        }
        if (errno == EAGAIN) {
            int64_t rem = deadline_ms - monotonic_ms();
            if (rem <= 0) break;
            struct timespec pause = {0, 2 * 1000 * 1000};
            nanosleep(&pause, NULL);
            continue;
        }
        break;
    }

    if (connected) {
        (void)send_all_with_deadline(fd, buf, len, deadline_ms);
    }

    close(fd);
    free(buf);
    finish_ok();
    return 0;
}
