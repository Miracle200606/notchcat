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
#define MAX_META_BYTES    256
#define MAX_STDIN_BYTES   (MAX_PAYLOAD_BYTES - MAX_META_BYTES)
#define TOTAL_TIMEOUT_MS  200
#define MAX_TAG_LEN       32

static int64_t monotonic_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + (int64_t)(ts.tv_nsec / 1000000);
}

static int is_valid_token(const char *s) {
    if (!s || s[0] == '\0') return 0;
    size_t n = 0;
    for (; s[n] != '\0'; n++) {
        char c = s[n];
        int ok = (c >= 'a' && c <= 'z')
              || (c >= 'A' && c <= 'Z')
              || (c >= '0' && c <= '9')
              || c == '_' || c == '-';
        if (!ok || n >= MAX_TAG_LEN) return 0;
    }
    return n > 0;
}

static int is_ws(unsigned char c) {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

static int is_silent_agent(const char *agent) {
    if (!agent) return 0;
    return strcmp(agent, "codex") == 0 || strcmp(agent, "chatgpt") == 0;
}

static void finish_ok(const char *agent) {
    /* Match Coucou nb-hook behavior: Antigravity expects "{}", Codex expects silent 0 exit. */
    if (!is_silent_agent(agent)) {
        fputs("{}\n", stdout);
        fflush(stdout);
    }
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

int main(int argc, char **argv) {
    signal(SIGPIPE, SIG_IGN);

    /* Parse optional Coucou-compatible args: --agent <name> [fallbackEvent] */
    const char *agent = NULL;
    const char *arg_event = NULL;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--agent") == 0 && i + 1 < argc) {
            if (is_valid_token(argv[i + 1])) {
                agent = argv[i + 1];
            }
            i++;
        } else if (!arg_event && is_valid_token(argv[i])) {
            arg_event = argv[i];
        }
    }

    unsigned char *buf = malloc(MAX_STDIN_BYTES);
    if (!buf) {
        drain_stdin();
        finish_ok(agent);
        return 0;
    }

    size_t len = 0;
    int overflow = 0;
    for (;;) {
        size_t space = MAX_STDIN_BYTES - len;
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
                finish_ok(agent);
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
            finish_ok(agent);
            return 0;
        }
    }

    if (overflow || (len == 0 && (!agent && !arg_event))) {
        free(buf);
        finish_ok(agent);
        return 0;
    }

    const char *home = getenv("HOME");
    if (!home || home[0] == '\0') {
        free(buf);
        finish_ok(agent);
        return 0;
    }

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    int path_len = snprintf(addr.sun_path, sizeof(addr.sun_path),
                            "%s/Library/Application Support/NotchCat/notchcat.sock", home);
    if (path_len < 0 || (size_t)path_len >= sizeof(addr.sun_path)) {
        free(buf);
        finish_ok(agent);
        return 0;
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        free(buf);
        finish_ok(agent);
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
        char tag[192];
        int tag_len = 0;
        if (agent && arg_event) {
            tag_len = snprintf(tag, sizeof(tag),
                               "\"notchcat_agent\":\"%s\",\"notchcat_event\":\"%s\"",
                               agent, arg_event);
        } else if (agent) {
            tag_len = snprintf(tag, sizeof(tag), "\"notchcat_agent\":\"%s\"", agent);
        } else if (arg_event) {
            tag_len = snprintf(tag, sizeof(tag), "\"notchcat_event\":\"%s\"", arg_event);
        }

        if (len == 0 && tag_len > 0 && (size_t)tag_len < sizeof(tag)) {
            char synth[200];
            int slen = snprintf(synth, sizeof(synth), "{%s}", tag);
            if (slen > 0 && (size_t)slen < sizeof(synth)) {
                (void)send_all_with_deadline(fd, (const unsigned char *)synth, (size_t)slen, deadline_ms);
            }
        } else if (tag_len > 0 && (size_t)tag_len < sizeof(tag)) {
            size_t pos = 0;
            while (pos < len && is_ws(buf[pos])) pos++;
            if (pos < len && buf[pos] == '{') {
                size_t next = pos + 1;
                while (next < len && is_ws(buf[next])) next++;
                int has_body = (next < len && buf[next] != '}');
                if (send_all_with_deadline(fd, buf, pos + 1, deadline_ms) == 0 &&
                    send_all_with_deadline(fd, (const unsigned char *)tag, (size_t)tag_len, deadline_ms) == 0 &&
                    (!has_body || send_all_with_deadline(fd, (const unsigned char *)",", 1, deadline_ms) == 0)) {
                    (void)send_all_with_deadline(fd, buf + pos + 1, len - (pos + 1), deadline_ms);
                }
            } else {
                (void)send_all_with_deadline(fd, buf, len, deadline_ms);
            }
        } else {
            (void)send_all_with_deadline(fd, buf, len, deadline_ms);
        }
    }

    close(fd);
    free(buf);
    finish_ok(agent);
    return 0;
}
