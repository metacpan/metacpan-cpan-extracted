static int parse_signal(pTHX_ SV *name);
static int fileno_from_sv(pTHX_ SV *sv);
static int snprint_sockaddr(char *buffer, size_t buflen, struct sockaddr *addr, socklen_t addr_len);
static bool sockaddr_match(const struct sockaddr *want, socklen_t want_len, const struct sockaddr *got, socklen_t got_len);
static int snprint_fd_table(char *buf, size_t sizeof_buf, int max_fd);
static bool lazy_build_now_ts(struct timespec *now_ts);