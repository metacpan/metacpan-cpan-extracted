use strict;
use warnings;
use Test::More;
use Config;
use File::Temp qw(tempdir);
use Text::ParseWords qw(shellwords);
use Data::RingBuffer::Shared;

my $dir = tempdir(CLEANUP => 1);
my $source = "$dir/rec-recovery.c";
my $exe = "$dir/rec-recovery";
open my $fh, '>', $source or die $!;
print {$fh} <<'C';
#include <stdint.h>
#undef SIZE_MAX
#define SIZE_MAX UINT32_MAX
#include "ring.h"
#include <poll.h>
#include <sched.h>
#include <sys/prctl.h>
#include <sys/wait.h>

static const char rec[] = "hello, world!";

static int killed_writer(void) {
    char err[RING_ERR_BUFLEN];
    RingHandle *h = ring_create(NULL, 1, 13, RING_VAR_REC, 0600, err);
    if (!h) return 1;
    uint64_t pos;
    if (ring_write_record(h, rec, &pos) || pos != 0) return 2;

    int ready[2], done[2];
    if (pipe(ready) || pipe(done)) return 3;
    pid_t parent = getpid();
    pid_t holder = fork();
    if (holder < 0) return 4;
    if (holder == 0) {
        alarm(6);
        if (prctl(PR_SET_PDEATHSIG, SIGKILL) || getppid() != parent) _exit(4);
        close(ready[0]);
        close(done[0]);
        close(done[1]);
        uint64_t claimed = __atomic_fetch_add(&h->hdr->head, 1, __ATOMIC_ACQ_REL);
        RingLockWait wait = {0, 0};
        if (claimed != 1 || ring_writer_lock(&h->writers[0], &wait)) _exit(5);
        __atomic_store_n(&h->seq[0], 5, __ATOMIC_RELAXED);
        __atomic_store_n((uint64_t *)ring_slot(h, 1), UINT64_MAX, __ATOMIC_RELEASE);
        if (write(ready[1], "x", 1) != 1) _exit(6);
        for (;;) pause();
    }
    close(ready[1]);
    char signal_byte;
    if (read(ready[0], &signal_byte, 1) != 1) return 7;
    close(ready[0]);
    int status;
    if (kill(holder, SIGSTOP) || waitpid(holder, &status, WUNTRACED) != holder || !WIFSTOPPED(status))
        return 8;

    char out[13];
    uint64_t state = __atomic_load_n(&h->writers[0].state, __ATOMIC_ACQUIRE);
    if (((uint32_t)state & RING_WRITER_PID_MASK) != (uint32_t)holder ||
        (uint32_t)(state >> 32) != ring_pidns() ||
        ring_read_seq(h, 1, out)) return 9;

    pid_t writer = fork();
    if (writer < 0) return 10;
    if (writer == 0) {
        alarm(6);
        close(done[0]);
        if (ring_write_record(h, rec, &pos) || pos != 2) _exit(11);
        _exit(write(done[1], "x", 1) == 1 ? 0 : 12);
    }
    close(done[1]);
    while (!(__atomic_load_n(&h->writers[0].state, __ATOMIC_ACQUIRE) & RING_WRITER_WAITING))
        sched_yield();
    struct pollfd completion = {done[0], POLLIN, 0};
    int early = poll(&completion, 1, RING_WRITER_RECOVERY_SEC * 1000 + 200);
    if (kill(holder, SIGKILL) || waitpid(holder, &status, 0) != holder ||
        !WIFSIGNALED(status) || WTERMSIG(status) != SIGKILL) return 13;
    if (waitpid(writer, &status, 0) != writer || status) return 14;
    close(done[0]);
    if (early != 0 || !ring_read_seq(h, 2, out) || memcmp(out, rec, sizeof(out))) return 15;
    RingLockWait wait = {0, 0};
    if (ring_store_record(h, 1, (const uint8_t *)"stale payload", &wait) ||
        !ring_read_seq(h, 2, out) || memcmp(out, rec, sizeof(out))) return 16;
    ring_destroy(h);
    return 0;
}

static int stale_file(const char *path) {
    char err[RING_ERR_BUFLEN];
    RingHandle *h = ring_create(path, 1, 13, RING_VAR_REC, 0600, err);
    if (!h) return 1;
    pid_t dead = fork();
    if (dead < 0) return 2;
    if (dead == 0) _exit(0);
    int status;
    if (waitpid(dead, &status, 0) != dead || status || kill(dead, 0) != -1 || errno != ESRCH)
        return 3;
    uint32_t here = ring_pidns();
    uint32_t foreign = here ^ 1;
    uint64_t owner = ((uint64_t)here << 32) | (uint32_t)dead;
    if (!here || !ring_writer_dead(owner, here, false) ||
        ring_writer_dead(((uint64_t)foreign << 32) | (uint32_t)dead, here, true)) return 4;
    /* Simulate the creator namespace and mixed flag left by the older implementation. */
    uint64_t old_creator = foreign;
    uint32_t old_mixed = 1;
    memcpy(h->hdr->_pad0, &old_creator, sizeof(old_creator));
    memcpy(h->hdr->_pad0 + sizeof(old_creator), &old_mixed, sizeof(old_mixed));
    __atomic_store_n(&h->writers[0].state, owner, __ATOMIC_RELAXED);
    __atomic_store_n(&h->writers[0].pid, (uint32_t)dead, __ATOMIC_RELAXED);
    __atomic_store_n(&h->hdr->head, 1, __ATOMIC_RELAXED);
    __atomic_store_n(&h->seq[0], 3, __ATOMIC_RELAXED);
    __atomic_store_n((uint64_t *)ring_slot(h, 0), UINT64_MAX, __ATOMIC_RELEASE);
    if (ring_msync(h)) return 4;
    ring_destroy(h);
    return 0;
}

static int oversized_file(const char *path) {
    char err[RING_ERR_BUFLEN];
    int fd = open(path, O_RDWR|O_CREAT|O_EXCL, 0600);
    if (fd < 0 || ftruncate(fd, (off_t)UINT32_MAX + 1)) return 1;
    if (ring_create(path, 1, 13, RING_VAR_REC, 0600, err) ||
        !strstr(err, "file too large to map")) return 2;
    if (ring_open_fd(fd, RING_VAR_REC, err) ||
        !strstr(err, "file too large to map")) return 3;
    if (ring_open_readonly(path, RING_VAR_REC, err) ||
        !strstr(err, "file too large to map")) return 4;
    close(fd);
    return 0;
}

int main(int argc, char **argv) {
    alarm(6);
    if (argc == 3) return oversized_file(argv[2]);
    return argc == 2 ? stale_file(argv[1]) : killed_writer();
}
C
close $fh or die $!;
system shellwords($Config{cc}), shellwords($Config{ccflags}), '-D_GNU_SOURCE', '-O2', '-I.',
    '-o', $exe, $source, shellwords($Config{ldflags});
plan skip_all => 'cannot compile the C recovery harness' if $?;
system { $exe } $exe;
is $?, 0, 'a stopped writer retains its slot, SIGKILL allows recovery, and older writes cannot replace it';

my $path = "$dir/stale";
system { $exe } $exe, $path;
is $?, 0, 'fixture persists a same-namespace dead owner and an obsolete foreign creator' or BAIL_OUT('fixture failed');
my $class = 'Data::RingBuffer::Shared::Rec';
local $SIG{ALRM} = 'DEFAULT';
alarm 4;
my $reader = $class->new_readonly($path);
is $reader->latest, undef, 'persisted partial record is unreadable';
my $writer = $class->new($path, 1, 13);
my $bytes = "new\0record\xff!!";
is $writer->write($bytes), 1, 'reopen reclaims a dead owner independently of the file creator';
is $reader->read_seq(1), $bytes, 'existing read-only handle sees the intact replacement';
alarm 0;
is system($exe, 'oversized', "$dir/oversized"), 0, 'all ring attachments reject files above a simulated 32-bit SIZE_MAX';
done_testing;
